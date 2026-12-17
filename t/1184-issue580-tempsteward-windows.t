use strict;
use warnings;
use Errno qw(EPERM);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

# Issue 580 pins: the product TempSteward judges owner life by
# exit state, never by process-object existence.
#
# On Windows bare kill(0) tests the process object: while any
# handle stands, an exited owner reads alive for ever, its
# directories are never released and the steward leaks (the
# harness twin proved this in proof 1060). Access denied must
# read alive, but denied-is-alive must not drop identity: a
# denied pid whose start time does not match is a recycled pid,
# not the owner (Maya's 544 flag, both directions pinned where
# the leg can stage them).
#
# The registry stands in this file's own temp root, never the
# machine registry.
#
# Residuals, named for Ryan's ruling, never silent: Windows
# recycled-pid identity is unpinned, a real recycle cannot be
# staged deterministically, and creation time from the opened
# handle is Pavel's to close or name with evidence. Windows
# holders are empty by construction (the holder scan is /proc
# only), so a directory still held on Windows is removed
# without ending the holder; that shape is named here, not
# pinned. A POSIX zombie owner reads alive until its parent
# reaps; the ticket says POSIX unchanged.

my $root;
BEGIN {
    $root = File::Temp::tempdir( CLEANUP => 1 );
    $ENV{TMPDIR} = $root;
    $ENV{TMP}    = $root;
    $ENV{TEMP}   = $root;
}

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::Platform::TempSteward ();

my $TS = 'Developer::Dashboard::Platform::TempSteward';
# Only own unreaped children are ever signalled in teardown:
# a waited pid may already be reused, so it leaves this set
# the moment its exit is collected. An unreaped child cannot
# be reused, zombie on POSIX, held handle on Windows.
my %tracked;
END { _stop($_) for keys %tracked; }

sub _spawn_sleeper {
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 180' ],
        { stdin => File::Spec->devnull() } );
    $tracked{$pid} = 1;
    return $pid;
}

sub _wait_until {
    my ( $code, $seconds ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if $code->();
        select undef, undef, undef, 0.05;
    }
    return $code->() ? 1 : 0;
}

# Kill only if still standing, confirm exit inside a bound,
# collect, and forget the pid so teardown can never signal a
# reused one. Returns the confirmation.
sub _stop {
    my ($pid) = @_;
    return 1 if !$pid || !$tracked{$pid};
    my $exited = sub {
        eval { Developer::Dashboard::GoRoutine::process_exited($pid) } ? 1 : 0;
    };
    kill 'KILL', $pid if !$exited->();
    my $confirmed = _wait_until( $exited, 10 );
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) } if $confirmed;
    delete $tracked{$pid};
    return $confirmed;
}

sub _write_entry {
    my ( $dir, $pid ) = @_;
    my $reg = $TS->registry_root;
    make_path($reg);
    my $file = File::Spec->catfile( $reg, "e-issue580-$pid-" . int( rand 1e9 ) );
    open my $fh, '>', $file or die "entry: $!";
    # The product's own percent-1 encoder: a raw path under
    # the format marker would decode a %HH sequence in the
    # temp root as a different directory.
    my $encoded = $TS->can('_encode_entry_value')->($dir);
    print {$fh} "format=percent-1\npath=$encoded\npid=$pid\n";
    close $fh;
    return $file;
}

# --- Controls on every leg ------------------------------------
{
    my $live = _spawn_sleeper();
    ok( $TS->can('_owner_alive')->($live), 'control: a live owner reads alive' );
    ok( _stop($live), 'control premise: the owner exit is confirmed and collected' );
    ok( _wait_until( sub { !$TS->can('_owner_alive')->($live) }, 10 ),
        'control: an exited owner with no handle standing reads dead' );
}

if ( $^O eq 'MSWin32' ) {
    my $api = eval {
        require Win32::API;
        +{
            open  => Win32::API->new( 'kernel32', 'OpenProcess', 'NIN', 'Q' ),
            code  => Win32::API->new( 'kernel32', 'GetExitCodeProcess', 'QP', 'I' ),
            close => Win32::API->new( 'kernel32', 'CloseHandle', 'Q', 'I' ),
            err   => Win32::API->new( 'kernel32', 'GetLastError', '', 'N' ),
        };
    };
    ok( $api && $api->{open}, 'windows premise: kernel32 process query imports' )
      or BAIL_OUT('Win32::API unavailable on the Windows leg is a failure, not a skip');

    my $exit_code = sub {
        my ($handle) = @_;
        my $buf = pack 'L', 0;
        return $api->{code}->Call( $handle, $buf ) ? unpack( 'L', $buf ) : undef;
    };
    # Owner whose handle this test holds open past its exit:
    # the exact 1060 shape, staged for real.
    my $held_owner = sub {
        my $pid    = _spawn_sleeper();
        my $handle = $api->{open}->Call( 0x1000, 0, $pid );
        die "OpenProcess owner failed" if !$handle;
        return ( $pid, $handle );
    };

    {
        my ( $pid, $handle ) = $held_owner->();
        kill 'KILL', $pid;
        ok( _wait_until( sub { ( $exit_code->($handle) // 259 ) != 259 }, 10 ),
            'handle premise: the owner has exited, exit state read from the held handle' );
        ok( kill( 0, $pid ),
            'handle premise: bare kill 0 still sees the process object' );
        ok( !$TS->can('_owner_alive')->($pid),
            'exited owner with a handle standing reads dead, never alive for ever' );

        # Error log of that dead steward is dropped by the sweep.
        my $reg = $TS->registry_root;
        make_path($reg);
        my $err = File::Spec->catfile( $reg, "steward-$pid.err" );
        open my $efh, '>', $err or die $!;
        print {$efh} "dead\n";
        close $efh;
        my $sweep_dir = File::Spec->catdir( $root, 'sweep-owned' );
        make_path($sweep_dir);
        my $entry = _write_entry( $sweep_dir, $pid );
        $TS->can('_sweep')->(undef);
        ok( !-e $err, 'dead steward error log dropped even with a handle standing' );
        ok( !-d $sweep_dir && !-e $entry,
            'sweep releases a dead owner entry and directory with a handle standing' );
        $api->{close}->Call($handle);
        _stop($pid);
    }

    {
        # Whole steward: registered directory released and the
        # steward itself exits, bounded, handle standing.
        my ( $pid, $handle ) = $held_owner->();
        my $dir = File::Spec->catdir( $root, 'owned-dir' );
        make_path($dir);
        _write_entry( $dir, $pid );
        my $steward = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
              '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
              'Developer::Dashboard::Platform::TempSteward::steward_main()' ],
            { env => { %ENV, DD_PRODUCT_STEWARD_CHILD => 1,
                       DD_PRODUCT_STEWARD_OWNER_PID => $pid,
                       DD_PRODUCT_STEWARD_OWNER_STARTTIME => '' },
              stdin => File::Spec->devnull() } );
        $tracked{$steward} = 1;
        select undef, undef, undef, 1;
        ok( -d $dir, 'steward control: a live owner is never released early' );
        kill 'KILL', $pid;
        ok( _wait_until( sub { ( $exit_code->($handle) // 259 ) != 259 }, 10 ),
            'steward premise: owner exited under the held handle' );
        ok( _wait_until( sub { !-d $dir }, 20 ),
            'steward releases the dead owner directory within bounded polls' );
        ok( _wait_until(
                sub { eval { Developer::Dashboard::GoRoutine::process_exited($steward) } },
                20 ),
            'steward itself exits, never leaks polling a dead owner' );
        _stop($steward);
        $api->{close}->Call($handle);
        _stop($pid);
    }

    {
        # Pid 4, the System process, stands on every Windows
        # leg: denied or queryable, it must read alive. No
        # skip, no conditional - a denied-is-dead fix fails
        # here wherever the leg denies the query.
        my $h = $api->{open}->Call( 0x1000, 0, 4 );
        my $e = $h ? 0 : $api->{err}->Call();
        $api->{close}->Call($h) if $h;
        diag( $h ? 'pid 4 queryable on this leg' : "pid 4 query error $e on this leg" );
        ok( $TS->can('_owner_alive')->(4),
            'pid 4 reads alive unconditionally, denied is never a death' );
    }
}
else {
    # POSIX identity controls, unchanged behaviour.
    my $live = _spawn_sleeper();
    my $start = $TS->can('_starttime')->($live);
    SKIP: {
        skip 'no /proc start time on this leg', 2 if !defined $start;
        ok( $TS->can('_owner_alive')->( $live, $start ),
            'posix: matching start time reads alive' );
        ok( !$TS->can('_owner_alive')->( $live, $start + 1 ),
            'posix: a recycled pid, start time moved, is refused' );
    }

    # EPERM, both directions, staged for real. As root, a child
    # drops to nobody and judges a root-owned sleeper; as a
    # normal user, pid 1 is the denied shape where the leg
    # denies it.
    my $probe = File::Spec->catfile( $root, 'eperm-probe.pl' );
    open my $pfh, '>', $probe or die $!;
    print {$pfh} <<'PROBE';
use strict; use warnings; use Errno qw(EPERM); use POSIX ();
my ($pid) = @ARGV;
# Load before dropping: the checkout may not be readable by
# nobody, and the denial under test is the signal, not the file.
require Developer::Dashboard::Platform::TempSteward;
if ( $> == 0 ) { POSIX::setgid(65534); POSIX::setuid(65534); }
my $TS = 'Developer::Dashboard::Platform::TempSteward';
my $k = kill 0, $pid; my $e = $! + 0;
my $start = $TS->can('_starttime')->($pid);
print "eperm=", ( !$k && $e == EPERM ? 1 : 0 ), "\n";
print "start=", ( defined $start ? $start : '' ), "\n";
print "alive=", ( $TS->can('_owner_alive')->($pid) ? 1 : 0 ), "\n";
print "alive_wrong=",
  ( defined $start && $TS->can('_owner_alive')->( $pid, $start + 1 ) ? 1 : 0 ), "\n";
PROBE
    close $pfh;
    my $target = $> == 0 ? $live : 1;
    my $out = File::Spec->catfile( $root, 'eperm.out' );
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch", $probe, $target ],
        { stdout => $out, stderr => $out } );
    $tracked{$child} = 1;
    my $probe_done = _wait_until(
        sub { eval { Developer::Dashboard::GoRoutine::process_exited($child) } }, 20 );
    ok( $probe_done, 'eperm premise: the probe finishes inside its deadline' );
    _stop($child);
    my %r;
    if ( open my $fh, '<', $out ) {
        while (<$fh>) { $r{$1} = $2 if /\A([a-z_]+)=(.*)\n?\z/; }
        close $fh;
    }
    SKIP: {
        skip 'this leg cannot stage a real EPERM owner; residual named on issue 580', 3
          if !$r{eperm};
        ok( $r{eperm}, 'eperm premise: kill 0 is really denied for this owner' );
        ok( $r{alive}, 'denied reads alive: EPERM is never a death' );
        skip 'start time unreadable for the denied pid', 1 if $r{start} eq '';
        ok( !$r{alive_wrong},
            'denied-is-alive keeps identity: a denied recycled pid is still refused' );
    }
    _stop($live);
}

done_testing();

__END__

=head1 NAME

t/1184-issue580-tempsteward-windows.t - issue 580 pins: product TempSteward exit-state liveness

=head1 PURPOSE

Pins owner liveness by exit state: an exited Windows owner with
a handle standing reads dead, its directory is released and the
steward exits; denied reads alive without dropping start-time
identity.

=head1 WHY IT EXISTS

Bare kill(0) on Windows tests the process object, so a dead
owner with a standing handle read alive for ever, leaking the
steward and its directories, the harness twin's proven 1060
hang. POSIX EPERM read dead today, and a naive denied-is-alive
would import the recycled-pid fault.

=head1 WHEN TO USE

Run when changing TempSteward liveness, sweep or steward_main.
The Windows leg runs the handle cells for real; a skip is not a
pass.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1184-issue580-tempsteward-windows.t

=head1 WHAT USES IT

The issue 580 TDD cycle and its branch proof on all legs.

=head1 EXAMPLES

A Windows owner exits while this test holds its handle: bare
kill(0) still sees the object, and the steward must still
release the directory and exit. Expected at master: the handle
cells and the EPERM alive cell fail; controls pass.

=cut
