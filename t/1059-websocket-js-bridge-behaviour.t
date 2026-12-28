use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Item 84 part 1, acceptance J2 to J4 (Ryan's plan of record,
# 9 Dec 2026), pinned as real behaviour: the served bridge library
# is loaded into Node (v24, built-in WebSocket client) with a
# minimal window stub and driven against the real WebSocket
# server, in the item 80 probe pattern. J2: three subscriptions on
# one page open exactly one underlying socket. J3: frames route
# only to their identity's handlers; unsubscribe (the new server
# verb, Ryan's ruling (b)) stops delivery; resubscribe after the
# producer idles out re-primes from the collector's own output.
# J4: killing the socket under the library reconnects and
# re-subscribes everything live, with the state hooks firing, and
# no developer code. J5 is pinned server-side in t/1060.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my $test_tmp_dir = File::Spec->catdir( $home, 'tmp' );
mkdir $test_tmp_dir or die "cannot create fixture temporary directory $test_tmp_dir: $!";
local $ENV{TMPDIR} = $test_tmp_dir;
local $ENV{TMP}    = $test_tmp_dir;
local $ENV{TEMP}   = $test_tmp_dir;
my $expected_state_root = File::Spec->catdir( $home, 'state' );
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $expected_state_root;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
is( $paths->state_base_root, $expected_state_root,
    'the fixture state root is isolated inside its temporary home' );
my $port = 0;
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

# Two ticking collectors whose lines carry their name and epoch.
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

# Fixture teardown: every loop this file starts is reaped at
# interpreter end, pass or fail. A collector daemon left behind
# outlives its temporary home and loads the box the proofs are
# timed on (Peter's sweep of the AMD64 leg, 9 Dec 2026).
my @started_loops;
# stop_fixture_loops($runner, $names)
# Stops every collector loop this test started and reports the
# loops still running after the stop attempts. Cleanup errors are
# retained and reported after every fixture loop has been tried.
# Input: CollectorRunner object and an array reference of names.
# Output: list of running loop records that remain after cleanup.
sub stop_fixture_loops {
    my ( $loop_runner, $loop_names ) = @_;
    my @original_names = @{$loop_names};
    my @errors;
    my %stop_failed;
    for my $name (@original_names) {
        my $stopped = eval { $loop_runner->stop_loop($name); 1 };
        if ( !$stopped ) {
            my $error = $@ || "unknown stop error for $name";
            chomp $error;
            push @errors, $error;
            $stop_failed{$name} = 1;
        }
    }
    my @running_loops;
    my $enumerated = eval {
        @running_loops = $loop_runner->running_loops();
        1;
    };
    if ( !$enumerated ) {
        my $error = $@ || 'unknown running-loop read error';
        chomp $error;
        push @errors, $error;
        @{$loop_names} = @original_names;
        die join "\n", @errors;
    }
    my %running_names = map { $_->{name} => 1 } @running_loops;
    @{$loop_names} = grep { $stop_failed{$_} || $running_names{$_} } @original_names;
    push @errors, 'fixture loops remain running: ' . join( ', ', @{$loop_names} )
      if @{$loop_names} && !@errors;
    die join "\n", @errors if @errors;
    return @running_loops;
}

{
    no warnings qw(redefine once);
    my @failed_names = qw(flowA flowB pulse);
    my $cleanup_error;
    local *Developer::Dashboard::CollectorRunner::stop_loop = sub {
        my ( $loop_runner, $name ) = @_;
        die "fixture stop failed for $name\n" if $name eq 'flowB';
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::running_loops = sub {
        return ( { name => 'flowB' } );
    };
    my $fake_runner = bless {}, 'Developer::Dashboard::CollectorRunner';
    eval { stop_fixture_loops( $fake_runner, \@failed_names ); 1 };
    $cleanup_error = $@;
    like( $cleanup_error, qr/fixture stop failed for flowB/,
        'fixture stop failures remain visible' );
    is_deeply( \@failed_names, ['flowB'],
        'a failed fixture loop stays registered for the end cleanup retry' );
}

END {
    if (@started_loops) {
        my $cleaned = eval { stop_fixture_loops( $runner, \@started_loops ); 1 };
        if ( !$cleaned ) {
            my $error = $@ || 'unknown fixture-loop cleanup error';
            chomp $error;
            print STDERR "t/1059 fixture cleanup failed: $error\n";
        }
    }
}

my @jobs;
for my $name (qw(flowA flowB pulse)) {
    my $job = {
        name     => $name,
        command  => qq{perl -e "print qq($name tick ), time(), qq(\\n)"},
        cwd      => 'home',
        interval => 1,
    };
    $job->{indicator} = { name => $name, icon => 'R', priority => 1 } if $name eq 'pulse';
    $job->{command} = qq{perl -e "print qq(pulse tick ), time(), qq(\\n); sleep 3"} if $name eq 'pulse';
    $config->save_global( { %{ $config->load_global }, collectors => [ @jobs, $job ] } );
    push @jobs, $job;
    $store->write_job($job);
    my $pid;
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::CollectorRunner::sleep = sub {
            my ($seconds) = @_;
            return Time::HiRes::sleep($seconds) if !defined $seconds;
            return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
        };
        $pid = $runner->start_loop($job);
    }
    push @started_loops, $name;
    ok( $pid, "the fixture collector $name starts" );
}
Time::HiRes::sleep(2.4);

# The library under test is the SERVED asset, fetched through the
# real request handler, exactly as a page would receive it.
my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new(
        paths => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $response = $app->handle(
    path        => '/js/websocket.js',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
my ( $lib_status, undef, $lib_body ) = $response ? @$response : ();
is( $lib_status, 200, 'the bridge library serves for the behaviour run (J1 feed)' );

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 ) : undef;
my $startup_error = $LOADED ? '' : ( $@ || 'WebSocket module did not load' );
my $bridge_trace_file = File::Spec->catfile( $test_tmp_dir, 'bridge-server-trace.jsonl' );
open my $bridge_trace_fh, '>', $bridge_trace_file
  or die "cannot create bridge trace file $bridge_trace_file: $!";
close $bridge_trace_fh or die "cannot close bridge trace file $bridge_trace_file: $!";
my %bridge_trace_client;
# record_bridge_trace($event)
# Appends one server-side diagnostic event for the fixture's child
# execution context to a private temporary JSONL file.
# Input: one event hash reference.
# Output: true after the event has been written and closed.
sub record_bridge_trace {
    my ($event) = @_;
    open my $fh, '>>', $bridge_trace_file
      or die "cannot append bridge trace file $bridge_trace_file: $!";
    print {$fh} JSON::PP->new->canonical->encode($event), "\n"
      or die "cannot write bridge trace file $bridge_trace_file: $!";
    close $fh or die "cannot close bridge trace file $bridge_trace_file: $!";
    return 1;
}

# read_bridge_trace()
# Reads the JSONL diagnostic events written by the server execution
# context and returns decoded event hash references in write order.
# Input: none.
# Output: array reference of decoded trace event hash references.
sub read_bridge_trace {
    open my $fh, '<', $bridge_trace_file
      or die "cannot read bridge trace file $bridge_trace_file: $!";
    my @events;
    while ( my $line = <$fh> ) {
        chomp $line;
        next if $line eq '';
        my $event = eval { JSON::PP->new->decode($line) };
        die "invalid bridge trace record in $bridge_trace_file: $@"
          if !$event || ref($event) ne 'HASH';
        push @events, $event;
    }
    close $fh or die "cannot close bridge trace file $bridge_trace_file: $!";
    return \@events;
}
{
    no warnings 'redefine';
    my $real_route_subscription = \&Developer::Dashboard::WebSocket::_route_subscription;
    *Developer::Dashboard::WebSocket::_route_subscription = sub {
        my ( $cfg, $state, $client, $raw, @rest ) = @_;
        my $wanted = defined $raw
          && ( $raw eq 'ws:collectors' || $raw eq 'ws:cmd@wsfixture.missing' );
        if ($wanted) {
            $bridge_trace_client{ $client->{fd} } = $raw;
            record_bridge_trace(
              {
                event            => 'route-enter',
                raw              => $raw,
                peer             => $client->{peer},
                peer_is_loopback => $client->{peer_is_loopback},
                phase            => $client->{phase},
                out_bytes        => length( $client->{out} // '' ),
              }
            );
        }
        my $result = $real_route_subscription->(@_);
        if ($wanted) {
            record_bridge_trace(
              {
                event     => 'route-return',
                raw       => $raw,
                connected => exists $state->{clients}{ $client->{fd} } ? 1 : 0,
                out_bytes => length( $client->{out} // '' ),
              }
            );
        }
        return $result;
    };

    my $real_queue_refusal = \&Developer::Dashboard::WebSocket::_queue_subscription_refusal;
    *Developer::Dashboard::WebSocket::_queue_subscription_refusal = sub {
        my ( $client, $identity, $message, @extra ) = @_;
        if ( exists $bridge_trace_client{ $client->{fd} } ) {
            record_bridge_trace(
              {
                event      => 'refusal-queued',
                identity   => $identity,
                message    => $message,
                out_before => length( $client->{out} // '' ),
              }
            );
        }
        my $result = $real_queue_refusal->(@_);
        if ( exists $bridge_trace_client{ $client->{fd} } ) {
            record_bridge_trace(
              {
                event     => 'refusal-buffered',
                identity  => $identity,
                out_bytes => length( $client->{out} // '' ),
              }
            );
        }
        return $result;
    };

    my $real_flush_client = \&Developer::Dashboard::WebSocket::_flush_client;
    *Developer::Dashboard::WebSocket::_flush_client = sub {
        my ( $state, $client ) = @_;
        my $identity = $bridge_trace_client{ $client->{fd} };
        my $wire = $client->{out} // '';
        my $before = length($wire);
        my $prefix = unpack 'H*', substr( $wire, 0, 96 );
        my $result = $real_flush_client->(@_);
        if ( defined $identity && $before ) {
            record_bridge_trace(
              {
                event     => 'flush-result',
                identity  => $identity,
                before    => $before,
                prefix_hex => $prefix,
                after     => length( $client->{out} // '' ),
                connected => exists $state->{clients}{ $client->{fd} } ? 1 : 0,
              }
            );
        }
        return $result;
    };
}
my $started = 0;
if ($server) {
    $started = eval { $server->start; 1 } ? 1 : 0;
    $startup_error = $@ if !$started;
}
$port = $server->port if $started;
diag "WebSocket server startup failed: $startup_error" if !$started;
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts with a 2 second idle window' );
}

# A helper session for the driver's status phase: the command
# gate wants the dashboard_session cookie at the handshake, which
# the driver's raw-socket transport presents.
my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'faye', password => 'bridge-fixture-pass', role => 'helper' );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create(
    username    => 'faye',
    role        => 'helper',
    remote_addr => '127.0.0.1',
);
my $cookie = 'dashboard_session=' . ( $session ? $session->{session_id} : '' );
my $dead_port = Local::WebSocketProbe::free_port();

# A one-shot command whose only output is a JSON object matching
# none of the library's routed shapes, for the driver's
# unknown-JSON fallthrough observation.
{
    my $skill_dir = $paths->skill_root('jsonfix');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    require File::Path;
    File::Path::make_path($cli_dir);
    my $cli = File::Spec->catfile( $cli_dir, 'plain' );
    open my $cfh, '>', $cli or die "cannot stage jsonfix cli: $!";
    print $cfh "#!$^X\nprint qq({\"note\":\"plain object\"}), qq(\\n);\n";
    close $cfh;
    chmod 0755, $cli;
}

my %obs;
SKIP: {
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 22 if !command_in_path('node');
    skip 'library or server unavailable', 22 if $lib_status != 200 || !$started;

    # Use Node itself as a portable process watchdog. Windows System32 also
    # provides a command named timeout, but that command waits for a keypress
    # and cannot launch the bridge driver as GNU coreutils timeout does.
    my $bounded_node = <<'NODE';
const childProcess = require('child_process');
const timeoutMs = Number(process.argv[1]);
const command = process.argv[2];
const args = process.argv.slice(3);
const child = childProcess.spawn(command, args, { stdio: 'inherit', windowsHide: true });
const timer = setTimeout(() => {
  process.stderr.write('bounded node launcher: child timed out\n');
  child.kill('SIGKILL');
  process.exit(124);
}, timeoutMs);
child.once('error', (error) => {
  clearTimeout(timer);
  process.stderr.write(`bounded node launcher: ${error.message}\n`);
  process.exit(127);
});
child.once('exit', (code, signal) => {
  clearTimeout(timer);
  process.exit(Number.isInteger(code) ? code : (signal ? 128 : 1));
});
NODE

    my ( $watchdog_out, $watchdog_err, $watchdog_status ) = capture {
        system( 'node', '-e', $bounded_node, '50', 'node', '-e', 'setInterval(() => {}, 1000)' );
    };
    my $watchdog_exit = $watchdog_status >> 8;
    is( $watchdog_exit, 124, 'portable Node launcher terminates a hung child at its bound' );
    like( $watchdog_err, qr/bounded node launcher: child timed out/,
        'portable Node launcher reports why it terminated the child' );

    my $dir = tempdir( CLEANUP => 1 );
    my $lib_file = File::Spec->catfile( $dir, 'websocket.js' );
    open my $lfh, '>', $lib_file or die "cannot stage library: $!";
    print $lfh $lib_body;
    close $lfh;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-bridge-driver.js' );
    my @driver_command = (
        'node', '-e', $bounded_node, '360000', 'node', $driver,
        "ws://127.0.0.1:$port", $lib_file, $cookie, $dead_port,
    );
    my ( $out, $err ) = capture {
        system @driver_command;
    };
    my $JSON = JSON::PP->new;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\{.*\})$/;
        my $decoded = eval { $JSON->decode($1) };
        $obs{ $decoded->{check} } = $decoded if $decoded && $decoded->{check};
        diag "driver fatal: $decoded->{fatal}" if $decoded && $decoded->{fatal};
    }
    diag "driver stderr: $err" if $err && length $err;
    if ( $obs{refusal_attributed} ) {
        diag 'refusal wire trace: '
          . $JSON->encode(
            {
                sent     => $obs{refusal_attributed}{commandWireSent} // [],
                received => $obs{refusal_attributed}{commandWireReceived} // [],
                delivered => $obs{refusal_attributed}{cmdRaw} // [],
            }
          );
    }

    is( $obs{one_socket_for_three_subscriptions}{sockets}, 1,
        'three subscriptions open exactly one underlying socket (J2)' );
    ok( ( $obs{collector_frames_routed}{aTicks} // 0 ) >= 1
          && ( $obs{collector_frames_routed}{bTicks} // 0 ) >= 1,
        'each collector stream reaches its own handler (J3)' )
      or diag 'J3 frame counts: A=' . ( $obs{collector_frames_routed}{aTicks} // 0 )
      . ', B=' . ( $obs{collector_frames_routed}{bTicks} // 0 );
    ok( !$obs{no_cross_delivery}{aSawSnapshot}
          && !$obs{no_cross_delivery}{sSawTick}
          && ( $obs{no_cross_delivery}{sSnapshots} // 0 ) >= 1,
        'no frame crosses to another identity, and the status snapshot arrives (J3)' );
    is( $obs{unsubscribe_stops_delivery}{aGrew}, 0,
        'after unsubscribe the identity delivers nothing further (J3)' );
    ok( ( $obs{unsubscribe_stops_delivery}{bGrew} // 0 ) >= 1,
        'the other subscriptions keep flowing across an unsubscribe (J3)' );
    ok( ( $obs{resubscribe_reprimes}{newFrames} // 0 ) >= 1
          && $obs{resubscribe_reprimes}{sawTickFromUnsubscribedWindow},
        'resubscribe after the idle window re-primes ticks written while unsubscribed (J3)' );
    is( $obs{reconnect_after_drop}{sockets}, 2,
        'a killed socket is replaced by exactly one reconnect (J4)' );
    my $states = join( ' ', @{ $obs{reconnect_after_drop}{statesAfterDrop} // [] } );
    ok( $states =~ /close/ && $states =~ /reconnect/
          && ( $obs{reconnect_after_drop}{bGrew} // 0 ) >= 1
          && ( $obs{reconnect_after_drop}{sGrew} // 0 ) >= 1,
        'the state hooks fire across the drop and every live subscription resumes unaided (J4)' )
      or diag "states after drop: $states";

    # The coverage scenarios (Ryan's ruling, 9 Dec 2026, on the
    # V8 measurement of the shipped library).
    my $st = $obs{status_routed_through_library} // {};
    my $status_route_ok = ( $st->{summaries} // 0 ) >= 1 && ( $st->{rows} // 0 ) >= 1
          && ( $st->{splitDeliveries} // 0 ) >= 2
          && ( $st->{collectorsSnapshots} // 0 ) >= 1
          && !$st->{statusSawCollectorsSnapshot};
    ok( $status_route_ok,
        'the status command routes through the library to its own handlers, snapshot split and identities apart' )
      or diag 'status phase: ' . $JSON->encode($st);
    my $rf = $obs{refusal_attributed} // {};
    my $refusal_route_ok = !$rf->{a} && !$rf->{b} && !$rf->{s} && $rf->{cmd};
    ok( $refusal_route_ok,
        'a refused subscription is delivered only to the handler of the identity it answers' )
      or diag 'refusal phase: ' . $JSON->encode($rf);
    diag 'bridge server route/refusal/flush trace: ' . $JSON->encode( read_bridge_trace() )
      if !$status_route_ok || !$refusal_route_ok;
    my $uj = $obs{plain_json_routed_by_identity} // {};
    ok( !$uj->{statusGot} && !$uj->{collectorsGot} && $uj->{cmdGot},
        'a JSON frame is routed by its envelope identity alone, to the producing command and nowhere else' )
      or diag 'plain-json phase: ' . join( ', ', map { "$_=$uj->{$_}" } sort keys %$uj );
    ok( ( $obs{send_refusal_attributed}{newRefusalAtA} // 0 ) == 1,
        'D2WS.send emits its frame; the no-input refusal answers on the sending identity alone' );
    my $ep = $obs{default_endpoint} // {};
    ok( ( $ep->{httpsUrl} // '' ) eq 'wss://dash.example:7531'
          && ( $ep->{fallbackUrl} // '' ) eq 'ws://127.0.0.1:7599'
          && ( $ep->{realTicks} // 0 ) >= 1,
        'the endpoint derives from the page: wss under https with the default port, the loopback fallback, and a port-only connect works' )
      or diag 'endpoint phase: ' . join( ', ', map { "$_=$ep->{$_}" } sort keys %$ep );
    my $cl = $obs{close_and_unsubscribe_all} // {};
    ok( ( $cl->{premiseATicks} // 0 ) >= 1 && ( $cl->{premiseBTicks} // 0 ) >= 1
          && ( $cl->{aGrewAfterUnsubAll} // 9 ) == 0 && ( $cl->{bGrewAfterUnsubAll} // 9 ) == 0
          && ( $cl->{resumedAfterResub} // 0 ) >= 1
          && ( $cl->{socketsAfterClose} // 9 ) == 0
          && !@{ $cl->{statesAfterClose} // [1] },
        'unsubscribeAll silences every identity, and close ends the library with no reconnect and no further states' )
      or diag 'close phase: ' . join( ', ', map { "$_=" . ( ref $cl->{$_} ? join( '|', @{ $cl->{$_} } ) : $cl->{$_} ) } sort keys %$cl );
    my $hi = $obs{handler_isolation} // {};
    ok( ( $hi->{healthyTicks} // 0 ) >= 1 && ( $hi->{statesRecorded} // 0 ) >= 1,
        'a throwing handler and a throwing state handler do not stop delivery to the healthy ones' )
      or diag 'isolation phase: ' . join( ', ', map { "$_=$hi->{$_}" } sort keys %$hi );
    my $er = $obs{error_path} // {};
    my $er_states = join( ' ', @{ $er->{states} // [] } );
    ok( ( $er->{attempts} // 0 ) >= 2 && $er_states =~ /close/ && $er_states =~ /reconnect/
          && ( $er->{attempts} // 0 ) > ( $er->{attemptsAtResub} // 0 ),
        'a dead endpoint drives the error and close path into reconnect attempts, not a wedge, and resubscribe on a dead socket keeps it retrying' )
      or diag "error phase: attempts=$er->{attempts} states=$er_states";
    my $va = $obs{verb_arms} // {};
    ok( ( $va->{openSubscribeTicks} // 0 ) >= 1 && ( $va->{socketsStillOne} // 9 ) == 0
          && ( $va->{dedupeA1} // 0 ) >= 1 && ( $va->{dedupeA1} // 0 ) == ( $va->{dedupeA2} // -1 )
          && ( $va->{bKeptFlowing} // 0 ) >= 1 && ( $va->{aAfterLiveResub} // 0 ) >= 1
          && !$va->{sawRefusal},
        'the verb arms: subscribe while open sends at once, a duplicate handler registers once, unknown identities are quiet no-ops, resubscribe while live keeps the stream' )
      or diag 'verb arms phase: ' . join( ', ', map { "$_=$va->{$_}" } sort keys %$va );
    ok( $obs{bootstrap_without_window}{defined},
        'loaded with no window defined, the library binds D2WS to the global itself' );
    ok( ( $obs{row_shape_routed}{rowPushes} // 0 ) >= 1,
        'a live indicator transition pushes a prog/status row frame through the library to the collectors handlers' );
    my $ha = $obs{hostile_arms} // {};
    ok( !$ha->{seamDelivered} && !$ha->{closeThrew} && !$ha->{errorThrew},
        'the hostile arms: a non-string message is stringified, matches no envelope and is delivered nowhere, and a throwing socket close escapes neither close nor the error handler' )
      or diag 'hostile phase: ' . join( ', ', map { "$_=$ha->{$_}" } sort keys %$ha );
}

$server->stop if $server && $started;

my @remaining_fixture_loops = stop_fixture_loops( $runner, \@started_loops );
is( scalar @remaining_fixture_loops, 0,
    'all fixture collector loops stop before the temporary home is released' );

done_testing();

__END__

=head1 NAME

t/1059-websocket-js-bridge-behaviour.t - the bridge library behaves against the real server

=head1 PURPOSE

Pins item 84 criteria J2, J3 and J4 as behaviour, not source: the
served /js/websocket.js library is loaded into Node with a
minimal window stub and driven against the real WebSocket server,
asserting one socket for three subscriptions, per-identity
routing, unsubscribe and resubscribe semantics over the new
server verb, and unaided reconnect with state hooks after the
socket is killed. The driver block skips cleanly, naming node, on
a machine with no node binary on PATH, so a CPAN tester without
node collects a skip rather than twenty failures. The driver's
later phases carry the coverage
scenarios Ryan ruled on 9 Dec 2026 after the first V8 coverage
account of the library (82.2 percent of its lines, five functions
never entered): the status command routed through the library,
the plain-JSON routing, refusal attribution, D2WS.send and its
attributed refusal, default endpoint derivation,
close and unsubscribeAll, the error path, handler isolation, the
verb arms, and the no-window bootstrap - bringing the measured
line coverage of share/public/js/websocket.js to 100 percent of
its 146 executable lines, every function entered.

=head1 WHY IT EXISTS

Ryan's ruling on the item 84 reflection: behaviour over source
wherever behaviour can speak. The library is JavaScript; the
honest test of JavaScript is a JavaScript runtime against the
real server, and this environment has Node v24 with a built-in
WebSocket client. Source pins remain only where behaviour cannot
speak (t/1058 for the serving and scheme facts, t/1056 for the
page wiring).

=head1 WHEN TO USE

Run when changing the bridge library, the subscription grammar,
the unsubscribe verb, or the server's producer lifecycle.

=head1 HOW TO USE

Run with prove from the repository root. The file fetches the
library through the real request handler, starts the real server
with a 2 second idle window, and runs t/lib/Local/ws-bridge-driver.js
under node with a bounded timeout, asserting on its observations.

=head1 WHAT USES IT

The item 84 TDD branch; Robin's bridge implementation and the
server unsubscribe verb are verified against it.

=head1 EXAMPLES

At the item 84 base the library does not serve, so the behaviour
run is skipped on the serving assertion's failure; once served,
a library that opened one socket per subscription would fail the
J2 count, and one without reconnect would fail J4's resumption.

=head1 EXPECTED STATE

Red at the item 84 base (no library, no unsubscribe verb); green
once the bridge and the verb are implemented to the plan.

=cut
