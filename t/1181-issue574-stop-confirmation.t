#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use Capture::Tiny qw(capture);

use lib 'lib';

use Developer::Dashboard::CLI::RuntimeControl ();

# Issue 574: d2 stop reported rc=0 on the 550 Mac rig while
# the menu foreground and helper stood orphaned. Since 479
# stop_web itself tells the truth (a pid stopped, 0 left
# standing, undef not running) and stop_target carries
# 'left standing' in the result - but the CLI lifecycle
# command returns 0 unconditionally, so a survivor still
# reads as success to every caller, script and user. These
# cells judge the exit code at the RuntimeControl seam with
# a stand-in runtime, exactly as t/26 stages it. The family
# family cells below follow Ryan's c+a ruling of 19 Dec
# 2026: menu stop in the serve close hook, plus proven
# descent captured before the web TERM.

{
    package Test::I574::Runtime;

    sub new {
        my ( $class, %args ) = @_;
        return bless { result => $args{result} }, $class;
    }
    sub stop_progress_tasks    { return [] }
    sub restart_progress_tasks { return [] }
    sub stop_target            { return $_[0]->{result} }
    sub restart_target         { return $_[0]->{result} }
}

{
    package Test::I574::Config;
    sub new          { return bless {}, $_[0] }
    sub web_settings { return { host => '127.0.0.1', port => 7890, workers => 1, ssl => 0 } }
    sub collectors   { return [] }
}

{
    package Test::I574::Collectors;
    sub new { return bless {}, $_[0] }
}

sub run_lifecycle {
    my ( $command, $result, @argv ) = @_;
    my $rc;
    my ( $out, $err ) = capture {
        $rc = Developer::Dashboard::CLI::RuntimeControl::run_runtime_command(
            command    => $command,
            args       => \@argv,
            runtime    => Test::I574::Runtime->new( result => $result ),
            config     => Test::I574::Config->new,
            collectors => Test::I574::Collectors->new,
        );
    };
    return ( $rc, $out, $err );
}

sub web_result {
    my ($status) = @_;
    return {
        action     => 'stop',
        scope      => 'all',
        target     => 'dashboard',
        web_pid    => $status eq 'stopped' ? 37629 : ( $status eq 'left standing' ? 0 : undef ),
        web        => {
            pid     => $status eq 'stopped' ? 37629 : undef,
            status  => $status,
            details => 'dashboard web service',
        },
        collectors => [],
    };
}

{
    my ( $rc, $out ) = run_lifecycle( 'stop', web_result('left standing') );
    isnt( $rc, 0, 'stop with a generation left standing is a non-zero exit, never rc=0 success' );
    like( $out, qr/left standing/, 'control: the survivor verdict is printed, not hidden' );
}
{
    my ( $rc, $out ) = run_lifecycle( 'stop', web_result('left standing'), '-o', 'json' );
    isnt( $rc, 0, 'the JSON stop carries the same non-zero exit' );
    like( $out, qr/left standing/, 'control: JSON still carries the verdict' );
}
{
    my ($rc) = run_lifecycle( 'stop', web_result('stopped') );
    is( $rc, 0, 'control: a confirmed stop is rc=0' );
}
{
    my ($rc) = run_lifecycle( 'stop', web_result('not running') );
    is( $rc, 0, 'control: nothing running is rc=0, not a failure' );
}
{
    my $result = web_result('left standing');
    $result->{action}     = 'restart';
    $result->{web_status} = 'left standing';
    my ($rc) = run_lifecycle( 'restart', $result );
    isnt( $rc, 0, 'a restart that left the old generation standing is non-zero too' );
}

# ----------------------------------------------------------------
# Family cells, Ryan ruling c+a (19 Dec 2026): (c) the menu
# stop runs in the serve's close hook, because a signal close
# exits from inside the close and code after the serve never
# runs; (a) stop_web captures the menu family by proven
# descent before it TERMs the serve - the instance record's
# worker, token exact, standing as a descendant of the proven
# serve, and that worker's descendants - then confirms it
# gone, escalating TERM to KILL inside the shared bound
# (confirm up to 10s, KILL own family only, confirm 5s, fast
# path at once; the menu confirmation shares 479's teardown
# deadline, it does not stack a second full bound on top).
# Identity road only: a neighbour runtime's recorded worker,
# no descent from this serve, is never signalled and never
# blocks the stop; an unproven survivor is named, never
# killed. Detail window state changes nothing here - the
# helper is a process either way; the Mac rig cell (AC4)
# judges the real window. Windows is skipped by name: the
# system menu road judged here is the POSIX serve close and
# proc/ps descent, and a skip is not a pass.
# ----------------------------------------------------------------

SKIP: {
    skip 'menu family cells are POSIX; Windows skip is not a pass', 1
      if $^O eq 'MSWin32';

    require File::Temp;
    require File::Spec;
    require Time::HiRes;
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::GoRoutine;

    my $write = sub {
        my ( $path, $text ) = @_;
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $text;
        close $fh or die "close $path: $!";
        return $path;
    };
    my $slurp = sub {
        my ($path) = @_;
        open my $fh, '<', $path or return undef;
        local $/;
        my $text = <$fh>;
        close $fh;
        return $text;
    };
    my $wait_file = sub {
        my ( $path, $seconds ) = @_;
        my $deadline = Time::HiRes::time() + $seconds;
        while ( Time::HiRes::time() < $deadline ) {
            return 1 if -f $path && -s $path;
            Time::HiRes::sleep(0.05);
        }
        return -f $path ? 1 : 0;
    };
    my @inc = map { "-I$_" } grep { !ref $_ && -d $_ } @INC;

    # --- (c) close hook: run_with's worker dies in the close ---
    # The child is the web-foreground shape: a runner with a
    # fake worker, a callback that ends the way Net::Server's
    # signal close ends - pre_server_close_hook, then the
    # process exits without returning, so run_with's own stop
    # after the callback can never run. Whatever registration
    # the fix uses, the menu stop must be inside that close,
    # and it must not evict the companion teardown
    # RuntimeManager registers in the real serve (hostile
    # judges the coexistence in the product wiring).
    {
        my $dir  = File::Temp::tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        my $worker = $write->(
            File::Spec->catfile( $dir, 'worker.pl' ), <<'WORKER' );
use strict; use warnings;
my ($dir) = @ARGV;
$SIG{TERM} = sub {
    open my $f, '>', "$dir/stopped" or exit 1;
    print {$f} "stopped\n"; close $f; sleep 3; exit 0;
};
local $/; my $json = <STDIN>;
open my $e, '>', "$dir/entered" or die $!;
print {$e} "$$\n"; close $e;
while (1) { sleep 1 }
WORKER
        my $child = $write->(
            File::Spec->catfile( $dir, 'foreground.pl' ), <<'CHILD' );
use strict; use warnings;
use POSIX ();
use JSON::XS ();
my ( $dir, $worker ) = @ARGV;
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::Web::StarmanServer;
{ package I574Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'x', status => 'ok' } ) } }
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => 'x' } } ] },
    platform => 'macos',
    store => I574Store->new,
    worker_command => [ $^X, $worker, $dir ],
);
$runner->run_with( sub {
    my $deadline = time + 20;
    while ( !-f "$dir/entered" && time < $deadline ) { select undef, undef, undef, 0.05 }
    # The companion registration the real serve makes inside
    # this callback (RuntimeManager, after the menu started):
    # it must not evict the menu teardown, nor the menu it.
    Developer::Dashboard::Web::StarmanServer->set_close_hook( sub {
        open my $c, '>', "$dir/companion" or die $!;
        print {$c} "companion\n"; close $c;
    } );
    # The signal close, exactly: hook, then exit, no return.
    bless( {}, 'Developer::Dashboard::Web::StarmanServer' )->pre_server_close_hook;
    POSIX::_exit(0);
} );
CHILD
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $child, $dir, $worker ],
            { env => { DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK => $lock } } );
        my $entered = $wait_file->( File::Spec->catfile( $dir, 'entered' ), 30 );
        ok( $entered, 'close-hook premise: the menu worker stood before the close' );
        my $worker_pid = $entered ? ( $slurp->( File::Spec->catfile( $dir, 'entered' ) ) =~ /(\d+)/ )[0] : undef;
        Developer::Dashboard::GoRoutine::wait_process($pid);
        my $stopped = $wait_file->( File::Spec->catfile( $dir, 'stopped' ), 5 );
        ok( $stopped,
            'a signal close stops the menu worker inside the close hook, though run_with never returns' );
        ok( -f File::Spec->catfile( $dir, 'companion' ),
            'the companion teardown registered after the menu still runs: one hook never evicts the other' );
        ok( $worker_pid && !kill( 0, $worker_pid ),
            'the close confirms the worker gone before the process exits, not fire-and-forget TERM' );
        my $record = $slurp->($lock);
        ok( !defined $record || $record !~ /\d/,
            'the confirmed close-hook stop leaves no instance record blocking the next helper' );
        kill 'KILL', $worker_pid if $worker_pid && !$stopped;
    }

    # --- (a) stop-side proven descent ---
    # Real processes, real identity gate, real signals. The
    # subclass stands in only for discovery this cell is not
    # judging (titled/ajax/legacy sweeps empty, no listeners,
    # late watch clear) and the recorded state; the serve
    # carries this runtime's marker and a token-exact record,
    # the menu worker is its child with the instance record
    # naming it token exact, the helper is the worker's child.
    {
        package Test::I574::Paths;
        sub new { my ( $c, $root ) = @_; return bless { root => $root }, $c }
        sub state_root { return $_[0]->{root} }
        sub home { return $_[0]->{root} }
        sub collectors_root { return $_[0]->{root} . '/no-collectors' }
    }
    {
        package Test::I574::Manager;
        use parent 'Developer::Dashboard::RuntimeManager';
        sub web_state { return $_[0]->{_i574_state} }
        sub running_web { return undef }
        sub _stop_websocket_companion { return 1 }
        sub _listener_pids_from_state { return () }
        sub _configured_web_port { return $_[0]->{_i574_state}{port} }
        sub _find_web_processes { return () }
        sub _find_legacy_web_processes { return () }
        sub _managed_ajax_processes { return () }
        sub _census_recorded_ajax_trees { return 1 }
        sub _terminate_recorded_ajax_trees { return 1 }
        sub _stop_web_late_generations { return {} }
        sub _wait_for_port_release { return 1 }
        sub _web_start_processes_for_port { return 0 }
        sub _collector_supervisor_state { return undef }
        sub _cleanup_web_files { $_[0]->{_i574_cleaned} = 1; return 1 }
    }

    my $family_scripts = sub {
        my ($dir) = @_;
        my $helper = $write->( File::Spec->catfile( $dir, 'helper.pl' ), <<'HELPER' );
use strict; use warnings;
my ($mode) = @ARGV;
$SIG{TERM} = 'IGNORE' if $mode eq 'stubborn' || $mode eq 'helper-stubborn';
while (1) { sleep 1 }
HELPER
        my $menu = $write->( File::Spec->catfile( $dir, 'menu.pl' ), <<'MENU' );
use strict; use warnings;
my ( $mode, $dir, $helper ) = @ARGV;
$SIG{TERM} = 'IGNORE' if $mode eq 'stubborn';
$SIG{TERM} = sub { sleep 3; exit 0 } if $mode eq 'slow';
my $helper_pid = open my $pipe, '-|', $^X, $helper, $mode;
die "helper spawn failed" if !$helper_pid;
open my $f, '>', "$dir/family" or die $!;
print {$f} "$$ $helper_pid\n"; close $f;
while (1) { sleep 1 }
MENU
        my $serve = $write->( File::Spec->catfile( $dir, 'serve.pl' ), <<'SERVE' );
use strict; use warnings;
my ( $mode, $dir, $menu, $helper ) = @ARGV;
if ( $mode ne 'nomenu' ) {
    my $menu_pid = open my $pipe, '-|', $^X, $menu, $mode, $dir, $helper;
    die "menu spawn failed" if !$menu_pid;
}
else {
    open my $f, '>', "$dir/family" or die $!;
    print {$f} "0 0\n"; close $f;
}
while (1) { sleep 1 }
SERVE
        return ( $serve, $menu, $helper );
    };

    my $run_family = sub {
        my ( $mode, $opts ) = @_;
        $opts ||= {};
        my $dir  = File::Temp::tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $dir, 'runtime' );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        my ( $serve, $menu, $helper ) = $family_scripts->($dir);
        my $serve_pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, $serve, $mode, $dir, $menu, $helper ],
            { env => {
                DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                DEVELOPER_DASHBOARD_WEB_SERVICE  => '1',
            } } );
        $wait_file->( File::Spec->catfile( $dir, 'family' ), 30 );
        my ( $menu_pid, $helper_pid ) =
          ( $slurp->( File::Spec->catfile( $dir, 'family' ) ) || '' ) =~ /(\d+) (\d+)/;

        # A bystander of another runtime, never a descendant.
        my $bystander = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, $helper, 'prompt' ],
            { env => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => "$root-neighbour" } } );

        my $manager = bless { paths => Test::I574::Paths->new($root) },
          'Test::I574::Manager';
        my $token = $manager->_identity_token($serve_pid) || {};
        $manager->{_i574_state} = {
            pid => $serve_pid, port => 7891, kind => 'serve',
            runtime => $root, home => $root,
            ( defined $token->{ticks}   ? ( startticks => $token->{ticks} )   : () ),
            ( defined $token->{started} ? ( starttime  => $token->{started} ) : () ),
        };

        # The instance record: own worker token exact, or the
        # neighbour's in the bystander cell.
        my $record_pid = $opts->{record_bystander} ? $bystander : $menu_pid;
        if ($record_pid) {
            require Developer::Dashboard::SystemMenu::Runner;
            my $probe = bless {}, 'Developer::Dashboard::SystemMenu::Runner';
            my $row = eval { $probe->_table_row($record_pid) };
            my $record_token = ( $row && $row->{start_token} )
              || $probe->_start_ticks($record_pid);
            $record_token = '1' if $opts->{stale_token};
            $write->( $lock, "$record_pid $record_token\n" ) if defined $record_token;
        }

        my $ppid_of = sub {
            my ($p) = @_;
            if ( open my $f, '<', "/proc/$p/stat" ) {
                local $/; my $t = <$f>; close $f;
                return $1 if defined $t && $t =~ /\) \S (\d+)/;
            }
            my $out = `ps -o ppid= -p $p 2>/dev/null`;
            return $out =~ /(\d+)/ ? $1 : undef;
        };
        my %premise = (
            serve_pid => $serve_pid, menu_pid => $menu_pid,
            helper_pid => $helper_pid,
            all_alive => ( $manager->_pid_is_running($serve_pid)
                && ( !$menu_pid || $manager->_pid_is_running($menu_pid) )
                && ( !$helper_pid || $manager->_pid_is_running($helper_pid) ) ) ? 1 : 0,
            descent => ( !$menu_pid
                || ( ( $ppid_of->($menu_pid) || 0 ) == $serve_pid
                  && ( $ppid_of->($helper_pid) || 0 ) == $menu_pid ) ) ? 1 : 0,
            recorded => ( ( $slurp->($lock) || '' ) =~ /^\d+ \S+/ ) ? 1 : 0,
        );
        my $started = Time::HiRes::time();
        my $result;
        my @warnings;
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $result = $manager->stop_web;
        }
        my $elapsed = Time::HiRes::time() - $started;
        # Judged at the instant stop returns: confirmation is
        # the product's job, a grace here would pass
        # fire-and-forget.
        my $gone = sub {
            my ($p) = @_;
            return 0 if !$p;
            return $manager->_pid_is_running($p) ? 0 : 1;
        };
        my %judged = (
            result => $result, elapsed => $elapsed,
            serve_gone => $gone->($serve_pid),
            menu_gone => $gone->($menu_pid),
            helper_gone => $gone->($helper_pid),
            bystander_alive => $manager->_pid_is_running($bystander) ? 1 : 0,
            serve_pid => $serve_pid,
            premise => \%premise, warnings => join( '', @warnings ),
            menu_pid => $menu_pid, helper_pid => $helper_pid,
            lock_left => ( ( $slurp->($lock) || '' ) =~ /\d/ ) ? 1 : 0,
        );
        kill 'KILL', grep { $_ } ( $serve_pid, $menu_pid, $helper_pid, $bystander );
        return \%judged;
    };

    my $premise_ok = sub {
        my ( $r, $name ) = @_;
        my $p = $r->{premise};
        ok( $p->{menu_pid} && $p->{helper_pid} && $p->{all_alive}
              && $p->{descent} && $p->{recorded},
            "premise ($name): menu and helper stood alive, in proven descent, recorded - no green with no menu" )
          or diag "serve=$p->{serve_pid} menu=$p->{menu_pid} helper=$p->{helper_pid} alive=$p->{all_alive} descent=$p->{descent} recorded=$p->{recorded}";
    };
    {
        my $r = $run_family->('prompt');
        $premise_ok->( $r, 'prompt' );
        ok( $r->{serve_gone}, 'control: the proven serve itself stops' );
        ok( $r->{menu_gone},
            'stop confirms the menu worker captured by proven descent before the TERM is gone' );
        ok( $r->{helper_gone}, 'the native helper under the worker is gone too, no orphan' );
        ok( $r->{menu_gone} && $r->{helper_gone}
              && defined $r->{result} && $r->{result} == $r->{serve_pid},
            'clean verdict only over a family confirmed gone, never over orphans' );
        ok( $r->{bystander_alive}, 'control: another runtime process is never signalled' );
        cmp_ok( $r->{elapsed}, '<', 8,
            'fast path: a prompt family takes no confirmation bound' )
          or diag "elapsed $r->{elapsed}";
    }
    {
        my $r = $run_family->('stubborn');
        $premise_ok->( $r, 'stubborn' );
        ok( $r->{menu_gone} && $r->{helper_gone},
            'a TERM-resistant menu family is KILLed inside its own family only' );
        ok( $r->{bystander_alive}, 'control: the escalation never reaches the neighbour' );
        cmp_ok( $r->{elapsed}, '<', 20,
            'the stubborn bound is shared, not web and menu bounds stacked' )
          or diag "elapsed $r->{elapsed}";
    }
    {
        my $r = $run_family->('slow');
        $premise_ok->( $r, 'slow' );
        ok( $r->{menu_gone},
            'a worker that takes seconds to die is confirmed gone before stop returns, never fire-and-forget' );
        ok( $r->{menu_gone} && defined $r->{result} && $r->{result} == $r->{serve_pid}, 'the slow confirmed family is clean' );
    }
    {
        my $r = $run_family->('helper-stubborn');
        $premise_ok->( $r, 'helper-stubborn' );
        ok( $r->{helper_gone},
            'a TERM-resistant helper is escalated even after its worker died, from the capture before TERM' );
        ok( $r->{bystander_alive}, 'control: helper escalation stays in family' );
    }
    {
        # Survivor: record token stale. Either descent alone
        # proves and ends it, or it stands named with the
        # left-standing verdict - never clean over a survivor.
        my $r = $run_family->( 'prompt', { stale_token => 1 } );
        $premise_ok->( $r, 'survivor' );
        my $clean_gone = $r->{menu_gone} && $r->{helper_gone}
          && defined $r->{result} && $r->{result} == $r->{serve_pid};
        my $named_standing = !$r->{menu_gone}
          && defined $r->{result} && $r->{result} == 0
          && $r->{warnings} =~ /$r->{menu_pid}/;
        ok( $clean_gone || $named_standing,
            'a survivor is named by pid with verdict 0, or proven gone: rc=0 clean over a standing family never' )
          or diag "result=" . ( $r->{result} // 'undef' ) . " menu_gone=$r->{menu_gone} warnings=$r->{warnings}";
        ok( $r->{bystander_alive}, 'control: survivor road signals no neighbour' );
    }
    {
        my $r = $run_family->('nomenu');
        is( $r->{result}, $r->{serve_pid},
            'control: no menu at all still stops clean, the fix requires no helper' );
        cmp_ok( $r->{elapsed}, '<', 8, 'control: no-menu fast path' );
    }
    {
        my $r = $run_family->( 'nomenu', { record_bystander => 1 } );
        ok( $r->{bystander_alive},
            'a recorded worker with no descent from this serve is a neighbour, never signalled' );
        is( $r->{result}, $r->{serve_pid},
            'the neighbour record does not block this stop confirmation' );
    }
}


done_testing();

__END__

=head1 NAME

t/1181-issue574-stop-confirmation.t - stop success must be true

=head1 PURPOSE

Pins issue 574 at the CLI seam: a stop or restart whose
result says a generation was left standing exits non-zero,
in table and JSON alike, while a confirmed stop and a
not-running stop stay rc=0.

=head1 WHY IT EXISTS

On the 550 Mac rig d2 stop returned 0 with the menu
foreground and helper orphaned and single-instance then
blocking the next helper. Issue 479 made stop_web and the
result truthful; the CLI still returned 0 unconditionally,
so the truth never reached the exit code.

=head1 WHEN TO USE

Run it when changing the lifecycle command, stop or restart
verdicts, or the stop family confirmation. Run it beside
t/26, t/09 and t/1123.

=head1 HOW TO USE

prove -Ilib t/1181-issue574-stop-confirmation.t

The CLI runtime is a stand-in returning each verdict shape
stop_target really produces. The family cells stage real
own processes under temp runtime and lock seams, never the
installed menu, and clean up every fixture.

=head1 WHAT USES IT

The issue 574 TDD cycle: exit code, close-hook menu stop,
and stop-side proven-descent family confirmation.

=head1 EXAMPLES

A stop result carrying web status left standing prints that
verdict and exits non-zero. On the code this file was
written against it printed the same verdict and exited 0.

=cut
