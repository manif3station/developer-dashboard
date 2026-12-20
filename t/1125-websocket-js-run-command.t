use strict;
use warnings;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Config ();
use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Issue 362: the one-shot command helper on the browser bridge.
# The pins drive the real share/public/js/websocket.js in Node
# (the ws-bridge-driver's runcmd mode) against a real fixture
# serve, and judge D2WS.runCommand(command, options) exactly as
# the settled contract reads: it subscribes to the command
# identity, collects payload frames to the documented terminal
# frame, and resolves with the complete output as one string,
# the terminal frame excluded; it rejects with an Error whose
# kind reads refused, connection, timeout, cancelled or error
# (the error closing line, whose error carries the output
# collected before it on its output field - as every rejection
# carries the output collected before its outcome, an empty
# string when nothing arrived);
# options.signal cancels, and an already-aborted signal rejects
# before anything is subscribed; options.identity is the name
# slot of the long form the helper builds, a generated unique
# name when none is supplied, and a call under a supplied name
# may join a run already live under it; timeoutMs absent means
# no timeout of the helper's own; only a close while the call
# is pending rejects as connection, and since issue 549 a
# stale socket is closed in the same tick, so a call still
# silent at the stale mark rejects that way, carrying the
# output collected before the silence. Cleanup is
# ordinary subscription to that identity must observe a fresh
# run (a new start epoch), never a replay of the consumed run.
# At master the helper does not exist, so every cell is red on
# its absence.

my $NODE   = _find_node();
my $DRIVER = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-bridge-driver.js' );
my $LIB_JS = File::Spec->catfile( $Bin, '..', 'share', 'public', 'js', 'websocket.js' );

sub _find_node {
    # The platform's own executable name alone (CodeRabbit,
    # PR 566): node.exe natively on Windows, where an
    # extensionless probe skipped this file while node stood
    # on the PATH, and the native node everywhere else, where
    # a node.exe on the PATH is a foreign binary no launch
    # here can run. A candidate must be a regular executable
    # file: a directory named node is executable to -x and
    # is no interpreter.
    my $name = $^O eq 'MSWin32' ? 'node.exe' : 'node';
    for my $dir ( File::Spec->path ) {
        next if !defined $dir || $dir eq '';
        next if $dir eq '.' || File::Spec->canonpath($dir) eq '.';
        my $candidate = File::Spec->catfile( $dir, $name );
        return $candidate if -f $candidate && -x $candidate;
    }
    return undef;
}

subtest 'node is found by its platform name' => sub {
    my $bindir = tempdir( CLEANUP => 1 );
    my $stage = sub {
        my ($name) = @_;
        my $file = File::Spec->catfile( $bindir, $name );
        open my $fh, '>', $file or die "cannot stage $name: $!";
        print {$fh} "staged\n";
        close $fh;
        chmod 0755, $file;
        return $file;
    };
    my $exe = $stage->('node.exe');
    if ( $^O eq 'MSWin32' ) {
        make_path( File::Spec->catdir( $bindir, 'node' ) );
        my $found = do { local $ENV{PATH} = $bindir; _find_node() };
        is( $found, $exe,
            'a PATH carrying only node.exe, and a directory named node, yields the executable' );
    }
    else {
        my $foreign = do { local $ENV{PATH} = $bindir; _find_node() };
        is( $foreign, undef,
            'a PATH carrying only node.exe yields no node off Windows' );
        my $native = $stage->('node');
        my $found = do { local $ENV{PATH} = $bindir; _find_node() };
        is( $found, $native, 'the native node beside it is the one found' );
        my $dironly = tempdir( CLEANUP => 1 );
        make_path( File::Spec->catdir( $dironly, 'node' ) );
        my $none = do { local $ENV{PATH} = $dironly; _find_node() };
        is( $none, undef, 'a directory named node is no interpreter' );
    }
};

# The producer spools live in the temp dir, and the unreadable
# fixture unlinks its own spool by glob: the whole file runs
# under a private temp dir, so the glob can only ever see this
# file's own producers, never another run's.
my $PRIVATE_TMP = tempdir( CLEANUP => 1 );
$ENV{TMPDIR} = $PRIVATE_TMP;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port     = Local::WebSocketProbe::free_port();
my $deadport = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

sub _write_cmd {
    my ( $name, $body ) = @_;
    my $skill_dir = $paths->skill_root('runfix');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, $name );
    open my $fh, '>', $script or die "cannot write fixture command $name: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n$body\n";
    close $fh;
    chmod 0755, $script;
    return;
}

my $SLEEPER = <<'PERL';
print 'start ' . time() . "\n";
for my $n ( 1 .. 6 ) {
    select( undef, undef, undef, 1.0 );
    print "tick $n\n";
}
PERL

_write_cmd( 'lines', <<'PERL' );
print 'start ' . time() . "\n";
select( undef, undef, undef, 0.3 );
print "alpha one\n";
select( undef, undef, undef, 0.3 );
print "alpha two\n";
PERL

_write_cmd( 'lines2', <<'PERL' );
print 'start ' . time() . "\n";
select( undef, undef, undef, 0.3 );
print "beta one\n";
select( undef, undef, undef, 0.3 );
print "beta two\n";
PERL

_write_cmd( 'partial', <<'PERL' );
print 'start ' . time() . "\n";
print "whole line\n";
select( undef, undef, undef, 0.3 );
print 'tail-without-newline';
PERL

_write_cmd( 'slow', <<'PERL' );
print 'start ' . time() . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

_write_cmd( 'slowstale', <<'PERL' );
print 'start ' . time() . "\n";
select( undef, undef, undef, 48.0 );
print "resumed line\n";
PERL

# The decoy fixtures print a closing-shaped line belonging
# to another command as ordinary output, then carry on: the
# helper must collect the line, not end the call on it.
_write_cmd( 'decoy', <<'PERL' );
print 'start ' . time() . "\n";
print "Command 'runfix.other' finished - stream ended\n";
select( undef, undef, undef, 0.5 );
print "after decoy\n";
PERL

_write_cmd( 'decoyerr', <<'PERL' );
print 'start ' . time() . "\n";
print "Command 'runfix.other' finished - output could not be read, stream ended\n";
select( undef, undef, undef, 0.5 );
print "after decoy\n";
PERL

# mark prints a line naming its own argument list, so a
# call's output shows which run produced it: the short-form
# pin tells two independent runs from one joined run by it.
_write_cmd( 'mark', <<'PERL' );
print 'start ' . time() . "\n";
my $marker = @ARGV ? join( ' ', @ARGV ) : 'none';
print "mark $marker\n";
select( undef, undef, undef, 2.0 );
print "slow end\n";
PERL

# slow5 is a plain slow copy owned by the round-6
# resubscribe staging, and slow6 is its gated sibling,
# signalling and holding on its own pair of files. slow5
# prints its own argument list between the start and end
# lines, so a call's output names the run that produced it:
# the resubscribe pin judges the replacement by that marker,
# since every slow5 run ends with the same closing lines.
_write_cmd( 'slow5', <<'PERL' );
print 'start ' . time() . "\n";
my $marker = @ARGV ? join( ' ', @ARGV ) : 'none';
print "slow5 $marker\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

_write_cmd( 'slow6', <<'PERL' );
use File::Spec ();
if ( @ARGV && $ARGV[0] eq 'wait' ) {
    my $dir = File::Spec->tmpdir;
    open my $sig, '>', File::Spec->catfile( $dir, 'd2-slow6-started' )
      or die "signal: $!";
    close $sig;
    my $release = File::Spec->catfile( $dir, 'd2-slow6-release' );
    for ( 1 .. 300 ) {
        last if -e $release;
        select( undef, undef, undef, 0.1 );
    }
}
print 'start ' . time() . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

# slow7 gates on two independent channels: a first argument
# of wait1 or wait2 signals on that channel's own started
# file and holds all output until that channel's release
# file appears, so a staging can let one run of the command
# emit while another run of the same command stays held.
_write_cmd( 'slow7', <<'PERL' );
use File::Spec ();
if ( @ARGV && $ARGV[0] =~ /\Await([12])\z/ ) {
    my $ch  = $1;
    my $dir = File::Spec->tmpdir;
    open my $sig, '>', File::Spec->catfile( $dir, "d2-slow7-started-$ch" )
      or die "signal: $!";
    close $sig;
    my $release = File::Spec->catfile( $dir, "d2-slow7-release-$ch" );
    for ( 1 .. 300 ) {
        last if -e $release;
        select( undef, undef, undef, 0.1 );
    }
}
print 'start ' . time() . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

# slow9 gates on two channels like slow7 and prints its
# argument list, and is owned by the refused-declaration
# staging, which removes its executable, then restores it
# from a copy the driver keeps, within the one cell.
_write_cmd( 'slow9', <<'PERL' );
use File::Spec ();
if ( @ARGV && $ARGV[0] =~ /\Await([12])\z/ ) {
    my $ch  = $1;
    my $dir = File::Spec->tmpdir;
    open my $sig, '>', File::Spec->catfile( $dir, "d2-slow9-started-$ch" )
      or die "signal: $!";
    close $sig;
    my $release = File::Spec->catfile( $dir, "d2-slow9-release-$ch" );
    for ( 1 .. 300 ) {
        last if -e $release;
        select( undef, undef, undef, 0.1 );
    }
}
print 'start ' . time() . "\n";
my $marker = @ARGV ? join( ' ', @ARGV ) : 'none';
print "slow9 $marker\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

# slow10 gates on two channels like slow7 and prints
# its own process id in the start line, so each
# producer invocation's start carries a marker unique
# to that invocation, and two runs of the same
# command are told apart by the line itself.
_write_cmd( 'slow10', <<'PERL' );
use File::Spec ();
if ( @ARGV && $ARGV[0] =~ /\Await([12])\z/ ) {
    my $ch  = $1;
    my $dir = File::Spec->tmpdir;
    open my $sig, '>', File::Spec->catfile( $dir, "d2-slow10-started-$ch" )
      or die "signal: $!";
    close $sig;
    my $release = File::Spec->catfile( $dir, "d2-slow10-release-$ch" );
    for ( 1 .. 300 ) {
        last if -e $release;
        select( undef, undef, undef, 0.1 );
    }
}
print 'start ' . $$ . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

# slow8 is a gated copy owned by the round-7 deferred-leave
# staging, which removes its executable mid-cell; it signals
# and holds on its own pair of files, like slow6.
_write_cmd( 'slow8', <<'PERL' );
use File::Spec ();
if ( @ARGV && $ARGV[0] eq 'wait' ) {
    my $dir = File::Spec->tmpdir;
    open my $sig, '>', File::Spec->catfile( $dir, 'd2-slow8-started' )
      or die "signal: $!";
    close $sig;
    my $release = File::Spec->catfile( $dir, 'd2-slow8-release' );
    for ( 1 .. 300 ) {
        last if -e $release;
        select( undef, undef, undef, 0.1 );
    }
}
print 'start ' . time() . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

# slow3 with the 'wait' argument gates the discarded-watch
# staging: it signals that its producer stands by creating
# a file in the temp dir, then holds all output until the
# release file appears (bounded, so a failed staging can
# never hang the suite).
_write_cmd( 'slow3', <<'PERL' );
use File::Spec ();
if ( @ARGV && $ARGV[0] eq 'wait' ) {
    my $dir = File::Spec->tmpdir;
    open my $sig, '>', File::Spec->catfile( $dir, 'd2-slow3-started' )
      or die "signal: $!";
    close $sig;
    my $release = File::Spec->catfile( $dir, 'd2-slow3-release' );
    for ( 1 .. 300 ) {
        last if -e $release;
        select( undef, undef, undef, 0.1 );
    }
}
print 'start ' . time() . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

# slow4 is a plain slow copy owned by the page-subscribe
# staging, whose second half removes it.
_write_cmd( 'slow4', <<'PERL' );
print 'start ' . time() . "\n";
select( undef, undef, undef, 3.0 );
print "slow end\n";
PERL

_write_cmd( 'sleeper6', $SLEEPER );
_write_cmd( 'sleeper7', $SLEEPER );
_write_cmd( 'sleeper8', $SLEEPER );
_write_cmd( 'sleeper9', $SLEEPER );
_write_cmd( 'guard',    $SLEEPER );
# Issue 701 diagnostic fixture only: staged pre-start delay.
_write_cmd( 'sleeper701delay',
    "select( undef, undef, undef, 2.0 );\n" . $SLEEPER );

# The unreadable-output staging (the t/1097 shape): print, let
# the server observe the content, then unlink the producer
# spool - the newest .wslog in the temp dir, this run's own -
# and exit, so the completion closes with the error line.
_write_cmd( 'unreadable', <<'PERL' );
use File::Spec ();
print 'start ' . time() . "\n";
print "alpha one\n";
print "alpha two\n";
select( undef, undef, undef, 1.5 );
my @spools = sort { ( stat $a )[9] <=> ( stat $b )[9] }
  glob( File::Spec->catfile( File::Spec->tmpdir, '*.wslog' ) );
unlink $spools[-1] if @spools;
select( undef, undef, undef, 0.3 );
print "never read\n";
PERL

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 60 )
  : undef;
my $started = $server && eval { $server->start; 1 };

my $DRIVER_EXIT;
my $DRIVER_STDERR = '';

sub _run_driver {
    my $url = sprintf 'ws://127.0.0.1:%d', $port;
    my $slow_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow' );
    my $slow3_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow3' );
    my $slow4_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow4' );
    my $slow5_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow5' );
    my $slow6_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow6' );
    my $slow8_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow8' );
    my $slow9_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow9' );
    my $slow7_path = File::Spec->catfile(
        $paths->skill_root('runfix'), 'cli', 'slow7' );
    my @argv = (
        $NODE, $DRIVER, $url, $LIB_JS, '', $deadport, 'runcmd',
        $slow_path, $slow3_path, $slow4_path, $slow5_path, $slow6_path,
        $slow8_path, $slow9_path, $slow7_path );
    # Stream the driver, never capture it whole. Proof 1212,
    # Windows: the driver is one long run of bounded cells
    # (9 minutes 44 seconds of silence in proof 1210), and
    # capturing its output hid every observation until exit,
    # so the premise waits added after 1210 pushed the
    # silence past the proof fail-safe's ten minutes and a
    # working run was killed as a hang after test 2. Each
    # observation is diagged as it lands: the log shows live
    # progress, and a genuinely stuck cell is named by the
    # last observation before it. Every wait in the driver
    # is bounded, so silence between observations is one
    # cell's bound, never the whole run.
    my %obs;
    my $err_path = File::Spec->catfile( $PRIVATE_TMP, 'driver-stderr.txt' );
    open my $saved_err, '>&', \*STDERR or die "cannot save stderr: $!";
    open STDERR, '>', $err_path or die "cannot redirect stderr: $!";
    my $pid = open my $dfh, '-|', @argv;
    open STDERR, '>&', $saved_err or die "cannot restore stderr: $!";
    close $saved_err;
    if ( !$pid ) {
        $DRIVER_EXIT   = -1;
        $DRIVER_STDERR = "cannot launch the driver: $!";
        return \%obs;
    }
    while ( my $line = <$dfh> ) {
        next if $line !~ /^OBS (\{.*\})/;
        my $decoded = eval { JSON::PP->new->decode($1) };
        next if !$decoded || ref $decoded ne 'HASH';
        next if !$decoded->{check};
        $obs{ $decoded->{check} } = $decoded;
        diag "driver observation: $decoded->{check}";
    }
    close $dfh;
    $DRIVER_EXIT = $?;
    if ( open my $efh, '<', $err_path ) {
        local $/;
        $DRIVER_STDERR = <$efh> // '';
        close $efh;
    }
    return \%obs;
}

sub _out_segments {
    my ($text) = @_;
    return undef if !defined $text;
    my @parts = split /\n/, $text, -1;
    pop @parts if @parts && $parts[-1] eq '';
    return \@parts;
}

sub _segments_match {
    my ( $segments, $first, @rest ) = @_;
    return 0 if !$segments || ref $segments ne 'ARRAY';
    return 0 if @$segments != @rest + 1;
    return 0 if $segments->[0] !~ /^\Q$first\E \d+$/;
    for my $i ( 0 .. $#rest ) {
        return 0 if $segments->[ $i + 1 ] ne $rest[$i];
    }
    return 1;
}

SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'server: the WebSocket server starts' );
}

SKIP: {
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !$NODE;
    skip 'node is not available', 78 if !$NODE;
    skip 'the WebSocket server did not start', 78 if !$started;

    my $obs = _run_driver();

    subtest 'the driver ran clean' => sub {
        is( $DRIVER_EXIT, 0, 'the driver exits with status 0' )
          or diag "driver stderr: $DRIVER_STDERR";
        ok( $obs->{done}, 'the driver reached its final observation' );
    };

    subtest 'surface: runCommand exists and the streaming calls stand' => sub {
        my $surface = $obs->{runcmd_surface} || {};
        ok( $surface->{present}, 'D2WS.runCommand is a function' );
        for my $call (qw(connect subscribe unsubscribe resubscribe send onstate unsubscribeAll close)) {
            is( ( $surface->{calls} || {} )->{$call}, 'function',
                "D2WS.$call is still a function" );
        }
    };

    subtest 'success: a finite command resolves with its complete output' => sub {
        my $cell = $obs->{runcmd_success} || {};
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        ok( !$cell->{rejected}, 'it does not reject' );
        ok( _segments_match( $cell->{segments}, 'start', 'alpha one', 'alpha two' ),
            'the resolution is the collected lines in order' );
        ok( !$cell->{resolvedHasTerminal}, 'the terminal frame is excluded' );
    };

    subtest 'a final partial line is part of the complete output' => sub {
        my $cell = $obs->{runcmd_partial_line} || {};
        ok( $cell->{settled}, 'the promise settles' );
        ok( !$cell->{rejected}, 'it does not reject' );
        ok( _segments_match( $cell->{segments}, 'start', 'whole line', 'tail-without-newline' ),
            'the unterminated tail is delivered as the last line' );
    };

    subtest 'a supplied identity is the name slot of the long form' => sub {
        my $cell = $obs->{runcmd_supplied_identity} || {};
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        ok( _segments_match( $cell->{segments}, 'start', 'alpha one', 'alpha two' ),
            'the named call runs the command' );
    };

    subtest 'two invocations under one supplied name join the same run' => sub {
        my $cell = $obs->{runcmd_joined_run} || {};
        ok( $cell->{aSettled} && $cell->{bSettled}, 'both promises settle' );
        ok( !$cell->{aRejected} && !$cell->{bRejected}, 'neither rejects' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'alpha one', 'alpha two' ),
            'the first resolves with the run output' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'alpha one', 'alpha two' ),
            'the second resolves with the run output' );
        ok( $cell->{sameEpoch}, 'both resolved on the one run, one start epoch' );
    };

    subtest 'two invocations in flight keep their outputs apart' => sub {
        my $cell = $obs->{runcmd_concurrent} || {};
        ok( $cell->{aSettled} && $cell->{bSettled}, 'both promises settle' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'alpha one', 'alpha two' ),
            'the first invocation resolves with its own output' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'beta one', 'beta two' ),
            'the second invocation resolves with its own output' );
    };

    subtest 'refusal: an unknown command rejects as refused and nothing wedges' => sub {
        my $cell = $obs->{runcmd_refusal} || {};
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        is( ( $cell->{rejected} || {} )->{kind}, 'refused', 'the rejection kind is refused' );
        is( ( $cell->{rejected} || {} )->{output}, '',
            'the rejection carries the output collected before it: none arrived' );
        ok( $cell->{followUpSettled}, 'a later invocation still settles' );
        ok( _segments_match( $cell->{followUpSegments}, 'start', 'alpha one', 'alpha two' ),
            'a later invocation resolves with its output' );
    };

    subtest 'the error closing line rejects as error and keeps the collected output' => sub {
        my $cell = $obs->{runcmd_error_variant} || {};
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        is( ( $cell->{rejected} || {} )->{kind}, 'error', 'the rejection kind is error' );
        ok( _segments_match( $cell->{outputSegments}, 'start', 'alpha one', 'alpha two' ),
            'the error carries the output collected before the closing line' );
        ok( defined $cell->{followEpoch},
            'a fresh benign run under the same name is observed afterwards' );
    };

    subtest 'cleanup after success: the identity is free for a fresh run' => sub {
        my $cell = $obs->{runcmd_cleanup_success} || {};
        ok( $cell->{settled}, 'the promise settles' );
        ok( defined $cell->{firstEpoch}, 'the consumed run carried a start epoch' );
        ok( defined $cell->{followEpoch} && defined $cell->{firstEpoch}
              && $cell->{followEpoch} > $cell->{firstEpoch},
            'an ordinary subscription afterwards starts a fresh run' );
        ok( $cell->{followSawTerminal}, 'the fresh run delivers its terminal frame' );
    };

    subtest 'a shared identity: the callers own handler is untouched by the cleanup' => sub {
        my $cell = $obs->{runcmd_shared_identity} || {};
        ok( $cell->{settledFirst} && $cell->{settledSecond}, 'both invocations settle' );
        ok( _segments_match( $cell->{firstSegments}, 'start', 'alpha one', 'alpha two' ),
            'the first invocation resolves with its output' );
        ok( _segments_match( $cell->{secondSegments}, 'start', 'alpha one', 'alpha two' ),
            'the second invocation resolves with its output' );
        is( $cell->{callerStartLines}, 2, 'the caller handler received both runs' );
        is( $cell->{callerAlphaOnes}, 2, 'the caller handler received both runs output' );
        is( $cell->{callerTerminals}, 2, 'the caller handler received both terminal frames' );
    };

    # Issue 701 diagnostic only, asserted nowhere: epochs and
    # producer state for the pre-549 fixed 8.5s follow.
    diag '701 diag old: ' . explain( $obs->{diag701_old} || {} );
    diag '701 diag delay: ' . explain( $obs->{diag701_delay} || {} );

    subtest 'timeout: a short timeout rejects as timeout and still cleans up' => sub {
        my $cell = $obs->{runcmd_timeout} || {};
        diag explain $cell;   # epochs: proof 1234 fresh-run red
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        is( ( $cell->{rejected} || {} )->{kind}, 'timeout', 'the rejection kind is timeout' );
        ok( defined $cell->{rejectedMs} && $cell->{rejectedMs} < 4000,
            'the rejection arrives on the caller timeout, not the command end' );
        my $out = _out_segments( ( $cell->{rejected} || {} )->{output} );
        ok( $out && @$out >= 1 && $out->[0] =~ /^start \d+$/,
            'the rejection carries the output collected before the timeout' );
        ok( ( $cell->{statusPremise} || {} )->{seen}
              && ( $cell->{statusPremise} || {} )->{gone},
            'premise: status saw the abandoned identity standing, then a whole snapshot without it' );
        ok( defined $cell->{followEpoch} && defined $cell->{windowStartEpoch}
              && $cell->{followEpoch} > $cell->{windowStartEpoch} + 4,
            'an ordinary subscription afterwards starts a fresh run, not the abandoned one' );
    };

    subtest 'cancellation: aborting the signal rejects as cancelled and cleans up' => sub {
        my $cell = $obs->{runcmd_cancel} || {};
        diag explain $cell;   # epochs: proof 1234 fresh-run red
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        is( ( $cell->{rejected} || {} )->{kind}, 'cancelled', 'the rejection kind is cancelled' );
        my $out = _out_segments( ( $cell->{rejected} || {} )->{output} );
        ok( $out && @$out <= 1 && ( !@$out || $out->[0] =~ /^start \d+$/ ),
            'the rejection carries the output collected before the abort' );
        ok( ( $cell->{statusPremise} || {} )->{seen}
              && ( $cell->{statusPremise} || {} )->{gone},
            'premise: status saw the abandoned identity standing, then a whole snapshot without it' );
        ok( defined $cell->{followEpoch} && defined $cell->{windowStartEpoch}
              && $cell->{followEpoch} > $cell->{windowStartEpoch} + 4,
            'an ordinary subscription afterwards starts a fresh run, not the abandoned one' );
    };

    subtest 'an already-aborted signal rejects before anything is subscribed' => sub {
        my $cell = $obs->{runcmd_pre_aborted} || {};
        ok( $cell->{settled}, 'the promise settles' );
        is( ( $cell->{rejected} || {} )->{kind}, 'cancelled', 'the rejection kind is cancelled' );
        is( ( $cell->{rejected} || {} )->{output}, '',
            'the rejection carries no output' );
        is( $cell->{preAbortSubscribeCalls}, 0, 'the helper did not call subscribe' );
        ok( defined $cell->{followEpoch} && defined $cell->{callEpoch}
              && $cell->{followEpoch} >= $cell->{callEpoch} + 2,
            'the run an ordinary subscription observes starts only then' );
    };

    subtest 'connection failure: no server listening rejects as connection' => sub {
        my $cell = $obs->{runcmd_connection} || {};
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        is( ( $cell->{rejected} || {} )->{kind}, 'connection', 'the rejection kind is connection' );
        is( ( $cell->{rejected} || {} )->{output}, '',
            'the rejection carries the output collected before it: none arrived' );
    };

    subtest 'connection: the socket closing mid-call rejects as connection and cleans up' => sub {
        my $cell = $obs->{runcmd_socket_close} || {};
        diag explain $cell;   # epochs: proof 1261 fresh-run red
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1, 'it settles exactly once' );
        is( ( $cell->{rejected} || {} )->{kind}, 'connection', 'the rejection kind is connection' );
        my $out = _out_segments( ( $cell->{rejected} || {} )->{output} );
        ok( $out && @$out >= 1 && $out->[0] =~ /^start \d+$/,
            'the rejection carries the output collected before the close' );
        ok( ( $cell->{statusPremise} || {} )->{seen}
              && ( $cell->{statusPremise} || {} )->{gone},
            'premise: status saw the abandoned identity standing, then a whole snapshot without it' );
        ok( defined $cell->{followEpoch} && defined $cell->{windowStartEpoch}
              && $cell->{followEpoch} > $cell->{windowStartEpoch} + 4,
            'an ordinary subscription afterwards starts a fresh run, not the abandoned one' );
    };

    subtest 'no timeout of the helper own when timeoutMs is absent' => sub {
        my $cell = $obs->{runcmd_no_default_timeout} || {};
        ok( $cell->{settled}, 'the promise settles' );
        ok( !$cell->{rejected}, 'it does not reject' );
        ok( _segments_match( $cell->{segments}, 'start', 'slow end' ),
            'a three-second command resolves with its output' );
        ok( defined $cell->{elapsedMs} && $cell->{elapsedMs} >= 2800,
            'the helper waited for the command to finish' );
    };

    subtest 'the stale close rejects a pending call as connection' => sub {
        my $cell = $obs->{runcmd_stale_close_rejects} || {};
        ok( $cell->{startDelivered},
            'premise: the command start line reached the library' );
        ok( $cell->{sawStale}, 'the stale state was actually entered' );
        ok( defined $cell->{silenceMs} && $cell->{silenceMs} >= 44000,
            'the stale state came only after the full silence window' );
        ok( $cell->{pendingAtStale},
            'the call was still pending when the stale state fired' );
        ok( $cell->{settled}, 'the promise settles' );
        is( $cell->{settles}, 1,
            'it settles exactly once, through the reconnect and the resumed window' );
        is( ( $cell->{rejected} || {} )->{kind}, 'connection',
            'the rejection kind is connection' );
        is( ( $cell->{rejected} || {} )->{message},
            'D2WS.runCommand: the connection closed while the command was pending',
            'the rejection names the close while pending' );
        ok( !defined $cell->{resolved}, 'it does not resolve' );
        my $out = _out_segments( ( $cell->{rejected} || {} )->{output} );
        ok( $out && @$out == 1 && $out->[0] =~ /^start \d+$/,
            'the rejection carries the output before the silence and no resumed line' );
        # Proof 1215, Windows: stale at the full window plus
        # the one-second check, then a close handshake that
        # took most of the three seconds the next cell then allowed,
        # lands past 48 without the command ending anything:
        # kind connection and no resumed line above already
        # prove that. The bound that bites is settle-after-
        # stale below; this cell holds the silence floor.
        diag( 'stale silence ms: ' . ( $cell->{silenceMs} // 'undef' )
              . ' settle after silence ms: '
              . ( $cell->{settleAfterSilenceMs} // 'undef' )
              . ' settle after stale ms: '
              . ( $cell->{settleAfterStaleMs} // 'undef' ) );
        ok( defined $cell->{settleAfterSilenceMs}
              && $cell->{settleAfterSilenceMs} >= 44000,
            'the close settles the call only after the full silence window' );
        # The watchdog bound plus scheduling (CodeRabbit,
        # PR 566): a native close anywhere inside the five
        # seconds is valid, and a close that never lands is
        # completed at five - the old three second bound
        # failed both, on a platform timing this fixture
        # does not force. The fake-transport cells in t/1177
        # discriminate the five seconds themselves.
        ok( defined $cell->{settleAfterStaleMs}
              && $cell->{settleAfterStaleMs} >= 0
              && $cell->{settleAfterStaleMs} < 7500,
            'the call settles on the stale close itself, inside the watchdog bound' );
        my $states = $cell->{states} || [];
        my ($stale_i) = grep { $states->[$_] eq 'stale' } 0 .. $#$states;
        my ($close_i) = grep { $states->[$_] eq 'close' } 0 .. $#$states;
        my ($again_i) = grep { $states->[$_] eq 'reconnected' } 0 .. $#$states;
        ok( defined $stale_i && defined $close_i && $close_i > $stale_i,
            'the states run stale then close' );
        ok( defined $again_i && defined $close_i && $again_i > $close_i,
            'the library reconnects after the stale close' );
        ok( defined $stale_i
              && !( grep { $_ eq 'open' } @{$states}[ $stale_i .. $#$states ] ),
            'no open state resurrects the stale socket' );
    };

    subtest 'guard: an ordinary subscription runs undisturbed alongside' => sub {
        my $cell = $obs->{runcmd_guard_streaming} || {};
        ok( $cell->{oneShotSettled}, 'the one-shot call settles' );
        ok( _segments_match( $cell->{oneShotSegments}, 'start', 'alpha one', 'alpha two' ),
            'the one-shot call resolves with its output' );
        ok( $cell->{guardSawStart}, 'the ordinary subscription received its run' );
        ok( !$cell->{guardSawRefusal}, 'the ordinary subscription saw no refusal' );
        ok( defined $cell->{ticksAtUnsub} && $cell->{ticksAtUnsub} >= 2,
            'the ordinary subscription kept receiving ticks' );
        is( $cell->{ticksGrewAfterUnsub}, 0,
            'the ordinary unsubscribe still stops its delivery' );
    };

    subtest 'validation: a missing command rejects as invalid, distinct from error' => sub {
        my $cell = $obs->{runcmd_invalid_kind} || {};
        ok( $cell->{settled}, 'the call settles' );
        ok( $cell->{rejected}, 'it rejects' );
        is( $cell->{rejected} ? $cell->{rejected}{kind} : undef,
            'invalid', 'the kind is invalid' );
    };

    subtest 'explicit close: D2WS.close settles a pending call as connection' => sub {
        my $cell = $obs->{runcmd_explicit_close} || {};
        ok( $cell->{settled}, 'the call settles' );
        ok( $cell->{rejected}, 'it rejects' );
        is( $cell->{rejected} ? $cell->{rejected}{kind} : undef,
            'connection', 'the kind is connection' );
    };

    subtest 'state handler cleanup: a settled call leaves the handler count at its baseline' => sub {
        my $cell = $obs->{runcmd_state_handler_cleanup} || {};
        ok( $cell->{settled}, 'the call settles' );
        is( $cell->{registeredDuringCall}, 1,
            'the call registered one state handler' );
        is_deeply( $cell->{callsAfter}, $cell->{callsAtSettle},
            'no state change after settlement reaches the settled call handler' );
    };

    subtest 'joined calls: an early settlement removes only its own handler and sends no unsubscribe' => sub {
        my $cell = $obs->{runcmd_joined_early_settle} || {};
        ok( $cell->{aSettled}, 'the first call settles' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'timeout', 'the first call rejects as timeout' );
        ok( $cell->{bSettled}, 'the second call still settles' );
        ok( !$cell->{bRejected}, 'the second call does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow end' ),
            'the second call receives the run output and its closing line' );
    };

    subtest 'replacement: a pending call under a supplied name follows the replacement run' => sub {
        my $cell = $obs->{runcmd_replacement_follows} || {};
        ok( $cell->{bSettled}, 'the replacing call settles' );
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        my $segs = $cell->{aSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the first call receives the replacement run output to its end' );
        my $b_epoch = $cell->{bStartEpoch};
        ok( ( defined $b_epoch
              && grep { $_ == $b_epoch } @{ $cell->{aStartEpochs} || [] } ),
            'the first call received the replacement run start line' );
    };

    subtest 'closing lines match the subscribed command exactly: a lookalike line does not end the call' => sub {
        my $cell = $obs->{runcmd_decoy_close} || {};
        ok( $cell->{settled}, 'the success-lookalike call settles' );
        ok( !$cell->{rejected}, 'it does not reject' );
        ok( _segments_match( $cell->{segments}, 'start',
                "Command 'runfix.other' finished - stream ended",
                'after decoy' ),
            'the lookalike line is collected as output and the call runs to its own closing line' );
        my $ecell = $obs->{runcmd_decoy_error} || {};
        ok( $ecell->{settled}, 'the error-lookalike call settles' );
        ok( !$ecell->{rejected}, 'it does not reject as error' );
        ok( _segments_match( $ecell->{segments}, 'start',
                "Command 'runfix.other' finished - output could not be read, stream ended",
                'after decoy' ),
            'the error lookalike is collected as output too' );
    };

    subtest 'whitespace command: no non-space word rejects as invalid, never a raw error' => sub {
        my $cell = $obs->{runcmd_whitespace_invalid} || {};
        ok( $cell->{aSettled}, 'the whitespace-only call settles' );
        ok( $cell->{aRejected}, 'it rejects' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'invalid', 'the kind is invalid' );
        ok( $cell->{aRejected} && defined $cell->{aRejected}{output},
            'the rejection carries the output property' );
        is( $cell->{aRejected} ? $cell->{aRejected}{output} : undef,
            '', 'the output is empty' );
        ok( $cell->{bSettled}, 'the leading-whitespace call settles' );
        ok( !$cell->{bRejected}
              || ( defined $cell->{bRejected}{kind}
                && defined $cell->{bRejected}{output} ),
            'any rejection of it carries a kind and the output property' );
    };

    subtest 'supplied name equal to the command: the call resolves on the real closing line' => sub {
        my $cell = $obs->{runcmd_identity_is_command} || {};
        ok( $cell->{settled}, 'the call settles' );
        ok( !$cell->{rejected}, 'it does not reject' );
        ok( _segments_match( $cell->{segments}, 'start', 'alpha one', 'alpha two' ),
            'it resolves with the run output' );
    };

    subtest 'vacated identity: a later call on the followed-from identity subscribes and completes' => sub {
        my $cell = $obs->{runcmd_vacated_identity} || {};
        ok( $cell->{aSettled}, 'the first call settles through the replacement' );
        ok( $cell->{bSettled}, 'the replacing call settles' );
        ok( $cell->{cSettled}, 'the later call on the vacated identity settles' );
        ok( !$cell->{cRejected}, 'the later call does not reject' );
        ok( _segments_match( $cell->{cSegments}, 'start', 'slow end' ),
            'the later call receives its own run output and closing line' );
    };

    subtest 'early settle: a watching call settling early leaves its replacement subscribed' => sub {
        my $cell = $obs->{runcmd_early_settle} || {};
        ok( $cell->{aSettled}, 'the first call settles' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'cancelled', 'the first call rejects as cancelled' );
        ok( $cell->{bSettled}, 'the replacement still settles' );
        ok( !$cell->{bRejected}, 'the replacement does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow end' ),
            'the replacement completes on its own run' );
    };

    subtest 'short-form pair: no promotion onto the second stream' => sub {
        my $cell = $obs->{runcmd_short_form_no_follow} || {};
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'mark none', 'slow end' ),
            'the first call settles on its own run output only' );
        ok( $cell->{bSettled}, 'the second call settles' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'mark again', 'slow end' ),
            'the second call settles on its own run too' );
    };

    subtest 'duplicate watches: two declarations of one replacement promote the first call once' => sub {
        my $cell = $obs->{runcmd_duplicate_watches} || {};
        ok( $cell->{bStood},
            'the replacement producer stood before the second declaration' );
        ok( $cell->{b1Settled}, 'the first declaring call settles' );
        ok( _segments_match( $cell->{b1Segments}, 'start', 'slow end' ),
            'the first declaring call completes on the replacement run' );
        ok( $cell->{b2Settled}, 'the second declaring call settles' );
        ok( _segments_match( $cell->{b2Segments}, 'start', 'slow end' ),
            'the second declaring call completes on the replacement run' );
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        my $segs = $cell->{aSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the first call receives the replacement output to its end' );
        my $b_epoch = $cell->{b1StartEpoch};
        ok( ( defined $b_epoch
              && grep { $_ == $b_epoch } @{ $cell->{aStartEpochs} || [] } ),
            'the first call received the replacement start line' );
    };

    subtest 'unretired vacated entry: a later call on the original arguments runs afresh' => sub {
        my $cell = $obs->{runcmd_unretired_vacated} || {};
        ok( $cell->{aSettled}, 'the aborting call settles' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'cancelled', 'the aborting call rejects as cancelled' );
        ok( $cell->{bSettled}, 'the replacement settles' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow end' ),
            'the replacement completes on its own run' );
        ok( $cell->{cSettled}, 'the later call settles' );
        ok( !$cell->{cRejected}, 'the later call does not reject' );
        ok( _segments_match( $cell->{cSegments}, 'start', 'slow end' ),
            'the later call completes on a run' );
        ok( defined $cell->{cStartEpoch}
              && defined $cell->{bStartEpoch}
              && $cell->{cStartEpoch} > $cell->{bStartEpoch},
            'the later call run is a fresh run of its own' );
    };

    subtest 'return to earlier arguments: the third call follows the group to the replacement' => sub {
        my $cell = $obs->{runcmd_return_to_earlier} || {};
        ok( $cell->{bStood},
            'the replacement producer stood before the third call' );
        ok( $cell->{bSettled}, 'the replacement settles' );
        ok( $cell->{aSettled}, 'the first call settles on the replacement' );
        ok( $cell->{cSettled}, 'the third call settles' );
        ok( !$cell->{cRejected}, 'the third call does not reject' );
        my $segs = $cell->{cSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the third call receives the replacement output to its end' );
        my $b_epoch = $cell->{bStartEpoch};
        ok( ( defined $b_epoch
              && grep { $_ == $b_epoch } @{ $cell->{cStartEpochs} || [] } ),
            'the third call received the replacement start line' );
    };

    subtest 'discarded watch: a refused second replacement leaves the first call on the first replacement' => sub {
        my $cell = $obs->{runcmd_discarded_watch} || {};
        ok( $cell->{bStood},
            'the replacement producer stood before the third call was declared' );
        ok( $cell->{removed}, 'the fixture executable was removed' );
        ok( $cell->{cSettled}, 'the second replacement settles' );
        is( $cell->{cRejected} ? $cell->{cRejected}{kind} : undef,
            'refused', 'the second replacement rejects as refused' );
        ok( $cell->{bSettled}, 'the first replacement settles' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow end' ),
            'the first replacement completes on its run' );
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        my $segs = $cell->{aSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the first call receives the first replacement output to its end' );
        my $b_epoch = $cell->{bStartEpoch};
        ok( ( defined $b_epoch
              && grep { $_ == $b_epoch } @{ $cell->{aStartEpochs} || [] } ),
            'the first call received the first replacement start line' );
    };

    subtest 'refused replacement: the first call keeps its binding and receives its run' => sub {
        my $cell = $obs->{runcmd_refused_replacement} || {};
        ok( $cell->{sawStart}, 'the first run stood before the removal' );
        ok( $cell->{removed}, 'the fixture executable was removed' );
        ok( $cell->{bSettled}, 'the attempted replacement settles' );
        is( $cell->{bRejected} ? $cell->{bRejected}{kind} : undef,
            'refused', 'the attempted replacement rejects as refused' );
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the first call receives its own run output and closing line' );
    };

    subtest 'page subscribe declares: the pending call follows, and keeps its binding when refused' => sub {
        my $cell = $obs->{runcmd_page_subscribe_declares} || {};
        ok( $cell->{a1Settled}, 'the first call settles' );
        ok( !$cell->{a1Rejected}, 'the first call does not reject' );
        my $segs = $cell->{a1Segments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the first call receives the page-declared run output to its end' );
        is( scalar @{ $cell->{a1StartEpochs} || [] }, 2,
            'the first call received both runs start lines' );
        ok( $cell->{removed}, 'the fixture executable was removed' );
        ok( $cell->{a2Settled}, 'the second call settles' );
        ok( !$cell->{a2Rejected}, 'the second call does not reject' );
        ok( _segments_match( $cell->{a2Segments}, 'start', 'slow end' ),
            'the second call keeps its binding and completes on its own run' );
    };

    subtest 'deferred carries: a later declaration carries the retirement, and the retry runs afresh' => sub {
        my $cell = $obs->{runcmd_deferred_carries} || {};
        ok( $cell->{a0Stood}, 'the earlier run stood' );
        ok( $cell->{aStood}, 'the first run stood' );
        ok( $cell->{bStood}, 'the first replacement stood' );
        ok( $cell->{aSettled}, 'the first call settles on its abort' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'cancelled', 'the first call rejects as cancelled' );
        ok( $cell->{cStood}, 'the second replacement stood' );
        ok( $cell->{bSettled}, 'the first replacement settles' );
        ok( !$cell->{bRejected}, 'the first replacement does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow end' ),
            'the first replacement completes on the second replacement run' );
        ok( $cell->{cSettled}, 'the second replacement settles' );
        ok( !$cell->{cRejected}, 'the second replacement does not reject' );
        ok( _segments_match( $cell->{cSegments}, 'start', 'slow end' ),
            'the second replacement resolves with its own run output' );
        ok( $cell->{a0Settled}, 'the earlier call settles on the second replacement' );
        ok( $cell->{a2Stood}, 'the retry subscribes a fresh run of its own' );
        ok( $cell->{a2Settled}, 'the retry settles' );
        ok( !$cell->{a2Rejected}, 'the retry does not reject' );
        ok( _segments_match( $cell->{a2Segments}, 'start', 'slow end' ),
            'the retry completes on a fresh run of its own' );
    };

    subtest 'last detach: the handlerless entry stops reporting live when the group empties' => sub {
        my $cell = $obs->{runcmd_deferred_last_detach} || {};
        ok( $cell->{aStood}, 'the shared run stood' );
        ok( $cell->{bStood}, 'the second run stood' );
        ok( $cell->{probeSeeded}, 'the handlerless entry was staged without sending its verb' );
        ok( $cell->{a1Settled}, 'the first call settles on the shared abort' );
        is( $cell->{a1Rejected} ? $cell->{a1Rejected}{kind} : undef,
            'cancelled', 'the first call rejects as cancelled' );
        ok( $cell->{a2Settled}, 'the second call settles on the shared abort' );
        is( $cell->{a2Rejected} ? $cell->{a2Rejected}{kind} : undef,
            'cancelled', 'the second call rejects as cancelled' );
        ok( $cell->{probeStillLive}, 'the handlerless entry is still live after A detaches' );
        ok( $cell->{bSettled}, 'B settles on its own abort, leaving the group empty' );
        is( $cell->{bRejected} ? $cell->{bRejected}{kind} : undef,
            'cancelled', 'B rejects as cancelled' );
        ok( $cell->{probeStood}, 'a fresh producer for the swept identity stands before the release' );
        ok( $cell->{probeStart},
            'an ordinary subscription to the swept identity starts a fresh run' );
    };

    subtest 'resubscribe declares: the pending call follows a replacement declared by resubscribe' => sub {
        my $cell = $obs->{runcmd_resubscribe_declares} || {};
        ok( $cell->{aSettled}, 'the call settles' );
        ok( !$cell->{aRejected}, 'the call does not reject' );
        my $segs = $cell->{aSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the call receives the resubscribed run output to its end' );
        ok( ( grep { $_ eq 'slow5 b' } @$segs ),
            'the output is the resubscribed run own, named by its arguments' );
    };

    subtest 'declaration order: the socket-open replay does not move the newer call backward' => sub {
        my $cell = $obs->{runcmd_declaration_order_replay} || {};
        ok( !$cell->{gateFailed},
            'the staging gate released on the older run first delivered frame' );
        ok( $cell->{bSettled}, 'the newer call settles' );
        ok( !$cell->{bRejected}, 'the newer call does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow5 again', 'slow end' ),
            'the newer call completes on its own run' );
        ok( $cell->{aSettled}, 'the older call settles' );
        ok( !$cell->{aRejected}, 'the older call does not reject' );
        my $segs = $cell->{aSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the older call receives the replacement run output to its end' );
        ok( ( grep { defined $_ && defined $cell->{bStartEpoch} && $_ == $cell->{bStartEpoch} }
                @{ $cell->{aStartEpochs} || [] } ),
            'the older call output includes the replacement run start' );
    };

    subtest 'declaration order: resubscribe of an older spelling does not move the replacement call' => sub {
        my $cell = $obs->{runcmd_declaration_order_resubscribe} || {};
        ok( $cell->{aStood}, 'the first run stood' );
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( !$cell->{bSettledEarly},
            'the replacement call does not settle on the resubscribed older run' );
        ok( $cell->{bSettled}, 'the replacement call settles on its own release' );
        ok( !$cell->{bRejected}, 'the replacement call does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow end' ),
            'the replacement call completes on its own run' );
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        my $segs = $cell->{aSegments} || [];
        is( @$segs ? $segs->[-1] : undef, 'slow end',
            'the first call receives the replacement run output to its end' );
    };

    subtest 'deferred leave on refusal: the server unsubscribe is sent for the locally retired identity' => sub {
        my $cell = $obs->{runcmd_deferred_leave_on_refusal} || {};
        ok( $cell->{aStood}, 'the first run stood' );
        ok( $cell->{removed}, 'the replacement fixture is removed before it is requested' );
        ok( $cell->{aSettled}, 'the first call settles on its abort' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'cancelled', 'the first call rejects as cancelled' );
        ok( $cell->{bSettled}, 'the replacement call settles' );
        is( $cell->{bRejected} ? $cell->{bRejected}{kind} : undef,
            'refused', 'the replacement call rejects as refused' );
        ok( $cell->{leaveSent},
            'the unsubscribe for the vacated identity is sent when the replacement is refused' );
    };

    subtest 'short-form abort: the aborted entry is retired when the group ends' => sub {
        my $cell = $obs->{runcmd_short_form_abort_leaves_entry} || {};
        ok($cell->{aSettled}, 'the first call settles');
        is(($cell->{aRejected} || {})->{kind}, 'cancelled',
            'the first call rejects as cancelled');
        ok($cell->{bSettled}, 'the second call settles');
        is_deeply(
            [map { /^start \d+$/ ? 'start' : $_ }
                @{ $cell->{bSegments} || [] }],
            ['start', 'slow end'],
            'the second call completes on its own run');
        ok($cell->{cVerbSent},
            'the later call sends its subscription for the first identity');
        ok($cell->{cSettled}, 'the later call settles');
        is_deeply(
            [map { /^start \d+$/ ? 'start' : $_ }
                @{ $cell->{cSegments} || [] }],
            ['start', 'slow end'],
            'the later call completes on a fresh run');
    };

    subtest 'revival of a completed identity: the displaced call follows it as a replacement' => sub {
        my $cell = $obs->{runcmd_revival_completed_follows} || {};
        ok($cell->{bSettled}, 'the first run of the identity completes');
        ok($cell->{aStood}, 'the displaced call run stood');
        ok($cell->{b2Settled}, 'the revived run completes');
        ok($cell->{aSettledEarly},
            'the displaced call settles on the revived run without its own release');
        ok( _segments_match( $cell->{aSegmentsEarly},
                'start', 'slow9 wait1 b', 'slow end' ),
            'the displaced call completes on the revived run output' );
    };

    subtest 'refused declarations in one group: a non-latest refusal still rolls back' => sub {
        my $cell = $obs->{runcmd_refused_nonlatest_rollback} || {};
        ok($cell->{aStood}, 'the standing call run stood');
        ok($cell->{bRefused}, 'the first declaration is refused');
        ok($cell->{cRefused}, 'the second declaration is refused');
        ok($cell->{verbSent},
            'the resubscribe of the standing call sends its verb');
    };

    subtest 'setup throw on the same instance: the retry cancellation sends its unsubscribe' => sub {
        my $cell = $obs->{runcmd_setup_throw_retry_cancels} || {};
        ok($cell->{setupConsumedThrow}, 'the first helper setup consumes the armed throw');
        ok($cell->{aSettled}, 'the first call settles');
        is(($cell->{aRejected} || {})->{kind}, 'connection',
            'the first call rejects as connection');
        ok($cell->{bStood}, 'the retry run stood');
        ok($cell->{bSettled}, 'the retry settles on its cancellation');
        ok($cell->{leaveSent},
            'the retry cancellation sends its unsubscribe');
    };

    subtest 'watch with a timer declaration: the call is carried by the watched run' => sub {
        my $cell = $obs->{runcmd_watch_timer_declaration} || {};
        ok($cell->{aStood}, 'the call run stood');
        ok($cell->{bStood}, 'the watched run stood');
        ok($cell->{bClosingQueued},
            'the watched run closing frame is queued before C declares');
        ok($cell->{refusalQueued},
            'the refusal is queued before delivery');
        ok($cell->{closingFirst},
            'the refusal for C is queued behind the closing frame for B');
        ok($cell->{refusedSeen}, 'the timer declaration is refused');
        ok($cell->{aSettled}, 'the call settles on the watched run');
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the call completes on the watched run to its end' );
    };

    subtest 'short-form cancellation with other arguments pending: the call leaves at once' => sub {
        my $cell = $obs->{runcmd_short_form_other_args_leave} || {};
        ok($cell->{aStood}, 'the first call run stood');
        ok($cell->{bStood}, 'the second call run stood');
        ok($cell->{aSettled}, 'the first call settles on its cancellation');
        ok($cell->{leaveSent},
            'the cancellation sends the leave for its exact identity');
        ok($cell->{bSettled}, 'the second call completes');
    };

    subtest 'refused replacement then a successful one: the standing call follows the successful one' => sub {
        my $cell = $obs->{runcmd_refused_then_successful_replacement} || {};
        ok($cell->{aStood}, 'the standing call run stood');
        ok($cell->{bSettled}, 'the different replacement settles');
        is(($cell->{bRejected} || {})->{kind}, 'refused',
            'the different replacement is refused');
        ok($cell->{cStood}, 'the successful replacement run stood');
        ok($cell->{cSettled}, 'the successful replacement completes');
        ok($cell->{aSettledEarly},
            'the standing call settles on the successful replacement without its own release');
        ok( _segments_match( $cell->{aSegmentsEarly},
                'start', 'slow9 wait1 c', 'slow end' ),
            'the standing call completes on the successful replacement output' );
    };

    subtest 'stale confirmation of a spelling: the watching call is carried by the run it watches' => sub {
        my $cell = $obs->{runcmd_stale_confirmation_watch} || {};
        ok($cell->{c1Settled}, 'the first run of the spelling completes');
        ok($cell->{aStood}, 'the watching call run stood');
        ok($cell->{bStood}, 'the watched run stood');
        ok($cell->{bClosingQueued},
            'the watched run closing frame is queued before the new declaration');
        ok($cell->{refusalQueued},
            'the new declaration refusal is queued behind those frames');
        ok($cell->{bSettled}, 'the watched run settles');
        is(($cell->{c2Rejected} || {})->{kind}, 'refused',
            'the new declaration is refused');
        ok($cell->{aSettled}, 'the watching call settles on the watched run');
        ok( _segments_match( $cell->{aSegments},
                'start', 'slow9 wait1 b', 'slow end' ),
            'the watching call completes on the watched run output' );
    };

    subtest 'unsubscribed short-form call: no second leave and the retry is not refused' => sub {
        my $cell = $obs->{runcmd_unsubscribed_short_form_retry} || {};
        ok($cell->{aStood}, 'the first call run stood');
        ok($cell->{bStood}, 'the other-argument call run stood');
        ok($cell->{aSettled}, 'the first call settles on its cancellation');
        is($cell->{leavesForA}, 1,
            'exactly one leave goes out for the unsubscribed call');
        ok($cell->{retryStood}, 'the retry run stood');
        ok($cell->{retrySettled}, 'the retry settles');
        ok(!$cell->{retryRejected}, 'the retry is not refused');
        ok( _segments_match( $cell->{retrySegments}, 'start', 'slow end' ),
            'the retry completes on its run' );
        ok($cell->{bSettled}, 'the other-argument call completes');
    };

    subtest 'withdrawn replacement: resubscribe of the standing entry sends both verbs' => sub {
        my $cell = $obs->{runcmd_withdrawn_replacement_resubscribe} || {};
        ok($cell->{aStood}, 'the standing entry run stood');
        ok(!$cell->{bStood}, 'the withdrawn replacement never stood');
        ok($cell->{aEmitted}, 'the standing entry emitted to its end');
        is_deeply( $cell->{resubVerbs},
            [ 'unsubscribe ws:cmd:rz:runfix.slow7?wait1 a',
              'ws:cmd:rz:runfix.slow7?wait1 a' ],
            'resubscribe sends the leave and the bare identity for the standing entry' );
    };

    subtest 'unsubscribed named call alone: no second leave and the retry is not refused' => sub {
        my $cell = $obs->{runcmd_unsubscribed_named_retry} || {};
        ok($cell->{aStood}, 'the named call run stood');
        ok($cell->{aSettled}, 'the named call settles on its cancellation');
        is($cell->{leavesForA}, 1,
            'exactly one leave goes out for the unsubscribed named call');
        ok($cell->{retryStood}, 'the retry run stood');
        ok($cell->{retrySettled}, 'the retry settles');
        ok(!$cell->{retryRejected}, 'the retry is not refused');
        ok( _segments_match( $cell->{retrySegments}, 'start', 'slow end' ),
            'the retry completes on its run' );
    };

    subtest 'withdrawn accepted replacement: resubscribe restarts the displaced entry cleanly' => sub {
        my $cell = $obs->{runcmd_accepted_replacement_withdrawn} || {};
        ok( $cell->{bStood}, 'the replacement stood before the withdrawal' );
        is_deeply( $cell->{resubVerbs},
            [ 'unsubscribe ws:cmd:rz2:runfix.slow7?wait1 a',
              'ws:cmd:rz2:runfix.slow7?wait1 a' ],
            'resubscribe sends the leave and the bare identity' );
        ok( $cell->{aRestood}, 'the displaced entry restarts on the server' );
        ok( !$cell->{refusalSeen},
            'no refusal reaches the restarted entry' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the restarted entry receives its run output' );
        ok( $cell->{closingSeen},
            'the closing frame arrives for the restarted run' );
    };

    subtest 'group leave ownership: the last cancellation detaches the standing run' => sub {
        my $cell = $obs->{runcmd_group_leave_ownership} || {};
        ok( $cell->{aStood} && $cell->{bStood}, 'both calls stood' );
        ok( $cell->{bSettled} && $cell->{bRejected}
                && $cell->{bRejected}{kind} eq 'cancelled',
            'the second call rejects cancelled' );
        is_deeply( $cell->{leavesAfterB},
            [ 'unsubscribe ws:cmd:x2:runfix.slow7?wait1' ],
            'cancelling the second call sends no leave of its own' );
        ok( $cell->{aSettled} && $cell->{aRejected}
                && $cell->{aRejected}{kind} eq 'cancelled',
            'the first call rejects cancelled' );
        ok( ( grep { $_ eq 'unsubscribe ws:cmd:x2:runfix.slow7?wait2' }
                @{ $cell->{leavesAfterA} || [] } ) == 1,
            'the last cancellation sends the leave for the standing run' );
        is( scalar( @{ $cell->{leavesAfterA} || [] } ), 2,
            'exactly two leaves go out in all' );
    };

    subtest 'unsent replacement withdrawn: the standing entry replays on reconnect' => sub {
        my $cell = $obs->{runcmd_unsent_replacement_withdrawn} || {};
        diag explain $cell;
        ok( $cell->{bStood}, 'the earlier replacement stood' );
        ok( $cell->{aStood}, 'the standing entry stood before the drop' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the standing entry replays on the reconnect and receives its run output' );
        ok( $cell->{closingSeen},
            'the closing frame arrives for the replayed run' );
    };

    subtest 'unsent replacement withdrawn over a raw socket: Node client or server' => sub {
        my $cell = $obs->{runcmd_unsent_replacement_raw549} || {};
        diag explain $cell;
        ok( $cell->{bStood}, 'the earlier replacement stood' );
        ok( $cell->{aStood}, 'the standing entry stood before the drop' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the standing entry replays on the reconnect and receives its run output' );
        ok( $cell->{closingSeen},
            'the closing frame arrives for the replayed run' );
    };

    subtest 'disconnected resubscribe: the genuine refusal reaches both consumers' => sub {
        my $cell = $obs->{runcmd_disconnected_shield_refusal} || {};
        diag explain $cell;
        ok( $cell->{callStaged}, 'the close notification staged the joined call' );
        ok( $cell->{bStood}, 'the replacement stood before the withdrawal' );
        ok( $cell->{settled}, 'the joined call settles' );
        is( $cell->{rejected} ? $cell->{rejected}{kind} : undef,
            'refused', 'the joined call rejects as refused' );
        ok( $cell->{pageRefusals} && $cell->{pageRefusals} >= 1,
            'the page handler receives the refusal' );
        ok( $cell->{entryLiveAfterResubscribe},
            'the resubscribe made the displaced entry live before the helper' );
        ok( $cell->{replaySubscribeSent},
            'the reconnect sends the subscribe verb for the entry' );
        ok( !$cell->{replayLeaveSent},
            'the reconnect sends no leave for the entry' );
        ok( $cell->{pageRefusalExact},
            'the page refusal is the unknown-command refusal' );
        like( ($cell->{rejected} || {})->{message} || '',
            qr/Subscription refused: unknown command 'runfix\.slow7'/,
            'the helper rejection carries the unknown-command refusal' );
    };

    subtest 'shielded retry: the queued stale refusal does not reach the retry' => sub {
        my $cell = $obs->{runcmd_shielded_retry} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{settled}, 'the retry settles' );
        ok( !$cell->{rejected}, 'the retry is not rejected' );
        ok( _segments_match( $cell->{output}, 'start', 'slow end' ),
            'the retry receives its run output' );
    };

    subtest 'two stale leaves: both refusals are consumed, the joined call stands' => sub {
        my $cell = $obs->{runcmd_two_stale_leaves} || {};
        ok( $cell->{socketOpen}, 'the socket was open before the sequence' );
        ok( $cell->{settled}, 'the joined call settles' );
        ok( !$cell->{rejected}, 'the joined call is not rejected' );
        ok( _segments_match( $cell->{output}, 'start', 'slow end' ),
            'the joined call receives its run output' );
    };

    subtest 'unanswered groupmate: the stale-leave refusal does not reach the retry' => sub {
        my $cell = $obs->{runcmd_unanswered_groupmate} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{cRefusalHeld},
            'the groupmate refusal was in flight before the restore' );
        ok( $cell->{aRefusalHeld},
            'the leave refusal was in flight before the release' );
        ok( $cell->{heldCount} && $cell->{heldCount} >= 2,
            'both refusals were in flight together' );
        ok( $cell->{settled}, 'the joined call settles' );
        ok( !$cell->{rejected}, 'the joined call is not rejected' );
        my $segs = $cell->{segments} || [];
        ok( @$segs == 2 && $segs->[0] =~ /^start \d+$/ && $segs->[1] eq 'slow end',
            'the joined call receives its run output' );
    };

    subtest 'late declaration: the stale-leave refusal stays with the leave' => sub {
        my $cell = $obs->{runcmd_late_declaration} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{cStood}, 'the late declaration stood on its own marker' );
        ok( $cell->{aRefusalHeld},
            'the leave refusal was in flight before the release' );
        ok( $cell->{settled}, 'the joined call settles' );
        ok( !$cell->{rejected}, 'the joined call is not rejected' );
        my $segs = $cell->{segments} || [];
        ok( @$segs == 2 && $segs->[0] =~ /^start \d+$/ && $segs->[1] eq 'slow end',
            'the joined call receives its run output' );
    };

    subtest 'earlier output: the stale-leave count survives an earlier frame' => sub {
        my $cell = $obs->{runcmd_earlier_output} || {};
        ok( $cell->{aStood}, 'the earlier run stood' );
        ok( $cell->{oldFrameHeld},
            'the earlier frame was in flight before the leave' );
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{refusalHeld},
            'the leave refusal was in flight before the release' );
        ok( $cell->{settled}, 'the joined call settles' );
        ok( !$cell->{rejected}, 'the joined call is not rejected' );
        my $segs = $cell->{segments} || [];
        ok( @$segs == 2 && $segs->[0] =~ /^start \d+$/ && $segs->[1] eq 'slow end',
            'the joined call receives its run output' );
    };

    subtest 'two joined calls: both discard the earlier frame' => sub {
        my $cell = $obs->{runcmd_two_joined} || {};
        ok( $cell->{aStood}, 'the earlier run stood' );
        ok( $cell->{oldFrameHeld},
            'the earlier frame was in flight before the leave' );
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{refusalHeld},
            'the leave refusal was in flight before the release' );
        ok( $cell->{settledX} && $cell->{settledY}, 'both calls settle' );
        ok( !$cell->{xRejected} && !$cell->{yRejected},
            'neither call is rejected' );
        ok( $cell->{revivedHeld},
            'the current run start was queued before the release' );
        my $cur = $cell->{currentMarker};
        my $xs = $cell->{xSegments} || [];
        ok( defined $cur && @$xs == 2 && $xs->[0] eq "start $cur"
              && $xs->[1] eq 'slow end',
            'the first call returns only its own run output' );
        my $ys = $cell->{ySegments} || [];
        ok( defined $cur && @$ys == 2 && $ys->[0] eq "start $cur"
              && $ys->[1] eq 'slow end',
            'the second call returns only its own run output' );
    };

    subtest 'held line and a cancellation: the rejection carries decided output only' => sub {
        my $cell = $obs->{runcmd_held_line_cancel} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{cStood}, 'the groupmate stood before the leave' );
        ok( $cell->{lineHeld},
            'the start line was delivered while the count stood' );
        ok( $cell->{settled}, 'the call settles' );
        my $rej = $cell->{rejected} || {};
        is( $rej->{kind} || '', 'cancelled', 'the call rejects as cancelled' );
        is( $rej->{output} // 'x', '',
            'the held line is not in the rejection output' );
    };

    subtest 'promoted shield: the earlier frame stays out across promotion' => sub {
        my $cell = $obs->{runcmd_promoted_shield} || {};
        ok( $cell->{aStood}, 'the earlier run stood' );
        ok( $cell->{oldFrameHeld},
            'the earlier frame was in flight before the leave' );
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{refusalHeld},
            'the leave refusal was in flight before the release' );
        ok( $cell->{deliveredOld},
            'the earlier frame reached the call while the count stood' );
        ok( $cell->{revivedHeld},
            'the revived run start was queued before the promotion' );
        ok( $cell->{a2Stood}, 'the promoting run stood' );
        ok( $cell->{settledX}, 'the call settles' );
        ok( !$cell->{xRejected}, 'the call is not rejected' );
        my $xs = $cell->{xSegments} || [];
        ok( @$xs == 3 && $xs->[2] eq 'slow end',
            'the call returns the revived run and the promoting run output' );
        my $old = $cell->{oldMarker};
        ok( defined $old && !grep { $_ eq "start $old" } @$xs,
            'the earlier run start is not in the output' );
        my $rev = $cell->{revivedMarker};
        ok( defined $rev && @$xs >= 1 && $xs->[0] eq "start $rev",
            'the revived run start leads the output' );
        my $a2 = $cell->{a2Marker};
        ok( defined $rev && defined $a2
              && ( $cell->{xResolved} // '' ) eq
              "start $rev\nstart $a2\nslow end",
            'the complete output is the revived start, the promoting start, the end' );
    };

    subtest 'buffered prefix: later lines stay behind it across a replacement watch' => sub {
        my $cell = $obs->{runcmd_buffer_order} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{cStood}, 'the groupmate stood before the leave' );
        ok( $cell->{a1Held},
            'the first line was in flight before the release' );
        ok( $cell->{deliveredA1},
            'the first line reached the call while the count stood' );
        ok( $cell->{a2Queued},
            'the second line was queued before the replacement was declared' );
        ok( $cell->{settledX}, 'the call settles' );
        ok( !$cell->{xRejected}, 'the call is not rejected' );
        my $xs = $cell->{xSegments} || [];
        ok( @$xs >= 2 && $xs->[0] =~ /^start \d+$/ && $xs->[1] eq 'slow end',
            'the output keeps the first line ahead of the second' );
    };

    subtest 'silent leave: the current run keeps its output' => sub {
        my $cell = $obs->{runcmd_silent_leave} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{cStood}, 'the groupmate stood before the leave' );
        ok( $cell->{settled}, 'the joined call settles' );
        ok( !$cell->{rejected}, 'the joined call is not rejected' );
        my $segs = $cell->{segments} || [];
        ok( @$segs == 2 && $segs->[0] =~ /^start \d+$/ && $segs->[1] eq 'slow end',
            'the joined call receives its run output' );
    };

    subtest 'settled calls leave no declaration-tracking residue' => sub {
        my $cell = $obs->{runcmd_map_residue} || {};
        is( $cell->{resolvedCount}, 12, 'all twelve calls resolve successfully' );
        is( $cell->{spelling}, 0, 'no spelling mark outlives the settled calls' );
        is( $cell->{groups} || 0, 0,
            'no group key outlives the settled calls' );
        is( $cell->{confirmed} || 0, 0,
            'no confirmed entry outlives the settled calls' );
        is( $cell->{frames} || 0, 0,
            'no declaration frame outlives the settled calls' );
    };

    subtest 'succeeded leave: the later genuine refusal is delivered' => sub {
        my $cell = $obs->{runcmd_succeeded_leave_refusal} || {};
        ok( $cell->{bStood}, 'the replacement stood' );
        ok( $cell->{cStood}, 'the third declaration stood' );
        ok( $cell->{aRestarted},
            'the restarted producer was created before the removal' );
        ok( $cell->{dStood},
            'the held producer was dropped by a replacement' );
        ok( $cell->{settled}, 'the later call settles' );
        is( $cell->{rejected} ? $cell->{rejected}{kind} : undef,
            'refused', 'the later call rejects as refused' );
        ok( $cell->{pageRefusals} && $cell->{pageRefusals} >= 1,
            'the page handler receives the refusal' );
    };

    subtest 'close with a pending call: no unsubscribe is sent and the call settles locally' => sub {
        my $cell = $obs->{runcmd_close_sends_no_unsubscribe} || {};
        ok( $cell->{aStood}, 'the gated run stood' );
        ok( $cell->{aSettled}, 'the call settles on the close' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'connection', 'the call rejects as connection' );
        ok( !$cell->{unsubscribeSent},
            'no unsubscribe for the call identity is sent during the close' );
    };

    subtest 'refused sole declaration: the group ends with no latest standing' => sub {
        my $cell = $obs->{runcmd_refused_sole_declaration} || {};
        ok( $cell->{removed}, 'the fixture is removed before the only declaration' );
        ok( $cell->{aSettled}, 'the only declaration settles' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'refused', 'the only declaration rejects as refused' );
        ok( $cell->{restored}, 'the fixture is restored for the later calls' );
        ok( $cell->{bStood}, 'the second call run stood' );
        ok( $cell->{a2Stood}, 'the revived refused identity run stood' );
        ok( !$cell->{bSettledEarly},
            'the second call does not settle on the revived refused run' );
        ok( $cell->{a2Settled}, 'the revived call settles on its own run' );
        ok( _segments_match( $cell->{a2Segments}, 'start', 'slow9 wait1 a', 'slow end' ),
            'the revived call completes on its own run' );
        ok( $cell->{bSettled}, 'the second call settles on its own release' );
        ok( !$cell->{bRejected}, 'the second call does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'slow9 wait2 x', 'slow end' ),
            'the second call completes on its own run, named by its arguments' );
    };

    subtest 'setup throw: the call rejects as connection and a later call completes' => sub {
        my $cell = $obs->{runcmd_setup_throw} || {};
        ok( $cell->{aSettled}, 'the first call settles' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'connection', 'the first call rejects as connection, not the raw exception' );
        ok( $cell->{bSettled}, 'the later call settles' );
        ok( !$cell->{bRejected}, 'the later call does not reject' );
        ok( _segments_match( $cell->{bSegments}, 'start', 'alpha one', 'alpha two' ),
            'the later call completes on its run' );
    };

    subtest 'completed declaration: the group order stops naming the completed identity' => sub {
        my $cell = $obs->{runcmd_completed_declaration_released} || {};
        ok( $cell->{aStood}, 'the first run stood' );
        ok( $cell->{aSettled}, 'the first call settles' );
        ok( !$cell->{aRejected}, 'the first call does not reject' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow9 wait1 a', 'slow end' ),
            'the first call completes on its own run' );
        ok( $cell->{removed}, 'the fixture is removed before the second call' );
        ok( $cell->{bSettled}, 'the second call settles' );
        is( $cell->{bRejected} ? $cell->{bRejected}{kind} : undef,
            'refused', 'the second call rejects as refused' );
        ok( $cell->{restored}, 'the fixture is restored for the later calls' );
        ok( $cell->{cStood}, 'the third call run stood' );
        ok( $cell->{dStood}, 'the revived completed identity run stood' );
        ok( !$cell->{cSettledEarly},
            'the third call does not settle on the revived completed run' );
        ok( $cell->{dSettled}, 'the revived call settles on its own run' );
        ok( _segments_match( $cell->{dSegments}, 'start', 'slow9 wait1 a', 'slow end' ),
            'the revived call completes on its own run' );
        ok( $cell->{cSettled}, 'the third call settles on its own release' );
        ok( !$cell->{cRejected}, 'the third call does not reject' );
        ok( _segments_match( $cell->{cSegments}, 'start', 'slow9 wait2 c', 'slow end' ),
            'the third call completes on its own run, named by its arguments' );
    };

    subtest 'watch survives a refused declaration: the call is carried by the watched run' => sub {
        my $cell = $obs->{runcmd_watch_survives_refused_declaration} || {};
        ok( $cell->{aStood}, 'the call run stood' );
        ok( $cell->{bStood}, 'the watched run stood' );
        ok( $cell->{refusedSeen}, 'the declaration made during the first frame is refused' );
        ok( $cell->{aSettled}, 'the call settles on the watched run' );
        ok( !$cell->{aRejected}, 'the call does not reject' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the call completes on the watched run to its end' );
    };

    subtest 'watch with the refusal before the frame: the call is carried as usual' => sub {
        my $cell = $obs->{runcmd_watch_refusal_before_frame} || {};
        ok( $cell->{aStood}, 'the call run stood' );
        ok( $cell->{bStood}, 'the watched run stood' );
        ok( $cell->{refusedSeen}, 'the declaration is refused before the watched run emits' );
        ok( $cell->{aSettled}, 'the call settles on the watched run' );
        ok( !$cell->{aRejected}, 'the call does not reject' );
        ok( _segments_match( $cell->{aSegments}, 'start', 'slow end' ),
            'the call completes on the watched run to its end' );
    };

    subtest 'cancel order, replacement first: the held replacement is detached' => sub {
        my $cell = $obs->{runcmd_cancel_replacement_first} || {};
        ok( $cell->{aStood}, 'the original run stood' );
        ok( $cell->{bStood}, 'the replacement run stood' );
        ok( $cell->{bSettled}, 'the replacement settles on its cancellation' );
        is( $cell->{bRejected} ? $cell->{bRejected}{kind} : undef,
            'cancelled', 'the replacement rejects as cancelled' );
        ok( $cell->{aSettled}, 'the original settles on its cancellation' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'cancelled', 'the original rejects as cancelled' );
        is( $cell->{leavesAfterFirst}, 0,
            'the first cancellation sends no group leave' );
        is( $cell->{leavesAfterLast}, 1,
            'the last cancellation sends exactly one group leave, before the producers are released' );
        ok( $cell->{cVerbSent},
            'the later call sends its subscription for the replacement identity' );
        ok( $cell->{cSettled}, 'the later call settles' );
        ok( !$cell->{cRejected}, 'the later call does not reject' );
        ok( _segments_match( $cell->{cSegments}, 'start', 'slow end' ),
            'the later call completes on a fresh run' );
    };

    subtest 'cancel order, original first: the group detaches and a later call completes' => sub {
        my $cell = $obs->{runcmd_cancel_original_first} || {};
        ok( $cell->{aStood}, 'the original run stood' );
        ok( $cell->{bStood}, 'the replacement run stood' );
        ok( $cell->{aSettled}, 'the original settles on its cancellation' );
        is( $cell->{aRejected} ? $cell->{aRejected}{kind} : undef,
            'cancelled', 'the original rejects as cancelled' );
        ok( $cell->{bSettled}, 'the replacement settles on its cancellation' );
        is( $cell->{bRejected} ? $cell->{bRejected}{kind} : undef,
            'cancelled', 'the replacement rejects as cancelled' );
        is( $cell->{leavesAfterFirst}, 0,
            'the first cancellation sends no group leave' );
        is( $cell->{leavesAfterLast}, 1,
            'the last cancellation sends exactly one group leave, before the producers are released' );
        ok( $cell->{cVerbSent},
            'the later call sends its subscription for the replacement identity' );
        ok( $cell->{cSettled}, 'the later call settles' );
        ok( !$cell->{cRejected}, 'the later call does not reject' );
        ok( _segments_match( $cell->{cSegments}, 'start', 'slow end' ),
            'the later call completes on a fresh run' );
    };
}

# Stop the server before the plan: nothing else does (no DESTROY in
# WebSocket, and GoRoutine's END drain leaves a running routine
# behind), so an unstopped serving thread slices into interpreter
# teardown. Proof 1312 hit exactly that on the VM leg - all 80
# subtests green, then panic: MUTEX_LOCK (22) in pad.c building a
# loop closure, no plan, exit 9. A stop() that dies on unproven
# teardown is a real finding, so it is surfaced, not swallowed.
$server->stop if $server && $started;

done_testing();

__END__

=head1 NAME

t/1125-websocket-js-run-command.t - pins for the one-shot command helper on the browser WebSocket bridge

=head1 PURPOSE

Pin D2WS.runCommand, the promise-based one-shot command helper
on share/public/js/websocket.js, against the settled contract:
complete output to the documented terminal frame, distinct
refusal, connection, timeout, cancellation and error
outcomes - every rejection carrying the output collected
before it - and cleanup of the temporary subscription and
its handlers after every outcome. A second round of pins,
from the PR 363 review adjudication, holds the finer points:
the state handler a call registers is spliced by its
cleanup, a validation refusal carries its own kind, a
pending call follows a replacement run declared under its
supplied name, a joined call's early settlement leaves the
other call standing, the closing lines are matched exactly
against the subscribed command, and an explicit close
settles a pending call as a connection outcome.

=head1 WHY IT EXISTS

Issue 362: callers of the browser bridge had to assemble the
command subscription lifecycle by hand - subscribing,
accumulating frames, watching for the terminal frame and
unsubscribing - and every caller assembled it differently.
The helper settles that lifecycle in one documented call;
these pins hold it to the contract, and hold the existing
streaming API unchanged beside it.

=head1 WHEN TO USE

Run it when the bridge library or the command lifecycle
changes, and in the proof set for issue 362.

=head1 HOW TO USE

Run it with prove like any other test file. It stands up a
real fixture serve in-process and drives the served bridge
library in Node through the ws-bridge-driver's runcmd mode.

=head1 WHAT USES IT

Nothing calls this file; it is a test. The proof jobs and
local prove runs execute it.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1125-websocket-js-run-command.t

=cut
