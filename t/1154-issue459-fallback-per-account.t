use strict;
use warnings;
use utf8;
use File::Spec;
use File::Temp qw(tempdir);
use Fcntl ();
use FindBin qw($RealBin);
use Test::More;
use JSON::XS ();

use lib 'lib';

use Developer::Dashboard::GoRoutine qw(spawn terminate_process wait_process process_running);

# Issue 459 pins: two accounts without a passwd home
# must each be able to start, on the single-instance
# fallback.
#
# Issue 436's apparatus resolves the instance lock
# under the account's passwd home, and falls back to
# a fixed system path where no passwd home exists.
# At the head this file pins against, the fallback
# is one fixed path for every such account: the
# first account's start creates the lock and the
# arbiter under its own ownership, and a second
# passwd-less account's start dies at the arbiter
# open, before its service stands. The pins stage
# the acceptance shape itself: two dropped-uid
# accounts with no passwd entry, sharing the
# fallback root, starting in turn - both starts
# complete, each with its own arbiter - and a third
# start for the first account, which must still
# yield, so the per-account ruling survives the
# fix: one account, one instance, and the fallback
# never derived from the caller's temp directory
# (each child starts under a different TMPDIR and
# the same account must resolve the same lock).
#
# The staging needs privilege to drop to the two
# accounts, so it runs where the suite runs as
# root, in t/1144's manner; elsewhere it skips.
# The children write their own verdicts, in the
# same manner: premise first (the dropped account
# truly has no passwd home), then the lock path the
# start resolved, its outcome, and its arbiter.
#
# A fourth subtest judges the claim's other end:
# the production foreground worker completes the
# record the runner's marker opens, at the path
# the worker itself resolves. Staged with the real
# worker (a byte-identical copy, with the module
# tree staged readable, since the account cannot
# read the repository), it fails at the head this
# file pins against on the split resolution: the
# worker opens the arbiter at the old shared path,
# reads an empty record there, judges itself
# superseded and ends - so the start unwinds and
# no record completes at the runner's path.

my $repo = File::Spec->catdir( $RealBin, '..' );

# The staging accounts are picked at run time,
# inside the skip block below - never at load, so
# the file reaches its platform skip on a leg
# whose Perl lacks the lookups this staging needs.
# A uid qualifies with no passwd entry and no
# process standing under it, and is then RESERVED:
# an exclusive-create reservation file in the
# shared root, held for the run's life, so two
# runs of this file can never select the same
# account and contend on its lock. Eligibility is
# rechecked after the reservation is acquired.
# Artefacts already standing at a reserved uid's
# keyed paths are a finished claim's residue - no
# process stands under the uid - and the run
# clears them at selection, as its cleanup would.
my @uids;
my @reservations;
sub _busy_uids {
    my %busy;
    for my $stat ( glob('/proc/[0-9]*/status') ) {
        open my $fh, '<', $stat or next;
        while (<$fh>) {
            if (/\AUid:\s+([0-9]+)/) { $busy{$1} = 1; last; }
        }
        close $fh;
    }
    return \%busy;
}
sub _pick_uids {
    my $busy = _busy_uids();
    for my $uid ( 31000 .. 31999 ) {
        next if $busy->{$uid};
        next if getpwuid($uid);
        my $reservation = "/tmp/.developer-dashboard-system-menu-$uid.reserved";
        sysopen my $rfh, $reservation, Fcntl::O_WRONLY() | Fcntl::O_CREAT() | Fcntl::O_EXCL()
          or next;
        close $rfh;
        push @reservations, $reservation;
        my $recheck = _busy_uids();
        if ( $recheck->{$uid} || getpwuid($uid) ) {
            unlink $reservation;
            pop @reservations;
            next;
        }
        if ( _claim_is_live("/tmp/.developer-dashboard-system-menu-$uid.lock") ) {
            unlink $reservation;
            pop @reservations;
            next;
        }
        unlink "/tmp/.developer-dashboard-system-menu-$uid.lock",
          "/tmp/.developer-dashboard-system-menu-$uid.lock-arbiter";
        push @uids, $uid;
        return if @uids == 2;
    }
    return;
}
END {
    unlink @reservations if @reservations;
}

sub _wait_for_file {
    my ( $path, $seconds ) = @_;
    my $tries = int( $seconds / 0.05 );
    for ( 1 .. $tries ) {
        return 1 if -f $path;
        select undef, undef, undef, 0.05;
    }
    return -f $path ? 1 : 0;
}

# A claim is live while the record at its lock
# path names a process that still stands - a
# worker record or a spawning marker alike. A
# live claim is never this run's to clear, whoever
# owns its files.
sub _claim_is_live {
    my ($lock_path) = @_;
    return 0 unless -f $lock_path;
    open my $fh, '<', $lock_path or return 0;
    local $/;
    my $record = <$fh> // '';
    close $fh;
    return 0 unless $record =~ /\A(?:spawning )?([0-9]+)/;
    return process_running($1) ? 1 : 0;
}

# The fallback artefacts in the shared root belong
# to the test accounts alone; the suite runs as
# root here, so it clears them before and after -
# by claim identity, not by name alone: an
# artefact whose claim still stands is left
# standing, its arbiter with it.
sub _clean_fallback_root {
    for my $path ( glob('/tmp/.developer-dashboard-system-menu*') ) {
        next if $path =~ /\.reserved\z/;
        my $owner = ( stat $path )[4];
        next unless defined $owner
          && ( $owner == $uids[0] || $owner == $uids[1] );
        my $lock = $path =~ /-arbiter\z/ ? substr( $path, 0, -8 ) : $path;
        next if _claim_is_live($lock);
        unlink $path;
    }
    return;
}

my $child_script;
sub _write_child_script {
    my ($dir) = @_;
    $child_script = File::Spec->catfile( $dir, 'account-start.pl' );
    open my $fh, '>', $child_script or die "Unable to write child '$child_script': $!";
    print {$fh} <<'CHILD' or die "Unable to write child '$child_script': $!";
use strict;
use warnings;
use File::Spec;
use POSIX ();
use JSON::XS ();
my ( $uid, $state_dir, $result_path, $tmpdir, $repo, $mode, $ctl_dir ) = @ARGV;
require Developer::Dashboard::Platform;
require Developer::Dashboard::SystemMenu::Runner;

# The runner spawns the worker with this process's
# include paths; the worker runs at the dropped
# account and cannot read the repository tree, and
# needs nothing beyond the core library - so the
# repository paths and the caller's PERL5LIB come
# off before the drop, now that the modules stand
# loaded. In real mode the worker is the production
# foreground worker, which needs the product
# modules: it is staged a readable copy of them
# (and of its own script, byte for byte) under the
# state directory before the drop, and finds them
# through PERL5LIB there.
my $repo_lib = File::Spec->catdir( $repo, 'lib' );
@INC = grep { $_ ne $repo_lib && $_ !~ /\A\Q$repo\E/ } @INC;
if ( $mode eq 'real' ) {

    # The privileged copies run under a parent only
    # root can write: a root staging directory of
    # this child's own. The finished tree is moved
    # into the account's directory and given to the
    # account only when the copies are done, so the
    # selected account - and any workload standing
    # under it - never holds the parent while root
    # is writing into it.
    require File::Temp;
    my $stage_root = File::Temp::tempdir( 'dd459-stage-XXXXXX', DIR => '/tmp', CLEANUP => 1 );
    my $stage = File::Spec->catdir( $stage_root, 'stage' );
    mkdir $stage or die "stage: $!";
    system( 'cp', '-r', $repo_lib, File::Spec->catdir( $stage, 'lib' ) ) == 0
      or die "stage lib failed";
    system( 'cp', '-r', File::Spec->catdir( $repo, 'blib', 'arch' ),
            File::Spec->catdir( $stage, 'arch' ) ) == 0
      or die "stage arch failed";
    system( 'cp', File::Spec->catfile( $repo, 'share', 'private-cli', '_dashboard-core' ),
            File::Spec->catfile( $stage, '_dashboard-core' ) ) == 0
      or die "stage core failed";

    # The bundle looks for its native helper beside
    # itself, and on a leg whose build carries none
    # the worker dies at its menu stage the moment
    # it has published - racing the start's own
    # validation of the completed claim, which then
    # yields on a genuinely dead worker. Where no
    # helper stands, stage a mute executable stub
    # there instead: it takes the helper's place for
    # liveness only, so the worker survives its menu
    # stage and the start's outcome judges the
    # claim, not the race.
    my $stub = File::Spec->catfile(
        $stage, 'arch', 'auto', 'Developer', 'Dashboard', 'system_menu_helper' );
    if ( !-e $stub ) {
        open my $sfh, '>', $stub or die "stub: $!";
        print {$sfh} "#!/bin/sh\nexec cat > /dev/null\n";
        close $sfh or die "stub close: $!";
        chmod 0755, $stub or die "stub chmod: $!";
    }
    my @perl5lib = ( File::Spec->catdir( $stage, 'lib' ),
                     File::Spec->catdir( $stage, 'arch' ) );
    my $extra = 0;
    for my $dir ( split /:/, $ENV{PERL5LIB} // '' ) {
        next if $dir eq '';
        $extra++;
        my $copy = File::Spec->catdir( $stage, "perl5-$extra" );
        system( 'cp', '-r', $dir, $copy ) == 0 or die "stage perl5 failed";
        push @perl5lib, $copy;
    }
    # The copies stay root-owned - the staging
    # lends the worker the trees the suite itself
    # runs under, it does not transfer them to the
    # account - and are made readable throughout,
    # which is the lending itself: nothing outside
    # those trees is ever copied, and nothing in
    # them changes hands.
    system( 'chmod', '-R', 'a+rX', $stage ) == 0 or die "stage chmod failed";
    my $placed = File::Spec->catdir( $state_dir, 'stage' );
    rename $stage, $placed or die "stage move: $!";
    $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER}
      = File::Spec->catfile( $placed, '_dashboard-core' );
    $ENV{PERL5LIB} = join ':', map { my $p = $_; $p =~ s/\A\Q$stage\E/$placed/; $p } @perl5lib;
}
else {
    delete $ENV{PERL5LIB};
}
POSIX::setuid($uid) or die "setuid: $!";
$> == $uid or die "the privilege drop did not take effect";
delete $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};
$ENV{TMPDIR} = $tmpdir;
$ENV{HOME} = $state_dir;

my %result;
$result{premise} = defined Developer::Dashboard::Platform::passwd_home_directory($>)
  ? 'failed' : 'ok';

my $worker = File::Spec->catfile( $state_dir, 'fake-menu-worker.pl' );
if ( $mode ne 'real' ) {
open my $wfh, '>', $worker or die "worker: $!";
print {$wfh} <<'WORKER' or die "worker: $!";
use strict;
use warnings;
my ($state_dir) = @ARGV;
local $/;
my $json = <STDIN>;
$SIG{TERM} = sub { exit 0; };
$SIG{INT} = $SIG{TERM};
my $entered_tmp = "$state_dir/entered.json.tmp-$$";
open my $fh, '>', $entered_tmp or die "fake worker cannot record entry: $!";
print {$fh} $json;
close $fh or die "fake worker cannot close entry file: $!";
rename $entered_tmp, "$state_dir/entered.json"
  or die "fake worker cannot publish entry file: $!";
while (1) { sleep 1; }
WORKER
close $wfh or die "worker close: $!";
}

my $config = { collectors => [
    { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "\x{2705}" } },
] };
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config   => $config,
    platform => 'macos',
    store    => Local::SystemMenuTestStore->new,
    ( $mode eq 'real' ? () : ( worker_command => [ $^X, $worker, $state_dir ] ) ),
);
$result{lock} = $runner->_instance_lock_path;
my $pid = eval { $runner->start };
my $err = $@ || '';
if ($pid) {
    $result{outcome} = "started $pid";
}
elsif ( $err eq '' ) {
    $result{outcome} = 'yielded';
}
else {
    $err =~ s/\s+/ /g;
    $result{outcome} = "died $err";
}
my $arbiter = $result{lock} . '-arbiter';
$result{arbiter_owner} = -f $arbiter ? ( stat $arbiter )[4] : 'none';
if ( $mode eq 'real' ) {
    select undef, undef, undef, 3.0;
    my $record = '';
    if ( open my $lfh, '<', $result{lock} ) {
        local $/;
        $record = <$lfh> // '';
        close $lfh;
    }
    $result{record_state} = $record eq '' ? 'missing'
      : $record =~ /\Aspawning / ? 'spawning' : 'completed';
    my $items_file = $runner->{items_file};
    $result{items_standing}
      = defined $items_file && -f $items_file ? 'yes' : 'no';
    $result{old_arbiter}
      = -f '/tmp/.developer-dashboard-system-menu.lock-arbiter' ? 'yes' : 'no';
    $result{old_lock}
      = -f '/tmp/.developer-dashboard-system-menu.lock' ? 'yes' : 'no';
}
my $publish_result = sub {
    my $result_tmp = "$result_path.tmp-$$";
    open my $rfh, '>', $result_tmp or die "result: $!";
    print {$rfh} "$_=$result{$_}\n" for sort keys %result;
    close $rfh or die "result close: $!";
    rename $result_tmp, $result_path or die "result publish: $!";
};
$publish_result->();
if ($pid) {
    my $shutdown;
    for ( 1 .. 600 ) {
        if ( -f File::Spec->catfile( $ctl_dir, 'stop' ) ) {
            $shutdown = $runner->stop ? 'confirmed' : 'unconfirmed';
            last;
        }
        select undef, undef, undef, 0.2;
    }
    if ( !defined $shutdown ) {
        $shutdown = $runner->stop ? 'confirmed' : 'unconfirmed';
    }

    # Termination and its confirmation stay here, in
    # the child that owns the worker: the runner's
    # stop signals the worker while the parent-child
    # relationship stands, confirms the exit, and
    # clears the claim only on that confirmation.
    # The outcome is reported as a result field; the
    # parent reads the report and signals nothing.
    # An unconfirmed shutdown is reported as such -
    # the runner leaves the claim standing, and the
    # parent's identity-bound cleanup preserves it.
    $result{shutdown} = $shutdown;
    $publish_result->();
    my $report_file = $shutdown eq 'confirmed' ? 'stopped' : 'stop-unconfirmed';
    open my $sfh, '>', File::Spec->catfile( $state_dir, $report_file )
      or die "shutdown report: $!";
    print {$sfh} "$shutdown\n";
    close $sfh or die "shutdown report close: $!";
}
exit 0;

package Local::SystemMenuTestStore;
sub new { bless {}, shift }
sub list_indicators {
    return (
        { name => 'build', icon => "\x{2705}", status => 'ok' },
    );
}
1;
CHILD
    close $fh or die "Unable to close child '$child_script': $!";
    return;
}

my @children;
my @account_tmpdirs;
sub _start_account {
    my ( $uid, $tag, $mode ) = @_;
    $mode ||= 'fake';

    # The account's directories are this run's alone:
    # created exclusively by tempdir, kept at their
    # created 0700, and chowned to the account - so
    # no other local user can enter them, plant a
    # link in them, or swap what the privileged
    # staging put there, and no permission is ever
    # changed at a predictable path.
    my $dir = tempdir( "dd459-$tag-XXXXXX", DIR => '/tmp', CLEANUP => 1 );
    chown $uid, -1, $dir or die "Unable to give the account dir to its account: $!";
    my $tmpdir = tempdir( "dd459-tmp-$tag-XXXXXX", DIR => '/tmp', CLEANUP => 1 );
    chown $uid, -1, $tmpdir or die "Unable to give the account temp dir to its account: $!";
    push @account_tmpdirs, $tmpdir;

    # The stop signal lives apart, in a root-owned
    # directory the account can traverse but never
    # write: the account polls a known path inside
    # it, and root's write opens that path in a
    # directory only root can write - nothing the
    # account or a workload under it plants can
    # redirect the write.
    my $ctl = tempdir( "dd459-ctl-$tag-XXXXXX", DIR => '/tmp', CLEANUP => 1 );
    chmod 0711, $ctl or die "Unable to open the control dir: $!";
    my $result_path = File::Spec->catfile( $dir, 'result' );
    my $child_pid = spawn(
        [ $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch",
          $child_script, $uid, $dir, $result_path, $tmpdir, $repo, $mode, $ctl ],
        {},
    );
    push @children, $child_pid;
    my %result;
    if ( _wait_for_file( $result_path, 30 ) ) {
        open my $in, '<', $result_path or die "Unable to read result '$result_path': $!";
        while (<$in>) {
            chomp;
            my ( $k, $v ) = split /=/, $_, 2;
            $result{$k} = $v;
        }
        close $in;
    }
    $result{dir} = $dir;
    $result{ctl} = $ctl;
    $result{child_pid} = $child_pid;
    return \%result;
}

sub _stop_account {
    my ($account) = @_;
    open my $fh, '>', File::Spec->catfile( $account->{ctl}, 'stop' ) or return;
    print {$fh} "stop\n";
    close $fh;

    # The parent signals nothing. Termination and
    # shutdown confirmation belong wholly to the
    # child, which owns the worker: the child stops
    # it while the relationship stands and reports
    # the outcome as a result field, with the
    # stopped file standing for a confirmed shutdown
    # and the stop-unconfirmed file for one it could
    # not confirm. The verdict's outcome field is a
    # report here, never a target: no process number
    # it names is consulted or signalled by the
    # parent, so a foreign or recycled number cannot
    # be aimed by it. An unconfirmed shutdown is
    # reported, not forced - the claim stands, and
    # the identity-bound cleanup preserves it.
    my $stopped_file      = File::Spec->catfile( $account->{dir}, 'stopped' );
    my $unconfirmed_file  = File::Spec->catfile( $account->{dir}, 'stop-unconfirmed' );
    for ( 1 .. 400 ) {
        last if -f $stopped_file || -f $unconfirmed_file;
        select undef, undef, undef, 0.05;
    }
    wait_process( $account->{child_pid} );

    my $result_path = File::Spec->catfile( $account->{dir}, 'result' );
    if ( open my $in, '<', $result_path ) {
        while (<$in>) {
            chomp;
            my ( $k, $v ) = split /=/, $_, 2;
            $account->{$k} = $v if defined $k && $k eq 'shutdown';
        }
        close $in;
    }
    $account->{shutdown} = 'unconfirmed' if -f $unconfirmed_file;
    if ( ( $account->{shutdown} // '' ) eq 'unconfirmed' ) {
        diag 'issue 459 staging: the child could not confirm the worker shutdown; '
          . 'the claim is preserved for identity-bound cleanup';
    }
    return;
}

SKIP: {
    skip 'the dropped-account staging is POSIX only', 5 if $^O eq 'MSWin32';
    skip 'the dropped-account staging needs a root suite', 5 if $> != 0;
    _pick_uids();
    skip 'no two unreserved accounts could be picked on this machine', 5 if @uids < 2;

    my $script_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    chmod 0755, $script_dir or die "Unable to open script dir: $!";
    _write_child_script($script_dir);
    _clean_fallback_root();

    my ( $first, $second );
    subtest 'the first passwd-less account starts on the fallback' => sub {
        $first = _start_account( $uids[0], 'a' );
        is( $first->{premise}, 'ok',
            'premise: the first account has no passwd home' );
        like( $first->{outcome} // '', qr/\Astarted [0-9]+\z/,
            'the first start completes and stands its worker' );
        ok( _wait_for_file( File::Spec->catfile( $first->{dir}, 'entered.json' ), 10 ),
            'the first account\'s worker enters' );
        is( $first->{arbiter_owner}, $uids[0],
            'the first account holds its own arbiter' );
    };

    subtest 'the second passwd-less account starts beside the first' => sub {
        $second = _start_account( $uids[1], 'b' );
        is( $second->{premise}, 'ok',
            'premise: the second account has no passwd home' );
        like( $second->{outcome} // '', qr/\Astarted [0-9]+\z/,
            'the second start completes beside the first - it does not die at the first account\'s arbiter' );
        ok( _wait_for_file( File::Spec->catfile( $second->{dir}, 'entered.json' ), 10 ),
            'the second account\'s worker enters' );
        isnt( $second->{lock} // '', $first->{lock} // '',
            'the second account resolves its own lock, not the first account\'s' );
        is( $second->{arbiter_owner}, $uids[1],
            'the second account holds its own arbiter' );
    };

    subtest 'the same account still stands only one instance on the fallback' => sub {
        my $again = _start_account( $uids[0], 'a2' );
        is( $again->{lock} // '', $first->{lock} // '',
            'the same account under another temp directory resolves the same lock - the fallback is never temp-derived' );
        is( $again->{outcome} // '', 'yielded',
            'a second start for the same account yields, as the per-account ruling stands' );
        wait_process( $again->{child_pid} );
        _stop_account($first) if $first;
        _stop_account($second) if $second;
        _clean_fallback_root();
    };

    # The claim has two ends: the runner writes the
    # spawning marker, and the production foreground
    # worker completes the record - at the path the
    # worker resolves, under the arbiter it opens.
    # Both ends must resolve the one lock for a
    # passwd-less account, or the worker reads an
    # empty record at the old shared path, judges
    # itself superseded and ends, leaving the shared
    # arbiter standing as the trace of its visit.
    subtest 'both ends of the claim resolve the same lock for a passwd-less account' => sub {
        my $real = _start_account( $uids[0], 'real', 'real' );
        is( $real->{premise}, 'ok',
            'premise: the account has no passwd home' );
        like( $real->{outcome} // '', qr/\Astarted [0-9]+\z/,
            'the start with the production worker completes' );
        is( $real->{record_state}, 'completed',
            'the record at the runner\'s resolved lock stands completed, not left as a spawning marker' );
        is( $real->{items_standing}, 'yes',
            'the worker was not superseded: its items file stands, where a superseded worker removes its own on the way out' );
        is( $real->{old_arbiter}, 'no',
            'the worker opened no arbiter at the old shared path' );
        is( $real->{old_lock}, 'no',
            'no record stands at the old shared lock path' );
        _stop_account($real);
        _clean_fallback_root();
    };

    # The parent's stop is a privileged actor reading
    # an account-published verdict. The verdict may
    # report the start's outcome; it may never aim
    # the parent's signals. Two cells stage the two
    # ways a named PID betrays that: a foreign
    # process still standing, and the account's own
    # worker already reaped by the child that owned
    # it, whose number another process may hold by
    # the time the parent looks. The parent's own
    # process calls are wrapped with a recorder for
    # the length of the subtest, so what the stop
    # consulted and what it signalled are evidence,
    # not inference.
    subtest 'the parent never signals a process the verdict names' => sub {
        my @signal_log;
        my $orig_running = \&main::process_running;
        my $orig_term    = \&main::terminate_process;
        {
            no warnings 'redefine';
            *main::process_running = sub ($) {
                push @signal_log, [ 'running', $_[0] ];
                return $orig_running->(@_);
            };
            *main::terminate_process = sub ($;$) {
                push @signal_log, [ 'term', $_[0] ];
                return $orig_term->(@_);
            };
        }
        my $restore = sub {
            no warnings 'redefine';
            *main::process_running   = $orig_running;
            *main::terminate_process = $orig_term;
        };

        my $fabricate = sub {
            my ($named_pid) = @_;
            my $dir = tempdir( 'dd459-fab-XXXXXX', DIR => '/tmp', CLEANUP => 1 );
            my $ctl = tempdir( 'dd459-fabctl-XXXXXX', DIR => '/tmp', CLEANUP => 1 );
            open my $sfh, '>', File::Spec->catfile( $dir, 'stopped' ) or die "stopped: $!";
            print {$sfh} "stopped\n";
            close $sfh or die "stopped close: $!";
            my $child = spawn( [ $^X, '-e', 'sleep 1' ], {} );
            return {
                dir       => $dir,
                ctl       => $ctl,
                child_pid => $child,
                outcome   => "started $named_pid",
            };
        };

        my $bystander = spawn( [ $^X, '-e', 'sleep 60' ], {} );
        _stop_account( $fabricate->($bystander) );
        my @terms_foreign = grep { $_->[0] eq 'term' && $_->[1] == $bystander } @signal_log;
        is( scalar @terms_foreign, 0,
            'a verdict naming a foreign process is never signalled by the parent' );
        ok( $orig_running->($bystander),
            'the foreign process still stands after the stop' );
        if ( $orig_running->($bystander) ) {
            $orig_term->($bystander);
            wait_process($bystander);
        }

        my $reaped = spawn( [ $^X, '-e', 'exit 0' ], {} );
        wait_process($reaped);
        @signal_log = ();
        _stop_account( $fabricate->($reaped) );
        my @consulted = grep { $_->[1] == $reaped } @signal_log;
        is( scalar @consulted, 0,
            'a verdict naming a reaped process is never consulted for signalling - the number is not the worker any more' );

        $restore->();
    };
}

done_testing();

__END__

=head1 NAME

t/1154-issue459-fallback-per-account.t - pins for the single-instance fallback shared between passwd-less accounts

=head1 PURPOSE

Pin issue 459's acceptance shape: two accounts with
no passwd home, sharing the single-instance
fallback root, can each start their system menu
service - neither start dies at the other's
fallback lock or arbiter, and each holds its own
arbiter - while the per-account ruling stands: the
same account still stands only one instance, and
the fallback is never derived from the caller's
temp directory.

=head1 WHY IT EXISTS

Issue 436's single-instance apparatus resolves its
lock under the account's passwd home and falls back
to a fixed system path where no passwd home
exists. The fallback as built is one fixed path
for every such account, so the first passwd-less
account's arbiter blocks the second's start
outright. These pins stage that shape with two
dropped-uid accounts before the fix, so the
uid-keyed fallback the ticket names is judged
against the failure it removes.

=head1 WHEN TO USE

Run when the instance lock or arbiter path
resolution changes, when the passwd-home resolution
changes, and as part of the issue 459 branch proof
beside issue 436's t/1144 set, which guards the
standing claim shapes.

=head1 HOW TO USE

Run it with prove from the repository root, against
the built tree. The dropped-account staging needs
a root suite on a POSIX platform and two uids with
no passwd entry; where those do not stand, the
file skips its five subtests and says why.

=head1 WHAT USES IT

The issue 459 test branch and the branch proofs
that run the t/ suite, including t/15, which
requires this POD.

=head1 EXAMPLES

    prove -Iblib/lib -Iblib/arch -Ilib t/1154-issue459-fallback-per-account.t

    prove -Iblib/lib -Iblib/arch -Ilib t/1144-issue436-single-menu-instance.t t/1154-issue459-fallback-per-account.t

=cut
