use strict;
use warnings;

# Issue 579: Windows listener lifecycle races, taken out of
# 546 (PR 554, CodeRabbit findings 1, 3 and 4) whole.
# Three shapes, one design, as ruled by Ryan on 18 Dec 2026:
# the generation token is the pid plus its creation ticks
# (the _windows_process_tree_rows "started" digits, the same
# identity the stop side already judges pid reuse by), and
# every unproven or changed identity fails closed, loudly.
#
#   1. Unproven pid adoption. _foreign_listener_pids judges
#      only positive foreignness: a tree query failure
#      returns no foreign pids, a listener absent from the
#      tree is not foreign, and the family walk never reads
#      the creation ticks at all. _start_web_windows_background
#      then records the caller's config root under a listener
#      it has no evidence it spawned. Absence of evidence is
#      not ownership: no scope is recorded without the
#      listener standing in the tree, in the spawned family,
#      with readable ticks that do not predate the spawned
#      process.
#   2. Generation handoff. Selection, readiness and state
#      writes never confirm the same listener generation.
#      The Windows readiness branch counts port occupancy
#      alone as listening, forces a runtime match whenever
#      any running state stands, and _adopt_web_listener_pid
#      copies that state whole - config root included - under
#      whatever pid holds the port now. A successor, or the
#      same pid reused with new ticks, must never pass
#      readiness and never inherit the predecessor's state.
#   3. Address snapshots. 546 already landed the contending
#      filter and a netstat address source, and t/1175 pins
#      that contract, so the plain 127.0.0.2 cell below is a
#      regression control, green at the 546 head. What stands
#      open is that enumeration and addresses are two
#      separate netstat calls: a listener replaced, gone, or
#      unreadable between them is address-less, address-less
#      contends, and an unrelated 127.0.0.2 listener kills a
#      valid 127.0.0.1 start after all. One consistent
#      snapshot, or a re-poll that reaches one, is the
#      contract pinned here; the filter itself is never
#      stubbed.
#
# Seam choices. Groups A and B use the established t/09 and
# t/1175 method seams (spawn, listener enumeration, address
# map, accepting probe, poll budgets), plus the one identity
# source the ruling names, _windows_process_tree_rows, with
# _proc_tree_rows stood down as it stands on Windows. The
# platform is forced through Platform::OS_NAME, the t/09
# precedent, so the seam cells run on every leg. Generation
# cells go start-to-readiness in one scenario and never name
# a token field: whatever the fix records at selection, in
# state or in the manager, readiness is judged against it.
# Group C stubs only capture, the t/09 precedent, and feeds
# real netstat text through the real enumeration, the real
# address reader and the real contending filter. Group D is
# real Windows only, skipped by name elsewhere - a skip is
# not a pass - with real child listeners, real netstat, real
# tree rows and the real accepting probe; only the spawn and
# terminate seams stand, so the children are this file's to
# end. Error text is asserted loosely, loud and naming its
# subject, never as an invented exact sentence.
#
# Named residual (AC7). No lock is taken across selection,
# confirmation and the state write, so a listener can still
# be replaced after the last identity check and before, or
# just after, the write lands. These pins close every window
# a check can see - selection, each confirmation poll, the
# adoption write - and the window between the final check
# and the write, plus the standing state of a generation
# replaced after a true write, is the residual for Ryan's
# ruling in the ticket, never silently left. The same class
# covers a process recycled between a tree census and a
# signal on the stop side.
#
# Rulings recorded (Ryan, 18 Dec 2026, through the pair's
# lead; Sana's pin attack found them carried only in chat):
#   - 579 is June/Stefan's, pins stacked on the 546 head
#     (af962232) rather than waiting for 546 to merge. The
#     ticket text naming another pair and no pins until 546
#     lands is superseded; Ryan corrects the ticket.
#   - Design: generation token is pid plus creation ticks,
#     fail closed. Unproven is refused, never adopted, and
#     a changed generation never passes readiness - no
#     re-selection of the successor inside the same start.
#   - t/1183 was taken in flight; this file is t/1197.
#   - Pin attack is cross-pair (Sana); implementation
#     releases only on it passing. Coverage percentage
#     gate removed 18 Dec 2026, so no coverage cell here.
# Pinned assumptions, NOT rulings, named so Stefan does
# not read them as Ryan's word: error text loose (loud,
# naming port or pid); one snapshot or a re-poll to one
# both satisfy Group C, but the contending filter itself
# must not weaken - an address-less listener still
# contends; descendant readiness is judged on the
# recorded descendant pid the start returned, the shape
# _restart_web_with_retry calls; AC7 no-lock residual
# above still wants Ryan's ruling in the ticket.
#
# Transient against permanent (Sana re-attack). The
# unproven cells above stage a failure that stands for the
# whole poll budget, so a fix dying on the first unproven
# poll would pass them whole - and break an ordinary start
# whose tree query fails once, or whose newborn listener
# reaches netstat before the tree census. Controls below
# pin recovery inside the budget, with the premise that the
# loop actually polled again. The other end: a listener
# still unproven when the budget ends is a permanent
# refusal, worded outside _restart_web_with_retry's
# retryable set, or restart respawns the same doomed start
# twenty times. Pinned assumption, not a ruling: recovery
# is inside one start's poll budget, never a new spawn.
#
# Out of scope here, named rather than widened into: the
# PowerShell fallback carries no addresses today, and its
# output shape after a fix is the implementer's, so a capture
# stub cannot pin it without inventing that shape; netstat
# -p tcp is IPv4-shaped, so an IPv6 host still falls back
# port-only; the companion port, foreground start, restart
# retry policy, running_web synthesis and the stop and
# release waits keep their standing contracts. Questions for
# Ryan stand in the report that carries this file.

use File::Spec;
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Test::More;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform ();
use Developer::Dashboard::RuntimeManager;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{USERPROFILE} = $home;
# Scrub by prefix: poll budgets, layers and overlays arriving
# from the proof environment must not restage these cells.
delete local $ENV{$_} for grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV;
chdir $home or die "Unable to chdir to $home: $!";

my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
my $files   = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { die "app_builder must not be reached\n" },
    config      => $config,
    files       => $files,
    paths       => $paths,
    runner      => Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths ),
        config => $config, files => $files, paths => $paths ),
);

my $PORT    = 17983;
my $SPAWNED = 41001;
my $CHILD   = 41002;
my $FOREIGN = 41003;
my $SUCCESSOR = 41004;

# Creation ticks as _windows_process_tree_rows gives them: a
# plain run of digits, empty when the system gives none.
my $T_OLD = '638000000000000000';
my $T_ONE = '638100000000000000';
my $T_TWO = '638200000000000000';

sub _row {
    my ( $pid, $ppid, $started ) = @_;
    return { pid => $pid, ppid => $ppid, started => $started };
}

sub _own_rows {
    return [
        _row( $SPAWNED, 40000, $T_ONE ),
        _row( $CHILD,   $SPAWNED, $T_ONE ),
        _row( $FOREIGN, 40000, $T_ONE ),
    ];
}

my $ORIG_LISTENERS = \&Developer::Dashboard::RuntimeManager::_listener_pids_for_port;
my $ORIG_ADDRS     = \&Developer::Dashboard::RuntimeManager::_listener_addrs_for_port;
my $ORIG_CAPTURE   = \&Developer::Dashboard::RuntimeManager::capture;
my $ORIG_RUNNING   = \&Developer::Dashboard::RuntimeManager::running_web;
my $ORIG_WRITE     = \&Developer::Dashboard::RuntimeManager::_write_web_state;

# One scenario, every seam read from it, so a cell states
# only what differs. listeners, rows, accepting and running
# are coderefs, which is what lets a generation swap land
# between two polls of one call. capture, when present, is
# a coderef too (Sana, odd/even exact), never a sequence
# indexed by the raw capture count: a sequence assumes the
# exact number and parity of capture calls a poll makes -
# enumeration, PowerShell fallback, addresses, any re-read
# a fix adds or drops - so a correct fix making one call a
# poll, or three, shifts every later entry and the cell
# stages something else entirely. The coderef is handed
# the seat asking (enum, addrs, fallback or other, from
# the calling sub), the poll (sleeps so far, the one
# deterministic boundary) and that seat's own count, and
# answers from those alone. Extra, fewer or reordered
# calls in other seats cannot move it; a new single-
# snapshot sub reads as other and gets the consistent
# table, which is exactly the fix shape that should pass.
# Hang bound (Sana, alarm): the seam sleep returns at once,
# so a fix whose re-poll loop is unbounded - snapshot retry
# without the poll budget, readiness without its polls -
# never reds a bounded cell below, it hangs the whole file
# until the harness kills it with no TAP for the seat. Two
# bounds, neither worded as a product refusal (no subject,
# no port, no pid), so _loud can never pass one as the
# refusal a cell wanted: the sleep seam dies past a count
# no budgeted scenario approaches, and an alarm catches a
# loop that never sleeps at all. Alarm is POSIX only here;
# on Windows the sleep count is the bound that stands, and
# a no-sleep Windows hang is the named limit.
my $SLEEP_BOUND = 100;
# Windows cap (Sana): SIGALRM does not stand on Windows, so a
# re-poll loop that never sleeps - snapshot retry, readiness
# confirmation - had no bound there at all, only the harness
# kill with no TAP. Every seam read counts towards one cap,
# any platform, far above any budgeted scenario (polls here
# are single figures) and worded as the seam bound, never a
# product refusal.
my $READ_BOUND = 500;
sub _read_bound {
    my ($scen) = @_;
    die "t1197 seam bound exceeded\n"
      if ++$scen->{calls}{reads} > $READ_BOUND;
    return;
}
sub _sleep_bound {
    my ($scen) = @_;
    die "t1197 seam bound exceeded\n"
      if ( $scen->{calls}{sleeps} || 0 ) > $SLEEP_BOUND;
    return;
}
sub _alarm_bounded {
    my ( $seconds, $code ) = @_;
    return $code->() if $^O eq 'MSWin32';
    local $SIG{ALRM} = sub { die "t1197 seam bound exceeded\n" };
    alarm $seconds;
    my @out;
    my $ok = eval { @out = $code->(); 1 };
    my $error = $@;
    alarm 0;
    die $error if !$ok;
    return wantarray ? @out : $out[0];
}

sub _capture_answer {
    my ( $scen, $seat ) = @_;
    $scen->{calls}{capture}++;
    _read_bound($scen);
    my $n = ++$scen->{capture_seat}{$seat};
    return $scen->{capture}->( $seat, $scen->{calls}{sleeps} || 0, $n );
}
sub _capture_stub {
    my ($scen) = @_;
    return sub (&) {
        my ($inner) = @_;
        return $ORIG_CAPTURE->($inner) if !$scen->{capture};
        my $caller = ( caller(1) )[3] || '';
        my $seat =
            $caller =~ /_listener_addrs/   ? 'addrs'
          : $caller =~ /via_netstat/       ? 'enum'
          : $caller =~ /_listener_pids_for_port\z/ ? 'fallback'
          :                                  'other';
        return @{ _capture_answer( $scen, $seat ) };
    };
}

sub _with_seams {
    my ( $scen, $code ) = @_;
    $scen->{terminated} = [];
    $scen->{calls}      = {};
    no warnings 'redefine';
    local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
    # The poll loop's sleep is the one deterministic boundary
    # between polls. A swap driven by a probe or by a read
    # count flakes with call order: a fix probing accepting
    # before it lists listeners, or listing twice a poll,
    # sees the second generation in the first poll and
    # captures it as its own. Flipping at sleep puts every
    # read of one poll in one generation, any order, any
    # count. A loop that never sleeps reds the premise.
    local *Developer::Dashboard::RuntimeManager::sleep = sub {
        $scen->{calls}{sleeps}++;
        _sleep_bound($scen);
        $scen->{on_sleep}->() if $scen->{on_sleep};
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        $scen->{calls}{state_writes}++;
        return $ORIG_WRITE->(@_);
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
      sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls =
      sub { return $scen->{polls} || 4 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls =
      sub { return $scen->{confirmation} || 3 };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
      sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
      sub { $scen->{calls}{spawns}++; return $scen->{spawned} || $SPAWNED };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        push @{ $scen->{terminated} }, $_[1];
        return 1;
    };
    # KILL real pid danger (Sana): the seam pids are invented
    # numbers that may name a real process on the leg, and a
    # budget-exhaustion path may signal one directly rather
    # than through _terminate_spawned_web_child (the POSIX
    # start already does). Direct terminate and wait are
    # stubbed and recorded in every seam, never sent.
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        $scen->{calls}{kills}++;
        push @{ $scen->{terminated} }, $_[0];
        return 1;
    };
    local *Developer::Dashboard::GoRoutine::wait_process = sub {
        $scen->{calls}{waits}++;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return };
    local *Developer::Dashboard::RuntimeManager::_powershell_command =
      sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace =
      sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running =
      sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title =
      sub { return };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub {
        $scen->{calls}{rows}++; _read_bound($scen);
        return $scen->{rows}->();
    };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        _read_bound($scen);
        return $ORIG_LISTENERS->(@_) if $scen->{capture};
        $scen->{calls}{listeners}++;
        return $scen->{listeners}->();
    };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port = sub {
        _read_bound($scen);
        return $ORIG_ADDRS->(@_) if $scen->{capture};
        return $scen->{addrs}
          || { map { $_ => ['127.0.0.1'] } ( $SPAWNED, $CHILD, $FOREIGN, $SUCCESSOR ) };
    };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub {
        $scen->{calls}{accepting}++; _read_bound($scen);
        return $scen->{accepting} ? $scen->{accepting}->() : 1;
    };
    local *Developer::Dashboard::RuntimeManager::running_web = sub {
        _read_bound($scen);
        return $ORIG_RUNNING->(@_) if !$scen->{running};
        return $scen->{running}->();
    };
    local *Developer::Dashboard::RuntimeManager::capture = _capture_stub($scen);
    return _alarm_bounded( 60, $code );
}

sub _start {
    my ( $scen, %args ) = @_;
    $manager->_cleanup_web_files;
    my $pid = eval {
        $manager->_start_web_windows_background(
            host => $args{host} || '127.0.0.1', port => $PORT,
            workers => 1, ssl => 0 );
    };
    my $error = $@ // '';
    return ( $pid, $error );
}

# Loud, and naming its subject: a sentence about the listener
# or the port, carrying the port or one of the pids in play.
# The exact words are Ryan's and the implementer's, not
# invented here.
sub _loud {
    my ($error) = @_;
    return 0 if !defined $error || $error eq '';
    return 0 if $error !~ /listener|process|port|identity|proven|ownership|generation|start/i;
    return 1 if $error =~ /\Q$PORT\E/;
    return 1 if grep { $error =~ /\Q$_\E/ } ( $SPAWNED, $CHILD, $FOREIGN, $SUCCESSOR );
    return 0;
}

# Flake diagnosis, in the TAP itself: a red on a loaded leg
# must say what the loop read, or the next run is a coin
# toss with no evidence. Counts only - never a re-read,
# which would show a later generation than the one judged.
sub _diag_scen {
    my ( $scen, $error ) = @_;
    my $calls = $scen->{calls} || {};
    return 'calls['
      . join( ' ', map { "$_=" . ( $calls->{$_} || 0 ) }
          qw(spawns sleeps reads listeners rows accepting capture state_writes kills waits) )
      . '] terminated=[' . join( ',', @{ $scen->{terminated} || [] } )
      . '] state_pid=' . ( ( $manager->web_state || {} )->{pid} // 'none' )
      . ( defined $error && $error ne '' ? " error=$error" : '' );
}

sub _no_state {
    my $state   = $manager->web_state;
    my $pidfile = $files->read('web_pid');
    return ( !$state || !%{$state} ) && ( !defined $pidfile || $pidfile eq '' );
}

sub _refusal_cells {
    my ( $name, $scen, $pid, $error ) = @_;
    ok( !defined $pid && _loud($error),
        "$name: the start refuses loudly, naming its subject" )
      or diag "pid=" . ( $pid // 'undef' ) . ' ' . _diag_scen( $scen, $error );
    ok( _no_state(),
        "$name: no config root, no state and no pid file are left" )
      or diag _diag_scen( $scen, $error );
    ok( grep( { $_ == ( $scen->{spawned} || $SPAWNED ) } @{ $scen->{terminated} } ),
        "$name: the spawned child is ended, not left running unrecorded" )
      or diag _diag_scen( $scen, $error );
    return;
}

# ----------------------------------------------------------------
# Group A: positive ownership evidence, or no scope at all.
# The two success controls stand first, so a fix that refuses
# everything goes red here, not green.
# ----------------------------------------------------------------
{
    my $scen = {
        listeners => sub { return ($SPAWNED) },
        rows      => sub { return _own_rows() },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        is( $pid, $SPAWNED,
            'control: the spawned listener, in the tree with its ticks, starts' )
          or diag _diag_scen( $scen, $error );
        my $state = $manager->web_state || {};
        ok( ( $state->{pid} || 0 ) == $SPAWNED
              && ( $state->{config_root} || '' ) eq $paths->config_root,
            'control: proven ownership records the pid and the config root' )
          or diag _diag_scen( $scen, $error );
    } );
}
{
    my $scen = {
        listeners => sub { return ($CHILD) },
        rows      => sub { return _own_rows() },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        is( $pid, $CHILD,
            'control: a descendant listener with ticks no older than the spawned process starts' )
          or diag _diag_scen( $scen, $error );
        my $state = $manager->web_state || {};
        ok( ( $state->{pid} || 0 ) == $CHILD
              && ( $state->{config_root} || '' ) eq $paths->config_root,
            'control: the proven descendant carries the recorded scope' )
          or diag _diag_scen( $scen, $error );
    } );
}
{
    my $scen = {
        listeners => sub { return ( $SPAWNED, $FOREIGN ) },
        rows      => sub { return _own_rows() },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells(
            'control: a contending listener positively outside the family',
            $scen, $pid, $error );
    } );
}

my @unproven = (
    [   'tree query failure',
        { listeners => sub { return ($SPAWNED) }, rows => sub { return } },
    ],
    [   'listener absent from the tree',
        {   listeners => sub { return ($SUCCESSOR) },
            rows      => sub { return _own_rows() },
        },
    ],
    # Spawned absent (Sana re-attack): the family walk seeds
    # the spawned pid whether its row stands or not, so a
    # fix checking family and listener ticks alone proves
    # both of these. No spawned row is no spawned ticks, so
    # nothing can be no older than it, and the listener
    # naming the spawned pid itself is a pid the tree never
    # showed - a recycled or vanished spawn, not ownership.
    [   'spawned process absent from the tree, listener naming its pid',
        {   listeners => sub { return ($SPAWNED) },
            rows      => sub { return [ _row( $FOREIGN, 40000, $T_ONE ) ] },
        },
    ],
    [   'spawned process absent from the tree, descendant claiming it as parent',
        {   listeners => sub { return ($CHILD) },
            rows      => sub {
                return [
                    _row( $CHILD,   $SPAWNED, $T_ONE ),
                    _row( $FOREIGN, 40000,    $T_ONE ),
                ];
            },
        },
    ],
    [   'spawned listener with empty creation ticks',
        {   listeners => sub { return ($SPAWNED) },
            rows      => sub { return [ _row( $SPAWNED, 40000, '' ) ] },
        },
    ],
    [   'descendant listener with empty creation ticks',
        {   listeners => sub { return ($CHILD) },
            rows      => sub {
                return [
                    _row( $SPAWNED, 40000,    $T_ONE ),
                    _row( $CHILD,   $SPAWNED, '' ),
                ];
            },
        },
    ],
    [   'descendant older than the spawned process, so the pid was reused',
        {   listeners => sub { return ($CHILD) },
            rows      => sub {
                return [
                    _row( $SPAWNED, 40000,    $T_ONE ),
                    _row( $CHILD,   $SPAWNED, $T_OLD ),
                ];
            },
        },
    ],
);
for my $case (@unproven) {
    my ( $name, $scen ) = @{$case};
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( "unproven: $name", $scen, $pid, $error );
    } );
}

# Transient controls: unproven on the first poll, proven
# from the sleep that ends it. The phase premise is the
# load-bearing half - a start adopting the unproven first
# poll, or dying on it, never reaches phase 2.
for my $case (
    [ 'tree query failure', sub { return } ],
    [ 'listener absent from the tree',
      sub { return [ _row( $FOREIGN, 40000, $T_ONE ) ] } ],
    [ 'empty creation ticks',
      sub { return [ _row( $SPAWNED, 40000, '' ) ] } ],
) {
    my ( $name, $bad_rows ) = @{$case};
    my $phase = 1;
    my $scen  = {
        listeners => sub { return ($SPAWNED) },
        rows => sub { return $phase == 1 ? $bad_rows->() : _own_rows() },
        on_sleep => sub { $phase = 2 },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        is( $phase, 2,
            "transient $name: the loop polled again instead of adopting or dying on the unproven poll" )
          or diag _diag_scen( $scen, $error );
        is( $pid, $SPAWNED,
            "transient $name: proven inside the budget, the ordinary start starts" )
          or diag _diag_scen( $scen, $error );
        is( $scen->{calls}{spawns} || 0, 1,
            "transient $name: recovery is one spawn, never a respawn" )
          or diag _diag_scen( $scen, $error );
    } );
}

# Permanent: still unproven at budget end. The refusal must
# stay outside the restart loop's retryable wording
# (_restart_web_with_retry), as the 384 foreign message
# does, or one doomed start is respawned twenty times.
{
    my $scen = {
        listeners => sub { return ($SUCCESSOR) },
        rows      => sub { return _own_rows() },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        ok( !defined $pid && _loud($error)
              && $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/,
            'permanent: an unproven listener at budget end refuses outside the retryable set' )
          or diag _diag_scen( $scen, $error );
        is( $scen->{calls}{spawns} || 0, 1,
            'permanent: the refusal is one spawn, ended once' )
          or diag _diag_scen( $scen, $error );
    } );
}


# Same-address foreign holder, and POSIX parity (Sana).
# The contending control above lists the spawned listener
# beside the foreign one. That table is possible on Windows
# after all (Sana, ReuseAddr): the product server binds with
# ReuseAddr 1, so its child may stand beside a holder rather
# than failing to bind, and both tables want judging - both
# listed above, the holder alone here. Positively foreign
# with a proven contending address is permanent at once
# (never a budget of polls, never retryable), and a holder
# first seen through a failed tree query must not be adopted
# on the unproven poll before it is proven foreign.
for my $case (
    [ 'same-address', '127.0.0.1' ],
    [ 'wildcard',     '0.0.0.0' ],
) {
    my ( $name, $addr ) = @{$case};
    my $scen = {
        listeners => sub { return ($FOREIGN) },
        rows      => sub { return _own_rows() },
        addrs     => { $FOREIGN => [$addr] },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( "holder alone, $name foreign", $scen, $pid, $error );
        ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/,
            "holder alone, $name: the refusal stays outside the retryable set" )
          or diag _diag_scen( $scen, $error );
        ok( ( $scen->{calls}{spawns} || 0 ) == 1
              && ( $scen->{calls}{sleeps} || 0 ) == 0,
            "holder alone, $name: positively foreign refuses on the first poll, one spawn" )
          or diag _diag_scen( $scen, $error );
    } );
}
{
    my $phase = 1;
    my $scen  = {
        listeners => sub { return ($FOREIGN) },
        rows => sub { return $phase == 1 ? undef : _own_rows() },
        addrs    => { $FOREIGN => ['127.0.0.1'] },
        on_sleep => sub { $phase = 2 },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        is( $phase, 2,
            'holder through a tree failure: the unproven poll is never adopted' )
          or diag _diag_scen( $scen, $error );
        _refusal_cells( 'holder proven foreign after a tree failure',
            $scen, $pid, $error );
    } );
}

# Permanent, the third shape (Sana): the foreign holder
# alone with the address read empty on every poll - map
# empty, and list empty. Address-less contends, so the
# holder is never dropped; but a fix re-polling for a
# consistent snapshot could defer the verdict for ever, or
# fall out of the budget with the retryable generic start
# failure, or (Windows today, no listener judged) return
# the spawned pid as success. Pinned: refusal inside the
# poll budget, one spawn, outside the retryable set, no
# state, child ended. First poll is NOT demanded here,
# unlike the proven-address holder: re-polling a snapshot
# that may yet resolve is the Group C contract, and only
# its bound is judged (four polls, room for one
# snapshot-retry sleep a poll, never an open loop). Pinned assumption, not a ruling,
# as the unproven permanent cell: still unresolved at
# budget end is permanent, not twenty restarts.
for my $case (
    [ 'address map empty',  {} ],
    [ 'address list empty', { $FOREIGN => [] } ],
) {
    my ( $name, $addrs ) = @{$case};
    my $scen = {
        polls     => 4,
        listeners => sub { return ($FOREIGN) },
        rows      => sub { return _own_rows() },
        addrs     => $addrs,
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( "permanent third: foreign holder alone, $name every poll",
            $scen, $pid, $error );
        ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/
              && ( $scen->{calls}{spawns} || 0 ) == 1
              && ( $scen->{calls}{sleeps} || 0 ) <= 8,
            "permanent third, $name: the refusal is non-retryable and bounded by the poll budget, one spawn" )
          or diag _diag_scen( $scen, $error );
    } );
}

# Own plus foreign, address own only (Sana). The holder
# alone and the filter cells do not catch a fix that selects
# its proven listener and ignores an address-less foreign
# listener beside it: no own listener stands in the first,
# and the second never starts anything. Address-less
# contends, positively foreign refuses, own listener or
# not - missing from the map, empty list, the whole map
# empty, and the descendant shape, where the preferred-pid
# selection is the seat that could look away. Bound and
# non-retryable as the permanent third: re-polling a
# snapshot that may yet resolve is allowed, an open loop or
# twenty restarts are not. The proven same-address pair
# beside them refuses on the first poll, as the holder alone.
for my $case (
    [ 'foreign missing from the address map', $SPAWNED,
      { $SPAWNED => ['127.0.0.1'] } ],
    [ 'foreign address list empty', $SPAWNED,
      { $SPAWNED => ['127.0.0.1'], $FOREIGN => [] } ],
    [ 'address map empty whole, own address-less too', $SPAWNED, {} ],
    [ 'descendant own, address descendant only', $CHILD,
      { $CHILD => ['127.0.0.1'] } ],
) {
    my ( $name, $own, $addrs ) = @{$case};
    my $scen = {
        polls     => 4,
        listeners => sub { return ( $own, $FOREIGN ) },
        rows      => sub { return _own_rows() },
        addrs     => $addrs,
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( "own plus foreign, $name every poll",
            $scen, $pid, $error );
        ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/
              && ( $scen->{calls}{spawns} || 0 ) == 1
              && ( $scen->{calls}{sleeps} || 0 ) <= 8,
            "own plus foreign, $name: non-retryable, bounded by the poll budget, one spawn" )
          or diag _diag_scen( $scen, $error );
    } );
}
{
    my $scen = {
        listeners => sub { return ( $SPAWNED, $FOREIGN ) },
        rows      => sub { return _own_rows() },
        addrs => { $SPAWNED => ['127.0.0.1'], $FOREIGN => ['127.0.0.1'] },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( 'own plus foreign on the own address itself',
            $scen, $pid, $error );
        ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/
              && ( $scen->{calls}{spawns} || 0 ) == 1
              && ( $scen->{calls}{sleeps} || 0 ) == 0,
            'own plus foreign, same address: positively foreign refuses first poll, non-retryable, one spawn' )
          or diag _diag_scen( $scen, $error );
    } );
}

# Parity: the Windows verdict is the POSIX staging verdict
# (issue 384), so the same three proven shapes are judged
# on _start_web_background with procfs rows - ordinary
# starts, a 127.0.0.2 bystander does not block, and the
# same-address holder alone refuses loudly, non-retryable,
# first poll, no state, child ended. Only proven shapes:
# 579's fail-closed unproven contract is Windows-scoped,
# and no POSIX unproven behaviour is pinned or widened here.
sub _posix_start {
    my ($scen) = @_;
    $scen->{terminated} = [];
    $scen->{calls}      = {};
    no warnings 'redefine';
    local $Developer::Dashboard::Platform::OS_NAME = 'linux';
    local *Developer::Dashboard::RuntimeManager::sleep = sub {
        $scen->{calls}{sleeps}++; _sleep_bound($scen); return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub {0};
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub {4};
    local *Developer::Dashboard::RuntimeManager::_background_web_command =
      sub { return ('perl') };
    local *Developer::Dashboard::GoRoutine::spawn = sub {
        $scen->{calls}{spawns}++; return $SPAWNED;
    };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
      sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
      sub { push @{ $scen->{terminated} }, $_[1]; return 1 };
    # The POSIX budget exhaustion signals the pid directly,
    # KILL then wait, outside _terminate_spawned_web_child:
    # unstubbed that is a real KILL to an invented pid.
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        $scen->{calls}{kills}++;
        push @{ $scen->{terminated} }, $_[0];
        return 1;
    };
    local *Developer::Dashboard::GoRoutine::wait_process = sub {
        $scen->{calls}{waits}++;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
      sub { $scen->{calls}{rows}++; return _own_rows() };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub { return undef };
    # Capture parity: with capture the real ss
    # enumeration runs on the text handed to capture, as
    # Group C runs the real netstat readers; only the /proc
    # union is stood down, so no real holder on the leg can
    # enter an invented table. Addresses stay stubbed on
    # Linux, where their source is /proc, not capture.
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc =
      sub { return () };
    local *Developer::Dashboard::RuntimeManager::capture = _capture_stub($scen);
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $ORIG_LISTENERS->(@_) if $scen->{capture};
        $scen->{calls}{listeners}++;
        return @{ $scen->{listeners} };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
      sub { return $scen->{addrs} };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      sub { $scen->{calls}{accepting}++; return 1 };
    $manager->_cleanup_web_files;
    my $pid = eval {
        _alarm_bounded( 60, sub {
            $manager->_start_web_background(
                host => '127.0.0.1', port => $PORT, workers => 1, ssl => 0 );
        } );
    };
    return ( $pid, $@ // '' );
}
{
    my $scen = { listeners => [$SPAWNED],
                 addrs => { $SPAWNED => ['127.0.0.1'] } };
    my ( $pid, $error ) = _posix_start($scen);
    is( $pid, $SPAWNED, 'parity POSIX: an ordinary proven start starts' )
      or diag _diag_scen( $scen, $error );
    $scen = { listeners => [ $SPAWNED, $FOREIGN ],
              addrs => { $SPAWNED => ['127.0.0.1'], $FOREIGN => ['127.0.0.2'] } };
    ( $pid, $error ) = _posix_start($scen);
    is( $pid, $SPAWNED,
        'parity POSIX: a foreign 127.0.0.2 bystander does not block 127.0.0.1' )
      or diag _diag_scen( $scen, $error );
    $scen = { listeners => [$FOREIGN],
              addrs => { $FOREIGN => ['127.0.0.1'] } };
    ( $pid, $error ) = _posix_start($scen);
    _refusal_cells( 'parity POSIX: same-address holder alone', $scen, $pid, $error );
    ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/
          && ( $scen->{calls}{sleeps} || 0 ) == 0,
        'parity POSIX: the holder refusal is non-retryable and first-poll, as on Windows' )
      or diag _diag_scen( $scen, $error );
    # Parity for the permanent third: address empty every
    # poll must refuse bounded and non-retryable here too,
    # never fall out of the budget as the generic retryable
    # start failure (whose direct KILL the seam stubs).
    $scen = { listeners => [$FOREIGN], addrs => {} };
    ( $pid, $error ) = _posix_start($scen);
    _refusal_cells( 'parity POSIX permanent third: foreign holder alone, address empty every poll',
        $scen, $pid, $error );
    ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/
          && ( $scen->{calls}{spawns} || 0 ) == 1
          && ( $scen->{calls}{sleeps} || 0 ) <= 8,
        'parity POSIX permanent third: the refusal is non-retryable and bounded by the poll budget, one spawn' )
      or diag _diag_scen( $scen, $error );
}

# ----------------------------------------------------------------
# Group B: one generation, from selection to the state write.
# The swap lands between polls of one call, driven by the
# poll loop's sleep: the first poll selects the proven
# listener and finds the port not yet accepting, the sleep
# that ends that poll flips the generation, and every later read
# sees the next generation. An identity captured at spawn, at
# first sight, or at selection all see the change; only a
# start that never captures one, or captures it from the
# successor itself, adopts.
# ----------------------------------------------------------------
{
    my $phase = 1;
    my $scen  = {
        listeners => sub { return ($SPAWNED) },
        rows      => sub {
            return [
                _row( $SPAWNED, 40000, $phase == 1 ? $T_ONE : $T_TWO ) ];
        },
        accepting => sub { return $phase == 1 ? 0 : 1 },
        on_sleep  => sub { $phase = 2 },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        is( $phase, 2,
            'generation premise: the same pid was reused with new ticks between polls' )
          or diag _diag_scen( $scen, $error );
        _refusal_cells( 'generation: pid reused between selection and confirmation',
            $scen, $pid, $error );
    } );
}
{
    my $phase = 1;
    my $scen  = {
        listeners => sub { return $phase == 1 ? ($SPAWNED) : ($SUCCESSOR) },
        rows      => sub {
            return $phase == 1
              ? [ _row( $SPAWNED, 40000, $T_ONE ) ]
              : [ _row( 40000, 1, $T_OLD ) ];
        },
        accepting => sub { return $phase == 1 ? 0 : 1 },
        on_sleep  => sub { $phase = 2 },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        is( $phase, 2,
            'generation premise: a successor took the port between polls' )
          or diag _diag_scen( $scen, $error );
        _refusal_cells( 'generation: successor between selection and confirmation',
            $scen, $pid, $error );
    } );
}

# Readiness, start to finish. The start is the proven control
# above; only then does the scenario change, and readiness is
# judged against whatever identity selection recorded. The
# running state handed to readiness is the state the start
# itself wrote, copied fresh each read, and the file stands
# too, so a fix reading either sees the same record.
sub _ready_cell {
    my (%args) = @_;
    my $phase = 'start';
    my $start_pid = $args{start_pid} || $SPAWNED;
    my $recorded;
    my $ready_listeners = $args{listeners};
    my $scen = {
        polls     => $args{polls} || 6,
        listeners => sub {
            return ($start_pid) if $phase eq 'start';
            return $ready_listeners->();
        },
        rows => sub {
            return _own_rows() if $phase eq 'start';
            return $args{rows}->();
        },
        accepting => sub {
            return 1 if $phase eq 'start';
            return defined $args{accepting} ? $args{accepting} : 1;
        },
        running => sub { return $recorded ? { %{$recorded} } : undef },
        on_sleep => sub {
            $args{on_sleep}->() if $phase eq 'ready' && $args{on_sleep};
        },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        $recorded = $manager->web_state;
        ok( ( $pid || 0 ) == $start_pid && $recorded
              && ( $recorded->{pid} || 0 ) == $start_pid,
            "$args{name} premise: the proven generation started and was recorded" )
          or diag "pid=" . ( $pid // 'undef' ) . ' ' . _diag_scen( $scen, $error );
        $phase = 'ready';
        # A write witness, never a timestamp: started_at has
        # second resolution, so an adoption write in the
        # same second as the start reads as no write at all,
        # and the cell flakes on the clock boundary.
        $scen->{calls}{state_writes} = 0;
        my $ready = $manager->_web_runtime_ready( $start_pid, $PORT, '127.0.0.1' );
        my $state = $manager->web_state || {};
        $args{judge}->( $ready, $state, $recorded,
            $scen->{calls}{state_writes} || 0, $scen );
    } );
    return;
}

sub _not_successor {
    my ( $name, $ready, $state, $scen ) = @_;
    ok( !$ready, "$name: readiness does not pass" )
      or diag _diag_scen($scen);
    ok( !%{$state} || ( $state->{pid} || 0 ) == $SPAWNED,
        "$name: the predecessor state and config root are never written under a successor" )
      or diag _diag_scen($scen)
      . " config_root=" . ( $state->{config_root} // 'none' );
    return;
}

_ready_cell(
    name      => 'control: same generation',
    listeners => sub { return ($SPAWNED) },
    rows      => sub { return _own_rows() },
    judge     => sub {
        my ( $ready, $state ) = @_;
        ok( $ready, 'control: same generation readiness succeeds' )
          or diag _diag_scen( $_[4] );
        ok( ( $state->{pid} || 0 ) == $SPAWNED
              && ( $state->{config_root} || '' ) eq $paths->config_root,
            'control: the recorded generation keeps its scope through readiness' )
          or diag _diag_scen( $_[4] );
    },
);
_ready_cell(
    name      => 'generation: successor pid',
    listeners => sub { return ($SUCCESSOR) },
    rows      => sub {
        return [ _row( 40000, 1, $T_OLD ), _row( $SUCCESSOR, 40000, $T_TWO ) ];
    },
    judge => sub { _not_successor( 'generation: successor pid', $_[0], $_[1], $_[4] ) },
);
_ready_cell(
    name      => 'generation: same pid reused',
    listeners => sub { return ($SPAWNED) },
    rows      => sub { return [ _row( $SPAWNED, 40000, $T_TWO ) ] },
    judge     => sub {
        my ( $ready, $state ) = @_;
        ok( !$ready,
            'generation: the recorded pid with new creation ticks is not the recorded generation' )
          or diag _diag_scen( $_[4] );
        ok( $_[3] == 0
              && ( !%{$state} || ( $state->{pid} || 0 ) == $SPAWNED ),
            'generation: a reused pid gets no state write at all in failed readiness' )
          or diag _diag_scen( $_[4] );
    },
);
_ready_cell(
    name      => 'generation: occupancy alone',
    listeners => sub { return () },
    rows      => sub { return _own_rows() },
    accepting => 1,
    judge     => sub {
        my ( $ready, $state ) = @_;
        ok( !$ready,
            'generation: a port accepting connections, with no listener identity, is never readiness on Windows' )
          or diag _diag_scen( $_[4] );
        ok( ( $state->{pid} || 0 ) == $SPAWNED,
            'generation: occupancy alone writes no adoption' )
          or diag _diag_scen( $_[4] );
    },
);
_ready_cell(
    name      => 'generation: tree failure at readiness',
    listeners => sub { return ($SPAWNED) },
    rows      => sub { return },
    judge     => sub {
        my ( $ready, $state ) = @_;
        ok( !$ready,
            'generation: readiness fails closed when the tree cannot prove the generation' )
          or diag _diag_scen( $_[4] );
        ok( !%{$state} || ( $state->{pid} || 0 ) == $SPAWNED,
            'generation: an unproven readiness adopts nothing' )
          or diag _diag_scen( $_[4] );
    },
);
{
    my $swapped = 0;
    my $seen_successor = 0;
    _ready_cell(
        name      => 'generation: swap mid-confirmation',
        listeners => sub {
            $seen_successor++ if $swapped;
            return $swapped ? ($SUCCESSOR) : ($SPAWNED);
        },
        rows => sub {
            return $swapped
              ? [ _row( 40000, 1, $T_OLD ), _row( $SUCCESSOR, 40000, $T_TWO ) ]
              : _own_rows();
        },
        on_sleep => sub { $swapped = 1 },
        judge => sub {
            my ( $ready, $state ) = @_;
            ok( $swapped && $seen_successor >= 1,
                'generation premise: confirmation polled again after the swap' )
              or diag "swapped=$swapped successor reads=$seen_successor " . _diag_scen( $_[4] );
            _not_successor( 'generation: swap mid-confirmation', $ready, $state, $_[4] );
        },
    );
}

{
    my $phase = 1;
    _ready_cell(
        name      => 'transient: tree failure at readiness',
        listeners => sub { return ($SPAWNED) },
        rows      => sub { return $phase == 1 ? undef : _own_rows() },
        on_sleep  => sub { $phase = 2 },
        judge     => sub {
            my ( $ready, $state ) = @_;
            ok( $phase == 2 && $ready,
                'transient: one failed tree query at readiness neither passes unproven nor fails the generation' )
              or diag "phase=$phase ready=" . ( $ready ? 1 : 0 )
              . ' ' . _diag_scen( $_[4] );
        },
    );
}

{
    # And the unproven poll must not count: three polls of
    # budget, three confirmations wanted, the first tree
    # query failed - only two proven confirmations stand,
    # so readiness must not pass. A fix counting occupancy
    # and checking identity once passes the recovery cell
    # above and reds here.
    my $phase = 1;
    _ready_cell(
        name      => 'transient: unproven poll never counts',
        polls     => 3,
        listeners => sub { return ($SPAWNED) },
        rows      => sub { return $phase == 1 ? undef : _own_rows() },
        on_sleep  => sub { $phase = 2 },
        judge     => sub {
            my ( $ready, $state ) = @_;
            ok( $phase == 2 && !$ready,
                'transient: an unproven poll is never one of the confirmations' )
              or diag "phase=$phase ready=" . ( $ready ? 1 : 0 ) . ' ' . _diag_scen( $_[4] );
        },
    );
}

# Descendant readiness (Sana): Group B judged only the
# spawned pid, so a fix binding readiness to the spawned
# process alone - breaking the normal descendant listener,
# or never checking its ticks - would pass whole. The
# start records the descendant and returns it, exactly
# what _restart_web_with_retry hands readiness.
_ready_cell(
    name      => 'control: descendant same generation',
    start_pid => $CHILD,
    listeners => sub { return ($CHILD) },
    rows      => sub { return _own_rows() },
    judge     => sub {
        my ( $ready, $state ) = @_;
        ok( $ready, 'control: descendant same generation readiness succeeds' )
          or diag _diag_scen( $_[4] );
        ok( ( $state->{pid} || 0 ) == $CHILD
              && ( $state->{config_root} || '' ) eq $paths->config_root,
            'control: the recorded descendant keeps its scope through readiness' )
          or diag _diag_scen( $_[4] );
    },
);
_ready_cell(
    name      => 'generation: descendant pid reused',
    start_pid => $CHILD,
    listeners => sub { return ($CHILD) },
    rows      => sub {
        return [ _row( $SPAWNED, 40000, $T_ONE ), _row( $CHILD, $SPAWNED, $T_TWO ) ];
    },
    judge => sub {
        my ( $ready, $state, $recorded ) = @_;
        ok( !$ready,
            'generation: the descendant pid with new ticks is not the recorded generation' )
          or diag _diag_scen( $_[4] );
        ok( $_[3] == 0
              && ( !%{$state} || ( $state->{pid} || 0 ) == $CHILD ),
            'generation: a reused descendant pid gets no state write at all' )
          or diag _diag_scen( $_[4] );
    },
);
_ready_cell(
    name      => 'generation: descendant replaced by successor',
    start_pid => $CHILD,
    listeners => sub { return ($SUCCESSOR) },
    rows      => sub {
        return [ _row( 40000, 1, $T_OLD ), _row( $SUCCESSOR, 40000, $T_TWO ) ];
    },
    judge => sub {
        my ( $ready, $state ) = @_;
        ok( !$ready, 'generation: descendant replaced by successor does not pass' )
          or diag _diag_scen( $_[4] );
        ok( !%{$state} || ( $state->{pid} || 0 ) == $CHILD,
            'generation: the descendant state is never written under a successor' )
          or diag _diag_scen( $_[4] );
    },
);
_ready_cell(
    name      => 'generation: descendant ticks unreadable at readiness',
    start_pid => $CHILD,
    listeners => sub { return ($CHILD) },
    rows      => sub {
        return [ _row( $SPAWNED, 40000, $T_ONE ), _row( $CHILD, $SPAWNED, '' ) ];
    },
    judge => sub {
        my ( $ready, $state ) = @_;
        ok( !$ready, 'generation: descendant readiness fails closed on empty ticks' )
          or diag _diag_scen( $_[4] );
        ok( !%{$state} || ( $state->{pid} || 0 ) == $CHILD,
            'generation: unproven descendant readiness adopts nothing' )
          or diag _diag_scen( $_[4] );
    },
);

# ----------------------------------------------------------------
# Group C: one consistent address snapshot. Only capture is
# stubbed; the enumeration, the address reader and the
# contending filter are the product's own, reading real
# netstat text. Capture answers by seat and poll, never by
# raw call count, so a single snapshot and a re-poll to
# consistency both pass at any calls-per-poll, and only a
# start that judges one call's pids by another call's
# addresses, once, fails.
# ----------------------------------------------------------------
sub _netstat {
    my (@lines) = @_;
    my $text = "\nActive Connections\n\n  Proto  Local Address          Foreign Address        State           PID\n";
    $text .= "  TCP    $_->[0]:$PORT    0.0.0.0:0    LISTENING    $_->[1]\r\n" for @lines;
    return [ $text, '', 0 ];
}

my $BOTH = _netstat( [ '127.0.0.1', $SPAWNED ], [ '127.0.0.2', $FOREIGN ] );
# Capture coderef shapes (Sana, odd/even exact): constant;
# one bad address read, the address seat's first, however
# many enumeration, fallback or other calls stand around
# it; and a whole first poll bad, every seat, however many
# calls that poll makes, consistent from the sleep ending it.
sub _cap_always { my ($v)=@_; return sub { return $v } }
sub _cap_addrs_once { my ($bad,$good)=@_;
    return sub { my ($seat,$poll,$n)=@_;
        return ( $seat eq 'addrs' && $n == 1 ) ? $bad : $good } }
sub _cap_first_poll { my ($bad,$good)=@_;
    return sub { my ($seat,$poll,$n)=@_; return $poll == 0 ? $bad : $good } }
# Addresses never good (Sana, _cap_addrs_never exact): the
# address seat answers bad on every poll, any count, while
# enumeration and every other seat keep the consistent
# table. Exactness is the seat witness, not the outcome
# alone. A two-call start that consulted the address seat
# has a foreign listener it can never place, so it must
# refuse bounded and non-retryable, never start by dropping
# the address-less foreign listener. A single-snapshot fix
# never asks that seat, reads own and 127.0.0.2 in one
# consistent table, and may start the valid listener. An
# outcome-only refusal would red that correct fix; an
# outcome-only start would pass the weakened filter.
sub _cap_addrs_never { my ($bad,$good)=@_;
    return sub { my ($seat,$poll,$n)=@_;
        return $seat eq 'addrs' ? $bad : $good } }
# The seam itself, proven deterministic under interleavings
# a sequence would shift on: odd and even call counts,
# extra seats, and a poll of one call against a poll of five.
{
    my $bad = [ '', 'bad', 1 ];
    for my $extra ( 0, 1, 2, 5 ) {
        my $scen = { calls => {}, capture => _cap_addrs_once( $bad, $BOTH ) };
        _capture_answer( $scen, $_ ) for ( ('enum','fallback','other') x 2 )[ 0 .. $extra-1 ];
        my $first = _capture_answer( $scen, 'addrs' );
        my $again = _capture_answer( $scen, 'addrs' );
        ok( $first == $bad && $again == $BOTH,
            "capture coderef: $extra calls in other seats never move the one bad address read" );
    }
    for my $calls ( 1, 2, 5 ) {
        my $scen = { calls => {}, capture => _cap_first_poll( $bad, $BOTH ) };
        my @first = map { _capture_answer( $scen, 'enum' ) } 1 .. $calls;
        $scen->{calls}{sleeps}++;
        ok( ( grep { $_ == $bad } @first ) == $calls
              && _capture_answer( $scen, 'enum' ) == $BOTH
              && _capture_answer( $scen, 'addrs' ) == $BOTH,
            "capture coderef: a first poll of $calls calls is bad whole, the next consistent" );
    }
    my $scen = { calls => {}, capture => _cap_addrs_never( $bad, $BOTH ) };
    my @answers;
    for my $poll ( 0 .. 3 ) {
        push @answers, _capture_answer( $scen, 'enum' ),
          _capture_answer( $scen, 'addrs' ),
          _capture_answer( $scen, 'addrs' ),
          _capture_answer( $scen, 'other' );
        $scen->{calls}{sleeps}++;
    }
    ok( ( grep { $answers[$_] == $bad } grep { $_ % 4 == 1 || $_ % 4 == 2 } 0 .. $#answers ) == 8
          && ( grep { $answers[$_] == $BOTH } grep { $_ % 4 == 0 || $_ % 4 == 3 } 0 .. $#answers ) == 8,
        'capture coderef: addresses never good on any poll or count, every other seat consistent' );
}

my @snapshots = (
    [   'control: an unrelated 127.0.0.2 listener, one consistent table',
        _cap_always($BOTH), 1,
    ],
    # The holder alone: the foreign holder standing and the
    # own child unbound. The both-listed table ReuseAddr can
    # give is the seam contending control in Group A.
    [   'control: a foreign listener alone on 127.0.0.1 itself',
        _cap_always( _netstat( [ '127.0.0.1', $FOREIGN ] ) ), 0,
    ],
    [   'control: a wildcard foreign listener alone',
        _cap_always( _netstat( [ '0.0.0.0', $FOREIGN ] ) ), 0,
    ],
    [   'snapshot: the 127.0.0.2 listener gone by the address call',
        _cap_addrs_once( _netstat( [ '127.0.0.1', $SPAWNED ] ), $BOTH ), 1,
    ],
    [   'snapshot: the address call fails after enumeration',
        _cap_addrs_once( [ '', 'netstat failed', 1 ], $BOTH ), 1,
    ],
);
for my $case (@snapshots) {
    my ( $name, $seq, $allowed ) = @{$case};
    my $scen = {
        capture => $seq,
        rows        => sub { return _own_rows() },
    };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        ok( ( $scen->{calls}{capture} || 0 ) >= 1,
            "$name premise: the table was read through capture, not bypassed" )
          or diag _diag_scen( $scen, $error );
        if ($allowed) {
            is( $pid, $SPAWNED,
                "$name: the valid 127.0.0.1 start is not killed" )
              or diag _diag_scen( $scen, $error );
            my $state = $manager->web_state || {};
            is( $state->{pid}, $SPAWNED,
                "$name: the proven listener is the one recorded" )
              or diag _diag_scen( $scen, $error );
        }
        else {
            _refusal_cells( $name, $scen, $pid, $error );
        }
    } );
}

# Addresses never good, judged exact by the seat witness.
# Four cells either way, so the plan never moves with the
# fix shape.
for my $case (
    [ 'the address call fails every poll', [ '', 'netstat failed', 1 ] ],
    [ 'the address call never places the foreign listener',
      _netstat( [ '127.0.0.1', $SPAWNED ] ) ],
) {
    my ( $name, $bad ) = @{$case};
    my $scen = { polls => 4, capture => _cap_addrs_never( $bad, $BOTH ),
                 rows => sub { return _own_rows() } };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        ok( ( $scen->{calls}{capture} || 0 ) >= 1,
            "addrs never, $name premise: the table was read through capture" )
          or diag _diag_scen( $scen, $error );
        if ( $scen->{capture_seat}{addrs} ) {
            _refusal_cells( "addrs never, $name, address seat consulted",
                $scen, $pid, $error );
            ok( $error !~ /Address already in use|Unable to confirm dashboard web service stayed running|Unable to start dashboard web service/
                  && ( $scen->{calls}{spawns} || 0 ) == 1
                  && ( $scen->{calls}{sleeps} || 0 ) <= 8,
                "addrs never, $name: consulted and never placed refuses non-retryable, bounded, one spawn" )
              or diag _diag_scen( $scen, $error );
        }
        else {
            is( $pid, $SPAWNED,
                "addrs never, $name: a single snapshot never asking the address seat starts the valid listener" )
              or diag _diag_scen( $scen, $error );
            is( ( $manager->web_state || {} )->{pid}, $SPAWNED,
                "addrs never, $name: the proven listener is recorded" )
              or diag _diag_scen( $scen, $error );
            ok( !grep( { $_ == $SPAWNED } @{ $scen->{terminated} } ),
                "addrs never, $name: the valid child is not ended" )
              or diag _diag_scen( $scen, $error );
            ok( ( $scen->{calls}{spawns} || 0 ) == 1
                  && ( $scen->{calls}{sleeps} || 0 ) <= 8,
                "addrs never, $name: the single-snapshot start is bounded, one spawn" )
              or diag _diag_scen( $scen, $error );
        }
    } );
}

# The filter itself must not weaken (Sana). The snapshot
# cells above can all be passed by dropping address-less
# listeners from contention instead of reading one
# consistent snapshot - which would also drop a contending
# foreign holder whose address read failed. Judged
# directly on the real filter: address-less contends,
# always; only a proven other-address listener does not.
{
    my @filter = (
        [ 'a listener missing from the address map contends',
          { $SPAWNED => ['127.0.0.1'] }, [ $SPAWNED, $FOREIGN ] ],
        [ 'an empty address map, the failed read, contends whole',
          {}, [ $SPAWNED, $FOREIGN ] ],
        [ 'a listener with an empty address list contends',
          { $SPAWNED => ['127.0.0.1'], $FOREIGN => [] }, [ $SPAWNED, $FOREIGN ] ],
        [ 'control: a proven 127.0.0.2 listener does not contend',
          { $SPAWNED => ['127.0.0.1'], $FOREIGN => ['127.0.0.2'] }, [$SPAWNED] ],
        [ 'control: wildcard and same-address contend',
          { $SPAWNED => ['127.0.0.1'], $FOREIGN => ['0.0.0.0'] },
          [ $SPAWNED, $FOREIGN ] ],
    );
    for my $case (@filter) {
        my ( $name, $addrs, $want ) = @{$case};
        my $scen = { addrs => $addrs, listeners => sub { return () },
                     rows => sub { return _own_rows() } };
        _with_seams( $scen, sub {
            my @got = $manager->_port_listeners_contending(
                $PORT, '127.0.0.1', $SPAWNED, $FOREIGN );
            is_deeply( \@got, $want, "filter: $name" )
              or diag _diag_scen($scen);
        } );
    }
}

# Capture failure, late bind, and no listener at all
# (Sana, capture). Group C staged a failed second call
# only: enumeration itself failing, an empty table while
# the child binds, and capture failing every poll stood
# unpinned - and the last is a live hole at the 546 head,
# where a Windows start that never saw a listener returns
# the spawned pid as success, unrecorded and unproven.
# The whole first poll is bad in every seat, fallback
# included, at any call count; consistency stands from
# the sleep ending it.
{
    my $fail  = [ '', 'netstat failed', 1 ];
    my $empty = _netstat();
    for my $case (
        [ 'enumeration fails first', _cap_first_poll( $fail, $BOTH ) ],
        [ 'empty table while the child binds', _cap_first_poll( $empty, $BOTH ) ],
    ) {
        my ( $name, $seq ) = @{$case};
        my $scen = { capture => $seq, rows => sub { return _own_rows() } };
        _with_seams( $scen, sub {
            my ( $pid, $error ) = _start($scen);
            is( $pid, $SPAWNED,
                "capture transient: $name, then the consistent table starts the valid start" )
              or diag _diag_scen( $scen, $error );
            is( $scen->{calls}{spawns} || 0, 1,
                "capture transient: $name recovery is one spawn" )
              or diag _diag_scen( $scen, $error );
        } );
    }
    my $scen = { capture => _cap_always($fail), rows => sub { return _own_rows() } };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( 'capture permanent: no listener ever seen, capture fails every poll',
            $scen, $pid, $error );
    } );
    $scen = { listeners => sub { return () }, rows => sub { return _own_rows() } };
    _with_seams( $scen, sub {
        my ( $pid, $error ) = _start($scen);
        _refusal_cells( 'no listener: an empty table for the whole budget is never a successful start',
            $scen, $pid, $error );
    } );
}

# Capture parity on POSIX: the same three shapes through
# the real ss enumeration, not a stubbed listener list -
# transient failure then the own listener, the holder,
# and failure every poll. POSIX already refuses the last
# (generic, retryable: no listener was ever judged, so no
# permanent wording is demanded here), which is the
# parity the Windows cells above are red against.
{
    my $ss = sub {
        my ($pid) = @_;
        return [ "LISTEN 0 128 127.0.0.1:$PORT 0.0.0.0:* users:((\"perl\",pid=$pid,fd=3))\n",
            '', 0 ];
    };
    my $fail = [ '', '', 1 ];
    my $scen = { capture => _cap_first_poll( $fail, $ss->($SPAWNED) ),
                 addrs => { $SPAWNED => ['127.0.0.1'] } };
    my ( $pid, $error ) = _posix_start($scen);
    ok( ( $scen->{calls}{capture} || 0 ) >= 2,
        'capture parity premise: ss was read through capture and polled again' )
      or diag _diag_scen( $scen, $error );
    is( $pid, $SPAWNED,
        'capture parity POSIX: a failed ss first, then the own listener starts' )
      or diag _diag_scen( $scen, $error );
    $scen = { capture => _cap_always( $ss->($FOREIGN) ),
              addrs => { $FOREIGN => ['127.0.0.1'] } };
    ( $pid, $error ) = _posix_start($scen);
    _refusal_cells( 'capture parity POSIX: the ss holder alone', $scen, $pid, $error );
    $scen = { capture => _cap_always($fail), addrs => {} };
    ( $pid, $error ) = _posix_start($scen);
    _refusal_cells( 'capture parity POSIX: capture fails every poll, no listener ever',
        $scen, $pid, $error );
}

# The hang bounds themselves, proven rather than assumed:
# an unbounded sleep loop and a loop that never sleeps
# must come back as an error no refusal cell can mistake
# for a product refusal.
{
    my $scen = { listeners => sub { return () }, rows => sub { return _own_rows() } };
    my $error = '';
    _with_seams( $scen, sub {
        eval { Developer::Dashboard::RuntimeManager::sleep(0) for 1 .. 500 };
        $error = $@ // '';
    } );
    ok( $error =~ /t1197 seam bound/ && !_loud($error),
        'alarm: an unbounded poll loop reds at the sleep bound, never hangs, never reads as a refusal' );
    # The Windows cap itself, on every leg and with no alarm
    # in play: a no-sleep loop over seam reads, and over
    # capture, reds at the read cap. This is the bound that
    # stands where SIGALRM cannot.
    $scen = { listeners => sub { return () }, rows => sub { return _own_rows() } };
    $error = '';
    _with_seams( $scen, sub {
        eval { $manager->_listener_pids_for_port($PORT) for 1 .. 2000 };
        $error = $@ // '';
    } );
    ok( $error =~ /t1197 seam bound/ && !_loud($error)
          && ( $scen->{calls}{sleeps} || 0 ) == 0,
        'Windows cap: a no-sleep listener loop reds at the read cap, no alarm needed' )
      or diag _diag_scen( $scen, $error );
    $scen = { capture => _cap_always( _netstat() ), rows => sub { return _own_rows() } };
    $error = '';
    _with_seams( $scen, sub {
        eval {
            Developer::Dashboard::RuntimeManager::capture(sub {1})
              for 1 .. 2000;
        };
        $error = $@ // '';
    } );
    ok( $error =~ /t1197 seam bound/ && !_loud($error)
          && ( $scen->{calls}{sleeps} || 0 ) == 0,
        'Windows cap: a no-sleep capture re-poll reds at the read cap, never hangs' )
      or diag _diag_scen( $scen, $error );
  SKIP: {
        skip 'alarm: no SIGALRM bound staged on Windows, the sleep count stands there', 1
          if $^O eq 'MSWin32';
        eval { _alarm_bounded( 1, sub { my $n = 0; $n++ while 1 } ) };
        my $alarm_error = $@ // '';
        ok( $alarm_error =~ /t1197 seam bound/ && !_loud($alarm_error),
            'alarm: a loop that never sleeps reds at the alarm, never hangs the file' );
    }
}

# ----------------------------------------------------------------
# Group D: real Windows, the deciding leg. Real child
# listeners, real netstat, real tree rows with real creation
# ticks, the real accepting probe. Only the spawn and
# terminate seams stand, because the children are this file's
# to start and end; everything the fix judges is production.
# The ordinary start stands first, so a secure start that
# does not start cannot ship. Skipped by name elsewhere: a
# skip is not a pass, and the seam groups above are the
# no-regression evidence on the other legs.
# ----------------------------------------------------------------
my $LISTENER_SCRIPT = <<'CHILD';
use strict;
use warnings;
use IO::Socket::INET;
my ( $addr, $port, $ready ) = @ARGV;
my $sock = IO::Socket::INET->new(
    LocalAddr => $addr, LocalPort => $port, Listen => 8,
    ReuseAddr => 0 );
open my $fh, '>', $ready or die $!;
print {$fh} ( $sock ? "bound " . $sock->sockport . "\n" : "unbound\n" );
close $fh;
my $until = time() + 600;
while ( time() < $until ) {
    if ($sock) {
        $sock->timeout(0.2);
        my $peer = $sock->accept;
        close $peer if $peer;
    }
    else { select undef, undef, undef, 0.2 }
}
CHILD

# Every real child, registered at spawn and reaped in END:
# a die, a failed premise or a harness timeout between
# scenarios must never leave a 600-second listener holding
# a port for the next file on the leg.
my %REAL_CHILDREN;
END {
    my @pids = grep { $_ } keys %REAL_CHILDREN;
    if (@pids) {
        Developer::Dashboard::GoRoutine::terminate_process( $_, 'KILL' )
          for @pids;
        Developer::Dashboard::GoRoutine::wait_process($_) for @pids;
    }
    $manager->_cleanup_web_files if $manager;
}

sub _real_child {
    my ( $addr, $port, $name ) = @_;
    my $ready = File::Spec->catfile( $home, "$name.ready" );
    unlink $ready;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $LISTENER_SCRIPT, $addr, $port, $ready ], {} );
    $REAL_CHILDREN{$pid} = 1 if $pid;
    my $until = time() + 60;
    my $word  = '';
    while ( time() < $until ) {
        if ( open my $fh, '<', $ready ) { $word = <$fh> // ''; close $fh }
        chomp $word;
        last if $word ne '';
        select( undef, undef, undef, 0.05 );
    }
    my ( $bound, $actual ) = split / /, $word;
    return ( $pid, $bound // '', $actual ? $actual + 0 : $port );
}

sub _end_children {
    my (@pids) = @_;
    Developer::Dashboard::GoRoutine::terminate_process( $_, 'KILL' )
      for grep { $_ } @pids;
    Developer::Dashboard::GoRoutine::wait_process($_) for grep { $_ } @pids;
    delete $REAL_CHILDREN{$_} for grep { $_ } @pids;
    return;
}

# Real-leg flake diagnosis: what production reads see at the
# moment of the red - listener pids, the tree rows for the
# pids in play with their ticks, and accepting. Without
# this a Windows flake is undiagnosable from the TAP.
sub _diag_real {
    my ( $port, @pids ) = @_;
    my @listeners = eval { $manager->_listener_pids_for_port($port) };
    my $rows = eval { $manager->_windows_process_tree_rows } || [];
    my %want = map { $_ => 1 } grep { $_ } ( @pids, @listeners );
    return "port=$port listeners=[" . join( ',', @listeners ) . '] rows=['
      . join( ' ',
        map { "$_->{pid}/$_->{ppid}/" . ( $_->{started} // 'none' ) }
        grep { $want{ $_->{pid} } } @{$rows} )
      . '] state_pid=' . ( ( $manager->web_state || {} )->{pid} // 'none' );
}

sub _connects {
    my ( $addr, $port ) = @_;
    # Bounded retry: one attempt flakes on a loaded leg
    # where the accept loop has not been scheduled yet.
    my $until = time() + 10;
    while ( time() < $until ) {
        my $sock = IO::Socket::INET->new(
            PeerAddr => $addr, PeerPort => $port, Proto => 'tcp', Timeout => 2 );
        if ($sock) { close $sock; return 1 }
        select( undef, undef, undef, 0.1 );
    }
    return 0;
}

SKIP: {
    skip 'real Windows listener cells: this leg is not Windows, and a skip is not a pass', 9
      if $^O ne 'MSWin32';

    # ReuseAddr 0, said rather than defaulted: on Windows
    # SO_REUSEADDR lets a second process bind an address
    # already held, which would unstage the holder cell.
    # Named limit (Sana): the product server binds with
    # ReuseAddr 1, so a real product child may stand beside
    # a holder where this child cannot bind. These cells
    # judge RuntimeManager given the table that stands, not
    # the product bind outcome; the both-listed table is
    # the Group A seam contending control, and no real cell
    # is made to depend on duplicate-bind behaviour. No probed free port
    # either - closing a probe and rebinding its port is a
    # race any process on a loaded leg can win, and that was
    # a flake root: the first child of each scenario binds
    # port 0 and reports the port it actually holds, and
    # only the second child is aimed at it.
    my $run_real = sub {
        my ( $own_pid, $code ) = @_;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
          sub { return ('perl.exe') };
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
          sub { return $own_pid };
        local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
          sub { return 1 };
        # The children are this file's to end, in _end_children
        # and END: a direct product KILL and wait here would
        # leave the file waiting a second time on a reaped pid.
        local *Developer::Dashboard::GoRoutine::terminate_process =
          sub { return 1 };
        local *Developer::Dashboard::GoRoutine::wait_process =
          sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls =
          sub { return 30 };
        $manager->_cleanup_web_files;
        return $code->();
    };

    # The ordinary start, nothing else on the port.
    my ( $own, $word, $port ) = _real_child( '127.0.0.1', 0, 'ordinary' );
    ok( $word eq 'bound' && _connects( '127.0.0.1', $port ),
        'real Windows premise: the own child listener is bound and accepting' );
    $run_real->( $own, sub {
        my $pid = eval {
            $manager->_start_web_windows_background(
                host => '127.0.0.1', port => $port, workers => 1, ssl => 0 );
        };
        my $error = $@ // '';
        is( $pid, $own,
            'real Windows: an ordinary proven start starts and records its listener' )
          or diag "error=$error " . _diag_real( $port, $own );
        ok( $manager->_web_runtime_ready( $own, $port, '127.0.0.1' ),
            'real Windows: the same generation passes readiness on production reads' );
    } );
    _end_children($own);

    # An unrelated listener on 127.0.0.2, proven by connecting
    # to both addresses before the start is judged.
    # The bystander takes port 0 on 127.0.0.2; the same port
    # on 127.0.0.1 is the one thing port 0 cannot promise,
    # so an own child that cannot bind there restages the
    # pair on a fresh port, bounded, rather than flaking.
    my ( $foreign, $fword, $own2, $word2 );
    for my $try ( 1 .. 5 ) {
        ( $foreign, $fword, $port ) =
          _real_child( '127.0.0.2', 0, "bystander$try" );
        last if $fword ne 'bound';
        ( $own2, $word2 ) = _real_child( '127.0.0.1', $port, "beside$try" );
        last if $word2 eq 'bound';
        _end_children( $own2, $foreign );
        ( $foreign, $own2 ) = ();
    }
  SKIP: {
        skip 'real Windows: this host does not bind 127.0.0.2, named rather than passed', 3
          if $fword ne 'bound';
        ok( $word2 eq 'bound'
              && _connects( '127.0.0.1', $port )
              && _connects( '127.0.0.2', $port ),
            'real Windows premise: both addresses accept on the one port' );
        $run_real->( $own2, sub {
            my $pid = eval {
                $manager->_start_web_windows_background(
                    host => '127.0.0.1', port => $port, workers => 1, ssl => 0 );
            };
            my $error = $@ // '';
            is( $pid, $own2,
                'real Windows: a foreign 127.0.0.2 listener does not block 127.0.0.1' )
              or diag "error=$error " . _diag_real( $port, $own2, $foreign );
            my $state = $manager->web_state || {};
            is( $state->{pid}, $own2,
                'real Windows: the own generation, never the bystander, is recorded' );
        } );
        _end_children($own2);
    }
    _end_children($foreign);

    # The contending control: the foreign listener holds the
    # requested address itself, so the own child cannot bind.
    my ( $holder, $hword, $hport ) = _real_child( '127.0.0.1', 0, 'holder' );
    $port = $hport;
    my ( $own3,   $word3 ) = _real_child( '127.0.0.1', $port, 'refused' );
    ok( $hword eq 'bound' && $word3 eq 'unbound' && _connects( '127.0.0.1', $port ),
        'real Windows premise: the foreign listener holds the requested address' );
    $run_real->( $own3, sub {
        my $pid = eval {
            $manager->_start_web_windows_background(
                host => '127.0.0.1', port => $port, workers => 1, ssl => 0 );
        };
        my $error = $@ // '';
        ok( !defined $pid && $error ne '',
            'real Windows: contending foreign contention still refuses loudly' )
          or diag "pid=" . ( $pid // 'undef' ) . " own bind word=$word3 "
          . _diag_real( $port, $own3, $holder );
        ok( _no_state(),
            'real Windows: the refused start records no scope under the holder' );
    } );
    _end_children( $own3, $holder );
}

$manager->_cleanup_web_files;
done_testing();

__END__

=head1 NAME

t/1197-issue579-windows-listener-races.t - Windows listener
ownership, generation and address snapshot pins

=head1 PURPOSE

Pins issue 579 whole: no configuration scope is recorded for
a Windows listener without positive ownership evidence (the
listener in the process tree, in the spawned family, with
readable creation ticks no older than the spawned process);
tree failure, an absent pid, empty ticks and a reused pid all
fail closed loudly with no state left; readiness and adoption
are bound to the generation that passed selection, the pid
plus its creation ticks, so occupancy alone, a successor, a
reused pid, a tree failure and a swap mid-confirmation never
pass and never inherit the predecessor's state or config
root; and the address judgement reads one consistent
snapshot, so an unrelated 127.0.0.2 listener cannot kill a
valid 127.0.0.1 start through a second netstat call, while
same-address and wildcard contention still refuse. Success
controls stand in every group, so refusing everything fails.
Real Windows cells run the production reads against real
child listeners; they skip by name elsewhere.

=head1 WHY IT EXISTS

CodeRabbit on PR 554 found three listener lifecycle races
beside the 546 read-only gate, judged true by the 546 tester
and taken out of 546 so the gate was not held open by the
next race: absence of evidence treated as ownership, editor
policy scope carried across a generation handoff, and
unfiltered Windows addresses. 546 landed the contending
filter; the two-call snapshot, the unproven adoption and the
generation handoff stood. Ryan ruled the design on 18 Dec
2026: pid plus creation ticks, fail closed.

=head1 WHEN TO USE

Run when changing the Windows start path, the foreign or
proven listener judgements, the process tree rows, readiness
or adoption, listener enumeration, the address reader or the
contending filter.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch -Ilib t/1197-issue579-windows-listener-races.t

The Windows leg is the deciding leg for the real cells; the
seam groups run everywhere.

=head1 WHAT USES IT

The issue 579 cycle: June's pins, the second-tester pin
attack, Stefan's implementation, the hostile read and the
branch proof on all legs.

=head1 EXAMPLES

A listener absent from the tree is adopted with the caller's
config root at the 546 head, so that cell is red; the proven
spawned listener beside it starts and records its scope, so
the control is green. A successor taking the port after
selection passes readiness on occupancy at the 546 head and
inherits the predecessor's state; after the fix readiness
fails and no successor write stands.

=cut
