#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use Test::More;
use Time::HiRes ();

use lib 't/lib';
use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Local::WebSocketProbe;

# Issue 313, defect D2: termination reaches only a command's process
# group. A child that leaves the group (setsid) - and anything under
# it - survives every termination path permanently and untracked,
# demonstrated in the investigation: the command dies on the group
# signal while its setsid child and grandchild stand alive for good.
# The ruled mechanism: a census of the command's descendants,
# captured while the tree is intact and refreshed while the command
# runs, each entry a pid with its start time; at termination the
# signalled set is the group plus the census entries revalidated
# against their start times immediately before signalling, and the
# set receives the same TERM-then-KILL escalation through the shared
# helper, on the reaper path and the shutdown path alike. On Linux
# the spawn also sets the child-subreaper flag on the command, so an
# orphaned descendant is adopted by the command instead of escaping
# to init.
#
# The Q adjudication on the first implementation added a shape
# requirement to the reaper path: the escalation must not run whole
# inside the expiry sweep, or a TERM-ignoring tree holds the
# serving loop for the full interval. The ruled split: a TERM step
# (the signalled set settled and stored, group and census
# signalled) that the reaper calls at expiry, and a completion step
# (the stored set revalidated, then the KILL) that a later sweep
# calls once the interval has passed. The shutdown path keeps the
# whole blocking sequence - a teardown may wait; a sweep may not.
# The last scenario pins the split at the reaper seam: at the
# expiry sweep's return the stubborn child still stands, and it
# dies on the later sweep.
#
# Q's re-review added one more surface, pinned in the final
# scenario: a process whose comm carries a ") " sequence. The
# process table's comm field is parenthesised free text, so a
# parser anchoring the field list on the FIRST closing
# parenthesis reads a paren-named process's fields wrong - its
# parent pid comes back as garbage, the walk never links it as
# anyone's child, and its descendants are invisible to the
# census however long they stand in the tree. The pin's
# intermediate execs an interpreter linked under a paren name,
# so the intermediate and the grandchild it forks both carry
# the sequence in their comm; the intermediate then exits,
# standing as the command's zombie while the census refresh
# runs (the same parser's zombie read is inside this pin's
# path), and the orphaned grandchild must still be reached.
#
# These pins hold that mechanism from the outside, on outcomes and
# timing. What they deliberately do not cover, per the ruling: the
# final-interval residual (a descendant born and orphaned entirely
# inside the final census interval, its intermediate already dead,
# can escape the set - the mechanism's one named limit); the Windows
# Job Object, whose proof is the Windows machine run, not this leg;
# the macOS census enumeration source, which is the ps-based
# fallback rather than /proc; a command that clears its own
# subreaper flag; and the census cadence as a number - pin 2 asserts
# behaviour across a refresh, never the interval.

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
die "the WebSocket module did not load: $@" if !$LOADED;
my $GOROUTINE = eval { require Developer::Dashboard::GoRoutine; 1 };
die "the GoRoutine module did not load: $@" if !$GOROUTINE;
Developer::Dashboard::GoRoutine->import(qw(spawn));

my $PIDFILE = File::Spec->catfile( $home, 'family-pids.txt' );
$ENV{FAM_PIDFILE} = $PIDFILE;

# Pin 9's paren-named interpreter: a link to this perl under a
# name carrying a ") " sequence, so a process exec'ing it shows
# that sequence in its /proc stat comm.
my $PAREN_LINK = File::Spec->catfile( $home, 'pa) ren' );
symlink( $^X, $PAREN_LINK ) or die "cannot link the paren perl: $!";
$ENV{FAM_LINK} = $PAREN_LINK;

my @fixture_pids;
my @own_pids;
END {
    for my $pid ( @fixture_pids, @own_pids ) {
        kill 'KILL', $pid if $pid && kill( 0, $pid );
    }
}

{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);

    # The fixture bodies are carried as quoted line lists, the shape
    # the other websocket pin files use: the text is data for a user
    # command that builds its own process tree, not this test's own
    # process logic.
    my %scripts = (
        famreap => join( "\n",
            'my $child = fork();',
            'if ( $child == 0 ) {',
            '    POSIX::setsid();',
            '    $SIG{TERM} = \'IGNORE\';',
            '    my $grand = fork();',
            '    if ( $grand == 0 ) { sleep 300; exit 0; }',
            '    open my $pf, \'>\', $ENV{FAM_PIDFILE} or exit 1;',
            '    print {$pf} "command ", getppid(), "\\nchild $$\\ngrand $grand\\n";',
            '    close $pf;',
            '    sleep 300;',
            '    exit 0;',
            '}',
            'print "famreap up\\n";',
            'sleep 300;',
            '' ),
        famlate => join( "\n",
            'sleep 3;',
            'my $child = fork();',
            'if ( $child == 0 ) {',
            '    POSIX::setsid();',
            '    my $grand = fork();',
            '    if ( $grand == 0 ) { sleep 300; exit 0; }',
            '    open my $pf, \'>\', $ENV{FAM_PIDFILE} or exit 1;',
            '    print {$pf} "command ", getppid(), "\\nchild $$\\ngrand $grand\\n";',
            '    close $pf;',
            '    sleep 300;',
            '    exit 0;',
            '}',
            'print "famlate up\\n";',
            'sleep 300;',
            '' ),
        famorphan => join( "\n",
            'my $child = fork();',
            'if ( $child == 0 ) {',
            '    POSIX::setsid();',
            '    my $grand = fork();',
            '    if ( $grand == 0 ) { sleep 300; exit 0; }',
            '    open my $pf, \'>\', $ENV{FAM_PIDFILE} or exit 1;',
            '    print {$pf} "command ", getppid(), "\\nchild $$\\ngrand $grand\\n";',
            '    close $pf;',
            '    sleep 2;',
            '    exit 0;',
            '}',
            'print "famorphan up\\n";',
            'sleep 300;',
            '' ),
        famparen => join( "\n",
            'my $mid = fork();',
            'if ( $mid == 0 ) {',
            '    my $code = join( " ",',
            '        \'my $g = fork();\',',
            '        \'if ( $g == 0 ) { POSIX::setsid(); $SIG{TERM} = "IGNORE"; sleep 300; exit 0; }\',',
            '        \'open my $pf, ">", $ENV{FAM_PIDFILE} . ".grand" or exit 1;\',',
            '        \'print {$pf} "grand $g\\n";\',',
            '        \'close $pf;\',',
            '        \'sleep 2;\',',
            '        \'exit 0;\' );',
            '    exec( $ENV{FAM_LINK}, \'-MPOSIX\', \'-e\', $code ) or exit 1;',
            '}',
            'open my $pf, \'>\', $ENV{FAM_PIDFILE} or exit 1;',
            'print {$pf} "command $$\\nmid $mid\\n";',
            'close $pf;',
            'print "famparen up\\n";',
            'sleep 300;',
            '' ),
        famplain => join( "\n",
            'my $child = fork();',
            'if ( $child == 0 ) { sleep 300; exit 0; }',
            'open my $pf, \'>\', $ENV{FAM_PIDFILE} or exit 1;',
            'print {$pf} "command $$\\nchild $child\\n";',
            'close $pf;',
            'print "famplain up\\n";',
            'sleep 300;',
            '' ),
    );
    for my $cmd ( keys %scripts ) {
        my $file = File::Spec->catfile( $cli_dir, $cmd );
        open my $fh, '>', $file or die "cannot write fixture command: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\nuse POSIX ();\n\$| = 1;\n";
        print {$fh} $scripts{$cmd};
        close $fh;
        chmod 0755, $file;
    }
}

sub _alive {
    my ($pid) = @_;
    return 0 if !$pid || !kill( 0, $pid );
    if ( open my $sf, '<', "/proc/$pid/stat" ) {
        my $stat = <$sf>;
        close $sf;
        return 0 if $stat && $stat =~ /\) Z /;
    }
    return 1;
}

sub _proc_fields {
    my ($pid) = @_;
    open my $sf, '<', "/proc/$pid/stat" or return undef;
    my $stat = <$sf>;
    close $sf;
    return undef if !$stat;
    # The command name in parentheses can itself contain spaces and
    # parentheses, so the field list starts after the LAST closing
    # parenthesis on the line.
    my $close = rindex( $stat, ')' );
    return undef if $close < 0;
    my @fields = split / /, substr( $stat, $close + 2 );
    return \@fields;
}

sub _proc_ppid {
    my ($pid) = @_;
    my $fields = _proc_fields($pid) or return undef;
    return $fields->[1];
}

sub _proc_starttime {
    my ($pid) = @_;
    my $fields = _proc_fields($pid) or return undef;
    return $fields->[19];
}

sub _wait_until {
    my ( $seconds, $cond ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if $cond->();
        select( undef, undef, undef, 0.1 );
    }
    return $cond->() ? 1 : 0;
}

sub _read_tree {
    my ($seconds) = @_;
    my %tree;
    _wait_until( $seconds, sub {
        return 0 if !open my $fh, '<', $PIDFILE;
        %tree = ();
        while ( my $line = <$fh> ) {
            $tree{$1} = $2 if $line =~ /\A(command|child|grand) (\d+)\n?\z/;
        }
        close $fh;
        return $tree{command} && $tree{child} ? 1 : 0;
    } );
    push @fixture_pids, grep { $_ } values %tree;
    unlink $PIDFILE;
    return \%tree;
}

sub _start_server {
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths         => $paths,
        idle_seconds  => 3,
    );
    $server->start;
    return ( $server, $port );
}

sub _subscribe {
    my ( $port, $subscription ) = @_;
    my ( $sock, $status ) =
      Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    die "handshake failed: $status" if !$sock || $status !~ /101/;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    my @frames = Local::WebSocketProbe::ws_collect_text( $sock, 1.0 );
    return $sock;
}

sub _unsubscribe {
    my ( $sock, $subscription ) = @_;
    Local::WebSocketProbe::ws_send_text( $sock,
        "unsubscribe $subscription" );
    select( undef, undef, undef, 0.3 );
    return;
}

# A bystander process of the test's own, never a descendant of any
# fixture command: the tracking layer must never reach it.
my $bystander = spawn( [ $^X, '-e', 'sleep 300' ], {} );
push @own_pids, $bystander;

# --- Pin 1: the reaper path takes the escaped tree ----------------
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famreap' );
    my $tree = _read_tree(10);
    ok( $tree->{command} && $tree->{child} && $tree->{grand},
        'reaper: the family tree is reported' );
    ok( _alive( $tree->{command} ), 'reaper: the command is alive' );
    ok( _alive( $tree->{child} ),   'reaper: the setsid child is alive' );
    ok( _alive( $tree->{grand} ),   'reaper: the grandchild is alive' );

    my $t0 = Time::HiRes::time();
    _unsubscribe( $sock, 'ws:cmd@wsfixture.famreap' );

    # The timing anchors on the TERM step itself, which the
    # command's death makes observable (Robin's probe measurement):
    # the idle stamp is integer time(), so the TERM lands anywhere
    # from t0+2.0 to t0+3.0 depending on where in its second the
    # unsubscribe fell, and the child dies exactly one interval
    # after the command's death - uniform over t0+3.0 to t0+4.0, so
    # no fixed absolute window can hold at every alignment. The
    # child ignores TERM, so it must stand in the moment the
    # command's death is first observed, and its own death must
    # land at or after about 0.9 seconds after the command's (the
    # t/1110 allowance against the one-second interval): the pair
    # then measures died-by-the-KILL at every alignment.
    my $cmd_dead_at;
    _wait_until( 10, sub {
        if ( !_alive( $tree->{command} ) ) {
            $cmd_dead_at ||= Time::HiRes::time();
            return 1;
        }
        return 0;
    } );
    ok( $cmd_dead_at && _alive( $tree->{child} ),
        'reaper: the escaped child stands in the moment the command dies' );

    my $child_dead_at;
    _wait_until( 12, sub {
        if ( !_alive( $tree->{child} ) ) {
            $child_dead_at ||= Time::HiRes::time();
            return 1;
        }
        return 0;
    } );
    ok( !_alive( $tree->{command} ), 'reaper: the command is terminated' );
    ok( !_alive( $tree->{grand} ),
        'reaper: the escaped grandchild is terminated' );
    ok( !_alive( $tree->{child} ),
        'reaper: the escaped child is terminated' );
    ok( $cmd_dead_at && $child_dead_at
          && $child_dead_at - $cmd_dead_at >= 0.9,
        'reaper: the escaped child died on the KILL step, a full interval after the TERM' );

    ok( _alive($bystander),
        'guard: the bystander process is untouched by the reaper path' );
    $server->stop;
}

# --- Pin 2: a descendant born after the run starts is in the set --
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famlate' );
    my $tree = _read_tree(15);
    ok( $tree->{command} && $tree->{child} && $tree->{grand},
        'late-born: the family tree is reported' );
    _unsubscribe( $sock, 'ws:cmd@wsfixture.famlate' );
    _wait_until( 12, sub {
        !_alive( $tree->{command} ) && !_alive( $tree->{child} )
          && !_alive( $tree->{grand} );
    } );
    ok( !_alive( $tree->{command} ), 'late-born: the command is terminated' );
    ok( !_alive( $tree->{child} ),
        'late-born: the later-born escaped child is terminated' );
    ok( !_alive( $tree->{grand} ),
        'late-born: the later-born grandchild is terminated' );
    $server->stop;
}

# --- Pin 7 guard: an in-group family behaves exactly as today -----
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famplain' );
    my $tree = _read_tree(10);
    ok( $tree->{command} && $tree->{child},
        'guard: the in-group tree is reported' );
    _unsubscribe( $sock, 'ws:cmd@wsfixture.famplain' );
    _wait_until( 8, sub {
        !_alive( $tree->{command} ) && !_alive( $tree->{child} );
    } );
    ok( !_alive( $tree->{command} ),
        'guard: the in-group command is terminated on the standing path' );
    ok( !_alive( $tree->{child} ),
        'guard: the in-group child is terminated on the standing path' );
    $server->stop;
}

# --- Pin 3: the orphan is reached through the census --------------
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famorphan' );
    my $tree = _read_tree(10);
    ok( $tree->{command} && $tree->{child} && $tree->{grand},
        'orphan: the family tree is reported' );
    _wait_until( 8, sub { !_alive( $tree->{child} ) } );
    ok( !_alive( $tree->{child} ),
        'orphan: the intermediate child has exited, orphaning the grandchild' );
    _unsubscribe( $sock, 'ws:cmd@wsfixture.famorphan' );
    _wait_until( 12, sub {
        !_alive( $tree->{command} ) && !_alive( $tree->{grand} );
    } );
    ok( !_alive( $tree->{command} ), 'orphan: the command is terminated' );
    ok( !_alive( $tree->{grand} ),
        'orphan: the orphaned grandchild is terminated through the census' );
    $server->stop;
}

# --- Pin 5: the subreaper adoption, Linux only --------------------
SKIP: {
    skip 'the subreaper adoption is a Linux shape', 2 if $^O ne 'linux';
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famorphan' );
    my $tree = _read_tree(10);
    _wait_until( 8, sub { !_alive( $tree->{child} ) } );
    ok( !_alive( $tree->{child} ),
        'subreaper: the intermediate child has exited' );
    is( _proc_ppid( $tree->{grand} ), $tree->{command},
        'subreaper: the orphaned grandchild is adopted by the command' );
    $server->stop;
}

# --- Pin 4: the shutdown path takes the escaped tree --------------
{
    my ( $server, $port ) = _start_server();
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famreap' );
    my $tree = _read_tree(10);
    ok( $tree->{command} && $tree->{child} && $tree->{grand},
        'shutdown: the family tree is reported' );
    $server->stop;
    _wait_until( 10, sub {
        !_alive( $tree->{command} ) && !_alive( $tree->{child} )
          && !_alive( $tree->{grand} );
    } );
    ok( !_alive( $tree->{command} ), 'shutdown: the command is terminated' );
    ok( !_alive( $tree->{child} ),
        'shutdown: the escaped child is terminated' );
    ok( !_alive( $tree->{grand} ),
        'shutdown: the escaped grandchild is terminated' );
    ok( _alive($bystander),
        'guard: the bystander process is untouched by the shutdown path' );
}

# --- Pin 6: the reuse validation, at the termination seam ---------
{
    # A census entry whose start time does not match the pid's real
    # start time names some other, later process: it must never be
    # signalled. The same entry with the true start time is the
    # descendant the census captured, and it is signalled.
    my $command_a = spawn( [ $^X, '-e', 'sleep 300' ],
        { process_group => 1 } );
    my $sleeper_a = spawn( [ $^X, '-e', 'sleep 300' ], {} );
    push @own_pids, $command_a, $sleeper_a;
    my $true_start_a = _proc_starttime($sleeper_a);
    Developer::Dashboard::WebSocket::_terminate_with_escalation(
        {   kind   => 'cmd',
            pid    => $command_a,
            census => { $sleeper_a => $true_start_a + 100000 },
        } );
    ok( _alive($sleeper_a),
        'validation: a census entry with a stale start time is never signalled' );

    my $command_b = spawn( [ $^X, '-e', 'sleep 300' ],
        { process_group => 1 } );
    my $sleeper_b = spawn( [ $^X, '-e', 'sleep 300' ], {} );
    push @own_pids, $command_b, $sleeper_b;
    my $true_start_b = _proc_starttime($sleeper_b);
    Developer::Dashboard::WebSocket::_terminate_with_escalation(
        {   kind   => 'cmd',
            pid    => $command_b,
            census => { $sleeper_b => $true_start_b },
        } );
    _wait_until( 5, sub { !_alive($sleeper_b) } );
    ok( !_alive($sleeper_b),
        'validation: a census entry with the true start time is signalled' );
}

# --- Pin 8: the reaper's escalation is split across sweeps -------
{
    # A real stubborn tree of the test's own, driven through the
    # reaper seam with a fabricated serving state, the pattern the
    # neighbouring files use: the command is a group leader whose
    # setsid child ignores TERM, and the fabricated producer record
    # carries the census exactly as the serving loop's refresh
    # would have settled it by expiry.
    my $tree_script = File::Spec->catfile( $home, 'seamtree.pl' );
    open my $tf, '>', $tree_script or die "cannot write seam tree: $!";
    print {$tf} "#!$^X\nuse strict; use warnings;\nuse POSIX ();\n\$| = 1;\n";
    print {$tf} join( "\n",
        'my $child = fork();',
        'if ( $child == 0 ) {',
        '    POSIX::setsid();',
        '    $SIG{TERM} = \'IGNORE\';',
        '    open my $pf, \'>\', $ENV{FAM_PIDFILE} or exit 1;',
        '    print {$pf} "command ", getppid(), "\\nchild $$\\n";',
        '    close $pf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'sleep 300;',
        '' );
    close $tf;
    chmod 0755, $tree_script;

    unlink $PIDFILE;
    my $command = spawn( [ $^X, $tree_script ], { process_group => 1 } );
    push @own_pids, $command;
    my %tree;
    _wait_until( 10, sub {
        return 0 if !open my $fh, '<', $PIDFILE;
        %tree = ();
        while ( my $line = <$fh> ) {
            $tree{$1} = $2 if $line =~ /\A(command|child) (\d+)\n?\z/;
        }
        close $fh;
        return $tree{child} ? 1 : 0;
    } );
    my $child = $tree{child};
    push @fixture_pids, $child if $child;
    my $child_start = _proc_starttime($child);

    my $producer = {
        kind          => 'cmd',
        pid           => $command,
        subscribers   => {},
        last_empty_at => time() - 10,
        census        => { $child => $child_start },
    };
    my $state = { producers => { 'ws:cmd@seamtree' => $producer }, dirty => 0 };
    my $cfg   = { idle_seconds => 3 };

    my $sweep_start = Time::HiRes::time();
    Developer::Dashboard::WebSocket::_reap_idle( $cfg, $state );
    my $sweep_took = Time::HiRes::time() - $sweep_start;

    ok( $sweep_took < 0.5,
        'split: the expiry sweep returns promptly, without running the interval' );
    # The command's death completes a couple of milliseconds
    # after the sweep returns (Robin's six trials: the return
    # lands in about a millisecond with the TERM sent, the death
    # about two milliseconds behind it) - no signal-based shape
    # meets the literal instant of the return, and at the blocking
    # head this assertion passed only because the interval wait
    # incidentally covered the transit. So the pair is judged at
    # the moment the death lands, inside a short wait: the TERM
    # has taken the command, and the child still stands at that
    # moment - which is the half that carries the pin's meaning,
    # that the KILL did not land inside the call.
    my $command_died = _wait_until( 2, sub { !_alive($command) } );
    ok( $command_died && _alive($child),
        'split: the command dies on the TERM just after the sweep returns, and the stubborn child still stands at that moment' );
    ok( _alive($child),
        'split: at the sweep return the stubborn child still stands' );

    select( undef, undef, undef, 1.3 );
    Developer::Dashboard::WebSocket::_reap_idle( $cfg, $state );
    _wait_until( 5, sub { !_alive($child) } );
    ok( !_alive($child),
        'split: a later sweep, once the interval has passed, completes the KILL' );
}

# --- Pin 9: a paren-carrying comm must not break the census -----
{
    my ( $server, $port ) = _start_server();
    unlink $PIDFILE, "$PIDFILE.grand";
    my $sock = _subscribe( $port, 'ws:cmd@wsfixture.famparen' );
    my ( $command, $mid, $grand );
    _wait_until( 10, sub {
        if ( open my $fh, '<', $PIDFILE ) {
            while ( my $line = <$fh> ) {
                $command = $1 if $line =~ /\Acommand (\d+)\n?\z/;
                $mid     = $1 if $line =~ /\Amid (\d+)\n?\z/;
            }
            close $fh;
        }
        if ( open my $gh, '<', "$PIDFILE.grand" ) {
            while ( my $line = <$gh> ) {
                $grand = $1 if $line =~ /\Agrand (\d+)\n?\z/;
            }
            close $gh;
        }
        return $command && $mid && $grand ? 1 : 0;
    } );
    push @fixture_pids, grep { $_ } ( $command, $mid, $grand );
    ok( $command && $mid && $grand, 'paren: the family tree is reported' );

    my $stat = '';
    if ( open my $sf, '<', "/proc/$mid/stat" ) {
        $stat = <$sf> // '';
        close $sf;
    }
    ok( $stat =~ /\(pa\) ren\)/,
        'paren: the intermediate comm carries the ") " sequence' );

    _wait_until( 10, sub { !_alive($mid) } );
    my $mid_fields = _proc_fields($mid);
    ok( $mid_fields && $mid_fields->[0] eq 'Z',
        'paren: the intermediate stands as the command zombie while the census runs' );

    _unsubscribe( $sock, 'ws:cmd@wsfixture.famparen' );
    _wait_until( 10, sub { !_alive($command) } );
    ok( !_alive($command), 'paren: the command is terminated' );
    _wait_until( 12, sub { !_alive($grand) } );
    ok( !_alive($grand),
        'paren: the escaped orphaned grandchild is terminated through the census' );
    close $sock;
    $server->stop;
}

done_testing();

__END__

=head1 NAME

t/1112-websocket-escaped-descendants.t - pins for websocket command termination reaching descendants that left the process group

=head1 PURPOSE

Pin issue 313 defect D2: a command's descendant that leaves the
process group by setsid, and anything under it, must still be
terminated when the command is terminated - on the idle reaper path
and on the shutdown path alike - through the census of descendants
captured while the command runs, validated by start time before
any signal, with the same TERM-then-KILL escalation as the group.

=head1 WHY IT EXISTS

Group signalling is the standing termination mechanism, and it is
blind to a process that has left the group. The 313 investigation
demonstrated the escape live: the command dies on the group signal
while its setsid child and grandchild stand alive permanently, and
a termination-time walk cannot repair it, because the group TERM
kills the intermediate links the walk would follow and the orphan
reparents out of reach. The ruled repair is a census taken while
the tree is intact, refreshed during the run, with (pid, start
time) validation immediately before signalling so a recycled pid
is never signalled, plus the Linux subreaper adoption so an orphan
stays attached to its command. These pins are the failing-first
specification of that mechanism; without them the escape has no
regression net.

=head1 WHEN TO USE

Run this file when changing how command producers are terminated:
the descendant census and its refresh, the validation step, the
shared escalation helper, the shutdown teardown, the idle reaper,
or the producer spawn on any platform.

=head1 HOW TO USE

Run it with prove from the repository root after building (perl
Makefile.PL and make), the same way as the neighbouring websocket
pins: prove -Ilib -Iblib/lib -Iblib/arch
t/1112-websocket-escaped-descendants.t. Each scenario starts a real
server on a fixture home and subscribes a fixture command whose
process tree is staged to escape the group; assertions sit on the
tree's process state afterwards, read through /proc and kill 0
with a zombie counted as gone. The validation pin drives the
shared termination helper directly with a fabricated producer
record, the seam the neighbouring files use. On a perl built
without interpreter threads the file skips at plan level; the
subreaper adoption assertions run on Linux only.

=head1 WHAT USES IT

The issue 313 D2 tracking build implements against these pins; the
idle reaper and shutdown termination paths in
Developer::Dashboard::WebSocket are what they exercise, and t/246
and t/15 read this file like every other test file. The Windows
machine run is the companion evidence for the platform shape these
pins cannot stage.

=head1 EXAMPLES

A green run shows the reaper, late-born, orphan, subreaper,
shutdown and validation scenarios each reporting their tree and
then showing every member terminated, with the bystander guard
standing. At the unfixed master the escaped members of each tree
stand alive after termination, the adoption reads init's pid, and
the validated census entry is never signalled, while the guards
pass: that contrast is the defect these pins exist to close.

=cut
