#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 27;
use Errno qw(EACCES);
use Time::HiRes qw(time sleep);

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::GoRoutine qw(close_stdin process_exited spawn wait_process write_stdin);
use Developer::Dashboard::WebSocket::Companion;
use Developer::Dashboard::WebSocket::ControlChannel;

my $publication_error = eval {
    Developer::Dashboard::WebSocket::Companion::_fail_startup_challenge_publish(
        'private-challenge.tmp',
        "original challenge publication failure\n",
        sub { $! = EACCES; return 0 },
    );
    1;
};
ok( !$publication_error, 'failed temporary-file cleanup keeps publication failure fatal' );
like( $@, qr/original challenge publication failure/,
    'temporary cleanup failure preserves the original publication error' );
like( $@, qr/cannot remove temporary WebSocket companion challenge file/,
    'temporary cleanup failure is included in the surfaced error' );

my $challenge = 'a' x 64;
my $valid_token = eval {
    Developer::Dashboard::WebSocket::Companion::_validate_startup_token( $challenge, $challenge );
    1;
};
ok( $valid_token, 'the exact child-generated startup token is accepted' );
my $missing_token = eval {
    Developer::Dashboard::WebSocket::Companion::_validate_startup_token( undef, $challenge );
    1;
};
ok( !$missing_token, 'a missing startup token is rejected' );
my $wrong_token = eval {
    Developer::Dashboard::WebSocket::Companion::_validate_startup_token( 'b' x 64, $challenge );
    1;
};
ok( !$wrong_token, 'a different well-formed startup token is rejected' );

my $unowned = Developer::Dashboard::WebSocket::Companion->new;
my $unowned_sent = eval { $unowned->send_message( { type => 'command', command => 'd2.ws.status' } ); 1 };
ok( !$unowned_sent, 'an unstarted controller cannot submit a control command' );
like( $@, qr/is not running/i, 'an unowned command attempt fails with an explicit process-ownership error' );

my $scratch = tempdir( CLEANUP => 1 );
my $rejected_log = File::Spec->catfile( $scratch, 'rejected-first-frame.log' );
my $library = File::Spec->catdir( $Bin, '..', 'lib' );
my $rejected_challenge = File::Spec->catfile( $scratch, 'rejected-first-frame.challenge' );
my $rejecting_child = spawn(
    [ $^X, "-I$library", '-MDeveloper::Dashboard::WebSocket::Companion',
      '-e', 'Developer::Dashboard::WebSocket::Companion::run_child()', '--', $rejected_challenge ],
    { stdin_pipe => 1, stdout => $rejected_log, stderr => $rejected_log },
);
ok( defined $rejecting_child && $rejecting_child =~ /\A[1-9][0-9]*\z/,
    'the isolated child is launched with a dedicated parent-to-child stdin pipe' );
my $challenge_deadline = time() + 5;
while ( time() < $challenge_deadline && !-f $rejected_challenge ) {
    sleep 0.01;
}
ok( -f $rejected_challenge, 'the child publishes its private startup challenge before reading the first frame' );
my @challenge_stat = stat($rejected_challenge);
is( $challenge_stat[2] & 0777, 0600, 'the startup challenge file is private to its owner' );
unlink $rejected_challenge or die "cannot remove rejected-first-frame challenge: $!";
my $unowned_frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame(
    { type => 'command', command => 'd2.ws.status' },
);
my $written = write_stdin( $rejecting_child, $unowned_frame );
is( $written, length($unowned_frame), 'the unowned command-shaped first frame reaches the child pipe' );
close_stdin($rejecting_child);
my $rejected_exit = wait_process($rejecting_child);
ok( defined $rejected_exit && $rejected_exit != 0,
    'the companion refuses a command-shaped frame instead of accepting it as startup' );
my $rejected_output = _read_file($rejected_log);
like( $rejected_output, qr/startup frame has an unsupported type/,
    'the first-frame refusal identifies the unsupported control message' );

my $truncated_log = File::Spec->catfile( $scratch, 'truncated-first-frame.log' );
my $truncated_challenge = File::Spec->catfile( $scratch, 'truncated-first-frame.challenge' );
my $truncated_child = spawn(
    [ $^X, "-I$library", '-MDeveloper::Dashboard::WebSocket::Companion',
      '-e', 'Developer::Dashboard::WebSocket::Companion::run_child()', '--', $truncated_challenge ],
    { stdin_pipe => 1, stdout => $truncated_log, stderr => $truncated_log },
);
ok( defined $truncated_child && $truncated_child =~ /\A[1-9][0-9]*\z/,
    'the truncated-frame child starts with its own inherited pipe' );
my $truncated_deadline = time() + 5;
while ( time() < $truncated_deadline && !-f $truncated_challenge ) {
    sleep 0.01;
}
ok( -f $truncated_challenge, 'the truncated-frame child publishes its challenge' );
my $partial_frame = pack( 'N', 32 ) . '{"type":"start"';
my $partial_written = write_stdin( $truncated_child, $partial_frame );
is( $partial_written, length($partial_frame), 'the test writes an incomplete first frame' );
close_stdin($truncated_child);
my $truncated_exit = wait_process($truncated_child);
ok( defined $truncated_exit && $truncated_exit != 0, 'the truncated first frame fails loudly' );
like( _read_file($truncated_log), qr/control frame was truncated/,
    'the original framing error remains visible after challenge cleanup' );
ok( !-e $truncated_challenge, 'a truncated first frame removes the challenge file' );

my $missing_token_exit = _reject_startup_frame(
    $library,
    File::Spec->catfile( $scratch, 'missing-token.log' ),
    { type => 'start', configuration => { mode => 'control-probe' } },
);
ok( defined $missing_token_exit && $missing_token_exit != 0,
    'the companion refuses a startup frame that omits its unguessable token' );

my $invalid_token_exit = _reject_startup_frame(
    $library,
    File::Spec->catfile( $scratch, 'invalid-token.log' ),
  { type => 'start', token => 'known-and-short', configuration => { mode => 'control-probe' } },
);
ok( defined $invalid_token_exit && $invalid_token_exit != 0,
    'the companion refuses a startup frame with a malformed token' );

my $ready_marker = File::Spec->catfile( $scratch, 'owned-control-ready.txt' );
my $owned = Developer::Dashboard::WebSocket::Companion->new;
END { eval { $owned->stop } if defined $owned }
my $owned_pid = $owned->start(
    { mode => 'control-probe', ready_dir => $scratch, control_eof_file => $ready_marker },
);
ok( defined $owned_pid && $owned_pid =~ /\A[1-9][0-9]*\z/ && $owned_pid != $$,
    'a caller can operate a distinct companion it started and owns' );
opendir my $scratch_dir, $scratch or die "cannot inspect control-probe directory: $!";
my @challenge_files = grep { /\Add-ws-challenge-/ } readdir $scratch_dir;
closedir $scratch_dir or die "cannot close control-probe directory: $!";
is( scalar @challenge_files, 0, 'successful startup removes its private challenge file' );
my $ready_deadline = time() + 5;
while ( time() < $ready_deadline && !-e $ready_marker ) {
    sleep 0.01;
}
my $ready_record = _read_file($ready_marker);
ok( defined $ready_record && $ready_record eq "READY\n" && !process_exited($owned_pid),
    'the owned child consumes its first start frame and stays alive while the private pipe is open' );
my $stopped = $owned->stop;
is( _read_file($ready_marker), "READY\nEOF\n",
    'closing the owner pipe delivers EOF and shuts down the companion' );
ok( $stopped, 'the exact owned companion is reaped after pipe closure' );

sub _read_file {
    my ($path) = @_;
    return undef if !defined $path || !-f $path;
    open my $fh, '<', $path or die "cannot read '$path': $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "cannot close '$path': $!";
    return $content;
}

sub _reject_startup_frame {
    my ( $library, $log, $message ) = @_;
    my $challenge_file = $log . '.challenge';
    my $child = spawn(
        [ $^X, "-I$library", '-MDeveloper::Dashboard::WebSocket::Companion',
          '-e', 'Developer::Dashboard::WebSocket::Companion::run_child()', '--', $challenge_file ],
        { stdin_pipe => 1, stdout => $log, stderr => $log },
    );
    die "cannot spawn startup-token probe child\n" if !defined $child;
    my $deadline = time() + 5;
    while ( time() < $deadline && !-f $challenge_file ) {
        sleep 0.01;
    }
    die "startup-token probe child did not publish its challenge\n" if !-f $challenge_file;
    open my $challenge_fh, '<:raw', $challenge_file
      or die "cannot read startup-token probe challenge: $!";
    local $/;
    my $challenge = <$challenge_fh>;
    close $challenge_fh or die "cannot close startup-token probe challenge: $!";
    unlink $challenge_file or die "cannot remove startup-token probe challenge: $!";
    die "startup-token probe child published a malformed challenge\n"
      if !defined $challenge || $challenge !~ /\A[0-9a-f]{64}\z/;
    my $frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame($message);
    my $written = write_stdin( $child, $frame );
    die "cannot write complete startup-token probe frame\n"
      if !defined $written || $written != length($frame);
    close_stdin($child);
    return wait_process($child);
}

__END__

=head1 NAME

t/1259-issue595-control-caller.t - pin private control caller ownership

=head1 PURPOSE

This test checks that Issue 595 companion control messages travel through the
owner's inherited stdin pipe, that an unstarted controller cannot send a
command, and that the child requires its one-time CSPRNG challenge in the
first C<start> frame. It checks acceptance of the exact challenge and refusal
of missing, malformed, and command-shaped frames.

=head1 WHY IT EXISTS

The companion must not expose a tokenless localhost command listener. The
child publishes a private challenge with restrictive permissions; the parent
returns it in the first framed startup message, and the child compares it with
the value held in memory. The token is absent from arguments and environment
variables and is not repeated in later frames. A loopback address or a
command-shaped record is not proof that the caller owns the control channel.
The process controller must retain the private parent-to-child pipe and
first-frame startup protocol.

=head1 WHEN TO USE

Run this pin when changing companion control startup, message ownership, or
the process pipe boundary. The Linux-only production listener inspection
remains covered by C<t/1245-issue595-control-pipe.t>.

=head1 HOW TO USE

  d2 exec prove -blv t/1259-issue595-control-caller.t

The test launches isolated children with the native process API, checks
missing and malformed token refusal, then uses the public companion controller
in C<control-probe> mode to prove that a valid challenge travels in the
startup frame and that closing the owned pipe delivers EOF. It does not open
a TCP control port or contact an external service.

=head1 WHAT USES IT

The test pins the contract used by
C<Developer::Dashboard::WebSocket::Companion> and
C<Developer::Dashboard::WebSocket::ControlChannel>. The controller owns the
child stdin pipe; the child accepts a C<start> frame first and exits when the
parent closes that pipe.

=head1 EXAMPLES

Run only the cross-platform caller-ownership pin:

  d2 exec prove -blv t/1259-issue595-control-caller.t

Run the Linux production socket inspection separately when Linux procfs and
C<lsof> are available:

  d2 exec prove -blv t/1245-issue595-control-pipe.t

=head1 LIMITS

This pin exercises controller ownership and startup-frame refusal on platforms
supported by the native spawn and pipe APIs. It does not inspect operating
system listener tables; C<t/1245-issue595-control-pipe.t> owns the Linux proof
that the production companion has no TCP control listener. It does not change
or replace the WebSocket authentication gate.

=cut
