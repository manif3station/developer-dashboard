use strict;
use warnings;
use utf8;

# Issue 268: WebSocket command output can be written but not
# delivered to subscribers. The reproduced defect lives in the last
# hop: a page that subscribes through the official browser client
# library with the explicit long form whose name equals the command
# (ws:cmd:<command>:<command>) receives no frames at all - no
# output, no refusal, no completion - although the server runs the
# producer, frames its output and sends every frame on that very
# connection under the short form (the item 87 envelope form). The
# library registers the handler under the caller's verbatim string
# and routes strictly on the envelope identity, so the frames are
# discarded at the client's routing.
#
# These pins run the product's own websocket.js in node against the
# real in-process server, end to end, so they pass whichever side
# the implementation moves and fail today for the stated reason.
# They are local-only coverage in the item 89/97 shape: the driver
# needs node, and the file skips when node is absent.
#
# Controls pinned green: the short form and the named form with a
# different name deliver to their handlers today. The failing
# spelling is pinned red today on delivery itself, on repeated
# fresh-identity subscriptions, and on the failing side of a
# concurrent pair (identity isolation).

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Config ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::JSON qw(json_decode);

my $NODE = _find_node();
my $DRIVER = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-longform-driver.js' );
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

# One driver run: subscribes the given identities in one page and
# returns the decoded map of identity to received payloads.
sub _run_driver {
    my ( $port, $wait_ms, @identities ) = @_;
    # List form, no shell: the probe now finds node.exe on
    # Windows, where POSIX single quoting and /dev/null
    # would break the launch the probe just enabled.
    my $out;
    if ( open my $nfh, '-|', $NODE, $DRIVER, $LIB_JS, $port, $wait_ms, @identities ) {
        local $/;
        $out = <$nfh>;
        # A driver that prints the map and then exits nonzero
        # is a failed driver (CodeRabbit, PR 566).
        if ( !close $nfh ) { diag "ws longform driver exited badly: status $?"; return undef }
    }
    return undef if !defined $out || $out !~ /\{/;
    my $decoded = eval { json_decode($out) };
    return $decoded && ref $decoded eq 'HASH' ? $decoded : undef;
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

sub _write_cmd {
    my ( $name, $word ) = @_;
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, $name );
    open my $fh, '>', $script or die "cannot write fixture command $name: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n"
      . "for my \$i (1..12) { print \"$word \$i\\n\"; select(undef,undef,undef,0.4); }\n";
    close $fh;
    chmod 0755, $script;
    return;
}
_write_cmd( 'lines',      'line' );
_write_cmd( 'otherlines', 'other' );

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 60 )
  : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'server: the WebSocket server starts' );
}

my $WAIT_MS = 9000;
my @LINES = ( map { "line $_" } 1 .. 12 );
my $DONE_LINES = "Command 'wsfixture.lines' finished - stream ended";
my @OTHER = ( map { "other $_" } 1 .. 12 );
my $DONE_OTHER = "Command 'wsfixture.otherlines' finished - stream ended";

SKIP: {
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !$NODE;
    skip 'node is not available', 5 if !$NODE;
    skip 'the WebSocket server did not start', 5 if !$started;

    subtest 'the long form with the name equal to the command delivers' => sub {
        my $got = _run_driver( $port, $WAIT_MS,
            'ws:cmd:wsfixture.lines:wsfixture.lines' );
        ok( $got && !$got->{__driver_error}, 'driver: the run completed' )
          or diag( $got ? $got->{__driver_error} : 'no driver output' );
        is_deeply(
            $got ? $got->{'ws:cmd:wsfixture.lines:wsfixture.lines'} : undef,
            [ @LINES, $DONE_LINES ],
            'long form: the handler receives every line and the completion'
        );
    };

    subtest 'control: the short form delivers' => sub {
        my $got = _run_driver( $port, $WAIT_MS, 'ws:cmd@wsfixture.lines' );
        is_deeply(
            $got ? $got->{'ws:cmd@wsfixture.lines'} : undef,
            [ @LINES, $DONE_LINES ],
            'short form: the handler receives every line and the completion'
        );
    };

    subtest 'control: the named form with a different name delivers' => sub {
        my $got = _run_driver( $port, $WAIT_MS, 'ws:cmd:demo:wsfixture.lines' );
        is_deeply(
            $got ? $got->{'ws:cmd:demo:wsfixture.lines'} : undef,
            [ @LINES, $DONE_LINES ],
            'named form: the handler receives every line and the completion'
        );
    };

    subtest 'repeated fresh identities of the failing spelling deliver' => sub {
        for my $suffix ( 'fresh1', 'fresh2' ) {
            my $identity = "ws:cmd:wsfixture.lines:wsfixture.lines?$suffix";
            my $got = _run_driver( $port, $WAIT_MS, $identity );
            is_deeply(
                $got ? $got->{$identity} : undef,
                [ @LINES, $DONE_LINES ],
                "fresh identity ($suffix): the handler receives every line and the completion"
            );
        }
    };

    subtest 'concurrent subscriptions keep their streams apart' => sub {
        my $got = _run_driver( $port, $WAIT_MS,
            'ws:cmd:wsfixture.lines:wsfixture.lines',
            'ws:cmd:demo:wsfixture.otherlines' );
        is_deeply(
            $got ? $got->{'ws:cmd:wsfixture.lines:wsfixture.lines'} : undef,
            [ @LINES, $DONE_LINES ],
            'concurrent: the long-form handler receives only its own stream'
        );
        is_deeply(
            $got ? $got->{'ws:cmd:demo:wsfixture.otherlines'} : undef,
            [ @OTHER, $DONE_OTHER ],
            'concurrent: the named handler receives only its own stream'
        );
    };
}

$server->stop if $server;
done_testing();

__END__

=head1 NAME

t/1095-websocket-js-longform-routing.t - issue 268 pins: a long-form command subscription receives its stream through the browser client library

=head1 PURPOSE

Pins the delivery of a command stream to a browser handler that
subscribed with the explicit long form whose name equals the
command, plus the short-form and named-form controls, repeated
fresh identities, and concurrent identity isolation.

=head1 WHY IT EXISTS

Issue 268: the server canonicalises both spellings of a command
subscription to one producer but sends that producer's frames under
the short form, while the browser library routes strictly on the
string the page subscribed with - so the long-form spelling's
handler silently received nothing while the producer ran. These
pins run the real library against the real server so the defect
cannot return on either side of the hop.

=head1 WHEN TO USE

Run when changing the WebSocket envelope form, the subscription
identity canonicalisation, or the browser library's routing.

=head1 HOW TO USE

Run with prove like any other test file. Requires node for the
driver; skips cleanly when node is absent. Local-only coverage:
the file and its driver are excluded from the shipped suite.

=head1 WHAT USES IT

Nothing in the product uses this file; it is test coverage for
issue 268.

=head1 EXAMPLES

  prove -Ilib t/1095-websocket-js-longform-routing.t

=cut
