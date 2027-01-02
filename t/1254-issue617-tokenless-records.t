use strict;
use warnings;

# Issue 617 (479 follow-up): the serve workers starter is
# tokenless pre-helper, and tokenless record writers can
# deadlock a start/stop road. Pins first stacked on the
# 479 head 79ef3224e (18 Dec 2026), re-verified whole at
# merged master b2eb8ee0 (19 Dec 2026, 479 PR 582 and 372
# in), then hardened: 154 tests, 75 designed reds, 79
# green at bb9421092, every control green (the held
# premises red by design while no seam stands). Merged
# 479 already closed, so not re-pinned as faults: the
# proven gate and strangers never signalled, token-exact
# standing and stopped controls, the serve starting
# record, gate-approved generation fields
# (_approved_record_identity_fields, complete or undef),
# listener adoption (failed token read mints nothing),
# real supervisor, loop and ajax records token-exact, and
# the menu record. What remains red is this ticket whole:
# workers starter pre-helper, the base writers, legacy
# deadlock and naming. Proven identity stands in full: only recorded
# pid plus ticks/creation plus own scope, rechecked before
# signals; tokenless, legacy or ambiguous processes are
# named, never killed. Nothing here re-widens a sweep:
# 479's shape refusal of 'serve workers' in the late watch
# and sweep (t/09) is not asked to move - the starter must
# prove itself by a record or marker its own road mints,
# and only when it actually starts the web service.
#
# Writer census at 79ef3224e, every identity-record writer:
# 1. Web state, _write_web_state. Identity continuity keeps
#    a same-pid token, but a first write whose
#    _record_identity_fields token read failed, and the
#    error/stopped final writes in _run_web_child when no
#    tokened record stands, publish pid with no token.
# 2. Supervisor state, _write_collector_supervisor_state.
#    Self-writes stamp a token; a spawner write for another
#    pid with a failed token read publishes pid tokenless.
# 3. Collector loop, _write_loop_state. Same shape: self
#    stamps, another pid tokenless stands.
# 4. Ajax rewrite, _write_ajax_spawn_record: prints
#    starttime unconditionally, empty when the record has
#    none. The initial ajax writer in PageRuntime already
#    writes none without a token - the shape to copy.
# 5. System menu instance record, SystemMenu::Runner
#    (missed in the first census, cross-pair attack). On a
#    token platform the claim and completion already refuse
#    a tokenless record, pinned below so 617 cannot regress
#    it. None mode (Windows) writes pid only by 436's
#    design, the menu unsupported there: named for Ryan,
#    not silently claimed complete-or-none.
# 6. Bare pidfiles (web, supervisor, collector .pid) carry
#    a number only. 479 made them discovery, never proof;
#    they are not identity records and are not pinned here,
#    but no road may treat one as a standing generation.
# _record_identity_fields and _loop_identity_fields are the
# common root: a failed token read returns kind and scope
# with no token, and every caller publishes it anyway.
#
# The deadlock, by code and staged below:
# _refuse_start_over_standing_record judges the recorded
# pid's liveness alone - no token, no status. A tokenless
# or stopped record whose pid is live (recycled, or a
# stranger) refuses every start for ever, while a stop
# correctly refuses to signal the unproven holder. Start
# blocked, stop cannot clear it: that is the deadlock.
#
# AC1 premise, corrected (cross-pair attack): the first
# cell SIGSTOPped the core 0.5 seconds after its cmdline
# appeared on an occupied port. That cmdline stands at exec,
# before the core loads, saves config, checks running_web or
# reaches serve_all, and nothing checked the helper absent -
# so it could hold a process that had started nothing, and
# would stay red under a correct fix minting the record
# anywhere in the workers branch. Premise wrong, retired.
# The cell now demands the hold seam explicitly. Contract
# for the implementer: in the serve workers road, service
# not running, after minting the complete starter record
# and before serve_all spawns any helper, when DD_TEST_MODE
# is truthy and DD_TEST_HOLD_SERVE_WORKERS names a path, write
# "<path>.held" carrying exactly the starter pid and one
# newline, nothing else, and wait until "<path>.release"
# stands or the bound expires, then proceed with the serve
# either way. The bound is 600 seconds unless
# DD_TEST_HOLD_SERVE_WORKERS_BOUND names a positive number
# of seconds in test mode; an unbounded wait, a release
# road nobody reads, and a bound that dies instead of
# serving are all faults, each pinned below. Test-mode
# only: the hold variable alone must be ignored (pinned),
# though an operator setting both variables in production
# can still hold a start bounded - DD_TEST_MODE is an
# environment switch, not a security boundary, and the
# earlier no-production-hold claim was an overclaim. The
# 600 second default is judged from the loud warning's
# effective bound, never waited; the hold also sustains
# through every cell and still stands at the pre-stop
# re-premise, so a 15 second hold cannot green. Timing
# floors alone are backwards under load - a slow startup
# hides an instant proceed - so helper absence (no
# descendant, no record) is the discriminator beside
# every floor. A double-forked unrecorded helper escapes
# that check; no such road stands in serve_all today and
# it would be unprovable by 479's gate, named. No helper while held means more
# than no listener: no descendant of the starter in the
# native table and no own identity record naming another
# live pid, since a helper can stand unlistening, and a
# detached one still names the starter as parent while it
# lives or stands in its own record.
# Until seam and record land the cell is red by design: the
# starter serves and exits, no held file, and every
# stoppable cell requires the held premise so an exited
# starter cannot pass vacuously.
#
# June attack round (19 Dec 2026, grounds not posted, own
# audit): a writer that died passed complete-or-none, a gate
# that died proved nobody, a stop that crashed before its
# JSON counted completed, an empty-string token read as a
# token, a sleeper whose handlers never installed stood
# silent, and the final signal cell never required the
# strangers alive (KILL is untrappable). All closed below:
# crash reds, never greens. Guard naming is captured from
# warnings AND stderr, since the channel is unruled.
#
# Ryan ruling, 19 Dec 2026: option A, the hold seam as
# pinned WITH safeguards. (1) Arming it warns loudly, and
# the warning states the effective bound, in the shape
# 'bound <seconds>', so cap and invalid handling are
# observable without a suite waiting 600 seconds.
# (2) DD_TEST_MODE must be truthy: =0 and empty never arm
# it, merely standing is not enough. (3) A bound override
# is capped at the 600 second default. (4) An invalid
# bound is ignored in favour of the default, never an
# instant proceed and never a death. A starter whose own
# token cannot be read proceeds with no record and a loud
# warning, the helper minting its own; a token-read
# failure never stops the dashboard. Limit, honest: no
# seam can fail a real starter's token read, so proceed
# and no-record are pinned at the web writer with the
# token seam undef, and the loud half on the real road is
# contract here, judged at the implementation head by
# reading, not claimed staged.
# Ryan, 19 Dec 2026: the pinned contract is ACCEPTED on
# loud death (a dying gate or writer reds loud, never
# greens), kind (every complete record judged kind and
# own scope exact) and naming (pid and word on one line,
# warnings and stderr). Not weakened here. This round
# fixes the pin artefacts only: readers return undef when
# no file stands, so dereferencing one crashed the file
# under a correct fix that writes nothing, and a reader
# that died read as no record and greened; staging writes
# were non-atomic, listener and record judgements single
# probes racing the product, and a death mid-cell leaked
# helpers no END block knew. Named residual: a free port
# is closed before the product binds it, a race no test
# can close whole; own-record judgement beside every
# listener is the discriminator, never bare TCP alone.
# Still unruled: what 'set aside safely' means on disk
# (these pins require only named, not signalled, and the
# road completes), and which port a
# workers starter record names on the defaults.

use Config ();
use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Test::More;
use Time::HiRes qw(sleep time);

# Ambient env is not staging: a CI or operator DD_TEST_* or
# DEVELOPER_DASHBOARD_* (state root, menu lock, web port,
# hold bound above all) must never leak into a module load,
# a cell or a spawned child. Cells set exactly what they need.
BEGIN { delete @ENV{ grep { /\A(?:DD_TEST_|DEVELOPER_DASHBOARD_)/ } keys %ENV } }

use lib 'lib';
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::SystemMenu::Runner;


my $repo = getcwd();

# One child PERL5LIB for every spawn seat, native path
# separator: a literal colon is broken on Windows (C:\...
# splits at the drive), the leg still owed, and five
# hand-written joins are five chances for one seat to drift
# back. blib first, ambient PERL5LIB kept whole after it.
sub _child_perl5lib {
    return join $Config::Config{path_sep},
      grep { defined && $_ ne '' }
      ( File::Spec->catdir( $repo, 'blib', 'arch' ),
        File::Spec->catdir( $repo, 'blib', 'lib' ), $ENV{PERL5LIB} );
}
my @own;
my %own_token;
my @instances;
my @strangers;

# Cleanup signals own spawned processes only, proven
# (Ryan, 19 Dec 2026). A bare pid is never proof, in this
# file least of all: a recorded helper may be tokenless,
# stale or recycled to a stranger, and the records under
# judgement are exactly the ones that cannot be trusted,
# so no cleanup road reads one. Every process this file
# spawns is registered with the start token captured at
# spawn; cleanup signals it only while that token still
# proves it, through validate_and_signal, plus the
# descendants standing in the same table snapshot as a
# proven root, each by its own token from that snapshot.
# A helper already detached from a dead root is not
# signalled here: the product stop roads in the cells and
# the lifetime pid are its bound, named rather than
# guessed at. On Windows no table token stands; the spawn
# layer holds a handle per child until it is collected, so
# an own spawned child not yet exited cannot have had its
# pid reissued, and that is the only tokenless signal here.
sub _row617 {
    my ($pid) = @_;
    return undef if !$pid || $pid !~ /\A\d+\z/;
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return ( !$@ && ref $row eq 'HASH' ) ? $row : undef;
}

sub _register_own {
    my ($pid) = @_;
    return $pid if !$pid || exists $own_token{$pid};
    my $token;
    my $d = time() + ( $^O eq 'MSWin32' ? 0 : 2 );
    while (1) {
        my $row = _row617($pid);
        $token = $row->{start_token} if $row;
        last if defined $token || time() >= $d
          || Developer::Dashboard::GoRoutine::process_exited($pid);
        sleep 0.05;
    }
    $own_token{$pid} = $token;
    push @own, $pid;
    return $pid;
}

sub _signal_proven {
    my ( $pid, $token ) = @_;
    return 0 if !$pid || $pid == $$;
    if ( defined $token && $token ne '' ) {
        my $v = eval {
            Developer::Dashboard::GoRoutine::validate_and_signal( $pid, $token, 9 );
        };
        return ( !$@ && ref $v eq 'HASH' && $v->{signalled} ) ? 1 : 0;
    }
    return 0 if $^O ne 'MSWin32' || !exists $own_token{$pid};
    return Developer::Dashboard::GoRoutine::process_exited($pid)
      ? 0 : ( kill( 9, $pid ) ? 1 : 0 );
}

# One proven own root and its tree, descendants first so
# none is reparented out of the snapshot by the root death.
sub _kill_own_tree {
    my ($root) = @_;
    return if !$root || !exists $own_token{$root};
    my $token = $own_token{$root};
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
    my @rows  = @{ $table->{rows} || [] };
    my ($row) = grep { ( $_->{pid} // 0 ) == $root } @rows;
    if ( $row && defined $token && ( $row->{start_token} // '' ) eq $token ) {
        my %by = map { $_->{pid} => $_ } @rows;
        my $desc = eval {
            Developer::Dashboard::GoRoutine::descendants_of( \@rows, $root );
        } || [];
        my %stranger = map { $_ => 1 } @strangers;
        for my $pid ( map { ref $_ ? $_->{pid} : $_ } @$desc ) {
            next if !$pid || $stranger{$pid} || !$by{$pid};
            _signal_proven( $pid, $by{$pid}{start_token} );
        }
    }
    _signal_proven( $root, $token );
}

# A death mid-cell must leak no own child: every process
# this file spawned, proven as above, on die and on TERM
# or INT too, since a default signal death runs no END.
END {
    _kill_own_tree($_) for @own;
    my $d = time() + 5;
    sleep 0.1 while time() < $d
      && grep { !Developer::Dashboard::GoRoutine::process_exited($_) } @own;
}
$SIG{TERM} = $SIG{INT} = sub { exit 2 };

sub _manager {
    my ($home) = @_;
    my $paths  = Developer::Dashboard::PathRegistry->new(
        home => $home,
        cwd  => $home,
    );
    my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $store  = Developer::Dashboard::Collector->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $store, files => $files, paths => $paths );
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "no app in this file\n" },
        config => $config, files => $files, paths => $paths, runner => $runner,
    );
    push @instances, $manager;
    return ( $manager, $paths, $files, $config, $runner );
}

our $signal_file;
my $sleeper_count = 0;
sub _sleeper {
    # kill(0) proves alive, never unsignalled (Ruth): the
    # innocent records every trappable signal it receives.
    my $ready = $signal_file . '.ready.' . ++$sleeper_count;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', q{
            my $f = $ARGV[0];
            for my $s (qw(TERM INT HUP USR1 USR2 PIPE)) {
                $SIG{$s} = sub { open my $h, '>>', $f; print {$h} "$s\n"; close $h };
            }
            open my $r, '>', $ARGV[1]; close $r;
            while (1) { sleep 1 }
          }, $signal_file, $ready ], {} );
    _register_own($pid);
    push @strangers, $pid;
    my $d = time() + 10;
    sleep 0.05 while time() < $d && !-e $ready;
    die "i617 sleeper $pid never installed its signal handlers\n" if !-e $ready;
    return $pid;
}

sub _write_raw {
    my ( $file, $data ) = @_;
    my ($dir) = $file =~ /\A(.*)[\/\\][^\/\\]+\z/;
    make_path($dir) if $dir && !-d $dir;
    # Atomic: a product road polling the path (the release
    # file above all) never sees a partial or empty file.
    my $tmp = "$file.i617.$$";
    open my $fh, '>:raw', $tmp or die "$tmp: $!";
    print {$fh} ref $data ? json_encode($data) : $data;
    CORE::close $fh;
    rename $tmp, $file or die "rename $file: $!";
}

# One real serve-workers starter in an isolated home, hold
# seam armed. A bound, when given, rides the test-mode
# override; without one the contract default stands, so a
# release cell cannot be passed by the bound expiring.
sub _spawn_held_starter {
    my ( $home, $port, $hold, $bound, $mode ) = @_;
    _isolate_realtime617( $home, $port );
    my $starter;
    {
        local $ENV{HOME} = $home;
        local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
        local $ENV{DD_TEST_MODE} = defined $mode ? $mode : 1;
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS} = $hold;
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS_BOUND} = $bound;
        delete $ENV{DD_TEST_HOLD_SERVE_WORKERS_BOUND} if !defined $bound;
        local $ENV{PERL5LIB} = _child_perl5lib();
        $starter = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'serve', 'workers', '2',
              '--host', '127.0.0.1', '--port', $port ],
            { cwd => $home, stdout => "$home/out", stderr => "$home/err" } );
    }
    _register_own($starter);
    my $deadline = time() + 90;
    sleep 0.1 while time() < $deadline && !-e "$hold.held"
      && !Developer::Dashboard::GoRoutine::process_exited($starter);
    # The file can stand a breath before its one line is
    # flushed; wait briefly for a newline-ended read so a
    # correct seam is never faulted for the race, while
    # wrong content still stands to be judged exact.
    my $content = '';
    my $flush = time() + 5;
    while (1) {
        if ( open my $fh, '<', "$hold.held" ) { local $/; $content = <$fh> // ''; CORE::close $fh }
        last if $content =~ /\n\z/ || time() >= $flush || !-e "$hold.held";
        sleep 0.05;
    }
    # CodeRabbit 4991033163: the bound is the child's, so
    # it is measured from the child's own marker timestamp,
    # never from when a loaded parent finished reading it.
    # The marker mtime stands just before the timer starts,
    # so a floor from it overstates the wait slightly; the
    # slack in the floors covers that gap. Named limit
    # (June): a parent resuming only after the bound can
    # still false-red an immediate listener probe - a load
    # limit of the cell, never an instant proceed passing.
    my $held_at = ( Time::HiRes::stat("$hold.held") )[9] // time();
    my $held = $content eq "$starter\n"
      && !Developer::Dashboard::GoRoutine::process_exited($starter) ? 1 : 0;
    return ( $starter, $held, $content, $held_at );
}

# The arming warning, polled briefly: loud means it stands
# in the starter's own output while it is held, not after.
sub _hold_output {
    my ($home) = @_;
    my $out = '';
    my $deadline = time() + 10;
    while ( time() < $deadline ) {
        $out = _slurp617( "$home/out", "$home/err" );
        last if $out =~ /hold/i;
        sleep 0.25;
    }
    return $out;
}

# Every real serve home gets its own realtime port, probed
# free just before the spawn and written through the
# product's own web settings (the t/09 proof 1145 shape).
# Unseeded, a fresh home binds the box-wide default 7531,
# so any neighbour serve standing on it - a parallel copy
# of this file above all, whose foreground serves hold it
# for seconds - makes this serve's companion bind fail,
# and the staging parent then terminates its own child
# before the web listener ever stands: the release cell
# read exactly that on 20 Dec 2026, no listener in 120
# seconds beside green premises, reproduced controlled by
# occupying the configured realtime port (starter dead in
# about 2 seconds, staging naming the realtime port, web
# listener never; free, listener in about 3 seconds).
# The web port itself was never the collision: it is an
# OS ephemeral, and a foreign listener there would have
# answered the poll, not silenced it. Named residual, as
# t/09: a probed port is unreserved through a hold, so an
# ephemeral redraw by a neighbour inside that window can
# still take it - the starter diag below names that death
# instead of leaving a bare red.
sub _isolate_realtime617 {
    my ( $home, $web_port ) = @_;
    my $port = _free_port();
    $port = _free_port() while defined $web_port && $port == $web_port;
    my ( undef, undef, undef, $config ) = _manager($home);
    $config->save_global_web_settings( websocket_port => $port );
    return $port;
}

# A workers serve that never listens must say why: the
# starter's own output carries the staging death (a held
# realtime or web port, a build failure), and its exited
# state splits a dead starter from a slow one. Without
# this, a 120 second no-listener red is undiagnosable.
sub _starter_diag617 {
    my ( $home, $starter ) = @_;
    return 'starter=' . ( $starter // 'undef' )
      . ' exited='
      . ( $starter && Developer::Dashboard::GoRoutine::process_exited($starter) ? 1 : 0 )
      . ' output: ' . _slurp617( "$home/out", "$home/err" );
}

sub _free_port {
    my $probe = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp' )
      or die "cannot find a port: $!";
    my $port = $probe->sockport;
    CORE::close $probe;
    return $port;
}

sub _listens_within {
    my ( $port, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my $sock = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 2 );
        if ($sock) { CORE::close $sock; return 1 }
        sleep 0.25;
    }
    return 0;
}

# Timing floors (cross-pair attack: a seam that writes the
# held file and proceeds at once passed both exit cells,
# and a single no-listener probe a breath after the held
# file proves nothing, since a serve takes seconds to
# listen). Load only stretches these windows, never
# shrinks them: no listener may stand at any poll inside
# a floor window, and the bound cell judges when the
# first listener actually stood.
sub _listener_stands {
    my ($port) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 2 );
    CORE::close $sock if $sock;
    return $sock ? 1 : 0;
}

sub _no_listener_until {
    my ( $port, $until ) = @_;
    while ( time() < $until ) {
        return 0 if _listener_stands($port);
        sleep 0.25;
    }
    return _listener_stands($port) ? 0 : 1;
}

sub _first_listener_within {
    my ( $port, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        return time() if _listener_stands($port);
        sleep 0.25;
    }
    return undef;
}

sub _no_helper_standing {
    my ( $manager, $starter ) = @_;
    # Table and records are two snapshots, never one: a
    # helper spawning between them escapes a single pass,
    # so the whole judgement must stand twice.
    return 0 if !_no_helper_once( $manager, $starter );
    sleep 0.25;
    return _no_helper_once( $manager, $starter );
}

sub _no_helper_once {
    my ( $manager, $starter ) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return 0 if !$table || $table->{table_absent};
    my @rows = @{ $table->{rows} || [] };
    my ($own) = grep { ( $_->{pid} // 0 ) == $starter } @rows;
    return 0 if !$own;
    my @desc = @{ Developer::Dashboard::GoRoutine::descendants_of( \@rows, $starter ) || [] };
    my @records = eval { $manager->_identity_records };
    return 0 if $@;    # a failed records read is not no records
    my @other = grep { $_->{pid} && $_->{pid} =~ /\A\d+\z/
        && $_->{pid} != $starter && kill( 0, $_->{pid} ) } @records;
    return ( !@desc && !@other ) ? 1 : 0;
}

sub _cleanup_instance {
    my ( $manager, $starter ) = @_;
    # The manager's records name nobody for cleanup: they
    # are the artefacts under judgement, tokenless and
    # stale shapes included. Only the proven own root this
    # cell spawned, and its snapshot tree, is signalled.
    _kill_own_tree($starter) if $starter;
}

# Real d2 stop in one isolated home, bounded. Returns
# (exited, output) so a caller can judge naming as well as
# completion; the stop child is always reaped by KILL here.
my $stop_count = 0;
sub _real_d2_stop {
    my ($stop_home) = @_;
    my $tag = ++$stop_count;    # a home driven twice never reads the first stop's output
    my %env = (
        HOME => $stop_home,
        DEVELOPER_DASHBOARD_LIFETIME_PID => $$,
        PERL5LIB => _child_perl5lib(),
    );
    my $stop;
    {
        local @ENV{ keys %env } = values %env;
        local $ENV{DD_TEST_MODE}; delete $ENV{DD_TEST_MODE};
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS}; delete $ENV{DD_TEST_HOLD_SERVE_WORKERS};
        $stop = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'stop', '-o', 'json' ],
            { cwd => $stop_home,
              stdout => "$stop_home/stop-out-$tag",
              stderr => "$stop_home/stop-err-$tag" } );
    }
    _register_own($stop);
    my $deadline = time() + 120;
    sleep 0.25 while time() < $deadline
      && !Developer::Dashboard::GoRoutine::process_exited($stop);
    my $exited = Developer::Dashboard::GoRoutine::process_exited($stop) ? 1 : 0;
    _kill_own_tree($stop);
    my $reap = time() + 10;
    sleep 0.1 while time() < $reap
      && !Developer::Dashboard::GoRoutine::process_exited($stop);
    my $output = '';
    for my $file ( "$stop_home/stop-out-$tag", "$stop_home/stop-err-$tag" ) {
        if ( open my $fh, '<', $file ) { local $/; $output .= <$fh> // ''; CORE::close $fh }
    }
    # Exited alone counted a crash as completed: the stop's
    # own JSON, printed at its end, must stand too.
    $exited = 0 if $output !~ /"action"\s*:\s*"stop"/;
    return ( $exited, $output );
}

sub _slurp617 {
    my $out = '';
    for my $f (@_) { if ( open my $fh, '<', $f ) { local $/; $out .= <$fh> // ''; CORE::close $fh } }
    return $out;
}

# A gate that dies must red the file, never prove nobody.
sub _gate617 {
    my ( $m, @args ) = @_;
    my $v = eval { $m->_identity_gate(@args) };
    die "i617 identity gate died: $@" if $@ || !ref $v;
    return $v;
}

# Readers return undef when no file stands and die on a
# torn one: undef dereferenced crashed this file under a
# correct fix writing nothing, and a death read as none.
# Absent is {}, death is a tokenless sentinel that reds.
sub _read617 {
    my ($code) = @_;
    my $record = eval { $code->() };
    return { pid => -617, died => "$@" } if $@;
    return ref $record eq 'HASH' ? $record : {};
}

# A stop returning is not a socket closed that breath, and
# a listener standing is not a record written that breath:
# poll bounded, never a single racing probe. Pre-stop
# premises stay instant probes on purpose.
sub _listener_gone_within {
    my ( $port, $seconds ) = @_;
    my $deadline = time() + ( $seconds // 30 );
    while ( time() < $deadline ) {
        return 1 if !_listener_stands($port);
        sleep 0.25;
    }
    return _listener_stands($port) ? 0 : 1;
}

sub _own_record617 {
    my ( $m, $port, $stranger ) = @_;
    my $deadline = time() + 30;
    while (1) {
        my $r = _read617( sub { $m->web_state } );
        # Complete content, never pid and port alone (June
        # re-attack root cause): a tokenless, wrong-kind or
        # wrong-scope record under a fresh pid is not own.
        if ( !$r->{died} && ( $r->{port} // 0 ) == $port
          && ( $r->{pid} // 0 ) > 0
          && ( !defined $stranger || $r->{pid} != $stranger )
          && ( $r->{kind} // '' ) eq 'serve'
          && ( $r->{runtime} // '' ) eq $m->{paths}->state_root
          && ( $r->{home} // '' ) eq $m->{paths}->home ) {
            my %live = $m->_record_identity_fields( $r->{pid}, 'serve' );
            return 1 if _token_generation_same617( $r, \%live );
        }
        return 0 if time() >= $deadline;
        sleep 0.25;
    }
}

# Guard naming channel is unruled: warnings and stderr both.
sub _captured617 {
    my ($code) = @_;
    my @warnings;
    my $stderr = '';
    open my $fh, '>', \$stderr or die "capture: $!";
    my $ok = do {
        local *STDERR = $fh;
        local $SIG{__WARN__} = sub { push @warnings, $_[0] // '' };
        eval { $code->(); 1 };
    };
    my $error = $@;
    CORE::close $fh;
    return ( $ok, $error, join( '', @warnings ) . $stderr );
}

# One real foreground serve in an isolated home. Returns
# (pid, served); output stands in out-<tag>/err-<tag> so a
# sequence never reads an earlier run's naming.
sub _real_foreground_serve {
    my ( $h, $port, $tag ) = @_;
    _isolate_realtime617( $h, $port );
    my $serve;
    {
        local $ENV{HOME} = $h;
        local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
        local $ENV{DD_TEST_MODE}; delete $ENV{DD_TEST_MODE};
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS}; delete $ENV{DD_TEST_HOLD_SERVE_WORKERS};
        local $ENV{PERL5LIB} = _child_perl5lib();
        $serve = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'serve', '--foreground',
              '--host', '127.0.0.1', '--port', $port ],
            { cwd => $h, stdout => "$h/out-$tag", stderr => "$h/err-$tag" } );
    }
    _register_own($serve);
    my $deadline = time() + 90;
    my $served = 0;
    while ( time() < $deadline ) {
        if ( _listener_stands($port) ) { $served = 1; last }
        last if Developer::Dashboard::GoRoutine::process_exited($serve);
        sleep 0.25;
    }
    return ( $serve, $served );
}


my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
my ( $manager, $paths, $files, $config, $runner ) = _manager($home);
$signal_file = "$home/i617-signals";
my $innocent = _sleeper();
ok( kill( 0, $innocent ), 'premise: the innocent sleeper stands' );

# AC3: tokenless legacy never deadlocks, never signalled.
for my $case (
    [ 'tokenless running', { pid => $innocent, port => 1, status => 'running' } ],
    [ 'stopped, pid recycled', { pid => $innocent, port => 1, status => 'stopped' } ],
    [ 'pid only', { pid => $innocent } ],
  )
{
    my ( $name, $record ) = @$case;
    _write_raw( $files->web_state, $record );
    my $started = time();
    my ( $ok, $error, $named617 )
      = _captured617( sub { $manager->_refuse_start_over_standing_record } );
    ok( $ok, "617 legacy: a $name web record naming a live stranger does not refuse the start" )
      or diag "error: $error";
    ok( time() - $started < 30, "617 legacy: the $name judgement is bounded" );
    like( $named617, qr/(?:tokenless|legacy|unproven|no (?:start )?token)[^\n]*\b$innocent\b|\b$innocent\b[^\n]*(?:tokenless|legacy|unproven)/i,
        "617 legacy: the $name record is named, not silently dropped" );
    ok( kill( 0, $innocent ), "617 legacy: the stranger is never signalled ($name)" );
}

# Control: a proven standing record still refuses, so
# refusing nothing cannot pass.
{
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; control owed', 2
          if !defined $identity{startticks} && !defined $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my $ok = eval { $manager->_refuse_start_over_standing_record; 1 };
        ok( !$ok && $@ =~ /retained|standing/i,
            '617 control: a token-exact standing record still refuses a second serve' );
        ok( kill( 0, $innocent ), '617 control: refusal signals nobody' );
    }
    unlink $files->web_state;
}

# Ruth attack: token-exact but stopped. Status is a claim,
# the token is proof: a proven holder still standing must
# retain its record, or a fix that ignores every stopped
# record spawns a second serve beside its own generation.
{
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; tokened stopped owed', 2
          if !defined $identity{startticks} && !defined $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'stopped', %identity } );
        my $ok = eval { $manager->_refuse_start_over_standing_record; 1 };
        ok( !$ok && $@ =~ /retained|standing/i,
            '617 control: a token-exact stopped record over a live proven holder still refuses' );
        ok( kill( 0, $innocent ), '617 control: the stopped refusal signals nobody' );
    }
    unlink $files->web_state;
}

# Cross-pair attack: a token standing but mismatched is the
# recycled generation itself, not proof. Liveness alone
# refuses over it exactly as over a tokenless record.
{
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; mismatch owed', 3
          if !defined $identity{startticks} && !defined $identity{starttime};
        $identity{startticks} += 999_999 if defined $identity{startticks};
        $identity{starttime}  += 999_999 if defined $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my ( $ok, $gerr617, $named617 )
          = _captured617( sub { $manager->_refuse_start_over_standing_record } );
        ok( $ok, '617 legacy: a mismatched-token record naming a live stranger does not refuse the start' )
          or diag "error: $gerr617";
        like( $named617, qr/(?:tokenless|legacy|unproven|stale|mismatch|does not match|recycled)[^\n]*\b$innocent\b|\b$innocent\b[^\n]*(?:unproven|stale|mismatch|recycled)/i,
            '617 legacy: the mismatched record is named' );
        ok( kill( 0, $innocent ), '617 legacy: the mismatched stranger is never signalled' );
    }
    unlink $files->web_state;
}


# AC2: each writer seat. A writer handed a pid with no
# token and no tokened record standing must publish a
# complete proven record or none - never pid tokenless.
# Reading the live token itself is a complete record and
# passes; so is refusing the pid.
our $werr617;
sub _tokenless_pid_standing {
    my ($record) = @_;
    return 0 if ref $record ne 'HASH' || !$record->{pid};
    # An empty or bogus token is tokenless, never complete.
    my @tokens = grep { defined $_ && /\A\d+\z/ && $_ > 0 }
      @{$record}{qw(startticks starttime)};
    return @tokens ? 0 : 1;
}

{
    eval { $manager->_write_web_state( { pid => $innocent, status => 'running', port => 1 } ) };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $manager->web_state } ) ),
        '617 writer: the web state writer never publishes a tokenless pid' );
    unlink $files->web_state;

    eval {
        $manager->_write_collector_supervisor_state(
            { pid => $innocent, status => 'running', watched_names => [] } );
    };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $manager->_collector_supervisor_state } ) ),
        '617 writer: the supervisor writer never publishes a tokenless pid' );

    my $loop_dir = $paths->collector_dir('i617.collector');
    make_path($loop_dir) if !-d $loop_dir;
    eval { $runner->_write_loop_state( 'i617.collector', { pid => $innocent, status => 'running' } ) };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $runner->loop_state('i617.collector') } ) ),
        '617 writer: the collector loop writer never publishes a tokenless pid' );

    my $ajax = File::Spec->catfile( $home, 'i617-ajax.record' );
    my $wrote = eval {
        $manager->_write_ajax_spawn_record(
            { file => $ajax, pid => $innocent, pgid => $innocent } );
    };
    $werr617 = $@;
    my $body = '';
    if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
    ok( $werr617 eq '' && ( $body eq '' || $body =~ /^start(?:time|ticks)=\d+/m ),
        '617 writer: the ajax rewrite never publishes a record with an empty token' )
      or diag "ajax record: $body";
}

# A token read that fails is the common root, at EVERY
# writer (cross-pair attack: web alone was pinned). The
# token seams return undef, so no writer can legitimately
# read the live token; complete-or-none then means none.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub { return undef };
    unlink $files->web_state;
    eval {
        $manager->_write_web_state( {
            pid => $innocent, status => 'running', port => 1,
            $manager->_record_identity_fields( $innocent, 'serve' ),
        } );
    };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $manager->web_state } ) ),
        '617 writer: a failed token read leaves no tokenless web record' );
    unlink $files->web_state;

    eval {
        $manager->_write_collector_supervisor_state( {
            pid => $innocent, status => 'running', watched_names => [],
            $manager->_record_identity_fields( $innocent, 'collector-supervisor' ),
        } );
    };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $manager->_collector_supervisor_state } ) ),
        '617 writer: a failed token read leaves no tokenless supervisor record' );

    my $dir = $paths->collector_dir('i617.failed');
    make_path($dir) if !-d $dir;
    eval {
        $runner->_write_loop_state( 'i617.failed',
            { pid => $innocent, status => 'running', $runner->_loop_identity_fields($innocent) } );
    };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $runner->loop_state('i617.failed') } ) ),
        '617 writer: a failed token read leaves no tokenless loop record' );

    # Self-stamp shape: a loop writing its own state whose
    # token read fails must not publish itself tokenless.
    my $self_dir = $paths->collector_dir('i617.self');
    make_path($self_dir) if !-d $self_dir;
    eval { $runner->_write_loop_state( 'i617.self', { pid => $$, status => 'running' } ) };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $runner->loop_state('i617.self') } ) ),
        '617 writer: a failed self token read leaves no tokenless loop record' );

    # Ruth attack: supervisor self-stamp. Its own token read
    # fails, so it must not publish itself tokenless either.
    eval {
        $manager->_write_collector_supervisor_state(
            { pid => $$, status => 'running', watched_names => [] } );
    };
    $werr617 = $@;
    ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $manager->_collector_supervisor_state } ) ),
        '617 writer: a failed supervisor self token read leaves no tokenless record' );

    # Ryan ruling: unreadable starter token proceeds, no
    # record. At the writer, the stageable seat: self pid,
    # token seam undef, the write must return (never die,
    # never refuse the dashboard) and publish no pid.
    unlink $files->web_state;
    my $proceeded = eval {
        $manager->_write_web_state( { pid => $$, status => 'starting', port => 1,
            $manager->_record_identity_fields( $$, 'serve' ) } );
        1;
    };
    ok( $proceeded && $@ eq '' && !_tokenless_pid_standing( _read617( sub { $manager->web_state } ) )
          && ( _read617( sub { $manager->web_state } )->{pid} // 0 ) != $$,
        '617 ruling: a failed starter self token read proceeds with no record, never dies and never tokenless' );
    unlink $files->web_state;

    my $ajax = File::Spec->catfile( $home, 'i617-ajax-failed.record' );
    my %fields = $manager->_record_identity_fields( $innocent, 'ajax' );
    eval {
        $manager->_write_ajax_spawn_record(
            { file => $ajax, pid => $innocent, pgid => $innocent, %fields } );
    };
    $werr617 = $@;
    my $body = '';
    if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
    ok( $werr617 eq '' && ( $body eq '' || $body =~ /^start(?:time|ticks)=\d+/m ),
        '617 writer: a failed token read leaves no tokenless ajax record' )
      or diag "ajax record: $body";
}

# Issue 617 hostile follow-up: an unreadable liveness check
# cannot turn a live-looking pid into a tokenless record, and
# record-census failures must not be reported as a clean scan.
{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $p, $f ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        die "i617 liveness probe unavailable\n";
    };
    my $written = eval {
        $m->_write_web_state( { pid => $$, status => 'running', port => 1 } );
        1;
    };
    my $error = $@;
    my $record = _read617( sub { $m->web_state } );
    ok( !$written && $error =~ /i617 liveness probe unavailable/ && !exists $record->{pid},
        '617 hostile: a failed liveness probe cannot publish a tokenless web pid' )
      or diag "written=" . ( $written ? 1 : 0 ) . " error=$error record_pid=" . ( $record->{pid} // 'none' );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_identity_records = sub {
        die "i617 identity census unavailable\n";
    };
    my ( $ok, $error ) = _captured617( sub { $m->_name_unproven_identity_records } );
    ok( !$ok && $error =~ /i617 identity census unavailable/,
        '617 hostile: an identity-record census error is surfaced, never a clean empty census' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_name_unproven_identity_records = sub {
        die "i617 web census unavailable\n";
    };
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        return ( { name => 'i617-independent', status => 'stopped' } );
    };
    my $result = $m->stop_target( scope => 'collector' );
    ok( ref $result eq 'HASH' && @{$result->{collectors}} == 1
          && $result->{collectors}[0]{name} eq 'i617-independent',
        '617 hostile: an unavailable web census does not prevent independent collector stop dispatch' )
      or diag 'stop_target did not return the independent collector result';
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my @order;
    local *Developer::Dashboard::RuntimeManager::_name_unproven_identity_records = sub {
        push @order, 'census';
        die "i617 stop-all census unavailable\n";
    };
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        push @order, 'collectors';
        return ( { name => 'i617-independent', status => 'stopped' } );
    };
    local *Developer::Dashboard::RuntimeManager::stop_web = sub {
        push @order, 'web';
        return undef;
    };
    my ( $ok, $error ) = _captured617( sub { $m->stop_all } );
    ok( !$ok && $error =~ /i617 stop-all census unavailable/
          && join( ',', @order ) eq 'census,collectors,web',
        '617 hostile: stop-all reports a census failure after attempting independent collector and web teardown' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error order=" . join( ',', @order );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my ( $teardowns, $cleanups ) = ( 0, 0 );
    my $real_file_write = \&Developer::Dashboard::FileRegistry::write;
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        my ( $self, $state ) = @_;
        $self->{files}->write( 'web_state', json_encode($state) );
        return 1;
    };
    local *Developer::Dashboard::FileRegistry::write = sub {
        die "i617 pidfile denied\n" if $_[1] eq 'web_pid';
        return $real_file_write->(@_);
    };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        $teardowns++;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; return 1 };
    my $state = {
        pid => 424242, startticks => 700, runtime => $m->{paths}->state_root,
        home => $m->{paths}->home, kind => 'serve', status => 'running', port => 7890,
    };
    my ( $ok, $error ) = _captured617( sub {
        $m->_publish_spawned_web_state( $state, 424242, { pid => 424242, ticks => 700 } );
    } );
    ok( !$ok && $teardowns == 0 && $cleanups == 0
          && $error =~ /complete listener state remains published for discovery/,
        '617 hostile: a web pidfile failure preserves its complete state record for discovery and does not tear down a recorded listener' )
      or diag "teardowns=$teardowns cleanups=$cleanups error=$error";
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub {
        return defined $_[1]{pid} ? ( $_[1]{pid} ) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_identity_gate = sub {
        return { map { $_ => 1 } @{ $_[1] || [] } };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_master_pid = sub { return ( $_[1], 1 ) };
    local *Developer::Dashboard::RuntimeManager::_preferred_listener_pid = sub { return $_[1] };
    my $discovered = $m->running_web;
    is( $discovered->{pid}, 424242,
        '617 hostile: the committed state record discovers the listener after pidfile publication fails' )
      or diag 'complete web state was not usable for listener discovery';
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
        return { 424242 => 'ticks=700;started=201' };
    };
    is( $m->_generation_state( { 424242 => 'ticks=700;started=200' }, 424242 ), 'same',
        '617 hostile: unchanged start ticks keep the same generation when the boot-derived epoch changes' );
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
        return { 424242 => 'ticks=701;started=200' };
    };
    is( $m->_generation_state( { 424242 => 'ticks=700;started=200' }, 424242 ), 'changed',
        '617 hostile: a positive start-ticks mismatch still proves a changed generation' );
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
        return { 424242 => 'started=200' };
    };
    is( $m->_generation_state( { 424242 => 'ticks=700' }, 424242 ), 'unknown',
        '617 hostile: a start-ticks snapshot is not declared changed by an incomparable epoch-only read' );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    _write_raw( $m->{files}->web_state,
        { pid => 424242, status => 'running', unproven_family => [ { pid => 424243, startticks => 700 } ] } );
    $m->_write_web_state(
        { pid => $$, status => 'running', port => 1, startticks => 701, runtime => $m->{paths}->state_root,
          home => $m->{paths}->home, kind => 'serve' } );
    my $state = $m->web_state;
    ok( ( $state->{unproven_family}[0]{pid} // 0 ) == 424243
          && ( $state->{unproven_family}[0]{startticks} // 0 ) == 700,
        '617 hostile: a new web generation carries forward the unresolved orphan claim and its token' )
      or diag 'web startup replaced the saved unproven family claim';
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my $cleaned = 0;
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( { pid => $$, status => 'starting', startticks => 700 }, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleaned++; return 1 };
    my $running = $m->running_web;
    ok( !defined $running && !$cleaned,
        '617 hostile: a concurrent workers start does not treat a live starting record as a running service or clean it away' )
      or diag "running=" . ( $running ? $running->{pid} : 'none' ) . " cleanup_calls=$cleaned";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my $cleaned = 0;
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( { pid => 424242, status => 'running', unproven_family => [
            { pid => 424243, startticks => 700 },
        ] }, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
        return { 424243 => 'ticks=700;started=200' };
    };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleaned++; return 1 };
    my $running = $m->running_web;
    ok( !defined $running && !$cleaned,
        '617 hostile: web discovery retains state while an unproven orphan generation still stands' )
      or diag "running=" . ( $running ? $running->{pid} : 'none' ) . " cleanup_calls=$cleaned";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub {
        return { pid => $$, startticks => 700, kind => 'collector-supervisor' };
    };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_is_collector_supervisor = sub { return $_[1] == $$ };
    my $running = $m->_collector_supervisor_running;
    is( $running, $$,
        '617 hostile: a complete supervisor state remains discoverable when pidfile publication failed' );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        die "i617 web state unreadable\n";
    };
    my ( $ok, $error ) = _captured617( sub { $m->_name_unproven_identity_records } );
    ok( !$ok && $error =~ /i617 web state unreadable/,
        '617 hostile: an unreadable web state cannot be omitted from a clean identity census' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub {
        die "i617 supervisor state unreadable\n";
    };
    my ( $ok, $error ) = _captured617( sub { $m->_name_unproven_identity_records } );
    ok( !$ok && $error =~ /i617 supervisor state unreadable/,
        '617 hostile: an unreadable supervisor state cannot be omitted from a clean identity census' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my ( $loop_stops, $state_reads ) = ( 0, 0 );
    local *Developer::Dashboard::RuntimeManager::_collector_stop_targets = sub {
        return ( { name => 'i617-independent', pid => undef, state => {} } );
    };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub {
        $state_reads++;
        die "i617 supervisor state unreadable\n";
    };
    local *Developer::Dashboard::CollectorRunner::stop_loop = sub {
        $loop_stops++;
        return undef;
    };
    my ( $ok, $error ) = _captured617( sub { $m->stop_collectors } );
    ok( !$ok && $error =~ /i617 supervisor state unreadable/
          && $state_reads == 1 && $loop_stops == 1,
        '617 regression: supervisor state read errors are reported after independent collector loops stop' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error state_reads=$state_reads loop_stops=$loop_stops";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my @order;
    local *Developer::Dashboard::RuntimeManager::_name_unproven_identity_records = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        push @order, 'collectors';
        die "i617 supervisor state unreadable\n";
    };
    local *Developer::Dashboard::RuntimeManager::stop_web = sub {
        push @order, 'web';
        return undef;
    };
    my ( $ok, $error ) = _captured617( sub { $m->stop_all } );
    ok( !$ok && $error =~ /i617 supervisor state unreadable/
          && join( ',', @order ) eq 'collectors,web',
        '617 regression: stop-all reports supervisor discovery failure after attempting independent web teardown' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error order=" . join( ',', @order );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my ( $listener_reads, @signals ) = ( 0 );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $listener_reads++ == 0 ? ( 61701 ) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_proven_serve_listeners = sub { return @{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 61701, ticks => '700', state => 'S', ppid => 1 } ]
          if $listener_reads == 1;
        return [];
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0.001 };
    local *Developer::Dashboard::RuntimeManager::_gated_signal = sub {
        my ( $self, $signal, undef, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return 1;
    };
    my $watch = $m->_stop_web_late_generations(
        6170, [ [ 61701, 'ticks=700;started=200' ] ], 0, 1
    );
    is( scalar @signals, 0,
        '617 regression: a packed teardown seed does not receive a second TERM in the late-generation watch' )
      or diag "signals=" . join( ';', map { join( ',', @{$_} ) } @signals );
    is( $watch->{61701}, 'ticks=700',
        '617 regression: late-watch returns a packed identity snapshot for its admitted generation' );
    is( $m->_identity_snapshot_relation( 'ticks=700;started=200', $watch->{61701} ), 'same',
        '617 regression: the returned packed snapshot remains usable by the stop cleanup judgement' );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    my ( $listener_reads, $snapshot_reads, @signals ) = ( 0, 0 );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
        return $listener_reads++ == 0 ? ( 61702 ) : ();
    };
    local *Developer::Dashboard::RuntimeManager::_proven_serve_listeners = sub { return @{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
        return $snapshot_reads++ == 0 ? { 61702 => 'started=200' } : {};
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 0.001 };
    local *Developer::Dashboard::RuntimeManager::_gated_signal = sub {
        my ( $self, $signal, undef, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        return 1;
    };
    my $watch = $m->_stop_web_late_generations(
        6170, [ [ 61702, 'started=200' ] ], 0, 0
    );
    is( scalar @signals, 0,
        '617 regression: a tokenless-listing started-token seed matches the platform fallback key' )
      or diag "signals=" . join( ';', map { join( ',', @{$_} ) } @signals );
    is( $watch->{61702}, 'started=200',
        '617 regression: the platform fallback returns a packed creation-time snapshot' );
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, $f ) = _manager($h);
    local *Developer::Dashboard::FileRegistry::ajax_spawn_records_dir = sub {
        die "i617 ajax record directory unavailable\n";
    };
    my ( $ok, $error ) = _captured617( sub { $m->_name_unproven_identity_records } );
    ok( !$ok && $error =~ /i617 ajax record directory unavailable/,
        '617 hostile: an ajax-record directory lookup error is surfaced' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, undef ) = _manager($h);
    local *Developer::Dashboard::RuntimeManager::_identity_records = sub {
        return ( { kind => 'serve', pid => 424242 } );
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        die "i617 record liveness unavailable\n";
    };
    my ( $ok, $error ) = _captured617( sub { $m->_name_unproven_identity_records } );
    ok( !$ok && $error =~ /i617 record liveness unavailable/,
        '617 hostile: a record-liveness error is surfaced rather than silently leaving it unnamed' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error";
}

{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $p, $f ) = _manager($h);
    my $dir = $f->ajax_spawn_records_dir;
    make_path( $p->state_root ) if !-d $p->state_root;
    open my $fh, '>', $dir or die "i617 fixture: cannot stage wrong-kind record directory: $!";
    print {$fh} "not a directory\n";
    CORE::close $fh or die "i617 fixture: cannot close wrong-kind record directory: $!";
    my ( $ok, $error ) = _captured617( sub { $m->_name_unproven_identity_records } );
    ok( !$ok && $error =~ /ajax spawn record path is not a directory/i,
        '617 hostile: a non-directory ajax record path is surfaced, not treated as an empty census' )
      or diag "ok=" . ( $ok ? 1 : 0 ) . " error=$error";
}

# Ruth attack: the web final writers themselves, not only
# _write_web_state handed a pid. The real _run_web_child
# road with a fake daemon; the standing record is removed
# while it serves, so identity continuity has no token to
# keep, then it errors and, separately, stops. Neither
# final may publish this pid tokenless.
{
    package I617Daemon;
    sub sockhost { '127.0.0.1' }
    sub sockport { 1 }
    package I617Server;
    sub start_daemon { bless {}, 'I617Daemon' }
    sub serve_daemon {
        my ($self) = @_;
        unlink $self->{state};
        die "i617 serve error\n" if $self->{mode} eq 'error';
        return 1;
    }
    package main;
    for my $mode (qw(error stopped)) {
        unlink $files->web_state;
        my $state = $files->web_state;
        local $manager->{app_builder} = sub {
            bless { mode => $mode, state => $state }, 'I617Server';
        };
        open my $writer, '>', File::Spec->catfile( $home, "i617-pipe-$mode" )
          or die "pipe file: $!";
        my $rc = eval {
            $manager->_run_web_child( $writer, '127.0.0.1', 1,
                detach => 0, redirect => 0, workers => 1 );
        };
        $werr617 = $@;    # before is(): Test::More internals clear $@
        CORE::close $writer;
        is( $rc, $mode eq 'error' ? 1 : 0,
            "617 premise: the web child road reached its $mode final" );
        ok( $werr617 eq '' && !_tokenless_pid_standing( _read617( sub { $manager->web_state } ) ),
            "617 writer: the web $mode final never publishes a tokenless pid" );
        unlink $files->web_state;
    }
}

# Positive controls (cross-pair attack): complete-or-none
# must not be met by writing nothing ever. With a readable
# token every writer publishes pid, token, kind and scope.
# Ruth attack: a token merely defined is not proof. At
# least one token field must stand, and every token field
# standing must equal the live process token exact.
sub _token_exact {
    my ( $record, $expected ) = @_;
    my $matched = 0;
    for my $key (qw(startticks starttime)) {
        next if !defined $record->{$key} || !defined $expected->{$key};
        return 0 if "$record->{$key}" ne "$expected->{$key}";
        $matched = 1;
    }
    return $matched;
}
sub _token_generation_same617 {
    my ( $record, $live ) = @_;
    return 0 if ref $record ne 'HASH' || ref $live ne 'HASH';
    for my $key (qw(startticks starttime)) {
        next if !defined $record->{$key} || !defined $live->{$key};
        return "$record->{$key}" eq "$live->{$key}" ? 1 : 0;
    }
    return 0;
}
ok(
    !_token_exact(
        { startticks => 700, starttime => 90 },
        { startticks => 700, starttime => 91 },
    ),
    '617 reviewer regression: a mismatch in any shared identity token rejects the record'
);
ok(
    _token_generation_same617(
        { startticks => 700, starttime => 90 },
        { startticks => 700, starttime => 91 },
    ),
    '617 reviewer regression: equal ticks identify one live generation across an epoch shift'
);
ok(
    !_token_generation_same617(
        { startticks => 700, starttime => 90 },
        { startticks => 701, starttime => 90 },
    ),
    '617 reviewer regression: changed ticks reject a live generation even when epochs match'
);
ok(
    _token_generation_same617(
        { starttime => 90 },
        { startticks => 700, starttime => 90 },
    ),
    '617 reviewer regression: epoch is the live-generation fallback when ticks are unavailable'
);
sub _complete_record {
    my ( $record, $pid, $kind, $expected ) = @_;
    return 0 if ref $record ne 'HASH';
    return ( ( $record->{pid} // 0 ) == $pid
          && _token_exact( $record, $expected )
          && ( $record->{kind} // '' ) eq $kind
          && ( $record->{runtime} // '' ) eq $paths->state_root
          && ( $record->{home} // '' ) eq $paths->home ) ? 1 : 0;
}
{
    my %probe = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; positives owed', 4
          if !defined $probe{startticks} && !defined $probe{starttime};
        eval { $manager->_write_web_state( { pid => $innocent, status => 'running', port => 1, %probe } ) };
        $werr617 = $@;
        my $web_positive = _read617( sub { $manager->web_state } );
        ok( $werr617 eq '' && _complete_record( $web_positive, $innocent, 'serve', \%probe )
              && ( $web_positive->{port} // 0 ) == 1,
            '617 writer: the web writer publishes a complete token-exact record' );
        unlink $files->web_state;
        eval { $manager->_write_collector_supervisor_state( {
            pid => $innocent, status => 'running', watched_names => [],
            $manager->_record_identity_fields( $innocent, 'collector-supervisor' ) } ) };
        $werr617 = $@;
        ok( $werr617 eq '' && _complete_record( _read617( sub { $manager->_collector_supervisor_state } ), $innocent, 'collector-supervisor', \%probe ),
            '617 writer: the supervisor writer publishes a complete proven record' );
        my $dir = $paths->collector_dir('i617.positive');
        make_path($dir) if !-d $dir;
        my %loop_fields = $runner->_loop_identity_fields($innocent);
        eval { $runner->_write_loop_state( 'i617.positive',
            { pid => $innocent, status => 'running', %loop_fields } ) };
        $werr617 = $@;
        ok( $werr617 eq '' && _complete_record( _read617( sub { $runner->loop_state('i617.positive') } ), $innocent, 'collector', \%loop_fields ),
            '617 writer: the loop writer publishes a complete proven record' );
        my $ajax = File::Spec->catfile( $home, 'i617-ajax-positive.record' );
        my %f = $manager->_record_identity_fields( $innocent, 'ajax' );
        $f{starttime} //= $f{startticks};
        eval { $manager->_write_ajax_spawn_record(
            { file => $ajax, pid => $innocent, pgid => $innocent, stored_pairs => [ [ $innocent, 12345, 678 ] ], %f } ) };
        $werr617 = $@;
        my $body = '';
        if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
        my %ajax_rec = $body =~ /^(\w+)=(.*)$/mg;
        ok( $werr617 eq '' && ( $ajax_rec{pid} // 0 ) == $innocent
              && _token_exact( \%ajax_rec, \%f )
              && ( $ajax_rec{kind} // '' ) eq 'ajax'
              && ( $ajax_rec{runtime} // '' ) eq $paths->state_root
              && ( $ajax_rec{home} // '' ) eq $paths->home
              && ( $ajax_rec{pgid} // 0 ) == $innocent
              && $body =~ /^pair=$innocent:12345:678$/m
              && !( grep { !/\A\w+=[^\n]*\S[^\n]*\z/ } grep { /\S/ } split( /\n/, $body ) ),
            '617 writer: the ajax writer publishes a complete token-exact record' )
          or diag "ajax record: $body";
    }
}

# System menu writer, token platform: completion lands the
# token, and a failed token read completes nothing.
{
    package I617Store;
    sub list_indicators { return () }
    package main;
    my $lock = File::Spec->catfile( $home, 'i617-menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my $menu = Developer::Dashboard::SystemMenu::Runner->new(
        config => {}, store => bless( {}, 'I617Store' ), platform => 'linux' );
    my $mode = $menu->_token_mode;
    SKIP: {
        skip 'none-token platform; menu record named in header, not passed', 3
          if $mode eq 'none';
        _write_raw( $lock, "spawning $$\n" );
        my ($status) = eval { $menu->_complete_instance_record( $innocent, $mode ) };
        $werr617 = $@; $status //= 'died';
        my $record = '';
        if ( open my $fh, '<', $lock ) { local $/; $record = <$fh> // ''; CORE::close $fh }
        ok( $werr617 eq '' && $status eq 'done' && $record =~ /\A$innocent \S+\n\z/,
            '617 writer: the menu completion publishes pid with its token' )
          or diag "status=$status record=$record";
        _write_raw( $lock, "spawning $$\n" );
        my ($failed) = eval { do {
            no warnings 'redefine';
            local *Developer::Dashboard::SystemMenu::Runner::_table_row =
              sub { return { state => 'S', start_token => undef } };
            local *Developer::Dashboard::SystemMenu::Runner::_start_ticks = sub { return undef };
            $menu->_complete_instance_record( $innocent, $mode );
        } };
        $werr617 = $@;
        $record = '';
        if ( open my $fh, '<', $lock ) { local $/; $record = <$fh> // ''; CORE::close $fh }
        ok( $werr617 eq '' && ( $failed // '' ) eq 'error', '617 writer: a failed menu token read is an error, not a record' );
        unlike( $record, qr/\A$innocent\s*\z/,
            '617 writer: no tokenless menu worker record stands' );
    }
}

# AC1: the real workers starter, held by the demanded seam
# after its record, before any helper.
SKIP: {
    skip 'real workers road is POSIX here; Windows owed named', 14
      if $^O eq 'MSWin32';
    my $port  = _free_port();
    my $home2 = tempdir( CLEANUP => 1 );
    my $hold  = "$home2/hold";
    my ( $starter, $held, $held_pid, $held_at ) = _spawn_held_starter( $home2, $port, $hold, undef );
    ok( $held,
        '617 AC1: the hold seam holds the real workers starter after its record, before the helper' )
      or diag "held file: $held_pid starter=$starter exited="
      . ( Developer::Dashboard::GoRoutine::process_exited($starter) ? 1 : 0 );
    is( $held_pid, "$starter\n",
        '617 AC1: the held file carries exactly the starter pid and one newline, nothing else' );
    ok( $held && _no_listener_until( $port, $held_at + 10 )
          && !Developer::Dashboard::GoRoutine::process_exited($starter),
        '617 AC1: the hold sustains a full 10 seconds, no listener at any poll and the starter still standing, never an instant proceed' );
    my $listener = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 2 );
    ok( $held && !$listener,
        '617 premise: no helper stands on the port while the starter is held' );
    CORE::close $listener if $listener;
    my ($m2) = _manager($home2);
    {
        my $table = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
        my @rows  = @{ $table->{rows} || [] };
        my ($own_row) = grep { ( $_->{pid} // 0 ) == $starter } @rows;
        my @descendants = $own_row
          ? @{ Developer::Dashboard::GoRoutine::descendants_of( \@rows, $starter ) || [] }
          : ('no starter row');
        my @recorded = grep {
            $_->{pid} && $_->{pid} =~ /\A\d+\z/ && $_->{pid} != $starter
              && kill( 0, $_->{pid} )
        } $m2->_identity_records;
        ok( $held && !$table->{table_absent} && $own_row && !@descendants && !@recorded,
            '617 premise: no helper process stands while held, no descendant and no own record naming another live pid' )
          or diag "descendants=" . join( ',', map { ref $_ ? ( $_->{pid} // 'row' ) : $_ } @descendants ) . " recorded="
          . join( ',', map { $_->{pid} } @recorded )
          . " table_absent=" . ( $table->{table_absent} ? 1 : 0 );
    }
    my $verdict = _gate617( $m2, [ $starter, $innocent ], kind => 'serve' );
    ok( $held && $verdict->{$starter},
        '617 AC1: the workers starter that starts the web service is provable pre-helper by its own instance' );
    ok( !$verdict->{$innocent},
        '617 AC1: an innocent beside it proves nobody' );
    my $home3 = tempdir( CLEANUP => 1 );
    my ($m3) = _manager($home3);
    my $foreign = _gate617( $m3, [$starter], kind => 'serve' );
    ok( !$foreign->{$starter},
        '617 AC1: a neighbour instance cannot prove this starter' );
    # Provable is not stoppable. The starter waits in the seam
    # with default signal handling, so an own stop needs no
    # escalation beyond its normal road; every cell below
    # requires the held premise.
    ok( $held && !Developer::Dashboard::GoRoutine::process_exited($starter)
          && !_listener_stands($port) && _no_helper_standing( $m2, $starter ),
        '617 AC1 pre-stop re-premise: still held, no listener and no helper, immediately before the neighbour stop - a 15 second hold cannot green' );
    my ($neighbour_exited) = _real_d2_stop($home3);
    ok( $held && $neighbour_exited
          && !Developer::Dashboard::GoRoutine::process_exited($starter),
        '617 AC1: the neighbour real stop leaves this starter standing' );
    ok( $held && !Developer::Dashboard::GoRoutine::process_exited($starter)
          && !_listener_stands($port) && _no_helper_standing( $m2, $starter ),
        '617 AC1 pre-stop re-premise: still held with no helper immediately before the own stop' );
    my ($own_exited) = _real_d2_stop($home2);
    ok( $held && $own_exited, '617 AC1: the own instance real stop completes bounded' );
    my $gone_deadline = time() + 30;
    sleep 0.25 while time() < $gone_deadline
      && !Developer::Dashboard::GoRoutine::process_exited($starter);
    ok( $held && Developer::Dashboard::GoRoutine::process_exited($starter),
        '617 AC1: the workers starter is stoppable by its own instance pre-helper' );
    ok( kill( 0, $innocent ), '617 AC1: the own stop signals no innocent' );
    _cleanup_instance( $m2, $starter );
}

# The seam itself, both exits (cross-pair attack: a bound
# named in a comment and a release file nobody reads would
# have passed the cell above; then, a seam that writes the
# held file and proceeds at once passed both exits, since
# the release was written immediately and the bound cell
# judged only that a listener eventually stood). Now each
# exit carries a timing floor load cannot shrink. Release:
# the default bound, a full 12 seconds with no listener at
# any poll and the starter standing before the release
# file exists, so only the release can free it. Bound: 20
# seconds counted from the held file, no release ever, and
# the first listener judged by when it stood, at least 17
# seconds after the held file (the 3 seconds allow the
# timer its start beside the write, never an instant or
# token wait) and inside a generous deadline, so expiry
# proceeds to a real serve, never dies and never waits for
# ever. Held content is judged exact in both cells, not
# only inside the helper.
SKIP: {
    skip 'real workers road is POSIX here; Windows owed named', 15
      if $^O eq 'MSWin32';
    my $home6 = tempdir( CLEANUP => 1 );
    my $port6 = _free_port();
    my ( $starter6, $held6, $content6, $held_at6 )
      = _spawn_held_starter( $home6, $port6, "$home6/hold", undef );
    ok( $held6, '617 seam: held exactly before the release file' );
    is( $content6, "$starter6\n",
        '617 seam: the release cell held file carries exactly the starter pid and one newline' );
    ok( $held6 && _no_listener_until( $port6, $held_at6 + 12 )
          && !Developer::Dashboard::GoRoutine::process_exited($starter6)
          && !-e "$home6/hold.release",
        '617 seam: held a full 12 seconds with no listener and no release file, never an instant proceed' );
    my ($m6) = _manager($home6);
    ok( $held6 && _no_helper_standing( $m6, $starter6 ),
        '617 seam: no helper process or record while held, not only no listener - load cannot hide an instant proceed' );
    my $warn6 = $held6 ? _hold_output($home6) : '';
    ok( $held6 && $warn6 =~ /hold/i && $warn6 =~ /bound\D{0,20}600\b/i,
        '617 safeguard: arming the hold warns loudly while held, effective default bound 600 stated' )
      or diag "starter output: $warn6";
    _write_raw( "$home6/hold.release", "release\n" ) if $held6;
    ok( $held6 && _listens_within( $port6, 120 ),
        '617 seam: the release file frees the starter to a real listener' )
      or diag _starter_diag617( $home6, $starter6 );
    ok( $held6 && _own_record617( $m6, $port6, undef ),
        '617 seam: the listener is this instance by its own record, not a stranger on a bare TCP number' );
    my ($stopped6) = _real_d2_stop($home6);
    ok( $held6 && $stopped6 && _listener_gone_within($port6),
        '617 seam: the released serve stops bounded and is gone, not only the stop exited' );
    _cleanup_instance( $m6, $starter6 );

    my $home7 = tempdir( CLEANUP => 1 );
    my $port7 = _free_port();
    my ( $starter7, $held7, $content7, $held_at7 )
      = _spawn_held_starter( $home7, $port7, "$home7/hold", 20 );
    ok( $held7 && !-e "$home7/hold.release",
        '617 seam: held exactly, no release file standing' );
    is( $content7, "$starter7\n",
        '617 seam: the bound cell held file carries exactly the starter pid and one newline' );
    my ($m7) = _manager($home7);
    ok( $held7 && _no_listener_until( $port7, $held_at7 + 10 )
          && _no_helper_standing( $m7, $starter7 ),
        '617 seam: no helper process or record half way through the bound, not only no listener - a slow instant proceed cannot hide under load' );
    my $first7 = $held7 ? _first_listener_within( $port7, 180 ) : undef;
    ok( $held7 && defined $first7 && $first7 - $held_at7 >= 17,
        '617 seam: no listener before the bound floor, the 20 second hold is really waited' )
      or diag 'first listener after held: '
      . ( defined $first7 ? sprintf( '%.1f seconds', $first7 - $held_at7 ) : 'never' );
    ok( $held7 && defined $first7 && !-e "$home7/hold.release",
        '617 seam: the bound expires without a release file and the road serves, never waits for ever' );
    my $warn7 = $held7 ? _hold_output($home7) : '';
    ok( $held7 && $warn7 =~ /bound\D{0,20}20\b/i,
        '617 safeguard: a valid override warning states bound 20, the number is effective not hardcoded' )
      or diag "starter output: $warn7";
    my ($stopped7) = _real_d2_stop($home7);
    ok( $held7 && $stopped7 && _listener_gone_within($port7),
        '617 seam: the bound-freed serve stops bounded and is gone' );
    _cleanup_instance( $m7, $starter7 );
}

# Ruth attack: a real stop over legacy alone. The serve
# road below stops a serve it started; a user whose only
# standing thing is a tokenless record naming a stranger
# must get a bounded stop that names the legacy and
# signals nobody, never a deadlock or silent success.
SKIP: {
    skip 'real stop road is POSIX here; Windows owed named', 3 if $^O eq 'MSWin32';
    my $home5 = tempdir( CLEANUP => 1 );
    my ( undef, undef, $files5 ) = _manager($home5);
    _write_raw( $files5->web_state, { pid => $innocent, port => 1, status => 'running' } );
    my ( $exited, $output ) = _real_d2_stop($home5);
    ok( $exited, '617 road: the real stop over a tokenless legacy record completes bounded' );
    like( $output, qr/(?:tokenless|legacy|unproven|no (?:start )?token)[^\n]*\b$innocent\b|\b$innocent\b[^\n]*(?:tokenless|legacy|unproven)/i,
        '617 road: the real stop names the legacy record' )
      or diag "stop output: $output";
    ok( kill( 0, $innocent ), '617 road: the legacy stop signals no stranger' );
}

# Real roads (cross-pair attack: the private guard alone
# cannot prove a user start or stop). Brought to the new
# homes standard (repeat attack): the old cell judged a
# bare TCP listener, never the own record, never naming,
# never the listener gone, and drove its home once, so a
# stranger on the number, a silent clobber, a helper left
# listening, or a record the next start refuses all passed.
# Now: own record and pid, naming by pid, listener gone,
# then the same home driven again.
SKIP: {
    skip 'real serve road is POSIX here; Windows owed named', 7 if $^O eq 'MSWin32';
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, $ff ) = _manager($h);
    my $port = _free_port();
    _write_raw( $ff->web_state, { pid => $innocent, port => $port, status => 'running' } );
    my ( $serve, $served ) = _real_foreground_serve( $h, $port, 'web-first' );
    ok( $served && _own_record617( $m, $port, $innocent ),
        '617 road: the real serve starts over a tokenless web record under its own record and pid' )
      or diag "serve output: " . _slurp617( "$h/out-web-first", "$h/err-web-first" );
    my ( $exited, $stop_out ) = _real_d2_stop($h);
    my $gone = time() + 30;
    sleep 0.25 while time() < $gone
      && !Developer::Dashboard::GoRoutine::process_exited($serve);
    ok( $served && $exited && Developer::Dashboard::GoRoutine::process_exited($serve)
          && _listener_gone_within($port),
        '617 road: the stop ends the own serve and the listener is gone, not only the stop exited' );
    my $all = _slurp617( "$h/out-web-first", "$h/err-web-first" ) . $stop_out;
    like( $all, qr/(?:tokenless|legacy|unproven)[^\n]*\b$innocent\b|\b$innocent\b[^\n]*(?:tokenless|legacy|unproven)/i,
        '617 road: the tokenless web legacy is named by its pid in the sequence, never silently clobbered' )
      or diag "sequence output: $all";
    ok( kill( 0, $innocent ), '617 road: the stranger stands through start and stop' );
    _kill_own_tree($serve);
    my $port2 = _free_port();
    my ( $serve2, $served2 ) = _real_foreground_serve( $h, $port2, 'web-second' );
    ok( $served && $served2 && _own_record617( $m, $port2, $innocent ),
        '617 road: the same home driven again serves, no deadlock left behind the first fix' )
      or diag "second serve output: " . _slurp617( "$h/out-web-second", "$h/err-web-second" );
    my ($exited2) = _real_d2_stop($h);
    $gone = time() + 30;
    sleep 0.25 while time() < $gone
      && !Developer::Dashboard::GoRoutine::process_exited($serve2);
    ok( $served2 && $exited2 && Developer::Dashboard::GoRoutine::process_exited($serve2)
          && _listener_gone_within($port2),
        '617 road: the second serve stops bounded and is gone' );
    ok( kill( 0, $innocent ), '617 road: the stranger stands through the whole home' );
    _kill_own_tree($serve2);
    _cleanup_instance( $m, $serve2 );
}

# Ruth repeat: legacy kinds each with their OWN stranger.
# One shared pid let a stop naming one kind green all three,
# and a tokenless ajax record is skipped by its reader
# (starttime required), so "proves nobody" was vacuous and
# the stop never saw it to name. Each kind must be named by
# its own pid on a line carrying the word.
SKIP: {
    skip 'real stop road is POSIX here; Windows owed named', 15 if $^O eq 'MSWin32';
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $pp, $ff, undef, $rr ) = _manager($h);
    my %stranger = map { $_ => _sleeper() } qw(collector-supervisor collector ajax);
    _write_raw( $m->_collector_supervisor_statefile,
        { pid => $stranger{'collector-supervisor'}, status => 'running', watched_names => [] } );
    my $ld = $pp->collector_dir('i617.legacy'); make_path($ld) if !-d $ld;
    _write_raw( File::Spec->catfile( $ld, 'loop.json' ),
        { pid => $stranger{collector}, status => 'running', name => 'i617.legacy' } );
    my $ad = $ff->ajax_spawn_records_dir; make_path($ad) if !-d $ad;
    my $ajax_file = File::Spec->catfile( $ad, "$stranger{ajax}.record" );
    _write_raw( $ajax_file, "pid=$stranger{ajax}\npgid=$stranger{ajax}\nstarttime=\n" );
    ok( -f $ajax_file && 3 == scalar keys %{{ map { $_ => 1 } values %stranger }},
        '617 legacy premise: three distinct strangers, ajax record standing' );
    for my $kind ( sort keys %stranger ) {
        my $v = _gate617( $m, [ $stranger{$kind} ], kind => $kind );
        ok( !$v->{ $stranger{$kind} }, "617 legacy: a tokenless $kind record proves nobody" );
    }
    my ( $exited, $output ) = _real_d2_stop($h);
    ok( $exited, '617 legacy: the real stop over supervisor, loop and ajax legacy completes bounded' );
    for my $kind ( sort keys %stranger ) {
        my $pid = $stranger{$kind};
        like( $output, qr/(?:tokenless|legacy|unproven)[^\n]*\b$pid\b|\b$pid\b[^\n]*(?:tokenless|legacy|unproven)/i,
            "617 legacy: the stop names the $kind legacy by its own pid" )
          or diag "stop output: $output";
    }
    ok( 3 == scalar( grep { kill 0, $_ } values %stranger ),
        '617 legacy: every stranger stands after the stop' );

    # Mismatched, in its own home so no legacy naming can
    # satisfy it; token premise asserted, naming needs the
    # word and pid on one line, never a bare pid in JSON.
    my $h2 = tempdir( CLEANUP => 1 );
    my ( $m2, undef, $ff2 ) = _manager($h2);
    my %id = $m2->_record_identity_fields( $innocent, 'serve' );
    ok( defined $id{startticks} || defined $id{starttime},
        '617 mismatched premise: a real token was read to mismatch' );
    $id{startticks} += 999_999 if defined $id{startticks};
    $id{starttime}  += 999_999 if defined $id{starttime};
    _write_raw( $ff2->web_state, { pid => $innocent, port => 1, status => 'stopped', %id } );
    # Lines 990-1000 fault (Ruth): the guard ran first in the
    # SAME home, its warnings discarded, so a correct fix that
    # sets the record aside in the guard left the real stop
    # nothing to name - red under a correct fix, and the guard
    # could pass for an unreadable record. Premise first: the
    # product reads the record back and its gate proves nobody.
    # Then two untouched homes: guard in one, real stop in the
    # other, neither consuming the other's record.
    ok( ( _read617( sub { $m2->web_state } )->{pid} // 0 ) == $innocent
          && _token_exact( _read617( sub { $m2->web_state } ), \%id )
          && !( _gate617( $m2, [$innocent], kind => 'serve' ) )->{$innocent},
        '617 mismatched premise: the product reads the record and it proves nobody' );
    my @w;
    my $ok = eval { local $SIG{__WARN__} = sub { push @w, $_[0] };
        $m2->_refuse_start_over_standing_record; 1 };
    my $guard_err = $@;
    ok( $ok, '617 legacy: a mismatched stopped record does not refuse the start' )
      or diag "guard died: $guard_err warnings: @w";
    my $h3 = tempdir( CLEANUP => 1 );
    my ( $m3, undef, $ff3 ) = _manager($h3);
    my %id3 = $m3->_record_identity_fields( $innocent, 'serve' );
    $id3{startticks} += 999_999 if defined $id3{startticks};
    $id3{starttime}  += 999_999 if defined $id3{starttime};
    _write_raw( $ff3->web_state, { pid => $innocent, port => 1, status => 'stopped', %id3 } );
    ok( ( _read617( sub { $m3->web_state } )->{pid} // 0 ) == $innocent
          && _token_exact( _read617( sub { $m3->web_state } ), \%id3 ),
        '617 mismatched premise: the stop home record stands untouched by the guard' );
    my ( $e2, $o2 ) = _real_d2_stop($h3);
    ok( $e2 && $o2 =~ /(?:mismatch|unproven|stale|recycled|does not match)[^\n]*\b$innocent\b|\b$innocent\b[^\n]*(?:mismatch|unproven|stale|recycled)/i,
        '617 legacy: the real stop over a mismatched record names it as unproven, pid on the line' )
      or diag "stop output: $o2";
    ok( kill( 0, $innocent ), '617 legacy: the mismatched stranger stands' );
}

# Legacy STARTS, each kind alone (not duplicated by the
# combined real road below: alone plus a second drive here,
# own token-exact records there; the collector legacy is
# housekeeper, the loop a serve actually spawns, never an
# invented name no road reads) (Ruth repeat: the kinds had
# a stop road only; a fix refusing a start over a supervisor,
# loop or ajax legacy, or silently adopting its stranger,
# passed). Each kind gets its own home and stranger: the real
# serve must serve by its own record, the stranger must prove
# nobody after the start as before it, the sequence must name
# the legacy by its own pid (start or stop - silently
# clobbering it names nothing), and the stop must end the own
# serve. Mismatched sequence: not guard and stop in isolation
# but the user sequence whole - start over a mismatched
# stopped record, stop the own serve, then start AGAIN in the
# same home, so a fix that clears the first deadlock and
# leaves a record the next start refuses cannot pass.
SKIP: {
    skip 'real serve road is POSIX here; Windows owed named', 29 if $^O eq 'MSWin32';
    for my $kind (qw(collector-supervisor collector ajax)) {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $pp, $ff ) = _manager($h);
        my $stranger = _sleeper();
        if ( $kind eq 'collector-supervisor' ) {
            _write_raw( $m->_collector_supervisor_statefile,
                { pid => $stranger, status => 'running', watched_names => [] } );
        }
        elsif ( $kind eq 'collector' ) {
            my $ld = $pp->collector_dir('housekeeper'); make_path($ld) if !-d $ld;
            _write_raw( File::Spec->catfile( $ld, 'loop.json' ),
                { pid => $stranger, status => 'running', name => 'housekeeper' } );
        }
        else {
            my $ad = $ff->ajax_spawn_records_dir; make_path($ad) if !-d $ad;
            _write_raw( File::Spec->catfile( $ad, "$stranger.record" ),
                "pid=$stranger\npgid=$stranger\nstarttime=\n" );
        }
        my $port = _free_port();
        my ( $serve, $served ) = _real_foreground_serve( $h, $port, 'legacy' );
        ok( $served && _own_record617( $m, $port, $stranger ),
            "617 legacy start: the real serve starts over a tokenless $kind legacy, by its own record and pid" )
          or diag "serve output: " . _slurp617( "$h/out-legacy", "$h/err-legacy" );
        my $v = _gate617( $m, [$stranger], kind => $kind );
        ok( $served && !$v->{$stranger} && kill( 0, $stranger ),
            "617 legacy start: the $kind stranger is not adopted and stands" );
        my ( $exited, $stop_out ) = _real_d2_stop($h);
        my $gone = time() + 30;
        sleep 0.25 while time() < $gone
          && !Developer::Dashboard::GoRoutine::process_exited($serve);
        ok( $served && $exited
              && Developer::Dashboard::GoRoutine::process_exited($serve)
              && _listener_gone_within($port),
            "617 legacy start: the stop ends the own serve started over the $kind legacy" );
        my $all = _slurp617( "$h/out-legacy", "$h/err-legacy" ) . $stop_out;
        like( $all, qr/(?:tokenless|legacy|unproven)[^\n]*\b$stranger\b|\b$stranger\b[^\n]*(?:tokenless|legacy|unproven)/i,
            "617 legacy start: the $kind legacy is named by its own pid in the sequence, never silently clobbered" )
          or diag "sequence output: $all";
        ok( kill( 0, $stranger ), "617 legacy start: the $kind stranger stands through start and stop" );
        _kill_own_tree($serve);
        # Each home driven again: a fix that names the legacy
        # once and leaves a record, or its own final, that the
        # next start refuses or adopts cannot pass on one drive.
        my $port2 = _free_port();
        my ( $serve2, $served2 ) = _real_foreground_serve( $h, $port2, 'legacy-second' );
        my $v2 = _gate617( $m, [$stranger], kind => $kind );
        ok( $served && $served2 && _own_record617( $m, $port2, $stranger ) && !$v2->{$stranger},
            "617 legacy start: the $kind home driven again serves under its own pid, stranger still nobody" )
          or diag "second serve output: " . _slurp617( "$h/out-legacy-second", "$h/err-legacy-second" );
        my ($exited2) = _real_d2_stop($h);
        $gone = time() + 30;
        sleep 0.25 while time() < $gone
          && !Developer::Dashboard::GoRoutine::process_exited($serve2);
        ok( $served2 && $exited2
              && Developer::Dashboard::GoRoutine::process_exited($serve2)
              && _listener_gone_within($port2) && kill( 0, $stranger ),
            "617 legacy start: the second $kind serve stops gone and the stranger stands" );
        _kill_own_tree($serve2);
        _cleanup_instance( $m, $serve2 );
    }

    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, $ff ) = _manager($h);
    my %id = $m->_record_identity_fields( $innocent, 'serve' );
    ok( defined $id{startticks} || defined $id{starttime},
        '617 mismatched sequence premise: a real token was read to mismatch' );
    $id{startticks} += 999_999 if defined $id{startticks};
    $id{starttime}  += 999_999 if defined $id{starttime};
    my $port = _free_port();
    _write_raw( $ff->web_state,
        { pid => $innocent, port => $port, status => 'stopped', %id } );
    my ( $serve, $served ) = _real_foreground_serve( $h, $port, 'first' );
    ok( $served && _own_record617( $m, $port, $innocent ),
        '617 mismatched sequence: the real serve starts over the mismatched record under its own pid' )
      or diag "serve output: " . _slurp617( "$h/out-first", "$h/err-first" );
    my ( $exited, $stop_out ) = _real_d2_stop($h);
    my $gone = time() + 30;
    sleep 0.25 while time() < $gone
      && !Developer::Dashboard::GoRoutine::process_exited($serve);
    ok( $served && $exited && Developer::Dashboard::GoRoutine::process_exited($serve)
          && _listener_gone_within($port),
        '617 mismatched sequence: the stop ends the own serve, not the stranger' );
    my $all = _slurp617( "$h/out-first", "$h/err-first" ) . $stop_out;
    like( $all, qr/(?:mismatch|unproven|stale|recycled|does not match)[^\n]*\b$innocent\b|\b$innocent\b[^\n]*(?:mismatch|unproven|stale|recycled)/i,
        '617 mismatched sequence: the mismatched record is named by pid in the sequence' )
      or diag "sequence output: $all";
    ok( kill( 0, $innocent ), '617 mismatched sequence: the stranger stands after the first stop' );
    _kill_own_tree($serve);

    my $port2 = _free_port();
    my ( $serve2, $served2 ) = _real_foreground_serve( $h, $port2, 'second' );
    ok( $served && $served2 && _own_record617( $m, $port2, undef ),
        '617 mismatched sequence: a second real serve starts in the same home, no deadlock left behind' )
      or diag "second serve output: " . _slurp617( "$h/out-second", "$h/err-second" );
    my ($exited2) = _real_d2_stop($h);
    $gone = time() + 30;
    sleep 0.25 while time() < $gone
      && !Developer::Dashboard::GoRoutine::process_exited($serve2);
    ok( $served2 && $exited2 && Developer::Dashboard::GoRoutine::process_exited($serve2)
          && _listener_gone_within($port2),
        '617 mismatched sequence: the second serve stops bounded and is gone' );
    ok( kill( 0, $innocent ), '617 mismatched sequence: the stranger stands through the whole sequence' );
    _kill_own_tree($serve2);
    _cleanup_instance( $m, $serve2 );
}


# The hold variable alone, without DD_TEST_MODE, is ignored.
SKIP: {
    skip 'real workers road is POSIX here; Windows owed named', 2 if $^O eq 'MSWin32';
    my $h = tempdir( CLEANUP => 1 ); my $port = _free_port();
    _isolate_realtime617( $h, $port );
    my $starter;
    {
        local $ENV{HOME} = $h; local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
        local $ENV{DD_TEST_MODE}; delete $ENV{DD_TEST_MODE};
        local $ENV{DD_TEST_HOLD_SERVE_WORKERS} = "$h/hold";
        local $ENV{PERL5LIB} = _child_perl5lib();
        $starter = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", "$repo/bin/d2", 'serve', 'workers', '2',
              '--host', '127.0.0.1', '--port', $port ],
            { cwd => $h, stdout => "$h/out", stderr => "$h/err" } );
    }
    _register_own($starter);
    ok( _listens_within( $port, 120 ) && !-e "$h/hold.held",
        '617 seam: without DD_TEST_MODE the hold variable is ignored and the road serves' )
      or diag _starter_diag617( $h, $starter );
    my ($m) = _manager($h);
    my ($e) = _real_d2_stop($h);
    ok( $e && _listener_gone_within($port), '617 seam: that serve stops and is gone' );
    _cleanup_instance( $m, $starter );
}

# Real supervisor, collector and ajax roads (Ryan, 18 Dec:
# no exclusion). Writer cells handed a pid cannot prove the
# records a real serve mints, and the ajax initial writer
# was never driven at all - only its rewrite. A real serve
# stands a supervisor and at least the housekeeper loop;
# both records must be token-exact for their live pids,
# kind and own scope, and provable by the own gate. The
# ajax road is the product stream itself: a saved file
# spawned for real beside a tokenless legacy record, its
# record read while the worker stands.
SKIP: {
    skip 'real serve and ajax roads are POSIX here; Windows owed named', 12
      if $^O eq 'MSWin32';
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $pp, $ff, undef, $rr ) = _manager($h);
    # Legacy planted in the real road, not a clean home
    # (Ruth repeat): a tokenless supervisor record and a
    # tokenless housekeeper loop record, distinct strangers,
    # standing before the serve. A serve that adopts the
    # stranger as its supervisor, never spawns the loop
    # because a live pid stands in its record, or silently
    # clobbers either, cannot pass a clean-home cell.
    my $sup_stranger  = _sleeper();
    my $loop_stranger = _sleeper();
    _write_raw( $m->_collector_supervisor_statefile,
        { pid => $sup_stranger, status => 'running', watched_names => [] } );
    my $hk = $pp->collector_dir('housekeeper'); make_path($hk) if !-d $hk;
    _write_raw( File::Spec->catfile( $hk, 'loop.json' ),
        { pid => $loop_stranger, status => 'running', name => 'housekeeper' } );
    my $port = _free_port();
    # Re-pointed (Nora, 2 Jan 2027, Ryan's adjudication on
    # issue 733): the four cells on this serve staged the
    # December/617 clean-and-spawn road - the serve replacing
    # both planted records and standing its own generation.
    # Michael's 2 Jan 2027 REFUSE-AND-REPORT ruling supersedes
    # that road for a live foreign holder, and 617 is
    # externally closed and counted only, with no team seat to
    # re-pin these cells, so they are re-pointed here by the
    # 733 pins author: the same staged records (a state-only
    # tokenless supervisor record and a state-only tokenless
    # housekeeper loop record, each naming a live stranger, no
    # pidfiles - the t/1313 L15 and S9/S11 shapes) must now be
    # REFUSED, in the open: the refusal fires and names the
    # record it found, nothing is spawned over either record,
    # both record files stand byte-identical, and both
    # strangers stand. Never silenced, never skipped away.
    my $sup_planted  = _slurp617( $m->_collector_supervisor_statefile );
    my $loop_planted = _slurp617( File::Spec->catfile( $hk, 'loop.json' ) );
    my ( $serve, $served ) = _real_foreground_serve( $h, $port, 'real-records' );
    # Bounded poll for the refusal outcome, never a single
    # racing probe: the housekeeper start refusal in the
    # serve's own output is the last start outcome to land.
    my $seq_start = '';
    my $deadline  = time() + 60;
    while ( time() < $deadline ) {
        $seq_start = _slurp617( "$h/out-real-records", "$h/err-real-records" );
        last if $seq_start =~ /refusing to start collector 'housekeeper': live record pid \Q$loop_stranger\E /;
        sleep 0.25;
    }
    my $sup_now  = _read617( sub { $m->_collector_supervisor_state } );
    my $loop_now = _read617( sub { $rr->loop_state('housekeeper') } );
    ok( $served
          && ( $sup_now->{pid}  // 0 ) == $sup_stranger
          && ( $loop_now->{pid} // 0 ) == $loop_stranger
          && !-e $m->_collector_supervisor_pidfile
          && !-e File::Spec->catfile( $pp->collectors_root, 'housekeeper.pid' ),
        '617 real: a real serve over planted legacy refuses both starts and stands neither its own supervisor nor its own housekeeper loop over the strangers' )
      or diag "supervisor=" . ( $sup_now->{pid} // 'none' )
      . " loop=" . ( $loop_now->{pid} // 'none' )
      . " serve output: $seq_start";
    like( $seq_start,
        qr/refusing to start collector 'housekeeper': live record pid \Q$loop_stranger\E stands in this collector's record \(pidfile .+, state record .+\) and no proof proves it is this runtime's own loop/,
        '617 real: the housekeeper start refusal names the planted record, its seat and the failed proof (733 refuse-and-report)' )
      or diag "serve output: $seq_start";
    like( $seq_start,
        qr/To clear it, stop pid \Q$loop_stranger\E and remove the record files/,
        '617 real: the housekeeper start refusal names the remedy tied to the planted record' )
      or diag "serve output: $seq_start";
    ok( $seq_start =~ /tokenless legacy unproven collector-supervisor record naming pid \Q$sup_stranger\E is left standing, never signalled and never adopted/
          && _slurp617( $m->_collector_supervisor_statefile ) eq $sup_planted
          && _slurp617( File::Spec->catfile( $hk, 'loop.json' ) ) eq $loop_planted,
        '617 real: the supervisor start is refused over the planted state-only legacy - named unproven and left standing in the serve output, and both planted records stand byte-identical, nothing spawned over either' )
      or diag "serve output: $seq_start";
    my ( $exited, $stop_out ) = _real_d2_stop($h);
    ok( $exited && _listener_gone_within($port), '617 real: that serve stops and is gone' );
    my $seq = _slurp617( "$h/out-real-records", "$h/err-real-records" ) . $stop_out;
    like( $seq, qr/(?:tokenless|legacy|unproven)[^\n]*\b$sup_stranger\b|\b$sup_stranger\b[^\n]*(?:tokenless|legacy|unproven)/i,
        '617 real: the planted supervisor legacy is named by its own pid, never silently clobbered' )
      or diag "sequence output: $seq";
    like( $seq, qr/(?:tokenless|legacy|unproven)[^\n]*\b$loop_stranger\b|\b$loop_stranger\b[^\n]*(?:tokenless|legacy|unproven)/i,
        '617 real: the planted housekeeper legacy is named by its own pid' )
      or diag "sequence output: $seq";
    ok( kill( 0, $sup_stranger ) && kill( 0, $loop_stranger ),
        '617 real: both planted strangers stand through the real serve and stop' );
    _cleanup_instance( $m, $serve );

    # Real ajax: the product stream spawns a saved file; a
    # tokenless legacy naming a stranger stands beside it.
    require Developer::Dashboard::PageRuntime;
    my $h2 = tempdir( CLEANUP => 1 );
    my ( $m2, $pp2, $ff2 ) = _manager($h2);
    my $stranger = _sleeper();
    my $ad = $ff2->ajax_spawn_records_dir; make_path($ad) if !-d $ad;
    _write_raw( File::Spec->catfile( $ad, "$stranger.record" ),
        "pid=$stranger\npgid=$stranger\nstarttime=\n" );
    my $ajax_dir = File::Spec->catdir( $pp2->dashboards_root, 'ajax' );
    make_path($ajax_dir);
    my $saved = File::Spec->catfile( $ajax_dir, 'i617-real.pl' );
    _write_raw( $saved, "print \"worker=\$\$\\n\"; \$| = 1; sleep 30;\n" );
    chmod 0700, $saved;
    my ( $worker, $record_body, $proved, $stream_err ) = ( undef, '', 0, '' );
    {
        local $ENV{HOME} = $h2;
        local $ENV{PERL5LIB} = _child_perl5lib();
        my $runtime = Developer::Dashboard::PageRuntime->new( paths => $pp2 );
        eval {
            $runtime->stream_saved_ajax_file(
                path => $saved, page => 'i617', type => 'text',
                params => { file => 'i617-real.pl', page => 'i617', type => 'text' },
                stdout_writer => sub {
                    my ($chunk) = @_;
                    if ( defined $chunk && $chunk =~ /worker=(\d+)/ && !$worker ) {
                        $worker = $1 + 0;
                        # Own only if the table proves it
                        # this process's child; a pid in
                        # output alone names nobody.
                        my $wrow = _row617($worker);
                        _register_own($worker)
                          if $wrow && ( $wrow->{ppid} // 0 ) == $$;
                        # A record mid-write is not a record:
                        # judge only a body stable across two
                        # reads, never the first non-empty breath.
                        my $d = time() + 15;
                        while ( time() < $d ) {
                            my $body = '';
                            for my $f ( glob File::Spec->catfile( $ad, "$worker*.record" ) ) {
                                $body = _slurp617($f);
                            }
                            if ( $body ne '' && $body eq $record_body ) { last }
                            $record_body = $body;
                            sleep 0.25;
                        }
                        my $v = _gate617( $m2, [$worker], kind => 'ajax' );
                        $proved = $v->{$worker} ? 1 : 0;
                    }
                    return $worker ? 0 : 1;    # disconnect once judged
                },
                stderr_writer => sub { return 1 },
            );
        };
        $stream_err = $@;
    }
    ok( $stream_err eq '' && $worker && $record_body ne '',
        '617 real premise: the real ajax stream spawned a worker and minted its record while it stood' )
      or diag "stream error=$stream_err worker=" . ( $worker // 'none' ) . " record=$record_body";
    my %rec = $record_body =~ /^(\w+)=(.*)$/mg;
    ok( $worker && ( $rec{pid} // 0 ) == $worker && ( $rec{root} // 0 ) == $worker
          && ( $rec{pgid} // 0 ) > 0 && ( $rec{starttime} // '' ) =~ /\A\d+\z/
          && ( $rec{kind} // '' ) eq 'ajax'
          && ( $rec{runtime} // '' ) eq $pp2->state_root
          && ( $rec{home} // '' ) eq $pp2->home,
        '617 real: the ajax record is complete, token standing, kind and own scope, never tokenless' )
      or diag "ajax record: $record_body";
    ok( $proved, '617 real: the ajax worker was provable by the own gate while it stood' );
    my $v2 = _gate617( $m2, [$stranger], kind => 'ajax' );
    ok( !$v2->{$stranger} && kill( 0, $stranger ),
        '617 real: the tokenless ajax legacy beside it was neither adopted nor signalled' );
    _kill_own_tree($worker) if $worker;
}

# Writer token-minting (hostile): a writer handed a live pid
# with no token must not mint proof for it. 479's rule stands
# in the code itself - never mints proof for a pid no record
# named, self-knowledge never a guess about another pid. A
# caller whose token read failed, whose child died and whose
# pid recycled, would otherwise publish a stranger as proven
# own, and the stop would signal it. Self pid is the one
# legitimate mint; every other tokenless live pid is dropped
# or none.
{
    unlink $files->web_state;
    eval { $manager->_write_web_state( { pid => $innocent, status => 'running', port => 1 } ) };
    $werr617 = $@;
    my $v = _gate617( $manager, [$innocent], kind => 'serve' );
    my $mint_web = _read617( sub { $manager->web_state } );
    ok( $werr617 eq '' && !$mint_web->{died} && !$v->{$innocent}
          && ( $mint_web->{pid} // 0 ) != $innocent,
        '617 hostile: the web writer mints no proof for a tokenless stranger' )
      or diag 'web state token: ' . ( $mint_web->{startticks} // $mint_web->{starttime} // 'no-token' );
    unlink $files->web_state;
    eval { $manager->_write_collector_supervisor_state(
        { pid => $innocent, status => 'running', watched_names => [] } ) };
    $werr617 = $@;
    my $mint_sup = _read617( sub { $manager->_collector_supervisor_state } );
    ok( $werr617 eq '' && !$mint_sup->{died} && ( $mint_sup->{pid} // 0 ) != $innocent,
        '617 hostile: the supervisor writer mints no proof for a tokenless stranger' );
    my $dir = $paths->collector_dir('i617.mint');
    make_path($dir) if !-d $dir;
    eval { $runner->_write_loop_state( 'i617.mint', { pid => $innocent, status => 'running' } ) };
    $werr617 = $@;
    my $mint_loop = _read617( sub { $runner->loop_state('i617.mint') } );
    ok( $werr617 eq '' && !$mint_loop->{died} && ( $mint_loop->{pid} // 0 ) != $innocent,
        '617 hostile: the loop writer mints no proof for a tokenless stranger' );
    my $ajax = File::Spec->catfile( $home, 'i617-ajax-mint.record' );
    unlink $ajax;
    eval { $manager->_write_ajax_spawn_record( { file => $ajax, pid => $innocent } ) };
    $werr617 = $@;
    ok( $werr617 eq '' && !-e $ajax,
        '617 hostile: the ajax writer publishes none for a tokenless stranger' );
}

# Starting and approved-generation writers (June re-attack:
# writer crash untouched - these had no cell at all). The
# starting record swallows its own crash by design, best
# effort beside the serve, so what is judged is the artefact:
# complete, or none when the token read fails, never
# tokenless, and the road returns either way. Approved
# generation: a dying token read mints nothing and never
# kills the caller.
{
    unlink $files->web_state;
    my $returned = eval { $manager->_write_web_starting_record( '127.0.0.1', 1, 1, 0 ); 1 };
    $werr617 = $@;
    my %self_fields = $manager->_record_identity_fields( $$, 'serve' );
    ok( $returned && $werr617 eq ''
          && ( !defined $self_fields{startticks} && !defined $self_fields{starttime}
               || _complete_record( _read617( sub { $manager->web_state } ), $$, 'serve', \%self_fields ) ),
        '617 writer: the starting record is complete token-exact, road returns' );
    unlink $files->web_state;
    my $failed_returned = do {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return undef };
        $manager->_write_web_starting_record( '127.0.0.1', 1, 1, 0 );
    };
    ok( !$failed_returned && !_tokenless_pid_standing( _read617( sub { $manager->web_state } ) )
          && ( _read617( sub { $manager->web_state } )->{pid} // 0 ) != $$,
        '617 writer: a failed token read leaves no starting record and refuses its serve' );
    unlink $files->web_state;
    my ( $fields, $died ) = ( 'unset', '' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_identity_token =
          sub { die "i617 token death\n" };
        $fields = eval { $manager->_approved_record_identity_fields(
            $innocent, 'serve', { ticks => 12345 } ) };
        $died = $@;
    }
    ok( $died eq '' && !defined $fields,
        '617 writer: a dying token read in the approved generation mints nothing and kills nobody' )
      or diag "died=$died fields=" . ( defined $fields ? 'standing' : 'undef' );
}

# Ryan safeguards, real road: DD_TEST_MODE truthy only,
# bound capped, invalid ignored. Cap and invalid are
# judged by the warning's effective bound beside a real
# hold - a suite cannot wait 600 seconds, and a warning
# stating 99999, or no hold at all, reds.
SKIP: {
    skip 'real workers road is POSIX here; Windows owed named', 6 if $^O eq 'MSWin32';
    for my $mode ( '0', '' ) {
        my $h = tempdir( CLEANUP => 1 ); my $port = _free_port();
        my ( $starter, $held ) = _spawn_held_starter( $h, $port, "$h/hold", undef, $mode );
        my $served = _listens_within( $port, 120 );
        my ($m) = _manager($h);
        my ($e) = _real_d2_stop($h);
        ok( !$held && !-e "$h/hold.held" && $served && $e && _listener_gone_within($port),
            "617 safeguard: DD_TEST_MODE='$mode' never arms the hold, the road serves and stops" )
          or diag _starter_diag617( $h, $starter );
        _cleanup_instance( $m, $starter );
    }
    for my $case ( [ 99999, 'an override past the default is capped at bound 600' ],
                   [ 'banana', 'an invalid bound is ignored in favour of bound 600' ] ) {
        my ( $bound, $name ) = @$case;
        my $h = tempdir( CLEANUP => 1 ); my $port = _free_port();
        my ( $starter, $held, $content, $held_at )
          = _spawn_held_starter( $h, $port, "$h/hold", $bound );
        my $warn = $held ? _hold_output($h) : '';
        ok( $held && _no_listener_until( $port, $held_at + 5 )
              && $warn =~ /hold/i && $warn =~ /bound\D{0,20}600\b/i,
            "617 safeguard: $name, really held, never instant and never dead" )
          or diag "held=$held output: $warn";
        _write_raw( "$h/hold.release", "release\n" ) if $held;
        my ($m) = _manager($h);
        my $served = $held && _listens_within( $port, 120 );
        my ($e) = _real_d2_stop($h);
        ok( $served && $e && _listener_gone_within($port),
            "617 safeguard: $name, and the release still serves and stops bounded" )
          or diag _starter_diag617( $h, $starter );
        _cleanup_instance( $m, $starter );
    }
}

# Hostile read, Pavel head. Unreadable is not mismatched:
# a token-carrying record whose live token cannot be read
# was retained by 479, and 617 may pass only tokenless or
# positively mismatched records. Treating an unreadable
# proven holder as legacy spawns a second serve beside it.
{
    # Isolated home: the shared home carries records of
    # other kinds from earlier cells, and a cross-kind
    # record naming the holder is a gate refusal of its
    # own, not this cell's premise.
    my $h617 = tempdir( CLEANUP => 1 );
    my ( $manager, undef, $files ) = _manager($h617);
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no identity token readable on this leg; unreadable owed', 2
          if !defined $identity{startticks} && !defined $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my $proven = eval { $manager->_proven_own_pid( $innocent, kind => 'serve' ) };
        ok( $proven, '617 hostile premise: the holder is proven while identity is readable' );
        my ( $ok, $error );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_identity_rows  = sub { undef };
            local *Developer::Dashboard::RuntimeManager::_identity_token = sub { undef };
            ( $ok, $error ) = _captured617(
                sub { $manager->_refuse_start_over_standing_record } );
        }
        ok( $proven && !$ok && $error =~ /retained|standing|unreadable/i
              && kill( 0, $innocent ),
            '617 hostile: a token-carrying holder unreadable now still refuses, never legacy by blindness' )
          or diag "ok=" . ( $ok // 'undef' ) . " error=$error";
    }
    unlink $files->web_state;
}

# A bogus or empty token is tokenless (the file's own
# judging above), so no writer may publish a live pid
# behind one: web judged a non-empty string a token, the
# loop judged a defined empty string one.
{
    eval { $manager->_write_web_state(
        { pid => $innocent, port => 1, status => 'running', startticks => 'banana' } ) };
    $werr617 = $@;
    ok( $werr617 eq ''
          && !_tokenless_pid_standing( _read617( sub { $manager->web_state } ) ),
        '617 hostile: the web writer publishes no live pid behind a bogus token' )
      or diag "error=$werr617";
    unlink $files->web_state;
    my $dir = $paths->collector_dir('i617.empty');
    make_path($dir) if !-d $dir;
    eval { $runner->_write_loop_state( 'i617.empty',
        { pid => $innocent, status => 'running', startticks => '' } ) };
    $werr617 = $@;
    ok( $werr617 eq ''
          && !_tokenless_pid_standing( _read617( sub { $runner->loop_state('i617.empty') } ) ),
        '617 hostile: the loop writer publishes no live pid behind an empty token' )
      or diag "error=$werr617";
}

# Naming reads ajax records raw, in serve and in stop: a
# FIFO where a record should stand must never hang either
# road for ever. Regular files only, as every other state
# read now judges.
SKIP: {
    skip 'FIFO shape is POSIX here; Windows owed named', 2 if $^O eq 'MSWin32';
    require POSIX;
    my $dir = $files->ajax_spawn_records_dir;
    make_path($dir) if !-d $dir;
    my $fifo = File::Spec->catfile( $dir, '424242.record' );
    unlink $fifo;
    my $made = POSIX::mkfifo( $fifo, 0600 );
    ok( $made && -p $fifo, '617 hostile premise: a FIFO stands where an ajax record should' );
    # In its own child, bounded by the parent: a deferred
    # signal need not interrupt a blocking open, so an alarm
    # here could hang the suite instead of redding the cell.
    my $done = "$home/i617-naming-returned";
    unlink $done;
    my $child;
    {
        local $ENV{PERL5LIB} = _child_perl5lib();
        $child = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", '-e', q{
                my ( $home, $done ) = @ARGV;
                require Developer::Dashboard::Collector;
                require Developer::Dashboard::CollectorRunner;
                require Developer::Dashboard::Config;
                require Developer::Dashboard::FileRegistry;
                require Developer::Dashboard::PathRegistry;
                require Developer::Dashboard::RuntimeManager;
                my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
                my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
                my $runner = Developer::Dashboard::CollectorRunner->new(
                    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
                    files => $files, paths => $paths );
                my $m = Developer::Dashboard::RuntimeManager->new(
                    app_builder => sub { die "no app\n" },
                    config => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
                    files => $files, paths => $paths, runner => $runner );
                my $r = $m->_name_unproven_identity_records;
                open my $h, '>', $done or exit 3;
                print {$h} $r ? "returned\n" : "empty\n";
                close $h;
              }, $home, $done ],
            { stdout => "$home/i617-naming.out", stderr => "$home/i617-naming.err" } );
    }
    _register_own($child);
    my $started = time();
    sleep 0.1 while time() - $started < 20 && !-e $done
      && !Developer::Dashboard::GoRoutine::process_exited($child);
    my $returned = -e $done ? 1 : 0;
    _kill_own_tree($child) if !$returned;
    ok( $made && $returned && time() - $started < 20,
        '617 hostile: naming over a FIFO ajax record returns bounded, serve and stop never hang' )
      or diag "returned=$returned elapsed=" . ( time() - $started );
    unlink $fifo;
}

# Re-hostile. Incomparable is not mismatched either: a
# ticks-only record whose live token can now be read only as
# an epoch (the listing gone, the epoch fallback standing)
# has no comparable token on both sides. No evidence either
# way is retained, never legacy; only a positive mismatch
# on a comparable token may pass.
{
    my $h617 = tempdir( CLEANUP => 1 );
    my ( $manager, undef, $files ) = _manager($h617);
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip 'no ticks token readable on this leg; incomparable owed', 2
          if !defined $identity{startticks};
        delete $identity{starttime};
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my $proven = eval { $manager->_proven_own_pid( $innocent, kind => 'serve' ) };
        ok( $proven, '617 re-hostile premise: the ticks-only holder is proven while comparable' );
        my ( $ok, $error );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_identity_rows  = sub { undef };
            local *Developer::Dashboard::RuntimeManager::_identity_token =
              sub { +{ started => '1234567890' } };
            ( $ok, $error ) = _captured617(
                sub { $manager->_refuse_start_over_standing_record } );
        }
        ok( $proven && !$ok && $error =~ /retained|standing|unreadable|incomparable/i
              && kill( 0, $innocent ),
            '617 re-hostile: an incomparable token still refuses, never legacy without a positive mismatch' )
          or diag "ok=" . ( $ok // 'undef' ) . " error=$error";
    }
    unlink $files->web_state;
}

# A bogus ticks beside a valid epoch is not complete: the
# gate judges ticks first where both sides carry them, so
# banana ticks make the record positively disagree for ever
# and its own holder unprovable. Invalid fields are dropped
# field by field, as the loop writer already does.
{
    eval { $manager->_write_web_state(
        { pid => $innocent, port => 1, status => 'running',
          startticks => 'banana', starttime => '1234567890' } ) };
    $werr617 = $@;
    my $rec = _read617( sub { $manager->web_state } );
    ok( $werr617 eq '' && !$rec->{died}
          && ( !defined $rec->{startticks}
            || ( $rec->{startticks} =~ /\A\d+\z/ && $rec->{startticks} > 0 ) ),
        '617 re-hostile: the web writer drops bogus ticks beside a valid epoch' )
      or diag "error=$werr617 startticks=" . ( $rec->{startticks} // 'undef' );
    unlink $files->web_state;
    my $ajax = File::Spec->catfile( $home, 'i617-ajax-bogus.record' );
    unlink $ajax;
    eval { $manager->_write_ajax_spawn_record(
        { file => $ajax, pid => $innocent,
          startticks => 'banana', starttime => '1234567890' } ) };
    $werr617 = $@;
    my $body = '';
    if ( open my $fh, '<', $ajax ) { local $/; $body = <$fh> // ''; CORE::close $fh }
    ok( $werr617 eq '' && $body !~ /banana/,
        '617 re-hostile: the ajax writer drops bogus ticks beside a valid epoch' )
      or diag "error=$werr617 body=$body";
    unlink $ajax;
}

# Re-hostile two. A comparable token that agrees is not a
# mismatch, but agreement alone is not this runtime's serve:
# a copied record naming another kind, or another runtime,
# proves nobody however exact its token, and no stop may
# signal or clear it. Retaining it refuses every start until
# that process dies - the 617 deadlock again, in token-exact
# clothes. Only an in-scope serve record (or one naming no
# kind) with no positive mismatch is retained; a record
# positively not own serve is named and the start proceeds.
for my $shape (qw(kind runtime)) {
    my $h617 = tempdir( CLEANUP => 1 );
    my ( $manager, undef, $files ) = _manager($h617);
    my %identity = $manager->_record_identity_fields( $innocent, 'serve' );
    SKIP: {
        skip "no identity token readable on this leg; $shape owed", 2
          if !defined $identity{startticks} && !defined $identity{starttime};
        if ( $shape eq 'kind' ) { $identity{kind} = 'supervisor' }
        else { $identity{runtime} = $h617 . '-another-runtime' }
        _write_raw( $files->web_state,
            { pid => $innocent, port => 1, status => 'running', %identity } );
        my $proven = eval { $manager->_proven_own_pid( $innocent, kind => 'serve' ) };
        ok( !$proven, "617 re-hostile premise: a token-exact $shape record proves nobody" );
        my ( $ok, $error, $named ) = _captured617(
            sub { $manager->_refuse_start_over_standing_record } );
        ok( $ok && $named =~ /unproven|legacy|mismatch|copied|another/i
              && $named =~ /\b$innocent\b/ && kill( 0, $innocent ),
            "617 re-hostile: a token-exact $shape record is named and never deadlocks the start" )
          or diag "ok=" . ( $ok // 'undef' ) . " error=$error named=$named";
    }
    unlink $files->web_state;
}

# Seam pins, 617 composed with merged 619 and 620 (20 Dec
# 2026, exact a1f972fbc667). 617 names a tokenless holder
# and proceeds; 619 below it refuses an unprovable listener
# on the recorded port; 620 moves the listener and
# readiness judgements both consume. Neither ticket pinned
# the composition: this file's holders above are sleepers,
# never listeners. Grounds and prep:
# records/617-seam-619-620.md in the tester's folder.
# Pavel's recompose already trued the dead-master wording
# and the false-as-composed 619 comment (5d2eff024), so
# seam1 wording and seam7 green here and guard the truing.
# Seam4 judged by hand before claiming: the real workers
# starter writes the pidfile and the starting record
# together (prepare_serve_workers_start), so the staging
# carries both - without the pidfile running_web cleans
# the starting record away and the stop reads silent
# undef, a shape that writer cannot produce. With both,
# the starter is proven and stopped, and its helper,
# born in the window and standing in the table as its
# descendant at stop entry, is left standing unnamed
# under a clean verdict: the family census runs after
# the teardown, when the root is dead and descent is
# lost. That red is the product, not title or marker -
# trusted and proven were both true at entry.
sub _seam_listener617 {
    my ($dir) = @_;
    my $info = "$dir/listener.info";
    my $pid  = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', q{
            use IO::Socket::INET;
            my $f = $ARGV[1];
            for my $s (qw(TERM INT HUP USR1 USR2 PIPE)) {
                $SIG{$s} = sub { open my $h, '>>', $f; print {$h} "$s\n"; close $h };
            }
            my $l = IO::Socket::INET->new( LocalAddr => '127.0.0.1',
                LocalPort => 0, Listen => 5, ReuseAddr => 1 ) or die $!;
            open my $h, '>', $ARGV[0]; print {$h} $l->sockport . "\n"; close $h;
            while (1) { sleep 1 }
          }, $info, $signal_file ], {} );
    _register_own($pid);
    push @strangers, $pid;
    my $d = time() + 30;
    sleep 0.05 while time() < $d && !-s $info;
    die "i617 seam listener never bound\n" if !-s $info;
    my ($port) = _slurp617($info) =~ /(\d+)/;
    return ( $pid, $port );
}

# One own starter whose helper is spawned through the spawn
# seam, never a direct fork: a listening helper when asked,
# a plain one otherwise. Returns starter, helper, port.
sub _seam_starter617 {
    my ( $dir, $listening ) = @_;
    my $info  = "$dir/helper.info";
    my $inner = $listening ? q~
        use IO::Socket::INET;
        my $l = IO::Socket::INET->new( LocalAddr => '127.0.0.1',
            LocalPort => 0, Listen => 5, ReuseAddr => 1 ) or die $!;
        open my $h, '>', $ARGV[0];
        print {$h} "$$\n" . $l->sockport . "\n"; close $h;
        while (1) { sleep 1 } ~ : q~
        open my $h, '>', $ARGV[0]; print {$h} "$$\n0\n"; close $h;
        while (1) { sleep 1 } ~;
    my $starter;
    {
        local $ENV{PERL5LIB} = _child_perl5lib();
        $starter = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/lib", '-e',
              'use Developer::Dashboard::GoRoutine ();'
                . 'Developer::Dashboard::GoRoutine::spawn('
                . '[$^X, q{-e}, $ARGV[1], $ARGV[0]], {});'
                . 'while (1) { sleep 1 }',
              $info, $inner ], {} );
    }
    _register_own($starter);
    my $d = time() + 30;
    sleep 0.05 while time() < $d && _slurp617($info) !~ /\d+\n\d+\n/;
    my ( $helper, $port ) = _slurp617($info) =~ /(\d+)\n(\d+)/;
    _register_own($helper) if $helper;
    return ( $starter, $helper, $port );
}

# Runs a stop while selected live family members are deliberately absent from
# the identity gate's proven set. This keeps the hostile unproven-member
# assertions about the refused branch instead of letting a real readable
# descendant token correctly select the proven teardown branch.
# Input: helper pids and a callback. Output: callback result.
sub _with_unproven_gate617 {
    my ( $pids, $callback ) = @_;
    my %unproven = map { $_ => 1 } @{ $pids || [] };
    my $real = \&Developer::Dashboard::RuntimeManager::_identity_gate;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_identity_gate = sub {
        my $verdict = $real->(@_);
        my %proven = %{$verdict || {}};
        delete $proven{$_} for keys %unproven;
        return Developer::Dashboard::RuntimeManager::_mint_identity_verdict(\%proven);
    };
    return $callback->();
}

{
    # A child refused before TERM must remain named after its
    # parent is reparented and the post-stop census can no
    # longer discover it. Candidacy from descent is not
    # signal authority, but it is still a survivor verdict.
    my $h = tempdir( CLEANUP => 1 );
    my ($m) = _manager($h);
    my ( $root, $child ) = ( 810001, 810002 );
    my @unproven;
    my %snapshot;
    my %tokens;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_identity_rows = sub {
            return [
                { pid => $root, ppid => 1, pgid => 800000, ticks => '101', state => 'S' },
                { pid => $child, ppid => $root, pgid => 800000, ticks => '202', state => 'S' },
            ];
        };
        local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_positively_foreign_pid = sub { 0 };
        local *Developer::Dashboard::RuntimeManager::_identity_gate = sub { {} };
        my @captured = $m->_capture_proven_serve_family(
            [$root], \%snapshot, [$root], \@unproven, \%tokens );
        is_deeply( \@captured, [],
            '617 hostile: a refused pre-TERM descendant never becomes signal authority' );
        is_deeply( \@unproven, [$child],
            '617 hostile: a refused pre-TERM descendant is retained by pid' );
        is( $snapshot{$child}, 'ticks=202',
            '617 hostile: retained pre-TERM descendant carries its census token' );
        is( $tokens{$child}{startticks}, '202',
            '617 hostile: retained pre-TERM token is typed from that same census' );
        local *Developer::Dashboard::RuntimeManager::_identity_rows = sub {
            return [
                { pid => $child, ppid => 1, pgid => 900000, ticks => '202', state => 'S' },
            ];
        };
        my ( $members, $post_unproven ) = $m->_complete_serve_family(
            [$root], \%snapshot, [$root], 1, \%tokens );
        is_deeply( $post_unproven, [],
            '617 hostile: the reparented child is absent from post-stop descent and group census' );
        ok( ( grep { $_ == $child } @unproven ),
            '617 hostile: the pre-TERM survivor claim remains after the root is gone' );
    }
}

{
    # A current census of a surviving pid overrides an older
    # persisted token. The record must follow the generation
    # this stop actually judged, never replay token A over B.
    my $h = tempdir( CLEANUP => 1 );
    my ($m) = _manager($h);
    my ( $root, $child ) = ( 820001, 820002 );
    my %snapshot = ( $child => '101' );
    my %tokens = ( $child => { startticks => '101' } );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_identity_rows = sub {
            return [
                { pid => $root, ppid => 1, pgid => 900000, ticks => '300', state => 'S' },
                { pid => $child, ppid => $root, pgid => 900000, ticks => '202', state => 'S' },
            ];
        };
        local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
        local *Developer::Dashboard::RuntimeManager::_positively_foreign_pid = sub { 0 };
        local *Developer::Dashboard::RuntimeManager::_identity_gate = sub { {} };
        my ( $members, $unproven ) = $m->_complete_serve_family(
            [$root], \%snapshot, [$root], 1, \%tokens );
        is( $snapshot{$child}, 'ticks=202',
            '617 hostile: current census token replaces old snapshot token' );
        is( $tokens{$child}{startticks}, '202',
            '617 hostile: persistence token follows the generation judged now' );
    }
}

SKIP: {
    skip '617 seam cells are POSIX; Windows leg owed named, never a pass', 16
      if $^O eq 'MSWin32';

    # 1 and 3. Tokenless holder listening on the recorded
    # port: same port refuses named, another port proceeds,
    # and the workers starter dies named over it.
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $pid, $port ) = _seam_listener617($h);
        _write_raw( $f->web_state,
            { pid => $pid, port => $port + 0, status => 'running', host => '127.0.0.1' } );
        my @listed = $m->_listener_pids_for_port($port);
        ok( ( grep { $_ == $pid } @listed ),
            '617 seam1 premise: the tokenless holder really listens and is listed' )
          or diag "listeners=@listed pid=$pid port=$port";
        my ( $ok, $err, $warn ) = _captured617(
            sub { $m->_refuse_start_over_standing_record( port => $port ) } );
        ok( !$ok && $err =~ /\b$pid\b/ && $err =~ /\b$port\b/ && kill( 0, $pid ),
            '617 seam1: a same-port start over a listening tokenless legacy refuses, named, holder standing' )
          or diag "err=$err warn=$warn";
        ok( $err !~ /master is dead/i,
            '617 seam1: the refusal never calls a living tokenless holder a dead master' )
          or diag "err=$err";
        my ( $ok2, $err2 ) = _captured617(
            sub { $m->_refuse_start_over_standing_record( port => _free_port() ) } );
        ok( $ok2, '617 seam1: a different port proceeds, the deadlock stays closed' )
          or diag $err2;
        my ( $ok3, $err3 ) = _captured617(
            sub { $m->_refuse_start_over_standing_record( port => $port ) } );
        ok( !$ok3 && kill( 0, $pid ),
            '617 seam1: a second drive refuses the same way, nothing signalled' )
          or diag "err=$err3";
        my $before = _slurp617( $f->web_state );
        my ( $ok4, $err4 ) = _captured617(
            sub { $m->prepare_serve_workers_start( host => '127.0.0.1', port => $port, workers => 1 ) } );
        ok( !$ok4 && $err4 =~ /\b$pid\b/ && _slurp617( $f->web_state ) eq $before,
            '617 seam3: the workers starter dies named over it, no record minted over the legacy' )
          or diag "err=$err4";
    }

    # 2. Not listening: 617's deadlock fix stands composed.
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my $pid  = _sleeper();
        my $port = _free_port();
        _write_raw( $f->web_state,
            { pid => $pid, port => $port + 0, status => 'running', host => '127.0.0.1' } );
        my ( $ok, $err, $warn ) = _captured617(
            sub { $m->_refuse_start_over_standing_record( port => $port ) } );
        ok( $ok && $warn =~ /tokenless/i && $warn =~ /\b$pid\b/ && kill( 0, $pid ),
            '617 seam2: a not-listening tokenless holder is named and the start proceeds' )
          or diag "err=$err warn=$warn";
    }

    # 5. Legacy tokenless ajax: retained, named, and a 617
    # writer round beside it never clobbers it.
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my $pid = _sleeper();
        my $dir = $f->ajax_spawn_records_dir;
        make_path($dir);
        my $rec = File::Spec->catfile( $dir, "$pid.record" );
        _write_raw( $rec, "pid=$pid\npgid=$pid\nstarttime=\n" );
        my $before = _slurp617($rec);
        my $other  = _sleeper();
        my %fields = $m->_record_identity_fields( $other, 'ajax' );
        eval {
            $m->_write_ajax_spawn_record(
                { file => File::Spec->catfile( $dir, "$other.record" ),
                  pid => $other, pgid => $other, %fields } );
        };
        my ( undef, undef, $warn ) = _captured617( sub { $m->_name_unproven_identity_records } );
        ok( -f $rec && _slurp617($rec) eq $before
              && $warn =~ /tokenless/i && $warn =~ /\b$pid\b/ && kill( 0, $pid ),
            '617 seam5: a legacy tokenless ajax record is retained unclobbered, named, unsignalled' )
          or diag "warn=$warn rec=" . _slurp617($rec);
    }

    # 4. The pre-helper starter is a proven root at last:
    # its helper, standing as its descendant at stop entry,
    # is reached or named, never clean over it.
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $starter, $helper ) = _seam_starter617( $h, 0 );
        my %id   = $m->_record_identity_fields( $starter, 'serve' );
        my $port = _free_port();
        _write_raw( $f->web_pid, "$starter\n" );
        _write_raw( $f->web_state,
            { pid => $starter, port => $port + 0, status => 'starting',
              host => '127.0.0.1', %id } );
        my $row = $helper ? _row617($helper) : undef;
        ok( $helper && kill( 0, $helper )
              && $row && ( $row->{ppid} // 0 ) == $starter
              && $m->_proven_own_pid( $starter, kind => 'serve' )
              && $m->_recorded_web_pid_trusted($starter),
            '617 seam4 premise: proven trusted starter, helper its standing descendant' )
          or diag "starter=$starter helper=" . ( $helper // 'undef' )
          . ' ppid=' . ( $row ? ( $row->{ppid} // 'undef' ) : 'no row' );
        my $verdict;
        my ( undef, $err, $warn ) = _captured617( sub { $verdict = $m->stop_web } );
        my $stands = $helper && kill( 0, $helper );
        ok( ( !$stands && !kill( 0, $starter ) )
              || "$err$warn" =~ /\b$helper\b|family|standing|unfinished|retained/i,
            '617 seam4: the stop reaches or names the helper, never clean over it' )
          or diag 'verdict=' . ( $verdict // 'undef' )
          . " helper_stands=$stands starter_stands=" . ( kill( 0, $starter ) ? 1 : 0 )
          . " err=$err warn=$warn";
    }

    # 6, after 620. A foreign acceptor on the recorded port
    # beside a tokenless record naming somebody else is
    # never ready and never spawned beside; own starter,
    # complete record before bind, is never foreign and its
    # listening helper is proven ready by descent.
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $foreign, $port ) = _seam_listener617($h);
        my $named = _sleeper();
        _write_raw( $f->web_state,
            { pid => $named, port => $port + 0, status => 'running', host => '127.0.0.1' } );
        my ( $ok, $err, $warn ) = _captured617(
            sub { $m->_refuse_start_over_standing_record( port => $port ) } );
        ok( !$ok && $err =~ /\b$foreign\b/ && kill( 0, $foreign ),
            '617 seam6: a foreign acceptor beside a tokenless record refuses the same-port start, named' )
          or diag "err=$err warn=$warn";
        my $ready = $m->_proven_ready_listener( undef, $named, $foreign );
        ok( !defined $ready,
            '617 seam6: the foreign acceptor is never proven ready on a tokenless record' )
          or diag 'ready=' . ( $ready // 'undef' );
    }
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $starter, $helper, $port ) = _seam_starter617( $h, 1 );
        my %id = $m->_record_identity_fields( $starter, 'serve' );
        _write_raw( $f->web_pid, "$starter\n" );
        _write_raw( $f->web_state,
            { pid => $starter, port => $port + 0, status => 'starting',
              host => '127.0.0.1', %id } );
        ok( $helper && $m->_proven_own_pid( $starter, kind => 'serve' ),
            '617 seam6 premise: own starter proven by its complete record, helper listening' )
          or diag "starter=$starter helper=" . ( $helper // 'undef' ) . " port=$port";
        my @foreign = $m->_foreign_listener_pids( $starter, $helper );
        ok( !@foreign, '617 seam6: own listening helper is never foreign' )
          or diag "foreign=@foreign";
        my $ready = $m->_proven_ready_listener( undef, $starter, $helper );
        ok( defined $ready && $ready == $helper,
            '617 seam6: the helper is proven ready by descent from the recorded starter' )
          or diag 'ready=' . ( $ready // 'undef' );
    }

    # 7. The 619 comment, false as composed, stays trued.
    {
        my $src = _slurp617('lib/Developer/Dashboard/RuntimeManager.pm');
        ok( $src !~ /A tokenless, unreadable or incomparable\s*\n\s*# holder is unprovable, never recycled, and stands/,
            '617 seam7: the false-as-composed tokenless comment stays trued' );
    }
}


# CodeRabbit PR675, judged tester-first. (a) Major true:
# a readable token whose state publish fails is swallowed
# by a bare eval, success returned silent, and the bare
# web pidfile written first stands alone - the tokenless
# shape this ticket closes, on the starter road itself.
# (b) True: _start_web_background cleans the web files
# before the spawn, so the starter record minted pre-helper
# is deleted at exactly the helper launch it exists for;
# a stop in that window can neither prove nor name the
# starter. Windows road carries the same cleanup, owed
# named on its leg. (c) Requested port not passed to the
# prepare guard: refusing a different port is fail-closed
# availability only, nothing unproven is signalled or
# adopted, deferred out of 617 by Ryan's safety-only
# ruling, not pinned here.
# Ryan's ruling distinguishes an unreadable token from a
# failed publication of a readable, complete identity. An
# unreadable token warns and proceeds without a record; a
# failed write or close still fails loudly, starts no helper,
# and leaves no bare pidfile. (a) is platform-independent and
# runs on Windows
# too; (b) drives the public start_web caller, never the
# private seat, so a caller-side fix cannot false-red.
sub _complete617_local {
    my ( $record, $pid, $paths, $expected ) = @_;
    return 0 if ref $record ne 'HASH';
    return ( ( $record->{pid} // 0 ) == $pid
          && _token_exact( $record, $expected )
          && ( $record->{kind} // '' ) eq 'serve'
          && ( $record->{runtime} // '' ) eq $paths->state_root
          && ( $record->{home} // '' ) eq $paths->home ) ? 1 : 0;
}
{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $paths, $f ) = _manager($h);
    my %id = $m->_record_identity_fields( $$, 'serve' );
    my $calls = 0;
    my ( $ok, $err, $warn );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_write_web_state =
          sub { $calls++; die "staged state publish failure\n" };
        ( $ok, $err, $warn ) = _captured617( sub {
            $m->prepare_serve_workers_start(
                host => '127.0.0.1', port => _free_port(), workers => 1 );
        } );
    }
    ok( $calls >= 1 && !$ok && $err =~ /staged state publish failure/,
        '617 CR(a): a failed starting-identity publish fails closed, refusal naming the failure, never warn-and-proceed' )
      or diag "calls=$calls ok=" . ( $ok // '' ) . " err=$err warn=$warn";
    ok( !-e $f->resolve_file('web_pid')
          && ( !$m->web_state || _complete617_local( $m->web_state, $$, $paths, \%id ) ),
        '617 CR(a): no bare pidfile, and any record standing is complete exact pid token kind scope' )
      or diag 'web_pid stands or record incomplete';
}
{
    # The pidfile write road, named by CodeRabbit beside
    # the state road.
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $paths, $f ) = _manager($h);
    my %id = $m->_record_identity_fields( $$, 'serve' );
    my $calls = 0;
    my $real = \&Developer::Dashboard::FileRegistry::write;
    my ( $ok, $err, $warn );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::FileRegistry::write = sub {
            my ( $self, $name, @rest ) = @_;
            if ( $name eq 'web_pid' ) { $calls++; die "staged pidfile publish failure\n" }
            return $real->( $self, $name, @rest );
        };
        ( $ok, $err, $warn ) = _captured617( sub {
            $m->prepare_serve_workers_start(
                host => '127.0.0.1', port => _free_port(), workers => 1 );
        } );
    }
    ok( $calls >= 1 && !$ok && $err =~ /staged pidfile publish failure/
          && !-e $f->resolve_file('web_pid')
          && ( !$m->web_state || _complete617_local( $m->web_state, $$, $paths, \%id ) ),
        '617 CR(a): a failed pidfile publish fails closed the same way, nothing incomplete standing' )
      or diag "calls=$calls ok=" . ( $ok // '' ) . " err=$err warn=$warn";
    my ( $ok2, $err2 ) = _captured617( sub {
        $m->prepare_serve_workers_start(
            host => '127.0.0.1', port => _free_port(), workers => 1 );
    } );
    ok( $ok2 && _complete617_local( $m->web_state, $$, $paths, \%id )
          && _slurp617( $f->resolve_file('web_pid') ) eq "$$\n",
        '617 CR(a) control: an unfaulted prepare publishes the complete exact record and pidfile' )
      or diag "err=$err2";
}
{
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, undef, $f ) = _manager($h);
    my $real = \&Developer::Dashboard::RuntimeManager::_record_identity_fields;
    my ( $starter_pid, $ok, $err, $warn );
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_record_identity_fields =
          sub { my %record = $real->(@_); delete @record{qw(startticks starttime)}; return %record };
        ( $ok, $err, $warn ) = _captured617( sub {
            $starter_pid = $m->prepare_serve_workers_start(
                host => '127.0.0.1', port => _free_port(), workers => 1 );
        } );
    }
    ok( $ok && ( $starter_pid // 0 ) == $$
          && $warn =~ /token.*no record.*proceed/i
          && !-e $f->web_state && !-e $f->resolve_file('web_pid'),
        '617 ruling: an unreadable workers starter token warns, returns to launch the helper, and publishes no record or pidfile' )
      or diag "starter_pid=" . ( $starter_pid // 'undef' )
        . " err=$err warn=$warn state=" . ( -e $f->web_state ? _slurp617( $f->web_state ) : '(none)' )
        . " pidfile=" . ( -e $f->resolve_file('web_pid') ? _slurp617( $f->resolve_file('web_pid') ) : '(none)' );
}
SKIP: {
    skip '617 CR(b) and unproven-family cells are POSIX; Windows leg owed named, never a pass', 5
      if $^O eq 'MSWin32';
    {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths, $f ) = _manager($h);
        my $port = _free_port();
        my %id = $m->_record_identity_fields( $$, 'serve' );
        my ( $starter_pid, $ok, $err );
        ( $ok, $err ) = _captured617( sub {
            $starter_pid = $m->prepare_serve_workers_start(
                host => '127.0.0.1', port => $port, workers => 1 );
        } );
        ok( $ok && _complete617_local( $m->web_state, $$, $paths, \%id )
              && ( $m->web_state->{status} // '' ) eq 'starting',
            '617 CR(b) premise: the starter record stands complete exact before the launch' )
          or diag "err=$err";
        my $child = _sleeper();
        my ( $at_spawn, $at_poll ) = ( 'spawn never reached', 'poll never reached' );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::spawn = sub {
                $at_spawn = $m->web_state;
                return $child;
            };
            # First stability poll: a delete immediately
            # after the spawn, inside the identity window,
            # is judged here, not only at the spawn itself.
            local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub {
                $at_poll = $m->web_state;
                die "staged poll stop\n";
            };
            _captured617( sub {
                $m->start_web(
                    host => '127.0.0.1', port => $port, workers => 1,
                    starter_pid => $starter_pid,
                );
            } );
        }
        ok( _complete617_local( $at_spawn, $$, $paths, \%id )
              && ( $at_spawn->{status} // '' ) eq 'starting',
            '617 CR(b): the proven starter record exact still stands at the helper spawn' )
          or diag 'at spawn: ' . ( ref $at_spawn ? json_encode($at_spawn) : ( $at_spawn // 'undef' ) );
        my %child_id = $m->_record_identity_fields( $child, 'serve' );
        ok( _complete617_local( $at_poll, $$, $paths, \%id )
              || _complete617_local( $at_poll, $child, $paths, \%child_id ),
            '617 CR(b): no identity window after the spawn either - starter record stands until a helper record replaces it' )
          or diag 'at poll: ' . ( ref $at_poll ? json_encode($at_poll) : ( $at_poll // 'undef' ) );
    }
    {
        # Unproven family, later stop. First stop captures
        # the helper pre-TERM, cannot prove it, names and
        # retains; descent then dies with the starter. A
        # later stop must still answer for it - persisted
        # AS UNPROVEN, re-judged on proven identity only,
        # never signalled on the persisted claim, never a
        # silent clean that forgot it.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $starter, $helper, $port ) = _seam_starter617( $h, 1 );
        my %id = $m->_record_identity_fields( $starter, 'serve' );
        _write_raw( $f->web_pid, "$starter\n" );
        _write_raw( $f->web_state,
            { pid => $starter, port => $port + 0, status => 'starting',
              host => '127.0.0.1', %id } );
        my ( undef, $e1, $w1 ) = _with_unproven_gate617( [$helper], sub {
            _captured617( sub { $m->stop_web } );
        } );
        my $stands = $helper && kill( 0, $helper );
        ok( $stands && "$e1$w1" =~ /\b$helper\b/,
            '617 unproven family premise: first stop leaves the unprovable helper standing, named by pid' )
          or diag "helper=$helper stands=$stands err=$e1 warn=$w1";
        # Content, never a file standing: named in words by
        # pid, or a persisted record carrying the helper pid
        # marked unproven. Any retained or unrelated file
        # under a silent stop reds. A third stop too: naming
        # once and forgetting is the same silent clean, and
        # the helper alive throughout covers TERM and KILL.
        my $answers = sub {
            my ( $words ) = @_;
            return 1 if $words =~ /\b$helper\b/;
            my $body = _slurp617( $f->web_state );
            return ( $body =~ /\b$helper\b/
                  && $body =~ /unproven|unprovable|not proven/i ) ? 1 : 0;
        };
        my ( $m2 ) = _manager($h);
        my ( $ok2, $e2, $w2 ) = _with_unproven_gate617( [$helper], sub {
            _captured617( sub { $m2->stop_web } );
        } );
        my $second = $ok2 && $answers->("$e2$w2") && kill( 0, $helper );
        my ( $m3 ) = _manager($h);
        my ( $ok3, $e3, $w3 ) = _with_unproven_gate617( [$helper], sub {
            _captured617( sub { $m3->stop_web } );
        } );
        ok( $stands && $second && $ok3 && $answers->("$e3$w3") && kill( 0, $helper ),
            '617 unproven family: later stops still name the member or persist it unproven by pid, never silent clean, never signalled unproven' )
          or diag "second err=$e2 warn=$w2 third err=$e3 warn=$w3 state="
            . _slurp617( $f->web_state );
        # Hostile: pid-only persistence cannot re-judge a
        # generation. A recycled pid is then a living
        # stranger warned as own unproven and latching
        # every stop; the persisted claim must carry the
        # member start token captured with it, so a later
        # stop can release a changed generation and retain
        # only the same one, still never signalled.
        my %hid = $m->_record_identity_fields( $helper, 'serve' );
        my $tok = $hid{startticks} // $hid{starttime} // '';
        ok( $tok ne '' && _slurp617( $f->web_state ) =~ /\Q$tok\E/,
            '617 hostile: persisted unproven family carries the member start token, never a bare pid' )
          or diag "token=$tok state=" . _slurp617( $f->web_state );
    }
    {
        # Hostile: descent alone is not helper authority.
        # A proven starting serve standing, and this
        # process merely its child (a collector, a shell
        # command), must not bypass the guard and spawn a
        # second serve beside it. The real helper road
        # needs its own explicit authority, not getppid.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths, $f ) = _manager($h);
        my $parent = getppid();
        my %id = $m->_record_identity_fields( $parent, 'serve' );
        _write_raw( $f->web_state,
            { pid => $parent + 0, port => _free_port() + 0, status => 'starting',
              host => '127.0.0.1', %id } );
        my ( $ok, $err, $warn ) = _captured617( sub { $m->_refuse_start_over_standing_record } );
        ok( %id && !$ok && $err =~ /\b$parent\b/,
            '617 hostile: a mere child of a proven starting serve does not bypass the start guard on descent alone' )
          or diag "parent=$parent ok=" . ( $ok // '' ) . " err=$err warn=$warn";
    }
}

SKIP: {
    # Windows leg owed named, never a pass: ulimit -f and
    # the seam sleepers are POSIX. Seam argument for what
    # these cells do carry: _write_web_starting_record has
    # no platform branch and the Windows foreground road
    # calls it with 'running' exactly as the twin below;
    # the Windows background publication code itself is
    # driven here with only its spawn and discovery
    # stubbed. A Windows run of this file still owes the
    # real legs.
    skip '617 CR2 cells are POSIX; Windows leg owed named, never a pass', 68
      if $^O eq 'MSWin32';

    # One buffered-failure staging helper for the whole
    # class (Nora attack, 20 Dec 2026). A file-size limit
    # makes print/close fail after open succeeds; ignored,
    # truncated JSON is renamed as if whole. The child
    # reports through a PIPE, never a file under the same
    # limit, so its own verdict can never be truncated
    # away, and warnings ride the pipe too. Payload 8000
    # bytes against ulimit -f 4 (2048 or 4096 bytes by
    # shell), so ordinary small writes beside the faulted
    # one still stand. Every road is driven as directly as
    # honestly possible; discovery stubs are named where a
    # road needs them, the publication code is always real.
    # Ryan call, named here: re-checking a persisted
    # unproven claim before the verdict is availability
    # only, never signals anyone, and is OUT as a gate;
    # silent bare-pid drops are likewise not a gate. The
    # safety gates below stand alone. 479 proven identity
    # is absolute: nothing here signals the unproven.
    my $fault617 = sub {
        my ( $h, $limit, $body, @args ) = @_;
        my $pre617 = <<'I617CHILDA';
            $SIG{XFSZ} = 'IGNORE';
            my @w617; $SIG{__WARN__} = sub { push @w617, $_[0] // '' };
            use Developer::Dashboard::Collector; use Developer::Dashboard::CollectorRunner;
            use Developer::Dashboard::Config; use Developer::Dashboard::FileRegistry;
            use Developer::Dashboard::GoRoutine; use Developer::Dashboard::PathRegistry;
            use Developer::Dashboard::RuntimeManager;
            my $h = shift @ARGV;
            my $paths = Developer::Dashboard::PathRegistry->new( home => $h, cwd => $h );
            my $f = Developer::Dashboard::FileRegistry->new( paths => $paths );
            my $config = Developer::Dashboard::Config->new( files => $f, paths => $paths );
            my $store = Developer::Dashboard::Collector->new( paths => $paths );
            my $runner = Developer::Dashboard::CollectorRunner->new( collectors => $store, files => $f, paths => $paths );
            my $m = Developer::Dashboard::RuntimeManager->new( app_builder => sub { die }, config => $config, files => $f, paths => $paths, runner => $runner );
            my $big = 'x' x 8000;
            my $ret;
            my $ok = eval {
I617CHILDA
        my $post617 = <<'I617CHILDB';
                ; 1 };
            my $err = $@ // ''; $err =~ s/\s+/ /g;
            print "I617RESULT ", $ok
              ? "OK ret=" . ( defined $ret ? $ret : 'undef' )
              : "DIED " . substr( $err, 0, 400 ), "\n";
            print "I617WARN $_" for @w617;
I617CHILDB
        my $code = $pre617 . $body . $post617;
        my $words = '';
        {
            local $ENV{PERL5LIB} = _child_perl5lib();
            open my $ph, '-|', '/bin/sh', '-c',
              ( $limit ? 'ulimit -f 4; ' : '' ) . 'exec "$@" 2>&1', 'sh',
              $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch",
              '-e', $code, $h, @args
              or die "i617 fault child: $!";
            local $/;
            $words = <$ph> // '';
            CORE::close $ph;
        }
        return $words;
    };
    # A qualified death: the write failure named, never any
    # die at all.
    my $died617 = sub {
        return $_[0] =~ /I617RESULT DIED .*(?:File too large|Unable to (?:write|publish|rename|close)|failed to (?:write|close|publish)|publish[^\n]*fail)/i
          ? 1 : 0;
    };
    # Structural enumeration (Nora re-attack, 20 Dec 2026):
    # every detached spawn-then-publish and publish-failure
    # road in this identity class, judged below road by
    # road, never one shape standing for the class.
    #  (1) POSIX background, (2) Windows background seam:
    #      spawn, anchor, pidfile and state. A faulted state
    #      must tear the SPAWN down by its captured anchor
    #      (spawn and listener are different pids here, so
    #      the listener, a bare pid or a wrong anchor each
    #      red); a faulted pidfile leaves either that
    #      teardown with no identity, or the complete record
    #      standing - never an unrecorded orphan; an anchor
    #      with no token signals nobody and names the
    #      incomplete cleanup (479 absolute). Unfaulted
    #      controls beside each.
    #  (3) Adopt: no spawn, so no teardown ever - the
    #      pre-existing listener stands unsignalled through
    #      a faulted state and a faulted pidfile.
    #  (4) Collector supervisor spawn: pidfile first, then
    #      state today. A real victim stands for the spawn
    #      and must END on a faulted state (no seam name is
    #      assumed); a faulted pidfile ends it or leaves its
    #      complete record. Existing-targets rewrite and
    #      the supervisor child heartbeat are their own
    #      cells: a pre-existing supervisor is never killed,
    #      and a faulted heartbeat supervises nothing.
    #  (5) Collector loop spawn: state, then pidfile today,
    #      same real-victim judgement; loop adopt never
    #      kills the pre-existing loop; the loop child
    #      heartbeat (the write before any worker, carrying
    #      every field the post-worker merge carries) faults
    #      before a worker can spawn, so no worker orphan
    #      road stands behind it under this fault.
    #  (6) Foreground and (7) the web helper child: self
    #      roads, no detached spawn to tear down. The
    #      judgement is that they never build or serve over
    #      a faulted identity record. The foreground pidfile
    #      eval after the complete running record is
    #      availability only, named here, not a safety gate:
    #      the record a stop proves from already stands.
    #  (8) Serve-workers starter: prepare record pinned
    #      above and below, before any helper exists.
    # Different seams, named precisely and not absorbed:
    # saved-ajax workers are direct open3 children streamed
    # and reaped by their own call, their record ruled
    # best-effort (343); the SSL backend identity is
    # in-memory beside its watchdog, no file publish; the
    # lifetime watcher publishes no identity. None is a
    # detached spawn left standing by a buffered file
    # publish, and none is claimed covered here.
    my $victim617 = sub {
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 180' ], {} );
        _register_own($pid);
        return $pid;
    };
    my $ended617 = sub {
        my $d = time() + 10;
        sleep 0.05 while time() < $d
          && !Developer::Dashboard::GoRoutine::process_exited( $_[0] );
        return Developer::Dashboard::GoRoutine::process_exited( $_[0] ) ? 1 : 0;
    };
    my $complete617 = sub {
        my ( $r, $pid, $kind, $id, $paths ) = @_;
        return ( ref $r eq 'HASH' && ( $r->{pid} // 0 ) == $pid
              && _token_exact( $r, $id )
              && ( $r->{kind} // '' ) eq $kind
              && ( $r->{runtime} // '' ) eq $paths->state_root
              && ( $r->{home} // '' ) eq $paths->home ) ? 1 : 0;
    };
    my $term_calls617 = sub {
        my @c;
        while ( $_[0] =~ /I617TERM pid=(\S+) anchor=(\S+) ticks=(\S+) started=(\S+)/g ) {
            push @c, { pid => $1, anchor => $2, ticks => $3, started => $4 };
        }
        return @c;
    };
    # Exactly one teardown, of the spawn itself, under the
    # anchor token captured for that generation: a wrong
    # pid, the listener, a bare or tokenless anchor, or a
    # second teardown of anybody each red.
    my $term_exact617 = sub {
        my ( $words, $spawn, $id ) = @_;
        my @c = $term_calls617->($words);
        return 0 if @c != 1 || $c[0]{pid} ne $spawn || $c[0]{anchor} ne $spawn;
        my $seen = 0;
        for my $pair ( [ ticks => 'startticks' ], [ started => 'starttime' ] ) {
            my $v = $c[0]{ $pair->[0] };
            next if $v eq '-';
            return 0 if !defined $id->{ $pair->[1] } || $v ne $id->{ $pair->[1] };
            $seen++;
        }
        return $seen ? 1 : 0;
    };
    my $term_stub617 = q{
        *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
            my $a = ref $_[2] eq 'HASH' ? $_[2] : {};
            warn "I617TERM pid=" . ( $_[1] // '-' )
              . " anchor=" . ( $a->{pid} // '-' )
              . " ticks=" . ( $a->{ticks} // '-' )
              . " started=" . ( $a->{started} // '-' ) . "\n";
            return 0 };
    };
    # Discovery and gate stubs for the two background
    # roads: spawn, listeners and the gate are staged, the
    # terminate road records every call it is handed (the
    # real anchor stands), and everything from the accepted
    # listener to the files on disk is the real code.
    my $bg_base617 = q{
        my $pid = $ARGV[0] + 0; my $port = $ARGV[1] + 0;
        my $spawn617 = $ARGV[2] + 0;
        my $host617 = $ARGV[3] ? $big : '127.0.0.1';
        no warnings 'redefine';
        *Developer::Dashboard::RuntimeManager::_refuse_start_over_standing_record = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_own_starting_record_stands = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_runtime_stability_polls = sub { 2 };
        *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 0.05 };
        *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { ($pid) };
        *Developer::Dashboard::RuntimeManager::_port_listeners_contending = sub { my ( $s, $p, $hh, @x ) = @_; @x };
        *Developer::Dashboard::RuntimeManager::_foreign_listener_pids = sub { () };
        *Developer::Dashboard::RuntimeManager::_configured_websocket_port = sub { undef };
        *Developer::Dashboard::RuntimeManager::_identity_gate_generations = sub { ( { $pid => 1 }, { $pid => undef } ) };
        *Developer::Dashboard::RuntimeManager::_listeners_on_judged_host = sub { my ( $s, $p, $hh, @x ) = @_; @x };
        *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_preferred_listener_pid = sub { $pid };
        *Developer::Dashboard::RuntimeManager::_approved_record_identity_fields = sub {
            my $s = shift; my %i = $s->_record_identity_fields( $pid, 'serve' ); return \%i };
    };
    my $bg_stubs = $bg_base617 . $term_stub617;
    {
        # 194 control, same large host unfaulted: the road
        # itself works, so the faulted red is the failure,
        # never the payload.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my $words = $fault617->( $h, 0,
            q{$ret = $m->prepare_serve_workers_start( host => $big, port => $ARGV[0], workers => 1 )},
            _free_port() );
        my $state = $m->web_state || {};
        ok( $words =~ /I617RESULT OK/ && length( $state->{host} // '' ) == 8000
              && ( $state->{status} // '' ) eq 'starting'
              && _slurp617( $f->resolve_file('web_pid') ) eq ( $state->{pid} // 0 ) . "\n",
            '617 CR2 control: the same large host unfaulted publishes the whole record and its pidfile' )
          or diag "words=$words";
    }
    {
        # 194 corrected: no truncated record JUDGED on disk
        # (!-e, never a decoder returning undef), no
        # pidfile, the death qualified.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my $words = $fault617->( $h, 1,
            q{$ret = $m->prepare_serve_workers_start( host => $big, port => $ARGV[0], workers => 1 )},
            _free_port() );
        ok( $died617->($words) && !-e $f->web_state
              && !-e $f->resolve_file('web_pid'),
            '617 CR2 major: a buffered state publish failure fails closed qualified, no truncated record on disk, no pidfile' )
          or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
    }
    {
        # Starting record, the eval-swallow road: foreground
        # and the web child both ride it. A valid starter
        # stands; the faulted replacement must die qualified
        # and leave it exact, never serve over a truncation.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths, $f ) = _manager($h);
        my $starter = _sleeper();
        my %id = $m->_record_identity_fields( $starter, 'serve' );
        my $port = _free_port();
        _write_raw( $f->web_state, { pid => $starter, port => $port + 0,
            status => 'starting', host => '127.0.0.1', %id } );
        my $before = _slurp617( $f->web_state );
        my $words = $fault617->( $h, 1,
            q{$ret = $m->_write_web_starting_record( $big, $ARGV[0], 1, 0, 'running' )},
            $port );
        ok( $died617->($words) && _slurp617( $f->web_state ) eq $before,
            '617 CR2 class: a faulted starting record is never eval-swallowed, the starter stands exact' )
          or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
    }
    {
        # Roads (1) and (2), the two background starts, one
        # judgement set each: unfaulted control, faulted
        # state with the spawn teardown required exact,
        # faulted pidfile, and the tokenless anchor that
        # must signal nobody. Spawn and listener are
        # different living pids in every cell.
        my @roads617 = (
            [ 'POSIX background', q{
                *Developer::Dashboard::RuntimeManager::_background_web_command = sub { ( $^X, '-e', '1' ) };
                *Developer::Dashboard::GoRoutine::spawn = sub { $spawn617 };
                $ret = $m->_start_web_background( host => $host617, port => $port, workers => 1 );
              } ],
            [ 'Windows background seam', q{
                *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { ( $^X, '-e', '1' ) };
                *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { $spawn617 };
                $ret = $m->_start_web_windows_background( host => $host617, port => $port, workers => 1 );
              } ],
        );
        for my $road (@roads617) {
            my ( $name, $body ) = @$road;
            {
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, $paths, $f ) = _manager($h);
                my $listener = _sleeper();
                my $spawn = $victim617->();
                my %id = $m->_record_identity_fields( $listener, 'serve' );
                my $words = $fault617->( $h, 0, $bg_stubs . $body,
                    $listener, _free_port(), $spawn, 1 );
                ok( $spawn != $listener
                      && $words =~ /I617RESULT OK ret=$listener\b/
                      && $complete617->( _read617( sub { $m->web_state } ),
                        $listener, 'serve', \%id, $paths )
                      && _slurp617( $f->resolve_file('web_pid') ) eq "$listener\n"
                      && !$term_calls617->($words),
                    "617 teardown control: $name unfaulted publishes the complete listener record and pidfile, tears nobody down" )
                  or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
            }
            {
                # The blocking fault: a seam-only dying fix
                # greens no longer. The spawn teardown is
                # required, of the spawn, under its anchor.
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, undef, $f ) = _manager($h);
                my $listener = _sleeper();
                my $spawn = $victim617->();
                my %id = $m->_record_identity_fields( $spawn, 'serve' );
                my $words = $fault617->( $h, 1, $bg_stubs . $body,
                    $listener, _free_port(), $spawn, 1 );
                ok( $spawn != $listener && %id && $died617->($words)
                      && !-e $f->web_state && !-e $f->resolve_file('web_pid')
                      && $term_exact617->( $words, $spawn, \%id )
                      && kill( 0, $listener ),
                    "617 teardown: $name faulted state publish dies qualified, tears the spawn down by its captured anchor exact, no bare pidfile, no truncated record, listener never the target" )
                  or diag "spawn=$spawn listener=$listener words=$words pidfile="
                    . _slurp617( $f->resolve_file('web_pid') )
                    . " state=" . substr( _slurp617( $f->web_state ), 0, 200 );
            }
            {
                # The other write: the pidfile path is a
                # directory. Either the spawn is torn down
                # exact with no identity standing, or the
                # complete record stands and nobody was torn
                # down. An unrecorded orphan is the one
                # outcome refused, whichever order the fix
                # publishes in.
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, $paths, $f ) = _manager($h);
                my $listener = _sleeper();
                my $spawn = $victim617->();
                my %sid = $m->_record_identity_fields( $spawn, 'serve' );
                my %lid = $m->_record_identity_fields( $listener, 'serve' );
                make_path( $f->resolve_file('web_pid') );
                my $words = $fault617->( $h, 0, $bg_stubs . $body,
                    $listener, _free_port(), $spawn, 0 );
                my $recorded = $complete617->( _read617( sub { $m->web_state } ),
                    $listener, 'serve', \%lid, $paths );
                ok( $died617->($words) && !-f $f->resolve_file('web_pid')
                      && ( ( $term_exact617->( $words, $spawn, \%sid )
                            && !-e $f->web_state )
                        || ( $recorded && !$term_calls617->($words) ) )
                      && kill( 0, $listener ),
                    "617 teardown: $name faulted pidfile dies qualified and leaves no unrecorded orphan - spawn torn down exact with no identity, or the complete record standing" )
                  or diag "spawn=$spawn listener=$listener words=$words state="
                    . _slurp617( $f->web_state );
            }
            {
                # 479 absolute: the anchor captured no token,
                # so the real teardown signals nobody, however
                # the publish failed, and the incomplete
                # cleanup is named, never silent. The spawn
                # here is a signal-recording stranger; the
                # final signal cell judges it too.
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, undef, $f ) = _manager($h);
                my $listener = _sleeper();
                my $spawn = _sleeper();
                my $words = $fault617->( $h, 1, $bg_base617 . q{
                    *Developer::Dashboard::RuntimeManager::_spawn_anchor =
                      sub { { pid => $_[1] } };
                  } . $body, $listener, _free_port(), $spawn, 1 );
                ok( $died617->($words) && !-e $f->web_state
                      && !-e $f->resolve_file('web_pid')
                      && $words =~ /(?:cleanup incomplete|unproven|never signalled|could not be proven|no readable start token|token was never captured)/i
                      && kill( 0, $spawn ) && kill( 0, $listener ),
                    "617 teardown: $name faulted publish under a tokenless anchor signals nobody unproven and names the incomplete cleanup" )
                  or diag "spawn=$spawn listener=$listener words=$words";
            }
        }
    }
    {
        # Road (3), adopt. No spawn stands behind it, so a
        # teardown of anybody, on any fault, reds.
        my $adopt617 = $term_stub617 . q{
            $ret = $m->_adopt_web_listener_pid(
                listener_pid => $ARGV[0] + 0,
                state => { pid => 1, host => '127.0.0.1',
                    port => $ARGV[1] + 0,
                    ( $ARGV[2] ? ( note617 => $big ) : () ) } );
          };
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, undef, $f ) = _manager($h);
            my $listener = _sleeper();
            my $words = $fault617->( $h, 1, $adopt617, $listener, _free_port(), 1 );
            ok( ( $died617->($words) || $words =~ /I617RESULT OK ret=undef/ )
                  && !-e $f->web_state && !-e $f->resolve_file('web_pid')
                  && !$term_calls617->($words) && kill( 0, $listener ),
                '617 teardown: a faulted adopt never reports adopted, no bare pidfile, no truncated record, and never terminates the pre-existing listener' )
              or diag "words=$words pidfile=" . _slurp617( $f->resolve_file('web_pid') )
                . " state=" . substr( _slurp617( $f->web_state ), 0, 200 );
        }
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $listener = _sleeper();
            my %id = $m->_record_identity_fields( $listener, 'serve' );
            make_path( $f->resolve_file('web_pid') );
            my $words = $fault617->( $h, 0, $adopt617, $listener, _free_port(), 0 );
            ok( !$term_calls617->($words) && kill( 0, $listener )
                  && !-f $f->resolve_file('web_pid')
                  && ( ( ( $died617->($words)
                          || $words =~ /I617RESULT OK ret=undef/ )
                        && !-e $f->web_state )
                    || $complete617->( _read617( sub { $m->web_state } ),
                        $listener, 'serve', \%id, $paths ) ),
                '617 teardown: an adopt faulted at the pidfile leaves the pre-existing listener unsignalled, with no identity or the complete record, never a truncation' )
              or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
        }
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $listener = _sleeper();
            my %id = $m->_record_identity_fields( $listener, 'serve' );
            my $words = $fault617->( $h, 0, $adopt617, $listener, _free_port(), 0 );
            ok( $words =~ /I617RESULT OK ret=$listener\b/
                  && $complete617->( _read617( sub { $m->web_state } ),
                    $listener, 'serve', \%id, $paths )
                  && _slurp617( $f->resolve_file('web_pid') ) eq "$listener\n"
                  && !$term_calls617->($words) && kill( 0, $listener ),
                '617 teardown control: adopt unfaulted publishes the complete listener record and pidfile, tears nobody down' )
              or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
        }
    }
    {
        # FileRegistry itself, over a PRIOR pidfile (Nora,
        # named): the direct open truncates first today, so
        # the judgement is the prior exact or nothing, never
        # a truncated file standing as if written.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        _write_raw( $f->resolve_file('web_pid'), "617617\n" );
        my $words = $fault617->( $h, 1, q{$ret = $f->write( 'web_pid', $big )} );
        ok( $died617->($words)
              && ( !-e $f->resolve_file('web_pid')
                || _slurp617( $f->resolve_file('web_pid') ) eq "617617\n" ),
            '617 CR2 class: a faulted FileRegistry pidfile write dies qualified, the prior pidfile exact or nothing, never truncated standing' )
          or diag "words=$words pidfile bytes=" . length _slurp617( $f->resolve_file('web_pid') );
    }
    {
        # Supervisor state writer: prior record exact.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        $m->_write_collector_supervisor_state( { pid => $$, status => 'running' } );
        my $file = $m->_collector_supervisor_statefile;
        my $before = _slurp617($file);
        my $words = $fault617->( $h, 1,
            q{$ret = $m->_write_collector_supervisor_state( { pid => $$, status => 'running', note617 => $big } )} );
        ok( $before ne '' && $died617->($words) && _slurp617($file) eq $before,
            '617 CR2 class: a faulted supervisor state dies qualified, the prior record stands exact' )
          or diag "words=$words state=" . substr( _slurp617($file), 0, 200 );
    }
    {
        # Road (4), the supervisor spawn whole. The spawn is
        # a real victim, so the teardown is judged by the
        # process ending, whatever seam the fix names.
        my $sup_spawn617 = q{
            no warnings 'redefine';
            *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { 0 };
            *Developer::Dashboard::RuntimeManager::_background_collector_supervisor_command =
              sub { ( $^X, '-e', '1' ) };
            *Developer::Dashboard::GoRoutine::spawn = sub { $ARGV[0] + 0 };
            $ret = $m->_start_collector_supervisor;
          };
        my $sup_home617 = sub {
            my ($big_note) = @_;
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            $m->_write_collector_supervisor_state( { status => 'starting',
                watched_names => ['i617.sup'],
                ( $big_note ? ( note617 => 'x' x 8000 ) : () ) } );
            return ( $h, $m, $paths, $f );
        };
        {
            my ( $h, $m, $paths ) = $sup_home617->(1);
            my $before = _slurp617( $m->_collector_supervisor_statefile );
            my $victim = $victim617->();
            my $words = $fault617->( $h, 1, $sup_spawn617, $victim );
            ok( $died617->($words) && $ended617->($victim)
                  && !-e $m->_collector_supervisor_pidfile
                  && ( !-e $m->_collector_supervisor_statefile
                    || _slurp617( $m->_collector_supervisor_statefile ) eq $before ),
                '617 teardown: a supervisor spawn faulted at its state dies qualified, the spawned supervisor ends, no bare pidfile, the prior record exact or nothing' )
              or diag "victim=$victim words=$words pidfile="
                . _slurp617( $m->_collector_supervisor_pidfile );
        }
        {
            my ( $h, $m, $paths ) = $sup_home617->(0);
            my $before = _slurp617( $m->_collector_supervisor_statefile );
            my $victim = $victim617->();
            my %id = $m->_record_identity_fields( $victim, 'collector-supervisor' );
            make_path( $m->_collector_supervisor_pidfile );
            my $words = $fault617->( $h, 0, $sup_spawn617, $victim );
            my $recorded = $complete617->(
                _read617( sub { $m->_collector_supervisor_state } ),
                $victim, 'collector-supervisor', \%id, $paths );
            ok( $died617->($words) && !-f $m->_collector_supervisor_pidfile
                  && ( ( $ended617->($victim)
                        && ( !-e $m->_collector_supervisor_statefile
                          || _slurp617( $m->_collector_supervisor_statefile ) eq $before ) )
                    || ( $recorded && kill( 0, $victim ) ) ),
                '617 teardown: a supervisor spawn faulted at its pidfile dies qualified and leaves no unrecorded supervisor - ended with the prior record, or complete and standing' )
              or diag "victim=$victim words=$words state="
                . _slurp617( $m->_collector_supervisor_statefile );
        }
        {
            my ( $h, $m, $paths ) = $sup_home617->(0);
            my $victim = $victim617->();
            my %id = $m->_record_identity_fields( $victim, 'collector-supervisor' );
            my $words = $fault617->( $h, 0, $sup_spawn617, $victim );
            ok( $words =~ /I617RESULT OK ret=$victim\b/ && kill( 0, $victim )
                  && $complete617->( _read617( sub { $m->_collector_supervisor_state } ),
                    $victim, 'collector-supervisor', \%id, $paths )
                  && _slurp617( $m->_collector_supervisor_pidfile ) eq "$victim\n",
                '617 teardown control: a supervisor spawn unfaulted stands with its complete record and pidfile' )
              or diag "victim=$victim words=$words pidfile="
                . _slurp617( $m->_collector_supervisor_pidfile )
                . " state=" . _slurp617( $m->_collector_supervisor_statefile );
        }
        {
            # Existing targets rewrite: a running supervisor
            # this call never spawned.
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $standing = _sleeper();
            my %id = $m->_record_identity_fields( $standing, 'collector-supervisor' );
            $m->_write_collector_supervisor_state( { pid => $standing,
                status => 'running', watched_names => ['i617.sup'], %id } );
            my $before = _slurp617( $m->_collector_supervisor_statefile );
            my $words = $fault617->( $h, 1, q{
                no warnings 'redefine';
                *Developer::Dashboard::RuntimeManager::_collector_supervisor_running =
                  sub { $ARGV[0] + 0 };
                *Developer::Dashboard::RuntimeManager::_record_proves_pid = sub { 1 };
                *Developer::Dashboard::RuntimeManager::_collector_supervisor_process_title =
                  sub { $big };
                $ret = $m->_set_collector_supervisor_targets( ['i617.sup'] );
              }, $standing );
            ok( $died617->($words) && kill( 0, $standing )
                  && _slurp617( $m->_collector_supervisor_statefile ) eq $before,
                '617 teardown: a faulted supervisor targets rewrite dies qualified, the pre-existing supervisor unsignalled and its record exact' )
              or diag "words=$words";
        }
        {
            # The supervisor child heartbeat: the state it
            # writes each cycle, before it supervises anybody.
            my ( $h, $m ) = $sup_home617->(1);
            my $before = _slurp617( $m->_collector_supervisor_statefile );
            my $words = $fault617->( $h, 1, q{
                no warnings 'redefine';
                *Developer::Dashboard::RuntimeManager::_check_collector_supervisor_parent = sub { 1 };
                *Developer::Dashboard::RuntimeManager::_check_collector_supervisor_lifetime_owner = sub { 1 };
                *Developer::Dashboard::RuntimeManager::_supervise_collectors_once =
                  sub { warn "I617SUPERVISED\n"; 1 };
                *Developer::Dashboard::RuntimeManager::_collector_supervisor_poll_interval =
                  sub { die "I617STOP\n" };
                $ret = $m->_run_collector_supervisor_child( daemonize => 0, redirect => 0 );
              } );
            ok( $died617->($words) && $words !~ /I617SUPERVISED/
                  && _slurp617( $m->_collector_supervisor_statefile ) eq $before,
                '617 teardown: a faulted supervisor heartbeat dies qualified before supervising anybody, the prior record exact' )
              or diag "words=$words";
        }
    }
    {
        # Loop state, CollectorRunner's own writer.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f, undef, $runner ) = _manager($h);
        $runner->_write_loop_state( 'i617.fault', { pid => $$, status => 'running' } );
        my $file = $runner->_statefile('i617.fault');
        my $before = _slurp617($file);
        my $words = $fault617->( $h, 1,
            q{$ret = $runner->_write_loop_state( 'i617.fault', { pid => $$, status => 'running', note617 => $big } )} );
        ok( $before ne '' && $died617->($words) && _slurp617($file) eq $before,
            '617 CR2 class: a faulted loop state dies qualified, the prior record stands exact' )
          or diag "words=$words state=" . substr( _slurp617($file), 0, 200 );
    }
    {
        # Road (5), the loop spawn whole, real victim again:
        # one detached spawn road on every platform
        # (_start_windows_loop_process in name, the native
        # spawn in fact), so no POSIX twin stands behind it.
        my $loop_spawn617 = q{
            no warnings 'redefine';
            *Developer::Dashboard::Collector::write_job = sub { 1 };
            *Developer::Dashboard::CollectorRunner::_windows_background_loop_command =
              sub { ( $^X, '-e', '1' ) };
            *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command =
              sub { $ARGV[0] + 0 };
            $ret = $runner->_start_windows_loop_process(
                job => { name => 'i617.spawn', command => 'true' },
                name => 'i617.spawn',
                title => $ARGV[1] ? $big : 'd2 collector loop: i617.spawn',
                interval => 30, configured_interval => 30,
                schedule_mode => 'interval' );
          };
        my $loop_home617 = sub {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f, undef, $runner ) = _manager($h);
            make_path( $paths->collectors_root );
            make_path( $paths->collector_dir('i617.spawn') );
            return ( $h, $paths, $runner );
        };
        {
            my ( $h, $paths, $runner ) = $loop_home617->();
            my $victim = $victim617->();
            my $words = $fault617->( $h, 1, $loop_spawn617, $victim, 1 );
            ok( $died617->($words) && $ended617->($victim)
                  && !-e $runner->_statefile('i617.spawn')
                  && !-e $runner->_pidfile('i617.spawn'),
                '617 teardown: a loop spawn faulted at its state dies qualified, the spawned loop ends, no truncated record, no bare pidfile' )
              or diag "victim=$victim words=$words state="
                . _slurp617( $runner->_statefile('i617.spawn') );
        }
        {
            my ( $h, $paths, $runner ) = $loop_home617->();
            my $victim = $victim617->();
            my %id = $runner->_loop_identity_fields($victim);
            make_path( $runner->_pidfile('i617.spawn') );
            my $words = $fault617->( $h, 0, $loop_spawn617, $victim, 0 );
            my $recorded = $complete617->(
                _read617( sub { $runner->loop_state('i617.spawn') } ),
                $victim, 'collector', \%id, $paths );
            ok( $died617->($words) && !-f $runner->_pidfile('i617.spawn')
                  && ( ( $ended617->($victim)
                        && !-e $runner->_statefile('i617.spawn') )
                    || ( $recorded && kill( 0, $victim ) ) ),
                '617 teardown: a loop spawn faulted at its pidfile dies qualified and leaves no unrecorded loop - ended with no identity, or complete and standing' )
              or diag "victim=$victim words=$words state="
                . substr( _slurp617( $runner->_statefile('i617.spawn') ), 0, 200 );
        }
        {
            my ( $h, $paths, $runner ) = $loop_home617->();
            my $victim = $victim617->();
            my %id = $runner->_loop_identity_fields($victim);
            my $words = $fault617->( $h, 0, $loop_spawn617, $victim, 0 );
            ok( $words =~ /I617RESULT OK ret=$victim\b/ && kill( 0, $victim )
                  && $complete617->( _read617( sub { $runner->loop_state('i617.spawn') } ),
                    $victim, 'collector', \%id, $paths )
                  && _slurp617( $runner->_pidfile('i617.spawn') ) eq $victim,
                '617 teardown control: a loop spawn unfaulted stands with its complete record and pidfile' )
              or diag "victim=$victim words=$words";
        }
        {
            # Loop adopt: a loop this call never spawned.
            my ( $h, $paths, $runner ) = $loop_home617->();
            my $standing = _sleeper();
            _write_raw( $runner->_pidfile('i617.spawn'), $standing );
            my $words = $fault617->( $h, 1, q{
                no warnings 'redefine';
                *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { 1 };
                $ret = $runner->_adopt_existing_loop_if_running(
                    pidfile => $runner->_pidfile('i617.spawn'),
                    name => 'i617.spawn', title => $big,
                    interval => 30, schedule_mode => 'interval' );
              } );
            ok( $died617->($words) && kill( 0, $standing )
                  && !-e $runner->_statefile('i617.spawn')
                  && _slurp617( $runner->_pidfile('i617.spawn') ) eq $standing,
                '617 teardown: a faulted loop adopt dies qualified, the pre-existing loop unsignalled, its pidfile exact, no truncated record' )
              or diag "words=$words";
        }
        {
            # The loop child heartbeat, carrying the job
            # command, is the write before any worker: faulted,
            # no worker may spawn behind it.
            my ( $h, $paths, $runner ) = $loop_home617->();
            my $words = $fault617->( $h, 1, q{
                no warnings 'redefine';
                *Developer::Dashboard::CollectorRunner::_start_loop_worker =
                  sub { warn "I617WORKER\n"; return undef };
                $ret = $runner->_run_loop_child(
                    job => { name => 'i617.spawn', command => $big, interval => 30 },
                    name => 'i617.spawn', title => 'd2 collector loop: i617.spawn',
                    interval => 30, schedule_mode => 'interval',
                    daemonize => 0, single_tick => 1 );
              } );
            ok( $died617->($words) && $words !~ /I617WORKER/
                  && !-e $runner->_statefile('i617.spawn'),
                '617 teardown: a faulted loop heartbeat dies qualified before any worker spawns, no truncated record' )
              or diag "words=$words";
        }
    }
    {
        # Roads (6) and (7), the self roads. Server and
        # companion are staged, the records and their order
        # against building and serving are the real code.
        my $fg617 = q{
            no warnings 'redefine';
            *Developer::Dashboard::RuntimeManager::_refuse_start_over_standing_record = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_start_websocket_companion = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_stop_companion_before_web_end = sub { 1 };
            *I617Server::run = sub { warn "I617RAN\n"; 617 };
            $m->{app_builder} = sub { warn "I617BUILT\n"; bless {}, 'I617Server' };
            $ret = $m->start_web( host => $ARGV[1] ? $big : '127.0.0.1',
                port => $ARGV[0], workers => 1, foreground => 1 );
          };
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, undef, $f ) = _manager($h);
            my $words = $fault617->( $h, 1, $fg617, _free_port(), 1 );
            ok( $died617->($words) && $words !~ /I617(?:BUILT|RAN)/
                  && !-e $f->web_state && !-e $f->resolve_file('web_pid'),
                '617 teardown: a foreground serve faulted at its running record dies qualified before building or serving, no truncated record, no pidfile' )
              or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
        }
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, undef, $f ) = _manager($h);
            my $words = $fault617->( $h, 0, $fg617, _free_port(), 0 );
            ok( $words =~ /I617RESULT OK ret=617\b/ && $words =~ /I617RAN/,
                '617 teardown control: a foreground serve unfaulted builds and runs' )
              or diag "words=$words";
        }
        my $helper617 = q{
            no warnings 'redefine';
            *Developer::Dashboard::RuntimeManager::_stop_companion_before_web_end = sub { 1 };
            *I617Server::start_daemon = sub { bless {}, 'I617Daemon' };
            *I617Server::serve_daemon = sub { warn "I617SERVED\n"; 1 };
            *I617Daemon::sockhost = sub { $ARGV[1] ? $big : '127.0.0.1' };
            *I617Daemon::sockport = sub { $ARGV[0] + 0 };
            $m->{app_builder} = sub { bless {}, 'I617Server' };
            open my $w617, '>', File::Spec->devnull or die $!;
            $ret = $m->_run_web_child( $w617, '127.0.0.1', $ARGV[0],
                detach => 0, redirect => 0, workers => 1 );
          };
        {
            # The starting record stands small; the bound
            # host faults the running record after the bind.
            # Serving over it is the fault.
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, undef, $f ) = _manager($h);
            my $words = $fault617->( $h, 1, $helper617, _free_port(), 1 );
            my $state = _read617( sub { $m->web_state } );
            ok( $died617->($words) && $words !~ /I617SERVED/
                  && ( !-e $f->web_state
                    || ( ( $state->{status} // '' ) eq 'starting'
                      && ( $state->{pid} // 0 ) > 0
                      && ( $state->{startticks} || $state->{starttime} ) ) ),
                '617 teardown: a web helper faulted at its running record dies qualified and never serves, the complete starting record or nothing standing' )
              or diag "words=$words state=" . substr( _slurp617( $f->web_state ), 0, 200 );
        }
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, undef, $f ) = _manager($h);
            my $words = $fault617->( $h, 0, $helper617, _free_port(), 0 );
            ok( $words =~ /I617RESULT OK ret=0\b/ && $words =~ /I617SERVED/,
                '617 teardown control: a web helper unfaulted publishes and serves' )
              or diag "words=$words";
        }
    }
    {
        # Unproven-family persist, eval-swallowed today: the
        # record the stop retains is large, so the persist
        # write faults. It must never truncate the retained
        # record and never fail silent - the failure named
        # in words, the helper standing unsignalled.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $starter, $helper, $port ) = _seam_starter617( $h, 1 );
        my %id = $m->_record_identity_fields( $starter, 'serve' );
        _write_raw( $f->web_pid, "$starter\n" );
        _write_raw( $f->web_state, { pid => $starter, port => $port + 0,
            status => 'starting', host => '127.0.0.1',
            note617 => 'x' x 8000, %id } );
        my $before = _slurp617( $f->web_state );
        my $words = $fault617->( $h, 1, q{
            my $helper = shift @ARGV;
            my $real_gate = \&Developer::Dashboard::RuntimeManager::_identity_gate;
            {
                no warnings 'redefine';
                local *Developer::Dashboard::RuntimeManager::_identity_gate = sub {
                    my $verdict = $real_gate->(@_);
                    my %proven = %{$verdict || {}};
                    delete $proven{$helper};
                    return Developer::Dashboard::RuntimeManager::_mint_identity_verdict(\%proven);
                };
                $ret = $m->stop_web;
            }
        }, $helper );
        ok( kill( 0, $helper ) && _slurp617( $f->web_state ) eq $before
              && $words =~ /(?:unproven[^\n]*(?:persist|write)[^\n]*(?:fail|unable)|(?:fail|unable)[^\n]*unproven)/i,
            '617 CR2 class: a faulted unproven persist is named, never silent, the retained record exact, helper unsignalled' )
          or diag "words=$words state bytes=" . length _slurp617( $f->web_state );
    }
    {
        # 195, whole: an unreadable helper token against a
        # valid starter, 'starting' and the real foreground
        # 'running' twin, the readable control, and dead and
        # foreign starters judged. Never a pid-less or
        # tokenless replacement in any cell.
        my $unreadable = sub {
            my ( $m, $port, $status ) = @_;
            my $real = \&Developer::Dashboard::RuntimeManager::_record_identity_fields;
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_record_identity_fields = sub {
                my %r = $real->(@_); delete @r{qw(startticks starttime)}; return %r;
            };
            return _captured617( sub {
                $m->_write_web_starting_record( '127.0.0.1', $port, 1, 0, $status ) } );
        };
        for my $status (qw(starting running)) {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $starter = _sleeper();
            my %id = $m->_record_identity_fields( $starter, 'serve' );
            my $port = _free_port();
            _write_raw( $f->web_state, { pid => $starter, port => $port + 0,
                status => 'starting', host => '127.0.0.1', %id } );
            my $before = _slurp617( $f->web_state );
            $unreadable->( $m, $port, $status );
            ok( _slurp617( $f->web_state ) eq $before
                  && _complete617_local( $m->web_state, $starter, $paths, \%id ),
                "617 CR2 major: an unreadable helper token ($status) retains the valid starter record exact, never a pid-less replacement" )
              or diag 'state=' . _slurp617( $f->web_state );
        }
        {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $starter = _sleeper();
            my %id = $m->_record_identity_fields( $starter, 'serve' );
            my $port = _free_port();
            _write_raw( $f->web_state, { pid => $starter, port => $port + 0,
                status => 'starting', host => '127.0.0.1', %id } );
            my %own = $m->_record_identity_fields( $$, 'serve' );
            $m->_write_web_starting_record( '127.0.0.1', $port, 1, 0, 'running' );
            ok( _complete617_local( $m->web_state, $$, $paths, \%own )
                  && ( $m->web_state->{status} // '' ) eq 'running',
                '617 CR2 control: a readable helper token does replace the starter, complete exact running' )
              or diag 'state=' . _slurp617( $f->web_state );
        }
        {
            # Dead starter: retention exact or no record,
            # never a pid-less running claim.
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $dead = Developer::Dashboard::GoRoutine::spawn(
                [ $^X, '-e', 'sleep 30' ], {} );
            _register_own($dead);
            my %id = $m->_record_identity_fields( $dead, 'serve' );
            _kill_own_tree($dead);
            my $d = time() + 10;
            sleep 0.05 while time() < $d
              && !Developer::Dashboard::GoRoutine::process_exited($dead);
            my $port = _free_port();
            _write_raw( $f->web_state, { pid => $dead, port => $port + 0,
                status => 'starting', host => '127.0.0.1', %id } );
            my $before = _slurp617( $f->web_state );
            $unreadable->( $m, $port, 'running' );
            ok( Developer::Dashboard::GoRoutine::process_exited($dead)
                  && ( !-e $f->web_state || _slurp617( $f->web_state ) eq $before ),
                '617 CR2: a dead starter under an unreadable helper stands exact or not at all, never a pid-less replacement' )
              or diag 'state=' . _slurp617( $f->web_state );
        }
        {
            # Foreign starter, another runtime's scope: the
            # same judgement, and the foreign holder is never
            # signalled (the final signal cell judges it).
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $starter = _sleeper();
            my %id = $m->_record_identity_fields( $starter, 'serve' );
            @id{qw(runtime home)} = ( '/foreign617/runtime', '/foreign617' );
            my $port = _free_port();
            _write_raw( $f->web_state, { pid => $starter, port => $port + 0,
                status => 'starting', host => '127.0.0.1', %id } );
            my $before = _slurp617( $f->web_state );
            $unreadable->( $m, $port, 'running' );
            ok( kill( 0, $starter )
                  && ( !-e $f->web_state || _slurp617( $f->web_state ) eq $before ),
                '617 CR2: a foreign starter under an unreadable helper stands exact or not at all, never a pid-less replacement' )
              or diag 'state=' . _slurp617( $f->web_state );
        }
    }
    {
        # Claim token captured at judgement only: a member with
        # no judged token must receive no persisted claim from
        # a fresh read (the pid may by then be a replacement).
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $starter, $helper, $port ) = _seam_starter617( $h, 1 );
        my %id = $m->_record_identity_fields( $starter, 'serve' );
        _write_raw( $f->web_pid, "$starter\n" );
        _write_raw( $f->web_state, { pid => $starter, port => $port+0,
            status => 'starting', host => '127.0.0.1', %id } );
        # Truly unjudged: the listing carries the helper
        # with no token at all and every snapshot read
        # gives nothing, while a fresh no-listing token
        # read would give one. Only that fresh read can
        # mint a claim here.
        my %hid = $m->_record_identity_fields( $helper, 'serve' );
        my $real = \&Developer::Dashboard::RuntimeManager::_identity_snapshot;
        my $real_rows = \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
        my $real_token = \&Developer::Dashboard::RuntimeManager::_identity_token;
        my ( $ok, $err, $warn );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
                my $r = $real->(@_); delete $r->{$helper} if ref $r eq 'HASH'; return $r;
            };
            local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
                my $rows = $real_rows->(@_);
                if ( ref $rows eq 'ARRAY' ) {
                    delete @{$_}{qw(ticks started)}
                      for grep { ( $_->{pid} // 0 ) == $helper } @$rows;
                }
                return $rows;
            };
            local *Developer::Dashboard::RuntimeManager::_identity_token = sub {
                return { ticks => $hid{startticks} // $hid{starttime} }
                  if ( $_[1] // 0 ) == $helper && !defined $_[2];
                return $real_token->(@_);
            };
            ( $ok, $err, $warn ) = _with_unproven_gate617( [$helper], sub {
                _captured617( sub { $m->stop_web } );
            } );
        }
        my $state = $m->web_state || {};
        my @claims = @{ ref $state->{unproven_family} eq 'ARRAY' ? $state->{unproven_family} : [] };
        ok( kill( 0, $helper ) && "$err$warn" =~ /\b$helper\b/,
            '617 CR2 premise: the token-unjudged helper stands named' )
          or diag "err=$err warn=$warn";
        ok( !( grep {
                ( $_->{pid} // 0 ) == $helper
                  && ( defined $_->{startticks} || defined $_->{starttime} )
            } @claims ),
            '617 CR2: an unjudged member receives no token claim from a fresh identity read' )
          or diag 'state=' . _slurp617( $f->web_state );
        ok( ( grep {
                ( $_->{pid} // 0 ) == $helper && $_->{unproven}
                  && !defined $_->{startticks} && !defined $_->{starttime}
            } @claims ),
            '617 CR2: the census-only tokenless family member is persisted as naming-only' )
          or diag 'state=' . _slurp617( $f->web_state );
    }
    {
        # 197 residual: an incomparable judged token. The
        # census judged ticks no fresh epoch can compare
        # with; the persisted
        # claim may carry that snapshot token only, or no
        # claim at all - never the fresh real token, which
        # may name a replacement. Dropping persistence
        # whole still reds the unproven-family cells above.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, undef, $f ) = _manager($h);
        my ( $starter, $helper, $port ) = _seam_starter617( $h, 1 );
        my %id = $m->_record_identity_fields( $starter, 'serve' );
        _write_raw( $f->web_pid, "$starter\n" );
        _write_raw( $f->web_state, { pid => $starter, port => $port+0,
            status => 'starting', host => '127.0.0.1', %id } );
        # The census judged the helper ticks; by cleanup
        # the snapshot read gives nothing (generation
        # unknown, standing) and a fresh token read gives
        # only an epoch, incomparable with the judged
        # ticks. That fresh epoch may name a replacement.
        my %hid = $m->_record_identity_fields( $helper, 'serve' );
        my $judged = $hid{startticks} // $hid{starttime} // '';
        my $fresh = '9999999999';
        my $real = \&Developer::Dashboard::RuntimeManager::_identity_snapshot;
        my $real_token = \&Developer::Dashboard::RuntimeManager::_identity_token;
        my ( $ok, $err, $warn );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
                my $r = $real->(@_); delete $r->{$helper} if ref $r eq 'HASH'; return $r;
            };
            local *Developer::Dashboard::RuntimeManager::_identity_token = sub {
                return { started => $fresh }
                  if ( $_[1] // 0 ) == $helper && !defined $_[2];
                return $real_token->(@_);
            };
            ( $ok, $err, $warn ) = _with_unproven_gate617( [$helper], sub {
                _captured617( sub { $m->stop_web } );
            } );
        }
        my $state = $m->web_state || {};
        my ($claim) = grep { ( $_->{pid} // 0 ) == $helper }
          @{ ref $state->{unproven_family} eq 'ARRAY' ? $state->{unproven_family} : [] };
        ok( kill( 0, $helper ) && $judged ne '' && $judged ne $fresh
              && "$err$warn" =~ /\b$helper\b/,
            '617 CR2 premise: the incomparably judged helper stands named, its fresh epoch different' )
          or diag "judged=$judged err=$err warn=$warn";
        ok( !$claim
              || ( ( $claim->{startticks} // '' ) ne $fresh
                && ( $claim->{starttime} // '' ) ne $fresh
                && ( ( $claim->{startticks} // '' ) eq $judged
                  || ( $claim->{starttime} // '' ) eq ( $hid{starttime} // $judged ) ) ),
            '617 CR2: an incomparable judged token persists as the snapshot token only, never a fresh read' )
          or diag 'state=' . _slurp617( $f->web_state );
    }
    # Hostile 09b249d0, part A (Marta, 20 Dec 2026): the
    # epoch fallback root, the web helper RUNNING write, and
    # tokenless supervisor/loop spawns. Insertion point:
    # inside the CR2 SKIP block, after the incomparable-token
    # cell, where $fault617, $victim617, $ended617 and
    # $complete617 stand; the skip count rises by 12 (the 8 part A
    # cells plus 4 stopped/error finals cells below).
    {
        # (1) Epoch fallback, at the root. Pins 30 and 145
        # already red it at two web writers, but they are
        # writer seats: a fix refusing the epoch-only record
        # in _write_web_state and _write_web_starting_record
        # alone greens both while _record_identity_fields
        # still mints a whole-second self token past a failed
        # token read for prepare_serve_workers_start, the
        # supervisor self-stamp and the web child running
        # write. One direct cell closes every self seat: a
        # failed token read gives kind and scope, no token
        # field at all. The epoch where _identity_token
        # itself reads it (no listing standing) is 479's
        # design and is not touched here; what reds is a
        # second road around a token read that failed.
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths ) = _manager($h);
        my %real = $m->_record_identity_fields( $$, 'serve' );
        my %failed;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_identity_token =
              sub { undef };
            %failed = $m->_record_identity_fields( $$, 'serve' );
        }
        ok( !defined $failed{startticks} && !defined $failed{starttime}
              && ( $failed{kind} // '' ) eq 'serve'
              && ( $failed{runtime} // '' ) eq $paths->state_root
              && ( $failed{home} // '' ) eq $paths->home,
            '617 hostile: a failed self token read mints no epoch fallback in _record_identity_fields - kind and scope only, every self writer seat at once' )
          or diag 'failed fields: '
            . join( ' ', map { "$_=$failed{$_}" } sort keys %failed );
        ok( ( ( $real{startticks} // '' ) =~ /\A\d+\z/
              || ( $real{starttime} // '' ) =~ /\A\d+\z/ )
              && ( $real{kind} // '' ) eq 'serve'
              && ( $real{runtime} // '' ) eq $paths->state_root
              && ( $real{home} // '' ) eq $paths->home,
            '617 hostile control: a readable self token still stands in _record_identity_fields, kind and scope exact' )
          or diag 'real fields: '
            . join( ' ', map { "$_=$real{$_}" } sort keys %real );
    }
    {
        # (2) The web helper RUNNING write, the real
        # _run_web_child road. Cells 226-230 drive
        # _write_web_starting_record direct, its 'running'
        # twin included, so the running write after the bind
        # stood unpinned: staged at 09b249d0 it replaced a
        # valid starter record with a pid-less running claim
        # while it served, and no stop could prove either
        # generation. Judged DURING serve_daemon, never
        # after: the stopped final is a later seat and a
        # judgement after it could neither see the running
        # claim nor blame the right write. The stopped and
        # error finals are their own cells in the same
        # staging below: each is handed a helper pid no
        # record names, so a fix local to the running write
        # alone would still clobber a retained starter
        # pid-less on the way out. Token unreadable for the helper
        # pid alone, exactly the CR2 staging; the serve
        # still proceeds (a token-read failure never stops
        # the dashboard), and what stands while it serves
        # is the starter record exact, or a complete exact
        # helper record if the fix reads a token by another
        # road - never a pid-less or tokenless replacement.
        # The companion stop is staged out, unrelated to
        # the record; server and daemon are staged, every
        # record write and its order are the real code.
        package I617RunningDaemon;
        sub sockhost { '127.0.0.1' }
        sub sockport { $_[0]{port} }
        package I617RunningServer;
        sub start_daemon { bless { port => $_[0]{port} }, 'I617RunningDaemon' }
        sub serve_daemon { $_[0]{on_serve}->(); 1 }
        package main;
        my $run_helper617 = sub {
            my ( $m, $f, $port, $unreadable, $fail_serve ) = @_;
            my ( $during, $record ) = ( '(serve never reached)', {} );
            my $ret;
            my $drive = sub {
                local %ENV = %ENV;
                no warnings 'redefine';
                local *Developer::Dashboard::RuntimeManager::_stop_companion_before_web_end =
                  sub { 1 };
                local $m->{app_builder} = sub {
                    bless {
                        port     => $port,
                        on_serve => sub {
                            $during = _slurp617( $f->web_state );
                            $record = _read617( sub { $m->web_state } );
                            die "I617 staged serve failure\n" if $fail_serve;
                        },
                      },
                      'I617RunningServer';
                };
                open my $w, '>', File::Spec->devnull or die $!;
                $ret = $m->_run_web_child( $w, '127.0.0.1', $port,
                    detach => 0, redirect => 0, workers => 1 );
            };
            my ( $ok, $err, $warn );
            if ($unreadable) {
                my $real =
                  \&Developer::Dashboard::RuntimeManager::_record_identity_fields;
                no warnings 'redefine';
                local *Developer::Dashboard::RuntimeManager::_record_identity_fields =
                  sub {
                    my %r = $real->(@_);
                    delete @r{qw(startticks starttime)}
                      if ( $_[1] // 0 ) == $$;
                    return %r;
                  };
                ( $ok, $err, $warn ) = _captured617($drive);
            }
            else {
                ( $ok, $err, $warn ) = _captured617($drive);
            }
            return ( $ret, $during, $record, $err, $warn );
        };
        # Cases: unreadable/readable x clean stop/serve
        # failure. The running claim is judged on the clean
        # cases only (the failure cases stand the same
        # running record before the death, and re-judging it
        # would only double-count one seat); the final is
        # judged on all four. A final passes unreadable only
        # as the starter exact, the starter identity complete
        # under the final status, or a complete exact helper
        # under the final status - an absent record is the
        # retained starter clobbered too, and reds.
        for my $case ( [ 1, 0 ], [ 0, 0 ], [ 1, 1 ], [ 0, 1 ] ) {
            my ( $unreadable, $fail_serve ) = @$case;
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f ) = _manager($h);
            my $starter = _sleeper();
            my %id  = $m->_record_identity_fields( $starter, 'serve' );
            my $port = _free_port();
            _write_raw( $f->web_state, { pid => $starter, port => $port + 0,
                status => 'starting', host => '127.0.0.1', %id } );
            my $before = _slurp617( $f->web_state );
            my $premise = _complete617_local( $m->web_state, $starter,
                $paths, \%id );
            my ( $ret, $during, $record, $err, $warn ) =
              $run_helper617->( $m, $f, $port, $unreadable, $fail_serve );
            my %record_identity = defined $record->{pid}
              ? $m->_record_identity_fields( $record->{pid}, 'serve' ) : ();
            my $complete_helper =
              _complete617_local( $record, $record->{pid}, $paths, \%record_identity )
              && ( $record->{status} // '' ) eq 'running'
              && ( $record->{port}   // 0 ) == $port;
            if ( !$fail_serve && $unreadable ) {
                ok( $premise && defined $ret && $ret == 0
                      && $during ne '(serve never reached)'
                      && ( $during eq $before || $complete_helper )
                      && kill( 0, $starter ),
                    '617 hostile: an unreadable helper token on the real running road serves with the starter record exact or a complete exact helper standing, never a pid-less running replacement' )
                  or diag "ret=" . ( $ret // 'undef' )
                    . " err=$err warn=$warn during=$during";
            }
            elsif ( !$fail_serve ) {
                ok( $premise && defined $ret && $ret == 0
                      && $complete_helper && kill( 0, $starter ),
                    '617 hostile control: a readable helper token on the real running road does replace the starter, complete exact running while it serves' )
                  or diag "ret=" . ( $ret // 'undef' )
                    . " err=$err warn=$warn during=$during";
            }
            my $want  = $fail_serve ? 'error' : 'stopped';
            my $final = _read617( sub { $m->web_state } );
            my %final_identity = defined $final->{pid}
              ? $m->_record_identity_fields( $final->{pid}, 'serve' ) : ();
            my $helper_final =
              _complete617_local( $final, $final->{pid}, $paths, \%final_identity )
              && ( $final->{status} // '' ) eq $want;
            my $starter_final =
              _complete617_local( $final, $starter, $paths, \%id )
              && ( $final->{status} // '' ) eq $want;
            if ($unreadable) {
                ok( $premise && defined $ret
                      && $ret == ( $fail_serve ? 1 : 0 )
                      && $during ne '(serve never reached)'
                      && ( _slurp617( $f->web_state ) eq $before
                        || $starter_final || $helper_final )
                      && kill( 0, $starter ),
                    "617 hostile: an unreadable helper token $want final does not clobber the retained starter pid-less - starter exact or complete under the final status, or a complete exact helper" )
                  or diag "ret=" . ( $ret // 'undef' )
                    . " err=$err warn=$warn after="
                    . _slurp617( $f->web_state );
            }
            else {
                ok( $premise && defined $ret
                      && $ret == ( $fail_serve ? 1 : 0 )
                      && $helper_final && kill( 0, $starter ),
                    "617 hostile control: a readable helper token $want final stands complete exact under the final status" )
                  or diag "ret=" . ( $ret // 'undef' )
                    . " err=$err warn=$warn after="
                    . _slurp617( $f->web_state );
            }
        }
    }
    {
        # (4) Tokenless spawn, supervisor and loop (Ryan
        # call). At 09b249d0 both roads spawned, dropped the
        # tokenless pid from the record, wrote the bare
        # pidfile anyway and returned the pid as success: a
        # detached process no stop can prove, a pid-less
        # running or starting claim beside it. Contract:
        # fail closed loudly, no bare pidfile, no false
        # claim, and the spawned child ended proven or
        # never spawned. Staging, named precisely: the
        # identity-fields read fails, the spawn anchor
        # stands real - the transient listing failure a
        # breath after the anchor, and the one shape where
        # a proven teardown exists at all. A tokenless
        # ANCHOR is not re-pinned here: the background cells
        # above already hold 479 absolute for it (nobody
        # signalled, cleanup named incomplete), and
        # demanding an ended child there would force a
        # bare-pid kill. A preflight that refuses before
        # the spawn passes too, judged by the spawn stub
        # never firing and the unspawned victim standing.
        # Loud is a qualified death, or a qualified warning
        # beside no pid returned; the pid back as success
        # reds however loud. A record minted complete from
        # the anchor instead of failing closed reds by this
        # contract's design, not by accident: Ryan ruled
        # fail closed, and the diag names what stood.
        my $loud_unrecorded617 = sub {
            my ( $words, $pid ) = @_;
            return ( $words =~ /I617RESULT OK ret=$pid\b/
                  && $words =~ /I617WARN .*?(?:token|identity).*(?:no record|not recorded)/is )
              ? 1 : 0;
        };
        my $no_claim617 = sub {
            my ( $file, $before, $record ) = @_;
            return 1 if !-e $file;
            return 1 if defined $before && _slurp617($file) eq $before;
            return ( !( $record->{pid} // 0 )
                  && ( $record->{status} // '' ) !~ /\A(?:running|starting)\z/ )
              ? 1 : 0;
        };
        my $sup_tok617 = q{
            no warnings 'redefine';
            *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { 0 };
            *Developer::Dashboard::RuntimeManager::_background_collector_supervisor_command =
              sub { ( $^X, '-e', '1' ) };
            *Developer::Dashboard::GoRoutine::spawn =
              sub { warn "I617SPAWNED\n"; $ARGV[0] + 0 };
            if ( $ARGV[1] ) {
                my $real617 = \&Developer::Dashboard::RuntimeManager::_record_identity_fields;
                *Developer::Dashboard::RuntimeManager::_record_identity_fields = sub {
                    my %r = $real617->(@_);
                    delete @r{qw(startticks starttime)};
                    return %r };
            }
            $ret = $m->_start_collector_supervisor;
          };
        my $loop_tok617 = q{
            no warnings 'redefine';
            *Developer::Dashboard::Collector::write_job = sub { 1 };
            *Developer::Dashboard::CollectorRunner::_windows_background_loop_command =
              sub { ( $^X, '-e', '1' ) };
            *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command =
              sub { warn "I617SPAWNED\n"; $ARGV[0] + 0 };
            if ( $ARGV[1] ) {
                my $real617 = \&Developer::Dashboard::CollectorRunner::_loop_identity_fields;
                *Developer::Dashboard::CollectorRunner::_loop_identity_fields = sub {
                    my %r = $real617->(@_);
                    delete @r{qw(startticks starttime)};
                    return %r };
            }
            $ret = $runner->_start_windows_loop_process(
                job => { name => 'i617.spawn', command => 'true' },
                name => 'i617.spawn',
                title => 'd2 collector loop: i617.spawn',
                interval => 30, configured_interval => 30,
                schedule_mode => 'interval' );
          };
        for my $tokenless ( 1, 0 ) {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths ) = _manager($h);
            $m->_write_collector_supervisor_state( { status => 'starting',
                watched_names => ['i617.sup'] } );
            my $before = _slurp617( $m->_collector_supervisor_statefile );
            my $victim = $victim617->();
            my %id = $m->_record_identity_fields( $victim,
                'collector-supervisor' );
            my $words = $fault617->( $h, 0, $sup_tok617, $victim, $tokenless );
            if ($tokenless) {
                ok( $loud_unrecorded617->( $words, $victim )
                      && kill( 0, $victim )
                      && !-e $m->_collector_supervisor_pidfile
                      && $no_claim617->( $m->_collector_supervisor_statefile,
                        $before,
                        _read617( sub { $m->_collector_supervisor_state } ) ),
                    '617 ruling: tokenless supervisor proceeds loudly without a new record or pidfile and is never signalled' )
                  or diag "victim=$victim words=$words pidfile="
                    . _slurp617( $m->_collector_supervisor_pidfile )
                    . " state="
                    . substr( _slurp617( $m->_collector_supervisor_statefile ),
                      0, 300 );
            }
            else {
                ok( $words =~ /I617SPAWNED/
                      && $words =~ /I617RESULT OK ret=$victim\b/
                      && kill( 0, $victim )
                      && $complete617->(
                        _read617( sub { $m->_collector_supervisor_state } ),
                        $victim, 'collector-supervisor', \%id, $paths )
                      && _slurp617( $m->_collector_supervisor_pidfile )
                        =~ /\A\Q$victim\E\n?\z/,
                    '617 hostile control: a tokened supervisor spawn stands with its complete record and pidfile' )
                  or diag "victim=$victim words=$words";
            }
        }
        for my $tokenless ( 1, 0 ) {
            my $h = tempdir( CLEANUP => 1 );
            my ( $m, $paths, $f, undef, $runner ) = _manager($h);
            make_path( $paths->collectors_root );
            make_path( $paths->collector_dir('i617.spawn') );
            my $victim = $victim617->();
            my %id = $runner->_loop_identity_fields($victim);
            my $words =
              $fault617->( $h, 0, $loop_tok617, $victim, $tokenless );
            if ($tokenless) {
                ok( $loud_unrecorded617->( $words, $victim )
                      && kill( 0, $victim )
                      && !-e $runner->_pidfile('i617.spawn')
                      && $no_claim617->( $runner->_statefile('i617.spawn'),
                        undef,
                        _read617( sub { $runner->loop_state('i617.spawn') } ) ),
                    '617 ruling: tokenless loop proceeds loudly without a record or pidfile and is never signalled' )
                  or diag "victim=$victim words=$words pidfile="
                    . _slurp617( $runner->_pidfile('i617.spawn') )
                    . " state="
                    . substr( _slurp617( $runner->_statefile('i617.spawn') ),
                      0, 300 );
            }
            else {
                ok( $words =~ /I617SPAWNED/
                      && $words =~ /I617RESULT OK ret=$victim\b/
                      && kill( 0, $victim )
                      && $complete617->(
                        _read617( sub { $runner->loop_state('i617.spawn') } ),
                        $victim, 'collector', \%id, $paths )
                      && _slurp617( $runner->_pidfile('i617.spawn') )
                        eq $victim,
                    '617 hostile control: a tokened loop spawn stands with its complete record and pidfile' )
                  or diag "victim=$victim words=$words";
            }
        }
    }
    # 617 part B (hostile 09b249d0, unchecked seats): the
    # cells above fault a pidfile only at OPEN (a directory
    # squatting on it), so no cell ever reached a buffered
    # print/close failure on a small pid write, and none
    # stood a PRIOR pidfile in the way of the direct
    # open('>') that truncates it before the failure is
    # known. Three seats, each faulted after open succeeds:
    # (a) ProcessSupervision _overwrite_state_file_in_place,
    #     close unchecked, source unlinked, (1,'') returned
    #     over a truncated target (the Windows seam, driven
    #     with only is_windows stubbed, as t/103 drives it);
    # (b) loop adopt pidfile repair, print and close both
    #     unchecked and the pid returned as adopted - and
    #     the truncated file it leaves is -f, so no later
    #     adopt ever repairs it again;
    # (c) supervisor and loop spawn pidfiles, print/close
    #     checked but the direct open already destroyed the
    #     prior pidfile by the time the death is raised.
    # A pid is too small for ulimit -f beside a real state
    # record, so the limit is armed in the child through
    # the setrlimit syscall (160 x86-64, 164 ARM64, resource
    # 1 RLIMIT_FSIZE, the t/1123 shape) the moment the REAL
    # state writer returns - state first, pidfile after is
    # the roads' own stated contract, so the next file
    # publication is the pidfile and it alone faults. The
    # limit is one byte under the new pid and never under
    # the prior, so preserving or restoring the prior exact
    # is always physically possible and a correct atomic or
    # restoring fix is never faulted for the staging. The
    # arm is read back in the child's words: a limit that
    # never landed reds as staging, never passes as product.
    # Ryan ruling, named here: the prior pidfile exact is
    # mandatory in the spawn cells - a teardown that unlinks
    # the pidfile instead of preserving the prior reds by
    # design, not by accident; prior preserved stands.
    SKIP: {
        skip '617 part B buffered pidfile cells need the Linux setrlimit syscall; Mac and Windows legs owed named, never a pass', 8
          if $^O ne 'linux';
        my $arm617b = q{
            require Config;
            my $arm617b = sub {
                my ($n) = @_;
                return if !$n;
                my $nr = $Config::Config{archname} =~ /aarch64|arm64/ ? 164 : 160;
                my $lim617b = pack( 'Q< Q<', $n, $n );
                my $rc617b = syscall( $nr, 1, $lim617b );
                die "I617B ARM FAILED rc=" . ( $rc617b // 'undef' ) . " $!\n"
                  if !defined $rc617b || $rc617b != 0;
                warn "I617B ARMED $n\n";
            };
          };
        {
            # (a) The in-place overwrite. Its contract is a
            # flag and failure text, so loud is (0, named) or
            # a qualified death - never (1,'') over a
            # truncation, never the source consumed so no
            # retry can ever stand. Prior 9 bytes, payload
            # 100 buffered whole, limit 16: print succeeds in
            # memory, close is the failure, exact.
            my $over617b = $arm617b . q{
                no warnings 'redefine';
                *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
                $arm617b->( $ARGV[2] + 0 );
                my @r617b = $runner->_overwrite_state_file_in_place( $ARGV[0], $ARGV[1] );
                $ret = ( $r617b[0] ? 1 : 0 ) . '|' . ( $r617b[1] // '' );
              };
            my $prior617b = '{"pid":9}';
            my $payload617b = '{"pid":617,"note":"' . ( 'x' x 79 ) . '"}';
            {
                my $h = tempdir( CLEANUP => 1 );
                my ( $src, $tgt ) = ( "$h/state.pending", "$h/state.json" );
                _write_raw( $src, $payload617b );
                _write_raw( $tgt, $prior617b );
                my $words = $fault617->( $h, 0, $over617b, $src, $tgt, 16 );
                ok( $words =~ /I617B ARMED 16/
                      && ( $died617->($words)
                        || $words =~ /I617RESULT OK ret=0\|[^\n]*(?:File too large|Unable|failed)/i )
                      && _slurp617($tgt) eq $prior617b
                      && _slurp617($src) eq $payload617b,
                    '617 part B: a buffered in-place overwrite close failure is checked and named, the prior target exact, the source unconsumed, never success over a truncation' )
                  or diag "words=$words target=" . _slurp617($tgt)
                    . " source bytes=" . length _slurp617($src);
            }
            {
                my $h = tempdir( CLEANUP => 1 );
                my ( $src, $tgt ) = ( "$h/state.pending", "$h/state.json" );
                _write_raw( $src, $payload617b );
                _write_raw( $tgt, $prior617b );
                my $words = $fault617->( $h, 0, $over617b, $src, $tgt, 0 );
                ok( $words =~ /I617RESULT OK ret=1\|/
                      && _slurp617($tgt) eq $payload617b && !-e $src,
                    '617 part B control: an unfaulted in-place overwrite publishes the payload exact and consumes the source' )
                  or diag "words=$words target=" . _slurp617($tgt);
            }
        }
        {
            # (b) Loop adopt, pidfile missing: discovery is
            # stubbed to the standing sleeper (the existing
            # adopt cell's shape), the state write and the
            # pidfile repair are real. No spawn, so nobody is
            # ever torn down; the judgement is a qualified
            # death instead of the pid returned as adopted,
            # and no truncated pidfile left -f to block every
            # later repair.
            my $adopt617b = $arm617b . q{
                no warnings 'redefine';
                *Developer::Dashboard::CollectorRunner::_find_running_loop =
                  sub { $ARGV[0] + 0 };
                *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { 1 };
                my $real617b = \&Developer::Dashboard::CollectorRunner::_write_loop_state;
                *Developer::Dashboard::CollectorRunner::_write_loop_state = sub {
                    my $r617b = $real617b->(@_);
                    $arm617b->( $ARGV[1] + 0 );
                    return $r617b };
                $ret = $runner->_adopt_existing_loop_if_running(
                    pidfile => $runner->_pidfile('i617.spawn'),
                    name => 'i617.spawn', title => 'd2 collector loop: i617.spawn',
                    interval => 30, schedule_mode => 'interval' );
              };
            my $adopt_home617b = sub {
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, $paths, $f, undef, $runner ) = _manager($h);
                make_path( $paths->collectors_root );
                make_path( $paths->collector_dir('i617.spawn') );
                return ( $h, $paths, $runner );
            };
            {
                my ( $h, $paths, $runner ) = $adopt_home617b->();
                my $standing = _sleeper();
                my $limit = length($standing) - 1;
                my $words = $fault617->( $h, 0, $adopt617b, $standing, $limit );
                my $record = _read617( sub { $runner->loop_state('i617.spawn') } );
                ok( $limit >= 1 && $words =~ /I617B ARMED $limit\b/
                      && $died617->($words) && kill( 0, $standing )
                      && !-e $runner->_pidfile('i617.spawn')
                      && !$record->{died},
                    '617 part B: a loop adopt faulted at the buffered pidfile close dies qualified, never adopted, the pre-existing loop unsignalled, no truncated pidfile blocking repair, no torn record' )
                  or diag "standing=$standing words=$words pidfile="
                    . _slurp617( $runner->_pidfile('i617.spawn') );
            }
            {
                my ( $h, $paths, $runner ) = $adopt_home617b->();
                my $standing = _sleeper();
                my $words = $fault617->( $h, 0, $adopt617b, $standing, 0 );
                ok( $words =~ /I617RESULT OK ret=$standing\b/ && kill( 0, $standing )
                      && _slurp617( $runner->_pidfile('i617.spawn') ) eq $standing,
                    '617 part B control: an unfaulted loop adopt repairs the missing pidfile exact and tears nobody down' )
                  or diag "standing=$standing words=$words";
            }
        }
        {
            # (c1) Supervisor spawn over a prior pidfile. The
            # spawn is a real victim; a faulted pidfile may
            # end it with the prior record restored or gone,
            # or leave it standing under its complete record -
            # never an unrecorded orphan, and the prior
            # pidfile exact either way, never the truncation
            # the direct open leaves today.
            my $sup617b = $arm617b . q{
                no warnings 'redefine';
                *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { 0 };
                *Developer::Dashboard::RuntimeManager::_background_collector_supervisor_command =
                  sub { ( $^X, '-e', '1' ) };
                *Developer::Dashboard::GoRoutine::spawn = sub { $ARGV[0] + 0 };
                my $real617b = \&Developer::Dashboard::RuntimeManager::_write_collector_supervisor_state;
                *Developer::Dashboard::RuntimeManager::_write_collector_supervisor_state = sub {
                    my $r617b = $real617b->(@_);
                    $arm617b->( $ARGV[1] + 0 );
                    return $r617b };
                $ret = $m->_start_collector_supervisor;
              };
            my $sup_home617b = sub {
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, $paths, $f ) = _manager($h);
                $m->_write_collector_supervisor_state(
                    { status => 'starting', watched_names => ['i617.sup'] } );
                _write_raw( $m->_collector_supervisor_pidfile, '9' );
                return ( $h, $m, $paths );
            };
            {
                my ( $h, $m, $paths ) = $sup_home617b->();
                my $before = _slurp617( $m->_collector_supervisor_statefile );
                my $victim = $victim617->();
                my %id = $m->_record_identity_fields( $victim, 'collector-supervisor' );
                my $limit = length($victim) - 1;
                my $words = $fault617->( $h, 0, $sup617b, $victim, $limit );
                my $recorded = $complete617->(
                    _read617( sub { $m->_collector_supervisor_state } ),
                    $victim, 'collector-supervisor', \%id, $paths );
                ok( $limit >= 1 && $words =~ /I617B ARMED $limit\b/
                      && $died617->($words)
                      && _slurp617( $m->_collector_supervisor_pidfile ) eq '9'
                      && ( ( $recorded && kill( 0, $victim ) )
                        || ( $ended617->($victim)
                          && ( !-e $m->_collector_supervisor_statefile
                            || _slurp617( $m->_collector_supervisor_statefile ) eq $before ) ) ),
                    '617 part B: a supervisor spawn faulted at the buffered pidfile close dies qualified, the prior pidfile exact, no unrecorded supervisor - complete and standing, or ended with the prior record' )
                  or diag "victim=$victim words=$words pidfile="
                    . _slurp617( $m->_collector_supervisor_pidfile );
            }
            {
                my ( $h, $m, $paths ) = $sup_home617b->();
                my $victim = $victim617->();
                my %id = $m->_record_identity_fields( $victim, 'collector-supervisor' );
                my $words = $fault617->( $h, 0, $sup617b, $victim, 0 );
                ok( $words =~ /I617RESULT OK ret=$victim\b/ && kill( 0, $victim )
                      && $complete617->( _read617( sub { $m->_collector_supervisor_state } ),
                        $victim, 'collector-supervisor', \%id, $paths )
                      && _slurp617( $m->_collector_supervisor_pidfile )
                        =~ /\A\Q$victim\E\n?\z/,
                    '617 part B control: an unfaulted supervisor spawn replaces the prior pidfile exact under its complete record' )
                  or diag "victim=$victim words=$words";
            }
        }
        {
            # (c2) Loop spawn over a prior pidfile, same real
            # victim and same judgement as the supervisor.
            my $loop617b = $arm617b . q{
                no warnings 'redefine';
                *Developer::Dashboard::Collector::write_job = sub { 1 };
                *Developer::Dashboard::CollectorRunner::_windows_background_loop_command =
                  sub { ( $^X, '-e', '1' ) };
                *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command =
                  sub { $ARGV[0] + 0 };
                my $real617b = \&Developer::Dashboard::CollectorRunner::_write_loop_state;
                *Developer::Dashboard::CollectorRunner::_write_loop_state = sub {
                    my $r617b = $real617b->(@_);
                    $arm617b->( $ARGV[1] + 0 );
                    return $r617b };
                $ret = $runner->_start_windows_loop_process(
                    job => { name => 'i617.spawn', command => 'true' },
                    name => 'i617.spawn',
                    title => 'd2 collector loop: i617.spawn',
                    interval => 30, configured_interval => 30,
                    schedule_mode => 'interval' );
              };
            my $loop_home617b = sub {
                my $h = tempdir( CLEANUP => 1 );
                my ( $m, $paths, $f, undef, $runner ) = _manager($h);
                make_path( $paths->collectors_root );
                make_path( $paths->collector_dir('i617.spawn') );
                _write_raw( $runner->_pidfile('i617.spawn'), '9' );
                return ( $h, $paths, $runner );
            };
            {
                my ( $h, $paths, $runner ) = $loop_home617b->();
                my $victim = $victim617->();
                my %id = $runner->_loop_identity_fields($victim);
                my $limit = length($victim) - 1;
                my $words = $fault617->( $h, 0, $loop617b, $victim, $limit );
                my $recorded = $complete617->(
                    _read617( sub { $runner->loop_state('i617.spawn') } ),
                    $victim, 'collector', \%id, $paths );
                ok( $limit >= 1 && $words =~ /I617B ARMED $limit\b/
                      && $died617->($words)
                      && _slurp617( $runner->_pidfile('i617.spawn') ) eq '9'
                      && ( ( $recorded && kill( 0, $victim ) )
                        || ( $ended617->($victim)
                          && !-e $runner->_statefile('i617.spawn') ) ),
                    '617 part B: a loop spawn faulted at the buffered pidfile close dies qualified, the prior pidfile exact, no unrecorded loop - complete and standing, or ended with no identity' )
                  or diag "victim=$victim words=$words pidfile="
                    . _slurp617( $runner->_pidfile('i617.spawn') );
            }
            {
                my ( $h, $paths, $runner ) = $loop_home617b->();
                my $victim = $victim617->();
                my %id = $runner->_loop_identity_fields($victim);
                my $words = $fault617->( $h, 0, $loop617b, $victim, 0 );
                ok( $words =~ /I617RESULT OK ret=$victim\b/ && kill( 0, $victim )
                      && $complete617->( _read617( sub { $runner->loop_state('i617.spawn') } ),
                        $victim, 'collector', \%id, $paths )
                      && _slurp617( $runner->_pidfile('i617.spawn') ) eq $victim,
                    '617 part B control: an unfaulted loop spawn replaces the prior pidfile exact under its complete record' )
                  or diag "victim=$victim words=$words";
            }
        }
    }

    # Companion bind-failure record (Ruth attack, 20 Dec
    # 2026; Ryan ruling same day). _record_companion_bind_
    # failure opened direct, print and close unchecked,
    # success returned, fallback tried only on OPEN failure:
    # a buffered close failure read as no bind failure, the
    # exact thing its own comment says must not happen. The
    # earlier named-unpinned claim was false: a symlink to
    # /dev/full faults the primary close alone while the
    # fallback stands a regular file. Judged by outcome,
    # never mechanism: a checked direct write falling back
    # and an atomic temp-and-rename replacing the symlink
    # are both correct, so each cell demands the record
    # exact on a path the staging read checks, or no
    # success at all. NEITHER PATH, ruled: never success.
    # Loud is a WARNING and a false return, never a death,
    # judged from the caller: _start_websocket_companion
    # states a companion that cannot start never fails the
    # web start itself, its return is discarded by the
    # foreground serve, and a die here would kill a serving
    # dashboard over a sidecar record; the staging parent
    # already holds the port-table residue check for the
    # unrecorded shape. So: false, a warning naming the
    # companion record and its port, no exception, and the
    # caller still returns 0 - never recorded, never
    # success. A prior record is cleared before a spawn
    # (_cleanup_web_files); an overlapping attempt's record
    # truncated by a direct write that then fails reads
    # false to the staging, which always names its attempt,
    # and the loud false stands - named, not a gate. No
    # file registry (undef path) has no staging reader
    # either and is not pinned here. Whole class otherwise
    # audited at the attack: ajax, CommandRunner and
    # SystemMenu writers checked or atomic, the test hold
    # test-only.
    SKIP: {
        my $full617 = 0;
        # Character device only, never -e: on 20 Dec 2026 a
        # parallel root run unlinked /dev/full itself (a
        # failed in-place overwrite removing a non-regular
        # target it had read no prior bytes from), and the
        # next plain open recreated it as a regular file
        # whose close succeeds. Probing that file would
        # truncate a stranger's bytes and read as a leg
        # without the device; missing or non-device skips
        # named, exactly as no device at all.
        if ( -c '/dev/full' && open my $pf, '>', '/dev/full' ) {
            print {$pf} "port=1\nkind=bind\nattempt=$$\n";
            $full617 = CORE::close($pf) ? 0 : 1;
        }
        skip '617 companion cells need /dev/full close failure; leg owed named, never a pass', 7
          if !$full617;
        ok( $full617,
            '617 companion premise: /dev/full opens, takes the buffered record, and fails the close' );
        my $port617c = 46173;
        my $exact617c = "port=$port617c\nkind=bind\nattempt=$$\n";
        my $stage617c = sub {
            my $h = tempdir( CLEANUP => 1 );
            my ($m) = _manager($h);
            my $file = $m->_companion_bind_failure_file;
            my ($dir) = $file =~ m{\A(.*)/[^/]+\z};
            make_path($dir) if $dir && !-d $dir;
            return ( $m, $file );
        };
        my $loud617c = sub {
            my ($words) = @_;
            return ( $words =~ /companion/i && $words =~ /\b$port617c\b/
                  && $words =~ /(?:record|publish|write)/i ) ? 1 : 0;
        };
        # /dev/full reads as endless zeros: only a regular
        # file is ever slurped here.
        my $read617c = sub { return -f $_[0] ? _slurp617( $_[0] ) : '' };
        my $published617c = sub {
            my ( $m, $file ) = @_;
            return ( ( $read617c->($file) eq $exact617c
                    || $read617c->("$file.fallback") eq $exact617c )
                  && $m->_companion_bind_failure_for( $port617c, $$ ) ) ? 1 : 0;
        };
        {
            my ( $m, $file ) = $stage617c->();
            my $ret;
            my ( $ok, $err, $warn ) = _captured617(
                sub { $ret = $m->_record_companion_bind_failure($port617c) } );
            ok( $ok && $ret && $read617c->($file) eq $exact617c
                  && $m->_companion_bind_failure_for( $port617c, $$ )
                  && !$m->_companion_bind_failure_for( $port617c, $$ + 617 )
                  && !$m->_companion_bind_failure_for( $port617c + 1, $$ ),
                '617 companion control: an unfaulted record stands exact, read back for its own port and attempt only' )
              or diag "ret=" . ( $ret // 'undef' ) . " err=$err warn=$warn file="
                . $read617c->($file);
        }
        {
            my ( $m, $file ) = $stage617c->();
            my $linked = symlink '/dev/full', $file;
            my $ret;
            my ( $ok, $err, $warn ) = _captured617(
                sub { $ret = $m->_record_companion_bind_failure($port617c) } );
            ok( $linked && $ok && $ret && $published617c->( $m, $file ),
                '617 companion: a buffered close failure on the primary still publishes the bind failure exact where the staging reads, never success over nothing' )
              or diag "linked=$linked ret=" . ( $ret // 'undef' )
                . " err=$err warn=$warn primary=" . $read617c->($file)
                . " fallback=" . $read617c->("$file.fallback");
        }
        {
            my ( $m, $file ) = $stage617c->();
            my $squat = mkdir $file;
            my $ret;
            my ( $ok, $err, $warn ) = _captured617(
                sub { $ret = $m->_record_companion_bind_failure($port617c) } );
            ok( $squat && $ok && $ret
                  && $read617c->("$file.fallback") eq $exact617c
                  && $m->_companion_bind_failure_for( $port617c, $$ ),
                '617 companion control: a directory on the primary still publishes the fallback exact' )
              or diag "ret=" . ( $ret // 'undef' ) . " err=$err warn=$warn";
        }
        {
            my ( $m, $file ) = $stage617c->();
            my $linked = ( symlink '/dev/full', $file )
              && ( symlink '/dev/full', "$file.fallback" );
            my $ret;
            my ( $ok, $err, $warn ) = _captured617(
                sub { $ret = $m->_record_companion_bind_failure($port617c) } );
            ok( $linked && $ok
                  && ( ( $ret && $published617c->( $m, $file ) )
                    || ( !$ret && $loud617c->($warn)
                      && !$m->_companion_bind_failure_for( $port617c, $$ ) ) ),
                '617 companion: both closes faulted is the record exact or a loud false, never a silent success' )
              or diag "ret=" . ( $ret // 'undef' ) . " err=$err warn=$warn";
        }
        {
            my ( $m, $file ) = $stage617c->();
            my $squat = ( mkdir $file ) && ( mkdir "$file.fallback" );
            my $ret;
            my ( $ok, $err, $warn ) = _captured617(
                sub { $ret = $m->_record_companion_bind_failure($port617c) } );
            ok( $squat && $ok && !$ret && $loud617c->($warn)
                  && !$m->_companion_bind_failure_for( $port617c, $$ ),
                '617 companion: neither path taking the record returns false and warns naming the companion record and port, no death, never success' )
              or diag "ret=" . ( $ret // 'undef' ) . " err=$err warn=$warn";
        }
        {
            # The caller, real: the companion bind dies, the
            # record can publish nowhere, and the web start
            # must neither die nor proceed as recorded. Only
            # the WebSocket start, its port read and the
            # close-hook registration are staged; the record
            # road and the verdict are the real code. The
            # staged bind error names no port and no record,
            # so the loud half cannot green on it.
            require Developer::Dashboard::WebSocket;
            require Developer::Dashboard::Web::StarmanServer;
            my ( $m, $file ) = $stage617c->();
            my $squat = ( mkdir $file ) && ( mkdir "$file.fallback" );
            my $ret;
            my ( $ok, $err, $warn ) = _captured617( sub {
                no warnings qw(redefine once);
                local *Developer::Dashboard::WebSocket::new =
                  sub { bless {}, 'Developer::Dashboard::WebSocket' };
                local *Developer::Dashboard::WebSocket::start =
                  sub { die "Unable to bind the websocket listener\n" };
                local *Developer::Dashboard::Web::StarmanServer::set_close_hook =
                  sub { 1 };
                local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
                  sub { $port617c };
                $ret = $m->_start_websocket_companion;
            } );
            ok( $squat && $ok && defined $ret && !$ret
                  && $warn =~ /companion did not start/i
                  && $loud617c->($warn)
                  && !$m->_companion_bind_failure_for( $port617c, $$ ),
                '617 companion caller: an unpublishable bind failure warns loud and returns 0, the web start neither dies nor proceeds as recorded' )
              or diag "ret=" . ( $ret // 'undef' ) . " err=$err warn=$warn";
        }
    }
}

# 617 in-place overwrite unlink (hostile, 20 Dec 2026).
# _overwrite_state_file_in_place read the prior only when
# -f the target, and its failure road unlinked the target
# unconditionally whenever no prior bytes stood: on a root
# leg that DELETED /dev/full itself (t/103's flush cell,
# the device still missing on that box), and a regular
# prior whose read failed is unlinked the same way. The
# contract: a target entry that stood before the call -
# character device, dangling symlink, unreadable regular -
# is never unlinked on failure (refusing before the write
# stands too); only a target the call itself created may
# be cleaned away, and no torn file is left for it; a
# readable prior still stands exact. Faye's attack
# (20 Dec 2026): the entry alone is not the contract - a
# stood-guard-only fix that skips the unlink but proceeds
# with the truncating open destroys an unread prior and
# leaves a torn backing through a dangling link, so the
# bytes are judged exact (unreadable prior eq prior, so
# only refusing before truncation preserves it; dangling
# backing absent, refusal or backing cleanup both stand,
# mechanism undictated) and an empty readable prior
# stands -f with bytes eq '', so a length/truthiness
# guard reds. In-place is this
# helper's whole contract (it is called when rename was
# denied), so the fault lands at its own close. No device
# is ever at risk here and /dev/full is never touched: the
# device shape is a tempdir symlink to /dev/null, the
# buffered close failure and the prior-read failure are
# CORE::GLOBAL open/close faults installed in a child
# before the modules compile (the t/301 shape; chmod
# proves nothing as root, and a FIFO open blocks, so the
# device cell stands for the whole non-regular -f branch,
# named), and the child's _unlink_path records every call
# and refuses any path outside its own tempdir.
SKIP: {
    skip '617 in-place unlink cells are POSIX (symlinks, /dev/null, CORE fault child); Windows leg owed named, never a pass', 7
      if $^O eq 'MSWin32';
    my $child617u = <<'I617U';
        our ( $TGT617U, $FAULT617U, $FAILREAD617U, $WFD617U, $FIRED617U );
        BEGIN {
            ( $TGT617U, $FAULT617U, $FAILREAD617U ) = @ARGV[ 2, 3, 4 ];
            require Symbol;
            *CORE::GLOBAL::open = sub (*;$@) {
                if ( defined $_[0] && !ref $_[0] ) {
                    my $g = Symbol::qualify_to_ref( $_[0], scalar caller );
                    return @_ >= 3 ? CORE::open( $g, $_[1], @_[ 2 .. $#_ ] )
                      : CORE::open( $g, $_[1] );
                }
                if ( $FAILREAD617U && @_ >= 3 && $_[1] =~ /\A<(?::|\z)/
                    && defined $_[2] && !ref $_[2] && $_[2] eq $TGT617U ) {
                    $! = 13;
                    return 0;
                }
                my $r = @_ >= 3 ? CORE::open( $_[0], $_[1], @_[ 2 .. $#_ ] )
                  : @_ == 2 ? CORE::open( $_[0], $_[1] )
                  :           CORE::open( $_[0] );
                if ( $r && @_ >= 3 && $_[1] =~ /\A>(?::|\z)/ && defined $_[2]
                    && !ref $_[2] && $_[2] eq $TGT617U && !defined $WFD617U ) {
                    $WFD617U = fileno( $_[0] );
                }
                return $r;
            };
            *CORE::GLOBAL::close = sub (;*) {
                if ( $FAULT617U && defined $WFD617U && !$FIRED617U && @_
                    && defined fileno( $_[0] ) && fileno( $_[0] ) == $WFD617U ) {
                    $FIRED617U = 1;
                    CORE::close( $_[0] );
                    print "I617U CLOSEFAULT\n";
                    $! = 28;
                    return 0;
                }
                return @_ ? CORE::close( $_[0] ) : CORE::close();
            };
        }
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::Config;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::PathRegistry;
        my ( $h, $src, $tgt ) = @ARGV[ 0, 1, 2 ];
        my $paths = Developer::Dashboard::PathRegistry->new( home => $h );
        my $f = Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => $f, paths => $paths );
        no warnings 'redefine';
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_unlink_path = sub {
            my ($p) = $_[1];
            print "I617U UNLINK $p\n";
            return 0 if index( $p, "$h/" ) != 0;
            return CORE::unlink($p);
        };
        my @r;
        my $ok = eval { @r = $runner->_overwrite_state_file_in_place( $src, $tgt ); 1 };
        my $err = $@ // '';
        $err =~ s/\s+/ /g;
        my $text = $r[1] // '';
        $text =~ s/\s+/ /g;
        print $ok ? "I617U RESULT " . ( $r[0] ? 1 : 0 ) . "|$text\n"
          : "I617U DIED " . substr( $err, 0, 300 ) . "\n";
I617U
    my $run617u = sub {
        my ( $h, $src, $tgt, $fault, $failread ) = @_;
        my $words = '';
        {
            local $ENV{PERL5LIB} = _child_perl5lib();
            open my $ph, '-|', '/bin/sh', '-c', 'exec "$@" 2>&1', 'sh',
              $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch",
              '-e', $child617u, $h, $src, $tgt, $fault, $failread
              or die "i617 unlink child: $!";
            local $/;
            $words = <$ph> // '';
            CORE::close $ph;
        }
        return $words;
    };
    my $failed617u = sub {
        return $_[0] =~ /I617U RESULT 0\|[^\n]*(?:Unable|failed|refus|not a regular|unreadable)/i
          || $_[0] =~ /I617U DIED .*(?:Unable|failed|refus|not a regular|unreadable)/i
          ? 1 : 0;
    };
    my $prior617u   = '{"pid":9}';
    my $payload617u = '{"pid":617,"note":"in-place"}';
    my $stage617u   = sub {
        my $h = tempdir( CLEANUP => 1 );
        _write_raw( "$h/state.pending", $payload617u );
        return ( $h, "$h/state.pending", "$h/state.json" );
    };
    SKIP: {
        skip '617 device unlink cell needs /dev/null as a character device; leg owed named, never a pass', 1
          if !-c '/dev/null';
        my ( $h, $src, $tgt ) = $stage617u->();
        my $linked = symlink '/dev/null', $tgt;
        my $words = $run617u->( $h, $src, $tgt, 1, 0 );
        ok( $linked && $failed617u->($words)
              && index( $words, "I617U UNLINK $tgt\n" ) < 0
              && -l $tgt && ( readlink($tgt) // '' ) eq '/dev/null'
              && -c '/dev/null' && _slurp617($src) eq $payload617u,
            '617 in-place: a faulted overwrite of a pre-existing character-device target fails named and never unlinks the entry, the source unconsumed' )
          or diag "words=$words";
    }
    {
        my ( $h, $src, $tgt ) = $stage617u->();
        my $linked = symlink "$h/backing.json", $tgt;
        my $words = $run617u->( $h, $src, $tgt, 1, 0 );
        ok( $linked && $failed617u->($words)
              && index( $words, "I617U UNLINK $tgt\n" ) < 0
              && -l $tgt && ( readlink($tgt) // '' ) eq "$h/backing.json"
              && !-e "$h/backing.json" && !-l "$h/backing.json"
              && _slurp617($src) eq $payload617u,
            '617 in-place: a faulted overwrite through a pre-existing dangling symlink fails named, never unlinks the entry and leaves no backing file it created, the source unconsumed' )
          or diag "words=$words backing=" . _slurp617("$h/backing.json");
    }
    {
        my ( $h, $src, $tgt ) = $stage617u->();
        _write_raw( $tgt, $prior617u );
        my $words = $run617u->( $h, $src, $tgt, 1, 1 );
        ok( $failed617u->($words)
              && index( $words, "I617U UNLINK $tgt\n" ) < 0
              && -f $tgt && _slurp617($tgt) eq $prior617u
              && _slurp617($src) eq $payload617u,
            '617 in-place: a regular prior whose read failed stands byte-exact and never unlinked when the write would fault, refusing before truncation, the failure named, the source unconsumed' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617u->();
        my $words = $run617u->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617U CLOSEFAULT/ && $failed617u->($words)
              && !-e $tgt && !-l $tgt
              && _slurp617($src) eq $payload617u,
            '617 in-place: a faulted overwrite of an absent target leaves no torn file the call itself created, the source unconsumed' )
          or diag "words=$words";
    }
    {
        my ( $h, $src, $tgt ) = $stage617u->();
        _write_raw( $tgt, $prior617u );
        my $words = $run617u->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617U CLOSEFAULT/ && $failed617u->($words)
              && index( $words, "I617U UNLINK $tgt\n" ) < 0
              && _slurp617($tgt) eq $prior617u
              && _slurp617($src) eq $payload617u,
            '617 in-place control: a faulted overwrite over a readable prior stands the prior exact, never unlinked' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617u->();
        _write_raw( $tgt, '' );
        my $words = $run617u->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617U CLOSEFAULT/ && $failed617u->($words)
              && index( $words, "I617U UNLINK $tgt\n" ) < 0
              && -f $tgt && _slurp617($tgt) eq ''
              && _slurp617($src) eq $payload617u,
            '617 in-place: a faulted overwrite over an empty readable prior stands it empty exact, never unlinked, no torn payload left' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617u->();
        _write_raw( $tgt, $prior617u );
        my $words = $run617u->( $h, $src, $tgt, 0, 0 );
        ok( $words =~ /I617U RESULT 1\|/
              && _slurp617($tgt) eq $payload617u && !-e $src,
            '617 in-place control: an unfaulted overwrite publishes the payload exact and consumes the source' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
}

# 617 Windows replace loop (hostile, 20 Dec 2026). The
# in-place helper now refuses to unlink or truncate a
# pre-existing entry, but its caller _replace_state_file
# still destroys the prior itself: when rename is denied
# and the source is movable, the Windows retry loop
# unlinks the existing target on the FIRST attempt,
# before any road has succeeded. If rename and PowerShell
# stay denied and the in-place write faults at close, the
# call dies loud with the proven prior record gone
# altogether (staged: readable {"pid":9} prior, target
# absent after, source consumed too) - a failed publish
# must stand the prior exact, the same contract as every
# other 617 writer. Mechanism undictated (hold and
# restore, in-place before any unlink, refuse the unlink
# until a road stands); an unreadable prior can only be
# preserved by never unlinking it. Controls: rename and
# PowerShell denied but the in-place write unfaulted must
# still publish the payload exact, so refusing every
# replace reds; absent and dangling targets stand as
# they stood. Scratch only, no device touched: rename
# and PowerShell are stubbed denied in a child, the
# buffered close failure and prior-read failure are
# CORE::GLOBAL faults installed before the modules
# compile, and the child's _unlink_path records every
# call and refuses any path outside its own tempdir.
# Ruth's visitor attack (20 Dec 2026) widened the entry
# class: the loop's -e unlink also takes a symlink to a
# readable regular file (link destroyed, backing left)
# and a FIFO the helper itself refuses named, and a
# hold-and-restore-regular-only fix would green every
# regular pin while restoring a plain file where the
# link stood and destroying the FIFO outright. So the
# entry itself is judged, not only its bytes: faulted
# link exact with backing exact, FIFO standing, both
# dying loud, mechanism undictated (judge the entry
# before any unlink, in substance). And the success
# road is pinned against an in-place-only fix: readable
# prior, the in-place close fault armed, rename denied
# while the target exists and real once it is gone must
# still publish the payload exact by rename after
# unlink, the normal Windows collision case. The
# unreadable never-unlink cell stands ruled beside it.
SKIP: {
    skip '617 Windows replace cells drive the Windows roads from POSIX (symlink, CORE fault child); Windows leg owed named, never a pass', 16
      if $^O eq 'MSWin32';
    require POSIX;
    my $child617r = <<'I617R';
        our ( $TGT617R, $FAULT617R, $FAILREAD617R, $WFD617R, $RFD617R, $PARTIAL617R, $PRINT617R );
        BEGIN {
            ( $TGT617R, $FAULT617R, $FAILREAD617R ) = @ARGV[ 2, 3, 4 ];
            $PARTIAL617R = $ARGV[6] // 0;
            $PRINT617R = $ARGV[7] // 0;
            # print itself cannot be overridden, and a buffered
            # print to a full device faults at close, so a print
            # failure with close succeeding is staged as a tied
            # handle over the really-truncated file: PRINT and
            # WRITE fail ENOSPC, CLOSE succeeds. A close-only
            # check cannot green it (June, 20 Dec 2026).
            { package I617TieR;
              sub TIEHANDLE { bless {}, shift }
              sub PRINT  { CORE::print "I617R PRINTFAULT\n"; $! = 28; 0 }
              sub PRINTF { CORE::print "I617R PRINTFAULT\n"; $! = 28; 0 }
              sub WRITE  { CORE::print "I617R PRINTFAULT\n"; $! = 28; 0 }
              sub CLOSE { 1 } sub BINMODE { 1 } sub FILENO { -1 } }
            require Symbol;
            *CORE::GLOBAL::open = sub (*;$@) {
                if ( defined $_[0] && !ref $_[0] ) {
                    my $g = Symbol::qualify_to_ref( $_[0], scalar caller );
                    return @_ >= 3 ? CORE::open( $g, $_[1], @_[ 2 .. $#_ ] )
                      : CORE::open( $g, $_[1] );
                }
                if ( $FAILREAD617R && @_ >= 3 && $_[1] =~ /\A<(?::|\z)/
                    && defined $_[2] && !ref $_[2] && $_[2] eq $TGT617R ) {
                    $! = 13;
                    return 0;
                }
                my $r = @_ >= 3 ? CORE::open( $_[0], $_[1], @_[ 2 .. $#_ ] )
                  : @_ == 2 ? CORE::open( $_[0], $_[1] )
                  :           CORE::open( $_[0] );
                if ( $r && @_ >= 3 && $_[1] =~ /\A>(?::|\z)/ && defined $_[2]
                    && !ref $_[2] && $_[2] eq $TGT617R ) {
                    $WFD617R->{ fileno( $_[0] ) } = 1;
                    if ($PRINT617R) { CORE::close( $_[0] ); tie *{ $_[0] }, 'I617TieR'; }
                }
                if ( $r && @_ >= 3 && $_[1] =~ /\A<(?::|\z)/ && defined $_[2]
                    && !ref $_[2] && $_[2] eq $TGT617R ) {
                    $RFD617R->{ fileno( $_[0] ) } = 1;
                }
                return $r;
            };
            *CORE::GLOBAL::close = sub (;*) {
                delete $RFD617R->{ fileno( $_[0] ) }
                  if @_ && defined fileno( $_[0] );
                if ( $FAULT617R && @_ && defined fileno( $_[0] )
                    && $WFD617R->{ fileno( $_[0] ) } ) {
                    delete $WFD617R->{ fileno( $_[0] ) };
                    CORE::close( $_[0] );
                    print "I617R CLOSEFAULT\n";
                    $! = 28;
                    return 0;
                }
                return @_ ? CORE::close( $_[0] ) : CORE::close();
            };
            *CORE::GLOBAL::readline = sub (;*) {
                if ( $PARTIAL617R && @_ && defined fileno( $_[0] )
                    && $RFD617R->{ fileno( $_[0] ) } ) {
                    delete $RFD617R->{ fileno( $_[0] ) };
                    print "I617R PARTIALREAD\n";
                    $! = 5;
                    return 'I617PARTIAL';
                }
                return @_ ? CORE::readline( $_[0] ) : CORE::readline();
            };
        }
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::PathRegistry;
        my ( $h, $src, $tgt ) = @ARGV[ 0, 1, 2 ];
        my $paths = Developer::Dashboard::PathRegistry->new( home => $h );
        my $f = Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => $f, paths => $paths );
        no warnings 'redefine';
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
        my $rename_after617r = $ARGV[5] // 0;
        *Developer::Dashboard::CollectorRunner::_rename_path = sub {
            my ( undef, $s, $t ) = @_;
            if ( $rename_after617r && !-e $t && !-l $t ) {
                my $r = CORE::rename( $s, $t );
                print "I617R RENAMED\n" if $r;
                return $r;
            }
            $! = 13;
            return 0;
        };
        *Developer::Dashboard::CollectorRunner::_replace_path_via_powershell =
          sub { return ( 0, 'ps denied' ) };
        *Developer::Dashboard::CollectorRunner::_unlink_path = sub {
            my ($p) = $_[1];
            print "I617R UNLINK $p\n";
            return 0 if index( $p, "$h/" ) != 0;
            return CORE::unlink($p);
        };
        my $ret;
        my $ok;
        if ( $ARGV[8] ) {
            my @r;
            $ok = eval { @r = $runner->_overwrite_state_file_in_place( $src, $tgt ); 1 };
            $ret = $r[0];
            my $text = $r[1] // '';
            $text =~ s/\s+/ /g;
            print "I617R HELPER " . ( $r[0] ? 1 : 0 ) . "|$text\n" if $ok;
        }
        else { $ok = eval { $ret = $runner->_replace_state_file( $src, $tgt ); 1 }; }
        my $err = $@ // '';
        $err =~ s/\s+/ /g;
        print $ok ? "I617R RESULT " . ( $ret ? 1 : 0 ) . "\n"
          : "I617R DIED " . substr( $err, 0, 4000 ) . "\n";
I617R
    my $run617r = sub {
        my ( $h, $src, $tgt, $fault, $failread, $rename_after, $partial, $printfault, $direct ) = @_;
        my $words = '';
        {
            local $ENV{PERL5LIB} = _child_perl5lib();
            open my $ph, '-|', '/bin/sh', '-c', 'exec "$@" 2>&1', 'sh',
              $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch",
              '-e', $child617r, $h, $src, $tgt, $fault, $failread, $rename_after // 0, $partial // 0, $printfault // 0, $direct // 0
              or die "i617 replace child: $!";
            local $/;
            $words = <$ph> // '';
            CORE::close $ph;
        }
        return $words;
    };
    my $prior617r   = '{"pid":9,"ticks":111}';
    my $payload617r = '{"pid":617,"note":"replace"}';
    my $stage617r   = sub {
        my $h = tempdir( CLEANUP => 1 );
        _write_raw( "$h/state.pending", $payload617r );
        return ( $h, "$h/state.pending", "$h/state.json" );
    };
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617R DIED .*(?:Unable|failed|refus)/i
              && -f $tgt && _slurp617($tgt) eq $prior617r,
            '617 replace: rename and PowerShell denied and the in-place write faulted, the call dies loud and the readable proven prior stands byte-exact, never unlinked away on a failed publish' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 1, 1 );
        ok( $words =~ /I617R DIED .*(?:Unable|failed|refus|unreadable)/i
              && index( $words, "I617R UNLINK $tgt\n" ) < 0
              && -f $tgt && _slurp617($tgt) eq $prior617r,
            '617 replace: an unreadable prior is never unlinked by the retry loop, it stands byte-exact and the failed publish dies loud' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, '' );
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617R DIED .*(?:Unable|failed|refus)/i
              && -f $tgt && _slurp617($tgt) eq '',
            '617 replace: an empty readable prior stands empty exact after a wholly failed publish, no truthiness guard' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617R CLOSEFAULT/
              && $words =~ /I617R DIED .*(?:Unable|failed)/i
              && !-e $tgt && !-l $tgt,
            '617 replace control: a wholly failed publish over an absent target dies loud and leaves no torn file' )
          or diag "words=$words";
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        my $linked = symlink "$h/backing.json", $tgt;
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $linked && $words =~ /I617R DIED .*(?:Unable|failed|refus)/i
              && -l $tgt && ( readlink($tgt) // '' ) eq "$h/backing.json"
              && !-e "$h/backing.json" && !-l "$h/backing.json",
            '617 replace control: a dangling symlink target stands exact with no backing after a wholly failed publish' )
          or diag "words=$words";
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 0, 0 );
        ok( $words =~ /I617R RESULT 1/
              && _slurp617($tgt) eq $payload617r,
            '617 replace control: rename and PowerShell denied but the in-place write unfaulted still publishes the payload exact, no over-refusal' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( "$h/backing.json", $prior617r );
        my $linked = symlink "$h/backing.json", $tgt;
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $linked && $words =~ /I617R DIED .*(?:Unable|failed|refus)/i
              && -l $tgt && ( readlink($tgt) // '' ) eq "$h/backing.json"
              && _slurp617("$h/backing.json") eq $prior617r,
            '617 replace: a symlink to a readable regular prior stands as that exact link with its backing byte-exact after a wholly failed publish, never unlinked away nor restored as a plain file' )
          or diag "words=$words link=" . ( -l $tgt ? 1 : 0 )
            . " backing=" . _slurp617("$h/backing.json");
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        my $made = POSIX::mkfifo( $tgt, 0600 );
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $made && $words =~ /I617R DIED .*(?:Unable|failed|refus)/i
              && -p $tgt,
            '617 replace: a non-regular FIFO target is refused standing after a wholly failed publish, never unlinked by the retry loop the helper would refuse it in' )
          or diag "words=$words fifo=" . ( -p $tgt ? 1 : 0 );
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 1, 0, 1 );
        ok( $words =~ /I617R CLOSEFAULT/ && $words =~ /I617R DIED/
              && -f $tgt && !-l $tgt && _slurp617($tgt) eq $prior617r
              && -f $src && _slurp617($src) eq $payload617r,
            '617 replace: a faulted in-place overwrite over a readable prior fails loudly, preserves the prior exact, and leaves the source unconsumed' )
          or diag "words=$words target=" . _slurp617($tgt);
    }

    {
        # Hostile 20 Dec: a read that returns bytes AND an
        # error is a partial prior, never whole. Holding it
        # unlinks the proven record and restores the partial.
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 1, 0, 0, 1 );
        ok( $words =~ /I617R PARTIALREAD/
              && $words =~ /I617R DIED .*(?:Unable|failed|refus|unreadable)/i
              && -f $tgt && _slurp617($tgt) eq $prior617r,
            '617 replace: a partial prior read (bytes plus error) is never held as whole at caller or helper, the proven prior stands byte-exact and the publish dies loud' )
          or diag "words=$words target=" . _slurp617($tgt);
    }
    {
        # The restore write is publication too: its close
        # fault must be named, never silent truncated prior.
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 1, 0 );
        ok( $words =~ /I617R CLOSEFAULT/
              && $words =~ /I617R DIED/
              && $words =~ /(?:prior .*could not be restored|restore .*?(?:fail|unable))/i,
            '617 replace: a faulted restore close is named in the death, the held prior is never silently lost to an unchecked print or close' )
          or diag "words=$words";
    }

    # June visitor (20 Dec 2026). Symlink policy on the
    # SUCCESS road, Ryan ruled: preserved and refused
    # loudly, never written through. The faulted cell above
    # cannot see it - unfaulted, the helper's -f follows the
    # link and publishes into the backing as success.
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( "$h/backing.json", $prior617r );
        my $linked = symlink "$h/backing.json", $tgt;
        my $words = $run617r->( $h, $src, $tgt, 0, 0 );
        ok( $linked && $words =~ /I617R DIED .*(?:refus|symlink|link|not a regular)/i
              && -l $tgt && ( readlink($tgt) // '' ) eq "$h/backing.json"
              && _slurp617("$h/backing.json") eq $prior617r
              && -f $src && _slurp617($src) eq $payload617r,
            '617 replace: an unfaulted symlink to a regular prior is refused loudly on the success road, link and backing byte-exact and the source unconsumed, never written through' )
          or diag "words=$words backing=" . _slurp617("$h/backing.json")
            . " src=" . ( -f $src ? _slurp617($src) : 'gone' );
    }
    {
        # Restore print failure, close succeeding: every
        # target print faults, no close fault at all, so a
        # close-only restore check greens nothing here.
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 0, 0, 0, 0, 1 );
        ok( $words =~ /I617R PRINTFAULT/ && $words !~ /CLOSEFAULT/
              && $words =~ /I617R DIED/
              && $words =~ /(?:prior .*could not be restored|restore .*?(?:fail|unable))/i,
            '617 replace: a faulted restore print with close succeeding is named in the death, a close-only check never greens an unchecked print' )
          or diag "words=$words";
    }
    # The helper restore seat driven directly, not assumed
    # the caller's road: a locked source reaches the helper
    # before the caller judges the entry at all.
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( "$h/backing.json", $prior617r );
        my $linked = symlink "$h/backing.json", $tgt;
        my $words = $run617r->( $h, $src, $tgt, 0, 0, 0, 0, 0, 1 );
        ok( $linked && $words =~ /I617R HELPER 0\|.*(?:refus|symlink|link|not a regular)/i
              && -l $tgt && ( readlink($tgt) // '' ) eq "$h/backing.json"
              && _slurp617("$h/backing.json") eq $prior617r && -f $src,
            '617 helper: the in-place helper itself refuses an unfaulted symlink loudly, link and backing exact, source standing' )
          or diag "words=$words backing=" . _slurp617("$h/backing.json");
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 1, 0, 0, 0, 0, 1 );
        ok( $words =~ /I617R CLOSEFAULT/
              && $words =~ /I617R HELPER 0\|/
              && $words =~ /(?:prior .*could not be restored|restore .*?(?:fail|unable))/i,
            '617 helper: a faulted helper restore close is named in its own error, never silently lost' )
          or diag "words=$words";
    }
    {
        my ( $h, $src, $tgt ) = $stage617r->();
        _write_raw( $tgt, $prior617r );
        my $words = $run617r->( $h, $src, $tgt, 0, 0, 0, 0, 1, 1 );
        ok( $words =~ /I617R PRINTFAULT/ && $words !~ /CLOSEFAULT/
              && $words =~ /I617R HELPER 0\|/
              && $words =~ /(?:prior .*could not be restored|restore .*?(?:fail|unable))/i,
            '617 helper: a faulted helper restore print with close succeeding is named in its own error' )
          or diag "words=$words";
    }
}

# 617 CRLF source-cleanup case: the deciding leg is
# Windows, so this block skips nothing. A successful raw
# overwrite must stay committed when source cleanup fails;
# the call must not misclassify the committed target as a
# failed publication and tear down its live writer. Raw
# slurp here, never _slurp617 (text). Child is a script
# file with its own output file, no /bin/sh, forward slashes.
{
    my $child617w = <<'I617W';
        our ( $TGT617W, $WFD617W );
        BEGIN {
            $TGT617W = $ARGV[2];
            open STDOUT, '>', $ARGV[4] or die $!;
            open STDERR, '>&', \*STDOUT;
            require Symbol;
            *CORE::GLOBAL::open = sub (*;$@) {
                if ( defined $_[0] && !ref $_[0] ) {
                    my $g = Symbol::qualify_to_ref( $_[0], scalar caller );
                    return @_ >= 3 ? CORE::open( $g, $_[1], @_[ 2 .. $#_ ] )
                      : CORE::open( $g, $_[1] );
                }
                my $r = @_ >= 3 ? CORE::open( $_[0], $_[1], @_[ 2 .. $#_ ] )
                  : @_ == 2 ? CORE::open( $_[0], $_[1] )
                  :           CORE::open( $_[0] );
                $WFD617W->{ fileno( $_[0] ) } = 1
                  if $r && @_ >= 3 && $_[1] =~ /\A>(?::|\z)/
                  && defined $_[2] && !ref $_[2] && $_[2] eq $TGT617W;
                return $r;
            };
            *CORE::GLOBAL::close = sub (;*) {
                if ( $ENV{I617W_CLOSEFAULT} && @_ && defined fileno( $_[0] ) && $WFD617W->{ fileno( $_[0] ) } ) {
                    delete $WFD617W->{ fileno( $_[0] ) };
                    CORE::close( $_[0] );
                    print "I617W CLOSEFAULT\n";
                    $! = 28;
                    return 0;
                }
                return @_ ? CORE::close( $_[0] ) : CORE::close();
            };
        }
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::PathRegistry;
        my ( $h, $src, $tgt ) = @ARGV[ 0, 1, 2 ];
        my $paths = Developer::Dashboard::PathRegistry->new( home => $h );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            paths => $paths );
        no warnings 'redefine';
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_rename_path = sub { $! = 13; 0 };
        *Developer::Dashboard::CollectorRunner::_replace_path_via_powershell =
          sub { return ( 0, 'ps denied' ) };
        *Developer::Dashboard::CollectorRunner::_unlink_path = sub {
            my ($p) = $_[1];
            print "I617W UNLINK $p\n";
            if ( $p eq $src ) {
                $! = 13;
                return 0;
            }
            return CORE::unlink($p);
        };
        if ( $ARGV[3] ) {
            my @r = eval { $runner->_overwrite_state_file_in_place( $src, $tgt ) };
            print "I617W HELPER " . ( $r[0] ? 1 : 0 ) . " " . ( $r[1] // '' ) . " $@\n";
        }
        else {
            my $ok = eval { $runner->_replace_state_file( $src, $tgt ); 1 };
            print $ok ? "I617W RESULT 1\n" : "I617W DIED $@\n";
        }
I617W
    my $raw617w = sub {
        open my $fh, '<:raw', $_[0] or return undef;
        local $/;
        my $b = <$fh>;
        CORE::close $fh;
        return $b // '';
    };
    my $run617w = sub {
        my ($direct) = @_;
        my $h = tempdir( CLEANUP => 1 );
        $h =~ s{\\}{/}g;
        my $prior = "{\"pid\":9,\"ticks\":111}\r\nbare\nend\r\n";
        _write_raw( "$h/state.pending", '{"pid":617,"state":"new"}' );
        _write_raw( "$h/state.json",    $prior );
        _write_raw( "$h/child.pl",      $child617w );
        local $ENV{PERL5LIB} = _child_perl5lib();
        system $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch",
          "$h/child.pl", $h, "$h/state.pending", "$h/state.json", $direct, "$h/out";
        return ( $prior, $raw617w->("$h/state.json"), $raw617w->("$h/out") // '', -e "$h/state.pending" );
    };
    {
        my ( $prior, $got, $words, $source_stands ) = $run617w->(0);
        ok( $words =~ /I617W RESULT 1/
              && defined $got && $got eq '{"pid":617,"state":"new"}'
              && $source_stands,
            '617 CRLF: a complete new record remains committed when Windows source cleanup fails, and the failure is not misreported as failed publication' )
          or diag "words=$words got=" . unpack( 'H*', $got // '' );
    }
    {
        my ( $prior, $got, $words, $source_stands ) = $run617w->(1);
        ok( $words =~ /I617W HELPER 1/ && $words =~ /Unable to remove replaced state source/
              && defined $got && $got eq '{"pid":617,"state":"new"}'
              && $source_stands,
            '617 CRLF helper: the in-place helper reports committed publication and names failed source cleanup' )
          or diag "words=$words got=" . unpack( 'H*', $got // '' );
    }
}

# 617 identity census, .pid-named collector (Ruth's 574
# visitor ground, 20 Dec 2026, judged in here: the stop
# and update truth is 574's, the identity record census
# is 617/479 ground). _identity_records reads a collectors
# root entry ending .pid as a pidfile and moves on, so a
# legal collector named i617c.pid standing directory-only
# (loop.json token-exact, no i617c.pid.pid, not configured)
# is never admitted: it cannot prove as its own kind by
# its record, and the cross-kind refusal never sees it, so
# a vouched candidate stands proven the serve where a
# token-exact collector record on disk should refuse it
# outright (the marker word alone no longer proves a
# kind, hostile ten; vouched and descent are the limbs
# left). Controls: an ordinary directory-only collector
# and a .pid-named one whose pidfile stands are both
# admitted today, so the name shape is legal and only the
# directory-only census is at fault. Mechanism undictated
# (loop.json directory judged before the suffix, or both
# names admitted and each judged whole).
SKIP: {
    skip '617 census cells are POSIX here; Windows leg owed named, never a pass', 5
      if $^O eq 'MSWin32';
    my $h = tempdir( CLEANUP => 1 );
    my ( $m, $pp, undef, undef, $rr ) = _manager($h);
    my $root = $pp->collectors_root;
    make_path($root) if !-d $root;
    my %pid617c;
    my $stage617c = sub {
        my ( $name, $pidfile ) = @_;
        my $pid = _sleeper();
        $pid617c{$name} = $pid;
        my $dir = $pp->collector_dir($name);
        make_path($dir) if !-d $dir;
        my %id = $rr->_loop_identity_fields($pid);
        _write_raw( File::Spec->catfile( $dir, 'loop.json' ),
            { pid => $pid, status => 'running', name => $name, %id } );
        _write_raw( File::Spec->catfile( $root, "$name.pid" ), "$pid\n" )
          if $pidfile;
        return \%id;
    };
    my $id617c = $stage617c->( 'i617c.pid', 0 );
    $stage617c->( 'i617d.pid', 1 );
    $stage617c->( 'i617plain', 0 );
    ok( ( defined $id617c->{startticks} || defined $id617c->{starttime} )
          && -f File::Spec->catfile( $pp->collector_dir('i617c.pid'), 'loop.json' )
          && !-e File::Spec->catfile( $root, 'i617c.pid.pid' )
          && 3 == scalar keys %{{ map { $_ => 1 } values %pid617c }},
        '617 census premise: a token-exact .pid-named collector stands directory-only, no pidfile, beside two distinct controls' );
    my @records617c = $m->_identity_records;
    my $admitted617c = sub {
        my ($name) = @_;
        return scalar grep {
            ( $_->{pid} // 0 ) == $pid617c{$name}
              && ( $_->{kind} // '' ) eq 'collector'
              && ( $_->{name} // '' ) eq $name
        } @records617c;
    };
    ok( $admitted617c->('i617plain') && $admitted617c->('i617d.pid')
          && _gate617( $m, [ $pid617c{'i617d.pid'} ], kind => 'collector' )->{ $pid617c{'i617d.pid'} },
        '617 census control: an ordinary directory-only collector and a .pid-named one whose pidfile stands are admitted, the name shape legal and provable' )
      or diag 'records=' . join( ',', map { ( $_->{name} // '?' ) . ':' . ( $_->{pid} // '?' ) } @records617c );
    ok( $admitted617c->('i617c.pid'),
        '617 census: a directory-only .pid-named collector record is admitted under its whole name and kind, never dropped as a pidfile' )
      or diag 'records=' . join( ',', map { ( $_->{name} // '?' ) . ':' . ( $_->{pid} // '?' ) } @records617c );
    ok( _gate617( $m, [ $pid617c{'i617c.pid'} ], kind => 'collector' )->{ $pid617c{'i617c.pid'} },
        '617 census: that collector proves as its own kind by its token-exact record' );
    ok( !_gate617( $m, [ $pid617c{'i617c.pid'} ],
            kind => 'serve', vouched => [ $pid617c{'i617c.pid'} ] )->{ $pid617c{'i617c.pid'} }
          && kill( 0, $pid617c{'i617c.pid'} ),
        '617 census: the token-exact collector record refuses its holder the serve outright, vouched and all, and it stands unsignalled' );
}

# Hostile cb8eb31e combination pass: two roads the checked
# pidfile round left publishing a bare pid beside NO proven
# record. (1) Loop adopt with the record lost: the state
# writer drops the other live pid for want of a token nobody
# read, then the adopt publishes the bare pidfile anyway and
# returns the pid adopted - a pid-less running claim beside
# an unproven pidfile, although the loop's token was
# readable all along. (2) Foreground serve, own token
# unreadable: the starting record rightly mints nothing and
# warns, then the serve writes the bare web pidfile anyway.
# Contract, Ryan's standing ruling: no unproven bare pid
# ever persisted. Adopt readable stands complete exact;
# adopt unreadable publishes no pidfile and no false claim,
# loud, the pre-existing loop unsignalled (returning its pid
# to refuse a duplicate, or dying qualified, both stand).
# Foreground tokenless serves loud with nothing persisted,
# or refuses before serving - never a bare pidfile.
{
    my $adopt617h = sub {
        my ($unreadable) = @_;
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths, $f, undef, $runner ) = _manager($h);
        make_path( $paths->collectors_root );
        make_path( $paths->collector_dir('i617.adopt') );
        my $standing = _sleeper();
        my %id = $runner->_loop_identity_fields($standing);
        my $ret;
        my ( $ok, $err, $warn ) = _captured617( sub {
            no warnings qw(redefine once);
            local *Developer::Dashboard::CollectorRunner::_find_running_loop =
              sub { $standing };
            local *Developer::Dashboard::CollectorRunner::_is_managed_loop =
              sub { 1 };
            if ($unreadable) {
                my $real = \&Developer::Dashboard::CollectorRunner::_loop_identity_fields;
                local *Developer::Dashboard::CollectorRunner::_loop_identity_fields =
                  sub { my %r = $real->(@_); delete @r{qw(startticks starttime)}; return %r };
                $ret = $runner->_adopt_existing_loop_if_running(
                    pidfile => $runner->_pidfile('i617.adopt'), name => 'i617.adopt',
                    title => 'd2 collector loop: i617.adopt', interval => 30,
                    schedule_mode => 'interval' );
            }
            else {
                $ret = $runner->_adopt_existing_loop_if_running(
                    pidfile => $runner->_pidfile('i617.adopt'), name => 'i617.adopt',
                    title => 'd2 collector loop: i617.adopt', interval => 30,
                    schedule_mode => 'interval' );
            }
        } );
        return ( $runner, $paths, $standing, \%id, $ret, $ok, $err, $warn );
    };
    SKIP: {
        my ( $runner, $paths, $standing, $id, $ret, $ok, $err, $warn ) =
          $adopt617h->(0);
        skip 'no identity token readable on this leg; adopt cells owed named, never a pass', 2
          if !defined $id->{startticks} && !defined $id->{starttime};
        my $record = _read617( sub { $runner->loop_state('i617.adopt') } );
        ok( $ok && ( $ret // 0 ) == $standing && kill( 0, $standing )
              && ( $record->{pid} // 0 ) == $standing
              && ( $record->{status} // '' ) eq 'running'
              && _token_exact( $record, $id )
              && ( $record->{kind} // '' ) eq 'collector'
              && ( $record->{runtime} // '' ) eq $paths->state_root
              && ( $record->{home} // '' ) eq $paths->home
              && _slurp617( $runner->_pidfile('i617.adopt') ) eq $standing,
            '617 hostile: a loop adopt with the record lost stands complete token-exact beside its pidfile, never a pid-less claim and a bare pid' )
          or diag "standing=$standing ret=" . ( $ret // 'undef' )
            . " err=$err warn=$warn record pid=" . ( $record->{pid} // 'none' )
            . " ticks=" . ( $record->{startticks} // 'none' )
            . " pidfile=" . _slurp617( $runner->_pidfile('i617.adopt') );
        my ( $r2, undef, $s2, undef, $ret2, $ok2, $err2, $warn2 ) =
          $adopt617h->(1);
        my $record2 = _read617( sub { $r2->loop_state('i617.adopt') } );
        # Return load-bearing (Ruth attack): start_loop
        # spawns on undef, so warn+nothing+undef duplicates
        # the live unproven loop. Qualified death, or the
        # exact standing pid - never undef, never another.
        ok( kill( 0, $s2 ) && !-e $r2->_pidfile('i617.adopt')
              && !( $record2->{pid} // 0 )
              && ( $record2->{status} // '' ) ne 'running'
              && ( $ok2 ? ( $ret2 // 0 ) == $s2
                        : $err2 =~ /(?:token|identity|unproven|proven)/i )
              && "$err2$warn2" =~ /(?:token|identity|unproven|proven)/i,
            '617 hostile: a loop adopt whose token cannot be read publishes no bare pidfile and no false running claim, loud, the pre-existing loop unsignalled, returning its exact pid or dying qualified, never undef to spawn a duplicate' )
          or diag "standing=$s2 ret=" . ( $ret2 // 'undef' )
            . " err=$err2 warn=$warn2 status=" . ( $record2->{status} // 'none' )
            . " pidfile=" . _slurp617( $r2->_pidfile('i617.adopt') );
    }
    for my $unreadable ( 1, 0 ) {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths, $f ) = _manager($h);
        my ( $during_pidfile, $ran ) = ( '(never ran)', 0 );
        my $ret;
        my ( $ok, $err, $warn ) = _captured617( sub {
            no warnings qw(redefine once);
            local *Developer::Dashboard::RuntimeManager::_refuse_start_over_standing_record = sub { 1 };
            local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { 1 };
            local *Developer::Dashboard::RuntimeManager::_start_websocket_companion = sub { 1 };
            local *Developer::Dashboard::RuntimeManager::_stop_companion_before_web_end = sub { 1 };
            local *I617FgServer::run = sub {
                $ran = 1;
                $during_pidfile = -e $f->resolve_file('web_pid')
                  ? _slurp617( $f->resolve_file('web_pid') ) : '(none)';
                return 617 };
            $m->{app_builder} = sub { bless {}, 'I617FgServer' };
            if ($unreadable) {
                my $real = \&Developer::Dashboard::RuntimeManager::_record_identity_fields;
                local *Developer::Dashboard::RuntimeManager::_record_identity_fields =
                  sub { my %r = $real->(@_); delete @r{qw(startticks starttime)}; return %r };
                $ret = $m->start_web( host => '127.0.0.1', port => _free_port(),
                    workers => 1, foreground => 1 );
            }
            else {
                $ret = $m->start_web( host => '127.0.0.1', port => _free_port(),
                    workers => 1, foreground => 1 );
            }
        } );
        if ($unreadable) {
            ok( "$err$warn" =~ /(?:token|identity|unproven)/i
                  && $during_pidfile !~ /\A\d+\s*\z/
                  && !-e $f->resolve_file('web_pid')
                  && !( _read617( sub { $m->web_state } )->{pid} // 0 ),
                '617 hostile: a foreground serve with no readable own token persists no bare pidfile and no tokenless record, loud, serving or refusing' )
              or diag "ran=$ran ret=" . ( $ret // 'undef' )
                . " during_pidfile=$during_pidfile err=$err warn=$warn";
        }
        else {
            ok( $ok && $ran && ( $ret // 0 ) == 617
                  && $during_pidfile =~ /\A$$\n?\z/,
                '617 hostile control: a tokened foreground serve runs under its pidfile' )
              or diag "ran=$ran ret=" . ( $ret // 'undef' )
                . " during_pidfile=$during_pidfile err=$err warn=$warn";
        }
    }
}

# Hostile 04d53567 combination: the adopt gate proves the
# holder, then its token is read after the judgement. A
# holder that dies in that window and whose pid is reissued
# mints the STRANGER's token proven under this loop - a
# later stop rechecks the record exact and signals the
# stranger (the CR claim re-read shape, here with no
# snapshot). Modelled fairly: the replacement happens at
# the identity read, so the gate is true before it and
# false after; token-first-then-gate and gate-token-recheck
# both green, gate-then-token-unrechecked reds.
{
    my $h = tempdir( CLEANUP => 1 );
    my ( undef, $paths, undef, undef, $runner ) = _manager($h);
    make_path( $paths->collectors_root );
    make_path( $paths->collector_dir('i617.reissued') );
    my $standing = _sleeper();
    sleep 0.25;
    my $stranger = _sleeper();
    my %id_a = $runner->_loop_identity_fields($standing);
    my %id_b = $runner->_loop_identity_fields($stranger);
    SKIP: {
        skip 'no distinct identity tokens on this leg; reissued adopt cell owed named, never a pass', 1
          if !( defined $id_a{startticks} && defined $id_b{startticks}
                && $id_a{startticks} ne $id_b{startticks} );
        my $replaced = 0;
        my $ret;
        my ( $ok, $err, $warn ) = _captured617( sub {
            no warnings qw(redefine once);
            local *Developer::Dashboard::CollectorRunner::_find_running_loop =
              sub { $standing };
            local *Developer::Dashboard::CollectorRunner::_is_managed_loop =
              sub { $replaced ? 0 : 1 };
            local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop =
              sub { 0 };
            my $real = \&Developer::Dashboard::CollectorRunner::_loop_identity_fields;
            local *Developer::Dashboard::CollectorRunner::_loop_identity_fields = sub {
                return $real->(@_) if ( $_[1] // 0 ) != $standing;
                $replaced = 1;
                return %id_b;
            };
            $ret = $runner->_adopt_existing_loop_if_running(
                pidfile => $runner->_pidfile('i617.reissued'), name => 'i617.reissued',
                title => 'd2 collector loop: i617.reissued', interval => 30,
                schedule_mode => 'interval' );
        } );
        my $record = _read617( sub { $runner->loop_state('i617.reissued') } );
        ok( kill( 0, $standing ) && kill( 0, $stranger )
              && !( $record->{pid} // 0 )
              && !-e $runner->_pidfile('i617.reissued')
              && ( $ok ? !defined $ret
                       : $err =~ /(?:token|identity|unproven|proven|reissued|replaced)/i ),
            '617 hostile: a loop holder replaced between the adopt gate and the token read mints no proven record or pidfile for the stranger, and is never claimed adopted' )
          or diag "standing=$standing stranger=$stranger ret=" . ( $ret // 'undef' )
            . " err=$err warn=$warn record pid=" . ( $record->{pid} // 'none' )
            . " ticks=" . ( $record->{startticks} // 'none' )
            . " stranger ticks=$id_b{startticks}";
    }
}
# Ruth 37dc55fe, same window on the spawn roads: the
# anchor token is captured at spawn, then the identity is
# read separately and published never compared to it. A
# child that dies and whose pid is reissued between the
# two reads mints the STRANGER's ticks proven starting or
# running beside a pidfile, and a later stop proves that
# record exact and signals the stranger. Modelled like
# the adopt cell above, at the one token reader: the
# anchor read is real, every later read of that number
# answers the stranger's generation, so an anchored
# teardown rechecks the moved holder and signals nobody.
# Contract ruled: identity must match the anchor
# generation, never minted from the anchor on a failed
# or moved read; no record, no pidfile, qualified loud
# death. Replacement before the anchor is a named
# residual (no gate exists to recheck), not demanded.
{
    for my $road (qw(loop supervisor)) {
        my $h = tempdir( CLEANUP => 1 );
        my ( $m, $paths, undef, undef, $runner ) = _manager($h);
        make_path( $paths->collectors_root );
        make_path( $paths->collector_dir('i617.anchor') );
        $m->_write_collector_supervisor_state( { status => 'starting',
            watched_names => ['i617.anchor'] } );
        my $holder = _sleeper();
        sleep 0.25;
        my $stranger = _sleeper();
        my $tok_a = $road eq 'loop'
          ? $runner->_loop_start_token($holder) : $m->_identity_token($holder);
        my $tok_b = $road eq 'loop'
          ? $runner->_loop_start_token($stranger) : $m->_identity_token($stranger);
        SKIP: {
            skip "no distinct identity ticks on this leg; reissued $road spawn cells owed named, never a pass", 2
              if !( $tok_a && $tok_b && defined $tok_a->{ticks}
                    && defined $tok_b->{ticks}
                    && $tok_a->{ticks} ne $tok_b->{ticks} );
            for my $replaced ( 1, 0 ) {
                # Ruth d74b60a8: the second cell is a RETRY in
                # the SAME home the refused spawn left, never
                # a fresh one. A fix leaving refused state
                # that blocks or poisons the retry (loop: a
                # record or pidfile claim; supervisor: more
                # than the pid-less starting watched state
                # that stood before) must red here, and the
                # matching retry standing exact proves no
                # latch and no over-refusal in one cell.
                my ( $m2, $p2, $r2 ) = ( $m, $paths, $runner );
                my $before;
                if ( !$replaced ) {
                    my $pre = $road eq 'loop'
                      ? _read617( sub { $r2->loop_state('i617.anchor') } )
                      : _read617( sub { $m2->_collector_supervisor_state } );
                    my $pre_pidfile = $road eq 'loop'
                      ? $r2->_pidfile('i617.anchor')
                      : $m2->_collector_supervisor_pidfile;
                    $before = !( $pre->{pid} // 0 ) && !-e $pre_pidfile
                      && ( $road eq 'loop'
                        ? ( $pre->{status} // '' ) !~ /\A(?:running|starting)\z/
                        : ( $pre->{status} // '' ) eq 'starting'
                          && !( $pre->{startticks} // '' )
                          && join( ',', @{ $pre->{watched_names} || [] } )
                            eq 'i617.anchor' );
                    diag "road=$road pre-retry pid=" . ( $pre->{pid} // 'none' )
                      . " status=" . ( $pre->{status} // 'none' )
                      . " pidfile=" . ( -e $pre_pidfile ? 'standing' : 'none' )
                      if !$before;
                }
                my $reads = 0;
                my $ret;
                my ( $ok, $err, $warn ) = _captured617( sub {
                    no warnings qw(redefine once);
                    local *Developer::Dashboard::Collector::write_job = sub { 1 };
                    local *Developer::Dashboard::CollectorRunner::_windows_background_loop_command =
                      sub { ( $^X, '-e', '1' ) };
                    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command =
                      sub { $holder };
                    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_running =
                      sub { 0 };
                    local *Developer::Dashboard::RuntimeManager::_background_collector_supervisor_command =
                      sub { ( $^X, '-e', '1' ) };
                    local *Developer::Dashboard::GoRoutine::spawn = sub { $holder };
                    # The spawned child of the modelled road
                    # already died; collecting it never blocks
                    # on the live holder standing in for the
                    # reissued number.
                    local *Developer::Dashboard::GoRoutine::wait_process = sub { 255 };
                    my $moved = sub {
                        my ( $real, @args ) = @_;
                        return $real->(@args)
                          if !$replaced || ( $args[1] // 0 ) != $holder;
                        return $real->(@args) if ++$reads == 1;
                        return { %{$tok_b} };
                    };
                    my $real_loop = \&Developer::Dashboard::CollectorRunner::_loop_start_token;
                    local *Developer::Dashboard::CollectorRunner::_loop_start_token =
                      sub { $moved->( $real_loop, @_ ) };
                    my $real_rm = \&Developer::Dashboard::RuntimeManager::_identity_token;
                    local *Developer::Dashboard::RuntimeManager::_identity_token =
                      sub { $moved->( $real_rm, @_ ) };
                    $ret = $road eq 'loop'
                      ? $r2->_start_windows_loop_process(
                            job => { name => 'i617.anchor', command => 'true' },
                            name => 'i617.anchor',
                            title => 'd2 collector loop: i617.anchor',
                            interval => 30, configured_interval => 30,
                            schedule_mode => 'interval' )
                      : $m2->_start_collector_supervisor;
                } );
                my $record = $road eq 'loop'
                  ? _read617( sub { $r2->loop_state('i617.anchor') } )
                  : _read617( sub { $m2->_collector_supervisor_state } );
                my $pidfile = $road eq 'loop'
                  ? $r2->_pidfile('i617.anchor')
                  : $m2->_collector_supervisor_pidfile;
                if ($replaced) {
                    ok( $reads >= 2 && !$ok
                          && $err =~ /(?:token|identity|unproven|proven|reissued|replaced|generation|anchor)/i
                          && !( $record->{pid} // 0 )
                          && ( $road eq 'loop'
                            # A pid-less starting claim is a
                            # claim all the same (Ruth minor):
                            # loop had no prior, so neither
                            # running nor starting may stand.
                            ? ( $record->{status} // '' ) !~ /\A(?:running|starting)\z/
                            # Supervisor starting IS the prior:
                            # pid-less, tokenless, watched exact.
                            : ( $record->{status} // '' ) eq 'starting'
                              && !( $record->{startticks} // '' )
                              && join( ',', @{ $record->{watched_names} || [] } )
                                eq 'i617.anchor' )
                          && !-e $pidfile
                          && kill( 0, $holder ) && kill( 0, $stranger ),
                        "617 hostile: a $road spawn holder replaced between the anchor and the identity read mints no proven record or pidfile for the stranger, dies qualified loud, and the anchored teardown signals nobody" )
                      or diag "road=$road holder=$holder stranger=$stranger reads=$reads ret="
                        . ( $ret // 'undef' ) . " err=$err warn=$warn record pid="
                        . ( $record->{pid} // 'none' ) . " status="
                        . ( $record->{status} // 'none' ) . " ticks="
                        . ( $record->{startticks} // 'none' )
                        . " stranger ticks=$tok_b->{ticks} pidfile="
                        . _slurp617($pidfile);
                }
                else {
                    ok( $before && $ok && ( $ret // 0 ) == $holder
                          && ( $record->{pid} // 0 ) == $holder
                          && ( $record->{startticks} // '' ) eq $tok_a->{ticks}
                          && _slurp617($pidfile) =~ /\A$holder\n?\z/
                          && kill( 0, $holder ),
                        "617 hostile: a matching $road spawn retried in the SAME home the refused spawn left stands with its exact record and pidfile, no latch and no over-refusal" )
                      or diag "road=$road holder=$holder ret=" . ( $ret // 'undef' )
                        . " err=$err warn=$warn record pid="
                        . ( $record->{pid} // 'none' ) . " ticks="
                        . ( $record->{startticks} // 'none' )
                        . " own ticks=$tok_a->{ticks}";
                }
            }
        }
    }
}
# kill(0) never proved unsignalled: the innocent recorded
# every trappable signal through the whole file.
{
    sleep 1;    # a handler append in flight is still a signal received
    my $signals = '';
    if ( open my $fh, '<', $signal_file ) { local $/; $signals = <$fh> // ''; CORE::close $fh }
    is( $signals, '', '617: no stranger received a trappable signal in any cell' );
    # Proof 1340: Windows stages only the innocent (the
    # other sleepers stand in POSIX-skipped roads), so a
    # five-stranger premise redded a living stranger. The
    # count judges what this leg staged; every staged
    # stranger must still stand, by pid in the diag.
    my $staged617 = $^O eq 'MSWin32' ? 1 : 5;
    my @standing617 = grep { kill( 0, $_ ) } @strangers;
    ok( @strangers >= $staged617 && @strangers == @standing617,
        '617: every stranger still stands at the end, KILL is untrappable and silence alone proves nothing' )
      or diag "strangers=@strangers standing=@standing617 staged>=$staged617";
}


done_testing();

__END__

=head1 NAME

t/1254-issue617-tokenless-records.t - pins tokenless records and the serve workers starter (issue 617)

=head1 PURPOSE

Pins issue 617, the 479 follow-up, tester first on merged
master. When its token is readable, the serve workers
starter must mint a complete proven record before a helper
stands, so its
own stop can end it and a neighbour's stop leaves it; the
test-mode hold seam Ryan ruled on 19 Dec 2026 (option A,
with safeguards: a loud warning stating the effective
bound, DD_TEST_MODE truthy only, a bound override capped
at the 600 second default, an invalid bound ignored, the
hold variable without test mode ignored, no signal
authority) is what stages that pre-helper moment for
real. A starter whose own token cannot be read proceeds to
the helper launch with no record or pidfile and a loud
warning, as ruled by Ryan on 19 Dec 2026. Every identity-record
writer writes a complete proven record or none, never
mints proof for a tokenless stranger, and a dying writer
or gate reds loud rather than greening. Tokenless,
stopped-recycled, pid-only and mismatched legacy records
naming live strangers are named by pid and word on one
line, never signalled and never adopted, and no longer
deadlock a start a stop cannot clear; real supervisor,
housekeeper loop and ajax roads mint token-exact records
of the right kind and own scope beside them. A refused
family descendant remains in the stop verdict if ending
its parent reparents it before the final census. Its
persisted claim is marked unproven and can never authorise
a signal. A fresh census token replaces an older saved
token; a tokenless claim stays naming-only.
The regression pins also require supervisor-state read
errors to be reported after independent collector and web
teardown, and require late-watch TERM seeds to match the
watch's typed generation keys on both procfs ticks and the
platform creation-time fallback.

=head1 WHY IT EXISTS

Merged 479 proved identity: only a recorded pid plus its
start token plus own scope, rechecked, may be signalled.
That left the other half standing. The workers starter
was tokenless before its helper, so no stop could prove
it; the base writers still published pids with no token
when a token read failed; and the start guard judged a
recorded pid's liveness alone, so a tokenless record
whose pid had recycled refused every start for ever
while a stop correctly refused to signal the unproven
holder. Start blocked, stop unable to clear it: the
deadlock this ticket exists to close, without re-widening
any sweep 479 refused.

=head1 WHEN TO USE

Run it when changing identity records or their writers,
the start guard, serve workers, the hold seam, or the
stop roads. Run it beside t/09 and t/1123. Windows and
macOS legs are owed named; a skip is never a pass.

=head1 HOW TO USE

prove -j 10 -Ilib -Iblib/lib -Iblib/arch t/1254-issue617-tokenless-records.t

Real serves, stops and streams run in isolated homes on
free ports. Innocent sleepers record every trappable
signal and must still stand at the end, since KILL is
untrappable and silence alone proves nothing. Cleanup
signals own spawned processes only, proven by the start
token captured at spawn and the descendants in the same
table snapshot as a proven root; the records under
judgement name nobody for cleanup.

=head1 WHAT USES IT

The issue 617 TDD cycle: these pins first, a cross-pair
pin attack, then the implementation only on Ryan's word,
with the branch proof carrying this file and its
neighbours.

=head1 EXAMPLES

A tokenless web record naming a live stranger refuses
every start. The stranger is named by pid, stands
unsignalled through start and stop, and a second drive of
the same home completes. A refused child discovered under
the serve before TERM is still named after the serve exits,
even if the child is reparented and no longer appears in
the final descendant or process-group census. An unreadable
supervisor state must not prevent another collector loop or
the web service from being stopped, and a packed TERM seed
for ticks 700 or a creation-time fallback must not signal
that same generation twice; the watch returns a packed
snapshot for the cleanup judgement in either case.

=cut
