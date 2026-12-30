package Developer::Dashboard::WebSocket::Companion;

use strict;
use warnings FATAL => 'all';

use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempfile);
use MIME::Base64 qw(decode_base64);
use Config ();
use Crypt::URandom qw(urandom);
use Encode qw(encode_utf8);
use Errno qw(EAGAIN EINTR);
use Time::HiRes qw(time sleep);
use Developer::Dashboard::GoRoutine qw(
  close_stdin
  process_exited
  spawn
  wait_process
  write_stdin
);
use Developer::Dashboard::WebSocket::ControlChannel;
use Developer::Dashboard::WebSocket::Companion::Environment qw(
  runtime_environment_keys
  windows_child_environment
);

our $VERSION = '6.59';

# new()
# Creates an unstarted WebSocket companion process controller.
# Input: none. Output: a controller with no child process.
sub new {
    my ($class) = @_;
    return bless { pid => undef }, $class;
}

# start($configuration)
# Starts the isolated Perl companion and sends its token-bearing first frame.
# Input: a hash reference of non-secret startup settings. Output: child pid.
sub start {
    my ( $self, $configuration ) = @_;
    die $self->{stop_error} if defined $self->{stop_error};
    die "WebSocket companion cleanup must be retried before another start\n"
      if exists $self->{reaped_exit_status};
    die "WebSocket companion configuration must be a hash reference\n"
      if ref $configuration ne 'HASH';
    die "WebSocket companion is already running\n"
      if defined $self->{pid} && !process_exited( $self->{pid} );
    die "WebSocket companion ready_dir is required\n"
      if !defined $configuration->{ready_dir} || ref $configuration->{ready_dir}
      || !-d $configuration->{ready_dir};
    $configuration = {
        %{$configuration},
        serving_port => _validated_serving_port( $configuration->{serving_port} ),
    };
    my $spawn_options = { stdin_pipe => 1, clear_env => 1 };
    if ( $^O eq 'MSWin32' ) {
        my $system_root = $ENV{SystemRoot} // $ENV{WINDIR};
        die "Windows companion system root is unavailable in the parent environment\n"
          if !defined $system_root || $system_root eq '';
        my $strawberry_root = dirname( dirname( dirname($^X) ) );
        my $strawberry_c_bin = File::Spec->catdir( $strawberry_root, 'c', 'bin' );
        $strawberry_c_bin = undef if !-d $strawberry_c_bin;
        $spawn_options->{env} = windows_child_environment(
            dirname($^X),
            $system_root,
            $strawberry_c_bin,
            $Config::Config{sitearchexp},
            $Config::Config{sitelib},
        );
    }
    else {
        # Keep terminal-directed POSIX signals on the web parent's process
        # group. The companion still shuts down through the owned control pipe.
        $spawn_options->{process_group} = 1;
    }
    my ( $ready_fh, $ready_file ) = tempfile(
        'dd-ws-ready-XXXXXXXX',
        DIR    => $configuration->{ready_dir},
        UNLINK => 0,
    );
    close $ready_fh or die "cannot close WebSocket companion readiness placeholder: $!\n";
    unlink $ready_file or die "cannot prepare WebSocket companion readiness path: $!\n";
    $self->{ready_file} = $ready_file;
    $configuration = { %{$configuration}, ready_file => $ready_file };
    my ( $challenge_fh, $challenge_file ) = tempfile(
        'dd-ws-challenge-XXXXXXXX',
        DIR    => $configuration->{ready_dir},
        UNLINK => 0,
    );
    close $challenge_fh or die "cannot close WebSocket companion challenge placeholder: $!\n";
    unlink $challenge_file or die "cannot prepare WebSocket companion challenge path: $!\n";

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
            '--',
            $challenge_file,
        ],
        $spawn_options,
    );
    die "WebSocket companion spawn returned an invalid process id\n"
      if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    $self->{pid} = $pid;
    my $started = eval {
        my $token = _read_startup_challenge( $challenge_file, $pid, 5 );
        $self->send_message( { type => 'start', token => $token, configuration => $configuration } );
        1;
    };
    if ( !$started ) {
        my $error = $@ || "WebSocket companion startup challenge failed\n";
        unlink $challenge_file if -e $challenge_file;
        eval { $self->stop };
        die $error;
    }
    return $pid;
}

# _read_startup_challenge($path, $pid, $timeout_seconds)
# Waits for the child-generated one-time token and removes its private file.
# Input: challenge path, owned child pid, and positive timeout. Output: a
# 64-character lowercase hexadecimal token, or dies on timeout or bad data.
sub _read_startup_challenge {
    my ( $path, $pid, $timeout_seconds ) = @_;
    die "WebSocket companion challenge path is required\n"
      if !defined $path || ref $path || $path eq '';
    die "WebSocket companion challenge timeout must be positive\n"
      if !defined $timeout_seconds || $timeout_seconds !~ /\A\d+(?:\.\d+)?\z/ || $timeout_seconds <= 0;
    my $deadline = time() + $timeout_seconds;
    while ( time() < $deadline ) {
        if ( -e $path ) {
            open my $fh, '<:raw', $path
              or die "cannot read WebSocket companion challenge file: $!\n";
            local $/;
            my $token = <$fh>;
            close $fh or die "cannot close WebSocket companion challenge file: $!\n";
            unlink $path or die "cannot remove WebSocket companion challenge file: $!\n";
            die "WebSocket companion published a malformed startup challenge\n"
              if !defined $token || $token !~ /\A[0-9a-f]{64}\z/;
            return $token;
        }
        die "WebSocket companion exited before publishing its startup challenge\n"
          if process_exited($pid);
        sleep(0.005);
    }
    die "WebSocket companion startup challenge was not published within $timeout_seconds seconds\n";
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

# stop($shared_deadline)
# Closes the parent-owned control pipe and collects the companion process.
# Input: optional absolute shared stop deadline in seconds since the epoch.
# Output: true on clean exit, or dies with an explicit failure.
sub stop {
    my ( $self, $shared_deadline ) = @_;
    die $self->{stop_error} if defined $self->{stop_error};
    my $pid = $self->{pid};
    return 1 if !defined $pid;

    close_stdin($pid);
    my $deadline = time() + 2;
    if ( defined $shared_deadline ) {
        die "Invalid shared WebSocket companion stop deadline\n"
          if ref $shared_deadline || $shared_deadline !~ /\A\d+(?:\.\d+)?\z/;
        $deadline = $shared_deadline if $shared_deadline < $deadline;
    }
    while ( !process_exited($pid) && time() < $deadline ) {
        sleep(0.01);
    }
    if ( !process_exited($pid) ) {
        die "WebSocket companion $pid remains owned after control-pipe closure; retry stop after it exits\n";
    }

    my $exit = exists $self->{reaped_exit_status}
      ? $self->{reaped_exit_status}
      : wait_process($pid);
    $self->{reaped_exit_status} = $exit;
    if ( defined $self->{ready_file} && -e $self->{ready_file} ) {
        _remove_ready_file( $self->{ready_file} )
          or die "cannot remove WebSocket companion readiness file: $!\n";
    }
    delete $self->{ready_file};
    if ( $exit != 0 ) {
        $self->{stop_error} = "WebSocket companion $pid exited with status $exit; serving teardown was not proven stopped\n";
        die $self->{stop_error};
    }
    delete $self->{reaped_exit_status};
    $self->{pid} = undef;
    return 1;
}

# _remove_ready_file($path)
# Removes one readiness result file, treating a concurrent removal as success.
# Input: readiness file path. Output: true when it is absent, or undef with $!
# describing a non-ENOENT removal failure.
sub _remove_ready_file {
    my ($path) = @_;
    return 1 if unlink $path;
    return 1 if $!{ENOENT};
    return;
}

# run_child()
# Runs the minimal child control loop until its parent closes the private pipe.
# Input: argv[0] is the private challenge path; stdin is the inherited
# parent-to-companion control pipe.
# In control-probe mode, an optional scalar control_eof_file path receives a
# READY record after the startup frame is consumed and an EOF record after the
# parent closes stdin. Output: returns on EOF, or dies on invalid input/I/O.
sub run_child {
    _scrub_child_environment();
    my $challenge_file = shift @ARGV;
    my $expected_token = _publish_startup_challenge($challenge_file);
    my $message = _read_startup_frame( \*STDIN, $challenge_file );
    die "WebSocket companion received no startup configuration\n" if !defined $message;
    die "WebSocket companion startup frame has an unsupported type\n"
      if ( $message->{type} // q{} ) ne 'start'
      || ref $message->{configuration} ne 'HASH';
    _validate_startup_token( $message->{token}, $expected_token );
    undef $expected_token;
    delete $message->{token};
    my $configuration = _filesystem_bytes( $message->{configuration} );
    $configuration->{serving_port} = _validated_serving_port( $configuration->{serving_port} );
    if ( ( $configuration->{mode} // q{} ) eq 'control-probe' ) {
        my $control_eof_file = $configuration->{control_eof_file};
        if ( defined $control_eof_file ) {
            die "WebSocket companion control EOF marker path must be a scalar\n"
              if ref $control_eof_file;
            die "WebSocket companion control EOF marker path must be non-empty\n"
              if !length $control_eof_file;
            die "WebSocket companion control EOF marker path contains a NUL byte\n"
              if index( $control_eof_file, "\0" ) >= 0;
            open my $marker_fh, '>', $control_eof_file
              or die "cannot write WebSocket companion control readiness marker: $!\n";
            print {$marker_fh} "READY\n"
              or die "cannot write WebSocket companion control readiness marker: $!\n";
            close $marker_fh
              or die "cannot close WebSocket companion control readiness marker: $!\n";
        }
        sleep(0.01) while !Developer::Dashboard::GoRoutine::stdin_eof();
        if ( defined $control_eof_file ) {
            open my $marker_fh, '>>', $control_eof_file
              or die "cannot append WebSocket companion control EOF marker: $!\n";
            print {$marker_fh} "EOF\n"
              or die "cannot append WebSocket companion control EOF marker: $!\n";
            close $marker_fh
              or die "cannot close WebSocket companion control EOF marker: $!\n";
        }
        return 0;
    }
    my @runtime_keys = runtime_environment_keys();
    my $runtime_environment = _environment_from_pairs(
        $configuration->{runtime_environment} || [], \@runtime_keys );
    while ( my ( $key, $value ) = each %{$runtime_environment} ) {
        $ENV{$key} = $value;
    }
    $configuration->{command_environment} = _environment_from_pairs(
        $configuration->{command_environment} || [] );
    require Developer::Dashboard::WebSocket;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::Config;
    my $raw = $configuration;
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
    # serving_port is deliberately copied through the framed startup
    # configuration; the child still binds and owns the WebSocket listener.
    $cfg{serving_port} = $raw->{serving_port};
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

# _environment_from_pairs($pairs, $allowlist)
# Decodes and validates base64 byte pairs carried in the private startup frame.
# Input: pair array reference and optional allowed-name array reference.
# Output: environment hash reference; malformed, duplicate, or disallowed names die.
sub _environment_from_pairs {
    my ( $pairs, $allowlist ) = @_;
    die "companion environment pairs must be an array reference\n"
      if ref $pairs ne 'ARRAY';
    die "companion environment allowlist must be an array reference\n"
      if defined $allowlist && ref $allowlist ne 'ARRAY';
    my %allowed = defined $allowlist ? map { $_ => 1 } @{$allowlist} : ();
    my %environment;
    for my $pair ( @{$pairs} ) {
        die "invalid encoded environment pair\n"
          if ref $pair ne 'ARRAY' || @{$pair} != 2;
        my ( $encoded_key, $encoded_value ) = @{$pair};
        die "invalid encoded environment key or value\n"
          if !defined $encoded_key || ref $encoded_key
          || !defined $encoded_value || ref $encoded_value
          || $encoded_key !~ /\A(?:[A-Za-z0-9+\/]{4})*(?:[A-Za-z0-9+\/]{2}==|[A-Za-z0-9+\/]{3}=)?\z/
          || $encoded_value !~ /\A(?:[A-Za-z0-9+\/]{4})*(?:[A-Za-z0-9+\/]{2}==|[A-Za-z0-9+\/]{3}=)?\z/;
        my $key = decode_base64($encoded_key);
        my $value = decode_base64($encoded_value);
        die "invalid decoded environment key or value\n"
          if $key eq '' || $key =~ /[=\0]/ || $value =~ /\0/;
        die "disallowed companion runtime environment key\n"
          if defined $allowlist && !$allowed{$key};
        die "duplicate companion environment key\n" if exists $environment{$key};
        $environment{$key} = $value;
    }
    return \%environment;
}

# _read_startup_frame($handle, $challenge_file)
# Reads the first bounded frame and removes the child challenge on every exit.
# Inputs: control-pipe handle and private challenge path. Output: decoded frame
# or undef on clean EOF; preserves frame errors and reports cleanup failures.
sub _read_startup_frame {
    my ( $handle, $challenge_file ) = @_;
    my ( $message, $read_error );
    my $read_ok = eval {
        $message = _read_frame( $handle, 1 );
        1;
    };
    $read_error = $@ if !$read_ok;

    my $cleanup_error;
    if ( -e $challenge_file || -l $challenge_file ) {
        $cleanup_error = "cannot remove WebSocket companion challenge file after startup read: $!\n"
          if !unlink $challenge_file;
    }
    if ( !$read_ok ) {
        $read_error ||= "WebSocket companion could not read its startup frame\n";
        die $cleanup_error ? $read_error . $cleanup_error : $read_error;
    }
    die $cleanup_error if defined $cleanup_error;
    return $message;
}

# _publish_startup_challenge($path)
# Atomically publishes a private one-time token generated by the operating
# system CSPRNG. Unix files use mode 0600; Windows files use a verified
# owner-only DACL before the token is written. Input: target path supplied by
# the parent. Output: expected token retained until the first frame is checked.
sub _publish_startup_challenge {
    my ($path) = @_;
    die "WebSocket companion challenge path is required\n"
      if !defined $path || ref $path || $path eq '' || index( $path, "\0" ) >= 0;
    my $token = unpack 'H*', urandom(32);
    die "Crypt::URandom returned an invalid WebSocket companion challenge\n"
      if $token !~ /\A[0-9a-f]{64}\z/;
    my ( $fh, $temporary ) = tempfile(
        'dd-ws-challenge-publish-XXXXXXXX',
        DIR    => dirname($path),
        UNLINK => 0,
    );
    if ( !binmode $fh ) {
        my $error = "$!";
        close $fh;
        _fail_startup_challenge_publish(
            $temporary,
            "cannot set WebSocket companion challenge file to raw mode: $error\n",
        );
    }
    if ( $^O eq 'MSWin32' ) {
        my $protected = eval {
            require Developer::Dashboard::Platform;
            Developer::Dashboard::Platform::windows_acl_set_owner_only($temporary);
            my ( $acl_verified, $acl_reason ) =
              Developer::Dashboard::Platform::windows_acl_is_owner_only($temporary);
            $acl_verified
              or die 'Windows owner-only ACL verification failed'
              . ( defined $acl_reason ? " ($acl_reason)" : '' ) . "\n";
            1;
        };
        if ( !$protected ) {
            my $error = $@ || "Windows owner-only ACL could not be verified\n";
            my $close_error;
            if ( !close $fh ) {
                $close_error = "cannot close challenge temp file after ACL failure: $!\n";
            }
            _fail_startup_challenge_publish(
                $temporary,
                "cannot protect WebSocket companion challenge file: $error",
                undef,
                $close_error,
            );
        }
    }
    else {
        chmod 0600, $temporary
          or do {
            my $error = "$!";
            close $fh;
            _fail_startup_challenge_publish(
                $temporary,
                "cannot protect WebSocket companion challenge file: $error\n",
            );
          };
    }
    if ( !print {$fh} $token ) {
        my $error = "$!";
        close $fh;
        _fail_startup_challenge_publish(
            $temporary,
            "cannot write WebSocket companion challenge file: $error\n",
        );
    }
    close $fh or do {
        my $error = "$!";
        _fail_startup_challenge_publish(
            $temporary,
            "cannot close WebSocket companion challenge file: $error\n",
        );
    };
    rename $temporary, $path or do {
        my $error = "$!";
        _fail_startup_challenge_publish(
            $temporary,
            "cannot publish WebSocket companion challenge file: $error\n",
        );
    };
    return $token;
}

# _fail_startup_challenge_publish($temporary, $original_error, $remove, $close_error)
# Removes an unpublished challenge file and fails with all publication and
# cleanup errors. Input: temporary path, original error, and optional remover
# callback and close error for focused tests. Output: never returns; dies with
# clear publication, close, and removal errors.
sub _fail_startup_challenge_publish {
    my ( $temporary, $original_error, $remove, $close_error ) = @_;
    my $removed = defined $remove ? $remove->($temporary) : unlink $temporary;
    my $cleanup_error = $removed ? undef : "$!";
    my $message = defined $original_error && length $original_error
      ? $original_error
      : "WebSocket companion challenge publication failed\n";
    if ( defined $close_error && length $close_error ) {
        $message =~ s/\n\z//;
        $close_error =~ s/\n\z//;
        $message .= "; $close_error\n";
    }
    if ( defined $cleanup_error ) {
        $message =~ s/\n\z//;
        $message .= "; cannot remove temporary WebSocket companion challenge file: $cleanup_error\n";
    }
    die $message;
}

# _validate_startup_token($provided, $expected)
# Refuses missing, malformed, or mismatched first-frame tokens without
# exposing either value. Input: received and child-held tokens. Output: true
# for an exact match, or dies with a value-free protocol error.
sub _validate_startup_token {
    my ( $provided, $expected ) = @_;
    die "WebSocket companion startup token is missing or malformed\n"
      if !defined $provided || ref $provided || $provided !~ /\A[0-9a-f]{64}\z/;
    die "WebSocket companion startup challenge is invalid\n"
      if !defined $expected || ref $expected || $expected !~ /\A[0-9a-f]{64}\z/;
    my $difference = 0;
    for my $index ( 0 .. length($expected) - 1 ) {
        $difference |= ord( substr( $provided, $index, 1 ) )
          ^ ord( substr( $expected, $index, 1 ) );
    }
    die "WebSocket companion startup token did not match its challenge\n" if $difference;
    return 1;
}

# _validated_serving_port($value)
# Validates the public HTTP/HTTPS port carried to the companion's handshake
# policy. Input: optional scalar port value. Output: integer TCP port or undef.
sub _validated_serving_port {
    my ($value) = @_;
    return undef if !defined $value;
    die "WebSocket companion serving port must be a scalar\n" if ref $value;
    die "WebSocket companion serving port must be a valid TCP port\n"
      if $value !~ /\A[0-9]+\z/;
    my $digits = "$value";
    $digits =~ s/\A0+//;
    die "WebSocket companion serving port must be a valid TCP port\n"
      if $digits eq '' || length($digits) > 5 || 0 + $digits > 65535;
    return 0 + $digits;
}

# _filesystem_bytes($value)
# Converts decoded UTF-8 character scalars in companion configuration into the
# raw UTF-8 byte paths used by the parent runtime and Perl filesystem APIs.
# Input: nested hash/array configuration or scalar. Output: a recursively
# copied structure with Unicode character scalars encoded as UTF-8 bytes.
sub _filesystem_bytes {
    my ($value) = @_;
    return encode_utf8($value) if !ref $value && utf8::is_utf8($value);
    return $value if !ref $value;
    if ( ref $value eq 'ARRAY' ) {
        return [ map { _filesystem_bytes($_) } @{$value} ];
    }
    if ( ref $value eq 'HASH' ) {
        my %converted;
        for my $key ( keys %{$value} ) {
            my $converted_key = utf8::is_utf8($key) ? encode_utf8($key) : $key;
            $converted{$converted_key} = _filesystem_bytes( $value->{$key} );
        }
        return \%converted;
    }
    return $value;
}

# publish_ready($path, $result)
# Creates the readiness parent directory when needed, then atomically publishes
# one framed startup result for the parent. Input: private readiness path and
# result hash; output: true after close, or an explicit directory/I/O error.
sub publish_ready {
    my ( $path, $result ) = @_;
    die "WebSocket companion readiness path is required\n"
      if !defined $path || ref $path || $path eq '';
    die "WebSocket companion readiness result must be a hash reference\n"
      if ref $result ne 'HASH';
    my $directory = dirname($path);
    if ( !-d $directory ) {
        my $errors;
        make_path( $directory, { error => \$errors } );
        if ( ref $errors eq 'ARRAY' && @{$errors} ) {
            my @messages;
            for my $error (@{$errors}) {
                if ( ref $error ne 'HASH' ) {
                    push @messages, 'unknown path creation error';
                    next;
                }
                for my $failed_path ( sort keys %{$error} ) {
                    push @messages, $failed_path . ': ' . $error->{$failed_path};
                }
            }
            die "cannot create WebSocket companion readiness directory '$directory': "
              . join( '; ', @messages ) . "\n";
        }
    }
    die "WebSocket companion readiness directory is unavailable or not writable: $directory\n"
      if !-d $directory || !-w $directory;
    my $frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame($result);
    my ( $fh, $temporary ) = tempfile(
        'dd-ws-ready-update-XXXXXXXX',
        DIR    => $directory,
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
# Input: none. Output: nothing; preserves only the explicit Windows runtime
# PATH, Perl library path and system-root bootstrap keys.
sub _scrub_child_environment {
    _scrub_environment_hash( \%ENV, $^O );
    return;
}

# _scrub_environment_hash($environment, $platform)
# Removes every environment entry except the Windows runtime bootstrap keys.
# Inputs are a mutable hash reference and an operating-system name. On Windows,
# PATH, PERL5LIB, SystemRoot and WINDIR matching ignores key case; output is the same hash
# reference containing only those allowed entries, or an empty hash elsewhere.
sub _scrub_environment_hash {
    my ( $environment, $platform ) = @_;
    die "child environment must be a hash reference\n" if ref $environment ne 'HASH';
    die "child environment platform is required\n" if !defined $platform || ref $platform;
    my %keep;
    %keep = map { $_ => 1 } qw(path perl5lib systemroot windir) if $platform eq 'MSWin32';
    delete @{$environment}{ grep { !$keep{ lc $_ } } keys %{$environment} };
    return $environment;
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::WebSocket::Companion - own a private WebSocket companion process

=head1 PURPOSE

This module starts and reaps a separate Perl process over the Dashboard native
process API. The child inherits a private stdin pipe used as the parent's
control channel and exits when the parent closes that pipe. On Windows it
keeps the explicitly constructed Perl and system DLL C<PATH> and configured
Perl site library paths while removing all other inherited environment values,
so installed modules and their native socket objects load as a matching pair
when the serving loop starts. On POSIX the child starts in a private process
group so terminal-directed signals for the web parent do not directly hit the
companion.

=head1 WHY IT EXISTS

Issue 595 moves WebSocket service ownership out of the web parent so the
runtime does not depend on a plain GoRoutine callback or Perl interpreter
threads. The controller centralises child identity and pipe lifetime, and the
child clears inherited environment values before it reads control data. On
Windows it retains only the controlled runtime C<PATH>, C<PERL5LIB>,
C<SystemRoot> and C<WINDIR> entries built for that child, matching those
environment names without regard to letter case as Windows requires. The
parent and child use one shared allowlist for dashboard path roots and
C<DEVELOPER_DASHBOARD_CHECKERS>. The child uses a fully
qualified C<Developer::Dashboard::GoRoutine::stdin_eof> call so loading the
controller does not require every lightweight GoRoutine facade to advertise
that child-only helper as an importable name.

=head1 WHEN TO USE

Use this class when a WebSocket parent must launch or stop its companion
process. Call C<start> once, retain the object that owns the returned child,
and call C<stop> to close the control pipe and collect that exact child.

=head1 HOW TO USE

  my $companion = Developer::Dashboard::WebSocket::Companion->new;
  my $pid = $companion->start({ ready_dir => $paths->temp_root });
  # The parent keeps the control pipe open while the companion is needed.
  $companion->stop;

C<start> waits for the child to atomically publish a private CSPRNG challenge.
On Unix the temporary file is set to mode 0600. On Windows the child applies
and verifies a DACL that grants full control only to the current user before
writing the token; inability to apply or verify that ACL fails startup. The
parent removes the challenge file, then sends the exact token in the first
bounded control frame with the startup settings. The child validates the token
against the value it retained before publishing the challenge and discards it
after the first frame. The token is not placed in process arguments,
environment variables, logs, or later control frames. Startup challenge
publication has a five-second bound and fails loudly when the file is missing
or malformed. The parent then waits for a framed startup result in a private
readiness file.
C<run_child> converts decoded Unicode path fields back to UTF-8 filesystem
bytes before constructing its path registry or touching readiness and registry
files, so parent and child address the same files on non-ASCII home paths.
C<publish_ready> creates and validates the readiness parent directory before
writing an atomic temporary sibling and renaming it into place, including when
the dashboard home path contains non-ASCII characters. C<stop> closes the
pipe and waits for the child. If the child remains alive after the bounded
wait, C<stop> reports the failure while retaining its pid and ownership so the
caller can retry after the child exits. It does not signal a live companion,
because that process may still own command producers. A non-zero exit records
a persistent failed-stop result, so later
C<start> or C<stop> calls repeat the failure instead of treating the companion
as cleanly stopped or launching another generation. It does not signal a
process it did not start. If the child was reaped but readiness-file removal
fails, C<stop> retains that exit result and retries only the cleanup; another
C<start> is refused until cleanup succeeds. This avoids waiting for an already
reaped PID a second time.

The test-only C<control-probe> child mode can accept C<control_eof_file> in
its startup configuration. After consuming the startup frame, it writes
C<READY> to that file before waiting for the parent pipe to close. It appends
C<EOF> only after C<stdin_eof> observes the closed pipe, allowing the process
lifecycle pin to distinguish delivered EOF from termination after a timeout.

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
