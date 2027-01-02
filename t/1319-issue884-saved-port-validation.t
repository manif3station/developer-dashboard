use strict;
use warnings;
use utf8;

use FindBin;
use File::Spec;
# Issue 884 - the saved/project serve port is never validated.
# Pins for the defect mapped on master bb35d1cce by Lena
# (~/workspace/d2/lena/884-map.md, ticket body as mapped):
# on every serve road that reads settings, a port taken from
# the saved or project settings is never judged, so port 0 or
# an out-of-range value reaches the start machinery - a
# foreground serve binds ephemeral while the web record
# publishes 0, and the background and restart roads burn the
# readiness budget instead of refusing promptly and by name.
# Roads covered: plain serve, serve workers, and the
# RuntimeControl restart road (which validates no port at
# all, named or saved). The refusal terms are the standing
# 862 terms: a whole number 1 to 65535, named in the message.
# Each block asserts its premises before its verdicts.
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Socket::INET;
use POSIX qw(WNOHANG);
use Socket qw(SOL_SOCKET SO_ERROR);
use Test::More;

use Developer::Dashboard::JSON qw(json_decode json_encode);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Config;
use Developer::Dashboard::Web::Server;

my $repo      = dirname( File::Spec->rel2abs($FindBin::Bin) );
my $lib       = File::Spec->catdir( $repo, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );
my $perl      = $^X;

local $ENV{HOME} = tempdir( CLEANUP => 1 );
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
my @built_perl_libs = grep { -d $_ } map { File::Spec->catdir( $repo, 'blib', $_ ) } qw(arch lib);
require Config;
local $ENV{PERL5LIB} = join( $Config::Config{path_sep}, grep { defined && $_ ne '' } ( @built_perl_libs, $lib, $ENV{PERL5LIB} || () ) );

my $paths  = Developer::Dashboard::PathRegistry->new;
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $global_config_file = $config->_global_config_file;
my $web_state_file     = $files->web_state;

my $home_cwd = $ENV{HOME};

sub _run_cli {
    my ( $cwd, @args ) = @_;
    my $old = getcwd();
    chdir $cwd or die "Unable to chdir to $cwd: $!";
    my ( $out, $err, $rc ) = capture {
        system $perl, '-I' . $lib, $dashboard, @args;
        return $? >> 8;
    };
    chdir $old or die "Unable to chdir back to $old: $!";
    return ( $out, $err, $rc );
}

sub _free_port {
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Proto     => 'tcp',
        Listen    => 1,
    ) or die "Unable to reserve a free port: $!";
    my $port = $sock->sockport;
    close $sock or die "Unable to close free-port probe: $!";
    return $port;
}

sub _connectable {
    my ( $host, $port ) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => $host,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 2,
    );
    return 0 if !$sock;
    # A socket returned under Timeout is not proof of a
    # listener: on Darwin a refused loopback connection can
    # surface as a socket whose pending error was never
    # reaped, so the probe asks the socket itself. A pending
    # error means nothing accepted the connection.
    my $pending = $sock->getsockopt( SOL_SOCKET, SO_ERROR );
    if ( defined $pending ) {
        my $code = unpack( q{i}, $pending );
        if ($code) {
            close $sock;
            return 0;
        }
    }
    close $sock;
    return 1;
}

sub _read_json_file {
    my ($file) = @_;
    return undef if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    my $text = do { local $/; <$fh> };
    close $fh or die "Unable to close $file: $!";
    return eval { json_decode($text) };
}

sub _seed_global_web {
    my (%web) = @_;
    my $data = _read_json_file($global_config_file) || {};
    $data->{web} = { %{ $data->{web} || {} }, %web };
    make_path( dirname($global_config_file) );
    open my $fh, '>:raw', $global_config_file or die "Unable to write $global_config_file: $!";
    print {$fh} json_encode($data);
    close $fh or die "Unable to close $global_config_file: $!";
    return;
}

sub _global_web {
    my $data = _read_json_file($global_config_file) || {};
    return $data->{web} || {};
}

sub _web_record {
    return _read_json_file($web_state_file);
}

# Poll until the web record reports running with every wanted field,
# or the budget runs out. Returns the last record seen.
sub _wait_record {
    my ( $want, $budget_seconds ) = @_;
    my $deadline = time + $budget_seconds;
    my $record;
    while ( time <= $deadline ) {
        $record = _web_record();
        if ( $record && ( $record->{status} || '' ) eq 'running' ) {
            my $match = 1;
            for my $key ( keys %{$want} ) {
                if ( !defined $record->{$key} || $record->{$key} ne $want->{$key} ) {
                    $match = 0;
                    last;
                }
            }
            return $record if $match;
        }
        sleep 1;
    }
    return $record;
}

sub _stop_and_wait_down {
    my ( $port, $host ) = @_;
    $host = '127.0.0.1' if !defined $host;
    my ( undef, undef, $stop_rc ) = _run_cli( $home_cwd, 'stop', '-o', 'json' );
    return 0 if $stop_rc != 0;
    my $deadline = time + 60;
    while ( time <= $deadline ) {
        return 1 if !_connectable( $host, $port );
        sleep 1;
    }
    return 0;
}

my ( $init_out, $init_err, $init_rc ) = _run_cli( $home_cwd, 'init' );
is( $init_rc, 0, 'premise: d2 init succeeds in the staged home' )
  or diag "init output: $init_out $init_err";


sub _config_bytes {
    open my $fh, "<:raw", $global_config_file or return "";
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text // "";
}

sub _ensure_down {
    _run_cli( $home_cwd, "stop", "-o", "json" );
    my $deadline = time + 30;
    while ( time <= $deadline ) {
        return 1 if !_web_record();
        sleep 1;
    }
    return 0;
}

# ---------------------------------------------------------------- S1
# Saved port 0, plain serve: refused promptly and named.
{
    _seed_global_web( host => "127.0.0.1", port => 0, workers => 1, ssl => 0 );
    is( _global_web()->{port}, 0, "S1 premise: saved port is seeded as 0" );
    my $before = _config_bytes();
    # F4: the serve runs in a child while this process polls
    # the web record for the whole run, so a fix that starts
    # or publishes first and refuses afterwards cannot green
    # the block: no record may stand at any poll.
    my $capture_file = File::Spec->catfile( $ENV{TMPDIR} || "/tmp", "t1319-s1-capture-$$.log" );
    my $started = time();
    my $child = fork();
    die "fork failed: $!" if !defined $child;
    if ( $child == 0 ) {
        open STDOUT, ">", $capture_file or exit 127;
        open STDERR, ">&", STDOUT or exit 127;
        chdir $home_cwd or exit 127;
        system $perl, "-I" . $lib, $dashboard, "serve";
        exit( $? >> 8 );
    }
    my $record_seen = 0;
    my $child_rc;
    while (1) {
        $record_seen = 1 if _web_record();
        my $done = waitpid( $child, WNOHANG );
        if ( $done == $child ) { $child_rc = $? >> 8; last; }
        select( undef, undef, undef, 0.25 );
    }
    $record_seen = 1 if _web_record();
    my $elapsed = time() - $started;
    my $serve_text = "";
    if ( open my $cfh, "<:raw", $capture_file ) { $serve_text = do { local $/; <$cfh> } // ""; close $cfh; }
    unlink $capture_file;
    ok( $child_rc != 0, "S1: plain serve with saved port 0 is refused" ) or diag "serve output: $serve_text";
    like( $serve_text, qr/refuses port=0/, "S1: the refusal names the saved port 0" );
    ok( $elapsed < 45, "S1: the refusal is prompt, not a restart-budget burn" );
    ok( !$record_seen, "S1: no web record stood at any poll during the run" );
    ok( !_web_record(), "S1: no web record stands behind the refusal" );
    is( _config_bytes(), $before, "S1: the global config is byte-identical after the refusal" );
    _ensure_down();
}

# ---------------------------------------------------------------- S2
# Saved port 70000, plain serve: refused promptly and named.
{
    _seed_global_web( host => "127.0.0.1", port => 70000, workers => 1, ssl => 0 );
    is( _global_web()->{port}, 70000, "S2 premise: saved port is seeded as 70000" );
    my $started = time();
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve" );
    my $elapsed = time() - $started;
    ok( $rc != 0, "S2: plain serve with saved port 70000 is refused" ) or diag "serve output: $out $err";
    like( "$out $err", qr/refuses port=70000/, "S2: the refusal names the saved port 70000" );
    ok( $elapsed < 45, "S2: the refusal is prompt" );
    ok( !_web_record(), "S2: no web record stands behind the refusal" );
    _ensure_down();
}

# ---------------------------------------------------------------- S3
# Project-layer port 0 over a valid global port, plain serve
# from the project directory: the merged selected port is judged.
{
    my $global_port = _free_port();
    _seed_global_web( host => "127.0.0.1", port => $global_port, workers => 1, ssl => 0 );
    my $project = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $project, ".git" ) );
    my $project_config = File::Spec->catfile( $project, ".developer-dashboard.json" );
    open my $pfh, ">:raw", $project_config or die "Unable to write $project_config: $!";
    print {$pfh} json_encode( { web => { port => 0 } } );
    close $pfh or die "Unable to close $project_config: $!";
    my $started = time();
    my ( $out, $err, $rc ) = _run_cli( $project, "serve" );
    my $elapsed = time() - $started;
    ok( $rc != 0, "S3: plain serve with project port 0 is refused" ) or diag "serve output: $out $err";
    like( "$out $err", qr/refuses port=0/, "S3: the refusal names the project port 0" );
    ok( $elapsed < 45, "S3: the refusal is prompt" );
    ok( !_web_record(), "S3: no web record stands behind the refusal" );
    _ensure_down();
}

# ---------------------------------------------------------------- S4
# Saved port 0, serve workers road: refused before the save.
{
    _seed_global_web( host => "127.0.0.1", port => 0, workers => 2, ssl => 0 );
    is( _global_web()->{port}, 0, "S4 premise: saved port is seeded as 0" );
    my $started = time();
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve", "workers", "3" );
    my $elapsed = time() - $started;
    ok( $rc != 0, "S4: serve workers with saved port 0 is refused" ) or diag "serve output: $out $err";
    like( "$out $err", qr/refuses port=0/, "S4: the refusal names the saved port 0" );
    ok( $elapsed < 45, "S4: the refusal is prompt" );
    is( _global_web()->{workers}, 2, "S4: the refused serve does not save the new worker count" );
    ok( !_web_record(), "S4: no web record stands behind the refusal" );
    _ensure_down();
}


# ---------------------------------------------------------------- C4
# Workers road control: a valid saved port serves workers.
{
    my $valid_port = _free_port();
    _seed_global_web( host => "127.0.0.1", port => $valid_port, websocket_port => _free_port(), workers => 1, ssl => 0 );
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve", "workers", "3" );
    is( $rc, 0, "C4 control: serve workers with a valid saved port exits 0" ) or diag "serve output: $out $err";
    my $record = _wait_record( { port => $valid_port, workers => 3 }, 90 );
    ok( $record && ( $record->{status} || "" ) eq "running", "C4 control: the workers serve reaches a running record on the saved port with 3 workers" );
    is( _global_web()->{workers}, 3, "C4 control: the valid workers serve saves the new count" );
    ok( _stop_and_wait_down($valid_port), "C4 cleanup: d2 stop brings the workers serve down" );
}

# ---------------------------------------------------------------- C1 + S5 + S6
# A valid saved port serves (control); the restart road then
# refuses a saved 0 and a named 0 without touching the live serve.
{
    my $valid_port = _free_port();
    _seed_global_web( host => "127.0.0.1", port => $valid_port, websocket_port => _free_port(), workers => 1, ssl => 0 );
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve" );
    is( $rc, 0, "C1 control: plain serve with a valid saved port exits 0" ) or diag "serve output: $out $err";
    my $record = _wait_record( { port => $valid_port }, 90 );
    ok( $record && ( $record->{status} || "" ) eq "running", "C1 control: the serve reaches a running record on the saved port" );
    my $live_pid = $record ? $record->{pid} : undef;
    ok( _connectable( "127.0.0.1", $valid_port ), "C1 control: a listener answers on the saved port" );

    _seed_global_web( port => 0 );
    my $started = time();
    my ( $rout, $rerr, $rrc ) = _run_cli( $home_cwd, "restart", "web", "-o", "json" );
    my $elapsed = time() - $started;
    ok( $rrc != 0, "S5: restart web with saved port 0 is refused" ) or diag "restart output: $rout $rerr";
    like( "$rout $rerr", qr/refuses port=0/, "S5: the refusal names the saved port 0" );
    ok( $elapsed < 45, "S5: the refusal is prompt, not a restart-budget burn" );
    my $after = _web_record() || {};
    is( $after->{pid}, $live_pid, "S5: the live serve is untouched by the refused restart" );
    ok( _connectable( "127.0.0.1", $valid_port ), "S5: the live serve still answers after the refused restart" );

    _seed_global_web( port => $valid_port );
    my ( $nout, $nerr, $nrc ) = _run_cli( $home_cwd, "restart", "web", "-o", "json", "--port", "0" );
    ok( $nrc != 0, "S6: restart web with a named port 0 is refused" ) or diag "restart output: $nout $nerr";
    like( "$nout $nerr", qr/refuses port=0/, "S6: the refusal names the named port 0" );
    my $after_named = _web_record() || {};
    is( $after_named->{pid}, $live_pid, "S6: the live serve is untouched by the refused named restart" );
    my ( $vout, $verr, $vrc ) = _run_cli( $home_cwd, "restart", "web", "-o", "json" );
    is( $vrc, 0, "C5 control: restart web with a valid saved port exits 0" ) or diag "restart output: $vout $verr";
    my $restarted = _wait_record( { port => $valid_port }, 90 );
    ok( $restarted && ( $restarted->{status} || "" ) eq "running" && ( $restarted->{pid} || 0 ) != ( $live_pid || 0 ), "C5 control: the restart brings the serve back running on the saved port under a new pid" );
    ok( _connectable( "127.0.0.1", $valid_port ), "C5 control: the restarted serve answers on the saved port" );


    ok( _stop_and_wait_down($valid_port), "C1 cleanup: d2 stop brings the control serve down" );
}


# ---------------------------------------------------------------- S7 + C3
# The range edges: 65536 refuses, 65535 serves.
{
    _seed_global_web( host => "127.0.0.1", port => 65536, workers => 1, ssl => 0 );
    is( _global_web()->{port}, 65536, "S7 premise: saved port is seeded as 65536" );
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve" );
    ok( $rc != 0, "S7: plain serve with saved port 65536 is refused" ) or diag "serve output: $out $err";
    like( "$out $err", qr/refuses port=65536/, "S7: the refusal names the saved port 65536" );
    ok( !_web_record(), "S7: no web record stands behind the refusal" );
    _ensure_down();
}
{
    _seed_global_web( host => "127.0.0.1", port => 65535, websocket_port => _free_port(), workers => 1, ssl => 0 );
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve" );
    is( $rc, 0, "C3 control: plain serve with saved port 65535 exits 0" ) or diag "serve output: $out $err";
    my $record = _wait_record( { port => 65535 }, 90 );
    ok( $record && ( $record->{status} || "" ) eq "running", "C3 control: the serve reaches a running record on port 65535" );
    ok( _stop_and_wait_down(65535), "C3 cleanup: d2 stop brings the edge-port serve down" );
}

# ---------------------------------------------------------------- S8
# The substitution family: a staged saved value that is not a
# whole number is refused, never silently replaced by 7890.
# Staged at the layer where the value is read (the global
# config the serve resolves), one serve per shape.
for my $shape ( "-5", "abc", "8080.5", " ", "", " 8080", "8080 " ) {
    my $label = length $shape ? $shape : "(empty)";
    _seed_global_web( host => "127.0.0.1", port => $shape, workers => 1, ssl => 0 );
    my $started = time();
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve" );
    my $elapsed = time() - $started;
    ok( $rc != 0, "S8: plain serve with saved port [$label] is refused, not substituted" ) or diag "serve output: $out $err";
    like( "$out $err", qr/refuses port=/, "S8: the refusal names the port for [$label]" );
    ok( $elapsed < 45, "S8: the refusal is prompt for [$label]" );
    ok( !_web_record(), "S8: no web record stands behind the refusal for [$label]" );
    _ensure_down();
}

# ---------------------------------------------------------------- C2
# 862 control: a named invalid port on plain serve still refuses.
{
    _seed_global_web( host => "127.0.0.1", port => _free_port(), workers => 1, ssl => 0 );
    my ( $out, $err, $rc ) = _run_cli( $home_cwd, "serve", "--port", "0" );
    ok( $rc != 0, "C2 control: plain serve with named port 0 is refused (862 behaviour unmoved)" ) or diag "serve output: $out $err";
    like( "$out $err", qr/refuses port=0/, "C2 control: the refusal names the named port 0" );
    ok( !_web_record(), "C2 control: no web record stands behind the refusal" );
    _ensure_down();
}

done_testing();

__END__

=head1 NAME

t/1319-issue884-saved-port-validation.t - issue 884 saved/project serve port validation pins

=head1 PURPOSE

Pin the contract that a serve port taken from saved or project
settings is validated on every serve road that reads settings:
a value outside a whole number from 1 to 65535 is refused
promptly, the refusal naming the value, with nothing started
and nothing saved behind it.

=head1 WHY IT EXISTS

Issue 884: 862 validated only explicitly named ports, so a
saved or project port of 0 or above 65535 reached the start
machinery unrefused - a foreground serve could bind an
ephemeral port while the web record published 0, and the
background and restart roads burned the readiness budget
instead of naming the cause. The RuntimeControl restart road
validated no port at all. A staged saved value that is not a
whole number (-5, abc, 8080.5, whitespace, empty) is part of
the same defect: the settings layer silently substitutes
7890 for it, so the serve starts on a port nobody chose
without naming the staged value; the pins judge those
shapes as refusals, not substitutions.

=head1 WHEN TO USE

Run when changing serve port selection or validation in the
CLI serve seats, RuntimeControl, or the RuntimeManager start
roads, and in the issue 884 proof pack.

=head1 HOW TO USE

prove -b t/1319-issue884-saved-port-validation.t

=head1 WHAT USES IT

The issue 884 TDD branch and its proof legs; nothing in the
product loads this file.

=head1 EXAMPLES

A staged home with saved web.port 0 refuses a plain serve,
a serve workers start and a web restart, each naming port=0,
while a valid saved port serves and records exactly as before.

=head1 EXPECTED STATE

At the defect the refusal assertions are red on every road;
after the fix the whole file is green.

=cut
