use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Basename qw(basename dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib "$Bin/../blib/arch";
use lib "$Bin/../blib/lib";
use lib "$Bin/../lib";

use Developer::Dashboard::Collector    ();
use Developer::Dashboard::FileRegistry ();
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::GoRoutine    ();
use Developer::Dashboard::SystemMenu   ();
use JSON::XS ();

# Issue 551 pins: the optional system menu can never stop the
# dashboard, and its loss is never silent or permanent.
#
# From investigation 536, live at master: a menu instance lock
# failure dies in Runner start, before run_with ever calls the
# serving callback, so an optional surface stops the whole
# dashboard; a worker killed under a live service is never
# re-watched, so the menu is gone for ever with no message; a
# collector named D2 collides with the hardcoded summary root
# and System::Menu dies on the duplicate name, taking the whole
# menu; and hover hint and detail are unbounded, recomposed
# every poll from however much a collector captured.
#
# Rulings (Ryan, 17 Dec 2026): a dead worker is restarted with
# bounded backoff, so restart cannot spin; the hint is capped
# at 500 bytes and the detail at 64 KB, head and tail behind a
# named marker carrying the true byte count; the root carries
# a reserved internal identity no collector can take, and a
# collector named D2 keeps its name. Menu failure is isolated
# and loudly surfaced: the dashboard always serves.
#
# The menu caps its own read on purpose. Issue 552 caps
# collector output at the command runner, but captures can
# predate that cap or arrive by another writer, so these pins
# stage the capture through the collector store directly,
# behind the runner, and judge the wire payloads.
#
# Runner cells are POSIX: they kill a real fake worker process
# and stage a directory where the lock record must land. The
# Windows menu routes carry their own lifecycle; the D2 and
# payload cells run everywhere.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}

# Each entry line is "pid epoch": the worker publishes when it
# entered, so restart gaps are read from the artefacts, never
# from the test's own polling clock.
sub _entry_rows {
    my ($file) = @_;
    return () if !open my $fh, '<', $file;
    my @rows;
    while ( my $line = <$fh> ) {
        push @rows, [ $1 + 0, $2 + 0 ]
          if $line =~ /\A([0-9]+) ([0-9]+(?:\.[0-9]+)?)/;
    }
    close $fh;
    return @rows;
}

sub _entries {
    my ($file) = @_;
    return map { $_->[0] } _entry_rows($file);
}

# The parent each worker entered under, from its own entry
# line: a spawned watcher spawns the worker from its own
# process, an in-process watch from the service itself.
sub _entry_parents {
    my ($file) = @_;
    return () if !open my $fh, '<', $file;
    my @parents;
    while ( my $line = <$fh> ) {
        push @parents, $1 + 0
          if $line =~ /\A[0-9]+ [0-9]+(?:\.[0-9]+)? ([0-9]+)/;
    }
    close $fh;
    return @parents;
}

# No worker of these pids stands, inside a bounded wait.
# process_running is existence, not life: its own contract
# reads an unreaped zombie as running (the POSIX shape a
# Windows handle is held to match), so a service this test
# spawned and has not collected reads running for ever after
# it ends. Ended is therefore not running, or zombie state
# read from the product's own process row.
sub _all_gone {
    my (@pids) = @_;
    return _gone_inside( 10, @pids );
}

sub _gone_inside {
    my ( $seconds, @pids ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    my $live = sub {
        grep {
            Developer::Dashboard::GoRoutine::process_running($_)
              && ( ( ( eval { Developer::Dashboard::GoRoutine::process_row($_) }
                    || {} )->{state} || '' ) !~ /\AZ/ )
        } @pids;
    };
    while ( Time::HiRes::time() < $until ) {
        return 1 if !$live->();
        select undef, undef, undef, 0.1;
    }
    return $live->() ? 0 : 1;
}

# Truly not running, by the product's own existence check:
# no zombie either. _gone_inside accepts a zombie, which is
# right for an ended verdict over a child this test has not
# collected and for a flock (the holder's descriptors close
# at its death), but wrong staging where the product next
# judges process_running itself: a detached sleeper killed
# and not yet reaped by init still reads running there, so
# a none-token stop saw its ended worker unproven and the
# shutdown stood unconfirmed beside a sound marker (Faye
# re-attack, 20 Dec 2026, test 402). Detached dead staging
# waits here, bounded generously: reaping is init's, and
# under load it can lag the death by seconds.
sub _not_running_inside {
    my ( $seconds, @pids ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1
          if !grep { Developer::Dashboard::GoRoutine::process_running($_) } @pids;
        select undef, undef, undef, 0.1;
    }
    return grep { Developer::Dashboard::GoRoutine::process_running($_) } @pids
      ? 0 : 1;
}

# The instance record claims nobody: missing or empty.
sub _record_clear {
    my ($lock) = @_;
    return 1 if !-f $lock;
    open my $fh, '<', $lock or return 0;
    local $/;
    my $text = <$fh>;
    close $fh;
    return !defined $text || $text !~ /[0-9]/ ? 1 : 0;
}

sub _wait_entries {
    my ( $file, $want, $seconds ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if _entries($file) >= $want;
        select undef, undef, undef, 0.1;
    }
    return _entries($file) >= $want ? 1 : 0;
}

# Watch directories under a TMPDIR, read by opendir: glob
# splits a pattern on spaces, and a valid TMPDIR may carry
# one (CodeRabbit, PR 567).
sub _watch_dirs {
    my ($tmp) = @_;
    opendir my $dh, $tmp or return ();
    my @dirs = map { File::Spec->catdir( $tmp, $_ ) }
      grep { /\Ad2-menu-watch-/ } readdir $dh;
    closedir $dh;
    return @dirs;
}

# Lists temporary siblings without glob parsing the path.
# Input is a target file path; output is its matching temp
# files, including when a parent directory contains spaces.
sub _temp_siblings {
    my ($path) = @_;
    my $parent = dirname($path);
    my $base   = basename($path);
    opendir my $dh, $parent or return ();
    my @files = map { File::Spec->catfile( $parent, $_ ) }
      grep { /^\Q$base\E\.tmp-/ } readdir $dh;
    closedir $dh;
    return @files;
}

# Waits for the detached monitor to remove a confirmed-death
# watch directory. Input is a temporary parent directory and
# a time bound in seconds. Output is true once no private
# watch directory remains, otherwise false at the bound.
sub _watch_dirs_gone_inside {
    my ( $tmp, $seconds ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if !_watch_dirs($tmp);
        select undef, undef, undef, 0.05;
    }
    return !_watch_dirs($tmp);
}

sub _watch_file {
    my ( $tmp, $name ) = @_;
    my ($dir) = _watch_dirs($tmp);
    return $dir ? File::Spec->catfile( $dir, $name ) : undef;
}
sub _slurp {
    my ($path) = @_;
    return '' if !$path || !open my $fh, '<', $path;
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text // '';
}

# One _watch_state_write in a child under a zero file-size
# limit, the t/1158 shape. /dev/full staged these cells first,
# but the Mac has no /dev/full: the symlink dangled, the open
# failed before any print or close, and the planted symlink
# itself stood as the temp file the cell then faulted (208
# and 209 red on the Mac leg, 18 Dec 2026; the clobber cell
# passed there vacuously, a failed open publishing nothing).
# The menu is a Mac surface, so its write failures must stage
# on the Mac, not skip by name there. A zero limit refuses
# the bytes on every POSIX leg: a small text buffers and the
# close fails, a megabyte fails in the print itself, so the
# two cells stay distinct. SIGXFSZ is ignored in the shell
# and again in the child, so the write reports its failure
# instead of killing the writer. The child reports over a
# pipe, which the limit does not bind; its temp file carries
# the child's pid, so callers judge the tmp glob, never $$.
sub _state_write_no_room {
    my ( $path, $kind ) = @_;
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $report = '';
    if ( open my $pipe, '-|', '/bin/sh', '-c',
        'trap "" XFSZ; ulimit -f 0; exec "$@"', 'sh',
        $^X, @inc, '-MDeveloper::Dashboard::SystemMenu::Runner',
        '-e',
        '$SIG{XFSZ} = "IGNORE";'
          . ' my $text = $ARGV[1] eq "print" ? "x" x 1_000_000 : "x\n";'
          . ' my $wrote = Developer::Dashboard::SystemMenu::Runner'
          . '::_watch_state_write( $ARGV[0], $text );'
          . ' print "wrote=$wrote\n";',
        $path, $kind )
    {
        $report = do { local $/; <$pipe> } // '';
        close $pipe;
    }
    return $report;
}

{ package Local::Menu551DyingStore;
  sub list_indicators { die "store unreadable\n" }
}
{ package Local::Menu551Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) }
}

# A fake menu worker in t/1144's shape: it reads the items JSON
# from stdin, records its own pid as one entry line, then either
# stands until killed or, in the dying shape, stands just long
# enough for the start to complete and then ends, every time.
sub _worker_command {
    my ( $dir, $mode ) = @_;
    my $entries = File::Spec->catfile( $dir, 'entries' );
    my $worker  = _write( File::Spec->catfile( $dir, 'worker.pl' ), <<'WORKER' );
use strict;
use warnings;
my ( $entries, $mode ) = @ARGV;
local $/;
my $json = <STDIN>;
$SIG{TERM} = 'IGNORE' if $mode eq 'term-ignore';
open my $fh, '>>', $entries or die "entries: $!";
require Time::HiRes;
# getppid is unimplemented on Strawberry Perl and dies:
# the parentage cells are POSIX, so Windows records 0
# rather than dying before its own entry (proof 1141).
my $parent = $^O eq 'MSWin32' ? 0 : getppid();
print {$fh} "$$ ", Time::HiRes::time(), " ", $parent, "\n";
close $fh;
if ( $mode eq 'die-once' ) {
    # $/ stands undefined from the stdin slurp above: read
    # lines, or every worker reads one row and dies.
    local $/ = "\n";
    open my $seen, '<', $entries or die "entries: $!";
    my @rows = <$seen>;
    close $seen;
    if ( @rows == 1 ) { sleep 2; exit 1; }
}
if ( $mode eq 'dying' ) { sleep 2; exit 1; }
if ( $mode eq 'instant' ) { exit 0; }
while (1) { sleep 1; }
WORKER
    return ( [ $^X, $worker, $entries, $mode ], $entries );
}

sub _runner {
    my ($command) = @_;
    require Developer::Dashboard::SystemMenu::Runner;
    return Developer::Dashboard::SystemMenu::Runner->new(
        config => { collectors => [
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ] },
        platform       => 'macos',
        store          => Local::Menu551Store->new,
        worker_command => $command,
    );
}

# The claim-side completion is authoritative if the first
# process-row lookup after spawn could not capture the token.
# The runner must retain the same identity for later shutdown.
SKIP: {
    my $runner = _runner( [ $^X, '-e', 'sleep 300' ] );
    skip 'worker-token completion needs a POSIX process token', 3
      if $^O eq 'MSWin32' || $runner->_token_mode eq 'none';
    my $dir = tempdir( CLEANUP => 1 );
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my $mode = $runner->_token_mode;
    my $own_token = $runner->_own_start_token($mode);
    my $worker = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 300' ], {} );
    my $worker_row = eval { Developer::Dashboard::GoRoutine::process_row($worker) };
    my $worker_token = $worker_row ? $worker_row->{start_token} : undef;
    _write( $lock, "spawning $$ $own_token\n" );
    $runner->{menu_pid_token} = undef;
    my ($status) = $runner->_complete_instance_record( $worker, $mode );
    is( $status, 'done',
        'worker-token completion premise: claim publishes the live worker record' );
    is( $runner->{menu_pid_token}, $worker_token,
        'worker-token completion: the completed record repairs the start identity' );
    is( $runner->_identity_state( $worker, $runner->{menu_pid_token} ), 'stands',
        'worker-token completion: later shutdown has a proven worker identity' );
    Developer::Dashboard::GoRoutine::terminate_process( $worker, 'KILL' )
      if $worker && kill 0, $worker;
    eval { Developer::Dashboard::GoRoutine::wait_process($worker) } if $worker;
}

# One whole service as its own spawned process, for the stop
# shapes a callback in this test cannot stage safely: the
# callback names worker, watcher and monitor, then wounds
# them as the mode says and returns, so the real stop runs
# over exactly that wreckage and a hang reds inside a bound
# instead of hanging the suite.
sub _spawned_service {
    my ( $mode, $worker_mode ) = @_;
    my $dir = tempdir( CLEANUP => 1 );
    my $watch_tmp = tempdir( 'watch tmp XXXXXX', DIR => $dir, CLEANUP => 1 );
    local $ENV{TMPDIR} = $watch_tmp;
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my ( $command, $entries ) = _worker_command( $dir, $worker_mode );
    my $pids = File::Spec->catfile( $dir, 'pids' );
    my $script = _write( File::Spec->catfile( $dir, 'service.pl' ),
        <<'SERVICE' );
use strict;
use warnings;
{ package Local::Menu551Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) }
}
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
my ( $mode, $entries, $pids, $watch_tmp, @command ) = @ARGV;
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] },
    platform       => 'macos',
    store          => Local::Menu551Store->new,
    worker_command => \@command,
);
$runner->run_with( sub {
    my $line;
    for ( 1 .. 200 ) {
        if ( open my $fh, '<', $entries ) { $line = <$fh>; close $fh }
        last if $line;
        select undef, undef, undef, 0.1;
    }
    my ( $worker, undef, $watcher ) = split ' ', $line || '';
    my $table = Developer::Dashboard::GoRoutine::process_table();
    my ($monitor) = map { $_->{pid} }
      grep { $_->{ppid} == $$ && $_->{pid} != $watcher }
      @{ $table->{rows} || [] };
    open my $out, '>', $pids or die $!;
    print {$out} join( ' ', $worker || 0, $watcher || 0, $monitor || 0 ), "\n";
    close $out;
    if ( $mode eq 'both-dead' ) {
        kill 'KILL', $monitor if $monitor;
        kill 'KILL', $watcher if $watcher && $watcher != $$;
    }
    elsif ( $mode eq 'watcher-stopped' ) {
        kill 'KILL', $monitor if $monitor;
        kill 'STOP', $watcher if $watcher && $watcher != $$;
    }
    else {
        kill 'STOP', $monitor if $monitor;
        kill 'KILL', $watcher if $watcher && $watcher != $$;
    }
    return 'served';
} );
SERVICE
    my $stderr_path = File::Spec->catfile( $dir, 'service.err' );
    my $service = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/../blib/arch", "-I$Bin/../blib/lib",
          "-I$Bin/../lib", $script, $mode, $entries, $pids, $watch_tmp, @{$command} ],
        { stdout => File::Spec->catfile( $dir, 'service.out' ),
          stderr => $stderr_path },
    );
    my $until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.1
      while !-s $pids && Time::HiRes::time() < $until;
    my ( $worker, $watcher, $monitor );
    if ( open my $fh, '<', $pids ) {
        ( $worker, $watcher, $monitor ) = split ' ', <$fh> || '';
        close $fh;
    }
    return { dir => $dir, lock => $lock, service => $service,
             worker => $worker, watcher => $watcher, monitor => $monitor,
             watch_tmp => $watch_tmp, stderr => $stderr_path };
}

sub _service_cleanup {
    my ($run) = @_;
    kill 'CONT', grep { $_ } ( $run->{watcher}, $run->{monitor} );
    kill 'KILL', grep { $_ && $_ != $$ }
      ( $run->{service}, $run->{worker}, $run->{watcher}, $run->{monitor} );
    eval { Developer::Dashboard::GoRoutine::wait_process( $run->{service} ) }
      if $run->{service};
    return;
}

SKIP: {
    skip 'runner lifecycle cells stage POSIX processes', 23
      if $^O eq 'MSWin32';

    # --- Lock failure: the dashboard always serves ------------
    # A directory stands where the instance record must be
    # written, so the record write fails for any account,
    # root included, where a chmod staging would not. The
    # callback stands the serving result as JSON, the shape
    # the foreground service answers in; it is the callback's
    # own payload, not a real web route, and the pin is that
    # it arrives whole and decodes alive over the menu loss.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        make_path($lock);
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        ok( -d $lock, 'lock premise: a directory stands at the lock record path' );
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        is( $runner->_instance_lock_path, $lock,
            'lock failure: this runner resolves the #551 test lock seam' );
        is( $runner->_instance_arbiter_path, "$lock-arbiter",
            'lock failure: the arbiter stays beside the isolated test lock' );
        my $served = 0;
        my ( $result, $error );
        my ( undef, $stderr ) = capture {
            $result = eval {
                $runner->run_with( sub {
                    $served = 1;
                    return JSON::XS->new->canonical->encode(
                        { alive => 1, service => 'dashboard' } );
                } );
            };
            $error = $@;
        };
        ok( $served,
            'lock failure: the serving callback still runs, an optional '
              . 'menu never blocks serving' )
          or diag "error: $error";
        my $payload = defined $result
          ? eval { JSON::XS->new->decode($result) } : undef;
        ok( $payload && $payload->{alive} && $payload->{service} eq 'dashboard',
            'lock failure: the serving JSON arrives whole and decodes '
              . 'alive over the menu loss' );
        like( $stderr, qr/menu/i,
            'lock failure: the menu loss is surfaced loudly on stderr, '
              . 'never silent' );
        is( scalar( _entries($entries) ), 0,
            'lock cleanup: no worker was left standing by the failed start' );
    }

    # --- Normal ending: cleanup whole -------------------------
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $runner = _runner($command);
        my ( $stood, $items_file );
        my $result = eval {
            $runner->run_with( sub {
                $stood = _wait_entries( $entries, 1, 60 );
                # The verdict artefact, never the service field:
                # a worker entered after the seven second verdict
                # bound leaves items_file undef in the service
                # under load, and cleanup was then judged on
                # nothing (19 Dec 2026 composed run).
                my $until = Time::HiRes::time() + 60;
                while ( !$items_file && Time::HiRes::time() < $until ) {
                    my $v = _watch_file( $tmp, 'verdict' );
                    $items_file = $1
                      if $v && _slurp($v) =~ /started\t[0-9]+\t([^\n]+)/;
                    $items_file ||= $runner->{items_file};
                    select undef, undef, undef, 0.05 if !$items_file;
                }
                return 'served';
            } );
        };
        my $error = $@;
        ok( $stood, 'normal premise: the worker entered and stood' );
        is( $result, 'served', 'normal: the service result stands' )
          or diag "error: $error";
        ok( _all_gone( _entries($entries) ),
            'normal cleanup: no worker stands after the service ends' );
        ok( _record_clear($lock),
            'normal cleanup: no instance record claims a worker' );
        ok( $items_file && !-e $items_file,
            'normal cleanup: the items file is removed' )
          or diag 'items=', $items_file // 'undef';
    }

    # --- Worker death: restarted twice, gaps growing ----------
    # Each wall-clock gap is backoff plus detection, teardown
    # and a fresh worker startup, whose variance exceeds the
    # one second the schedule grows by here: 3.208 then 3.202
    # at 6880e8652, schedule 1 then 2, overhead 2.208 then
    # 1.202. Comparing gaps therefore judged startup noise,
    # not growth. This cell judges only the floors the waits
    # guarantee; growth and cap are discriminated exactly by
    # the driven 1,2,4,8,16,30,30,30 worker-restart cell
    # below, which a fixed-interval watcher reds.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        my ( $stood, $restarted, $again, $items_file );
        my @deaths;
        my $result = eval {
            $runner->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                my ($first) = _entries($entries);
                push @deaths, Time::HiRes::time();
                kill 'KILL', $first if $first;
                $restarted = _wait_entries( $entries, 2, 30 );
                if ($restarted) {
                    my ( undef, $second ) = _entries($entries);
                    push @deaths, Time::HiRes::time();
                    kill 'KILL', $second if $second;
                    $again = _wait_entries( $entries, 3, 40 );
                }
                $items_file = $runner->{items_file};
                return 'served';
            } );
        };
        my $error = $@;
        my @rows = _entry_rows($entries);
        my %distinct = map { $_->[0] => 1 } @rows;
        ok( $stood, 'restart premise: the first worker entered and stood' );
        ok( $restarted,
            'worker killed under a live service: a new worker enters '
              . 'inside 30 seconds, the loss is not permanent' );
        ok( $again && @rows >= 3 && keys(%distinct) >= 3,
            'restart twice: the second death is restarted too, every '
              . 'worker a new process' );
        my $growing = 0;
        my ( $gap1, $gap2 );
        if ( @rows >= 3 && @deaths >= 2 ) {
            $gap1 = $rows[1][1] - $deaths[0];
            $gap2 = $rows[2][1] - $deaths[1];
            $growing = $gap1 >= 1 && $gap2 >= 2 ? 1 : 0;
        }
        ok( $growing,
            'backoff floors: restart gaps carry at least the '
              . 'one and two second waits, entry times published' )
          or diag 'gaps: ' . ( defined $gap1 ? "$gap1 then $gap2" : 'no restarts' );
        is( $result, 'served',
            'restart: the service completes and its result stands' )
          or diag "error: $error";
        ok( _all_gone( map { $_->[0] } @rows ),
            'restart cleanup: no worker of any generation stands after' );
        ok( _record_clear($lock),
            'restart cleanup: no instance record claims a worker' );
        ok( !$items_file || !-e $items_file,
            'restart cleanup: the items file is removed' );
    }

    # --- Restart cannot spin ----------------------------------
    # The worker ends two seconds after every entry. A watcher
    # with no backoff or cap would stand a process every few
    # seconds for the life of the service; bounded, growing
    # backoff keeps the entries in this window small, and the
    # service completes either way.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'dying' );
        my $result = eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                sleep 18;
                return 'served';
            } );
        };
        my $error = $@;
        my @pids = _entries($entries);
        ok( @pids >= 1, 'spin premise: the dying worker entered at least once' );
        cmp_ok( scalar(@pids), '<=', 6,
            'spin: a worker that ends every time is restarted with '
              . 'bounded backoff, at most six entries in the window' )
          or diag 'entries: ' . scalar(@pids);
        is( $result, 'served',
            'spin: the service still completes over a dying menu' )
          or diag "error: $error";
        ok( _all_gone(@pids),
            'spin cleanup: no dying worker stands after the service' );
        ok( _record_clear($lock),
            'spin cleanup: no instance record claims a worker' );
    }
}

# --- A collector named D2 -------------------------------------
{
    my $config = { collectors => [
        { name => 'D2',    indicator => { macmenu => 1, icon => 'D' } },
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] };
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [
            { name => 'D2',    icon => 'D', status => 'ok' },
            { name => 'build', icon => 'B', status => 'ok' },
        ],
        platform => 'macos',
    );
    ok( $items && @{$items} == 1, 'D2 premise: one summary item is projected' );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my @names = ( $wire->[0]{name}, map { $_->{name} } @{ $wire->[0]{menu} } );
    my %seen;
    my @duplicates = grep { $seen{$_}++ } @names;
    is( scalar(@duplicates), 0,
        'D2: every wire name is unique, root included, so the menu '
          . 'validation has no duplicate to die on' )
      or diag 'names: ' . join( ', ', @names );
    ok( ( grep { $_->{name} eq 'D2' } @{ $wire->[0]{menu} } ),
        'D2: the collector keeps its own name in the menu' );
    ok( ( grep { $_->{name} eq 'build' } @{ $wire->[0]{menu} } ),
        'D2: the ordinary collector stands beside it, whole menu intact' );
    isnt( $wire->[0]{name}, 'D2',
        'D2: the root carries a reserved internal identity, not a '
          . 'name a collector can take' );

    my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
        $items->[0],
        [ { name => 'D2', last_exit_code => 0 },
          { name => 'build', last_exit_code => 0 } ],
    );
    isnt( $refreshed->{name}, 'D2',
        'D2: the refreshed summary keeps the reserved root identity, '
          . 'the poll never rebuilds the collision' );
    ok( $items->[0]{name} eq $wire->[0]{name}
          && $wire->[0]{name} eq $refreshed->{name}
          && $wire->[0]{name} ne 'D2',
        'D2: one reserved identity across projection, wire and '
          . 'refresh, so every lookup finds the same root' )
      or diag 'names: ' . join( ', ',
        $items->[0]{name}, $wire->[0]{name}, $refreshed->{name} );

    my $deep_config = { collectors => [
        { name => 'D2', indicator => { macmenu => 1, icon => 'D' } },
        { name => '__d2_dashboard_root__', indicator => { macmenu => 1, icon => 'R' } },
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] };
    my $deep_items = Developer::Dashboard::SystemMenu->items_for_platform(
        config => $deep_config,
        indicators => [
            { name => 'D2', icon => 'D', status => 'ok' },
            { name => '__d2_dashboard_root__', icon => 'R', status => 'ok' },
            { name => 'build', icon => 'B', status => 'ok' },
        ],
        platform => 'macos',
    );
    my $deep_name = $deep_items->[0]{name};
    my $deep_refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
        $deep_items->[0],
        [ map { { name => $_, last_exit_code => 0 } }
            qw(D2 build __d2_dashboard_root__) ],
        [ { name => 'D2', icon => 'D' }, { name => 'build', icon => 'B' } ],
        { collectors => [
            { name => 'D2', indicator => { macmenu => 1, icon => 'D' } },
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ] },
    );
    is( $deep_refreshed->{name}, $deep_name,
        'D2: refresh preserves a still-unique received root identity '
          . 'after its colliding collector leaves' );

    SKIP: {
        my $loaded = eval { require Developer::Dashboard::System::Menu; 1 };
        skip 'System::Menu XS bundle not loadable on this leg', 1 if !$loaded;
        my ( %seen_names, %built );
        my $ok = eval {
            Developer::Dashboard::System::Menu::menu()
              ->_build_item( $wire->[0], undef, \%seen_names, \%built, 0 );
            1;
        };
        ok( $ok,
            'D2: the real System::Menu item build accepts the wire whole' )
          or diag $@;
    }
}

# --- Hint and detail capped -----------------------------------
{
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new(
        files => $files, paths => $paths );

    my $huge = 'HEADMARK ' . ( 'x' x 2000 ) . "\n"
      . ( 'y' x 300_000 ) . "\nTAILMARK\n";
    my $total = length $huge;
    my $small = "SMALL_ONE\nSMALL_TWO\n";
    for my $case ( [ huge => $huge ], [ small => $small ] ) {
        my ( $name, $text ) = @{$case};
        $collectors->write_job( $name, {
            name => $name, command => 'true', cwd => $home,
            indicator => { macmenu => 1, icon => 'H' },
        } );
        $collectors->write_result( $name,
            exit_code => 0, stdout => $text, stderr => '' );
    }
    is( length( $collectors->read_output('huge')->{stdout} ), $total,
        'cap premise: the huge capture stands whole in the store, '
          . 'behind any runner cap' );

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config => { collectors => [
            { name => 'huge',  indicator => { macmenu => 1, icon => 'H' } },
            { name => 'small', indicator => { macmenu => 1, icon => 'S' } },
        ] },
        indicators => [
            { name => 'huge',  icon => 'H', status => 'ok' },
            { name => 'small', icon => 'S', status => 'ok' },
        ],
        platform => 'macos',
    );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my $detail = $entry{huge}{detail};
    my $hint   = $entry{huge}{hint};

    cmp_ok( length($detail), '<=', 65_536,
        'detail: capped at 64 KB, marker included' )
      or diag 'detail bytes: ' . length($detail);
    cmp_ok( length($detail), '>=', 60_000,
        'detail: the kept head and tail are substantial, not tokens' );
    like( $detail, qr/\AHEADMARK /, 'detail: the head stands' );
    like( $detail, qr/TAILMARK\n\z/,
        'detail: the tail stands, where the error usually is' );
    like( $detail, qr/elided|truncated/i,
        'detail: the elision is named, never silent' );
    like( $detail, qr/$total/,
        'detail: the marker carries the true byte count' );

    cmp_ok( length($hint), '<=', 500,
        'hint: capped at 500 bytes, marker included' )
      or diag 'hint bytes: ' . length($hint);
    like( $hint, qr/\Aok - captured /,
        'hint: the status and capture time still lead' );
    like( $hint, qr/HEADMARK/, 'hint: the first captured text still shows' );

    is( $entry{small}{detail}, $small,
        'under the caps: the detail is byte exact, no marker invented' );
    like( $entry{small}{hint}, qr/SMALL_ONE/,
        'under the caps: the hint keeps its standing shape' );
}

# --- Hostile read of the implementation -----------------------
SKIP: {
    skip 'runner lifecycle cells stage POSIX processes', 7
      if $^O eq 'MSWin32';

    # A service error is never masked by a menu failure.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        make_path($lock);
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        my $error;
        capture {
            eval { _runner($command)->run_with( sub { die "service boom\n" } ) };
            $error = $@;
        };
        like( $error, qr/service boom/,
            'callback death: the service error propagates whole over a '
              . 'menu lock failure, never masked by it' );
    }

    # Spawn failure is isolated exactly as lock failure.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $result;
        my ( undef, $stderr ) = capture {
            $result = eval {
                _runner( [ File::Spec->catfile( $dir, 'no-such-worker' ) ] )
                  ->run_with( sub { return 'served' } );
            };
        };
        is( $result, 'served',
            'spawn failure: the dashboard serves without the menu' );
        like( $stderr, qr/menu/i,
            'spawn failure: the loss is loud on stderr, never silent' );
    }

    # A service that yielded to a standing instance must not be
    # left menu-less for its whole life when that instance ends:
    # the loss would be permanent and silent for a dashboard
    # still serving.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $dir_a = tempdir( CLEANUP => 1 );
        my $dir_b = tempdir( CLEANUP => 1 );
        my ( $command_a, $entries_a ) = _worker_command( $dir_a, 'standing' );
        my ( $command_b, $entries_b ) = _worker_command( $dir_b, 'standing' );
        my $standing = _runner($command_a);
        my $pid_a = $standing->start;
        my $stood = $pid_a && _wait_entries( $entries_a, 1, 20 );
        ok( $stood, 'yield premise: the first instance stands' );
        my $took_over;
        my $result = eval {
            _runner($command_b)->run_with( sub {
                $standing->stop;
                $took_over = _wait_entries( $entries_b, 1, 30 );
                return 'served';
            } );
        };
        ok( $took_over,
            'yield: when the standing instance ends, a serving '
              . 'dashboard that yielded stands the menu itself, '
              . 'the loss is not permanent' );
        is( $result, 'served', 'yield: the service result stands' );
    }
    # A service that ends the instant it starts: the watch
    # must already own its stop before it reports the start,
    # or a stop landing in that window orphans the worker.
    # Observed live in the hostile read of the forked shape:
    # shutdown unconfirmed, worker standing, record and
    # items file left. The behaviour is pinned, not the
    # mechanism, so the spawned watcher answers it too.
    {
        my @bad;
        for my $round ( 1 .. 8 ) {
            my $dir = tempdir( CLEANUP => 1 );
            my $lock = File::Spec->catfile( $dir, 'menu.lock' );
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
            my ( $command, $entries ) = _worker_command( $dir, 'standing' );
            my $result = eval {
                _runner($command)->run_with( sub { return 'served' } );
            };
            my $error = $@;
            my @pids = _entries($entries);
            push @bad, $round
              if !defined $result || $result ne 'served'
              || !_all_gone(@pids) || !_record_clear($lock);
            kill 'KILL', $_ for @pids;
            diag "round $round: $error" if $error;
        }
        is( scalar(@bad), 0,
            'quick ending: eight services ending at once all stop '
              . 'their worker clean, no stop window orphans it' )
          or diag 'bad rounds: ' . join( ', ', @bad );
    }
}

# Reserved spelling itself taken, exact cap, and multibyte caps.
{
    my $config = { collectors => [
        { name => 'D2', indicator => { macmenu => 1, icon => 'D' } },
        { name => '__d2_dashboard_root__',
          indicator => { macmenu => 1, icon => 'R' } },
    ] };
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [
            { name => 'D2', icon => 'D', status => 'ok' },
            { name => '__d2_dashboard_root__', icon => 'R', status => 'ok' },
        ],
        platform => 'macos',
    );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my @names = ( $wire->[0]{name}, map { $_->{name} } @{ $wire->[0]{menu} } );
    my %seen;
    is( scalar( grep { $seen{$_}++ } @names ), 0,
        'reserved taken: a collector named the reserved spelling '
          . 'beside D2 still collides with nothing' )
      or diag 'names: ' . join( ', ', @names );

    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new(
        files => $files, paths => $paths );
    require Encode;
    my $multi = Encode::encode( 'UTF-8',
        'HEAD ' . ( "\x{4e2d}" x 1000 ) . "\n"
          . ( "\x{6587}" x 100_000 ) . "\nTAIL\n" );
    my $exact = 'e' x 65_536;
    for my $case ( [ multi => $multi ], [ exact => $exact ] ) {
        my ( $name, $text ) = @{$case};
        $collectors->write_job( $name, {
            name => $name, command => 'true', cwd => $home,
            indicator => { macmenu => 1, icon => 'M' },
        } );
        $collectors->write_result( $name,
            exit_code => 0, stdout => $text, stderr => '' );
    }
    my $items2 = Developer::Dashboard::SystemMenu->items_for_platform(
        config => { collectors => [
            { name => 'multi', indicator => { macmenu => 1, icon => 'M' } },
            { name => 'exact', indicator => { macmenu => 1, icon => 'E' } },
        ] },
        indicators => [
            { name => 'multi', icon => 'M', status => 'ok' },
            { name => 'exact', icon => 'E', status => 'ok' },
        ],
        platform => 'macos',
    );
    my $wire2 = Developer::Dashboard::SystemMenu->wire_items($items2);
    my %entry = map { $_->{name} => $_ } @{ $wire2->[0]{menu} };
    my $valid = sub {
        my ($v) = @_;
        return eval { Encode::decode( 'UTF-8', $v, Encode::FB_CROAK() ); 1 }
          ? 1 : 0;
    };
    ok( $valid->( $entry{multi}{detail} ),
        'multibyte detail: the cap never splits a UTF-8 sequence, '
          . 'so the payload decodes whole, not as mojibake' );
    ok( $valid->( $entry{multi}{hint} ),
        'multibyte hint: the cap never splits a UTF-8 sequence' );
    like( $entry{multi}{detail}, qr/\Q@{[ length $multi ]}\E/,
        'multibyte detail: the marker carries the true byte count' );
    is( $entry{exact}{detail}, $exact,
        'exact cap: a detail standing exactly at 64 KB is byte '
          . 'exact, no marker' );
}

# --- CodeRabbit round: recoverable failure, early death ------
SKIP: {
    skip 'runner lifecycle cells stage POSIX processes', 17
      if $^O eq 'MSWin32';

    # A lock failure that clears under a serving dashboard is
    # recoverable: later failures already retry on the bounded
    # backoff, so the first failure ending the watcher made a
    # temporary block a menu loss for the service's whole life.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        make_path($lock);
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        ok( -d $lock, 'recovery premise: the lock record path is blocked' );
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $result, $entered );
        my ( undef, $stderr ) = capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    rmdir $lock or die "unblock $lock: $!";
                    $entered = _wait_entries( $entries, 1, 30 );
                    return 'served';
                } );
            };
        };
        is( $result, 'served',
            'recovery: the dashboard serves over the first failure' );
        like( $stderr, qr/menu/i,
            'recovery: the first failure is loud on stderr' );
        ok( $entered,
            'recovery: once the lock path clears, the watcher stands '
              . 'the menu inside 30 seconds, the loss is not permanent' );
        ok( _all_gone( _entries($entries) ),
            'recovery cleanup: no worker stands after the service' );
        ok( _record_clear($lock),
            'recovery cleanup: no instance record claims a worker' );
    }

    # A worker that ends during startup reads to the start as
    # none standing, exactly as a yield does. Retrying that
    # silently on backoff for ever is the silent loss the
    # ticket rules out: the early death must be named.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'instant' );
        my $result;
        my ( undef, $stderr ) = capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    _wait_entries( $entries, 1, 20 );
                    sleep 8;
                    return 'served';
                } );
            };
        };
        my @pids = _entries($entries);
        ok( @pids >= 1,
            'early death premise: the worker entered and ended at once' );
        is( $result, 'served',
            'early death: the dashboard serves over it' );
        like( $stderr, qr/ended|died|exited|early|startup/i,
            'early death: a worker ending during startup is named '
              . 'on stderr, never retried silently for ever' )
          or diag "stderr: $stderr";
        ok( _all_gone(@pids),
            'early death cleanup: no worker stands after the service' );
        ok( _record_clear($lock),
            'early death cleanup: no instance record claims a worker' );
    }
}

# --- CodeRabbit round: the hint cap is bytes ------------------
# Captured output is bytes, but the hint is composed with the
# entry status, and a decoded record can carry a multibyte
# status: a utf8-flagged hint under 500 characters can stand
# well over 500 bytes. The ruling was bytes, marker included,
# with the true byte count.
{
    require Encode;
    my $bytes_of = sub {
        my ($v) = @_;
        return utf8::is_utf8($v) ? Encode::encode( 'UTF-8', $v ) : $v;
    };
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new(
        files => $files, paths => $paths );
    my %status = (
        wide      => "\x{4e2d}" x 300,
        smallwide => "\x{4e2d}" x 10,
    );
    for my $name ( sort keys %status ) {
        $collectors->write_job( $name, {
            name => $name, command => 'true', cwd => $home,
            indicator => { macmenu => 1, icon => 'W' },
        } );
        $collectors->write_result( $name,
            exit_code => 0, stdout => "LINE\n", stderr => '' );
    }
    my %expected = map {
        $_ => $status{$_} . ' - captured '
          . $collectors->read_output($_)->{last_run} . ': LINE'
    } keys %status;
    ok( length( $expected{wide} ) < 500
          && length( $bytes_of->( $expected{wide} ) ) > 700,
        'byte cap premise: the composed hint stands under 500 '
          . 'characters and well over 500 bytes' )
      or diag 'chars ' . length( $expected{wide} ) . ' bytes '
      . length( $bytes_of->( $expected{wide} ) );

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config => { collectors => [
            map { { name => $_, indicator => { macmenu => 1, icon => 'W' } } }
              sort keys %status
        ] },
        indicators => [
            map { { name => $_, icon => 'W', status => $status{$_} } }
              sort keys %status
        ],
        platform => 'macos',
    );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my $hint_bytes = $bytes_of->( $entry{wide}{hint} );
    cmp_ok( length($hint_bytes), '<=', 500,
        'byte cap: a decoded multibyte hint is capped at 500 '
          . 'bytes, marker included, not by characters' )
      or diag 'hint bytes: ' . length($hint_bytes);
    like( $hint_bytes, qr/@{[ length( $bytes_of->( $expected{wide} ) ) ]}/,
        'byte cap: the marker carries the true byte count, '
          . 'never the character count' );
    ok( eval { Encode::decode( 'UTF-8', $hint_bytes, Encode::FB_CROAK() ); 1 },
        'byte cap: the capped hint still decodes whole' );
    is( $bytes_of->( $entry{smallwide}{hint} ),
        $bytes_of->( $expected{smallwide} ),
        'byte cap under the bound: a multibyte hint is exact, '
          . 'no marker invented' );

    my $tiny = Developer::Dashboard::SystemMenu::_cap_payload( 'x' x 100, 8 );
    cmp_ok( length($tiny), '<=', 8,
        'byte cap below the marker size still honours its byte bound' );
    my @warnings;
    my $empty;
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $empty = Developer::Dashboard::SystemMenu::_cap_payload( undef, 500 );
    }
    is( $empty, '', 'undefined payload is an empty payload' );
    is( scalar @warnings, 0,
        'undefined payload does not emit an uninitialized warning' );
}

# --- The watch is a spawned process (Michael, 17 Dec 2026) -
# t/246 forbids direct Perl fork, and t/159 found the forked
# shape reading and setting $? unguarded. The first answer, a
# GoRoutine in-process watch, is out: the product Perl on the
# Mac is threadless and go() fails there, and Michael ruled
# the product stays threadless. The watcher is a process
# spawned through GoRoutine spawn, same behaviour, no fork
# and no threads. Every behaviour above stands unchanged;
# these cells pin what only the spawned shape can get wrong.
# The load-bearing fact is the parent the worker itself
# records: the watcher spawns the worker, first and restarted
# alike, one watcher for the service's whole life, and the
# watcher is the service's own child. The server shape still
# matters: the foreground callback blocks without pumping
# anything, and the restart must land while it blocks.
#
# Threadless is named honestly: this leg cannot stage a
# threadless Perl, so no cell here claims to. What stands in
# for it is that nothing in this file skips on useithreads -
# the threadless Mac leg runs every cell below for real and
# is the proof - beside the source guard that the runner
# itself never reaches for go().
{
    my $path = File::Spec->catfile( $Bin, '..', 'lib', 'Developer',
        'Dashboard', 'SystemMenu', 'Runner.pm' );
    open my $fh, '<', $path or die "read $path: $!";
    my @code;
    while ( my $line = <$fh> ) {
        last if $line =~ /^__END__/;
        next if $line =~ /^\s*#/;
        push @code, $line;
    }
    close $fh;
    my $code = join '', @code;
    my ($arbiter_body) = $code =~ /sub _take_arbiter_bounded\s*\{(.*?)\n\}/s;
    like( $arbiter_body || '', qr/\brequire\s+Time::HiRes\s*;/,
        'bounded arbiter loads Time::HiRes before its clock calls' );
    my ($orphan_body) = $code =~ /sub _end_own_orphan\s*\{(.*?)\n\}/s;
    like( $orphan_body || '', qr/\$self\s*->\s*_signal_worker\s*\(\s*\$pid\s*,\s*'TERM'\s*\)/,
        'orphan TERM goes through the worker identity gate' );
    unlike( $orphan_body || '', qr/\bkill\s*\(?\s*'TERM'\s*,\s*\$pid/,
        'orphan teardown never sends TERM to a bare pid' );
    # Qualified calls and inline imports count too:
    # GoRoutine::go(...) and qw(go) are the same reach.
    my @imports = $code =~ /^\s*use\s+[^;]*;/gm;
    ok( $code !~ /\bgo\s*\(/
          && !( grep { /\bgo\b/ } @imports ),
        'threadless: the runner never calls or imports go(), '
          . 'the watch needs no interpreter threads' );
    my ($start_body) = $code =~ /sub _start_watched\s*\{(.*?)\n\}/s;
    like( $start_body || '', qr/json_encode_with_options\s*\(\s*\$snapshot/,
        'watch snapshot uses the house encoder for cloned JSON booleans' );
    unlike( $start_body || '', qr/JSON::XS->new/,
        'watch snapshot does not use a clone-sensitive raw XS encoder' );
    my ($watcher_body) = $code =~ /sub watcher_main\s*\{(.*?)\n\}/s;
    like( $watcher_body || '', qr/\$family_gone\s*=\s*\@final\s*\?\s*\$self->_family_gone_within/,
        'watcher stores the final family wait result' );
    like( $watcher_body || '', qr/\|\|\s*!\$family_gone\s*\?\s*2\s*:\s*0/,
        'watcher publishes failure if a known family member remains' );
}

{
    my $fixture_path = File::Spec->catfile( $Bin, '1176-issue551-menu-isolation.t' );
    open my $fixture_fh, '<', $fixture_path or die "read $fixture_path: $!";
    my $fixture_source = do { local $/; <$fixture_fh> };
    close $fixture_fh or die "close ticket fixture source: $!";
    my $watch_glob = join '', 'glob ', '"', '$watch_tmp', '/d2-menu-watch-*';
    my $glob_count = () = $fixture_source =~ /\Q$watch_glob\E/g;
    is( $glob_count, 0,
        'service fixtures do not split watch paths containing spaces' );
    my $space_root = join '', 'watch ', 'tmp XXXXXX';
    my $space_root_count = () = $fixture_source =~ /\Q$space_root\E/g;
    is( $space_root_count, 2,
        'both service fixtures stage watch directories under a path with spaces' );
    my $direct_report_opens = () = $fixture_source
      =~ /open\s+my\s+\$fh\s*,\s*['"]>['"]\s*,\s*\$report/g;
    is( $direct_report_opens, 0,
        'service reports are not exposed before their buffered write closes' );
    my $atomic_report_writes = () = $fixture_source
      =~ /_watch_state_write\s*\(\s*(?:\$report\b|"\$report\.\$attempt")/g;
    is( $atomic_report_writes, 3,
        'all fixture reports are atomically published before readers observe them' );
}

# Standing neighbour-isolation guards: t/241's fake worker state
# and t/1070's PathRegistry HOME must remain inside disposable roots.
{
    my $runner_test = File::Spec->catfile( $Bin, '241-system-menu-runner.t' );
    open my $runner_fh, '<', $runner_test or die "read $runner_test: $!";
    my $runner_source = do { local $/; <$runner_fh> };
    close $runner_fh or die "close $runner_test: $!";
    like( $runner_source, qr/tempdir\(\s*CLEANUP\s*=>\s*1\s*\)/,
        't/241 keeps fake worker state under a disposable tempdir' );
    like( $runner_source, qr/worker_command\s*=>\s*_fake_worker_command\(\s*\$\w+\s*\)/,
        't/241 passes its isolated tempdir to each fake Runner worker' );

    my $macmenu_test = File::Spec->catfile( $Bin, '1070-system-menu-macmenu.t' );
    open my $macmenu_fh, '<', $macmenu_test or die "read $macmenu_test: $!";
    my $macmenu_source = do { local $/; <$macmenu_fh> };
    close $macmenu_fh or die "close $macmenu_test: $!";
    like( $macmenu_source,
        qr/my\s+\$home\s*=\s*tempdir\(\s*CLEANUP\s*=>\s*1\s*\).*?local\s+\$ENV\{HOME\}\s*=\s*\$home\s*;\s*chdir\s+\$home\s+or\s+die.*?PathRegistry->new/s,
        't/1070 creates a disposable HOME and enters it before PathRegistry setup' );
}

SKIP: {
    skip 'runner lifecycle cells stage POSIX processes', 76
      if $^O eq 'MSWin32';

    # Spawned, the service's own child, and $? the caller's.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $stood, $watcher_row );
        my $result = eval {
            _runner($command)->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                my ($watcher) = _entry_parents($entries);
                $watcher_row = $watcher
                  ? eval {
                    Developer::Dashboard::GoRoutine::process_row($watcher)
                  }
                  : undef;
                $? = 7 << 8;
                return 'served';
            } );
        };
        my $status_after = $?;
        my @parents = _entry_parents($entries);
        ok( $stood, 'spawned premise: the worker entered' );
        ok( @parents == 1 && $parents[0] != $$,
            'spawned: the first worker is the watcher own child, '
              . 'never spawned by the service process itself' )
          or diag 'parents: ' . join( ', ', @parents ) . " service $$";
        ok( $watcher_row && $watcher_row->{ppid} == $$,
            'spawned: the watcher is the service own child, read '
              . 'from the process table while it stood' )
          or diag 'watcher row: '
          . ( $watcher_row ? "$watcher_row->{pid} ppid $watcher_row->{ppid}" : 'none' )
          . " service $$";
        is( $status_after, 7 << 8,
            'spawned: the watcher and its stop never leak $? '
              . 'over the caller, t/159 in behaviour' );
        ok( $result eq 'served' && _all_gone( _entries($entries) )
              && _all_gone(@parents) && _record_clear($lock),
            'spawned cleanup: result stands, no worker, no '
              . 'watcher, no record' );
    }

    # The callback blocks and never pumps, the server shape.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'die-once' );
        my ( $stood, $rows_blocked );
        my $result = eval {
            _runner($command)->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                # Polling the entry file pumps no engine; a
                # fixed sample after a fixed sleep would red a
                # loaded leg that published just after it.
                _wait_entries( $entries, 2, 40 );
                $rows_blocked = scalar( _entries($entries) );
                return 'served';
            } );
        };
        ok( $stood, 'blocked premise: the first worker entered' );
        cmp_ok( $rows_blocked, '>=', 2,
            'blocked server: the dead worker was restarted while '
              . 'the callback blocked without pumping the engine, '
              . 'never waiting for a timer nobody fires' );
        my @parents = _entry_parents($entries);
        my %watchers = map { $_ => 1 } @parents;
        ok( @parents >= 2 && keys(%watchers) == 1 && $parents[0] != $$,
            'blocked server: first and restarted workers share '
              . 'one watcher, the same spawned process for the '
              . 'service whole life, never the service itself' )
          or diag 'parents: ' . join( ', ', @parents ) . " service $$";
        ok( $result eq 'served' && _all_gone( _entries($entries) ),
            'blocked cleanup: no worker stands after the service' );
    }

    # Serving is never blocked by the watch.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $ticks, $restarted ) = ( 0, 0 );
        eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                my ($first) = _entries($entries);
                kill 'KILL', $first if $first;
                my $until = Time::HiRes::time() + 8;
                while ( Time::HiRes::time() < $until ) {
                    $ticks++;
                    select undef, undef, undef, 0.05;
                }
                $restarted = _entries($entries) >= 2 ? 1 : 0;
                return 'served';
            } );
        };
        cmp_ok( $ticks, '>=', 60,
            'serving: the callback kept running through the '
              . 'death, backoff and restart, never blocked by '
              . 'the watch' )
          or diag "ticks: $ticks";
        ok( $restarted,
            'serving: and the restart landed in the same window' );
    }

    # Stop inside the backoff: bounded, and nothing late.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my ( $killed_at, $backoff_deadline, $backoff_entered ) = ( undef, undef, 0 );
        eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                my ($first) = _entries($entries);
                kill 'KILL', $first if $first;
                # Wait for a published deadline and ensure a
                # substantial part of the backoff remains when
                # the service callback returns. If scheduling
                # delayed the first observation, kill the next
                # worker and use its longer backoff interval.
                my $deaths = 1;
                my $until = Time::HiRes::time() + 20;
                while ( Time::HiRes::time() < $until ) {
                    my $backoff = _watch_file( $tmp, 'verdict' );
                    if ( $backoff
                        && _slurp($backoff) =~ /\Abackoff-active\t([0-9]+(?:\.[0-9]+)?)\n\z/ ) {
                        my $remaining = $1 - Time::HiRes::time();
                        if ( $remaining > 0.7 ) {
                            $backoff_deadline = $1;
                            $backoff_entered = 1;
                            last;
                        }
                    }
                    my @seen = _entries($entries);
                    if ( @seen > $deaths ) {
                        $deaths = scalar @seen;
                        kill 'KILL', $seen[-1] if $seen[-1];
                    }
                    select undef, undef, undef, 0.02;
                }
                $killed_at = Time::HiRes::time();
                return 'served';
            } );
        };
        ok( $backoff_entered,
            'stop in backoff premise: the published deadline leaves more than 0.7s at shutdown' )
          or diag 'deadline remaining='
            . ( defined $backoff_deadline ? $backoff_deadline - Time::HiRes::time() : 'unknown' );
        cmp_ok( ( $backoff_deadline // 0 ) - ( $killed_at // 0 ), '>', 0.7,
            'stop in backoff premise: more than 0.7s remains when shutdown starts' );
        my $stop_seconds = Time::HiRes::time() - $killed_at;
        my $rows_at_return = scalar( _entries($entries) );
        cmp_ok( $stop_seconds, '<', 0.7,
            'stop in backoff: shutdown interrupts the one-second wait '
              . 'instead of waiting for it to expire' )
          or diag "stop seconds: $stop_seconds";
        sleep 6;
        is( scalar( _entries($entries) ), $rows_at_return,
            'stop in backoff: no leaked watch stands a worker '
              . 'after the service ended' );
        ok( _all_gone( _entries($entries) ) && _record_clear($lock),
            'stop in backoff cleanup: no worker, no record' );
    }

    # A failed start's retry dies with the service.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        make_path($lock);
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $result;
        capture {
            $result = eval {
                _runner($command)->run_with( sub { return 'served' } );
            };
        };
        rmdir $lock or die "rmdir $lock: $!";
        sleep 6;
        is( $result, 'served', 'leaked retry premise: the service served' );
        is( scalar( _entries($entries) ), 0,
            'leaked retry: clearing the lock after the service '
              . 'ended stands no worker, the retrying watcher died '
              . 'with its service' );
    }
    # Hostile read: a worker that ignores TERM still ends
    # inside the watcher stop bound, never wedging the
    # service on its watcher.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'term-ignore' );
        my ( $stood, $returned_at );
        my $result = eval {
            _runner($command)->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                $returned_at = Time::HiRes::time();
                return 'served';
            } );
        };
        ok( $stood, 'term-ignore premise: the worker entered' );
        cmp_ok( Time::HiRes::time() - $returned_at, '<', 25,
            'term-ignore: the stop confirms inside its bound, '
              . 'the KILL path never wedging the service' );
        ok( $result eq 'served' && _all_gone( _entries($entries) )
              && _record_clear($lock),
            'term-ignore cleanup: no worker, no record' );
    }

    # A service that dies after a restart: its error stands
    # whole and the restarted worker, known only to the
    # watcher, is still stopped and cleared.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'die-once' );
        eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 2, 30 );
                die "service boom\n";
            } );
        };
        like( $@, qr/service boom/,
            'dies after restart: the service error stands whole' );
        ok( _entries($entries) >= 2 && _all_gone( _entries($entries) )
              && _record_clear($lock),
            'dies after restart cleanup: the restarted worker '
              . 'stopped, no record' );
    }
    # The watcher itself killed mid-service. Ryan ruled
    # 17 Dec 2026: the menu is restored under a new watcher,
    # never loud loss alone. Two deaths, each restored: a
    # different watcher pid stands inside a bound with a
    # worker under it, the orphaned worker is not left
    # double, the loss is loud, the dashboard serves
    # throughout, restoration does not spin, and the stop
    # leaves nothing. The callback only polls the entry
    # artefacts, so whatever restores the watcher does so
    # without the serving code pumping anything.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( @rounds, $returned_at, $result, $settled );
        my ( undef, $stderr ) = capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    _wait_entries( $entries, 1, 20 );
                    for my $death ( 1, 2 ) {
                        my @workers  = _entries($entries);
                        my @parents  = _entry_parents($entries);
                        my $watcher  = $parents[-1];
                        my $round    = { watcher => $watcher,
                                         worker  => $workers[-1] };
                        push @rounds, $round;
                        # Never signal ourselves: an in-process
                        # watch reads as the service here, and
                        # that shape must red the premise, not
                        # die by it or wait bounds out.
                        last if !$watcher || $watcher == $$;
                        kill 'KILL', $watcher;
                        $round->{restored} =
                          _wait_entries( $entries, $death + 1, 30 );
                        my @now_workers = _entries($entries);
                        my @now_parents = _entry_parents($entries);
                        $round->{new_worker}  = $now_workers[-1];
                        $round->{new_watcher} = $now_parents[-1];
                        $round->{standing} =
                          $round->{restored}
                          && Developer::Dashboard::GoRoutine::process_running(
                              $round->{new_worker} )
                          && Developer::Dashboard::GoRoutine::process_running(
                              $round->{new_watcher} ) ? 1 : 0;
                        $round->{old_gone} =
                          _gone_inside( 10, $round->{worker} );
                        last if !$round->{restored};
                    }
                    sleep 3 if @rounds == 2 && $rounds[-1]{restored};
                    $settled = scalar _entries($entries);
                    $returned_at = Time::HiRes::time();
                    return 'served';
                } );
            };
        };
        my $stop_seconds = Time::HiRes::time() - ( $returned_at || 0 );
        my $first = $rounds[0] || {};
        ok( $first->{watcher} && $first->{watcher} != $$,
            'watcher death premise: a spawned watcher stood to kill' )
          or diag 'watcher: ' . ( $first->{watcher} || 'none' )
          . " service $$";
        for my $i ( 0, 1 ) {
            my $round = $rounds[$i] || {};
            my $label = $i ? 'second' : 'first';
            ok( $round->{restored},
                "watcher death: the $label killed watcher is "
                  . 'restored inside 30 seconds, a worker enters '
                  . 'again' )
              or diag "round: watcher @{[ $round->{watcher} || 'none' ]}";
            ok( $round->{new_watcher}
                  && $round->{new_watcher} != $round->{watcher}
                  && $round->{new_watcher} != $$
                  && $round->{standing},
                "watcher death: the $label restoration is a new "
                  . 'watcher pid, not the service, with its worker '
                  . 'standing under it' )
              or diag 'new watcher: '
              . ( $round->{new_watcher} || 'none' )
              . ' new worker: ' . ( $round->{new_worker} || 'none' );
            ok( $round->{old_gone},
                "watcher death: the $label orphaned worker is "
                  . 'ended, never left double beside the restored '
                  . 'one' );
        }
        is( $settled, 3,
            'watcher death: two deaths, three workers exactly, '
              . 'restoration never spins' );
        is( $result, 'served',
            'watcher death: the dashboard serves and its result '
              . 'stands over two killed watchers' );
        like( $stderr, qr/watch/i,
            'watcher death: the loss is named loudly on stderr, '
              . 'never silent' )
          or diag "stderr: $stderr";
        cmp_ok( $stop_seconds, '<', 25,
            'watcher death: the stop is bounded, never waiting '
              . 'a dead watcher out' )
          or diag "stop seconds: $stop_seconds";
        my @left = ( _entries($entries), _entry_parents($entries) );
        my $clean = _all_gone( grep { $_ != $$ } @left )
          && _record_clear($lock);
        ok( $clean,
            'watcher death cleanup: no orphan worker or watcher, '
              . 'no record claiming one' );
        kill 'KILL', grep { $_ && $_ != $$ } @left;
    }

    # The service killed outright, no unwind at all: the
    # watcher must end itself and its worker inside a bound,
    # never standing as an orphan pair behind a dead
    # dashboard. The service is its own spawned process, so
    # the kill is real; the fake worker watches nothing, so
    # only the watcher can pass this.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $script = _write( File::Spec->catfile( $dir, 'service.pl' ),
            <<'SERVICE' );
use strict;
use warnings;
{ package Local::Menu551Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) }
}
require Developer::Dashboard::SystemMenu::Runner;
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] },
    platform       => 'macos',
    store          => Local::Menu551Store->new,
    worker_command => [@ARGV],
);
$runner->run_with( sub { sleep 120; return 'served' } );
SERVICE
        my $service = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$Bin/../blib/arch", "-I$Bin/../blib/lib",
              "-I$Bin/../lib", $script, @{$command} ],
            { stdout => File::Spec->catfile( $dir, 'service.out' ),
              stderr => File::Spec->catfile( $dir, 'service.err' ) },
        );
        my $stood = _wait_entries( $entries, 1, 30 );
        my ($watcher) = _entry_parents($entries);
        my @workers = _entries($entries);
        ok( $stood && $service,
            'service death premise: the worker entered under a '
              . 'real spawned service' );
        ok( $watcher && $watcher != $service && $watcher != $$,
            'service death premise: a spawned watcher stands '
              . 'between the service and its worker' )
          or diag 'watcher: ' . ( $watcher || 'none' )
          . " service $service";
        kill 'KILL', $service if $service;
        my @pair = ( @workers, $watcher && $watcher != $$ ? $watcher : () );
        my $gone = _gone_inside( 30, @pair );
        ok( $gone,
            'service death: watcher and worker both end inside '
              . '30 seconds of the service being killed, no '
              . 'orphan pair' );
        ok( _record_clear($lock),
            'service death cleanup: no instance record claims '
              . 'a worker' );
        my $watch_dirs_gone = _watch_dirs_gone_inside( $tmp, 5 );
        ok( $watch_dirs_gone,
            'service death cleanup: confirmed worker teardown removes '
              . 'the private watch directory within the monitor bound' )
          or do {
            for my $watch_dir ( _watch_dirs($tmp) ) {
                opendir( my $watch_dh, $watch_dir );
                my @files = $watch_dh
                  ? grep { $_ ne '.' && $_ ne '..' } readdir $watch_dh
                  : ();
                closedir $watch_dh if $watch_dh;
                my $state_path = File::Spec->catfile( $watch_dir, 'state.json' );
                my $state = eval { JSON::XS->new->utf8->decode( _slurp($state_path) ) } || {};
                my $watcher_note = _slurp( $state->{watcher} );
                my $worker_note = _slurp( $state->{worker} );
                diag 'left watch directory ' . $watch_dir
                  . '; files=' . join( ',', @files )
                  . '; service=' . ( $state->{service} // 'unknown' )
                  . '; watcher-note=' . ( $watcher_note || 'missing' )
                  . '; worker-note=' . ( $worker_note || 'missing' );
            }
          };
        kill 'KILL', grep { $_ && $_ != $$ } @pair;
        eval { Developer::Dashboard::GoRoutine::wait_process($service) }
          if $service;
    }
    # Hostile read of the spawned shape, 17 Dec 2026.
    # The real serving callback is Starman: Net::Server sets
    # its own SIGCHLD reaper inside the callback, replacing
    # anything the runner installed before it, and reaps
    # every child. Restoration that lives only in a service
    # SIGCHLD handler therefore never runs in production,
    # however green a polling callback reads. This cell
    # stages Net::Server's own shape.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $stood, $restored, $result );
        my $old_chld = $SIG{CHLD};
        my ( undef, $stderr ) = capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    require POSIX;
                    $SIG{CHLD} = sub {
                        1 while waitpid( -1, POSIX::WNOHANG() ) > 0;
                    };
                    $stood = _wait_entries( $entries, 1, 20 );
                    my ($watcher) = _entry_parents($entries);
                    kill 'KILL', $watcher if $watcher && $watcher != $$;
                    $restored = _wait_entries( $entries, 2, 30 );
                    return 'served';
                } );
            };
        };
        $SIG{CHLD} = $old_chld;
        ok( $stood, 'server reaper premise: the worker entered' );
        ok( $restored,
            'server reaper: a watcher killed while the serving '
              . 'code holds its own SIGCHLD reaper, as Net::Server '
              . 'does, is still restored inside 30 seconds' )
          or diag "stderr: $stderr";
        is( $result, 'served',
            'server reaper: the service result stands' );
        my @left = ( _entries($entries), _entry_parents($entries) );
        ok( _all_gone( grep { $_ != $$ } @left ) && _record_clear($lock),
            'server reaper cleanup: no orphan, no record' );
        kill 'KILL', grep { $_ && $_ != $$ } @left;
    }

    # A store that cannot be read is a menu failure like any
    # other: the snapshot the watcher is handed must not die
    # in the service before the callback.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        $runner->{store} = bless {}, 'Local::Menu551DyingStore';
        my $result;
        my ( undef, $stderr ) = capture {
            $result = eval { $runner->run_with( sub { 'served' } ) };
        };
        is( $result, 'served',
            'dying store: the dashboard serves without the menu, '
              . 'a store read failure never stops it' );
        like( $stderr, qr/menu/i,
            'dying store: the loss is loud on stderr' );
    }

    # No menu opted in means no watch at all: no watcher
    # process retrying a snapshot that can never gain an
    # item, and the service SIGCHLD left the service's own.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        $runner->{config} = { collectors => [] };
        my $mine = sub { };
        local $SIG{CHLD} = $mine;
        my $kept;
        my $result = eval {
            $runner->run_with( sub {
                $kept = ( $SIG{CHLD} && $SIG{CHLD} == $mine ) ? 1 : 0;
                return 'served';
            } );
        };
        ok( $kept,
            'no menu: the service SIGCHLD handler is never '
              . 'replaced for a menu nobody opted into' );
        ok( $result eq 'served' && !_entries($entries),
            'no menu: the service serves and no worker stands' );
    }

    # A watcher killed inside a start that has not claimed
    # anything - blocked on the arbiter while another
    # service's instance stands - must never have that
    # standing worker ended as its orphan. The instance
    # record names the other service then, not ours.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $dir_a = tempdir( CLEANUP => 1 );
        my $dir_b = tempdir( CLEANUP => 1 );
        my ( $command_a, $entries_a ) = _worker_command( $dir_a, 'standing' );
        my ( $command_b, $entries_b ) = _worker_command( $dir_b, 'standing' );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $standing = _runner($command_a);
        my $pid_a = $standing->start;
        my $stood = $pid_a && _wait_entries( $entries_a, 1, 20 );
        ok( $stood, 'innocent premise: the standing instance stands' );
        my ( $killed, $innocent_alive );
        my $result = eval {
            _runner($command_b)->run_with( sub {
                open my $arbiter, '>>', "$lock-arbiter" or die $!;
                flock( $arbiter, 2 ) or die $!;
                # The watcher by role, from its own note, and
                # inside its blocked retry for real: it notes
                # starting before the claim the held arbiter
                # blocks. Pid order identifies nobody, and a
                # fixed sleep establishes no readiness.
                my $watcher;
                my $until = Time::HiRes::time() + 30;
                while ( Time::HiRes::time() < $until ) {
                    my $note = _watch_file( $tmp, 'watcher' );
                    my $worker_note = _watch_file( $tmp, 'worker' );
                    ($watcher) = _slurp($note) =~ /\A([0-9]+)/;
                    last if $watcher
                      && _slurp($worker_note) =~ /starting/;
                    select undef, undef, undef, 0.1;
                }
                if ( $watcher && $watcher != $$ ) {
                    $killed = $watcher;
                    kill 'KILL', $watcher;
                    sleep 3;
                }
                $innocent_alive =
                  Developer::Dashboard::GoRoutine::process_running($pid_a);
                close $arbiter;
                return 'served';
            } );
        };
        ok( $killed,
            'innocent premise: a yielded watcher stood to kill '
              . 'inside its blocked retry' );
        ok( $innocent_alive,
            'innocent: the standing worker of another service '
              . 'is never ended as a dead watcher orphan' );
        $standing->stop;
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries_a), _entries($entries_b),
            _entry_parents($entries_b) );
    }

    # Monitor hostile read, 18 Dec 2026. The monitor is a
    # new process and a new failure shape: killed alone it
    # must not take the menu with it, and a watcher dead at
    # the stop, with the monitor in no state to restore it,
    # must never hang the shutdown or leave its worker as an
    # orphan behind a success verdict. The dead-at-stop
    # service is its own spawned process, so a hanging stop
    # reds inside a bound instead of hanging the suite.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $monitor, $stood_after );
        my $returned_at;
        my $result = eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                my ($watcher) = _entry_parents($entries);
                my $table = Developer::Dashboard::GoRoutine::process_table();
                ($monitor) = map { $_->{pid} }
                  grep { $_->{ppid} == $$ && $_->{pid} != $watcher }
                  @{ $table->{rows} || [] };
                kill 'KILL', $monitor if $monitor;
                sleep 2;
                my ($worker) = _entries($entries);
                $stood_after = $worker
                  && Developer::Dashboard::GoRoutine::process_running($worker);
                $returned_at = Time::HiRes::time();
                return 'served';
            } );
        };
        ok( $monitor && $stood_after,
            'monitor death: a monitor stood to kill and the '
              . 'menu worker stands on without it' );
        ok( $result eq 'served'
              && Time::HiRes::time() - ( $returned_at || 0 ) < 25,
            'monitor death: the stop is bounded and the '
              . 'result stands' );
        my @left = ( _entries($entries), _entry_parents($entries), $monitor || () );
        ok( _all_gone( grep { $_ != $$ } @left ) && _record_clear($lock),
            'monitor death cleanup: no orphan, no record' );
        kill 'KILL', grep { $_ && $_ != $$ } @left;
    }
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $watch_tmp = tempdir( 'watch tmp XXXXXX', DIR => $dir, CLEANUP => 1 );
        local $ENV{TMPDIR} = $watch_tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $pids = File::Spec->catfile( $dir, 'pids' );
        my $script = _write( File::Spec->catfile( $dir, 'service.pl' ),
            <<'SERVICE' );
use strict;
use warnings;
{ package Local::Menu551Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) }
}
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
my ( $entries, $pids, $watch_tmp, @command ) = @ARGV;
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
    ] },
    platform       => 'macos',
    store          => Local::Menu551Store->new,
    worker_command => \@command,
);
$runner->run_with( sub {
    my $line;
    for ( 1 .. 200 ) {
        if ( open my $fh, '<', $entries ) { $line = <$fh>; close $fh }
        last if $line;
        select undef, undef, undef, 0.1;
    }
    my ( $worker, undef, $watcher ) = split ' ', $line || '';
    my $table = Developer::Dashboard::GoRoutine::process_table();
    my ($monitor) = map { $_->{pid} }
      grep { $_->{ppid} == $$ && $_->{pid} != $watcher }
      @{ $table->{rows} || [] };
    open my $out, '>', $pids or die $!;
    print {$out} join( ' ', $worker || 0, $watcher || 0, $monitor || 0 ), "\n";
    close $out;
    kill 'STOP', $monitor if $monitor;
    kill 'KILL', $watcher if $watcher && $watcher != $$;
    return 'served';
} );
SERVICE
        my $service = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$Bin/../blib/arch", "-I$Bin/../blib/lib",
              "-I$Bin/../lib", $script, $entries, $pids, $watch_tmp, @{$command} ],
            { stdout => File::Spec->catfile( $dir, 'service.out' ),
              stderr => File::Spec->catfile( $dir, 'service.err' ) },
        );
        my $until = Time::HiRes::time() + 30;
        select undef, undef, undef, 0.1
          while !-s $pids && Time::HiRes::time() < $until;
        my ( $worker, $watcher, $monitor );
        if ( open my $fh, '<', $pids ) {
            ( $worker, $watcher, $monitor ) = split ' ', <$fh> || '';
            close $fh;
        }
        ok( $worker && $watcher && $monitor,
            'dead at stop premise: worker, watcher and '
              . 'monitor all stood' )
          or diag "worker @{[ $worker || 'none' ]} watcher "
          . "@{[ $watcher || 'none' ]} monitor @{[ $monitor || 'none' ]}";
        my $exited = _gone_inside( 25, $service );
        ok( $exited,
            'dead at stop: a watcher killed with its monitor '
              . 'stopped never hangs the service shutdown; '
              . 'the service ends inside 25 seconds' );
        my @pair = grep { $_ } ( $worker, $watcher, $monitor );
        ok( _gone_inside( 10, @pair ),
            'dead at stop: the dead watcher worker is ended '
              . 'by the stop, monitor included, never left an '
              . 'orphan behind a success verdict' );
        like( _slurp( File::Spec->catfile( $dir, 'service.err' ) ),
            qr/shutdown could not be confirmed/i,
            'dead at stop: service reports the unconfirmed shutdown' );
        ok( !_record_clear($lock),
            'dead at stop cleanup: ownership record remains for retry' );
        my @watch_dirs = _watch_dirs($watch_tmp);
        my $items_note = @watch_dirs
          ? File::Spec->catfile( $watch_dirs[0], 'worker.items' ) : '';
        my $items_file = $items_note && -e $items_note ? _slurp($items_note) : '';
        chomp $items_file;
        ok( $items_note && -e $items_note && $items_file && -e $items_file,
            'dead at stop cleanup: worker items remain with unconfirmed shutdown' );
        kill 'CONT', $monitor if $monitor;
        kill 'KILL', grep { $_ && $_ != $$ } ( $service, @pair, $monitor || () );
        eval { Developer::Dashboard::GoRoutine::wait_process($service) }
          if $service;
    }

    # Zombie-cell judgement variants, 18 Dec 2026: both
    # guards dead, an orphan that ignores TERM, and a watcher
    # stopped rather than dead at the stop - the hung watcher
    # in deterministic form. Every shape ends bounded, with
    # no worker left and no record claiming one; an honest
    # unconfirmed verdict never excuses an orphan the stop
    # itself could have ended.
    for my $case (
        [ 'both dead',       'both-dead',       'standing',    25 ],
        [ 'term-ignoring orphan', 'dead-at-stop', 'term-ignore', 25 ],
        [ 'watcher stopped', 'watcher-stopped', 'standing',    60 ],
      )
    {
        my ( $name, $mode, $worker_mode, $bound ) = @{$case};
        my $run = _spawned_service( $mode, $worker_mode );
        ok( $run->{worker} && $run->{watcher} && $run->{monitor},
            "$name premise: worker, watcher and monitor all stood" );
        ok( _gone_inside( $bound, $run->{service} ),
            "$name: the service shutdown ends inside $bound seconds" );
        ok( _gone_inside( 10, grep { $_ } ( $run->{worker}, $run->{watcher}, $run->{monitor} ) ),
            "$name: no worker, watcher or monitor is left standing" );
        like( _slurp( $run->{stderr} ), qr/shutdown could not be confirmed/i,
            "$name: service reports the unconfirmed shutdown" );
        ok( !_record_clear( $run->{lock} ),
            "$name cleanup: ownership record remains for retry" );
        my @watch_dirs = _watch_dirs( $run->{watch_tmp} );
        my $items_note = @watch_dirs
          ? File::Spec->catfile( $watch_dirs[0], 'worker.items' ) : '';
        my $items_file = $items_note && -e $items_note ? _slurp($items_note) : '';
        chomp $items_file;
        ok( $items_note && -e $items_note && $items_file && -e $items_file,
            "$name cleanup: worker items remain with unconfirmed shutdown" );
        _service_cleanup($run);
    }

}

# --- Reviewer prep round (Ryan, 18 Dec 2026) -----------------
#
# Windows is named unsupported-with-isolation: the supported
# menu is macOS only, the Windows start stands direct and
# isolated in run_with, and no watcher restores a worker
# there. That ruling is stated, never silent; what must still
# hold there is that loss is loud, pinned in the direct-path
# cell below on the Windows leg itself.
#
# Residuals standing at the token round, named here and in
# the hostile-read report, never silent. The watcher pid now
# carries its start token and a mismatch names nobody at the
# monitor and at the stop, pinned below; a failed monitor
# spawn is loud and the snapshot encode is guarded. Still
# bare, because a real recycle cannot be staged on demand:
# (1) the monitor pid in the service - Starman can reap a
# dead monitor, its pid recycle, and the stop TERM or KILL
# an innocent; (2) the service pid the watcher and monitor
# poll - a recycled service pid keeps both alive; (3) the
# worker file - an orphan that died and recycled before a
# late cleanup could take that cleanup's TERM; (4) the
# dead-watcher record unlink matches pid alone, no arbiter,
# token or generation, so a successor at a reused pid is
# the risk, a successor at a different pid is safe; (5) a
# watcher note whose token could not be read at note time
# is trusted bare. Record unlink also stands outside the
# arbiter, so a successor claiming between read and unlink
# is the narrow CodeRabbit window, and
# two Runner.pm comments still describe the starting and
# exit-code shapes the code no longer has.
SKIP: {
    skip 'runner lifecycle cells stage POSIX processes', 35
      if $^O eq 'MSWin32';

    # Restoration cannot spin: the state file gone, every
    # restored watcher dies on startup, and the monitor must
    # back off, not crash-loop at spawn speed with a stderr
    # flood for the service's whole life.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $staged;
        my $callback_completed = 0;
        my $result;
        my $run_error = '';
        # Judged by the gaps between restorations, never by a
        # count in a fixed window (VM proof, 18 Dec 2026): the
        # first restoration carries the stopped worker's full
        # three second TERM wait and family census, and every
        # later one carries a whole Perl startup to its death
        # on the missing state, so a loaded leg
        # moves the count in fifteen seconds without the
        # backoff moving at all. The gaps can only grow under
        # load: the second to third restoration sleeps the
        # two second backoff, the third to fourth the four
        # second one, and a crash-loop at spawn speed, or a
        # backoff sleep cut short, fails those floors.
        my $errfile = File::Spec->catfile( $dir, 'monitor.err' );
        my @restored_at;
        {
            # Descriptor 2 itself, never a localised glob: the
            # monitor is a spawned process and inherits the
            # descriptor, not this test's glob.
            open my $saved, '>&', \*STDERR or die "stderr save: $!";
            open STDERR, '>', $errfile or die "stderr: $!";
            $result = eval {
                _runner($command)->run_with( sub {
                    _wait_entries( $entries, 1, 60 );
                    my ($watcher) = _entry_parents($entries);
                    # The monitor is proven alive before any
                    # wreckage (19 Dec 2026, zero restorations
                    # under load): it reads the state file only
                    # at its own startup, so unlinking the state
                    # while a loaded monitor is still loading
                    # modules makes it exit lost, correctly, and
                    # nothing is left to restore. One real
                    # restoration and a second worker first; only
                    # then is the state removed under a monitor
                    # that holds it in memory.
                    kill 'KILL', $watcher if $watcher && $watcher != $$;
                    my $proved = _wait_entries( $entries, 2, 180 );
                    my $state = _watch_file( $tmp, 'state.json' );
                    my @parents = _entry_parents($entries);
                    my $second = $parents[-1];
                    my $base = () =
                      _slurp($errfile) =~ /restoring the menu/g;
                    $staged = $proved && $second && $state
                      && unlink($state);
                    kill 'KILL', $second if $second && $second != $$;
                    my $until = Time::HiRes::time() + 180;
                    while ( @restored_at < 4
                        && Time::HiRes::time() < $until )
                    {
                        my $seen = () =
                          _slurp($errfile) =~ /restoring the menu/g;
                        push @restored_at, Time::HiRes::time()
                          while @restored_at < $seen - $base;
                        select undef, undef, undef, 0.05;
                    }
                    $callback_completed = 1;
                    return 'served';
                } );
            };
            $run_error = $@;
            open STDERR, '>&', $saved or die "stderr restore: $!";
        }
        ok( $staged,
            'restoration backoff premise: a watcher stood and '
              . 'its state file was removed under the service' );
        ok( @restored_at >= 4
              && $restored_at[2] - $restored_at[1] >= 1.8
              && $restored_at[3] - $restored_at[2] >= 3.8,
            'restoration backoff: a watcher that dies on every '
              . 'startup is retried for real, and the gaps '
              . 'between restorations carry the growing '
              . 'backoff, never a spin at spawn speed' )
          or diag 'restorations: ' . scalar(@restored_at)
          . ', gaps: '
          . join( ', ',
            map { sprintf '%.2f', $restored_at[$_] - $restored_at[ $_ - 1 ] }
              1 .. $#restored_at )
          . ', stderr: ' . substr( _slurp($errfile), -600 );
        ok( $callback_completed,
            'restoration backoff: the service callback completes before stop is judged' );
        ok( !defined($result) && $run_error =~ /shutdown could not be confirmed/i,
            'restoration backoff: missing state leaves shutdown explicitly unconfirmed' )
          or diag "result=" . ( defined $result ? $result : 'undef' ) . " error=$run_error";
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries) );
    }

    # An optional surface can never block serving: the claim
    # arbiter held before the service starts, the watcher
    # blocked inside its first start, and the callback must
    # still enter promptly, never after a 60 second verdict
    # wait.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        open my $arbiter, '>>', "$lock-arbiter" or die $!;
        flock( $arbiter, 2 ) or die $!;
        my $began = Time::HiRes::time();
        my $entered;
        my $result = eval {
            _runner($command)->run_with( sub {
                $entered = Time::HiRes::time() - $began;
                close $arbiter;
                sleep 3;
                return 'served';
            } );
        };
        ok( defined $entered && $entered < 10,
            'never block serving: a hung claim arbiter delays '
              . 'the serving callback by under 10 seconds' )
          or diag 'callback entered after '
          . ( defined $entered ? sprintf( '%.1f', $entered ) : 'never' )
          . ' seconds';
        is( $result, 'served',
            'never block serving: the service result stands' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries) );
    }

    # The direct startup route used where no POSIX watcher is
    # available must bound its own arbiter wait too. A held
    # takeover lock is a menu failure; it cannot hold the
    # foreground callback behind a blocking flock.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $arbiter_path = "$lock-arbiter";
        open my $arbiter, '>>', $arbiter_path or die $!;
        flock( $arbiter, 2 ) or die $!;
        my $began = Time::HiRes::time();
        my ( $result, $stderr );
        {
            local $SIG{ALRM} = sub { die "direct startup arbiter timed out\n" };
            alarm 10;
            ( undef, $stderr ) = capture {
                no warnings 'redefine';
                local *Developer::Dashboard::SystemMenu::Runner::_start_watched
                  = sub { return ( undef, undef, 0 ) };
                $result = eval { _runner( [] )->run_with( sub { 'served' } ) };
            };
            alarm 0;
        }
        close $arbiter;
        my $elapsed = Time::HiRes::time() - $began;
        is( $result, 'served',
            'direct startup: the service result stands over a held arbiter' );
        cmp_ok( $elapsed, '<', 5,
            'direct startup: a held arbiter cannot block the serving callback' )
          or diag "direct startup elapsed $elapsed seconds";
        like( $stderr, qr/arbiter/i,
            'direct startup: arbiter timeout is reported as a menu failure' );
    }

    # No menu, no litter: a serve nobody opted into leaves no
    # watch directory behind, however often it starts.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        $runner->{config} = { collectors => [] };
        my $result = eval { $runner->run_with( sub { 'served' } ) };
        is( $result, 'served', 'no litter: the service serves' );
        my @left = _watch_dirs($tmp);
        ok( !@left,
            'no litter: a no-items serve leaves no watch '
              . 'directory standing' )
          or diag "left: @left";
    }

    # No verdict is honest, an orphan is not: the watcher
    # blocked clearing its record under a held arbiter, no
    # shutdown verdict lands, the stop bounds out unconfirmed
    # over the result, and still ends its own worker.
    # SUPERSEDED PIN (Ryan Q4 fail-closed ruling, 20 Dec
    # 2026): this cell once also required the record cleared
    # behind the die, but the test process holds the arbiter
    # flock for the whole stop and releases it only after, so
    # that required exactly the unlink without the arbiter the
    # ruling forbids. No AC requires clearing under a held
    # arbiter. The ruling substance instead: the record left
    # standing is only the own dead worker, token carrying,
    # the stop bounded and loud, and once the arbiter frees
    # the next contender judges it and is never latched. A
    # successor under a held arbiter is judged in the
    # arbiter cells at the end of this file (Nora attack).
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $arbiter;
        my $stood;
        my $captured;
        my $result = eval {
            _runner($command)->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 );
                for ( 1 .. 400 ) {
                    $captured = _slurp($lock);
                    last if $captured =~ /^[0-9]+[ \t]+\S+/;
                    select undef, undef, undef, 0.05;
                }
                open $arbiter, '>>', "$lock-arbiter" or die $!;
                flock( $arbiter, 2 ) or die $!;
                return 'served';
            } );
        };
        my $error = $@;
        close $arbiter if $arbiter;
        ok( $stood, 'no verdict premise: the worker entered' );
        ok( !defined $result && $error =~ /shutdown|unconfirm/i,
            'no verdict: the unconfirmed shutdown surfaces '
              . 'over the service result' )
          or diag "error: $error";
        ok( _gone_inside( 10, grep { $_ != $$ } _entries($entries) ),
            'no verdict: no worker is left standing behind '
              . 'the honest die' );
        my ($worker_pid) = grep { $_ != $$ } _entries($entries);
        my $standing = _slurp($lock);
        ok( $worker_pid && $captured
              && $captured =~ /^\Q$worker_pid\E[ \t]+\S+/
              && $standing eq $captured,
            'no verdict cleanup: under the held arbiter nothing '
              . 'is cleared, and what stands is only the own dead '
              . 'worker, token carrying' )
          or diag "worker=$worker_pid record=[$standing]";
        my ($claim) = eval { _runner($command)->_take_instance_lock };
        ok( $claim,
            'no verdict cleanup: once the arbiter frees, the next '
              . 'contender judges the dead record and is not '
              . 'latched by it' )
          or diag "record=[$standing] err=$@";
        close $claim if $claim;
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries) );
    }
    # The serving bound abandons nothing: the arbiter frees
    # after the callback entered, and the menu still arrives
    # under the same watcher, then stops clean.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        open my $arbiter, '>>', "$lock-arbiter" or die $!;
        flock( $arbiter, 2 ) or die $!;
        my ( $before, $arrived );
        my $result = eval {
            _runner($command)->run_with( sub {
                $before = scalar _entries($entries);
                close $arbiter;
                $arrived = _wait_entries( $entries, 1, 20 );
                return 'served';
            } );
        };
        is( $before, 0,
            'arbiter frees premise: no menu stood when serving began' );
        ok( $arrived,
            'arbiter frees: the menu still arrives after the '
              . 'serving bound, never abandoned' );
        ok( $result eq 'served' && _record_clear($lock),
            'arbiter frees: clean stop, no record claims a worker' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries) );
    }

    # A snapshot that cannot encode is a menu failure, never a
    # dashboard failure, and leaves no litter.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        $runner->{config}{unencodable} = sub { 1 };
        my $result;
        my ( undef, $stderr ) = capture {
            $result = eval { $runner->run_with( sub { 'served' } ) };
        };
        is( $result, 'served',
            'encode failure: the dashboard serves without the menu' );
        like( $stderr, qr/could not start/i,
            'encode failure: the loss is named loudly' );
        my @left = _watch_dirs($tmp);
        ok( !@left, 'encode failure: no watch directory left' )
          or diag "left: @left";
    }
    # Q at ddfc9acf: a watcher spawn failure leaves the watch
    # directory and its state file standing, one per serve.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        my $result;
        my ( undef, $stderr ) = capture {
            no warnings 'redefine';
            local *Developer::Dashboard::SystemMenu::Runner::_spawn_watcher =
              sub { die "staged spawn failure\n" };
            $result = eval { _runner($command)->run_with( sub { 'served' } ) };
        };
        is( $result, 'served', 'watcher spawn failure: the dashboard serves' );
        like( $stderr, qr/watcher could not start/i,
            'watcher spawn failure: named loudly' );
        my @left = _watch_dirs($tmp);
        ok( !@left, 'watcher spawn failure: no watch directory left' )
          or diag "left: @left";
    }
    # Identity decides, not the raw note (Ryan, 19 Dec 2026).
    # The monitor is already dead and the watcher note is
    # corrupted, but the captured token still proves the live
    # watcher. TERM lets that watcher publish its own success
    # verdict; the fixture never fabricates one before stop.
    # A real stranger is different: moved identity, pinned
    # unsignalled in the moved and mismatched-noted cells below.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $watcher, $staged );
        # Children already standing are not this run's monitor:
        # naming the first other child killed a stranger under
        # load and left the monitor to restore (164 flake).
        my %pre = map { $_->{pid} => 1 }
          grep { $_->{ppid} == $$ }
          @{ Developer::Dashboard::GoRoutine::process_table()->{rows} || [] };
        my $result = eval {
            _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                ($watcher) = _entry_parents($entries);
                my $table = Developer::Dashboard::GoRoutine::process_table();
                my ($monitor) = map { $_->{pid} }
                  grep { $_->{ppid} == $$ && $_->{pid} != $watcher && !$pre{ $_->{pid} } }
                  @{ $table->{rows} || [] };
                kill 'KILL', $monitor if $monitor;
                my $dead = $monitor && _gone_inside( 10, $monitor );
                my $note = _watch_file( $tmp, 'watcher' );
                if ( $watcher && $note && open my $fh, '>', $note ) {
                    print {$fh} "$watcher not-its-token\n";
                    close $fh;
                    $staged = $dead ? 1 : 0;
                }
                return 'served';
            } );
        };
        ok( $staged,
            'token mismatch premise: watcher stood, monitor '
              . 'killed, its pid noted with a foreign token' );
        ok( $watcher && _gone_inside( 10, $watcher ),
            'token mismatch: identity decides, the proven own '
              . 'watcher is ended despite its corrupted note' )
          or diag "watcher=", $watcher // 'undef', ' state=',
          ( ( eval { Developer::Dashboard::GoRoutine::process_row($watcher) }
              || {} )->{state} || 'none' );
        ok( _gone_inside( 10, grep { $_ != $$ } _entries($entries) )
              && _record_clear($lock),
            'token mismatch: the watcher publishes its real '
              . 'shutdown and the own orphan and record are cleared' )
          or diag 'entries ', join( ',', _entries($entries) ),
          ' record ', _slurp($lock);
        is( $result, 'served',
            'token mismatch: the service result stands, bounded' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries) );
    }
    # CodeRabbit PR 567, 18 Dec 2026. Temporary storage is
    # inside startup isolation: tempdir throwing must never
    # stop the callback, even before the menu is judged.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        my $result;
        my ( undef, $stderr ) = capture {
            no warnings 'redefine';
            local *File::Temp::tempdir =
              sub { die "staged temporary storage failure\n" };
            $result = eval { _runner($command)->run_with( sub { 'served' } ) };
        };
        is( $result, 'served',
            'tempdir failure: the dashboard serves without the menu' );
        like( $stderr, qr/could not start/i,
            'tempdir failure: the loss is named loudly' );
        ok( _record_clear($lock), 'tempdir failure: no record claims a worker' );
    }
    # An unchecked state write spawns children that die on the
    # unreadable state and stalls serving for the whole verdict
    # bound, with no parent-side message.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, undef ) = _worker_command( $dir, 'standing' );
        require Developer::Dashboard::SystemMenu::Runner;
        my $orig = \&Developer::Dashboard::SystemMenu::Runner::_watch_state_write;
        my ( $result, $entered );
        my $began = Time::HiRes::time();
        my ( undef, $stderr ) = capture {
            no warnings 'redefine';
            local *Developer::Dashboard::SystemMenu::Runner::_watch_state_write =
              sub { $_[0] =~ /state\.json\z/ ? 0 : $orig->(@_) };
            $result = eval {
                _runner($command)->run_with( sub {
                    $entered = Time::HiRes::time() - $began;
                    return 'served';
                } );
            };
        };
        is( $result, 'served', 'state write failure: the dashboard serves' );
        ok( defined $entered && $entered < 6,
            'state write failure: serving never waits the verdict '
              . 'bound out for children that cannot read their state' )
          or diag 'entered after ' . ( $entered // 'never' );
        like( $stderr, qr/could not start/i,
            'state write failure: named loudly by the parent' );
    }
    # A replacement watcher spawned as shutdown begins must
    # honour the stopping marker: staged deterministically by
    # standing the marker before the watcher starts, the shape
    # the monitor race leaves behind.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my %f = map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(state.json verdict worker watcher stopping shutdown);
        _write( $f{stopping}, "stopping\n" );
        _write( $f{'state.json'}, JSON::XS->new->canonical->encode( {
            config => { collectors => [
                { name => 'build', indicator => { macmenu => 1, icon => 'B' } } ] },
            platform => 'macos', worker_command => $command,
            indicators => [ { name => 'build', icon => 'B', status => 'ok' } ],
            service => $$, verdict => $f{verdict}, worker => $f{worker},
            watcher => $f{watcher}, stopping_file => $f{stopping},
            shutdown => $f{shutdown}, state => $f{'state.json'},
        } ) );
        my $watcher = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$Bin/../blib/arch", "-I$Bin/../blib/lib", "-I$Bin/../lib",
              '-MDeveloper::Dashboard::SystemMenu::Runner',
              '-e', 'Developer::Dashboard::SystemMenu::Runner->watcher_main($ARGV[0])',
              $f{'state.json'} ], {} );
        _gone_inside( 10, $watcher );
        ok( !_entries($entries),
            'stopping replacement: a watcher started after shutdown '
              . 'began never stands a menu worker' );
        ok( _gone_inside( 5, $watcher ),
            'stopping replacement: and it ends, never outlives the stop' );
        kill 'KILL', grep { $_ && $_ != $$ } ( $watcher, _entries($entries) );
        eval { Developer::Dashboard::GoRoutine::wait_process($watcher) };
    }
    # The worker pid carries its token too: a worker file
    # noting a live process with a foreign token names nobody,
    # and orphan cleanup never signals it.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $worker, $staged, $result, $result_error );
        eval {
            $result = _runner($command)->run_with( sub {
                _wait_entries( $entries, 1, 20 );
                ($worker) = _entries($entries);
                my ($watcher) = _entry_parents($entries);
                my $table = Developer::Dashboard::GoRoutine::process_table();
                my ($monitor) = map { $_->{pid} }
                  grep { $_->{ppid} == $$ && $_->{pid} != $watcher }
                  @{ $table->{rows} || [] };
                kill 'KILL', $monitor if $monitor;
                kill 'KILL', $watcher if $watcher && $watcher != $$;
                my $note = _watch_file( $tmp, 'worker' );
                $staged = $worker && $note
                  && _write( $note, "$worker not-its-token\n" );
                return 'served';
            } );
            1;
        };
        $result_error = $@;
        ok( $staged, 'worker token premise: live pid noted with a foreign token' );
        ok( $worker && Developer::Dashboard::GoRoutine::process_running($worker),
            'worker token: orphan cleanup never signals a recycled pid' );
        ok( !defined $result && $result_error =~ /shutdown could not be confirmed/i,
            'worker token: dead watcher without a verdict leaves service shutdown unconfirmed' )
          or diag "result=", defined $result ? $result : 'undef', " error=[$result_error]";
        kill 'KILL', grep { $_ && $_ != $$ } ( $worker || () );
    }

}

# Windows, unsupported-with-isolation, named above: the
# direct start must at least name a worker that ends during
# startup, so no silent loss is never literally false there.
# Proof 1141 showed why this bites: Windows is the none
# token mode, its completion judges process_running alone,
# and that contract reports a spawned child held open by
# the spawn registry as running even after it exited - so
# a worker dead inside the publish grace completed a
# record, start returned its pid, and the loss was silent.
# Completion state (process_exited), not existence, is the
# evidence the direct path must judge.
SKIP: {
    skip 'direct-path early death is the Windows shape', 3
      if $^O ne 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 );
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my ( $command, $entries ) = _worker_command( $dir, 'instant' );
    my $result;
    my ( undef, $stderr ) = capture {
        $result = eval { _runner($command)->run_with( sub { 'served' } ) };
    };
    ok( _entries($entries) == 1,
        'windows direct premise: the fake worker entered '
          . 'and recorded itself, then ended during startup' );
    is( $result, 'served',
        'windows direct: the dashboard serves without the menu' );
    like( $stderr, qr/ended|died|exited|early|startup/i,
        'windows direct: a worker ending during startup is '
          . 'named loudly, never silent' );
}

# Real HTTP (Sana, visiting): the callback cells above prove
# run_with hands a payload whole, not that the dashboard
# serves. This stages the production route itself -
# _dashboard-core web-foreground, its own runner around the
# real start_web - in a fixture home with a menu opted in on
# this platform and a directory where the lock record must
# land. The page must answer 200 over a real socket, the
# menu loss must be named in the service's own stderr, and
# the service must stop bounded. Free ports for web and the
# WebSocket companion both, so parallel proofs cannot clash.
SKIP: {
    skip 'real HTTP cell stages the POSIX foreground service', 4
      if $^O eq 'MSWin32';
    require IO::Socket::INET;
    require IO::Select;
    require Developer::Dashboard::IndicatorStore;
    my $dir = tempdir( CLEANUP => 1 );
    my $cfg = File::Spec->catdir( $dir, 'configs' );
    make_path($cfg);
    my $free_port = sub {
        my $s = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1 )
          or die "free port: $!";
        my $port = $s->sockport;
        close $s;
        return $port;
    };
    my $port    = $free_port->();
    my $ws_port = $free_port->();
    _write( File::Spec->catfile( $cfg, 'config.json' ),
        JSON::XS->new->canonical->encode( {
            web => { websocket_port => $ws_port },
            collectors => [ { name => 'build', command => 'echo ok',
                indicator => { macmenu => 1, icon => 'B', label => 'Build' } } ],
            indicators => [ { name => 'build',
                indicator => { ubuntu => 1, windows => 1 } } ],
        } ) );
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    make_path($lock);
    my ( $service, $response );
    {
        local $ENV{HOME} = $dir;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $cfg;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $store = Developer::Dashboard::IndicatorStore->new(
            paths => Developer::Dashboard::PathRegistry->new );
        $store->set_indicator( 'build',
            icon => 'B', status => 'ok', label => 'Build' );
        my $repo = File::Spec->catdir( $Bin, '..' );
        $service = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/blib/arch", "-I$repo/blib/lib", "-I$repo/lib",
              File::Spec->catfile( $repo, 'share', 'private-cli', '_dashboard-core' ),
              'web-foreground', '--host', '127.0.0.1', '--port', $port,
              '--workers', 1, '--no-ssl' ],
            { cwd    => $dir,
              stdout => File::Spec->catfile( $dir, 'web.out' ),
              stderr => File::Spec->catfile( $dir, 'web.err' ) } );
    }
    my $until = Time::HiRes::time() + 60;
    while ( Time::HiRes::time() < $until && !$response ) {
        my $c = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port, Timeout => 2 );
        if ($c) {
            print {$c} "GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n";
            # Deadline-aware read (CodeRabbit): a service that
            # accepts and then stops must not hang the suite
            # past the loop deadline or skip cleanup.
            my $got = '';
            while ( Time::HiRes::time() < $until ) {
                my $ready = IO::Select->new($c)->can_read(1);
                last if !$ready;
                my $n = sysread $c, my $chunk, 65536;
                last if !$n;
                $got .= $chunk;
            }
            $response = $got if length $got;
            close $c;
        }
        select undef, undef, undef, 0.25 if !$response;
    }
    like( $response // '', qr/\AHTTP\/1\.[01] 200 /,
        'real HTTP: the dashboard page answers 200 over a real '
          . 'socket with the menu lock blocked' );
    ok( length( $response // '' ) > 1000,
        'real HTTP: the answer is the page whole, not a stub' );
    like( _slurp( File::Spec->catfile( $dir, 'web.err' ) ),
        qr/system menu could not start and the dashboard serves without it/,
        'real HTTP: the menu loss is named in the service stderr' );
    kill 'TERM', $service if $service && $service != $$;
    my $stopped = $service ? _gone_inside( 20, $service ) : 0;
    kill 'KILL', $service if $service && $service != $$ && !$stopped;
    eval { Developer::Dashboard::GoRoutine::wait_process($service) }
      if $service;
    ok( $stopped, 'real HTTP: the service stops bounded on TERM' );
}

# Composition with issue 521 (hostile read of the composed
# head): 521's family census lives in the runner stop, so a
# wedged helper under the watcher must die with its worker on
# the normal stop - and on every other route that ends a
# worker. The orphan routes (monitor restoration, dead
# watcher, no verdict) end the worker pid alone today, which
# is exactly the orphan 521 removed from the direct stop.
SKIP: {
    skip 'wedged helper cells need POSIX signals', 24
      if $^O eq 'MSWin32';
    my $wedged = sub {
        my ($dir) = @_;
        my $entries = File::Spec->catfile( $dir, 'entries' );
        my $helpers = File::Spec->catfile( $dir, 'helpers' );
        my $helper  = _write( File::Spec->catfile( $dir, 'helper.pl' ), <<'HELPER' );
use strict; use warnings;
my ($helpers) = @ARGV;
open my $fh, '>>', $helpers or die $!;
print {$fh} "$$\n"; close $fh;
sleep 1 while 1;
HELPER
        my $worker = _write( File::Spec->catfile( $dir, 'wedged.pl' ), <<'WORKER' );
use strict; use warnings;
use Developer::Dashboard::GoRoutine qw(spawn);
my ( $entries, $helpers, $helper ) = @ARGV;
local $/; my $json = <STDIN>;
$SIG{TERM} = 'IGNORE';
spawn( [ $^X, $helper, $helpers ], {} );
require Time::HiRes;
open my $fh, '>>', $entries or die $!;
print {$fh} "$$ ", Time::HiRes::time(), " ", getppid(), "\n";
close $fh;
sleep 1 while 1;
WORKER
        my $repo = File::Spec->catdir( $Bin, '..' );
        return ( [ $^X, "-I$repo/blib/arch", "-I$repo/blib/lib", "-I$repo/lib",
                   $worker, $entries, $helpers, $helper ], $entries, $helpers );
    };
    my $helper_pids = sub {
        my ($file) = @_;
        return _slurp($file) =~ /([0-9]+)/g;
    };
    my $wait_helpers = sub {
        my ( $file, $want ) = @_;
        my $until = Time::HiRes::time() + 20;
        my @pids = $helper_pids->($file);
        while ( @pids < $want && Time::HiRes::time() < $until ) {
            select undef, undef, undef, 0.1;
            @pids = $helper_pids->($file);
        }
        return @pids >= $want ? 1 : 0;
    };
    # The watcher has recorded this helper in the family
    # file, inside a bound. Premise, not hope: a fixed sleep
    # let a loaded leg stop or kill before any census ran,
    # and the cell redded for staging beside a sound stop
    # (double-death, test 197, 20 Dec 2026) - or passed
    # vacuously with no family file at all.
    my $wait_family = sub {
        my ( $tmp, $pid ) = @_;
        return 0 if !$pid;
        my $until = Time::HiRes::time() + 20;
        select undef, undef, undef, 0.1
          while _slurp( _watch_file( $tmp, 'worker.family' ) ) !~ /\b$pid\b/
          && Time::HiRes::time() < $until;
        return _slurp( _watch_file( $tmp, 'worker.family' ) ) =~ /\b$pid\b/ ? 1 : 0;
    };

    # Normal stop: helper stopped outright, worker TERM-deaf.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my ( $stood, $returned_at );
        my $result = eval {
            _runner($command)->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 )
                  && $wait_helpers->( $helpers, 1 );
                my ($helper) = $helper_pids->($helpers);
                kill 'STOP', $helper if $helper && $helper != $$;
                $returned_at = Time::HiRes::time();
                return 'served';
            } );
        };
        my $error = $@;
        ok( $stood, '521 composed premise: wedged worker and helper stood' );
        ok( ( $result // '' ) eq 'served'
              && Time::HiRes::time() - $returned_at < 40,
            '521 composed: the watcher stop confirms the wedged '
              . 'family inside the verdict bound, no unconfirmed die' )
          or diag "error: $error";
        ok( _all_gone( _entries($entries), $helper_pids->($helpers) )
              && _record_clear($lock),
            '521 composed cleanup: worker, wedged helper and record all gone' );
        kill 'KILL', grep { $_ && $_ != $$ } $helper_pids->($helpers);
    }

    # Watcher killed: restoration ends the orphan. The wedged
    # helper must end with it, never stand beside the new menu.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my ( $stood, $restored, $first_helper, $result );
        capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $stood = _wait_entries( $entries, 1, 20 )
                      && $wait_helpers->( $helpers, 1 );
                    ($first_helper) = $helper_pids->($helpers);
                    kill 'STOP', $first_helper
                      if $first_helper && $first_helper != $$;
                    my ($watcher) = _entry_parents($entries);
                    kill 'KILL', $watcher if $watcher && $watcher != $$;
                    $restored = _wait_entries( $entries, 2, 40 );
                    return 'served';
                } );
            };
        };
        ok( $stood, '521 orphan premise: wedged family stood under the watcher' );
        ok( $restored, '521 orphan: the menu was restored under a new watcher' );
        ok( $first_helper && _gone_inside( 5, $first_helper ),
            '521 orphan: restoration ends the wedged helper with '
              . 'its worker, never the worker pid alone' )
          or diag "first helper $first_helper still stands";
        ok( ( $result // '' ) eq 'served' && _record_clear($lock),
            '521 orphan cleanup: result stands, no record' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), $helper_pids->($helpers) );
    }
    # Worker killed under the watcher: the restart must not
    # leave its wedged helper standing. A dead worker reaps at
    # once, so a stop that censuses only after a failed reap
    # never names the family at all.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $tmp  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my ( $stood, $restarted, $first_helper, $result );
        capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $stood = _wait_entries( $entries, 1, 20 )
                      && $wait_helpers->( $helpers, 1 );
                    ($first_helper) = $helper_pids->($helpers);
                    kill 'STOP', $first_helper
                      if $first_helper && $first_helper != $$;
                    $stood &&= $wait_family->( $tmp, $first_helper );
                    my ($worker) = _entries($entries);
                    kill 'KILL', $worker if $worker && $worker != $$;
                    $restarted = _wait_entries( $entries, 2, 40 );
                    return 'served';
                } );
            };
        };
        ok( $stood, '521 restart premise: wedged family stood under the watcher' );
        ok( $restarted, '521 restart: the worker was restarted' );
        ok( $first_helper && _gone_inside( 5, $first_helper ),
            '521 restart: a worker dying under the watcher takes '
              . 'its wedged helper with it' )
          or diag "first helper $first_helper still stands";
        ok( ( $result // '' ) eq 'served' && _record_clear($lock),
            '521 restart cleanup: result stands, no record' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), $helper_pids->($helpers) );
    }
    # Watcher stopped, then worker dead: the family the
    # watcher censused lives only in its memory, so the stop
    # that kills the watcher and ends the orphan must still
    # take the wedged helper with it, never leave it beside a
    # success verdict.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $tmp  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my ( $stood, $first_helper, $result, $run_error );
        capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $stood = _wait_entries( $entries, 1, 20 )
                      && $wait_helpers->( $helpers, 1 );
                    ($first_helper) = $helper_pids->($helpers);
                    kill 'STOP', $first_helper
                      if $first_helper && $first_helper != $$;
                    $stood &&= $wait_family->( $tmp, $first_helper );
                    my ($watcher) = _entry_parents($entries);
                    kill 'STOP', $watcher if $watcher && $watcher != $$;
                    my ($worker) = _entries($entries);
                    kill 'KILL', $worker if $worker && $worker != $$;
                    return 'served';
                } );
            };
            $run_error = $@;
        };
        ok( $stood,
            '521 double-death premise: censused wedged family stood under the watcher' )
          or diag "helper=", $first_helper // 'none';
        ok( $first_helper && _gone_inside( 5, $first_helper ),
            '521 double-death: a stopped watcher and dead worker '
              . 'still take the wedged helper with them' )
          or diag "first helper $first_helper still stands";
        ok( !defined $result && $run_error =~ /(?:confirm|shutdown)/i,
            '521 double-death: interrupted watcher cannot claim successful shutdown' )
          or diag "result=", defined $result ? $result : 'undef', " error=$run_error";
        ok( !_record_clear($lock),
            '521 double-death: unconfirmed shutdown retains the ownership record' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), $helper_pids->($helpers) );
    }
    # Persisted family, normal stop: the family file must not
    # leave the watch directory standing. The stop unlinks the
    # state files it knows and rmdirs; a worker.family left
    # behind makes that rmdir fail on every serve whose worker
    # ever had a helper, which in production is every serve.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $tmp  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my $stood;
        my $result = eval {
            _runner($command)->run_with( sub {
                $stood = _wait_entries( $entries, 1, 20 )
                  && $wait_helpers->( $helpers, 1 );
                my ($helper) = $helper_pids->($helpers);
                $stood &&= $wait_family->( $tmp, $helper );
                return 'served';
            } );
        };
        ok( $stood && ( $result // '' ) eq 'served',
            'persisted family premise: worker with a helper served' );
        my @left = _watch_dirs($tmp);
        ok( !@left,
            'persisted family: a normal stop leaves no watch '
              . 'directory standing' )
          or diag "left: @left";
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), $helper_pids->($helpers) );
    }

    # Persisted family, token: a saved pid whose start token
    # has moved is a recycled pid holding an innocent process.
    # The double-death cleanup must signal nobody for it.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $tmp  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my $innocent = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 1 while 1' ], {} );
        my ( $stood, $result );
        capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $stood = _wait_entries( $entries, 1, 20 )
                      && $wait_helpers->( $helpers, 1 );
                    select undef, undef, undef, 1;
                    my ($watcher) = _entry_parents($entries);
                    kill 'STOP', $watcher if $watcher && $watcher != $$;
                    my $family = _watch_file( $tmp, 'worker.family' );
                    _write( $family, "$innocent foreign-token\n" )
                      if $family;
                    my ($worker) = _entries($entries);
                    kill 'KILL', $worker if $worker && $worker != $$;
                    return 'served';
                } );
            };
        };
        ok( $stood, 'persisted token premise: wedged family stood' );
        ok( $innocent
              && Developer::Dashboard::GoRoutine::process_running($innocent),
            'persisted token: a recycled pid in the saved family '
              . 'is never signalled' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( $innocent, _entries($entries), $helper_pids->($helpers) );
    }

    # CodeRabbit 12:36, stale shutdown verdict: a watcher
    # TERMed under the live service writes shutdown 0, the
    # monitor restores over it, and the next service stop must
    # never accept that old zero while the replacement's
    # TERM-deaf worker still stands.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my ( $stood, $restored, $result );
        capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $stood = _wait_entries( $entries, 1, 20 )
                      && $wait_helpers->( $helpers, 1 );
                    my ($watcher) = _entry_parents($entries);
                    kill 'TERM', $watcher if $watcher && $watcher != $$;
                    $restored = _wait_entries( $entries, 2, 60 )
                      && $wait_helpers->( $helpers, 2 );
                    return 'served';
                } );
            };
        };
        my @workers = _entries($entries);
        ok( $stood && $restored, 'stale verdict premise: watcher TERMed, menu restored wedged' );
        ok( @workers >= 2
              && !Developer::Dashboard::GoRoutine::process_running( $workers[-1] ),
            'stale verdict: the service stop never returns success '
              . 'on the old watcher zero while the replacement worker stands' )
          or diag "replacement worker $workers[-1] still stands at return";
        is( $result, 'served', 'stale verdict: result stands' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries), $helper_pids->($helpers) );
    }

    # CodeRabbit 12:36, final shutdown family: worker dead
    # and stopping set before the next loop head. Staged
    # deterministically: watcher STOPped with the family
    # censused, worker KILLed, TERM pending, then CONT.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $tmp  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries, $helpers ) = $wedged->($dir);
        my ( $stood, $first_helper, $result );
        capture {
            $result = eval {
                _runner($command)->run_with( sub {
                    $stood = _wait_entries( $entries, 1, 20 )
                      && $wait_helpers->( $helpers, 1 );
                    ($first_helper) = $helper_pids->($helpers);
                    $stood &&= $wait_family->( $tmp, $first_helper );
                    my ($watcher) = _entry_parents($entries);
                    my ($worker)  = _entries($entries);
                    my $table = Developer::Dashboard::GoRoutine::process_table();
                    my ($monitor) = map { $_->{pid} }
                      grep { $_->{ppid} == $$ && $_->{pid} != $watcher }
                      @{ $table->{rows} || [] };
                    kill 'KILL', $monitor if $monitor;
                    kill 'STOP', $watcher if $watcher && $watcher != $$;
                    kill 'KILL', $worker  if $worker  && $worker  != $$;
                    kill 'TERM', $watcher if $watcher && $watcher != $$;
                    kill 'CONT', $watcher if $watcher && $watcher != $$;
                    select undef, undef, undef, 2;
                    return 'served';
                } );
            };
        };
        ok( $stood, 'final family premise: censused wedged family stood' );
        ok( $first_helper && _gone_inside( 5, $first_helper ),
            'final family: a worker dead at the final shutdown '
              . 'still takes its known helper with it' )
          or diag "helper $first_helper still stands";
        is( $result, 'served', 'final family: result stands' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( _entries($entries), _entry_parents($entries), $helper_pids->($helpers) );
    }

}

# Q round at d753ee586, judged. _cap_payload undef is false:
# its sole callers compose a defined hint and a detail defaulted
# to a statement, and length undef would take the under-cap
# return, never the substr Q named. The three below are true.
SKIP: {
    skip 'watch state and projection cells need POSIX paths', 12
      if $^O eq 'MSWin32';
    require Developer::Dashboard::SystemMenu::Runner;

    # A failed state write leaves no temp file. The name is
    # per process and path, so this is not an accumulation
    # over writes, and the lexical handle closes on return
    # whatever Q said - but a tmp file standing in the watch
    # directory makes the stop's rmdir fail, so the directory
    # stands for ever. Print, close and the rename Q missed.
    {
        my $dir = tempdir( CLEANUP => 1 );
        for my $name (qw(close print)) {
            my $path   = File::Spec->catfile( $dir, $name );
            my $report = _state_write_no_room( $path, $name );
            ok( $report =~ /wrote=0/ && !_temp_siblings($path) && !-e $path,
                "state write: a $name failure reports false and "
                  . 'leaves no temp file standing' )
              or diag "child report: $report";
        }
        my $path = File::Spec->catdir( $dir, 'rename' );
        mkdir $path or die "mkdir: $!";
        my $wrote = Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
            $path, "x\n" );
        ok( !$wrote && !-e "$path.tmp-$$",
            'state write: a rename failure reports false and '
              . 'leaves no temp file standing' );
        my $empty_state = File::Spec->catfile( $dir, 'empty-state' );
        _write( $empty_state, '' );
        is( Developer::Dashboard::SystemMenu::Runner::_watch_state_read($empty_state), '',
            'state read: an empty file is a defined empty string' );
        my $space_dir = File::Spec->catdir( $dir, 'directory with spaces' );
        mkdir $space_dir or die "mkdir $space_dir: $!";
        my $space_path = File::Spec->catfile( $space_dir, 'state file' );
        _write( "$space_path.tmp-$$", "staged\n" );
        is( scalar _temp_siblings($space_path), 1,
            'state write: temp-file inspection keeps paths with spaces whole' );
    }

    # A projection that throws is a menu failure in the
    # service, like the dying store: loud, serving, and no
    # watch spawned over a frozen snapshot that can never
    # project. Today the undef items fall through the
    # no-items guard, and a watcher and monitor retry the
    # same malformed config for the service's life.
    {
        my $dir  = tempdir( CLEANUP => 1 );
        my $tmp  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        $runner->{config} = { collectors => [
            { name => 'build', indicator => { macmenu => 'yes', icon => 'B' } },
        ] };
        my ( $dirs_in_callback, $result );
        my ( undef, $stderr ) = capture {
            $result = eval {
                $runner->run_with( sub {
                    $dirs_in_callback = [ _watch_dirs($tmp) ];
                    return 'served';
                } );
            };
        };
        is( $result, 'served',
            'malformed projection: the dashboard serves without the menu' );
        like( $stderr, qr/menu.*boolean|boolean.*menu/is,
            'malformed projection: the loss is loud with its cause' )
          or diag "stderr: $stderr";
        ok( $dirs_in_callback && !@{$dirs_in_callback} && !_entries($entries),
            'malformed projection: no watcher is spawned over a '
              . 'snapshot that can never project' )
          or diag "watch dirs in callback: @{$dirs_in_callback}";
    }

    # State gone before a watcher or monitor first reads it.
    # Not Q's shape: the monitor already holding state ends
    # its orphan before restoring, retry is bounded backoff,
    # and an unhandled decode is loud on stderr. But what it
    # says is a raw JSON::XS usage line naming no menu, and
    # a monitor lost this way leaves restoration absent for
    # the service's life with nothing an operator can act on.
    for my $main (qw(watcher_main monitor_main)) {
        my $dir = tempdir( CLEANUP => 1 );
        my $missing = File::Spec->catfile( $dir, 'state.json' );
        my @inc = map { "-I$_" } grep { !ref && length } @INC;
        my $status;
        my ( undef, $stderr ) = capture {
            $status = system $^X, @inc,
              '-MDeveloper::Dashboard::SystemMenu::Runner',
              '-e', "Developer::Dashboard::SystemMenu::Runner->$main(\$ARGV[0])",
              $missing;
        };
        ok( defined $status,
            "missing state: $main ends, never hangs" );
        ok( $stderr =~ /system menu/i && $stderr !~ /JSON::XS::decode/,
            "missing state: $main names the system menu loss, "
              . 'never a raw decode exception' )
          or diag "stderr: $stderr";
    }
}

# A watcher identity note is part of startup, not best effort.
# If that write fails, the just-spawned watcher is stopped and
# the optional menu remains isolated from serving.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $note = File::Spec->catfile( $dir, 'watcher' );
    my $lookups = 0;
    my $written;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            $lookups++;
            return;
        };
        $written = Developer::Dashboard::SystemMenu::Runner::_note_pid(
            $note, 424242, 'captured-start-token' );
    }
    ok( $written, 'captured watcher identity: the note write succeeds' );
    is( _slurp($note), "424242 captured-start-token\n",
        'captured watcher identity: startup publishes its already captured token' );
    is( $lookups, 0,
        'captured watcher identity: publishing does not make a second fallible lookup' );
}
SKIP: {
    skip 'watcher identity failure needs POSIX processes', 5
      if $^O eq 'MSWin32';
    require Developer::Dashboard::SystemMenu::Runner;
    my $dir = tempdir( CLEANUP => 1 );
    my $tmp = tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} =
      File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{TMPDIR} = $tmp;
    my ( $command, $entries ) = _worker_command( $dir, 'standing' );
    my $writer = \&Developer::Dashboard::SystemMenu::Runner::_watch_state_write;
    my ( $result, $run_error, $dirs_in_callback, $stderr, $watcher_pid, $stop_calls,
        $controlled_watcher_stood );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
            my $pid = fork();
            die "fork controlled watcher: $!" if !defined $pid;
            if ( !$pid ) {
                sleep 300;
                require POSIX;
                POSIX::_exit(0);
            }
            $watcher_pid = $pid;
            return $watcher_pid;
        };
        local *Developer::Dashboard::SystemMenu::Runner::_stop_watcher = sub {
            ++$stop_calls;
            return 0;
        };
        local *Developer::Dashboard::SystemMenu::Runner::_watch_state_write
          = sub {
            return 0 if $_[0] =~ m{/watcher\z};
            return $writer->(@_);
          };
        ( undef, $stderr ) = capture {
            eval {
                $result = _runner($command)->run_with( sub {
                    $dirs_in_callback = [ _watch_dirs($tmp) ];
                    $controlled_watcher_stood = $watcher_pid && kill 0, $watcher_pid;
                    return 'served';
                } );
                1;
            };
            $run_error = $@;
        };
    }
    ok( !defined $result && $run_error =~ /shutdown could not be confirmed/i,
        'watcher note failure: the unconfirmed watcher shutdown reaches the caller' )
      or diag "result=", defined $result ? $result : 'undef', " error=[$run_error]";
    like( $stderr, qr/identity note could not be written/i,
        'watcher note failure: the loss is named loudly' )
      or diag "stderr: $stderr";
    is( $stop_calls, 2,
        'watcher note failure: an unconfirmed first stop is retried after service callback' );
    ok( $controlled_watcher_stood,
        'watcher note failure: the controlled sleeper stands without starting a menu worker' );
    my @left = _watch_dirs($tmp);
    ok( $dirs_in_callback && @{$dirs_in_callback} && @left
          && -e File::Spec->catfile( $left[0], 'state.json' ) && !_entries($entries),
        'watcher note failure: unconfirmed shutdown keeps diagnostic state and leaves no worker' )
      or diag 'watch dirs: ' . join ' ', @left;
    kill 'KILL', $watcher_pid if $watcher_pid && kill 0, $watcher_pid;
    eval { Developer::Dashboard::GoRoutine::wait_process($watcher_pid) } if $watcher_pid;
    kill 'KILL', _entries($entries);
}

SKIP: {
    my $runner = _runner( [ $^X, '-e', 'sleep 300' ] );
    skip 'service identity token requires process tokens', 2
      if $^O eq 'MSWin32' || $runner->_token_mode eq 'none';
    open my $pipe, '-|', '/bin/sh', '-c', '"$0" -e "$1" >/dev/null 2>&1 & echo $!',
      $^X, 'sleep 300' or die "start service identity fixture: $!";
    my $pid = <$pipe>;
    chomp $pid if defined $pid;
    close $pipe or die 'close service identity fixture pipe';
    my $row = Developer::Dashboard::GoRoutine::process_row($pid);
    my $token = $row ? $row->{start_token} : undef;
    ok( $token && Developer::Dashboard::SystemMenu::Runner::_service_alive( $pid, $token ),
        'service identity: the captured pid and token are live together' );
    ok( !Developer::Dashboard::SystemMenu::Runner::_service_alive( $pid, "$token-moved" ),
        'service identity: a recycled live pid is not the captured service' );
    my ( $alive, $lookup_error, $warning );
    {
        no warnings 'redefine';
        local $SIG{__WARN__} = sub { $warning .= join '', @_ };
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            die "process table temporarily unavailable\n";
        };
        $alive = eval {
            Developer::Dashboard::SystemMenu::Runner::_service_alive( $pid, $token );
        };
        $lookup_error = $@;
    }
    ok( !$lookup_error && $alive,
        'service identity lookup failure: a live service remains conservatively alive' )
      or diag "alive=", defined $alive ? $alive : 'undef', " error=[$lookup_error]";
    like( $warning || '', qr/service identity lookup failed/i,
        'service identity lookup failure: the uncertainty is reported visibly' );
    kill 'KILL', $pid if $pid;
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) } if $pid;
}

SKIP: {
    skip 'watched startup identity failure needs POSIX processes', 4
      if $^O eq 'MSWin32';
    my $tmp = tempdir( CLEANUP => 1 );
    local $ENV{TMPDIR} = $tmp;
    my $runner = _runner( [ $^X, '-e', 'sleep 300' ] );
    my ( $result, $run_error, $served );
    my ( $stdout, $stderr, $exit );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            die "service process identity lookup failed\n" if $_[0] == $$;
            return;
        };
        ( $stdout, $stderr, $exit ) = capture {
            $result = eval {
                $runner->run_with( sub { $served = 1; return 'served' } );
            };
            $run_error = $@;
        };
    }
    my @left = _watch_dirs($tmp);
    rmdir $_ for @left;
    is( $result, 'served',
        'watched startup identity lookup failure: the service still returns its result' )
      or diag "run error=[$run_error] stderr=[$stderr]";
    ok( $served && !$run_error,
        'watched startup identity lookup failure: the serving callback runs without a watcher' )
      or diag "served=", $served || 0, " error=[$run_error]";
    like( $stderr, qr/service identity lookup failed/i,
        'watched startup identity lookup failure: the optional menu failure is named' );
    ok( !@left,
        'watched startup identity lookup failure: no private watch directory is leaked' )
      or diag 'watch dirs: ' . join ' ', @left;
}

# CodeRabbit 9 minors at d753ee586, judged at d0710f7c, plus
# the hostile read of Pavel's Q fix. Minor 1 (temp litter) is
# the Q pin already; but his rename runs even when print or
# close failed, so a failed write publishes the wreckage over
# a good file. Gaps descheduling (minor 7) is true in theory:
# the poll is 0.05s and only a multi-second deschedule of the
# test alone merges two stamps; a product timestamp would be
# new surface for a test, named residual, not pinned.
SKIP: {
    skip 'watch state cells need POSIX', 8 if $^O eq 'MSWin32';
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $path = File::Spec->catfile( $dir, 'state' );
        _write( $path, "good\n" );
        my $report = _state_write_no_room( $path, 'close' );
        ok( $report =~ /wrote=0/ && !-l $path && _slurp($path) eq "good\n"
              && !_temp_siblings($path),
            'state write: a failed write never publishes over the good file' )
          or diag "child report: $report";
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        _runner( [ $^X, '-e', '1' ] )->_end_own_orphan(
            File::Spec->catfile( $dir, 'worker' ) );
        ok( !grep( /uninitialized/, @warnings ),
            'missing family: no family file is an empty family, no warning' )
          or diag "@warnings";
    }
    # Absent watcher note (a failed note write leaves exactly
    # this): the stop must never return success while the
    # unnamed watcher lives to relaunch the menu.
    {
        my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $stood, $watcher, $result );
        capture { $result = eval { _runner($command)->run_with( sub {
            $stood = _wait_entries( $entries, 1, 20 );
            ($watcher) = _entry_parents($entries);
            unlink _watch_file( $tmp, 'watcher' );
            return 'served';
        } ) } };
        ok( $stood && $watcher, 'absent note premise: watcher stood, note removed' );
        ok( _all_gone($watcher),
            'absent note: the stop never hides a live watcher behind success' )
          or diag "watcher $watcher still stands";
        is( $result, 'served', 'absent note: result stands' );
        kill 'KILL', grep { $_ && $_ != $$ } ( _entries($entries), _entry_parents($entries) );
    }
    # Items file: restoration SIGKILLs the orphan, so the
    # worker cannot remove its own items file; cleanup must.
    {
        my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = File::Spec->catfile( $dir, 'menu.lock' );
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my $runner = _runner($command);
        my ( $stood, $restored, $items, $result );
        capture { $result = eval { $runner->run_with( sub {
            $stood = _wait_entries( $entries, 1, 20 );
            # Never the runner field: the start verdict wait is
            # seven seconds, so under load the worker enters
            # after it and the service never learns the items
            # file (proof 1325, VM, premise undef). The verdict
            # artefact names it whenever it lands.
            my ($first) = _entries($entries);
            my $until = time + 30;
            while ( time < $until ) {
                my $v = _slurp( _watch_file( $tmp, 'verdict' ) );
                if ( $first && $v =~ /\Astarted\t$first\t([^\n]+)/ ) { $items = $1; last }
                select undef, undef, undef, 0.05;
            }
            my ($watcher) = _entry_parents($entries);
            kill 'KILL', $watcher if $watcher && $watcher != $$;
            $restored = _wait_entries( $entries, 2, 40 );
            return 'served';
        } ) } };
        ok( $stood && $restored && $items, 'items premise: restored, first items named' );
        ok( !-e $items, 'items: orphan cleanup removes the killed worker items file' )
          or diag "items $items still stands";
        is( $result, 'served', 'items: result stands' );
        kill 'KILL', grep { $_ && $_ != $$ } ( _entries($entries), _entry_parents($entries) );
        unlink $items if $items;
    }
}

# Hostile read of c8e4175f. The items cleanup unlinks only
# the file the service learned from the first verdict, so a
# restored worker orphaned by a second restoration still
# leaves its own items file for ever, one per restoration
# after the first. And a missing family file now reads
# empty; the empty file stands here as its guard.
SKIP: {
    skip 'restoration cells need POSIX', 4 if $^O eq 'MSWin32';
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $worker = File::Spec->catfile( $dir, 'worker' );
        _write( $worker, '' );
        _write( $worker . '.family', '' );
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        _runner( [ $^X, '-e', '1' ] )->_end_own_orphan($worker);
        ok( !grep( /uninitialized/, @warnings ),
            'empty family: an empty family file is an empty family, no warning' )
          or diag "@warnings";
    }
    {
        my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = File::Spec->catfile( $dir, 'menu.lock' );
        local $ENV{TMPDIR} = $tmp;
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $stood, $again, $items2, $result );
        capture { $result = eval { _runner($command)->run_with( sub {
            $stood = _wait_entries( $entries, 1, 20 );
            my ($w1) = _entry_parents($entries);
            kill 'KILL', $w1 if $w1 && $w1 != $$;
            $stood &&= _wait_entries( $entries, 2, 40 );
            my $second = ( _entries($entries) )[1];
            my $until = Time::HiRes::time() + 20;
            while ( Time::HiRes::time() < $until ) {
                my $v = _slurp( _watch_file( $tmp, 'verdict' ) );
                if ( $second && $v =~ /\Astarted\t$second\t([^\n]+)/ ) { $items2 = $1; last }
                select undef, undef, undef, 0.1;
            }
            my $w2 = ( _entry_parents($entries) )[1];
            kill 'KILL', $w2 if $w2 && $w2 != $$;
            $again = _wait_entries( $entries, 3, 60 );
            return 'served';
        } ) } };
        ok( $stood && $again && $items2,
            'items twice premise: restored twice, second items named' );
        ok( $items2 && !-e $items2,
            'items twice: a restored worker orphaned again leaves no items file' )
          or diag "items $items2 still stands";
        is( $result, 'served', 'items twice: result stands' );
        kill 'KILL', grep { $_ && $_ != $$ } ( _entries($entries), _entry_parents($entries) );
        unlink $items2 if $items2;
    }
}

# Hostile read of 52fdca3d. The verdict is written once, at
# a watcher's first start; a worker the watcher restarts
# itself gets a new items file no verdict ever names. Kill
# that watcher and restoration unlinks the first worker's
# already-gone items, so the restarted worker's file stands
# for ever - the common production order, worker death
# first. The stop's own verdict line also reads the verdict
# after unlinking it, so it can never close this either.
SKIP: {
    skip 'restoration cells need POSIX', 3 if $^O eq 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{TMPDIR} = $tmp;
    my ( $command, $entries ) = _worker_command( $dir, 'standing' );
    my ( $stood, $again, $same, $result ); my @items2;
    my $plain = sub { opendir my $dh, $tmp or return (); my @f = grep { -f File::Spec->catfile( $tmp, $_ ) } readdir $dh; closedir $dh; return @f };
    # The items tempfile carries no TMPDIR, so it lands in
    # the service's working directory; stand in this run's
    # own, where its files stand alone.
    chdir $tmp or die "chdir $tmp: $!";
    capture { $result = eval { _runner($command)->run_with( sub {
        $stood = _wait_entries( $entries, 1, 20 );
        my ($worker1) = _entries($entries);
        my %before = map { $_ => 1 } $plain->();
        kill 'KILL', $worker1 if $worker1 && $worker1 != $$;
        $stood &&= _wait_entries( $entries, 2, 60 );
        my @parents = _entry_parents($entries);
        $same = @parents >= 2 && $parents[0] == $parents[1];
        # The restarted worker's items are the plain files
        # this run gained with it, by difference, never by
        # counting what else the run stands there.
        @items2 = map { File::Spec->catfile( $tmp, $_ ) }
          grep { !$before{$_} } $plain->();
        kill 'KILL', $parents[1] if $parents[1] && $parents[1] != $$;
        $again = _wait_entries( $entries, 3, 60 );
        return 'served';
    } ) } };
    ok( $stood && $same && $again && @items2,
        'items restarted premise: watcher restarted its worker, then died and was restored' );
    my @left = grep { -e $_ } @items2;
    ok( @items2 && !@left,
        'items restarted: a restarted worker orphaned by its watcher leaves no items file' )
      or diag "items @left still stand";
    is( $result, 'served', 'items restarted: result stands' );
    kill 'KILL', grep { $_ && $_ != $$ } ( _entries($entries), _entry_parents($entries) );
    unlink @items2;
    chdir $home or die "chdir $home: $!";
}

# Hostile read of d04368d3. Items are noted at spawn, but
# _end_own_orphan unlinks them only when the worker is already
# dead (twice, in that one branch). A living orphan ended at
# the stop - monitor and watcher both dead, restarted worker
# standing - keeps its items file for ever; restoration masks
# it only because the verdict is rewritten on restart.
SKIP: {
    skip 'orphan cells need POSIX', 3 if $^O eq 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{TMPDIR} = $tmp;
    my ( $command, $entries ) = _worker_command( $dir, 'standing' );
    my ( $stood, $same, $dead, $result ); my @items2;
    my %pre = map { $_->{pid} => 1 } grep { $_->{ppid} == $$ }
      @{ Developer::Dashboard::GoRoutine::process_table()->{rows} || [] };
    my $plain = sub { opendir my $dh, $tmp or return (); my @f = grep { -f File::Spec->catfile( $tmp, $_ ) } readdir $dh; closedir $dh; return @f };
    chdir $tmp or die "chdir $tmp: $!";
    capture { $result = eval { _runner($command)->run_with( sub {
        $stood = _wait_entries( $entries, 1, 20 );
        my ($worker1) = _entries($entries);
        my %before = map { $_ => 1 } $plain->();
        kill 'KILL', $worker1 if $worker1 && $worker1 != $$;
        $stood &&= _wait_entries( $entries, 2, 60 );
        my @parents = _entry_parents($entries);
        $same = @parents >= 2 && $parents[0] == $parents[1];
        @items2 = map { File::Spec->catfile( $tmp, $_ ) }
          grep { !$before{$_} } $plain->();
        my $table = Developer::Dashboard::GoRoutine::process_table();
        my ($monitor) = map { $_->{pid} }
          grep { $_->{ppid} == $$ && $_->{pid} != $parents[1] && !$pre{ $_->{pid} } }
          @{ $table->{rows} || [] };
        kill 'KILL', $monitor if $monitor && $monitor != $$;
        $dead = $monitor && _gone_inside( 10, $monitor );
        _write( _watch_file( $tmp, 'shutdown' ), "0\n" );
        kill 'KILL', $parents[1] if $parents[1] && $parents[1] != $$;
        $dead &&= _gone_inside( 10, $parents[1] );
        return 'served';
    } ) } };
    ok( $stood && $same && $dead && @items2,
        'items stop premise: restarted worker living, monitor and watcher dead at the stop' );
    my @left = grep { -e $_ } @items2;
    ok( @items2 && !@left,
        'items stop: a living orphan ended at the stop leaves no items file' )
      or diag "items @left still stand";
    is( $result, 'served', 'items stop: result stands' );
    kill 'KILL', grep { $_ && $_ != $$ } ( _entries($entries), _entry_parents($entries) );
    unlink @items2;
    chdir $home or die "chdir $home: $!";
}

# Q fresh at 15efaa04. (1) Empty token: _note_pid writes a bare
# pid when the token read fails and _noted_pid trusts it with no
# identity, so a recycled pid takes TERM then KILL. On a token
# platform an empty token must name nobody. (2) UTF-8 fixup on
# non-UTF-8 bytes eats kept bytes. (3) Verdict read after unlink
# is dead code only: items close by note and items_file, pinned
# above. (4) Literal newline is the same string, cosmetic.
# (5) Spawn failure rmdir stands, cell above green. False.
{
    my $capped = Developer::Dashboard::SystemMenu::_cap_payload( "\xE9\xA9" x 1000, 500 );
    is( length $capped, 500,
        'non-UTF-8 cap: kept bytes are never eaten by UTF-8 fixup' );
    like( $capped, qr/elided: 2000 bytes/, 'non-UTF-8 cap: marker true' );
}
{
    my $total  = 1200;
    my $marker = "\n... elided: $total bytes captured, showing head and tail ...\n";
    my $keep   = 500 - length $marker;
    my $head   = int( $keep / 2 );
    my $tail_start = $total - ( $keep - $head );
    my $sequence = "\xE4\xB8\xAD";
    my $raw = ( 'a' x ( $head - 1 ) ) . $sequence;
    $raw .= 'b' x ( $tail_start - 1 - length $raw );
    $raw .= $sequence;
    $raw .= 'c' x ( $total - 1 - length $raw );
    $raw .= "\xFF";
    my $capped = Developer::Dashboard::SystemMenu::_cap_payload( $raw, 500 );
    my ( $kept_head, $kept_tail ) = split /\Q$marker\E/, $capped, 2;
    cmp_ok( length($capped), '<=', 500,
        'mixed invalid UTF-8: marker and retained bytes stay within cap' );
    is( length($kept_head), $head - 1,
        'mixed invalid UTF-8: a valid sequence crossing the head cut is dropped whole' );
    is( substr( $kept_tail, 0, 1 ), 'c',
        'mixed invalid UTF-8: a valid sequence crossing the tail cut is skipped whole' );
}
SKIP: {
    skip 'watcher cells need POSIX', 3 if $^O eq 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
    local $ENV{TMPDIR} = $tmp;
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my ( $command, $entries ) = _worker_command( $dir, 'standing' );
    my ( $watcher, $staged, $stopped );
    my %pre = map { $_->{pid} => 1 } grep { $_->{ppid} == $$ }
      @{ Developer::Dashboard::GoRoutine::process_table()->{rows} || [] };
    my $result = eval { _runner($command)->run_with( sub {
        _wait_entries( $entries, 1, 20 );
        ($watcher) = _entry_parents($entries);
        my ($monitor) = map { $_->{pid} }
          grep { $_->{ppid} == $$ && $_->{pid} != $watcher && !$pre{ $_->{pid} } }
          @{ Developer::Dashboard::GoRoutine::process_table()->{rows} || [] };
        kill 'KILL', $monitor if $monitor;
        my $dead = $monitor && _gone_inside( 10, $monitor );
        kill 'STOP', $watcher if $watcher && $watcher != $$;
        my $note = _watch_file( $tmp, 'watcher' );
        # Signal-recording stranger, not state inference
        # (proof 1325, macOS state=R): a stopped process state
        # letter cannot say who signalled it. Pending TERM
        # delivers on CONT and records; KILL leaves it dead.
        my $sigfile = File::Spec->catfile( $dir, 'stranger-signals' );
        my $ready = File::Spec->catfile( $dir, 'stranger-ready' );
        if ( open my $pipe, '-|', '/bin/sh', '-c',
            '"$0" -e \'$SIG{TERM}=sub{open my $h,q{>>},$ARGV[0];print {$h} qq{TERM\n};close $h};open my $r,q{>},$ARGV[1];print {$r} qq{1\n};close $r;sleep 300\' "$1" "$2" >/dev/null 2>&1 & echo $!',
            $^X, $sigfile, $ready ) {
            $watcher = <$pipe>; chomp $watcher; close $pipe;
            my $until = time + 30;
            select undef, undef, undef, 0.05 while !-e $ready && time < $until;
            kill 'STOP', $watcher if $watcher && $watcher != $$;
            $until = time + 30;
            select undef, undef, undef, 0.05
              while $watcher && time < $until
              && ( ( eval { Developer::Dashboard::GoRoutine::process_row($watcher) } || {} )->{state} || '' ) !~ /\AT/;
            $stopped = $watcher
              && ( ( eval { Developer::Dashboard::GoRoutine::process_row($watcher) } || {} )->{state} || '' ) =~ /\AT/ ? 1 : 0;
        }
        _write( _watch_file( $tmp, 'shutdown' ), "0\n" );
        if ( $watcher && $note && open my $fh, '>', $note ) {
            print {$fh} "$watcher \n"; close $fh; $staged = $dead && $stopped ? 1 : 0;
        }
        return 'served';
    } ) };
    ok( $staged, 'empty token premise: stranger noted bare, monitor dead' );
    my $srow = $watcher
      ? eval { Developer::Dashboard::GoRoutine::process_row($watcher) } : undef;
    my $state_after = $srow ? ( $srow->{state} // 'undef' ) : 'norow';
    kill 'CONT', $watcher if $watcher && $watcher != $$;
    select undef, undef, undef, 0.5;
    my $signals = _slurp( File::Spec->catfile( $dir, 'stranger-signals' ) );
    ok( $watcher && Developer::Dashboard::GoRoutine::process_running($watcher)
          && $signals eq '',
        'empty token: a bare pid is never signalled on a token platform' )
      or diag 'stranger=', $watcher // 'undef',
        ' state=', $state_after, ' signals=[', $signals, ']';
    is( $result, 'served', 'empty token: result stands, bounded' );
    # The STOPped stranger dies here, and every detached sleeper
    # in this file is redirected: left standing on prove's stdout
    # it prevents EOF for ever, so the fail-safe killed a finished
    # file as stuck (proof 1317, every leg, test 356 then silence).
    kill 'CONT', $watcher if $watcher && $watcher != $$;
    kill 'KILL', grep { $_ && $_ != $$ }
      ( $watcher, _entries($entries), _entry_parents($entries) );
}


# CodeRabbit majors at 15efaa042 (18 Dec 2026 18:02Z).
# (1) Fallback pid: the absent-note stop trusts the service's
# remembered pid bare. A reaped watcher's pid can recycle to
# a stranger, who then takes TERM and, stopped, KILL. The
# absent-note cell above demands the real watcher still ends,
# so the fix must retain its identity, not drop the fallback;
# here a remembered pid with no proven identity, naming a
# stranger who is neither this service's child nor a watcher,
# must name nobody. (2) Stale verdict race: the replacement
# unlinks the old shutdown zero in its own startup, after the
# monitor has already published it and a whole Perl module
# load stands between. A stop in that window accepts the
# original watcher's zero and leaves the replacement standing
# behind success, its stopping file deleted under it. Staged
# for real: watcher TERMed, the replacement caught and
# STOPped from the note the monitor publishes, before any new
# worker entry. Monitor-side invalidation, generation, or a
# stop that never accepts a verdict while its watcher lives
# all pass; the premise never asks for the bug.
SKIP: {
    skip 'watcher cells need POSIX', 5 if $^O eq 'MSWin32';
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $innocent;
        if ( open my $pipe, '-|', '/bin/sh', '-c',
            '"$0" -e "sleep 300" >/dev/null 2>&1 & echo $!', $^X )
        {
            $innocent = <$pipe>; chomp $innocent; close $pipe;
        }
        kill 'STOP', $innocent if $innocent && $innocent != $$;
        my $row;
        my $until = Time::HiRes::time() + 3;
        while ( $innocent && Time::HiRes::time() < $until ) {
            $row = eval { Developer::Dashboard::GoRoutine::process_row($innocent) };
            last if $row && ( $row->{state} || '' ) =~ /\AT/
              && ( $row->{ppid} || 0 ) != $$;
            select undef, undef, undef, 0.02;
        }
        my $staged = $row && ( $row->{state} || '' ) =~ /\AT/
          && ( $row->{ppid} || 0 ) != $$;
        my $watch = { dir => $dir, pid => $innocent, monitor => undef,
            map { $_ => File::Spec->catfile( $dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $watch->{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
        my $stopped = $staged
          ? eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($watch) } : undef;
        ok( $staged, 'fallback identity premise: stopped stranger, no note' )
          or diag "stranger $innocent did not expose a stopped non-child row: "
            . ( $row ? 'state=' . ( $row->{state} // 'undef' )
                . ' ppid=' . ( $row->{ppid} // 'undef' ) : 'row unavailable' );
        kill 'CONT', $innocent if $innocent;
        select undef, undef, undef, 0.5;
        ok( $innocent
              && Developer::Dashboard::GoRoutine::process_running($innocent)
              && ( ( eval { Developer::Dashboard::GoRoutine::process_row($innocent) }
                    || {} )->{state} || '' ) !~ /\AZ/,
            'fallback identity: an unproven remembered pid takes no TERM or KILL' )
          or diag "stranger $innocent was signalled, stop returned "
            . ( $stopped // 'undef' );
        kill 'KILL', $innocent if $innocent && $innocent != $$;
    }
    {
        my $dir = tempdir( CLEANUP => 1 ); my $tmp = tempdir( CLEANUP => 1 );
        local $ENV{TMPDIR} = $tmp;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK}
          = File::Spec->catfile( $dir, 'menu.lock' );
        my ( $command, $entries ) = _worker_command( $dir, 'standing' );
        my ( $caught, $replacement, $result );
        capture { $result = eval { _runner($command)->run_with( sub {
            _wait_entries( $entries, 1, 20 );
            my $note = _watch_file( $tmp, 'watcher' );
            for my $attempt ( 1 .. 3 ) {
                my ($watcher) = _slurp($note) =~ /\A([0-9]+)/;
                last if !$watcher;
                my $before = scalar _entries($entries);
                kill 'TERM', $watcher if $watcher != $$;
                my $until = Time::HiRes::time() + 40;
                my $new;
                while ( Time::HiRes::time() < $until ) {
                    ($new) = _slurp($note) =~ /\A([0-9]+)/;
                    last if $new && $new != $watcher;
                    select undef, undef, undef, 0.002;
                }
                last if !$new || $new == $watcher;
                kill 'STOP', $new if $new != $$;
                select undef, undef, undef, 0.2;
                my $state = ( ( eval {
                    Developer::Dashboard::GoRoutine::process_row($new) } || {} )
                    ->{state} || '' );
                if ( $state =~ /\AT/ && _entries($entries) == $before ) {
                    my $shutdown = _watch_file( $tmp, 'shutdown' );
                    if ( $shutdown && open my $sf, '>', $shutdown ) {
                        print {$sf} "0\n"; close $sf;
                    }
                    ( $caught, $replacement ) = ( 1, $new )
                      if _slurp($shutdown) eq "0\n";
                    last;
                }
                kill 'CONT', $new if $new != $$;
                _wait_entries( $entries, $before + 1, 40 );
            }
            return 'served';
        } ) } };
        ok( $caught,
            'stale race premise: replacement stopped before any new worker' );
        ok( $replacement && _all_gone($replacement),
            'stale race: the stop never leaves the replacement standing '
              . 'behind the original watcher zero' )
          or diag "replacement $replacement still stands at return";
        is( $result, 'served', 'stale race: result stands' );
        kill 'KILL', grep { $_ && $_ != $$ }
          ( $replacement, _entries($entries), _entry_parents($entries) );
    }
}

# Q 3 and CodeRabbit 2 Major 4 Minor 3 more at b454a7740.
# True and pinned: stale noted pid (row absent), unreadable
# identity blocking the verified fallback behind success, KILL
# without identity recheck, shutdown 2 discarded when the
# watcher exits between checks. Test-side fixed above: helper
# count in list context, TERM detection by CONT, known stale
# zero staged. False: state-write temp leak (fresh dir, failed
# write unlinks its tmp and never renames, so no state file
# stands); items leak (dead line, items close by note and
# items_file, pinned above); mixed invalid UTF-8 boundary (an
# invalid payload has no sequences to preserve and byte
# exactness is the ruled pin above); root rename on membership
# change (every lookup derives the same name, consumer
# respawns; standing membership derives identically).
SKIP: {
    skip 'watcher cells need POSIX', 16 if $^O eq 'MSWin32';
    my $sleeper = sub {
        my ($code) = @_;
        open my $pipe, '-|', '/bin/sh', '-c', '"$0" -e "$1" >/dev/null 2>&1 & echo $!',
          $^X, $code or return undef;
        my $pid = <$pipe>; chomp $pid; close $pipe; return $pid;
    };
    my $watch_of = sub {
        my ($dir) = @_;
        my $w = { dir => $dir, monitor => undef,
            map { $_ => File::Spec->catfile( $dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
        return $w;
    };
    my $put = sub { open my $fh, '>', $_[0] or die $!; print {$fh} $_[1]; close $fh };
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $dead = $sleeper->('sleep 300');
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        my $note = File::Spec->catfile( $dir, 'watcher' );
        $put->( $note, "$dead sometoken\n" );
        ok( $gone
              && !defined Developer::Dashboard::SystemMenu::Runner::_noted_pid($note),
            'stale pid: a token note with no process row names nobody' )
          or diag "dead=$dead truly_gone=$gone";
    }
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('sleep 300');
        kill 'STOP', $pid; select undef, undef, undef, 0.3;
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        my $w = $watch_of->($dir);
        $w->{pid} = $pid; $w->{pid_token} = $row->{start_token};
        $put->( $w->{watcher}, "$pid \n" );
        my $stopped = eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
        ok( $row && $row->{start_token},
            'unreadable premise: verified fallback identity captured' );
        ok( _all_gone($pid) || !$stopped,
            'unreadable identity: never success with the watcher standing' )
          or diag "stop returned $stopped, watcher $pid stands";
        kill 'KILL', $pid;
    }
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('sleep 300');
        kill 'STOP', $pid; select undef, undef, undef, 0.3;
        my $w = $watch_of->($dir);
        $put->( $w->{watcher}, "$pid oldtoken\n" );
        my $real = \&Developer::Dashboard::GoRoutine::process_row;
        my $calls = 0;
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            return { start_token => 'oldtoken', state => 'S', ppid => 1 }
              if ++$calls == 1;
            return $real->(@_);
        };
        eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
        kill 'CONT', $pid; select undef, undef, undef, 0.3;
        ok( Developer::Dashboard::GoRoutine::process_running($pid),
            'KILL recheck: identity moved after TERM, stranger never KILLed' );
        kill 'KILL', $pid;
    }
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('$SIG{TERM}="IGNORE"; sleep 300');
        select undef, undef, undef, 0.3;
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        my $w = $watch_of->($dir);
        $put->( $w->{watcher}, "$pid $row->{start_token}\n" );
        $put->( $w->{shutdown}, "2\n" );
        my $items = File::Spec->catfile( $dir, 'native-items' );
        $put->( $items, "worker-owned items\n" );
        my $runner = _runner( [ $^X, '-e', '1' ] );
        $runner->{items_file} = $items;
        my $calls = 0;
        no warnings qw(redefine once);
        local *Developer::Dashboard::SystemMenu::Runner::process_running =
          sub { return ++$calls <= 1 ? 1 : 0 };
        my $stopped = eval { $runner->_stop_watcher($w) };
        ok( $row && $row->{start_token}, 'discarded failure premise: verdict 2 standing' );
        is( $stopped, 0,
            'shutdown failure: a 2 is never replaced with success on exit' );
        ok( -e $w->{shutdown} && -e $items,
            'shutdown failure: verdict and items remain for diagnosis or retry' );
        kill 'KILL', $pid;
    }
    # A watcher that is gone without a valid zero shutdown verdict
    # must not let stop delete worker-owned items or clear its record.
    # Exercise nonzero, malformed and missing verdicts through the
    # same dead-watcher path.
    for my $verdict_case ( [ nonzero => "2\n" ], [ malformed => "bad\n" ], [ missing => undef ] ) {
        my ( $label, $final_verdict ) = @$verdict_case;
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('$SIG{TERM}="IGNORE"; sleep 300');
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        my $w = $watch_of->($dir);
        $put->( $w->{watcher}, "$pid $row->{start_token}\n" );
        $put->( $w->{worker}, "987654321 worker-token\n" );
        $put->( $w->{worker} . '.items', "worker-owned items\n" );
        $put->( $w->{shutdown}, $final_verdict ) if defined $final_verdict;
        my $runner = _runner( [ $^X, '-e', '1' ] );
        my $record_removals = 0;
        no warnings qw(redefine once);
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { 0 };
        local *Developer::Dashboard::SystemMenu::Runner::_end_own_orphan = sub { 1 };
        local *Developer::Dashboard::SystemMenu::Runner::_take_arbiter_bounded = sub {
            open my $fh, '>', File::Spec->devnull or die $!;
            return $fh;
        };
        local *Developer::Dashboard::SystemMenu::Runner::_instance_lock_path = sub { "$dir/instance" };
        local *Developer::Dashboard::SystemMenu::Runner::_read_instance_record = sub {
            return ( 987654321, 'worker-token', 0 );
        };
        local *Developer::Dashboard::SystemMenu::Runner::_remove_instance_record = sub {
            $record_removals++;
            return 1;
        };
        my $stopped = eval { $runner->_stop_watcher($w) };
        is( $stopped, 0, "$label shutdown verdict is not reported as success" );
        ok( -e $w->{worker} . '.items', "$label shutdown retains worker-owned items" );
        is( $record_removals, 0, "$label shutdown leaves the instance record for retry" );
        kill 'KILL', $pid;
    }
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $worker = $sleeper->('sleep 300');
        my $worker_row = Developer::Dashboard::GoRoutine::process_row($worker);
        my $watcher = $sleeper->('sleep 300');
        my $watcher_row = Developer::Dashboard::GoRoutine::process_row($watcher);
        my $w = $watch_of->($dir);
        $w->{pid} = $watcher;
        $w->{pid_token} = $watcher_row->{start_token};
        $put->( $w->{watcher}, "$watcher $watcher_row->{start_token}\n" );
        $put->( $w->{worker}, "$worker $worker_row->{start_token}\n" );
        $put->( $w->{worker} . '.items', "worker-owned items\n" );
        kill 'KILL', $watcher;
        ok( _not_running_inside( 10, $watcher ),
            'missing shutdown premise: the noted watcher is dead' );
        my $runner = _runner( [ $^X, '-e', '1' ] );
        my $record_removals = 0;
        no warnings qw(redefine once);
        local *Developer::Dashboard::SystemMenu::Runner::_take_arbiter_bounded = sub {
            open my $fh, '>', File::Spec->devnull or die $!;
            return $fh;
        };
        local *Developer::Dashboard::SystemMenu::Runner::_instance_lock_path = sub { "$dir/instance" };
        local *Developer::Dashboard::SystemMenu::Runner::_read_instance_record = sub {
            return ( $worker, $worker_row->{start_token}, 0 );
        };
        local *Developer::Dashboard::SystemMenu::Runner::_remove_instance_record = sub {
            $record_removals++;
            return 1;
        };
        is( eval { $runner->_stop_watcher($w) }, 0,
            'missing shutdown: cleanup does not claim a confirmed watcher stop' );
        ok( _not_running_inside( 10, $worker ),
            'missing shutdown: identity-checked orphan worker is still ended' );
        ok( -e $w->{worker} . '.items',
            'missing shutdown: worker-owned items remain for diagnosis' );
        is( $record_removals, 0,
            'missing shutdown: instance record remains for diagnosis or retry' );
    }
    {
        my $dir = tempdir( CLEANUP => 1 );
        my $worker = $sleeper->('sleep 300');
        my $items = File::Spec->catfile( $dir, 'worker.items' );
        my $w = $watch_of->($dir);
        $put->( $w->{worker}, "$worker \n" );
        $put->( $items, "worker-owned items\n" );
        $put->( $w->{shutdown}, "0\n" );
        my $runner = _runner( [ $^X, '-e', '1' ] );
        my $record_removals = 0;
        no warnings qw(redefine once);
        local *Developer::Dashboard::SystemMenu::Runner::_take_arbiter_bounded = sub {
            open my $fh, '>', File::Spec->devnull or die $!;
            return $fh;
        };
        local *Developer::Dashboard::SystemMenu::Runner::_instance_lock_path = sub { "$dir/instance" };
        local *Developer::Dashboard::SystemMenu::Runner::_read_instance_record = sub {
            return ( $worker, 'worker-token', 0 );
        };
        local *Developer::Dashboard::SystemMenu::Runner::_remove_instance_record = sub {
            $record_removals++;
            return 1;
        };
        ok( kill( 0, $worker ), 'bare worker note premise: worker remains live' );
        is( $runner->_stop_watcher($w), 0,
            'bare worker note: a live worker without identity never reports clean shutdown' );
        ok( -e $items, 'bare worker note: items remain while worker identity is unproven' );
        is( $record_removals, 0,
            'bare worker note: instance record remains while worker identity is unproven' );
        kill 'KILL', $worker;
        eval { Developer::Dashboard::GoRoutine::wait_process($worker) };
    }
}

# Sana NOT PASS, narrow: every KILL seat in the Runner, not
# only the stop T-state seat pinned above. Census at
# 4f896082f: family members in the shutdown retry, the closed
# family, the dead-orphan saved family and the watcher's
# death and final roads are identity-judged 'stands'
# immediately before their KILL, with no wait between, so
# those seats are checked. Unrechecked, pinned here: the
# monitor (bare pid, no token ever captured, and Starman can
# reap it in the service), the orphan worker and its saved
# family (judged before the family close and the 3 second
# TERM wait, KILLed after it), the stop timeout KILL (40
# seconds after the note), and the shutdown worker itself,
# main and retry (menu_pid carries no token; a child collected
# by any other road leaves a bare pid). A real recycle cannot
# be staged on demand, so moved identity is sequenced through
# the row lookup, as above, and bare seats are handed a
# stranger who is nobody's child here. The shutdown seats are
# the t/1144 root: 521's teardown family is proven, its worker
# pid never was.
SKIP: {
    skip 'KILL seat cells need POSIX', 12 if $^O eq 'MSWin32';
    my $sleeper = sub {
        my ($code) = @_;
        open my $pipe, '-|', '/bin/sh', '-c', '"$0" -e "$1" >/dev/null 2>&1 & echo $!',
          $^X, $code or return undef;
        my $pid = <$pipe>; chomp $pid; close $pipe; return $pid;
    };
    my $watch_of = sub {
        my ($dir) = @_;
        my $w = { dir => $dir, monitor => undef,
            map { $_ => File::Spec->catfile( $dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
        return $w;
    };
    my $alive = sub { my ($p) = @_;
        for ( 1 .. 30 ) {
            return 0 if !kill 0, $p;
            my $r = eval { Developer::Dashboard::GoRoutine::process_row($p) };
            return 0 if $r && ( $r->{state} || '' ) =~ /\AZ/;
            select undef, undef, undef, 0.1;
        }
        return 1 };
    my $put = sub { open my $fh, '>', $_[0] or die $!; print {$fh} $_[1]; close $fh };
    my $moved_row = sub {
        my ( $pid, $token ) = @_;
        my $real = \&Developer::Dashboard::GoRoutine::process_row;
        my $seen = 0;
        return sub {
            my ($p) = @_;
            if ( $p && $p == $pid && !$seen++ ) {
                my $r = $real->($p) || {};
                return { %{$r}, start_token => $token };
            }
            return $real->(@_);
        };
    };
    {    # monitor: bare pid
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('sleep 300');
        kill 'STOP', $pid; select undef, undef, undef, 0.3;
        my $w = $watch_of->($dir); $w->{monitor} = $pid;
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_stop_watcher($w); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $alive->($pid),
            'KILL seats: an unproven monitor pid is never KILLed' );
        kill 'KILL', $pid;
    }
    {    # orphan worker: identity moves before the KILL
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('$SIG{TERM}="IGNORE"; sleep 300');
        select undef, undef, undef, 0.3;
        my $file = File::Spec->catfile( $dir, 'worker' );
        $put->( $file, "$pid oldtoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          $moved_row->( $pid, 'oldtoken' );
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_end_own_orphan($file); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        kill 'CONT', $pid; select undef, undef, undef, 0.3;
        ok( $alive->($pid),
            'KILL seats: orphan worker identity moved, never KILLed' );
        kill 'KILL', $pid;
    }
    {    # orphan saved family: judged before the 3s wait
        my $dir = tempdir( CLEANUP => 1 );
        my $worker = $sleeper->('$SIG{TERM}="IGNORE"; sleep 300');
        my $saved  = $sleeper->('sleep 300');
        select undef, undef, undef, 0.3;
        my $row = Developer::Dashboard::GoRoutine::process_row($worker);
        my $file = File::Spec->catfile( $dir, 'worker' );
        $put->( $file, "$worker $row->{start_token}\n" );
        $put->( $file . '.family', "$saved oldtoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          $moved_row->( $saved, 'oldtoken' );
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_end_own_orphan($file); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $alive->($saved),
            'KILL seats: saved family identity moved in the wait, never KILLed' );
        kill 'KILL', $worker, $saved;
    }
    {    # shutdown worker, main road: bare menu_pid
        my $pid = $sleeper->('$SIG{TERM}="IGNORE"; sleep 300');
        select undef, undef, undef, 0.3;
        my $r = _runner( [ $^X, '-e', '1' ] ); $r->{menu_pid} = $pid;
        my $cell_ok = eval { $r->_shutdown_worker; 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        kill 'CONT', $pid; select undef, undef, undef, 0.3;
        ok( $alive->($pid),
            'KILL seats: an unproven worker pid is never KILLed at shutdown' );
        kill 'KILL', $pid;
    }
    {    # shutdown retry: bare uncollected pid
        my $pid = $sleeper->('sleep 300');
        select undef, undef, undef, 0.3;
        my $r = _runner( [ $^X, '-e', '1' ] ); $r->{menu_pid} = $pid;
        $r->{_closed_teardown} = { pid => $pid, family => [], collected => 0 };
        my $cell_ok = eval { $r->_shutdown_worker; 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $alive->($pid),
            'KILL seats: an unproven worker pid is never KILLed on retry' );
        kill 'KILL', $pid;
    }
    {    # stop timeout: 40 seconds after the note
        my $dir = tempdir( CLEANUP => 1 );
        my $pid = $sleeper->('$SIG{TERM}="IGNORE"; sleep 300');
        select undef, undef, undef, 0.3;
        my $w = $watch_of->($dir);
        $put->( $w->{watcher}, "$pid oldtoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          $moved_row->( $pid, 'oldtoken' );
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_stop_watcher($w); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $alive->($pid),
            'KILL seats: timeout KILL rechecks identity, stranger stands' );
        kill 'KILL', $pid;
    }
}

# Sana FAULTS: TERM is harm too. The KILL seats above left
# every TERM (and STOP) seat free to signal a stranger: the
# bare monitor, the bare shutdown worker, the orphan whose
# identity moved after the note (STOPped by the family close
# before its TERM), and the watcher stop TERM with no recheck
# between note and signal. Strangers record every trappable
# signal, so a TERM that does not kill still reds. Unreadable
# is not dead and not proven: a row lookup that dies or
# returns nothing currently trusts the noted pid. Crash: the
# stop over a dying row lookup and empty state files must
# return bounded, never die, and signal nobody.
SKIP: {
    skip 'TERM seat cells need POSIX', 12 if $^O eq 'MSWin32';
    my $recorder = sub {
        my ($dir) = @_;
        my $sig = File::Spec->catfile( $dir, 'signals' );
        my $ready = File::Spec->catfile( $dir, 'ready' );
        my $code = q{my ($s,$r)=@ARGV; for my $n (qw(TERM INT HUP USR1)) { $SIG{$n}=sub { open my $h,">>",$s; print $h "$n\n"; close $h } } open my $h,">",$r; close $h; sleep 300};
        open my $pipe, '-|', '/bin/sh', '-c', '"$0" -e "$1" "$2" "$3" >/dev/null 2>&1 & echo $!',
          $^X, $code, $sig, $ready or return;
        my $pid = <$pipe>; chomp $pid; close $pipe;
        my $until = time + 10;
        select undef, undef, undef, 0.05 while !-e $ready && time < $until;
        return ( $pid, $sig );
    };
    my $watch_of = sub {
        my ($dir) = @_;
        my $w = { dir => $dir, monitor => undef,
            map { $_ => File::Spec->catfile( $dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
        return $w;
    };
    my $put = sub { open my $fh, '>', $_[0] or die $!; print {$fh} $_[1]; close $fh };
    my $signals = sub { my ($f) = @_; open my $h, '<', $f or return ''; local $/; return <$h> // '' };
    my $moved_row = sub {
        my ( $pid, $token ) = @_;
        my $real = \&Developer::Dashboard::GoRoutine::process_row;
        my $seen = 0;
        return sub {
            my ($p) = @_;
            if ( $p && $p == $pid && !$seen++ ) {
                my $r = $real->($p) || {};
                return { %{$r}, start_token => $token };
            }
            return $real->(@_);
        };
    };
    {    # monitor TERM: bare pid
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $w = $watch_of->($dir); $w->{monitor} = $pid;
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_stop_watcher($w); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        select undef, undef, undef, 0.3;
        is( $signals->($sig), '',
            'TERM seats: an unproven monitor pid takes no signal' );
        kill 'KILL', $pid;
    }
    {    # shutdown worker TERM: bare menu_pid
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $r = _runner( [ $^X, '-e', '1' ] ); $r->{menu_pid} = $pid;
        my $cell_ok = eval { $r->_shutdown_worker; 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        kill 'CONT', $pid; select undef, undef, undef, 0.3;
        is( $signals->($sig), '',
            'TERM seats: an unproven worker pid takes no TERM at shutdown' );
        kill 'KILL', $pid;
    }
    {    # orphan: identity moved after note, STOP and TERM
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $file = File::Spec->catfile( $dir, 'worker' );
        $put->( $file, "$pid oldtoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          $moved_row->( $pid, 'oldtoken' );
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_end_own_orphan($file); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        kill 'CONT', $pid; select undef, undef, undef, 0.3;
        ok( kill(0, $pid) && $signals->($sig) eq '',
            'TERM seats: orphan identity moved, stranger alive and unsignalled' );
        kill 'KILL', $pid;
    }
    {    # watcher stop TERM: recheck between note and signal
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $w = $watch_of->($dir);
        $put->( $w->{watcher}, "$pid oldtoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          $moved_row->( $pid, 'oldtoken' );
        my $r = _runner( [ $^X, '-e', '1' ] );
        # Bounded in a child of the clock: today the stop may
        # spend its 40 seconds; that is the product bound.
        my $cell_ok = eval { $r->_stop_watcher($w); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        kill 'CONT', $pid; select undef, undef, undef, 0.3;
        is( $signals->($sig), '',
            'TERM seats: watcher identity moved, stop sends no TERM' );
        kill 'KILL', $pid;
    }
    {    # unreadable: row lookup dies
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $file = File::Spec->catfile( $dir, 'watcher' );
        $put->( $file, "$pid sometoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          sub { die "table unreadable\n" };
        my $noted = Developer::Dashboard::SystemMenu::Runner::_noted_pid($file);
        ok( !$noted, 'unreadable: a dying row lookup names nobody' );
        kill 'KILL', $pid;
    }
    {    # unreadable: no row, and row without token
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $file = File::Spec->catfile( $dir, 'watcher' );
        $put->( $file, "$pid sometoken\n" );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub { undef };
        ok( !Developer::Dashboard::SystemMenu::Runner::_noted_pid($file),
            'unreadable: an absent row names nobody, never the bare pid' );
        kill 'KILL', $pid;
    }
    {    # crash: dying lookup plus empty files, bounded stop
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $recorder->($dir);
        my $w = $watch_of->($dir);
        $put->( $w->{watcher}, "$pid sometoken\n" );
        $put->( $_, '' ) for $w->{worker}, $w->{verdict}, $w->{shutdown},
          $w->{worker} . '.family', $w->{worker} . '.items';
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          sub { die "table unreadable\n" };
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $started = time;
        my $ok = eval { $r->_stop_watcher($w); 1 };
        my $err = $@;
        ok( $ok && time - $started < 50,
            'crash: stop over a dying lookup returns bounded, never dies' )
          or diag "err=$err elapsed=", time - $started;
        select undef, undef, undef, 0.3;
        ok( $signals->($sig) eq '' && kill( 0, $pid ),
            'crash: and signals nobody unproven, stranger standing' )
          or diag "signals=[", $signals->($sig), "] pid=$pid err=$err elapsed=",
            time - $started;
        kill 'KILL', $pid;
    }
}

# Sana: STOP is harm too, and it is untrappable. The signal
# cells above judge trappable signals and CONTinue the
# stranger before judging, so a fix withholding TERM and
# KILL while still STOPping an unproven root in
# _close_worker_family would pass them whole, leaving a
# stranger stopped for ever: no CONT seat stands anywhere
# in Runner.pm, so nothing ever resumes it. The harm
# propagates too - census members are proven descendants
# of the root, but an unproven root's children are
# strangers, and they are stopped as found and KILLed.
# Every cell here judges process STATE before any cleanup
# CONT: alive, never T, unsignalled. Member STOP after a
# proven root is identity-judged stands immediately before
# (unreadable never stopped), a checked seat; RuntimeManager
# STOP seats are 479 ground, not this branch.
SKIP: {
    skip 'STOP seats are POSIX', 9 if $^O eq 'MSWin32';
    my $real_row = \&Developer::Dashboard::GoRoutine::process_row;
    my $state = sub { my $r = eval { $real_row->( $_[0] ) };
        return $r ? ( $r->{state} // '?' ) : 'gone' };
    my $spawn = sub {
        my ( $dir, $with_child ) = @_;
        my $sig = File::Spec->catfile( $dir, 'signals' );
        my $ready = File::Spec->catfile( $dir, 'ready' );
        my $code = q{my ($s,$r,$c)=@ARGV; for my $n (qw(TERM INT HUP)) { $SIG{$n}=sub { open my $h,">>",$s; print $h "$n\n"; close $h } } my $keep; if ($c) { my $k=open $keep,"-|",$^X,"-e","sleep 300"; open my $h,">",$r.".child"; print $h $k; close $h } open my $h,">",$r; close $h; sleep 300};
        open my $pipe, '-|', '/bin/sh', '-c',
          '"$0" -e "$1" "$2" "$3" "$4" >/dev/null 2>&1 & echo $!',
          $^X, $code, $sig, $ready, $with_child ? 1 : 0 or return;
        my $pid = <$pipe>; chomp $pid; close $pipe;
        my $until = time + 10;
        select undef, undef, undef, 0.05 while !-e $ready && time < $until;
        my $child;
        if ($with_child) { open my $h, '<', "$ready.child"; $child = <$h>; chomp $child }
        return ( $pid, $sig, $child );
    };
    my $signals = sub { open my $h, '<', $_[0] or return ''; local $/; <$h> // '' };
    my $unharmed = sub {
        my ( $pid, $sig ) = @_;
        return kill( 0, $pid ) && $state->($pid) ne 'T'
          && $state->($pid) ne 'gone'
          && ( !defined $sig || $signals->($sig) eq '' );
    };
    {    # shutdown: bare root STOPped in census
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $spawn->($dir);
        my $r = _runner( [ $^X, '-e', '1' ] ); $r->{menu_pid} = $pid;
        my $cell_ok = eval { $r->_shutdown_worker; 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $unharmed->( $pid, $sig ),
            'STOP seats: unproven worker never stopped, state judged' )
          or diag "state=", $state->($pid), " signals=", $signals->($sig);
        kill 'CONT', $pid; kill 'KILL', $pid;
    }
    {    # shutdown: unproven root's child is a stranger too
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig, $child ) = $spawn->( $dir, 1 );
        my $r = _runner( [ $^X, '-e', '1' ] ); $r->{menu_pid} = $pid;
        my $cell_ok = eval { $r->_shutdown_worker; 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $child && $unharmed->($child),
            'STOP seats: unproven root child never stopped or killed' )
          or diag "child=$child state=", $child ? $state->($child) : '-';
        kill 'CONT', $_ for $pid, $child || ();
        kill 'KILL', $_ for $child || (), $pid;
    }
    {    # orphan: identity moved, root and child state
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig, $child ) = $spawn->( $dir, 1 );
        my $file = File::Spec->catfile( $dir, 'worker' );
        open my $fh, '>', $file; print {$fh} "$pid oldtoken\n"; close $fh;
        my $seen = 0;
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            my ($p) = @_;
            if ( $p && $p == $pid && !$seen++ ) {
                my $r = $real_row->($p) || {};
                return { %{$r}, start_token => 'oldtoken' };
            }
            return $real_row->(@_);
        };
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $cell_ok = eval { $r->_end_own_orphan($file); 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $unharmed->( $pid, $sig ),
            'STOP seats: orphan identity moved, root never stopped' )
          or diag "state=", $state->($pid);
        ok( $child && $unharmed->($child),
            'STOP seats: orphan identity moved, child never stopped' )
          or diag "child state=", $child ? $state->($child) : '-';
        kill 'CONT', $_ for $pid, $child || ();
        kill 'KILL', $_ for $child || (), $pid;
    }
    {    # unreadable root: dying lookup, still no STOP
        my $dir = tempdir( CLEANUP => 1 );
        my ( $pid, $sig ) = $spawn->($dir);
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row =
          sub { die "table unreadable\n" };
        my $r = _runner( [ $^X, '-e', '1' ] ); $r->{menu_pid} = $pid;
        my $cell_ok = eval { $r->_shutdown_worker; 1 }; my $cell_err = $@;
        ok( $cell_ok && !$cell_err, 'crash: the road returns, never dies before judging' )
          or diag "err=[$cell_err]";
        ok( $unharmed->( $pid, $sig ),
            'STOP seats: unreadable identity, worker never stopped' )
          or diag "state=", $state->($pid), " signals=", $signals->($sig);
        kill 'CONT', $pid; kill 'KILL', $pid;
    }
}

# Rulings: unreadable REFUSES (unconfirmed, retained, never
# success and never a duplicate restoration), backoff capped
# at 30 on every seat, t/1144's root is proven at spawn so a
# legitimate wedged teardown still confirms, and crash cells
# assert their premises before judging.
SKIP: {
    skip 'ruling cells need POSIX', 18 if $^O eq 'MSWin32';
    my $spawn = sub { my ($dir)=@_;
        my $ready=File::Spec->catfile($dir,'ready');
        open my $pipe,'-|','/bin/sh','-c','"$0" -e "$1" "$2" >/dev/null 2>&1 & echo $!',$^X,
          q{my $s=$ARGV[0].'.signals'; for my $n (qw(TERM INT HUP USR1)) { $SIG{$n}=sub { open my $h,">>",$s; print $h "$n\n"; close $h } } open my $h,">",$ARGV[0]; close $h; sleep 300},$ready or return;
        my $pid=<$pipe>; chomp $pid; close $pipe;
        my $u=time+10; select undef,undef,undef,0.05 while !-e $ready && time<$u;
        return ($pid,$ready) };
    {   # unreadable shutdown refuses and retains
        my $dir=tempdir(CLEANUP=>1); my ($pid,$ready)=$spawn->($dir);
        ok( $pid && -e $ready && kill(0,$pid), 'crash premise: worker standing and ready' );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub { die "unreadable\n" };
        my $r=_runner([$^X,'-e','1']); $r->{menu_pid}=$pid;
        my $gone=eval { $r->_shutdown_worker }; my $err=$@;
        # A crash also leaves gone undef and the pid retained:
        # refusal must be a return, never a death.
        ok( !$err && !$gone && $r->{menu_pid} && $r->{menu_pid}==$pid,
            'unreadable refuses: shutdown unconfirmed, pid retained, never dies' )
          or diag "gone=", $gone//'undef', " err=[$err] pid=", $r->{menu_pid}//'undef';
        kill 'CONT',$pid; kill 'KILL',$pid;
    }
    {   # crash stop: premises asserted, refusal not success
        my $dir=tempdir(CLEANUP=>1); my ($pid,$ready)=$spawn->($dir);
        my %w=(dir=>$dir,monitor=>undef,map { $_=>File::Spec->catfile($dir,$_) } qw(state verdict worker watcher shutdown));
        $w{stopping_file}=File::Spec->catfile($dir,'stopping');
        _write($w{watcher},"$pid sometoken\n");
        _write($_,'') for $w{worker},$w{verdict},$w{shutdown};
        my $empty = !grep { -s $_ } $w{worker},$w{verdict},$w{shutdown};
        ok( $pid && -e $ready && kill(0,$pid) && $empty,
            'crash premise: stranger standing, state files empty' );
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub { die "unreadable\n" };
        my $r=_runner([$^X,'-e','1']); my $t=time;
        my $stopped=eval { $r->_stop_watcher(\%w) }; my $err=$@; my $elapsed=time-$t;
        select undef,undef,undef,0.3;   # a pending signal handler must land before unsignalled is judged
        my $sig = -e "$ready.signals" ? do { open my $h,'<',"$ready.signals"; local $/; <$h>//'' } : '';
        ok( !$err && $elapsed < 50, 'crash: bounded, never dies' )
          or diag "err=[$err] elapsed=$elapsed pid=$pid signals=[$sig]";
        # Refusal alone passed a stop that died (undef) or
        # signalled the stranger before refusing.
        ok( !$err && !$stopped && $sig eq '' && kill(0,$pid),
            'unreadable refuses: stop never success, stranger unsignalled and standing' )
          or diag "stopped=", $stopped//'undef', " err=[$err] signals=[$sig] elapsed=$elapsed";
        kill 'CONT',$pid; kill 'KILL',$pid;
    }
    {   # Behaviour, never source (Sana): the real monitor and
        # watcher loops run in child processes. Backoff runs on a
        # fake clock whose sleep records what the product asked
        # for, so the 30 second cap is judged from executed
        # waits, not a regex that a dead line could satisfy.
        my $harness = sub {
            my ($dir) = @_;
            return _write( File::Spec->catfile( $dir, 'loop.pl' ), <<'LOOP' );
use strict; use warnings;
my ( $mode, $state_path, $record ) = @ARGV;
require Developer::Dashboard::SystemMenu::Runner;
require Time::HiRes;
my $now = 1000; my $alive = 1; my @seen;
my $monitor_attempts = 0;
my $last_monitor_attempt;
my $append = sub { open my $h, '>>', $record or die $!; print {$h} $_[0]; close $h };
# Ended is not clean: a child that crashed after recording
# its waits passed ended plus exact record. The mains exit,
# never return, so the exit status is recorded from END.
END { my $status=$?; eval { $append->("exit=$status\n") }; $?=$status }
no warnings 'redefine';
if ( $mode ne 'unreadable' ) {
    *Time::HiRes::time = sub { $now };
    *Time::HiRes::sleep = sub {
        my $seconds = shift // 0; $now += $seconds;
    };
}
*Developer::Dashboard::SystemMenu::Runner::_service_alive = sub { $alive };
*Developer::Dashboard::SystemMenu::Runner::_end_own_orphan = sub { };
if ( $mode eq 'unreadable' ) {
    my $real_unreadable = \&Developer::Dashboard::SystemMenu::Runner::_note_unreadable;
    my $inspected = 0;
    *Developer::Dashboard::SystemMenu::Runner::_note_unreadable = sub {
        my $unreadable = $real_unreadable->(@_);
        $append->("inspect\n");
        $append->("entered\n") if !$inspected++;
        return $unreadable;
    };
    *Developer::Dashboard::GoRoutine::process_row =
      sub { $append->("lookup\n"); die "unreadable\n" };
    *Developer::Dashboard::SystemMenu::Runner::_spawn_watcher =
      sub { $append->("spawned\n"); return $$ };
    Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
}
elsif ( $mode eq 'monitor-backoff' ) {
    *Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
        if ( defined $last_monitor_attempt ) {
            my $waited = $now - $last_monitor_attempt;
            push @seen, $waited;
            $append->( sprintf( "%.6f\n", $waited ) );
        }
        $last_monitor_attempt = $now;
        ++$monitor_attempts;
        $append->("attempt\n");
        $alive = 0 if $monitor_attempts >= 8;
        return;
    };
    Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
}
elsif ( $mode eq 'unconfirmed-backoff' ) {
    # Third seat, its own doubling line: worker dead, shutdown
    # never confirmed, claim held. Stop times are the waits.
    *Developer::Dashboard::SystemMenu::Runner::start = sub {
        my ($self) = @_; $self->{menu_pid} = 999999; return 999999;
    };
    *Developer::Dashboard::SystemMenu::Runner::stop = sub {
        return 1 if !$alive;
        push @seen, $now; $append->("$now\n");
        $alive = 0 if @seen >= 9; return 0;
    };
    Developer::Dashboard::SystemMenu::Runner->watcher_main($state_path);
}
else {
    *Developer::Dashboard::SystemMenu::Runner::start = sub {
        push @seen, $now; $append->("$now\n");
        $alive = 0 if @seen >= 9; return;
    };
    *Developer::Dashboard::SystemMenu::Runner::stop = sub { 1 };
    Developer::Dashboard::SystemMenu::Runner->watcher_main($state_path);
}
LOOP
        };
        my $state_for = sub {
            my ($dir) = @_;
            my %state = (
                config => { collectors => [] }, platform => 'macos',
                worker_command => [ $^X, '-e', '1' ], indicators => [],
                service => $$,
                map { $_ => File::Spec->catfile( $dir, $_ ) }
                  qw(verdict worker watcher shutdown) );
            $state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
            $state{state} = File::Spec->catfile( $dir, 'state.json' );
            _write( $state{state},
                JSON::XS->new->utf8->canonical->encode( \%state ) );
            return \%state;
        };
        my $drive = sub {
            my ( $mode, $dir, $state ) = @_;
            my $record = File::Spec->catfile( $dir, 'record' );
            my $pid = Developer::Dashboard::GoRoutine::spawn(
                [ $^X, "-I$Bin/../blib/arch", "-I$Bin/../blib/lib",
                  "-I$Bin/../lib", $harness->($dir), $mode,
                  $state->{state}, $record ],
                { stdout => File::Spec->catfile( $dir, 'out' ),
                  stderr => File::Spec->catfile( $dir, 'err' ) } );
            return ( $pid, $record );
        };
        my $lines = sub {
            open my $h, '<', $_[0] or return ();
            return map { chomp; $_ } <$h>;
        };
        my $child_diag = sub {
            my ($dir) = @_;
            my $text = '';
            for my $name (qw(out err)) {
                my $f = File::Spec->catfile( $dir, $name );
                my $c = -e $f ? do { open my $h, '<', $f; local $/; <$h> // '' } : '-';
                my $size = length($c); $c = $size > 600 ? substr( $c, -600 ) : $c;  # tail: a crash stands at the end
                $text .= " $name($size)=[$c]";
            }
            return $text;
        };
        {   # unreadable monitor: no duplicate, watcher untouched
            my $dir = tempdir( CLEANUP => 1 );
            my ( $watcher, $ready ) = $spawn->($dir);
            my $state = $state_for->($dir);
            # _note_pid writes an empty token when process_row
            # fails at note time; a live bare PID stays unproven.
            _write( $state->{watcher}, "$watcher \n" );
            ok( $watcher && -e $ready && kill( 0, $watcher ),
                'monitor premise: watcher standing, identity unreadable' );
            my ( $monitor, $record ) = $drive->( 'unreadable', $dir, $state );
            # Load-bearing: the monitor must inspect the live
            # bare note before recording entry, then stay up
            # without spawning a replacement. A crash at startup,
            # a loop never entered, or an uninspected note must
            # not pass vacuously.
            my $until = time + 30;
            select undef, undef, undef, 0.05
              while !grep( { $_ eq 'entered' || $_ eq 'lookup' || $_ eq 'spawned' } $lines->($record) )
              && time < $until;
            select undef, undef, undef, 1;
            my $mrow = eval { Developer::Dashboard::GoRoutine::process_row($monitor) };
            my @observed = $lines->($record);
            my $inspect_at = 0;
            my $entered_at = 0;
            for my $i ( 0 .. $#observed ) {
                $inspect_at ||= $i + 1 if $observed[$i] eq 'inspect';
                $entered_at ||= $i + 1 if $observed[$i] eq 'entered';
            }
            my $polling = kill( 0, $monitor ) && $mrow
              && ( $mrow->{state} || '' ) !~ /\AZ/
              && $inspect_at && $entered_at && $inspect_at < $entered_at;
            _write( $state->{stopping_file}, "1\n" );
            my $ended = _all_gone($monitor);
            my @record = $lines->($record);
            my $note = do { open my $h, '<', $state->{watcher}; local $/; <$h> // '' };
            ok( $polling && $ended
                  && !grep( { $_ eq 'spawned' } @record )
                  && kill( 0, $watcher )
                  && $note eq "$watcher \n"
                  && grep( { $_ eq 'exit=0' } @record ),
                'unreadable refuses: monitor spawns no duplicate watcher' )
              or diag "polling=$polling ended=$ended watcher=",
                ( kill( 0, $watcher ) ? 1 : 0 ),
                " lookups=", scalar(grep { $_ eq 'lookup' } @record), " spawned=", scalar(grep { $_ eq 'spawned' } @record), " exit=", (grep { /\Aexit=/ } @record)[0]//'none', " note=[$note]", $child_diag->($dir);
            kill 'KILL', $watcher, $monitor;
        }
        {   # monitor restoration backoff, executed waits
            my $dir = tempdir( CLEANUP => 1 );
            my $state = $state_for->($dir);
            _write( $state->{watcher}, "999999 oldtoken\n" );
            my ( $pid, $record ) = $drive->( 'monitor-backoff', $dir, $state );
            my $ended = _gone_inside( 60, $pid );
            kill 'KILL', $pid if !$ended;
            my @rec = $lines->($record);
            my @attempts = grep { $_ eq 'attempt' } @rec;
            my @waits = grep { /\A[0-9.]+\z/ } @rec;
            ok( $ended && grep( { $_ eq 'exit=0' } @rec )
                  && @attempts == 8,
                'backoff premise: monitor loop ended clean after 8 restoration attempts' )
              or diag "record=@rec", $child_diag->($dir);
            my @want = ( 1, 2, 4, 8, 16, 30, 30 );
            my $waits_mismatch = @waits == @want
              ? grep { abs( $waits[$_] - $want[$_] ) > 0.11 } ( 0 .. $#want )
              : 1;
            ok( @waits == @want && !$waits_mismatch,
                'backoff capped: elapsed monitor retry gaps double to 30 and stay there' )
              or diag "record=@rec", $child_diag->($dir);
        }
        {   # worker restart backoff (the AC seat), start times
            my $dir = tempdir( CLEANUP => 1 );
            my $state = $state_for->($dir);
            my ( $pid, $record ) = $drive->( 'watcher-backoff', $dir, $state );
            my $ended = _gone_inside( 60, $pid );
            kill 'KILL', $pid if !$ended;
            my @rec = $lines->($record);
            ok( $ended && grep( { $_ eq 'exit=0' } @rec ),
                'backoff premise: watcher loop ended clean, never hung or crashed' )
              or diag "record=@rec", $child_diag->($dir);
            my @at = grep { /\A[0-9.]+\z/ } @rec;
            my @gaps = map { $at[$_] - $at[ $_ - 1 ] } 1 .. $#at;
            my @want = ( 1, 2, 4, 8, 16, 30, 30, 30 );
            # The wait polls in 0.05 steps, so allow one poll
            # step and float dust only. Rounding to whole
            # seconds hid half a second of cap movement.
            ok( @gaps == @want
                  && !grep( { abs( $gaps[$_] - $want[$_] ) > 0.11 } 0 .. $#want ),
                'backoff capped: worker restarts double to 30 and stay there' )
              or diag "starts=@at gaps=@gaps", $child_diag->($dir);
        }
        {   # unconfirmed shutdown retry, the third doubling seat
            my $dir = tempdir( CLEANUP => 1 );
            my $state = $state_for->($dir);
            my ( $pid, $record ) = $drive->( 'unconfirmed-backoff', $dir, $state );
            my $ended = _gone_inside( 60, $pid );
            kill 'KILL', $pid if !$ended;
            my @rec = $lines->($record);
            ok( $ended && grep( { $_ eq 'exit=0' } @rec ),
                'backoff premise: unconfirmed loop ended clean' )
              or diag "record=@rec", $child_diag->($dir);
            my @at = grep { /\A[0-9.]+\z/ } @rec;
            my @gaps = map { $at[$_] - $at[ $_ - 1 ] } 1 .. $#at;
            my @want = ( 1, 2, 4, 8, 16, 30, 30, 30 );
            ok( @gaps == @want
                  && !grep( { abs( $gaps[$_] - $want[$_] ) > 0.11 } 0 .. $#want ),
                'backoff capped: unconfirmed shutdown retries double to 30' )
              or diag "stops=@at gaps=@gaps record=@rec", $child_diag->($dir);
        }
    }
    {   # t/1144 root proven at spawn: wedged direct teardown
        my $dir=tempdir(CLEANUP=>1);
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK}=File::Spec->catfile($dir,'menu.lock');
        my ($command,$entries)=_worker_command($dir,'term-ignore');
        my $r=_runner($command); my $pid=eval { $r->start }; my $start_err=$@;
        ok( !$start_err && $pid && _wait_entries($entries,1,20),
            't/1144 root premise: real worker spawned and entered' )
          or diag "pid=", $pid//'undef', " err=[$start_err]";
        my ($rpid,$rtoken)=$r->_read_instance_record($ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK});
        my $row=eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        ok( $rpid && $rpid==$pid && $rtoken && $row
              && $rtoken eq ($row->{start_token}//''),
            't/1144 prove root: spawn record carries pid and exact token' )
          or diag "record=", $rpid//'-', " token=", $rtoken//'-';
        my $gone=eval { $r->_shutdown_worker }; my $err=$@;
        ok( !$err && $gone && _all_gone($pid),
            't/1144 prove root: proven-at-spawn wedged worker teardown confirmed' )
          or diag "gone=", $gone//'undef', " err=[$err]";
        kill 'KILL',$pid if $pid;
    }
    {   # Moved root, retained family (proof 1282): our worker
        # is gone and its pid is a stranger's, but the retained
        # members are still ours by token. Success beside a
        # standing member is the 521 orphan again.
        my $dir=tempdir(CLEANUP=>1);
        my $stranger=Developer::Dashboard::GoRoutine::spawn([ $^X,'-e','sleep 60' ],{});
        my $child=Developer::Dashboard::GoRoutine::spawn([ $^X,'-e','sleep 60' ],{});
        my $crow=eval { Developer::Dashboard::GoRoutine::process_row($child) };
        my ($command)=_worker_command($dir,'standing');
        my $r=_runner($command);
        $r->{menu_pid}=$stranger; $r->{menu_pid_token}='the-old-worker-token';
        $r->{_closed_teardown}={ pid=>$stranger, collected=>1,
          family=>[ { pid=>$child, start_token=>$crow->{start_token} } ] };
        ok( $stranger && $child && $crow && $crow->{start_token},
            'moved root premise: stranger and retained member standing' );
        my $gone=eval { $r->_shutdown_worker }; my $err=$@;
        ok( !$err && $gone && _all_gone($child) && kill(0,$stranger),
            'moved root: retained member ended, stranger never signalled, never success standing' )
          or diag "gone=", $gone//'undef', " err=[$err] child=", kill(0,$child)?'standing':'gone';
        kill 'KILL',$_ for grep { $_ } $stranger,$child;
    }
}

# Orphan pipe: a pipe where a state file should stand must
# never block orphan cleanup for ever, and an unreadable
# living orphan is a refusal, never a silent ended.
SKIP: {
    skip 'orphan pipe cells need POSIX', 17 if $^O eq 'MSWin32';
    require POSIX;
    my $sleeper=sub { Developer::Dashboard::GoRoutine::spawn([ $^X,'-e','sleep 60' ],{}) };
    {   my $dir=tempdir(CLEANUP=>1); my $pid=$sleeper->();
        my $file=File::Spec->catfile($dir,'worker');
        my $items=File::Spec->catfile($dir,'items.json');
        _write($items,"[]\n"); _write("$file.items","$items\n");
        _write($file,"$pid a-token\n");
        ok( $pid && kill(0,$pid) && -e $items,
            'orphan unreadable premise: living noted worker and items' );
        my ($ret,$err,$warning);
        {   no warnings 'redefine';
            local $SIG{__WARN__} = sub { $warning .= join '', @_ };
            local *Developer::Dashboard::GoRoutine::process_row=sub { die "row unreadable\n" };
            $ret=eval { _runner([ $^X,'-e','1' ])->_end_own_orphan($file) }; $err=$@;
        }
        ok( !$err && defined $ret && !$ret && kill(0,$pid) && -e $items,
            'orphan unreadable: refusal returned, worker unsignalled, items retained, never silent ended' )
          or diag "ret=", $ret//'undef', " err=[$err] items=", -e $items?'kept':'unlinked';
        like( $warning || '', qr/worker identity could not be confirmed/i,
            'orphan unreadable: the identity lookup error is reported visibly' );
        kill 'KILL',$pid;
    }
    {   my $dir=tempdir(CLEANUP=>1);
        my $file=File::Spec->catfile($dir,'worker');
        my $made=POSIX::mkfifo($file,0600);
        ok( $made && -p $file, 'orphan pipe premise: fifo at the worker note' );
        my @inc=map { "-I$_" } grep { !ref && length } @INC;
        my $child=Developer::Dashboard::GoRoutine::spawn(
          [ $^X,@inc,'-MDeveloper::Dashboard::SystemMenu::Runner','-e',
            'my $r=bless {},q{Developer::Dashboard::SystemMenu::Runner};'
            .'$r->_end_own_orphan($ARGV[0]); print qq{returned\n}', $file ],{});
        my $ended=_gone_inside(30,$child);
        kill 'KILL',$child if !$ended;
        ok( $ended, 'orphan pipe: cleanup bounded, a pipe never blocks it for ever' )
          or diag "child $child still blocked on the fifo after 8s";
    }
    {   my $dir=tempdir(CLEANUP=>1); my $pid=$sleeper->();
        my $file=File::Spec->catfile($dir,'worker');
        Developer::Dashboard::SystemMenu::Runner::_note_pid($file,$pid);
        my ($ret,$err); $ret=eval { _runner([ $^X,'-e','1' ])->_end_own_orphan($file) }; $err=$@;
        ok( !$err && $ret && _all_gone($pid),
            'orphan pipe positive: regular noted orphan ended and success returned, never refusal-shaped' )
          or diag "ret=", $ret//'undef', " err=", $err//'';
        kill 'KILL',$pid;
    }
    {   # Caller wiring (hostile at cde4a8752): a refusal every
        # caller ignores is the silent ended again. The stop
        # unlinked the worker note and returned success beside
        # the standing unreadable worker.
        my $dir=tempdir(CLEANUP=>1); my $pid=$sleeper->();
        my $w={ dir=>$dir, monitor=>undef,
            map { $_=>File::Spec->catfile($dir,$_) } qw(state verdict worker watcher shutdown) };
        $w->{stopping_file}=File::Spec->catfile($dir,'stopping');
        _write($w->{worker},"$pid a-token\n"); _write($w->{watcher},"\n");
        ok( kill(0,$pid) && -e $w->{worker},
            'orphan stop premise: unreadable living worker, no watcher' );
        my ($ret,$err,$warning);
        {   no warnings 'redefine';
            local $SIG{__WARN__} = sub { $warning .= join '', @_ };
            local *Developer::Dashboard::GoRoutine::process_row=sub { die "row unreadable\n" };
            $ret=eval { _runner([ $^X,'-e','1' ])->_stop_watcher($w) }; $err=$@;
        }
        ok( !$err && defined $ret && !$ret && kill(0,$pid) && -e $w->{worker},
            'orphan stop: refusal is failure, worker standing, note retained for retry' )
          or diag "ret=", $ret//'undef', " err=[$err] note=", -e $w->{worker}?'kept':'unlinked';
        like( $warning || '', qr/worker identity could not be confirmed/i,
            'orphan stop: the identity lookup error is reported visibly' );
        kill 'KILL',$pid;
    }
    {   # Monitor wiring, real child: watcher dead, worker
        # unreadable. Spawning a new watcher starts a duplicate
        # beside the standing worker.
        my $dir=tempdir(CLEANUP=>1); my $pid=$sleeper->();
        my %state=( config=>{collectors=>[]}, platform=>'macos',
            worker_command=>[ $^X,'-e','1' ], indicators=>[], service=>$$,
            map { $_=>File::Spec->catfile($dir,$_) } qw(verdict worker watcher shutdown) );
        $state{stopping_file}=File::Spec->catfile($dir,'stopping');
        $state{state}=File::Spec->catfile($dir,'state.json');
        _write($state{state}, JSON::XS->new->utf8->canonical->encode(\%state));
        _write($state{worker},"$pid a-token\n");
        my $dead=$sleeper->(); kill 'KILL',$dead; _gone_inside(10,$dead);
        _write($state{watcher},"$dead oldtoken\n");
        my $record=File::Spec->catfile($dir,'record');
        my $script=_write(File::Spec->catfile($dir,'mon.pl'), <<'MON');
use strict; use warnings;
my ($state,$record,$worker)=@ARGV;
require Developer::Dashboard::SystemMenu::Runner;
my $real=\&Developer::Dashboard::GoRoutine::process_row;
my $append=sub { open my $h,'>>',$record or die $!; print {$h} $_[0]; close $h };
no warnings 'redefine';
*Developer::Dashboard::GoRoutine::process_row=sub {
    if ($_[0] && $_[0]==$worker) { $append->("lookup\n"); die "unreadable\n" }
    return $real->(@_);
};
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher=
  sub { $append->("spawned\n"); return $$ };
Developer::Dashboard::SystemMenu::Runner->monitor_main($state);
MON
        my @inc=map { "-I$_" } grep { !ref && length } @INC;
        my $child=Developer::Dashboard::GoRoutine::spawn(
          [ $^X,@inc,$script,$state{state},$record,$pid ],
          { stdout=>File::Spec->catfile($dir,'out'), stderr=>File::Spec->catfile($dir,'err') });
        my $lines=sub { open my $h,'<',$record or return (); map { chomp; $_ } <$h> };
        my $until=time+30;
        select undef,undef,undef,0.05
          while !grep({ $_ eq 'lookup' } $lines->()) && time<$until;
        select undef,undef,undef,1;
        my @seen=$lines->();
        ok( grep({ $_ eq 'lookup' } @seen),
            'orphan monitor premise: monitor entered and hit the unreadable worker' )
          or diag "record=[@seen]";
        _write($state{stopping_file},"1\n");
        my $ended=_gone_inside(30,$child); kill 'KILL',$child if !$ended;
        @seen=$lines->();
        ok( $ended && !grep({ $_ eq 'spawned' } @seen) && kill(0,$pid),
            'orphan monitor: refusal never spawns a duplicate watcher' )
          or diag "record=[@seen] ended=$ended";
        kill 'KILL',$pid;
    }
    {   # Watcher hang (hostile at 118de67): the refusal loop
        # checks TERM and service death but never the stopping
        # file. A stop that cannot prove the watcher writes the
        # file and returns without a TERM, so the watcher spun
        # in refusal for ever beside the live service.
        my $dir=tempdir(CLEANUP=>1); my $pid=$sleeper->();
        my %state=( config=>{collectors=>[]}, platform=>'macos',
            worker_command=>[ $^X,'-e','1' ], indicators=>[], service=>$$,
            map { $_=>File::Spec->catfile($dir,$_) } qw(verdict worker watcher shutdown) );
        $state{stopping_file}=File::Spec->catfile($dir,'stopping');
        $state{state}=File::Spec->catfile($dir,'state.json');
        _write($state{state}, JSON::XS->new->utf8->canonical->encode(\%state));
        _write($state{worker},"$pid a-token\n");
        my $record=File::Spec->catfile($dir,'record');
        my $script=_write(File::Spec->catfile($dir,'watch.pl'), <<'WATCH');
use strict; use warnings;
my ($state,$record,$worker)=@ARGV;
require Developer::Dashboard::SystemMenu::Runner;
my $real=\&Developer::Dashboard::GoRoutine::process_row;
my $append=sub { open my $h,'>>',$record or die $!; print {$h} $_[0]; close $h };
no warnings 'redefine';
*Developer::Dashboard::GoRoutine::process_row=sub {
    if ($_[0] && $_[0]==$worker) { $append->("lookup\n"); die "unreadable\n" }
    return $real->(@_);
};
*Developer::Dashboard::SystemMenu::Runner::start=
  sub { $append->("started\n"); return undef };
Developer::Dashboard::SystemMenu::Runner->watcher_main($state);
WATCH
        my @inc=map { "-I$_" } grep { !ref && length } @INC;
        my $child=Developer::Dashboard::GoRoutine::spawn(
          [ $^X,@inc,$script,$state{state},$record,$pid ],
          { stdout=>File::Spec->catfile($dir,'out'), stderr=>File::Spec->catfile($dir,'err') });
        my $lines=sub { open my $h,'<',$record or return (); map { chomp; $_ } <$h> };
        my $until=time+30;
        select undef,undef,undef,0.05
          while !grep({ $_ eq 'lookup' } $lines->()) && time<$until;
        my @seen=$lines->();
        ok( grep({ $_ eq 'lookup' } @seen) && kill(0,$child),
            'orphan watcher premise: watcher entered the refusal loop' )
          or diag "record=[@seen] child=$child";
        _write($state{stopping_file},"1\n");
        my $ended=_gone_inside(30,$child); kill 'KILL',$child if !$ended;
        @seen=$lines->();
        ok( $ended && !grep({ $_ eq 'started' } @seen) && kill(0,$pid) && -e $state{worker},
            'orphan watcher: stopping file ends refusal bounded, no duplicate, note retained' )
          or diag "ended=$ended lookups=", scalar(grep { $_ eq 'lookup' } @seen),
                  " started=", scalar(grep { $_ eq 'started' } @seen),
                  " worker=", kill(0,$pid)?'standing':'gone';
        kill 'KILL',$pid;
    }

    {   # Main loop hang (hostile at 8cbd540): the refusal loop
        # now checks the stopping file, the main loop and its
        # wait still never do. The common case is worse than
        # refusal: a stop that cannot prove the watcher writes
        # the file and returns without a TERM, and a watcher
        # with a standing worker ignores it for ever, menu up.
        my $dir=tempdir(CLEANUP=>1);
        my %state=( config=>{collectors=>[]}, platform=>'macos',
            worker_command=>[ $^X,'-e','1' ], indicators=>[], service=>$$,
            map { $_=>File::Spec->catfile($dir,$_) } qw(verdict worker watcher shutdown) );
        $state{stopping_file}=File::Spec->catfile($dir,'stopping');
        $state{state}=File::Spec->catfile($dir,'state.json');
        _write($state{state}, JSON::XS->new->utf8->canonical->encode(\%state));
        my $record=File::Spec->catfile($dir,'record');
        my $script=_write(File::Spec->catfile($dir,'main.pl'), <<'MAIN');
use strict; use warnings;
my ($state,$record)=@ARGV;
require Developer::Dashboard::SystemMenu::Runner;
my $append=sub { open my $h,'>>',$record or die $!; print {$h} $_[0]; close $h };
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::start=sub {
    my $self=shift;
    my $pid=Developer::Dashboard::GoRoutine::spawn([ $^X,'-e','sleep 60' ],{});
    $self->{menu_pid}=$pid; $self->{items_file}='';
    $append->("started $pid\n"); return $pid;
};
*Developer::Dashboard::SystemMenu::Runner::stop=sub {
    my $self=shift; $append->("stopped\n");
    kill 'KILL',$self->{menu_pid} if $self->{menu_pid}; return 1;
};
Developer::Dashboard::SystemMenu::Runner->watcher_main($state);
MAIN
        my @inc=map { "-I$_" } grep { !ref && length } @INC;
        my $child=Developer::Dashboard::GoRoutine::spawn(
          [ $^X,@inc,$script,$state{state},$record ],
          { stdout=>File::Spec->catfile($dir,'out'), stderr=>File::Spec->catfile($dir,'err') });
        my $lines=sub { open my $h,'<',$record or return (); map { chomp; $_ } <$h> };
        my $until=time+30; my $worker;
        while (time<$until && !$worker) {
            ($worker)=map { /\Astarted ([0-9]+)/ ? $1 : () } $lines->();
            select undef,undef,undef,0.05 if !$worker;
        }
        ok( $worker && kill(0,$worker) && kill(0,$child),
            'main loop premise: watcher standing with a live worker' )
          or diag "record=[", join(',', $lines->()), "] child=$child err=", _slurp(File::Spec->catfile($dir,'err'));
        _write($state{stopping_file},"1\n");
        my $ended=_gone_inside(30,$child); kill 'KILL',$child if !$ended;
        my @seen=$lines->();
        ok( $ended && grep({ $_ eq 'stopped' } @seen),
            'main loop: stopping file ends a standing watcher bounded, worker stopped not orphaned' )
          or diag "ended=$ended record=[@seen] worker=", $worker && kill(0,$worker)?'standing':'gone';
        kill 'KILL',$worker if $worker;
    }
    {   # Same omission in the backoff wait: no worker, stopping
        # file written before the wait, and the watcher must
        # never restart the menu the stop just ended.
        my $dir=tempdir(CLEANUP=>1);
        my %state=( config=>{collectors=>[]}, platform=>'macos',
            worker_command=>[ $^X,'-e','1' ], indicators=>[], service=>$$,
            map { $_=>File::Spec->catfile($dir,$_) } qw(verdict worker watcher shutdown) );
        $state{stopping_file}=File::Spec->catfile($dir,'stopping');
        $state{state}=File::Spec->catfile($dir,'state.json');
        _write($state{state}, JSON::XS->new->utf8->canonical->encode(\%state));
        my $record=File::Spec->catfile($dir,'record');
        my $release=File::Spec->catfile($dir,'release');
        my $script=_write(File::Spec->catfile($dir,'wait.pl'), <<'WAIT');
use strict; use warnings;
my ($state,$record,$release)=@ARGV;
require Developer::Dashboard::SystemMenu::Runner;
my $append=sub { open my $h,'>>',$record or die $!; print {$h} $_[0]; close $h };
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::start=sub {
    $append->("started\n");
    my $until=time+60;
    select undef,undef,undef,0.05 while !-e $release && time<$until;
    return undef;
};
*Developer::Dashboard::SystemMenu::Runner::stop=
  sub { $append->("stopped\n"); return 1 };
Developer::Dashboard::SystemMenu::Runner->watcher_main($state);
WAIT
        my @inc=map { "-I$_" } grep { !ref && length } @INC;
        my $child=Developer::Dashboard::GoRoutine::spawn(
          [ $^X,@inc,$script,$state{state},$record,$release ],
          { stdout=>File::Spec->catfile($dir,'out'), stderr=>File::Spec->catfile($dir,'err') });
        my $lines=sub { open my $h,'<',$record or return (); map { chomp; $_ } <$h> };
        my $until=time+30;
        select undef,undef,undef,0.05
          while !grep({ $_ eq 'started' } $lines->()) && time<$until;
        ok( grep({ $_ eq 'started' } $lines->()) && kill(0,$child),
            'backoff wait premise: first start held, no worker' )
          or diag "record=[", join(',', $lines->()), "] err=", _slurp(File::Spec->catfile($dir,'err'));
        _write($state{stopping_file},"1\n"); _write($release,"1\n");
        my $ended=_gone_inside(30,$child); kill 'KILL',$child if !$ended;
        my @seen=$lines->();
        ok( $ended && 1 == grep({ $_ eq 'started' } @seen),
            'backoff wait: stopping file ends it bounded, menu never restarted after the stop' )
          or diag "ended=$ended starts=", scalar(grep { $_ eq 'started' } @seen), " record=[@seen]";
    }
}

# Hang orphan (hostile at 9b86d6a): _end_own_orphan itself is
# bounded at every seat, but the stop around it ends three
# roads in a bare wait_process, and a blocking wait on a live
# own child has no bound at all. A watcher whose identity
# moved while stopped is rightly never KILLed, then waited
# for ever; an original watcher still standing beside its
# noted replacement is waited for ever; a monitor whose
# identity moves between the proven check and the KILL is
# waited for ever. The instance record is the fourth seat:
# _watch_state_read judges regular files only, the record
# read beside it still opens a pipe blocking. Each road runs
# in its own child so a hang reds inside a bound.
SKIP: {
    skip 'hang orphan cells need POSIX', 40 if $^O eq 'MSWin32';
    require POSIX;
    my $script_text = <<'HANG';
use strict; use warnings;
my ($mode,$dir)=@ARGV;
require Developer::Dashboard::SystemMenu::Runner;
require File::Spec;
my $f=sub { File::Spec->catfile($dir,$_[0]) };
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK}=$f->('menu.lock');
# Atomic by rename: a parent polling for the file must never
# see it empty between open and print (test 355 flake, pids=[]
# under load).
my $write=sub { open my $h,'>',"$_[0].tmp-$$" or die $!; print {$h} $_[1]; close $h; rename "$_[0].tmp-$$",$_[0] or die $! };
my $runner=Developer::Dashboard::SystemMenu::Runner->new(
  config=>{collectors=>[]}, platform=>'macos',
  worker_command=>[ $^X,'-e','1' ],
  store=>Developer::Dashboard::SystemMenu::Runner::SnapshotStore->new([]));
my $spawn=sub { Developer::Dashboard::GoRoutine::spawn(@_) };
my $sleeper=sub { $spawn->([ $^X,'-e','sleep 120' ],{}) };
my $ignorer=sub {
  my $ready=$f->('ready');
  my $pid=$spawn->([ $^X,'-e',
    '$SIG{TERM}=q{IGNORE}; open my $h,q{>},$ARGV[0] or die $!; print {$h} qq{1\n}; close $h; sleep 120',
    $ready ],{});
  my $until=time+30;
  select undef,undef,undef,0.05 while !-e $ready && time<$until;
  return $pid;
};
my $w={ dir=>$dir, monitor=>undef, pid=>undef,
  map { $_=>$f->($_) } qw(state verdict worker watcher shutdown) };
$w->{stopping_file}=$f->('stopping');
$write->($w->{worker},"\n"); $write->($w->{watcher},"\n");
my @pids;
if ($mode eq 'moved-stopped') {
  my $pid=$ignorer->(); push @pids,$pid;
  Developer::Dashboard::SystemMenu::Runner::_note_pid($w->{watcher},$pid);
  $w->{pid}=$pid;
  $w->{pid_token}=Developer::Dashboard::GoRoutine::process_row($pid)->{start_token};
  kill 'STOP',$pid;
  my $real=\&Developer::Dashboard::GoRoutine::process_row; my $calls=0;
  no warnings qw(redefine prototype);
  *Developer::Dashboard::GoRoutine::process_row=sub {
    if ($_[0] && $_[0]==$pid && ++$calls>2) {
      return { pid=>$pid, state=>'T', start_token=>'moved-token' };
    }
    return $real->(@_);
  };
} elsif ($mode eq 'original-standing') {
  my $original=$sleeper->(); my $noted=$sleeper->();
  push @pids,$original,$noted;
  $w->{pid}=$original;
  $w->{pid_token}=Developer::Dashboard::GoRoutine::process_row($original)->{start_token};
  Developer::Dashboard::SystemMenu::Runner::_note_pid($w->{watcher},$noted);
} elsif ($mode eq 'monitor-moved') {
  my $pid=$ignorer->(); push @pids,$pid;
  $w->{monitor}=$pid; $w->{monitor_token}='a-token';
  my $calls=0;
  no warnings 'redefine';
  *Developer::Dashboard::SystemMenu::Runner::_identity_state=
    sub { ++$calls<=2 ? 'stands' : 'moved' };
} elsif ($mode eq 'monitor-unproven') {
  my $pid=$ignorer->(); push @pids,$pid;
  $w->{monitor}=$pid; $w->{monitor_token}='a-token';
  no warnings 'redefine';
  *Developer::Dashboard::SystemMenu::Runner::_identity_state=sub { 'unproven' };
} elsif ($mode eq 'original-no-noted') {
  # Replacement noted and dead, so there is no noted pid. The
  # first identity read of the captured original is transiently
  # unproven, then its later shutdown check proves it and stops
  # it. That road must reap the captured child too.
  my $original=$sleeper->(); my $dead=$sleeper->();
  push @pids,$original,$dead;
  kill 'KILL',$dead;
  $w->{pid}=$original;
  $w->{pid_token}=Developer::Dashboard::GoRoutine::process_row($original)->{start_token};
  $write->($w->{watcher},"$dead oldtoken\n");
  my $identity_calls=0;
  no warnings 'redefine';
  *Developer::Dashboard::SystemMenu::Runner::_identity_state=sub {
    return ++$identity_calls == 1 ? 'unproven' : 'stands';
  };
} elsif ($mode eq 'main-unreadable') {
  # Noted watcher proves at the note, then its row cannot be
  # read. Failure that erases the stopping file leaves the
  # standing watcher free to carry on unnamed.
  my $pid=$sleeper->(); push @pids,$pid;
  Developer::Dashboard::SystemMenu::Runner::_note_pid($w->{watcher},$pid);
  my $real=\&Developer::Dashboard::GoRoutine::process_row; my $calls=0;
  no warnings qw(redefine prototype);
  *Developer::Dashboard::GoRoutine::process_row=sub {
    return undef if $_[0] && $_[0]==$pid && ++$calls>1;
    return $real->(@_);
  };

} elsif ($mode eq 'original-mismatched-noted') {
  # Noted replacement pid recycled: stranger live, token
  # mismatch names nobody. The proven original must still be
  # judged, never skipped because the raw note is live.
  my $original=$sleeper->(); my $stranger=$sleeper->();
  push @pids,$original,$stranger;
  $w->{pid}=$original;
  $w->{pid_token}=Developer::Dashboard::GoRoutine::process_row($original)->{start_token};
  $write->($w->{watcher},"$stranger oldtoken\n");
} elsif ($mode eq 'original-same-pid-mismatched') {
  # The note names the original's own pid with a token that
  # proves nobody, while the captured token proves it stands.
  # A guard excluding exactly this seat skips a proven watcher.
  my $original=$sleeper->(); push @pids,$original;
  $w->{pid}=$original;
  $w->{pid_token}=Developer::Dashboard::GoRoutine::process_row($original)->{start_token};
  $write->($w->{watcher},"$original oldtoken\n");
} elsif ($mode eq 'verdict2-worker') {
  # Watcher ends on TERM writing shutdown 2 (worker
  # unconfirmed) with the proven worker standing. A verdict
  # read must not skip orphan cleanup and erase the notes.
  my $worker=$sleeper->();
  my $watcher=$spawn->([ $^X,'-e',
    '$SIG{TERM}=sub { open my $h,q{>},$ARGV[0] or die $!; print {$h} qq{2\n}; close $h; exit 2 };'
    . ' open my $r,q{>},$ARGV[1] or die $!; print {$r} qq{1\n}; close $r; sleep 120',
    $w->{shutdown}, $f->('ready') ],{});
  my $until=time+30;
  select undef,undef,undef,0.05 while !-e $f->('ready') && time<$until;
  push @pids,$worker,$watcher;
  Developer::Dashboard::SystemMenu::Runner::_note_pid($w->{worker},$worker);
  Developer::Dashboard::SystemMenu::Runner::_note_pid($w->{watcher},$watcher);
} elsif ($mode eq 'retry-refusal') {
  # First stop refuses beside an unproven monitor; once it
  # is gone the retry must succeed and clean everything.
  my $pid=$sleeper->(); push @pids,$pid;
  $w->{monitor}=$pid; $w->{monitor_token}='a-token';
  no warnings 'redefine';
  *Developer::Dashboard::SystemMenu::Runner::_identity_state=sub { 'unproven' };
  my $first=$runner->_stop_watcher($w);
  $write->($f->('first'), 'ret='.($first//'undef')
    .' stopping='.(-e $w->{stopping_file} ? 1 : 0)."\n");
  kill 'KILL',$pid;
  my $until=time+30;
  select undef,undef,undef,0.05
    while Developer::Dashboard::GoRoutine::process_running($pid)
      && ((eval { Developer::Dashboard::GoRoutine::process_row($pid) }||{})->{state}||'') !~ /\AZ/
      && time<$until;
  $write->($w->{shutdown}, "0\n");
} elsif ($mode eq 'record-pipe') {
  my $dead=$sleeper->(); kill 'KILL',$dead;
  select undef,undef,undef,0.05
    while Developer::Dashboard::GoRoutine::process_running($dead)
      && ((eval { Developer::Dashboard::GoRoutine::process_row($dead) }||{})->{state}||'') !~ /\AZ/;
  $write->($w->{worker},"$dead oldtoken\n");
  # This fixture stands in for a completed watcher so the stop
  # reaches the bounded arbiter read against the FIFO record.
  $write->($w->{shutdown}, "0\n");
  require POSIX; POSIX::mkfifo($f->('menu.lock'),0600) or die "mkfifo: $!";
  push @pids,$dead;
}
$write->($f->('pids'), join(' ',@pids)."\n");
my $ret=eval { $runner->_stop_watcher($w) }; my $err=$@;
my $original_state = '';
if ( $mode eq 'original-no-noted' ) {
    my $row = eval { Developer::Dashboard::GoRoutine::process_row( $pids[0] ) };
    $original_state = $row ? ( $row->{state} || '' ) : 'gone';
}
$write->($f->('returned'), 'ret='.($ret//'undef')
  . ( length($original_state) ? " original_state=$original_state" : '' )
  . " err=[$err]\n");
HANG
    for my $cell (
        [ 'moved-stopped',
          'hang: stopped watcher identity moved, stop bounded, never waited for ever' ],
        [ 'original-standing',
          'hang: original watcher standing beside replacement, stop bounded' ],
        [ 'monitor-moved',
          'hang: monitor identity moved before KILL, stop bounded' ],
        [ 'monitor-unproven',
          'hang: unproven monitor stop bounded' ],
        [ 'original-no-noted',
          'hang: proven original standing with no noted watcher, stop bounded' ],
        [ 'main-unreadable',
          'hang: noted watcher unreadable after the note, stop bounded' ],
        [ 'original-mismatched-noted',
          'hang: proven original beside a live mismatched note, stop bounded' ],
        [ 'original-same-pid-mismatched',
          'hang: proven original under a mismatched note naming its own pid, stop bounded' ],
        [ 'verdict2-worker',
          'hang: watcher verdict 2 with worker standing, stop bounded' ],
        [ 'retry-refusal',
          'hang: retry after refusal bounded' ],
        [ 'record-pipe',
          'hang: pipe at the instance record never blocks the orphan stop' ],
    ) {
        my ( $mode, $name ) = @{$cell};
        my $dir = tempdir( CLEANUP => 1 );
        my $script = _write( File::Spec->catfile( $dir, 'hang.pl' ), $script_text );
        my @inc = map { "-I$_" } grep { !ref && length } @INC;
        my $child = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $script, $mode, $dir ],
            {   stdout => File::Spec->catfile( $dir, 'out' ),
                stderr => File::Spec->catfile( $dir, 'err' ) } );
        my $pids_file = File::Spec->catfile( $dir, 'pids' );
        my $until = time + 30;
        select undef, undef, undef, 0.05
          while _slurp($pids_file) !~ /[0-9]/ && time < $until;
        my @pids = grep { /^[0-9]+$/ } split /\s+/, _slurp($pids_file);
        ok( @pids && kill( 0, $child ),
            "hang premise $mode: child entered the stop" )
          or diag "pids=[@pids] err=", _slurp( File::Spec->catfile( $dir, 'err' ) );
        # The product verdict loop alone is forty seconds, so a
        # thirty second cell bound reds an honest bounded stop
        # under load (proof 1325, macOS). Ninety still reds a
        # forever hang, with the returned artefact required.
        my $ended = _gone_inside( 90, $child );
        my $returned = _slurp( File::Spec->catfile( $dir, 'returned' ) );
        ok( $ended && $returned =~ /\Aret=/, $name )
          or diag "ended=$ended returned=[$returned] pids=[@pids] err=",
          _slurp( File::Spec->catfile( $dir, 'err' ) );
        if ( $mode eq 'original-standing' || $mode eq 'monitor-unproven'
            || $mode eq 'original-no-noted' || $mode eq 'main-unreadable'
            || $mode eq 'original-mismatched-noted' || $mode eq 'verdict2-worker'
            || $mode eq 'original-same-pid-mismatched' ) {
            my $standing = @pids && kill( 0, $pids[0] )
              && ( ( eval { Developer::Dashboard::GoRoutine::process_row( $pids[0] ) } || {} )->{state} || '' ) !~ /\AZ/;
            my $stopping = -e File::Spec->catfile( $dir, 'stopping' ) ? 1 : 0;
            ok( !( $standing && $returned =~ /\Aret=1\b/ ),
                "hang verdict $mode: never success beside a standing own process" )
              or diag "standing=$standing returned=[$returned] stopping=$stopping";

            if ( $mode eq 'original-no-noted' ) {
                ok( $returned =~ /\boriginal_state=gone\b/,
                    'original watcher without a valid note is reaped after termination' )
                  or diag "returned=[$returned]";
            }
            ok( !$standing || $stopping,
                "hang verdict $mode: stopping file retained while it stands, no restoration" )
              or diag "standing=$standing returned=[$returned] stopping=$stopping";

            if ( $mode eq 'original-mismatched-noted' ) {
                ok( $pids[1] && kill( 0, $pids[1] )
                      && ( ( eval { Developer::Dashboard::GoRoutine::process_row( $pids[1] ) } || {} )->{state} || '' ) !~ /\AZ/,
                    'hang verdict original-mismatched-noted: the stranger at the mismatched note is never signalled' )
                  or diag "stranger=$pids[1] returned=[$returned]";
            }
            if ( $mode eq 'verdict2-worker' ) {
                ok( !$standing || -e File::Spec->catfile( $dir, 'worker' ),
                    'hang verdict verdict2-worker: worker ended, or its note retained for retry' )
                  or diag "standing=$standing returned=[$returned] stopping=$stopping";
            }
        }

        if ( $mode eq 'retry-refusal' ) {
            my $first = _slurp( File::Spec->catfile( $dir, 'first' ) );
            ok( $first =~ /\Aret=0 stopping=1/ && $returned =~ /\Aret=1\b/
                  && !-e File::Spec->catfile( $dir, 'stopping' ),
                'hang verdict retry-refusal: refusal retained, retry succeeds and cleans' )
              or diag "first=[$first] returned=[$returned] err=",
              _slurp( File::Spec->catfile( $dir, 'err' ) );
        }
        kill 'CONT', $_ for @pids;
        kill 'KILL', $_ for $child, @pids;
    }
}

# Proof 1330, macOS 319 root: Darwin waitid(WEXITED|WNOHANG|
# WNOWAIT) reports CLD_STOPPED for a stopped child even
# without WSTOPPED, and the XS process_exited judges si_pid
# alone, never si_code. A stopped own watcher therefore
# reads exited, _collect_if_exited calls the blocking
# wait_process, and the bounded stop waits for ever. Linux
# filters by WEXITED, which is why only the Mac leg hung,
# twice. A stopped child is not exited, on any platform.
SKIP: {
    skip 'stopped child cell needs POSIX', 3 if $^O eq 'MSWin32';
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'sleep 120' ], {} );
    kill 'STOP', $pid;
    my $state = '';
    for ( 1 .. 200 ) {
        $state = ( ( eval { Developer::Dashboard::GoRoutine::process_row($pid) } || {} )->{state} || '' );
        last if $state =~ /\AT/;
        select undef, undef, undef, 0.05;
    }
    ok( $state =~ /\AT/, 'stopped premise: own child actually stopped' )
      or diag "state=$state pid=$pid";
    ok( !Developer::Dashboard::GoRoutine::process_exited($pid),
        'a stopped own child is never exited, so no bounded reap can block on it' );
    # The unconsumed stop report (WNOWAIT) must not mask the
    # death that follows it: a stopped child KILLed without a
    # CONT is exited, bounded, or every reap of a once-stopped
    # child waits out its bound on the Mac.
    kill 'KILL', $pid;
    my $exited = 0;
    for ( 1 .. 200 ) {
        $exited = Developer::Dashboard::GoRoutine::process_exited($pid);
        last if $exited;
        select undef, undef, undef, 0.05;
    }
    ok( $exited, 'a stopped child then killed is exited, the stop report masks nothing' );
    waitpid( $pid, 0 );
}

# Hugo L1 at 394b88541: _stop_watcher clears the instance
# record on bare pid alone, no token, no arbiter, in the
# orphan closure (three callers) and again at the end. If the
# own worker ends, a successor takes over inside the stop
# window and its worker receives the recycled pid, the
# standing record is the successor's, different token yet
# pid-equal, and this stop unlinks it: the singleton claim
# drops and a duplicate menu is admitted. A recycle cannot be
# staged on demand, so the successor is staged directly: a
# live process at the noted pid, the note carrying the dead
# worker's token, the record carrying the successor's real
# token. Every clear road is driven: no watcher, watcher dead
# at the stop, the verdict timeout, the spawning marker in
# the closure, and the final clear alone (a spawning record
# the closure does not match, which the final pid-only clear
# still unlinks). The outcome pinned is the same under either
# ruled fix, token-matched clear under the arbiter or leaving
# the record for the next contender: a successor record
# survives whole, a tokenless or moved note clears nothing,
# the singleton still yields to the successor, and an own
# dead record never latches the next contender.
SKIP: {
    skip 'successor record cells need POSIX', 21 if $^O eq 'MSWin32';
    my $sleeper = sub {
        my ($code) = @_;
        open my $pipe, '-|', '/bin/sh', '-c', '"$0" -e "$1" >/dev/null 2>&1 & echo $!',
          $^X, $code or return undef;
        my $pid = <$pipe>; chomp $pid; close $pipe; return $pid;
    };
    my $put = sub { open my $fh, '>', $_[0] or die $!; print {$fh} $_[1]; close $fh };
    my $token_of = sub {
        my $r = eval { Developer::Dashboard::GoRoutine::process_row( $_[0] ) };
        return $r ? $r->{start_token} : undef;
    };
    # One staged stop in its own lock seam: successor live at
    # the noted worker pid, record proven in its name.
    my $stage = sub {
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        # The stop removes its own watch directory; the lock
        # stands beside it, never inside it.
        my $watch_dir = File::Spec->catdir( $dir, 'watch' );
        mkdir $watch_dir or die $!;
        my $w = { dir => $watch_dir, monitor => undef,
            map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
        $put->( $w->{shutdown}, "0\n" );
        my $succ = $sleeper->('sleep 300');
        return ( $dir, $lock, $w, $succ, $token_of->($succ) );
    };
    my $stop_in = sub {
        my ( $lock, $w ) = @_;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        return eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
    };

    {    # no watcher, moved worker note, plus the singleton
        my ( $dir, $lock, $w, $succ, $tok ) = $stage->();
        $put->( $w->{worker}, "$succ dead-worker-token\n" );
        $put->( $lock, "$succ $tok\n" );
        ok( $tok && $tok ne 'dead-worker-token' && kill( 0, $succ ),
            'successor premise: live successor at the noted pid, record token its own' );
        my $stopped = $stop_in->( $lock, $w );
        ok( $stopped, 'successor record: confirmed shutdown reached ownership judgement' );
        is( _slurp($lock), "$succ $tok\n",
            'successor record: a moved note clears nothing, no watcher road' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ($claim) = eval { _runner( [ $^X, '-e', '1' ] )->_take_instance_lock };
        ok( !$claim,
            'singleton: the next contender yields to the successor, no duplicate menu' )
          or diag "record=[", _slurp($lock), "] succ=$succ";
        close $claim if $claim;
        kill 'KILL', $succ;
    }
    {    # watcher dead at the stop
        my ( $dir, $lock, $w, $succ, $tok ) = $stage->();
        my $watcher = $sleeper->('sleep 300');
        Developer::Dashboard::SystemMenu::Runner::_note_pid( $w->{watcher}, $watcher );
        $put->( $w->{worker}, "$succ dead-worker-token\n" );
        $put->( $lock, "$succ $tok\n" );
        ok( $tok && $token_of->($watcher),
            'successor premise: proven watcher standing over a successor record' );
        my $stopped = $stop_in->( $lock, $w );
        ok( $stopped, 'successor record: dead watcher with a successful verdict reaches ownership judgement' );
        is( _slurp($lock), "$succ $tok\n",
            'successor record: watcher dead at the stop clears no successor' );
        kill 'KILL', $succ, $watcher;
    }
    {    # verdict timeout: TERM-ignoring watcher, clock driven
        my ( $dir, $lock, $w, $succ, $tok ) = $stage->();
        my $ready = File::Spec->catfile( $dir, 'ready' );
        my $watcher = $sleeper->(
            "\$SIG{TERM}='IGNORE'; open my \$h,'>','$ready'; print {\$h} 1; close \$h; sleep 300" );
        for ( 1 .. 200 ) { last if -e $ready; select undef, undef, undef, 0.05 }
        Developer::Dashboard::SystemMenu::Runner::_note_pid( $w->{watcher}, $watcher );
        $put->( $w->{worker}, "$succ dead-worker-token\n" );
        $put->( $lock, "$succ $tok\n" );
        ok( -e $ready && $tok,
            'successor premise: TERM-ignoring watcher armed, successor record standing' );
        # The verdict loop is forty real seconds; its clock is
        # driven so the timeout road itself is judged, not the
        # wait. Sleep stays real and short.
        my $clock = Time::HiRes::time();
        no warnings qw(redefine prototype);
        local *Time::HiRes::time = sub { $clock += 5 };
        my $stopped = $stop_in->( $lock, $w );
        ok( $stopped, 'successor record: timeout with a successful verdict reaches ownership judgement' );
        is( _slurp($lock), "$succ $tok\n",
            'successor record: the timeout road clears no successor' );
        kill 'KILL', $succ, $watcher;
    }
    {    # final clear alone: spawning record the closure skips
        my ( $dir, $lock, $w, $succ, $tok ) = $stage->();
        $put->( $w->{worker}, "$succ dead-worker-token\n" );
        $put->( $lock, "spawning $succ $tok\n" );
        ok( $tok && kill( 0, $succ ),
            'successor premise: live successor spawner at the noted pid' );
        my $stopped = $stop_in->( $lock, $w );
        ok( $stopped, 'successor record: final clear with a successful verdict reaches ownership judgement' );
        is( _slurp($lock), "spawning $succ $tok\n",
            'successor record: the final clear unlinks no successor marker' );
        kill 'KILL', $succ;
    }
    {    # spawning marker matched in the closure on raw pid
        my ( $dir, $lock, $w, $succ, $tok ) = $stage->();
        my $dead = $sleeper->('sleep 300');
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        $w->{pid} = $succ; $w->{pid_token} = 'dead-watcher-token';
        $put->( $w->{worker}, "$dead dead-worker-token\n" );
        $put->( $lock, "spawning $succ $tok\n" );
        ok( $gone && $tok && $tok ne 'dead-watcher-token',
            'successor premise: spawner pid recycled, marker token its own' )
          or diag "dead=$dead truly_gone=$gone token=", $tok ? 'captured' : 'none';
        my $stopped = $stop_in->( $lock, $w );
        ok( $stopped, 'successor record: spawning-marker clear reaches ownership judgement' );
        is( _slurp($lock), "spawning $succ $tok\n",
            'successor record: a raw watcher pid clears no spawning marker' );
        kill 'KILL', $succ;
    }
    {    # tokenless worker note
        my ( $dir, $lock, $w, $succ, $tok ) = $stage->();
        my $dead = $sleeper->('sleep 300');
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        $put->( $w->{worker}, "$dead\n" );
        $put->( $lock, "$dead $tok\n" );
        ok( $gone && $tok && kill( 0, $succ ),
            'successor premise: dead tokenless note shares a pid with a token-bearing record' );
        my $stopped = $stop_in->( $lock, $w );
        ok( $stopped, 'successor record: tokenless note reaches ownership judgement' );
        is( _slurp($lock), "$dead $tok\n",
            'successor record: a matching pid without its token clears nothing' );
        kill 'KILL', $succ;
    }
    {    # live worker with a blank token: no cleanup is confirmed
        my ( $dir, undef, $w, $worker ) = $stage->();
        my $items = File::Spec->catfile( $dir, 'worker-items' );
        $put->( $w->{worker}, "$worker \n" );
        $put->( $w->{worker} . '.items', "$items\n" );
        $put->( $items, "owned items\n" );
        ok( $worker && kill( 0, $worker ),
            'blank worker token premise: live worker has no provable identity' );
        my $stopped = _runner( [ $^X, '-e', '1' ] )
          ->_end_own_orphan( $w->{worker} );
        is( $stopped, 0,
            'blank worker token: orphan cleanup refuses an unproven live pid' );
        ok( -e $items && -e $w->{worker} . '.items',
            'blank worker token: diagnostic and worker items stay for retry' );
        kill 'KILL', $worker;
    }
    {    # a readable token mismatch means the worker PID was reused
        my ( $dir, undef, $w, $stranger, $stranger_token ) = $stage->();
        my $items = File::Spec->catfile( $dir, 'worker-items' );
        $put->( $w->{worker}, "$stranger stale-worker-token\n" );
        $put->( $w->{worker} . '.items', "$items\n" );
        $put->( $items, "owned items\n" );
        ok( $stranger_token && $stranger_token ne 'stale-worker-token'
              && kill( 0, $stranger ),
            'reused worker premise: live stranger has a different readable token' );
        my $stopped = _runner( [ $^X, '-e', '1' ] )
          ->_end_own_orphan( $w->{worker} );
        is( $stopped, 1,
            'reused worker: stale worker note does not block orphan cleanup' );
        ok( kill( 0, $stranger ) && !-e $items,
            'reused worker: stranger is untouched and saved items are cleaned' );
        kill 'KILL', $stranger;
    }
    {    # own dead record never latches the next contender
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        my $watch_dir = File::Spec->catdir( $dir, 'watch' );
        mkdir $watch_dir or die $!;
        my $w = { dir => $watch_dir, monitor => undef,
            map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
        my $dead = $sleeper->('sleep 300');
        my $tok  = $token_of->($dead);
        kill 'KILL', $dead;
        ok( $tok && _not_running_inside( 30, $dead ),
            'own premise: own worker truly dead, its token captured' )
          or diag "dead=$dead token=", $tok ? 'captured' : 'none',
          ' running=',
          Developer::Dashboard::GoRoutine::process_running($dead) ? 1 : 0;
        $put->( $w->{worker}, "$dead $tok\n" );
        $put->( $lock, "$dead $tok\n" );
        $stop_in->( $lock, $w );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ($claim) = eval { _runner( [ $^X, '-e', '1' ] )->_take_instance_lock };
        ok( $claim,
            'own record: cleared or judged dead, the next contender is never latched' )
          or diag "record=[", _slurp($lock), "] dead=$dead err=$@";
        close $claim if $claim;
    }
}

# Q4 fail-closed (Ryan ruling 20 Dec 2026): the bounded
# arbiter flock in the stop clear must never fall through
# to an unlink without the arbiter. On expiry nothing is
# cleared: an own dead record left standing is judged by
# the next contender and never latches it, where clearing
# a successor that landed between read and unlink drops
# the singleton claim. Blocking was never the only
# alternative; skipping is. Deterministic: another process
# holds the arbiter, the stop runs bounded, the own
# token-matched record still stands, and after the holder
# releases the next contender takes over. The free control
# proves the clear itself still works.
SKIP: {
    skip 'arbiter fail-closed cells need POSIX flock', 9 if $^O eq 'MSWin32';
    my $sleeper = sub {
        my ($code) = @_;
        open my $pipe, '-|', '/bin/sh', '-c', '"$0" -e "$1" >/dev/null 2>&1 & echo $!',
          $^X, $code or return undef;
        my $pid = <$pipe>; chomp $pid; close $pipe; return $pid;
    };
    my $put = sub { open my $fh, '>', $_[0] or die $!; print {$fh} $_[1]; close $fh };
    my $stage = sub {
        my $dir = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        my $watch_dir = File::Spec->catdir( $dir, 'watch' );
        mkdir $watch_dir or die $!;
        my $w = { dir => $watch_dir, monitor => undef,
            map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
        my $dead = $sleeper->('sleep 300');
        my $r = eval { Developer::Dashboard::GoRoutine::process_row($dead) };
        my $tok = $r ? $r->{start_token} : undef;
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        $put->( $w->{shutdown}, "0\n" );
        $put->( $w->{worker}, "$dead $tok\n" );
        $put->( $lock, "$dead $tok\n" );
        return ( $dir, $lock, $w, $dead, $tok, $gone );
    };
    {    # held arbiter: nothing cleared, bounded, no latch
        my ( $dir, $lock, $w, $dead, $tok, $gone ) = $stage->();
        my $ready = File::Spec->catfile( $dir, 'held' );
        my $holder = $sleeper->(
            "open my \$a,'>>','$lock-arbiter' or die; flock(\$a,2) or die; "
          . "open my \$h,'>','$ready'; print {\$h} 1; close \$h; sleep 300" );
        for ( 1 .. 600 ) { last if -e $ready; select undef, undef, undef, 0.05 }
        ok( $tok && $gone && -e $ready && kill( 0, $holder ),
            'arbiter premise: holder flocked the arbiter over an own dead record' );
        my $began = Time::HiRes::time();
        my ( @warnings, $timed_out );
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            local $SIG{ALRM} = sub { $timed_out = 1; die "arbiter stop hang\n" };
            alarm 25;
            eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
            alarm 0;
        }
        my $elapsed = Time::HiRes::time() - $began;
        is( _slurp($lock), "$dead $tok\n",
            'arbiter held: the stop clears nothing without the arbiter' )
          or diag "elapsed=$elapsed holder=$holder dead=$dead";
        ok( !$timed_out && $elapsed < 30, 'arbiter held: the stop stays bounded, never a hang' )
          or diag "elapsed=$elapsed timed_out=$timed_out";
        # Loud, Ryan ruling: the skip names the arbiter and
        # that the record was not cleared. Substance, in
        # either order, never a bare silent return.
        my $said = join '', @warnings;
        ok( $said =~ /arbiter/i
              && $said =~ /not cleared|left standing|nothing (?:was )?cleared|skipp|refus|held|busy|unavailable/i,
            'arbiter held: the skip is loud, naming the arbiter and the uncleared record' )
          or diag "warnings=[$said]";
        # Ended, zombie included, is the release: the holder's
        # descriptors close at its death. A holder still live
        # inside the bound must never reach the contender's
        # blocking flock, or staging hangs the file instead
        # of redding this cell.
        kill 'KILL', $holder;
        my $released = _gone_inside( 30, $holder );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ($claim) = $released
          ? eval { _runner( [ $^X, '-e', '1' ] )->_take_instance_lock } : ();
        ok( $claim,
            'arbiter released: the standing dead record never latches the next contender' )
          or diag "record=[", _slurp($lock), "] dead=$dead released=$released err=$@";
        close $claim if $claim;
    }
    {    # successor under held arbiter (Nora attack)
        my ( $dir, $lock, $w, $dead, $tok ) = $stage->();
        my $succ = $sleeper->('sleep 300');
        my $r = eval { Developer::Dashboard::GoRoutine::process_row($succ) };
        my $stok = $r ? $r->{start_token} : undef;
        $put->( $w->{worker}, "$succ dead-worker-token\n" );
        $put->( $lock, "$succ $stok\n" );
        my $ready = File::Spec->catfile( $dir, 'held2' );
        my $holder = $sleeper->(
            "open my \$a,'>>','$lock-arbiter' or die; flock(\$a,2) or die; "
          . "open my \$h,'>','$ready'; print {\$h} 1; close \$h; sleep 300" );
        for ( 1 .. 600 ) { last if -e $ready; select undef, undef, undef, 0.05 }
        ok( $stok && $stok ne 'dead-worker-token' && -e $ready && kill( 0, $succ ),
            'arbiter successor premise: live successor, own token, arbiter held' );
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
            local $SIG{__WARN__} = sub { };
            eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
        }
        is( _slurp($lock), "$succ $stok\n",
            'arbiter held: a successor record stands byte-identical, no expiry road clears it' );
        kill 'KILL', $holder;
        my $released = _gone_inside( 30, $holder );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ($claim) = $released
          ? eval { _runner( [ $^X, '-e', '1' ] )->_take_instance_lock } : ();
        ok( $released && !$claim,
            'arbiter held successor: the contender yields, no duplicate menu' )
          or diag "record=[", _slurp($lock), "] succ=$succ released=$released";
        close $claim if $claim;
        kill 'KILL', $succ;
    }
    {    # free control
        my ( $dir, $lock, $w, $dead, $tok, $gone ) = $stage->();
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
        ok( $tok && $gone && !-e $lock,
            'arbiter free: the own token-matched record is cleared as now' )
          or diag "record=[", _slurp($lock), "] dead=$dead truly_gone=$gone token=",
          $tok ? 'captured' : 'none';
    }
}

# Rollback claim identity (551 hostile seat 2, Ryan ruling
# 20 Dec 2026): _clear_own_claim cleared on the pid alone
# under the arbiter, the Hugo L1 successor class in the
# rollback road - a successor at the reaped worker's pid,
# a tokenless record, or a marker carrying another token
# was cleared as this start's own. Proven token only where
# tokens exist (menu_pid_token stands captured at spawn,
# the spawner's own token is readable); the none-token
# platform keeps its pid clear, or every rollback latches
# there. The arbiter wait was unbounded too: a held arbiter
# must skip bounded and loud, clearing nothing, the Q4
# shape. The stop road's spawning arm carried the same
# pid-only clear and is pinned beside it. Direct staging:
# a pid recycle cannot be ordered, so the live successor
# stands at the noted pid with its own real token.
SKIP: {
    skip 'rollback claim cells need POSIX flock and tokens', 51
      if $^O eq 'MSWin32' || _runner( [ $^X, '-e', '1' ] )->_token_mode eq 'none';
    my $sleeper = sub {
        open my $pipe, '-|', '/bin/sh', '-c',
          '"$0" -e "$1" >/dev/null 2>&1 & echo $!', $^X, $_[0] or return undef;
        my $pid = <$pipe>; chomp $pid; close $pipe; return $pid;
    };
    my $put = sub { open my $fh, '>', $_[0] or die $!; print {$fh} $_[1]; close $fh };
    my $token_of = sub {
        my $r = eval { Developer::Dashboard::GoRoutine::process_row( $_[0] ) };
        return $r ? $r->{start_token} : undef;
    };
    my $succ = $sleeper->('sleep 300');
    my $stok = $token_of->($succ);
    my $own  = $token_of->($$);
    ok( $stok && $own && $stok ne 'dead-worker-token' && kill( 0, $succ ),
        'rollback premise: live successor and spawner tokens captured' );
    my $clear = sub {
        my ( $text, $pid, $token, $mode ) = @_;
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        $put->( $lock, $text );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $r = _runner( [ $^X, '-e', '1' ] );
        $r->{menu_pid}       = $pid;
        $r->{menu_pid_token} = $token;
        $r->{_token_mode}    = $mode if $mode;
        $r->_clear_own_claim($pid);
        return ( $dir, $lock );
    };
    {    # successor at the worker pid, then no duplicate
        my ( $dir, $lock ) = $clear->( "$succ $stok\n", $succ, 'dead-worker-token' );
        is( _slurp($lock), "$succ $stok\n",
            'rollback: a successor record at the worker pid stands byte-identical' );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my ($claim) = eval { _runner( [ $^X, '-e', '1' ] )->_take_instance_lock };
        ok( !$claim, 'rollback successor: the contender yields, no duplicate menu' )
          or diag "record=[", _slurp($lock), "] succ=$succ";
        close $claim if $claim;
    }
    my ( undef, $l ) = $clear->( "$succ\n", $succ, 'dead-worker-token' );
    is( _slurp($l), "$succ\n", 'rollback: a tokenless record clears nothing' );
    ( undef, $l ) = $clear->( "$succ $stok\n", $succ, undef );
    is( _slurp($l), "$succ $stok\n",
        'rollback: no captured worker token clears nothing' );
    ( undef, $l ) = $clear->( "spawning $$ wrong-spawner-token\n", $succ, 'dead-worker-token' );
    is( _slurp($l), "spawning $$ wrong-spawner-token\n",
        'rollback: a spawning marker with another token stands' );
    ( undef, $l ) = $clear->( "spawning $$\n", $succ, 'dead-worker-token' );
    is( _slurp($l), "spawning $$\n",
        'rollback: a tokenless spawning marker stands where tokens exist' );
    ( undef, $l ) = $clear->( "$$ $own\n", $succ, 'dead-worker-token' );
    is( _slurp($l), "$$ $own\n", 'rollback: a foreign record stands byte-identical' );
    ( undef, $l ) = $clear->( "not-a-record\n", $succ, 'dead-worker-token' );
    is( _slurp($l), "not-a-record\n", 'rollback: a malformed record stands untouched' );
    {    # own controls: over-refusal judged
        my $dead = $sleeper->('sleep 300');
        my $dtok = $token_of->($dead);
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        ( undef, $l ) = $clear->( "$dead $dtok\n", $dead, $dtok );
        ok( $dtok && $gone && _slurp($l) eq '',
            'rollback: the own token-matched record still clears' )
          or diag "dead=$dead truly_gone=$gone token=",
          $dtok ? 'captured' : 'none', " left=[", _slurp($l), ']';
    }
    ( undef, $l ) = $clear->( "spawning $$ $own\n", $succ, 'dead-worker-token' );
    is( _slurp($l), '', 'rollback: the own spawning marker still clears' );
    ( undef, $l ) = $clear->( "$succ\n", $succ, undef, 'none' );
    is( _slurp($l), '', 'rollback none-token: the own pid record still clears' );
    ( undef, $l ) = $clear->( "spawning $$\n", $succ, undef, 'none' );
    is( _slurp($l), '', 'rollback none-token: the own marker still clears' );
    {    # stop road, same spawning shape
        my $worker = $sleeper->('sleep 300');
        my $wtok   = $token_of->($worker);
        my $dir    = tempdir( CLEANUP => 1 );
        my $lock   = File::Spec->catfile( $dir, 'menu.lock' );
        $put->( $lock, "spawning $$ wrong-spawner-token\n" );
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
        my $r = _runner( [ $^X, '-e', '1' ] );
        $r->{menu_pid} = $worker; $r->{menu_pid_token} = $wtok;
        $r->{_instance_record} = [ $worker, $wtok, undef ];
        my $stopped = $r->stop;
        ok( $wtok && $stopped,
            'stop premise: the proven worker shutdown confirmed' )
          or diag "worker=$worker stopped=", $stopped // 'undef',
          ' token=', $wtok ? 'captured' : 'none';
        is( _slurp($lock), "spawning $$ wrong-spawner-token\n",
            'stop: a spawning marker with another token stands' );
        kill 'KILL', $worker;
    }
    {    # stop marker controls (Faye attack 20 Dec 2026):
         # refusing every spawning marker would green 399
        my $stop_marker = sub {
            my ( $text, $mode ) = @_;
            my $worker = $sleeper->('sleep 300');
            my $wtok   = $token_of->($worker);
            my $dir    = tempdir( CLEANUP => 1 );
            my $lock   = File::Spec->catfile( $dir, 'menu.lock' );
            $put->( $lock, $text );
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
            my $r = _runner( [ $^X, '-e', '1' ] );
            $r->{menu_pid} = $worker;
            $r->{menu_pid_token} = $mode ? undef : $wtok;
            $r->{_token_mode} = $mode if $mode;
            $r->{_instance_record} = [ $worker, $mode ? undef : $wtok, undef ];
            my $gone;
            if ($mode) {    # none-token: censused while live, then ended
                $r->{_census_pid} = $worker; $r->{_census_family} = [];
                kill 'KILL', $worker;
                # Truly not running, never zombie-as-gone: stop
                # judges process_running, and a worker init has
                # not reaped yet reads running and unproven
                # there, so the shutdown stood unconfirmed and
                # this control redded for staging, not for the
                # marker (Faye re-attack, 20 Dec 2026).
                $gone = _not_running_inside( 30, $worker );
            }
            my $stopped = $r->stop;
            kill 'KILL', $worker;
            return { worker => $worker, wtok => $wtok, gone => $gone,
                     stopped => $stopped, left => _slurp($lock) };
        };
        my $cell_diag = sub {
            my ($c) = @_;
            return "worker=$c->{worker} token="
              . ( $c->{wtok} ? 'captured' : 'none' )
              . ' truly_gone=' . ( $c->{gone} // 'n/a' )
              . ' stopped=' . ( $c->{stopped} // 'undef' )
              . " left=[$c->{left}]";
        };
        my $c = $stop_marker->("spawning $$ $own\n");
        ok( $c->{wtok}, 'stop own marker premise: worker token captured' )
          or diag $cell_diag->($c);
        ok( $c->{stopped} && $c->{left} eq '',
            'stop: the own spawning marker still clears' )
          or diag $cell_diag->($c);
        $c = $stop_marker->("spawning $$\n");
        ok( $c->{wtok}, 'stop tokenless marker premise: worker token captured' )
          or diag $cell_diag->($c);
        ok( $c->{stopped} && $c->{left} eq "spawning $$\n",
            'stop: a tokenless spawning marker stands where tokens exist' )
          or diag $cell_diag->($c);
        $c = $stop_marker->( "spawning $$\n", 'none' );
        ok( $c->{wtok}, 'stop none-token premise: worker token captured while live' )
          or diag $cell_diag->($c);
        ok( $c->{gone},
            'stop none-token premise: worker truly not running inside '
              . '30 seconds, no zombie for the shutdown to judge' )
          or diag $cell_diag->($c);
        ok( $c->{stopped} && $c->{left} eq '',
            'stop none-token: the own marker still clears' )
          or diag $cell_diag->($c);
    }
    {    # A worker can end after the family was named but
         # before TERM. Its already identified helper still
         # has to be stopped and confirmed before success.
        my $worker = $sleeper->('sleep 300');
        my $worker_token = $token_of->($worker);
        my $helper = $sleeper->('sleep 300');
        my $helper_token = $token_of->($helper);
        my $dir = tempdir( CLEANUP => 1 );
        my $file = File::Spec->catfile( $dir, 'worker' );
        $put->( $file, "$worker $worker_token\n" );
        $put->( $file . '.family', "$helper $helper_token\n" );
        my $r = _runner( [ $^X, '-e', '1' ] );
        my $closed_worker;
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_close_worker_family =
          sub {
            my ( $self, $pid ) = @_;
            kill 'KILL', $pid;
            $closed_worker = _not_running_inside( 5, $pid );
            return ( [ { pid => $helper, start_token => $helper_token } ], 'unclosed' );
          };
        ok( $worker_token && $helper_token && kill( 0, $worker ) && kill( 0, $helper ),
            'orphan family premise: worker and identified helper stand' );
        my $result = eval { $r->_end_own_orphan($file) };
        ok( $closed_worker && $result,
            'orphan family: worker gone before TERM still completes the named-family stop' )
          or diag "worker_gone=$closed_worker result=" . ( $result // 'undef' );
        ok( $r->_member_gone($helper),
            'orphan family: success leaves no identified helper running' )
          or diag "helper $helper still stands";
        kill 'KILL', $helper if kill 0, $helper;
    }
    {    # A dead worker does not make an unconfirmed helper
         # family cleanup safe to forget: retain its items file
         # so the next watcher can retry and diagnose it.
        my $worker = $sleeper->('sleep 300');
        my $worker_token = $token_of->($worker);
        my $helper = $sleeper->('sleep 300');
        my $helper_token = $token_of->($helper);
        my $dir = tempdir( CLEANUP => 1 );
        my $file = File::Spec->catfile( $dir, 'worker' );
        my $items_note = $file . '.items';
        my $items = File::Spec->catfile( $dir, 'native-items' );
        $put->( $file, "$worker $worker_token\n" );
        $put->( $file . '.family', "$helper $helper_token\n" );
        $put->( $items_note, "$items\n" );
        $put->( $items, "native menu artifact\n" );
        my $r = _runner( [ $^X, '-e', '1' ] );
        kill 'KILL', $worker;
        my $worker_gone = _not_running_inside( 5, $worker );
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_family_gone_within
          = sub { return 0 };
        my $result = eval { $r->_end_own_orphan($file) };
        ok( $worker_gone && $helper_token,
            'unconfirmed family cleanup premise: worker ended and helper identity was saved' );
        ok( !$result && -e $items,
            'unconfirmed family cleanup: cleanup refusal retains the items record for retry' )
          or diag 'result=' . ( $result // 'undef' ) . ' items=' . ( -e $items ? 'present' : 'missing' );
        kill 'KILL', $helper if kill 0, $helper;
        eval { Developer::Dashboard::GoRoutine::wait_process($worker) };
        eval { Developer::Dashboard::GoRoutine::wait_process($helper) };
    }
    {    # If the worker is reaped between family census and
         # TERM, the already named helper still needs cleanup.
        my $worker = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 300' ], {} );
        my $worker_row = eval { Developer::Dashboard::GoRoutine::process_row($worker) };
        my $worker_token = $worker_row ? $worker_row->{start_token} : undef;
        my $helper = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 300' ], {} );
        my $helper_row = eval { Developer::Dashboard::GoRoutine::process_row($helper) };
        my $helper_token = $helper_row ? $helper_row->{start_token} : undef;
        my $dir = tempdir( CLEANUP => 1 );
        my $file = File::Spec->catfile( $dir, 'worker' );
        $put->( $file, "$worker $worker_token\n" );
        $put->( $file . '.family', "$helper $helper_token\n" );
        my $r = _runner( [ $^X, '-e', '1' ] );
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_close_worker_family
          = sub {
              return ( [ { pid => $helper, start_token => $helper_token } ], 'closed' );
          };
        local *Developer::Dashboard::SystemMenu::Runner::_signal_worker
          = sub {
              my ( $self, $pid, $signal ) = @_;
              return 0 if $signal ne 'TERM';
              kill 'KILL', $pid;
              Developer::Dashboard::GoRoutine::wait_process($pid);
              return 0;
          };
        my $result = eval { $r->_end_own_orphan($file) };
        ok( $worker_token && $helper_token,
            'pre-TERM family premise: worker and helper identities are captured' );
        ok( $result && $r->_member_gone($helper),
            'pre-TERM family: a reaped worker does not leave its named helper standing' )
          or diag 'result=' . ( $result // 'undef' )
            . ' helper=' . ( $r->_member_gone($helper) ? 'gone' : 'standing' );
        kill 'KILL', $worker if kill 0, $worker;
        kill 'KILL', $helper if kill 0, $helper;
        eval { Developer::Dashboard::GoRoutine::wait_process($worker) };
        eval { Developer::Dashboard::GoRoutine::wait_process($helper) };
    }
    {    # The late KILL path must keep the retry record when
         # family disappearance cannot be confirmed.
        my $worker = $sleeper->('sleep 300');
        my $worker_token = $token_of->($worker);
        my $helper = $sleeper->('sleep 300');
        my $helper_token = $token_of->($helper);
        my $dir = tempdir( CLEANUP => 1 );
        my $file = File::Spec->catfile( $dir, 'worker' );
        my $items_note = $file . '.items';
        my $items = File::Spec->catfile( $dir, 'native-items' );
        $put->( $file, "$worker $worker_token\n" );
        $put->( $file . '.family', "$helper $helper_token\n" );
        $put->( $items_note, "$items\n" );
        $put->( $items, "native menu artifact\n" );
        my $r = _runner( [ $^X, '-e', '1' ] );
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_close_worker_family
          = sub {
              return ( [ { pid => $helper, start_token => $helper_token } ], 'closed' );
          };
        local *Developer::Dashboard::SystemMenu::Runner::_family_gone_within
          = sub { return 0 };
        my $result = eval { $r->_end_own_orphan($file) };
        ok( $worker_token && $helper_token,
            'late KILL refusal premise: worker and named helper tokens were captured' );
        ok( !$result && -e $items,
            'late KILL refusal: unconfirmed helper cleanup retains items for retry' )
          or diag 'result=' . ( $result // 'undef' ) . ' items=' . ( -e $items ? 'present' : 'missing' );
        kill 'KILL', $worker if kill 0, $worker;
        kill 'KILL', $helper if kill 0, $helper;
        eval { Developer::Dashboard::GoRoutine::wait_process($worker) };
        eval { Developer::Dashboard::GoRoutine::wait_process($helper) };
    }
    {    # A live worker after the final bounded wait is not a successful cleanup.
        my $worker = $sleeper->('sleep 300');
        my $worker_token = $token_of->($worker);
        my $dir = tempdir( CLEANUP => 1 );
        my $file = File::Spec->catfile( $dir, 'worker' );
        my $items_note = $file . '.items';
        my $items = File::Spec->catfile( $dir, 'native-items' );
        $put->( $file, "$worker $worker_token\n" );
        $put->( $items_note, "$items\n" );
        $put->( $items, "native menu artifact\n" );
        my $r = _runner( [ $^X, '-e', '1' ] );
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_close_worker_family
          = sub { return ( [], 'closed' ) };
        local *Developer::Dashboard::SystemMenu::Runner::_signal_worker
          = sub { return 1 };
        my $result = eval { $r->_end_own_orphan($file) };
        ok( $worker_token && Developer::Dashboard::GoRoutine::process_running($worker),
            'orphan final-wait premise: the identity-proven worker remains live' );
        ok( !$result && -e $items,
            'orphan final-wait refusal: live worker retains its items for retry' )
          or diag 'result=' . ( $result // 'undef' ) . ' items=' . ( -e $items ? 'present' : 'missing' );
        kill 'KILL', $worker if kill 0, $worker;
        _not_running_inside( 10, $worker );
    }
    {    # The monitor must invalidate a predecessor's successful
         # shutdown verdict before a replacement can be published.
        my $dir = tempdir( CLEANUP => 1 );
        my %state = map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(verdict worker watcher shutdown stopping_file);
        $state{state} = File::Spec->catfile( $dir, 'state.json' );
        $state{config} = { collectors => [] };
        $state{platform} = 'macos';
        $state{worker_command} = [ $^X, '-e', '1' ];
        $state{indicators} = [];
        $state{service} = $$;
        $put->( $state{watcher}, "99999999 stale-token\n" );
        $put->( $state{shutdown}, "0\n" );
        $put->( $state{state}, JSON::XS->new->canonical->encode( \%state ) );
        my $report = File::Spec->catfile( $dir, 'shutdown-before-spawn' );
        my $ready = File::Spec->catfile( $dir, 'monitor-ready' );
        my $script = _write( File::Spec->catfile( $dir, 'monitor.pl' ), <<'MONITOR' );
use strict; use warnings;
require Developer::Dashboard::SystemMenu::Runner;
my ( $state_path, $shutdown_path, $report, $ready_path ) = @ARGV;
open my $ready, '>', $ready_path or die "write monitor ready: $!";
close $ready or die "close monitor ready: $!";
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    my $text = Developer::Dashboard::SystemMenu::Runner::_watch_state_read($shutdown_path);
    Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
        $report, defined $text ? $text : "<missing>\n"
    ) or die "publish $report: state write failed\n";
    return $$;
};
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
MONITOR
        my @inc = map { "-I$_" } grep { !ref && length } @INC;
        my $monitor = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $script, $state{state}, $state{shutdown}, $report, $ready ], {} );
        my $ready_until = Time::HiRes::time() + 30;
        select undef, undef, undef, 0.05
          while !-e $ready && Time::HiRes::time() < $ready_until;
        ok( -e $ready, 'stale shutdown: monitor module loads before replacement deadline' );
        my $until = Time::HiRes::time() + 10;
        select undef, undef, undef, 0.05
          while !-e $report && Time::HiRes::time() < $until;
        my $at_spawn = -e $report ? _slurp($report) : '<no spawn report>';
        $put->( $state{stopping_file}, "stopping\n" );
        my $ended = _gone_inside( 10, $monitor );
        ok( -e $report,
            'stale shutdown premise: the monitor reached replacement publication' )
          or diag "monitor report: $at_spawn";
        isnt( $at_spawn, "0\n",
            'stale shutdown: an old success is invalidated before replacement publication' )
          or diag 'shutdown verdict at spawn: ' . $at_spawn;
        ok( $ended,
            'stale shutdown cleanup: monitor exits on the stopping marker' )
          or diag "monitor $monitor still stands";
        kill 'KILL', $monitor if !$ended;
        eval { Developer::Dashboard::GoRoutine::wait_process($monitor) };
    }
    {    # held arbiter, own and successor, in children so a
         # blocking flock reds inside a bound
        my $script_dir = tempdir( CLEANUP => 1 );
        my $script = _write( File::Spec->catfile( $script_dir, 'clear.pl' ), <<'CHILD' );
use strict; use warnings;
{ package Local::Menu551Store;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) } }
require Developer::Dashboard::SystemMenu::Runner;
my ( $lock, $pid, $token, $done ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
my $r = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [ { name => 'build',
        indicator => { macmenu => 1, icon => 'B' } } ] },
    platform => 'macos', store => Local::Menu551Store->new,
    worker_command => [ $^X, '-e', '1' ] );
$r->{menu_pid} = $pid; $r->{menu_pid_token} = $token;
$r->_clear_own_claim($pid);
open my $fh, '>', $done or die $!; print {$fh} "done\n"; close $fh;
CHILD
        my $held = sub {
            my ( $text, $pid, $token ) = @_;
            my $dir  = tempdir( CLEANUP => 1 );
            my $lock = File::Spec->catfile( $dir, 'menu.lock' );
            $put->( $lock, $text );
            my $ready = File::Spec->catfile( $dir, 'held' );
            my $holder = $sleeper->(
                "open my \$a,'>>','$lock-arbiter' or die; flock(\$a,2) or die; "
              . "open my \$h,'>','$ready'; print {\$h} 1; close \$h; sleep 300" );
            for ( 1 .. 600 ) { last if -e $ready; select undef, undef, undef, 0.05 }
            my $done = File::Spec->catfile( $dir, 'done' );
            my $err  = File::Spec->catfile( $dir, 'err' );
            my @inc  = map { "-I$_" } grep { !ref && length } @INC;
            local $ENV{ERR551} = $err;
            open my $pipe, '-|', '/bin/sh', '-c',
              '"$@" > /dev/null 2> "$ERR551" & echo $!',
              'sh', $^X, @inc, $script, $lock, $pid, $token, $done
              or die $!;
            my $child = <$pipe>; chomp $child; close $pipe;
            my $until = Time::HiRes::time() + 30;
            select undef, undef, undef, 0.1
              while !-e $done && Time::HiRes::time() < $until;
            my $finished = -e $done ? 1 : 0;
            kill 'KILL', $child if !$finished;
            my $said = _slurp($err);
            kill 'KILL', $holder;
            return ( $finished, _slurp($lock), $said, -e $ready ? 1 : 0 );
        };
        my $dead = $sleeper->('sleep 300');
        my $dtok = $token_of->($dead);
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        my ( $fin, $stood, $said, $was_held ) = $held->( "$dead $dtok\n", $dead, $dtok );
        ok( $dtok && $gone && $was_held,
            'rollback held premise: arbiter held over the own record' )
          or diag "dead=$dead truly_gone=$gone was_held=$was_held token=",
          $dtok ? 'captured' : 'none';
        ok( $fin, 'rollback held: the clear stays bounded, never a blocking flock' )
          or diag "finished=$fin warnings=[$said]";
        is( $stood, "$dead $dtok\n", 'rollback held: nothing cleared without the arbiter' );
        ok( $said =~ /arbiter/i
              && $said =~ /not cleared|left standing|nothing (?:was )?cleared|skipp|refus|held|busy|unavailable/i,
            'rollback held: the skip is loud, naming the arbiter' )
          or diag "warnings=[$said]";
        ( $fin, $stood, $said, $was_held ) =
          $held->( "$succ $stok\n", $succ, 'dead-worker-token' );
        ok( $fin, 'rollback held successor: bounded' )
          or diag "finished=$fin was_held=$was_held warnings=[$said]";
        is( $stood, "$succ $stok\n",
            'rollback held successor: byte-identical, no expiry road clears it' );
        ok( $said =~ /arbiter/i, 'rollback held successor: loud' )
          or diag "warnings=[$said]";
    }
    {    # held arbiter at Runner->stop itself (Faye): the
         # unbounded flock inside stop's eval hung service stop
         # for ever; bounding only rollback would green the file
        my $dir0 = tempdir( CLEANUP => 1 );
        my $script = _write( File::Spec->catfile( $dir0, 'stop.pl' ), <<'CHILD' );
use strict; use warnings;
{ package Local::Menu551Store2;
  sub new { bless {}, shift }
  sub list_indicators { return ( { name => 'build', icon => 'B', status => 'ok' } ) } }
require Developer::Dashboard::SystemMenu::Runner;
my ( $lock, $pid, $token, $done ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
my $r = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [ { name => 'build',
        indicator => { macmenu => 1, icon => 'B' } } ] },
    platform => 'macos', store => Local::Menu551Store2->new,
    worker_command => [ $^X, '-e', '1' ] );
$r->{menu_pid} = $pid; $r->{menu_pid_token} = $token;
$r->{_instance_record} = [ $pid, $token, undef ];
$r->stop;
open my $fh, '>', $done or die $!; print {$fh} "done\n"; close $fh;
CHILD
        my $dead = $sleeper->('sleep 300');
        my $dtok = $token_of->($dead);
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        $put->( $lock, "$dead $dtok\n" );
        my $ready = File::Spec->catfile( $dir, 'held' );
        my $holder = $sleeper->(
            "open my \$a,'>>','$lock-arbiter' or die; flock(\$a,2) or die; "
          . "open my \$h,'>','$ready'; print {\$h} 1; close \$h; sleep 300" );
        for ( 1 .. 600 ) { last if -e $ready; select undef, undef, undef, 0.05 }
        ok( $dtok && -e $ready, 'stop held premise: arbiter held over the own record' )
          or diag "worker=$dead held=", -e $ready ? 1 : 0, ' token=',
          $dtok ? 'captured' : 'none';
        my $done = File::Spec->catfile( $dir, 'done' );
        my $err  = File::Spec->catfile( $dir, 'err' );
        my @inc  = map { "-I$_" } grep { !ref && length } @INC;
        local $ENV{ERR551} = $err;
        open my $pipe, '-|', '/bin/sh', '-c',
          '"$@" > /dev/null 2> "$ERR551" & echo $!',
          'sh', $^X, @inc, $script, $lock, $dead, $dtok, $done or die $!;
        my $child = <$pipe>; chomp $child; close $pipe;
        my $until = Time::HiRes::time() + 30;
        select undef, undef, undef, 0.1 while !-e $done && Time::HiRes::time() < $until;
        my $fin = -e $done ? 1 : 0;
        kill 'KILL', $child if !$fin;
        my $said = _slurp($err);
        kill 'KILL', $holder, $dead;
        ok( $fin, 'stop held: stop stays bounded, never a blocking flock' )
          or diag "finished=$fin warnings=[$said]";
        is( _slurp($lock), "$dead $dtok\n",
            'stop held: nothing cleared without the arbiter' );
        ok( $said =~ /arbiter/i
              && $said =~ /not cleared|left standing|nothing (?:was )?cleared|skipp|refus|held|busy|unavailable/i,
            'stop held: the skip is loud, naming the arbiter' )
          or diag "warnings=[$said]";
    }
    {    # arbiter unopenable, not only held (hostile
         # a0dea4576): open failure skipped the clear in
         # silence, against the loud-skip ruling; a directory
         # at the arbiter path stages it for real
        # Loud substance, as the held cells: the arbiter and
        # the uncleared skip, honest open-failure wording in
        # the alternation so it is never false-red.
        my $loud = sub {
            my $said = join '', @_;
            return $said =~ /arbiter/i
              && $said =~ /not cleared|left standing|nothing (?:was )?cleared|skipp|refus|held|busy|unavailable|unopenable|could not|open/i;
        };
        my $dir  = tempdir( CLEANUP => 1 );
        my $lock = File::Spec->catfile( $dir, 'menu.lock' );
        $put->( $lock, "$succ $stok\n" );
        mkdir "$lock-arbiter" or die $!;
        my @w;
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
            local $SIG{__WARN__} = sub { push @w, @_ };
            my $r = _runner( [ $^X, '-e', '1' ] );
            $r->{menu_pid} = $succ; $r->{menu_pid_token} = $stok;
            $r->_clear_own_claim($succ);
        }
        is( _slurp($lock), "$succ $stok\n",
            'arbiter unopenable rollback: nothing cleared without it' );
        ok( $loud->(@w),
            'arbiter unopenable rollback: the skip is loud, naming the arbiter' )
          or diag "warnings=[@w]";
        my $worker = $sleeper->('sleep 300');
        my $wtok   = $token_of->($worker);
        my $dir2   = tempdir( CLEANUP => 1 );
        my $lock2  = File::Spec->catfile( $dir2, 'menu.lock' );
        $put->( $lock2, "$worker $wtok\n" );
        mkdir "$lock2-arbiter" or die $!;
        @w = ();
        my $stopped;
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock2;
            local $SIG{__WARN__} = sub { push @w, @_ };
            my $r = _runner( [ $^X, '-e', '1' ] );
            $r->{menu_pid} = $worker; $r->{menu_pid_token} = $wtok;
            $r->{_instance_record} = [ $worker, $wtok, undef ];
            $stopped = $r->stop;
        }
        ok( $wtok && !defined $stopped,
            'arbiter unopenable stop: never success to the failure caller' )
          or diag "stopped=", $stopped // 'undef', " warnings=[@w]";
        is( _slurp($lock2), "$worker $wtok\n",
            'arbiter unopenable stop: the own record stands uncleared' );
        ok( $loud->(@w),
            'arbiter unopenable stop: loud, naming the arbiter' )
          or diag "warnings=[@w]";
        kill 'KILL', $worker;
        # Third caller (Faye): _stop_watcher's clear, inside
        # its eval. A caller-only warning in rollback and stop
        # would green the cells above while this road stayed
        # silent with the record standing. The held-arbiter
        # staging, the holder swapped for a directory; the
        # verdict is not dictated, loud and standing is the
        # ruling (a dead record is the next contender's).
        my $dead = $sleeper->('sleep 300');
        my $dtok = $token_of->($dead);
        kill 'KILL', $dead;
        my $gone = _not_running_inside( 30, $dead );
        my $dir3 = tempdir( CLEANUP => 1 );
        my $lock3 = File::Spec->catfile( $dir3, 'menu.lock' );
        my $watch_dir = File::Spec->catdir( $dir3, 'watch' );
        mkdir $watch_dir or die $!;
        my $w = { dir => $watch_dir, monitor => undef,
            map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
              qw(state verdict worker watcher shutdown) };
        $w->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
        $put->( $w->{shutdown}, "0\n" );
        $put->( $w->{worker}, "$dead $dtok\n" );
        $put->( $lock3, "$dead $dtok\n" );
        mkdir "$lock3-arbiter" or die $!;
        ok( $dtok && $gone && -d "$lock3-arbiter",
            'arbiter unopenable watcher premise: own dead record, arbiter a directory' )
          or diag "dead=$dead truly_gone=$gone token=",
          $dtok ? 'captured' : 'none';
        @w = ();
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock3;
            local $SIG{__WARN__} = sub { push @w, @_ };
            eval { _runner( [ $^X, '-e', '1' ] )->_stop_watcher($w) };
        }
        is( _slurp($lock3), "$dead $dtok\n",
            'arbiter unopenable watcher: the own record stands byte-identical' );
        ok( $loud->(@w),
            'arbiter unopenable watcher: loud, naming the arbiter' )
          or diag "warnings=[@w]";
        # The directory cells can be answered by a non-regular
        # pre-check alone, leaving the real open failure silent
        # again (hostile 8007448d): a dangling symlink into a
        # missing directory reaches open itself and fails it.
        # A fifo must refuse bounded, never hang the road, and
        # a symlink to a regular arbiter is no over-refusal.
        my $road = sub {
            my ($setup) = @_;
            my $d = tempdir( CLEANUP => 1 );
            my $l = File::Spec->catfile( $d, 'menu.lock' );
            $put->( $l, "$succ $stok\n" );
            $setup->( $d, $l );
            my @said;
            my $finished = eval {
                local $SIG{ALRM} = sub { die "bounded\n" };
                alarm 15;
                local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $l;
                local $SIG{__WARN__} = sub { push @said, @_ };
                my $r = _runner( [ $^X, '-e', '1' ] );
                $r->{menu_pid} = $succ; $r->{menu_pid_token} = $stok;
                $r->_clear_own_claim($succ);
                alarm 0; 1;
            };
            alarm 0;
            return ( $d, $l, $finished, \@said );
        };
        my ( $d4, $l4, $f4, $w4 ) = $road->( sub {
            symlink( File::Spec->catfile( $_[0], 'missing', 'arbiter' ),
                "$_[1]-arbiter" ) or die $! } );
        ok( -l "$l4-arbiter" && !-e "$l4-arbiter" && $f4,
            'arbiter open failure premise: dangling into a missing directory' );
        is( _slurp($l4), "$succ $stok\n",
            'arbiter open failure: nothing cleared without it' );
        ok( $loud->(@$w4),
            'arbiter open failure: loud, naming the arbiter' )
          or diag "warnings=[@$w4]";
        require POSIX;
        my ( $d5, $l5, $f5, $w5 ) = $road->( sub {
            POSIX::mkfifo( "$_[1]-arbiter", 0600 ) or die $! } );
        ok( -p "$l5-arbiter" && $f5,
            'arbiter fifo: bounded, never a hang' );
        is( _slurp($l5), "$succ $stok\n",
            'arbiter fifo: nothing cleared without it' );
        ok( $loud->(@$w5), 'arbiter fifo: loud, naming the arbiter' )
          or diag "warnings=[@$w5]";
        my ( $d6, $l6, $f6, $w6 ) = $road->( sub {
            my $real = File::Spec->catfile( $_[0], 'real-arbiter' );
            $put->( $real, '' );
            symlink( $real, "$_[1]-arbiter" ) or die $! } );
        ok( $f6 && _slurp($l6) eq '',
            'arbiter symlink to regular: own record still clears' )
          or diag "record=[", _slurp($l6), "] warnings=[@$w6]";
    }
    kill 'KILL', $succ;
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my $watch_dir = File::Spec->catdir( $dir, 'watch' );
    mkdir $watch_dir or die "mkdir $watch_dir: $!";
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my $dead = 2147483000;
    my $w = {
        dir => $watch_dir,
        map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
          qw(state verdict worker watcher shutdown),
    };
    $w->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
    _write( $w->{worker}, "$dead old-token\n" );
    _write( $w->{shutdown}, "0\n" );
    _write( $w->{watcher}, "\n" );
    _write( $w->{state}, "state\n" );
    _write( $lock, "$dead old-token\n" );
    my $runner = _runner( [ $^X, '-e', '1' ] );
    $runner->{_token_mode} = 'none';
    my ( $result, $stderr );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_remove_instance_record = sub {
            print STDERR "record removal denied by fixture\n";
            return 0;
        };
        ( undef, $stderr ) = capture {
            $result = $runner->_stop_watcher($w);
        };
    }
    ok( !$result && -e $lock && -e $w->{state},
        'record clear failure refuses stop success and preserves watch state' )
      or diag "result=", defined $result ? $result : 'undef', " record=", -e $lock, " state=", -e $w->{state};
    like( $stderr, qr/record removal denied by fixture/,
        'record clear failure remains visible to the caller' );
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my $watch_dir = File::Spec->catdir( $dir, 'watch' );
    mkdir $watch_dir or die "mkdir $watch_dir: $!";
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    my $dead = 2147483000;
    my $w = {
        dir => $watch_dir,
        map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
          qw(state verdict worker watcher shutdown),
    };
    $w->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
    _write( $w->{worker}, "$dead old-token\n" );
    _write( $w->{shutdown}, "0\n" );
    _write( $w->{watcher}, "\n" );
    _write( $w->{state}, "state\n" );
    _write( $lock, "$dead old-token\n" );
    my $runner = _runner( [ $^X, '-e', '1' ] );
    my ( $result, $stderr );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_take_arbiter_bounded = sub { return };
        ( undef, $stderr ) = capture {
            $result = $runner->_stop_watcher($w);
        };
    }
    ok( !$result && -e $lock && -e $w->{state},
        'arbiter unavailable: stop refuses success and retains watch state' )
      or diag "result=", defined $result ? $result : 'undef', " record=", -e $lock, " state=", -e $w->{state};
    like( $stderr, qr/arbiter/i,
        'arbiter unavailable: refusal is reported with its cause' );
}

SKIP: {
    skip 'direct start/stop lifecycle pin needs POSIX', 4 if $^O eq 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 );
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    my ( $command, $entries ) = _worker_command( $dir, 'standing' );
    my $runner = _runner($command);
    my $first = eval { $runner->start };
    ok( $first && _wait_entries( $entries, 1, 10 ),
        'direct lifecycle premise: start enters one worker' )
      or diag "first=", $first // 'undef', " error=", $@;
    my $stopped = eval { $runner->stop };
    ok( !$@ && $stopped,
        'direct lifecycle: stop confirms the worker ended' )
      or diag "stop=", $stopped // 'undef', " error=", $@;
    ok( !defined $runner->{menu_pid} && !defined $runner->{items_file},
        'direct lifecycle: successful stop clears the runner fields' );
    my $second_error = '';
    my $second = eval { $runner->start };
    $second_error = $@;
    ok( $second && _wait_entries( $entries, 2, 10 ),
        'direct lifecycle: the same runner can start again after stop' )
      or diag "second=", $second // 'undef', " error=$second_error";
    eval { $runner->stop } if $second;
}

SKIP: {
    skip 'active-runner reuse pin needs POSIX', 4 if $^O eq 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK}
      = File::Spec->catfile( $dir, 'menu.lock' );
    my ( $command, $entries ) = _worker_command( $dir, 'standing' );
    my $runner = _runner($command);
    my $first = eval { $runner->start };
    ok( $first && _wait_entries( $entries, 1, 10 ),
        'active-runner reuse premise: direct worker stands' )
      or diag "first=", $first // 'undef', " error=$@";
    my $callback_ran = 0;
    my $run_error = '';
    eval { $runner->run_with( sub { $callback_ran = 1; return 'served' } ) };
    $run_error = $@;
    like( $run_error, qr/already active/,
        'active-runner reuse: run_with rejects a runner already holding a worker' );
    ok( !$callback_ran,
        'active-runner reuse: the callback does not run under an unowned worker' );
    my $stopped = eval { $runner->stop };
    ok( !$@ && $stopped,
        'active-runner reuse: the original worker remains cleanly stoppable' )
      or diag "stop=", $stopped // 'undef', " error=$@";
}

SKIP: {
    skip 'monitor replacement race pin needs POSIX', 8 if $^O eq 'MSWin32';
    my $dir = tempdir( CLEANUP => 1 );
    my %state = (
        config => { collectors => [
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ] }, platform => 'macos',
        worker_command => [ $^X, '-e', 'sleep 300' ],
        indicators => [ { name => 'build', icon => 'B', status => 'ok' } ],
        service => $$,
        map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $state{service_token} = Developer::Dashboard::GoRoutine::process_row($$)->{start_token};
    $state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
    $state{state} = File::Spec->catfile( $dir, 'state.json' );
    my $old = 2147483000;
    _write( $state{watcher}, "$old old-token\n" );
    _write( $state{worker}, "\n" );
    _write( $state{state}, JSON::XS->new->utf8->canonical->encode( \%state ) );
    my $report = File::Spec->catfile( $dir, 'replacement-spawned' );
    my $ready = File::Spec->catfile( $dir, 'monitor-ready' );
    my $script = _write( File::Spec->catfile( $dir, 'monitor-race.pl' ), <<'RACE' );
use strict; use warnings;
my ($state,$report,$ready)=@ARGV;
require Developer::Dashboard::SystemMenu::Runner;
open my $ready_fh, '>', $ready or die "write monitor ready: $!";
close $ready_fh or die "close monitor ready: $!";
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    my $pid=Developer::Dashboard::GoRoutine::spawn(
      [ $^X, '-e', '$SIG{TERM}="IGNORE"; sleep 300' ], {} );
    kill 'STOP',$pid;
    Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
      $report, "$pid\n" ) or die "publish $report: state write failed\n";
    select undef,undef,undef,0.5;
    return $pid;
};
Developer::Dashboard::SystemMenu::Runner->monitor_main($state);
RACE
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $monitor = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $state{state}, $report, $ready ], {} );
    my $ready_until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.05
      while !-e $ready && Time::HiRes::time() < $ready_until;
    my $until = Time::HiRes::time() + 10;
    select undef, undef, undef, 0.05
      while !-e $report && Time::HiRes::time() < $until;
    my ($replacement) = -e $report ? _slurp($report) =~ /\A([0-9]+)/ : ();
    my $monitor_row = eval { Developer::Dashboard::GoRoutine::process_row($monitor) } || {};
    ok( -e $ready && $replacement && kill( 0, $replacement ) && $monitor_row->{start_token},
        'replacement race premise: monitor spawned a stopped replacement before publishing its note' )
      or diag "ready=", -e $ready ? 1 : 0, " replacement=", $replacement // 'undef',
      " report=", -e $report ? _slurp($report) : 'missing';
    my $watch = {
        dir => $dir, monitor => $monitor,
        monitor_token => $monitor_row->{start_token}, pid => $old, pid_token => 'old-token',
        map { $_ => $state{$_} } qw(state verdict worker watcher shutdown stopping_file),
    };
    my $runner = _runner( [ $^X, '-e', '1' ] );
    _write( $state{shutdown}, "0\n" );
    my $stopped = eval { $runner->_stop_watcher($watch) };
    my $stop_error = $@;
    ok( !$stop_error && $stopped,
        'replacement race stop: shutdown joins monitor and replacement' )
      or diag "stop=", $stopped // 'undef', " error=$stop_error";
    my $gone = !$replacement || _gone_inside( 5, $replacement );
    ok( $gone,
        'replacement race: a replacement whose note was pending at stop cannot outlive shutdown' )
      or diag "replacement=$replacement still running";
    if ($replacement) {
        kill 'CONT', $replacement;
        kill 'KILL', $replacement;
    }
    kill 'KILL', $monitor if $monitor && kill 0, $monitor;

    my $retry_dir = tempdir( CLEANUP => 1 );
    my %retry_state = (
        config => { collectors => [] }, platform => 'macos',
        worker_command => [ $^X, '-e', 'sleep 300' ], indicators => [],
        service => $$,
        map { $_ => File::Spec->catfile( $retry_dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $retry_state{stopping_file} = File::Spec->catfile( $retry_dir, 'stopping' );
    $retry_state{state} = File::Spec->catfile( $retry_dir, 'state.json' );
    my $service_row = Developer::Dashboard::GoRoutine::process_row($$);
    $retry_state{service_token} = $service_row->{start_token};
    _write( $retry_state{watcher}, "99999999 stale-token\n" );
    _write( $retry_state{worker}, "\n" );
    _write( $retry_state{shutdown}, "0\n" );
    _write( $retry_state{state}, JSON::XS->new->utf8->canonical->encode( \%retry_state ) );
    my $retry_report = File::Spec->catfile( $retry_dir, 'replacement-note-attempts' );
    my $retry_script = _write( File::Spec->catfile( $retry_dir, 'retry-monitor.pl' ), <<'RETRY' );
use strict; use warnings;
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
my ( $state_path, $report, $watcher_path ) = @ARGV;
my $real_note = \&Developer::Dashboard::SystemMenu::Runner::_note_pid;
my @spawned;
my @prior_gone;
my $attempt = 0;
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    push @prior_gone,
      @spawned ? !Developer::Dashboard::GoRoutine::process_running( $spawned[-1] ) : 1;
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'sleep 300' ], {} );
    push @spawned, $pid;
    return $pid;
};
*Developer::Dashboard::SystemMenu::Runner::_note_pid = sub {
    my ( $path, $pid, $token ) = @_;
    if ( $path eq $watcher_path ) {
        ++$attempt;
        my $report_text = join ' ', $attempt, sprintf( '%.6f', Time::HiRes::time() ),
          $prior_gone[ $attempt - 1 ], @spawned;
        Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
            "$report.$attempt", "$report_text\n"
        ) or die "publish $report: state write failed\n";
        return 0 if $attempt <= 3;
    }
    return $real_note->(@_);
};
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
RETRY
    my @retry_inc = map { "-I$_" } grep { !ref && length } @INC;
    my $retry_monitor = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @retry_inc, $retry_script, $retry_state{state}, $retry_report,
          $retry_state{watcher} ], {} );
    my $retry_until = Time::HiRes::time() + 45;
    my ( @attempts, @attempt_times, @attempt_pids, @prior_gone );
    for my $number ( 1 .. 4 ) {
        my $record = "$retry_report.$number";
        select undef, undef, undef, 0.05
          while !-e $record && Time::HiRes::time() < $retry_until;
        last if !-e $record;
        my ( $attempt, $when, $first_gone, @pids ) = split ' ', _slurp($record);
        push @attempts, $attempt;
        push @attempt_times, $when;
        push @prior_gone, $first_gone;
        @attempt_pids = @pids;
    }
    my @gaps = map { $attempt_times[$_] - $attempt_times[ $_ - 1 ] } 1 .. $#attempt_times;
    my $stop_already_written = -e $retry_state{stopping_file};
    ok( @attempts == 4 && @attempt_pids == 4,
        'replacement note failure: monitor retries three failed identity publications' )
      or diag "attempts=@attempts pids=@attempt_pids";
    ok( @gaps == 3 && $gaps[0] >= 0.8
          && $gaps[1] > $gaps[0] + 0.5
          && $gaps[2] > $gaps[1] + 1.0,
        'replacement note retry: each repeated publication failure uses growing backoff' )
      or diag 'retry gaps: ' . join( ', ', map { sprintf '%.2f', $_ } @gaps );
    ok( @attempt_pids == 4
          && _gone_inside( 10, @attempt_pids[ 0 .. 2 ] )
          && !_gone_inside( 0, $attempt_pids[3] ),
        'replacement note retry: failed children end before one replacement stands' );
    is_deeply( \@prior_gone, [ 1, 1, 1, 1 ],
        'replacement note retry: each prior child ends before the next spawn' );
    ok( !$stop_already_written,
        'replacement note failure: monitor does not turn a retryable note fault into service shutdown' );
    _write( $retry_state{stopping_file}, "stopping\n" );
    my $retry_ended = _gone_inside( 10, $retry_monitor );
    ok( $retry_ended,
        'replacement note retry: monitor exits after an explicit service stop' );
    kill 'KILL', grep { $_ && kill 0, $_ } @attempt_pids;
    kill 'KILL', $retry_monitor if $retry_monitor && kill 0, $retry_monitor;
}

done_testing();

__END__

=head1 NAME

t/1176-issue551-menu-isolation.t - issue 551 pins: menu failure isolated, worker restarted with bounded backoff, reserved root identity, hint and detail capped

=head1 PURPOSE

Pins the optional system menu against investigation 536: a lock
failure that stopped the dashboard before serving, a killed
worker never re-watched, a collector named D2 colliding with
the hardcoded root and taking the whole menu, and unbounded
hover hint and detail recomposed every poll.

=head1 WHY IT EXISTS

Live at master: Runner start dies on the instance record write
inside run_with, so the serving callback never runs; nothing
watches the worker after the start, so its death is permanent
and silent; the summary root is named D2 in the projection and
the refresh, and System::Menu dies on a duplicate menu name;
and _entry_payloads hands the wire the whole capture and a
first line of any length.

=head1 WHEN TO USE

Run it when changing the system menu runner lifecycle, the
summary projection or refresh, the wire payloads, or the menu
item validation.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1176-issue551-menu-isolation.t

The runner cells stage a real fake worker on the lock-path seam
in their own temp directories: a directory at the lock record
path, a worker killed under a live callback, and a worker that
ends two seconds after every entry. The D2 cell projects and
wires a collector named D2 beside an ordinary one and runs the
real System::Menu item build where the XS bundle loads. The
payload cells stage a capture through the collector store
directly, behind any command runner cap, and judge the wire
hint and detail beside an under-cap control.

=head1 WHAT USES IT

The issue 551 TDD cycle: these pins first, then menu failure
isolation, bounded restart, the reserved root identity and
the payload caps, the neighbour set and the branch proof.

=head1 EXAMPLES

The lock record path is a directory: the serving callback
still runs, its result stands, and the menu loss is named on
stderr, where at master the start died and nothing served.

A collector named D2 stands in the menu under its own name,
the root under a reserved identity, and the real item build
accepts the wire whole.

A 302 KB capture wires a detail at the 64 KB order with head,
tail and the true byte count, and a hint at the 500 byte order.

The watcher cells pin the spawned shape Michael ruled on
17 Dec 2026: the product Perl on the Mac is threadless, so
the watch is a process spawned through GoRoutine spawn, no
fork and no go(). The worker records its parent, first and
restarted under one watcher; a killed watcher is restored
under a new watcher, twice, loud, without spin or orphan; and a service killed outright
leaves neither watcher nor worker. Nothing skips on
useithreads, so the threadless Mac leg proves it for real.

Expected state: on the master this file was written against,
the lock, restart, D2 and cap cells fail and every premise,
spin bound and under-cap control passes.

=cut
