package Developer::Dashboard::WebSocket::Companion;

use strict;
use warnings FATAL => 'all';

use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);
use Errno qw(EAGAIN EINTR);
use Time::HiRes qw(time sleep);
use Developer::Dashboard::GoRoutine qw(
  close_stdin
  process_exited
  spawn
  stdin_eof
  terminate_process
  wait_process
  write_stdin
);
use Developer::Dashboard::WebSocket::ControlChannel;

our $VERSION = '6.59';

# new()
# Creates an unstarted WebSocket companion process controller.
# Input: none. Output: a controller with no child process.
sub new {
    my ($class) = @_;
    return bless { pid => undef }, $class;
}

# start($configuration)
# Starts the isolated Perl companion and sends its first framed configuration.
# Input: a hash reference of non-secret startup settings. Output: child pid.
sub start {
    my ( $self, $configuration ) = @_;
    die "WebSocket companion configuration must be a hash reference\n"
      if ref $configuration ne 'HASH';
    die "WebSocket companion is already running\n"
      if defined $self->{pid} && !process_exited( $self->{pid} );
    die "WebSocket companion ready_dir is required\n"
      if !defined $configuration->{ready_dir} || ref $configuration->{ready_dir}
      || !-d $configuration->{ready_dir};
    my ( $ready_fh, $ready_file ) = tempfile(
        'dd-ws-ready-XXXXXXXX',
        DIR    => $configuration->{ready_dir},
        UNLINK => 0,
    );
    close $ready_fh or die "cannot close WebSocket companion readiness placeholder: $!\n";
    unlink $ready_file or die "cannot prepare WebSocket companion readiness path: $!\n";
    $self->{ready_file} = $ready_file;
    $configuration = { %{$configuration}, ready_file => $ready_file };

    my @include = grep { defined $_ && !ref $_ && -d $_ } @INC;
    my $library = dirname( dirname( dirname( dirname(__FILE__) ) ) );
    unshift @include, $library if -d $library;
    my %seen;
    @include = grep { !$seen{$_}++ } @include;
    my @include_args = map { "-I$_" } @include;
    my $pid = spawn(
        [
            $^X,
            @include_args,
            '-MDeveloper::Dashboard::WebSocket::Companion',
            '-e',
            'Developer::Dashboard::WebSocket::Companion::run_child()',
        ],
        { stdin_pipe => 1, clear_env => 1 },
    );
    die "WebSocket companion spawn returned an invalid process id\n"
      if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    $self->{pid} = $pid;
    $self->send_message( { type => 'start', configuration => $configuration } );
    return $pid;
}

# wait_ready($timeout_seconds)
# Waits for the child to publish a bounded startup result.
# Input: positive timeout in seconds. Output: ready port, or dies with the
# child's startup error or a timeout.
sub wait_ready {
    my ( $self, $timeout_seconds ) = @_;
    die "WebSocket companion readiness timeout must be positive\n"
      if !defined $timeout_seconds || $timeout_seconds !~ /\A\d+(?:\.\d+)?\z/ || $timeout_seconds <= 0;
    my $path = $self->{ready_file};
    die "WebSocket companion readiness file is not configured\n" if !defined $path;
    my $deadline = time() + $timeout_seconds;
    while ( time() < $deadline ) {
        if ( -e $path ) {
            open my $fh, '<:raw', $path or die "cannot read WebSocket companion readiness file: $!\n";
            local $/;
            my $content = <$fh>;
            close $fh or die "cannot close WebSocket companion readiness file: $!\n";
            unlink $path or die "cannot remove WebSocket companion readiness file: $!\n";
            delete $self->{ready_file};
            my $result = Developer::Dashboard::WebSocket::ControlChannel->new
              ->decode_frame($content);
            die "WebSocket companion startup failed: " . ( $result->{error} // 'unknown error' ) . "\n"
              if !$result->{ok};
            die "WebSocket companion returned an invalid listener port\n"
              if !defined $result->{port} || $result->{port} !~ /\A[1-9][0-9]*\z/;
            return 0 + $result->{port};
        }
        my $pid = $self->{pid};
        if ( !defined $pid || process_exited($pid) ) {
            next if -e $path;
            die "WebSocket companion exited before listener readiness\n";
        }
        sleep(0.005);
    }
    die "websocket serving setup did not complete within $timeout_seconds seconds\n";
}

# send_message($message)
# Encodes one control object and writes the complete frame without dropping it.
# Input: hash reference; output: true once all frame bytes reach child stdin.
sub send_message {
    my ( $self, $message ) = @_;
    my $pid = $self->{pid};
    die "WebSocket companion is not running\n"
      if !defined $pid || process_exited($pid);
    my $frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame($message);
    my $offset = 0;
    my $deadline = time() + 5;
    while ( $offset < length $frame ) {
        my $written = write_stdin( $pid, substr( $frame, $offset ) );
        if ( defined $written && $written > 0 ) {
            $offset += $written;
            next;
        }
        die "WebSocket companion $pid closed its control pipe during startup\n"
          if !defined $written && ( $!{EPIPE} || $!{EBADF} );
        die "WebSocket companion $pid control pipe remained full\n"
          if time() >= $deadline;
        die "WebSocket companion $pid control pipe write failed: $!\n"
          if !defined $written && !$!{EAGAIN} && !$!{EINTR};
        sleep(0.01);
    }
    return 1;
}

# pid()
# Returns the process id owned by this controller.
# Input: none. Output: a positive child process id or undef before start.
sub pid {
    my ($self) = @_;
    return $self->{pid};
}

# stop()
# Closes the parent-owned control pipe and collects the companion process.
# Input: none. Output: true on clean exit, or dies with an explicit failure.
sub stop {
    my ($self) = @_;
    my $pid = $self->{pid};
    return 1 if !defined $pid;

    close_stdin($pid);
    my $deadline = time() + 2;
    while ( !process_exited($pid) && time() < $deadline ) {
        sleep(0.01);
    }
    if ( !process_exited($pid) ) {
        terminate_process( $pid, 'KILL' );
        my $kill_deadline = time() + 2;
        while ( !process_exited($pid) && time() < $kill_deadline ) {
            sleep(0.01);
        }
        die "WebSocket companion $pid did not exit after control-pipe closure\n"
          if !process_exited($pid);
    }

    my $exit = wait_process($pid);
    $self->{pid} = undef;
    if ( defined $self->{ready_file} && -e $self->{ready_file} ) {
        unlink $self->{ready_file}
          or die "cannot remove WebSocket companion readiness file: $!\n";
    }
    delete $self->{ready_file};
    die "WebSocket companion $pid exited with status $exit\n" if $exit != 0;
    return 1;
}

# run_child()
# Runs the minimal child control loop until its parent closes the private pipe.
# Input: none; child stdin is the inherited parent-to-companion control pipe.
# Output: returns normally on EOF at a frame boundary, or dies on invalid input.
sub run_child {
    _scrub_child_environment();
    my $message = _read_frame( \*STDIN, 1 );
    die "WebSocket companion received no startup configuration\n" if !defined $message;
    die "WebSocket companion startup frame has an unsupported type\n"
      if ( $message->{type} // q{} ) ne 'start'
      || ref $message->{configuration} ne 'HASH';
    if ( ( $message->{configuration}{mode} // q{} ) eq 'control-probe' ) {
        sleep(0.01) while !stdin_eof();
        return 0;
    }
    require Developer::Dashboard::WebSocket;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::Config;
    my $raw = $message->{configuration};
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $raw->{paths}{home},
        app_name        => $raw->{paths}{app_name},
        cwd             => $raw->{paths}{cwd},
        workspace_roots => $raw->{paths}{workspace_roots},
        project_roots   => $raw->{paths}{project_roots},
        named_paths     => $raw->{paths}{named_paths},
    );
    my $id = "ws:companion:$$";
    my %cfg = %{$raw};
    $cfg{paths} = $paths;
    $cfg{config} = Developer::Dashboard::Config->for_paths($paths);
    $cfg{control_pipe} = 1;
    $cfg{ctx_root} = "$id:root";
    $cfg{ctx_run} = "$id:run";
    $cfg{chan_registry} = "$id:registry";
    $cfg{chan_setup} = "$id:setup";
    $cfg{chan_stop} = "$id:stop";
    $cfg{wg} = "$id:wg";
    Developer::Dashboard::GoRoutine::channel( slot => $cfg{chan_registry}, 64 );
    Developer::Dashboard::GoRoutine::channel( slot => $cfg{chan_setup}, 1 );
    Developer::Dashboard::GoRoutine::channel( slot => $cfg{chan_stop}, 64 );
    Developer::Dashboard::GoRoutine::context( background => $cfg{ctx_root} );
    Developer::Dashboard::GoRoutine::context(
        with_cancel => $cfg{ctx_run}, parent => $cfg{ctx_root} );
    Developer::Dashboard::GoRoutine::waitgroup( add => $cfg{wg}, 1 );
    Developer::Dashboard::WebSocket::_run_companion( \%cfg );
    return 0;
}

# publish_ready($path, $result)
# Atomically publishes one framed startup result for the parent.
# Input: private readiness path and result hash; output: true after close.
sub publish_ready {
    my ( $path, $result ) = @_;
    die "WebSocket companion readiness path is required\n"
      if !defined $path || ref $path || $path eq '';
    die "WebSocket companion readiness result must be a hash reference\n"
      if ref $result ne 'HASH';
    my $frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame($result);
    my ( $fh, $temporary ) = tempfile(
        'dd-ws-ready-update-XXXXXXXX',
        DIR    => dirname($path),
        UNLINK => 0,
    );
    if ( !binmode $fh ) {
        my $mode_error = "$!";
        close $fh;
        my $cleanup_error = unlink $temporary ? q{} : "; cannot remove pending readiness file: $!";
        die "cannot set WebSocket companion readiness file to raw mode: $mode_error$cleanup_error\n";
    }
    my $offset = 0;
    while ( $offset < length $frame ) {
        my $written = syswrite $fh, $frame, length($frame) - $offset, $offset;
        if ( !defined $written || !$written ) {
            my $write_error = "$!";
            close $fh;
            my $cleanup_error = unlink $temporary ? q{} : "; cannot remove pending readiness file: $!";
            die "cannot write WebSocket companion readiness file: $write_error$cleanup_error\n";
        }
        $offset += $written;
    }
    if ( !close $fh ) {
        my $close_error = "$!";
        my $cleanup_error = unlink $temporary ? q{} : "; cannot remove pending readiness file: $!";
        die "cannot close WebSocket companion readiness file: $close_error$cleanup_error\n";
    }
    if ( !rename $temporary, $path ) {
        my $rename_error = "$!";
        my $cleanup_error = unlink $temporary ? q{} : "; cannot remove unpublished readiness file: $!";
        die "cannot publish WebSocket companion readiness file: $rename_error$cleanup_error\n";
    }
    return 1;
}

# _read_frame($handle, $allow_clean_eof)
# Reads one complete bounded control frame and decodes its JSON object.
# Inputs: filehandle and clean EOF flag. Output: hash reference or undef.
sub _read_frame {
    my ( $handle, $allow_clean_eof ) = @_;
    my $header = _read_exact( $handle, 4, $allow_clean_eof );
    return undef if !defined $header;
    my $length = unpack( 'N', $header );
    die "WebSocket companion control frame exceeds configured limit\n"
      if $length > 1_048_576;
    my $payload = _read_exact( $handle, $length, 0 );
    return Developer::Dashboard::WebSocket::ControlChannel->new
      ->decode_frame( $header . $payload );
}

# _read_exact($handle, $length, $allow_clean_eof)
# Reads a bounded byte count without accepting a partial frame as EOF.
# Inputs: filehandle, non-negative byte count and clean-EOF flag.
# Output: exact bytes, or undef for clean EOF before any requested byte.
sub _read_exact {
    my ( $handle, $length, $allow_clean_eof ) = @_;
    my $bytes = q{};
    while ( length($bytes) < $length ) {
        my $read = sysread( $handle, my $chunk, $length - length($bytes) );
        die "WebSocket companion control pipe read failed: $!\n" if !defined $read;
        if ( !$read ) {
            return undef if $allow_clean_eof && !length $bytes;
            die "WebSocket companion control frame was truncated\n";
        }
        $bytes .= $chunk;
    }
    return $bytes;
}

# _scrub_child_environment()
# Removes inherited environment values from the companion before its loop.
# Input: none. Output: nothing; preserves only Windows process bootstrap keys.
sub _scrub_child_environment {
    my %keep = map { $_ => 1 } qw(SystemRoot WINDIR);
    delete @ENV{ grep { !$keep{$_} } keys %ENV };
    return;
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::WebSocket::Companion - own a private WebSocket companion process

=head1 PURPOSE

This module starts and reaps a separate Perl process over the Dashboard native
process API. The child inherits a private stdin pipe used as the parent's
control channel and exits when the parent closes that pipe.

=head1 WHY IT EXISTS

Issue 595 moves WebSocket service ownership out of the web parent so the
runtime does not depend on a plain GoRoutine callback or Perl interpreter
threads. The controller centralises child identity and pipe lifetime, and the
child clears inherited environment values before it reads control data.

=head1 WHEN TO USE

Use this class when a WebSocket parent must launch or stop its companion
process. Call C<start> once, retain the object that owns the returned child,
and call C<stop> to close the control pipe and collect that exact child.

=head1 HOW TO USE

  my $companion = Developer::Dashboard::WebSocket::Companion->new;
  my $pid = $companion->start({ ready_dir => $paths->temp_root });
  # The parent keeps the control pipe open while the companion is needed.
  $companion->stop;

C<start> sends the non-secret startup settings as the first bounded control
frame and waits for a framed startup result in a private readiness file.
C<stop> closes the pipe, waits for the child, and reports a non-zero exit or a
failure to terminate. It does not signal a process it did not start.

=head1 WHAT USES IT

The WebSocket server lifecycle uses this controller for the parent-to-child
control pipe, startup configuration, process id, readiness, and orderly
cleanup. The companion reads complete bounded frames through C<ControlChannel>
and treats a clean EOF after startup as parent shutdown. The child binds and
owns the WebSocket listener.

=head1 EXAMPLES

Start and stop one companion:

  my $owner = Developer::Dashboard::WebSocket::Companion->new;
  my $child_pid = $owner->start({ ready_dir => $paths->temp_root });
  die "companion did not start" if !$child_pid;
  $owner->stop;

Ask whether the owned child has exited:

  use Developer::Dashboard::GoRoutine qw(process_exited);
  my $exited = process_exited( $owner->pid );

=head1 LIMITS

The control pipe is parent-to-child only. Startup readiness travels through a
private file because the process API currently exposes only the parent write
end. Runtime producer snapshots are maintained by the serving child and are
not returned to the parent through this controller.

=cut
