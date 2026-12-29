#!/usr/bin/env perl
use strict;
use warnings;
use lib 'lib';
use lib 't/lib';
use Test::More;
use Config ();
use Capture::Tiny qw(capture);
use Developer::Dashboard::Web::Source qw(valid_port);
require IO::Socket::SSL;

# The whole file needs a real listener, and the WebSocket serving
# loop is a plain go() that dies loud without ithreads, so a
# threadless leg skips by name instead of bailing. A skip is never
# a pass: the threadless judge stays unjudged until the 595
# companion process lands; 595 and the 710 narrowing revisit this
# guard. Threaded, every start failure below still BAIL_OUTs.
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

# _child_signal_capability()
# Proves this runtime can terminate and reap one disposable child before the
# file starts its real process lifecycle assertions.
# Input: none.
# Output: true and an empty reason when SIGKILL is available; false and an
# explicit permission or process error when the runtime cannot prove it.
sub _child_signal_capability {
    local $?;
    my ( $reader, $writer );
    return ( 0, "cannot create signal probe pipe: $!" ) if !pipe( $reader, $writer );
    my $pid = fork();
    return ( 0, "cannot fork signal probe child: $!" ) if !defined $pid;
    if ( !$pid ) {
        exit 97 if !close $writer;
        my $release = '';
        my $read = sysread $reader, $release, 1;
        exit 98 if !close $reader;
        exit 0 if defined $read;
        exit 99;
    }
    close $reader or return ( 0, "cannot close signal probe reader: $!" );
    my $sent = kill 9, $pid;
    my $signal_error = "$!";
    if ( !$sent ) {
        print {$writer} 'x' or return ( 0, "cannot release signal probe child: $!" );
    }
    close $writer or return ( 0, "cannot close signal probe writer: $!" );
    my $waited = waitpid( $pid, 0 );
    return ( 0, "cannot reap signal probe child: $!" ) if $waited != $pid;
    my $status = $?;
    return ( 0, "kill 9 failed for owned child: $signal_error" ) if !$sent;
    return ( 0, "owned child wait status did not report SIGKILL: $status" )
      if ( $status & 0x7f ) != 9;
    return ( 1, '' );
}

if ( $^O ne 'MSWin32' ) {
    my ( $signal_available, $signal_reason ) = _child_signal_capability();
    plan skip_all => "required child signal capability unavailable: $signal_reason"
      if !$signal_available;
}

system { $^X } $^X, '-e', 'exit 0';
die "wait-status baseline child failed: $?\n" if $? != 0;
my $wait_status_before_signal_probe = $?;
_child_signal_capability();
is( $?, $wait_status_before_signal_probe,
    'signal capability probe preserves the caller wait status' );

is( valid_port('7531'), 7531, 'ASCII port spelling is accepted' );
is( valid_port("80\x{0661}"), undef, 'Unicode decimal digit is rejected in a port spelling' );
use IO::Socket::INET;
use IO::Select;
use MIME::Base64 qw(encode_base64);
use File::Spec ();
use File::Temp qw(tempfile);
use Local::WebSocketProbe;
require Developer::Dashboard::WebSocket;

# Issue 729: the WebSocket handshake judged a browser source by
# name only. A page on any other localhost service in the user's
# browser upgraded at 101, and a loopback peer is exempt for
# every subscription kind including cmd, so that reached command
# subscriptions with no session. The web layer (630) already
# refuses the same sources. These pins hold the ruled contract
# (ticket comment 7885932942): one explicit actual serving web
# port in handshake state, equality road removed, absent/empty
# Host skips the Host check only, an explicit Host port must
# name the bound listener, no valid serving port refuses a
# present browser source loudly, scheme defaults 80/443.
# Every cell is a real RFC 6455 upgrade against a real listener
# with distinct ports asserted in-cell, so no cell passes by
# port coincidence. 728 is separate, composition at the gate.

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
delete $ENV{DEVELOPER_DASHBOARD_WEB_PORT};

sub _collect_distinct_ports {
    my ( $n, $limit, $next_port, @reserved_ports ) = @_;
    my ( @p, %seen );
    my %reserved = map { $_ => 1 } grep { defined $_ && !ref $_ } @reserved_ports;
    my $attempts = 0;
    while ( $attempts < $limit && @p < $n ) {
        $attempts++;
        my $p = $next_port->();
        next if !defined $p || ref $p || $reserved{$p} || $seen{$p}++ || $p == 80 || $p == 443;
        push @p, $p;
    }
    return ( \@p, $attempts );
}

sub distinct_ports {
    my ( $n, @reserved_ports ) = @_;
    my ( $p, $attempts ) = _collect_distinct_ports(
        $n,
        200,
        sub { Local::WebSocketProbe::free_port() },
        @reserved_ports,
    );
    BAIL_OUT("could not find $n distinct free ports in 200 tries") if @$p < $n;
    return @$p;
}

my $collect_distinct_ports = __PACKAGE__->can('_collect_distinct_ports');
ok( $collect_distinct_ports,
    'port allocation exposes a deterministic bounded-retry contract for failure testing' );
if ($collect_distinct_ports) {
    my @candidate = ( 62001, 62001, 62002 );
    my $calls = 0;
    my ( $selected, $attempts ) = $collect_distinct_ports->(
        2,
        3,
        sub { $calls++; shift @candidate },
    );
    is_deeply( $selected, [ 62001, 62002 ],
        'port allocation retries duplicates until it has distinct candidates' );
    is( $attempts, 3, 'port allocation reports its bounded attempt count' );
    is( $calls, 3, 'port allocation invokes its source only within the retry budget' );

    my $failed_calls = 0;
    my ( $partial, $failed_attempts ) = $collect_distinct_ports->(
        2,
        4,
        sub { $failed_calls++; return 62003 },
    );
    is_deeply( $partial, [62003], 'exhausted allocation returns only the distinct ports obtained' );
    is( $failed_attempts, 4, 'exhausted allocation stops at its configured attempt limit' );
    is( $failed_calls, 4, 'exhausted allocation never calls its port source beyond the limit' );

    my @reserved_candidates = ( 62001, 62002 );
    my ( $reserved, $reserved_attempts ) = $collect_distinct_ports->(
        1,
        3,
        sub { shift @reserved_candidates },
        62001,
    );
    is_deeply( $reserved, [62002], 'port allocation excludes every previously published port' );
    is( $reserved_attempts, 2, 'reserved-port candidates still count within the bounded retry budget' );

    my $actual_public_port = 62004;
    my @actual_port_candidates = ( 62003, $actual_public_port, 62005, 62006 );
    my ( $replacement, $replacement_attempts ) = $collect_distinct_ports->(
        3,
        4,
        sub { shift @actual_port_candidates },
        $actual_public_port,
    );
    is_deeply( $replacement, [ 62003, 62005, 62006 ],
        'replacement port allocation excludes the actual public serving port' );
    is( $replacement_attempts, 4,
        'replacement port allocation counts the reserved public-port candidate' );
}

my ( $server, $ws, $w, $web, $other, $alien, $H );
sub start_with {
    my (%web) = @_;
    eval { $server->stop } if $server;
    my $rotate_serving_port = defined $web{port} && defined $web && $web{port} == $web;
    my $previous_ws = $w;
    my $previous_web = $web;
    my $previous_other = $other;
    for my $attempt ( 1 .. 3 ) {
        $ws = $web{websocket_port};
        Local::WebSocketProbe::set_web_config( $config,
            { host => '127.0.0.1', ssl_subject_alt_names => ['dash729.local'], %web } );
        my $st = $config->web_settings;
        is( $st->{websocket_port}, $ws, "premise: config websocket_port $ws" );
        is( $st->{port}, $web{port}, "premise: config serving port $web{port}" );
        $server = Developer::Dashboard::WebSocket->new( paths => $paths );
        my $started = eval { $server->start; 1 };
        if ( !$started ) {
            my $start_error = $@ || 'unknown startup error';
            if ( $start_error =~ /Unable to bind the websocket listener/ && $attempt < 3 ) {
                my $stop_result;
                my $stop_completed = eval { $stop_result = $server->stop; 1 };
                if ( !$stop_completed || !$stop_result ) {
                    my $stop_error = $@ || 'stop returned false';
                    BAIL_OUT("failed startup could not stop websocket object: $stop_error; startup error: $start_error");
                }
                $server = undef;
                close $alien or BAIL_OUT("could not close old alien listener: $!") if $alien;
                my $environment_port = valid_port( $ENV{DEVELOPER_DASHBOARD_WEB_PORT} );
                my ( $replacement_ws, $replacement_web, $replacement_other ) = distinct_ports(
                    3, $previous_ws, $previous_web, $previous_other,
                    ( defined $web{port} ? $web{port} : () ),
                    ( defined $environment_port ? $environment_port : () ),
                );
                $w = $replacement_ws;
                $other = $replacement_other;
                $alien = IO::Socket::INET->new(
                    LocalAddr => '127.0.0.1', LocalPort => $other,
                    Listen => 4, Proto => 'tcp',
                ) or BAIL_OUT("could not recreate alien listener on $other: $!");
                $H = "Host: 127.0.0.1:$w";
                $web{websocket_port} = $w
                  if defined $web{websocket_port} && $web{websocket_port} == $previous_ws;
                if ($rotate_serving_port) {
                    $web = $replacement_web;
                    $web{port} = $web;
                }
                else {
                    $web = $web{port} if defined $web{port};
                }
                $previous_ws = $w;
                $previous_web = $web;
                $previous_other = $other;
                next;
            }
            my @threads = eval { require threads; threads->list() };
            my $thread_state = @threads
              ? join ',', map {
                  join ':', $_->tid, ( $_->is_running ? 'running' : 'stopped' ),
                    ( $_->is_joinable ? 'joinable' : 'not-joinable' )
              } @threads
              : 'unavailable';
            my $source = $INC{'Developer/Dashboard/WebSocket.pm'} || 'not-loaded';
            BAIL_OUT(
                "websocket listener on $ws did not start: $start_error"
                  . "; source=$source; generation=$server->{generation};"
                  . " run_context=$server->{ctx_run}; threads=$thread_state"
            );
        }
        last;
    }
    my $probe = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $ws, Proto => 'tcp', Timeout => 5 );
    ok( $probe, "premise: listener really bound 127.0.0.1:$ws" )
      or BAIL_OUT("listener $ws not accepting after start");
    close $probe if $probe;
}

sub hs {
    my (@lines) = @_;
    my $s = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $ws, Proto => 'tcp', Timeout => 5 )
      or return ( 0, "connect failed $!" );
    return _hs_over_socket( $s, @lines );
}
sub hs_tls {
    my ( $port, @lines ) = @_;
    my $s = IO::Socket::SSL->new(
        PeerAddr        => '127.0.0.1',
        PeerPort        => $port,
        SSL_verify_mode => 0,
        Timeout         => 5,
    ) or return ( 0, 'TLS connect failed: ' . IO::Socket::SSL::errstr() );
    return _hs_over_socket( $s, @lines );
}
sub _hs_over_socket {
    my ( $s, @lines ) = @_;
    my $key = encode_base64( '0123456789abcdef', '' );
    print {$s} join( "\r\n", 'GET / HTTP/1.1', @lines, 'Upgrade: websocket',
        'Connection: Upgrade', "Sec-WebSocket-Key: $key", 'Sec-WebSocket-Version: 13' ) . "\r\n\r\n";
    my ( $buf, $sel, $end ) = ( '', IO::Select->new($s), time + 5 );
    while ( time < $end ) {
        last if $buf =~ /\r\n\r\n/ && ( $buf =~ / 101 / || $buf =~ /Handshake refused: [^\n]*\n/ );
        if ( $sel->can_read(0.2) ) { my $c = ''; my $n = $s->sysread( $c, 4096 ); last if !$n; $buf .= $c }
    }
    close $s;
    my ($code)  = $buf =~ m{\AHTTP/1\.1 (\d+)};
    my ($cause) = $buf =~ /(Handshake refused: [^\r\n]*)/;
    return ( $code // 0, $cause // '' );
}
sub cell {
    my ( $want, $name, @lines ) = @_;
    my ( $code, $cause ) = hs(@lines);
    is( $code, $want, $name ) or diag "cause: $cause";
    like( $cause, qr/Handshake refused: \S/, "$name - refusal named" ) if $want == 403;
    return $cause;
}
sub cell_tls {
    my ( $port, $want, $name, @lines ) = @_;
    my ( $code, $cause ) = hs_tls( $port, @lines );
    is( $code, $want, $name ) or diag "cause: $cause";
    like( $cause, qr/Handshake refused: \S/, "$name - refusal named" ) if $want == 403;
    return $cause;
}

# _command_available($name)
# Checks whether one executable is present on PATH using platform-aware file
# names and executable permissions. A supplied directory list makes the PATH
# lookup deterministic for the prerequisite-absence test.
# Input: executable basename and optional ordered PATH directories.
# Output: true when an executable candidate exists, otherwise false.
sub _command_available {
    my ( $name, @directories ) = @_;
    return 0 if !defined $name || ref $name || $name eq '';
    @directories = File::Spec->path if !@directories;
    my $candidate_name = $^O eq 'MSWin32' ? "$name.exe" : $name;
    for my $directory (@directories) {
        my $candidate = File::Spec->catfile( $directory, $candidate_name );
        return 1 if -f $candidate && ( $^O eq 'MSWin32' || -x $candidate );
    }
    return 0;
}

# _diagnostic_log_tail($path, $limit)
# Reads the end of a startup log for a test failure report, with a fixed byte
# limit so a child failure cannot flood the TAP output.
# Input: log path and positive maximum number of bytes to include.
# Output: labelled log tail, or a labelled reason when the log cannot be read.
sub _diagnostic_log_tail {
    my ( $path, $limit, $after_seek ) = @_;
    return '[unavailable: invalid diagnostic path]' if !defined $path || ref $path || $path eq '';
    return '[unavailable: invalid diagnostic byte limit]' if !defined $limit || $limit !~ /\A[1-9]\d*\z/;
    open my $fh, '<:raw', $path
      or return "[unavailable: $path: $!]";
    my $size = -s $fh;
    if ( !defined $size ) {
        my $error = $!;
        close $fh;
        return "[unavailable: cannot size $path: $error]";
    }
    my $offset = $size > $limit ? $size - $limit : 0;
    if ( !seek $fh, $offset, 0 ) {
        my $error = $!;
        close $fh;
        return "[unavailable: cannot seek $path: $error]";
    }
    $after_seek->($path) if ref $after_seek eq 'CODE';
    my $content;
    my $read = read $fh, $content, $limit;
    if ( !defined $read ) {
        my $error = $!;
        close $fh;
        return "[unavailable: cannot read $path: $error]";
    }
    close $fh or return "[unavailable: cannot close $path: $!]";
    my $label = $offset > 0 || $read < $size
      ? "[last $read bytes of $path]"
      : "[complete log $path]";
    return "$label\n$content";
}

# _startup_failure_diagnostics($stdout_path, $stderr_path)
# Builds a bounded, labelled report for both streams from a failed web child.
# Input: child stdout log path and child stderr log path.
# Output: diagnostic text containing each stream's bounded tail or read error.
sub _startup_failure_diagnostics {
    my ( $stdout_path, $stderr_path ) = @_;
    return "child stdout log:\n" . _diagnostic_log_tail( $stdout_path, 8192 )
      . "\nchild stderr log:\n" . _diagnostic_log_tail( $stderr_path, 8192 );
}

# _run_child_command(@command)
# Runs a child command under Capture::Tiny and reports its full wait status.
# Input: executable followed by its argument list.
# Output: stdout, stderr, and the raw system wait status.
sub _run_child_command {
    local $?;
    my (@command) = @_;
    die "child command is empty\n" if !@command || !defined $command[0] || $command[0] eq '';
    my ( $stdout, $stderr, $exit ) = capture {
        system { $command[0] } @command;
    };
    return ( $stdout, $stderr, $exit );
}

# _child_socket_load()
# Re-executes Perl with the same literal -I path list used by dashboard child
# launches, then loads Socket and reports its Perl and native XS paths.
# Input: none; reads the current interpreter's @INC.
# Output: stdout, stderr, and raw system wait status.
sub _child_socket_load {
    my @include_args = map { '-I' . File::Spec->rel2abs($_) }
      grep { defined && !ref && length } @INC;
    my ( $child_fh, $child_path ) = tempfile();
    print {$child_fh} <<'CHILD_PERL' or die "write Socket child probe: $!";
use strict;
use warnings;
use Socket ();
use DynaLoader ();
print join( ' ', $Socket::VERSION, $INC{'Socket.pm'},
    grep { /Socket/ } @DynaLoader::dl_shared_objects ), "\n";
CHILD_PERL
    close $child_fh or die "close Socket child probe: $!";
    my ( $stdout, $stderr, $exit ) = _run_child_command( $^X, @include_args, $child_path );
    unlink $child_path or die "remove Socket child probe: $!";
    return ( $stdout, $stderr, $exit );
}

# _child_dashboard_auth_load()
# Re-executes Perl through the private helper's compile-time imports and
# PERL5LIB bootstrap, then loads Auth and reports the resolved Socket module
# and native XS library paths.
# Input: none; reads the current interpreter's @INC and checkout lib path.
# Output: stdout, stderr, and raw system wait status.
sub _child_dashboard_auth_load {
    my @include_args = map { '-I' . File::Spec->rel2abs($_) }
      grep { defined && !ref && length } @INC;
    my ( $child_fh, $child_path ) = tempfile();
    print {$child_fh} <<'CHILD_PERL' or die "write dashboard Auth child probe: $!";
use strict;
use warnings;
use Config ();
use FindBin qw($Bin);
use lib grep { defined && -d } ( $ENV{DEVELOPER_DASHBOARD_REPO_LIB}, "$Bin/../lib" );
use Developer::Dashboard::PerlEnv ();
use File::Spec;
BEGIN {
    my $dashboard_lib = File::Spec->catdir( $Bin, '..', 'lib' );
    Developer::Dashboard::PerlEnv->bootstrap_perl5lib(
        dashboard_lib => $dashboard_lib,
    );
}
require Developer::Dashboard::Auth;
use DynaLoader ();
print join( ' ', 'perl=' . $^X, 'Socket=' . $Socket::VERSION,
    'Socket.pm=' . ( $INC{'Socket.pm'} || '' ),
    'Socket.xs=' . join( ',', grep { /Socket/ } @DynaLoader::dl_shared_objects ),
    'PERL5LIB=' . ( $ENV{PERL5LIB} || '' ),
    'PERL5OPT=' . ( $ENV{PERL5OPT} || '' ) ), "\n";
CHILD_PERL
    close $child_fh or die "close dashboard Auth child probe: $!";
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->rel2abs('lib');
    my ( $stdout, $stderr, $exit ) = _run_child_command( $^X, @include_args, $child_path );
    unlink $child_path or die "remove dashboard Auth child probe: $!";
    return ( $stdout, $stderr, $exit );
}

my ( $socket_child_out, $socket_child_err, $socket_child_exit ) = _child_socket_load();
is( $socket_child_exit, 0,
    'a re-exec child can load Socket through the dashboard child include paths' );
like( $socket_child_out, qr/\d+\.\d+\s+.*Socket\.pm.*Socket/s,
    're-exec child reports Socket.pm and its native XS module paths' );
diag("re-exec Socket stderr: $socket_child_err") if $socket_child_exit != 0;

my ( $auth_child_out, $auth_child_err, $auth_child_exit ) = _child_dashboard_auth_load();
is( $auth_child_exit, 0,
    'a re-exec child loads Auth after the dashboard helper Perl bootstrap' );
my $auth_child_report = qr/perl=.+?\s+Socket=\d+\.\d+\s+Socket\.pm=.*Socket\.xs=.*PERL5LIB=.*PERL5OPT=/s;
like( $auth_child_out, $auth_child_report,
    'helper-bootstrap child reports interpreter, Socket.pm and native XS paths' );
like( 'perl=C:\\Program Files\\Perl\\bin\\perl.exe Socket=2.041 Socket.pm=Socket.pm Socket.xs=Socket.xs PERL5LIB= PERL5OPT=',
    $auth_child_report, 'helper-bootstrap child report accepts interpreter paths with spaces' );
diag("re-exec Socket load: $socket_child_out") if $socket_child_exit == 0;
diag("helper-bootstrap Socket load: $auth_child_out") if $auth_child_exit == 0;
diag("helper-bootstrap Socket child stderr: $auth_child_err") if $auth_child_exit != 0;

SKIP: {
    skip 'native signal termination is unavailable on Windows', 1 if $^O eq 'MSWin32';
    my ( undef, undef, $signal_exit ) = _run_child_command( $^X, '-e', 'kill 9, $$' );
    is( $signal_exit & 0x7f, 9, 'a child terminated by SIGKILL reports the SIGKILL wait-status bits' );
}

my ( $diagnostic_fh, $diagnostic_path ) = tempfile();
binmode $diagnostic_fh;
print {$diagnostic_fh} 'older line' . ( 'x' x 20 ) . "\nlatest startup failure\n";
close $diagnostic_fh or die "close diagnostic fixture: $!";
like( _diagnostic_log_tail( $diagnostic_path, 32 ), qr/latest startup failure\n\z/,
    'startup diagnostic tail includes the final child error' );
like( _diagnostic_log_tail( $diagnostic_path, 32 ), qr/\A\[last 32 bytes of /,
    'startup diagnostic tail states when older output was clipped' );
my ( $growing_log_fh, $growing_log_path ) = tempfile();
binmode $growing_log_fh;
print {$growing_log_fh} 'abcdefgh';
close $growing_log_fh or die "close growing diagnostic fixture: $!";
my $growing_tail = _diagnostic_log_tail(
    $growing_log_path,
    4,
    sub {
        open my $append, '>>:raw', $growing_log_path
          or die "append growing diagnostic fixture: $!";
        print {$append} 'later bytes';
        close $append or die "close appended diagnostic fixture: $!";
    },
);
my ( undef, $growing_content ) = split /\n/, $growing_tail, 2;
is( $growing_content, 'efgh',
    'startup diagnostic reads no more than the byte limit after the log grows' );
my ( $truncated_log_fh, $truncated_log_path ) = tempfile();
binmode $truncated_log_fh;
print {$truncated_log_fh} 'abcdefgh';
close $truncated_log_fh or die "close truncated diagnostic fixture: $!";
my $truncated_tail = _diagnostic_log_tail(
    $truncated_log_path,
    4,
    sub {
        open my $truncate, '>:raw', $truncated_log_path
          or die "truncate diagnostic fixture: $!";
        print {$truncate} 'xy';
        close $truncate or die "close truncated diagnostic fixture: $!";
    },
);
like( $truncated_tail, qr/\A\[last 0 bytes of /,
    'startup diagnostic label reports the actual byte count after the log shrinks' );
unlink $truncated_log_path or die "remove truncated diagnostic fixture: $!";
like( _diagnostic_log_tail( "$diagnostic_path.missing", 32 ), qr/\A\[unavailable: /,
    'missing startup log is reported explicitly' );
my ( $stderr_fh, $stderr_path ) = tempfile();
print {$stderr_fh} "native child error\n";
close $stderr_fh or die "close stderr diagnostic fixture: $!";
like( _startup_failure_diagnostics( $diagnostic_path, $stderr_path ),
    qr/child stdout log:\n\[complete log \Q$diagnostic_path\E\].*child stderr log:\n\[complete log \Q$stderr_path\E\]\nnative child error\n\z/s,
    'startup diagnostics format both child streams for an explicit TAP diagnostic' );
unlink $diagnostic_path or die "remove diagnostic fixture: $!";
unlink $stderr_path or die "remove stderr diagnostic fixture: $!";

ok( !_command_available( 'openssl', $home ),
    'TLS prerequisite lookup detects a PATH directory without openssl' );

($w, $web, $other) = distinct_ports(3);
$alien = IO::Socket::INET->new( LocalAddr => '127.0.0.1', LocalPort => $other, Listen => 4, Proto => 'tcp' )
  or die "alien service: $!";
ok( $alien, "premise: alien localhost service really bound $other, distinct from web $web and ws $w" );
$H = "Host: 127.0.0.1:$w";
my $blocked_websocket_port = $w;
my ( $previous_serving_port, $previous_alien_port ) = ( $web, $other );
my $bind_race_listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $blocked_websocket_port,
    Listen => 4, Proto => 'tcp',
) or die "bind-race blocker on $blocked_websocket_port: $!";
start_with( websocket_port => $w, port => $web );
isnt( $w, $blocked_websocket_port,
    'bind race refreshes the websocket listener port after the original port is occupied' );
isnt( $web, $previous_serving_port,
    'bind race refreshes the serving port with the complete port set' );
isnt( $other, $previous_alien_port,
    'bind race refreshes the alien service port with the complete port set' );
is( scalar( keys %{ { map { $_ => 1 } ( $w, $web, $other ) } } ), 3,
    'bind race leaves three distinct refreshed ports' );
is( $alien->sockport, $other,
    'bind race recreates the alien listener on the refreshed alien port' );
is( $H, "Host: 127.0.0.1:$w",
    'bind race refreshes the Host header for the new websocket listener' );
close $bind_race_listener or die "close bind-race blocker: $!";

# Own roads stand
cell( 101, 'own Origin serving port', $H, "Origin: http://127.0.0.1:$web" );
cell( 101, 'own alias localhost', $H, "Origin: http://localhost:$web" );
cell( 101, 'own https SSL same public port', $H, "Origin: https://localhost:$web" );
cell( 101, 'own SAN', $H, "Origin: http://dash729.local:$web" );
cell( 101, 'own IPv6 [::1] serving port', $H, "Origin: http://[::1]:$web" );
cell( 101, 'own Referer', $H, "Referer: http://localhost:$web/page" );
cell( 101, 'own loopback 127.0.0.2', $H, "Origin: http://127.0.0.2:$web" );
cell( 101, 'non-browser neither header', $H );
cell( 101, 'Host no explicit port, no Host-port judge', 'Host: 127.0.0.1', "Origin: http://127.0.0.1:$web" );
cell( 101, 'Host alias explicit listener port', "Host: localhost:$w", "Origin: http://localhost:$web" );
cell( 101, 'Host with trailing optional space is accepted', "Host: 127.0.0.1:$w  ", "Origin: http://127.0.0.1:$web" );
cell( 101, 'Host with trailing optional tab is accepted', "Host: 127.0.0.1:$w\t", "Origin: http://127.0.0.1:$web" );

# Cross-port class, whole
cell( 403, 'cross Origin alien service', $H, "Origin: http://localhost:$other" );
cell( 403, 'cross Origin 127.0.0.1 alien', $H, "Origin: http://127.0.0.1:$other" );
cell( 403, 'cross Referer alien', $H, "Referer: http://localhost:$other/page" );
cell( 403, 'cross https alien', $H, "Origin: https://localhost:$other" );
cell( 403, 'cross IPv6 [::1] alien, bracket port judged', $H, "Origin: http://[::1]:$other" );
cell( 403, 'cross SAN alien', $H, "Origin: http://dash729.local:$other" );
cell( 403, 'cross no-port http effective 80', $H, 'Origin: http://localhost' );
cell( 403, 'cross no-port https effective 443', $H, 'Origin: https://localhost' );
cell( 403, 'malformed over-range 99999', $H, 'Origin: http://localhost:99999' );
cell( 403, 'malformed abc', $H, 'Origin: http://localhost:abc' );
cell( 403, 'port zero', $H, 'Origin: http://localhost:0' );
cell( 403, 'equality road removed: Origin authority equals Host whole at listener port', $H, "Origin: http://127.0.0.1:$w" );
cell( 403, 'equality alias spelling at listener port', "Host: localhost:$w", "Origin: http://localhost:$w" );
cell( 403, 'Referer at listener port', $H, "Referer: http://127.0.0.1:$w/page" );
cell( 403, 'foreign bare', $H, 'Origin: https://evil.example.com' );
cell( 403, 'foreign on serving port', $H, "Origin: http://evil.example.com:$web" );
cell( 403, 'null Origin', $H, 'Origin: null' );
cell( 403, 'userinfo', $H, "Origin: http://x\@localhost:$web" );
cell( 403, 'whitespace in authority', $H, "Origin: http://local host:$web" );
cell( 403, 'LAN Origin not widened', $H, "Origin: http://192.168.1.50:$web" );
cell( 403, 'Origin wins: cross Origin beside own Referer', $H, "Origin: http://localhost:$other", "Referer: http://localhost:$web/" );

# Host judged
cell( 403, 'foreign Host', 'Host: evil.example.com', "Origin: http://127.0.0.1:$web" );
cell( 403, 'LAN Host not widened', "Host: 192.168.1.50:$w", "Origin: http://127.0.0.1:$web" );
cell( 403, 'explicit Host port is alien, not bound listener', "Host: localhost:$other", "Origin: http://127.0.0.1:$web" );
cell( 403, 'explicit Host port is serving port, not listener', "Host: 127.0.0.1:$web", "Origin: http://127.0.0.1:$web" );
cell( 403, 'explicit Host port malformed', 'Host: localhost:abc', "Origin: http://127.0.0.1:$web" );
cell( 403, 'explicit Host port over-range', 'Host: localhost:99999', "Origin: http://127.0.0.1:$web" );
cell( 403, 'duplicate Host cannot hide an alien port',
    "Host: localhost:$other", "Host: localhost:$w", "Origin: http://localhost:$web" );
cell( 403, 'duplicate Origin cannot hide a cross-port source',
    $H, "Origin: http://localhost:$other", "Origin: http://localhost:$web" );
cell( 403, 'duplicate Referer cannot hide a cross-port source',
    $H, "Referer: http://localhost:$other/page", "Referer: http://localhost:$web/page" );
cell( 403, 'wrong Host port refused even non-browser', "Host: localhost:$other" );

# Absent/empty Host: option (a), source still judged in full
cell( 101, 'absent Host own', "Origin: http://127.0.0.1:$web" );
cell( 403, 'absent Host cross', "Origin: http://localhost:$other" );
cell( 403, 'absent Host foreign', 'Origin: https://evil.example.com' );
cell( 101, 'absent Host non-browser' );
cell( 101, 'empty Host own', 'Host:', "Origin: http://127.0.0.1:$web" );
cell( 403, 'empty Host cross', 'Host: ', "Origin: http://localhost:$other" );
cell( 101, 'empty Host non-browser', 'Host:' );

# Serving port truth: RuntimeManager sets the actual port in
# DEVELOPER_DASHBOARD_WEB_PORT before the companion starts
# (foreground and background), config can be stale under --port.
my ($actual);
for my $try ( 1 .. 200 ) {
    my ($c) = distinct_ports(1);
    next if $c == $w || $c == $web || $c == $other;
    $actual = $c; last;
}
BAIL_OUT('no distinct actual port in 200 tries') if !$actual;
$ENV{DEVELOPER_DASHBOARD_WEB_PORT} = $actual;
start_with( websocket_port => $w, port => $web );
cell( 101, 'overridden actual port: own page connects', $H, "Origin: http://127.0.0.1:$actual" );
cell( 403, 'overridden actual port: stale config port refused', $H, "Origin: http://127.0.0.1:$web" );
cell( 403, 'overridden actual port: alien still refused', $H, "Origin: http://localhost:$other" );
$ENV{DEVELOPER_DASHBOARD_WEB_PORT} = 'not-a-port';
start_with( websocket_port => $w, port => $web );
cell( 101, 'invalid env falls back to config, own connects', $H, "Origin: http://127.0.0.1:$web" );
cell( 403, 'invalid env fallback still port-judged', $H, "Origin: http://localhost:$other" );
for my $bad ( 99999, 0 ) {
    $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = $bad;
    start_with( websocket_port => $w, port => $web );
    cell( 101, "numeric invalid env $bad falls back to config", $H, "Origin: http://127.0.0.1:$web" );
    cell( 403, "numeric invalid env $bad fallback still judged", $H, "Origin: http://localhost:$other" );
}
delete $ENV{DEVELOPER_DASHBOARD_WEB_PORT};

# No valid serving port: loud refusal, never port-blind
start_with( websocket_port => $w, port => 99999 );
my $cause = cell( 403, 'no valid serving port: present browser source refused', $H, "Origin: http://127.0.0.1:$web" );
like( $cause, qr/port/i, 'no valid serving port refusal names the port loudly' );
cell( 101, 'no valid serving port: non-browser unchanged', $H );
start_with( websocket_port => $w, port => 0 );
cell( 403, 'config port 0: present browser source refused', $H, "Origin: http://127.0.0.1:$web" );
cell( 101, 'config port 0: non-browser unchanged', $H );

# Scheme defaults, really-serving 80/443 shape without binding
# privileged ports: the serving number in state is 80 or 443.
start_with( websocket_port => $w, port => 80 );
cell( 101, 'serving 80: http no-port connects', $H, 'Origin: http://localhost' );
cell( 101, 'serving 80: explicit 80 connects', $H, 'Origin: http://localhost:80' );
cell( 403, 'serving 80: https no-port is 443, refused', $H, 'Origin: https://localhost' );
cell( 403, 'serving 80: alien refused', $H, "Origin: http://localhost:$other" );
start_with( websocket_port => $w, port => 443 );
cell( 101, 'serving 443: https no-port connects', $H, 'Origin: https://localhost' );
cell( 403, 'serving 443: http no-port is 80, refused', $H, 'Origin: http://localhost' );

# Same number on different addresses: trusted name plus serving
# port passes it, equality adds nothing.
start_with( websocket_port => $w, port => $w );
cell( 101, 'serving equals listener number: own source passes by serving port', $H, "Origin: http://127.0.0.1:$w" );
cell( 403, 'serving equals listener number: alien still refused', $H, "Origin: http://localhost:$other" );

# Real --port road through RuntimeManager (Sana fault 1): a
# background start whose requested port differs from config.
# Whatever plumbing carries the actual port (env today, an
# explicit argument tomorrow, 595 companion later) is judged
# here, not an in-process env set by the test.
eval { $server->stop }; $server = undef;
{
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::IndicatorStore;
    require File::Spec; require FindBin;
    my ( $rws, $ractual );
    for my $try ( 1 .. 200 ) {
        my @c = distinct_ports(2);
        next if grep { $_ == $w || $_ == $web || $_ == $other || $_ == $actual } @c;
        ( $rws, $ractual ) = @c; last;
    }
    BAIL_OUT('no distinct real-road ports in 200 tries') if !$rws;
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', port => $web, websocket_port => $rws,
          ssl_subject_alt_names => ['dash729.local'] } );
    is( $config->web_settings->{port}, $web, "premise: config port $web stale beside requested $ractual" );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $runtime = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "background path never builds in parent\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => $files, paths => $paths,
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ) ) );
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->rel2abs('lib');
    delete $ENV{DEVELOPER_DASHBOARD_WEB_PORT};
    my $pid = eval { $runtime->start_web( host => '127.0.0.1', port => $ractual, workers => 1 ) };
    my $err = $@;
    if ( !$pid ) {
        my $log = $files->dashboard_log;
        diag _startup_failure_diagnostics( $log, "$log.stderr" );
        BAIL_OUT("real --port serve did not start: $err");
    }
    ok( $pid, "premise: RuntimeManager serve running on requested $ractual" );
    $ws = $rws;
    my $RH = "Host: 127.0.0.1:$rws";
    cell( 101, 'real --port: own page connects', $RH, "Origin: http://127.0.0.1:$ractual" );
    cell( 403, 'real --port: stale config port refused', $RH, "Origin: http://127.0.0.1:$web" );
    cell( 403, 'real --port: alien refused', $RH, "Origin: http://localhost:$other" );
    eval { $runtime->stop_web };

    SKIP: {
    skip 'OpenSSL executable is required for certificate integration checks', 7
      if !_command_available('openssl');
    my ($ssl_actual) = distinct_ports(1);
    BAIL_OUT('SSL serving port collides with a ticket test port')
      if $ssl_actual == $rws || $ssl_actual == $web || $ssl_actual == $other;
    my $ssl_pid = eval {
        $runtime->start_web(
            host => '127.0.0.1', port => $ssl_actual, workers => 1, ssl => 1,
        );
    };
    my $ssl_error = $@;
    BAIL_OUT("real SSL front-proxy did not start on $ssl_actual: $ssl_error") if !$ssl_pid;
    ok( $ssl_pid, "premise: SSL RuntimeManager serve running on public port $ssl_actual" );
    $ws = $rws;
    my $tls = IO::Socket::SSL->new(
        PeerAddr        => '127.0.0.1',
        PeerPort        => $ssl_actual,
        SSL_verify_mode => 0,
        Timeout         => 5,
    );
    ok( $tls, 'real SSL front-proxy accepts TLS on its public serving port' )
      or BAIL_OUT("HTTPS front-proxy TLS handshake failed: " . IO::Socket::SSL::errstr());
    close $tls;
    cell_tls( $rws, 101, 'real SSL --port: own https page connects', $RH, "Origin: https://127.0.0.1:$ssl_actual" );
    cell_tls( $rws, 403, 'real SSL --port: stale config port refused', $RH, "Origin: https://127.0.0.1:$web" );
    cell_tls( $rws, 403, 'real SSL --port: alien refused', $RH, "Origin: https://localhost:$other" );
    eval { $runtime->stop_web };
    }
}

eval { $server->stop } if $server;
$server = undef;
my $custom_port_blocked = $w;
# On POSIX, address reuse lets this fixture rebind after earlier
# connections enter TIME_WAIT. On Windows, the default exclusive bind
# is required: SO_REUSEADDR permits two listeners to share the port.
my %custom_blocker_options = $^O eq 'MSWin32' ? () : ( ReuseAddr => 1 );
my $custom_port_blocker = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $custom_port_blocked,
    Listen => 4, Proto => 'tcp', %custom_blocker_options,
) or die "custom-port bind-race blocker on $custom_port_blocked: $!";
my $failed_start_stop_calls = 0;
my $real_websocket_stop = \&Developer::Dashboard::WebSocket::stop;
{
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::stop = sub {
        $failed_start_stop_calls++;
        return $real_websocket_stop->(@_);
    };
    my @replacement_ports = distinct_ports( 3, $custom_port_blocked, $web, $other, $actual, 99999 );
    my @replacement_source = ( $replacement_ports[0], $actual, @replacement_ports[1, 2] );
    my $real_free_port = \&Local::WebSocketProbe::free_port;
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = $actual;
    local *Local::WebSocketProbe::free_port = sub {
        return shift @replacement_source if @replacement_source;
        return $real_free_port->();
    };
    start_with( websocket_port => $w, port => 99999 );
}
is( $failed_start_stop_calls, 1,
    'bind retry stops the failed server object before dropping it' );
is( $web, 99999,
    'bind retry preserves the caller supplied serving port in the shared test state' );
is( $config->web_settings->{port}, $web,
    'bind retry keeps the configured serving port aligned with the shared test state' );
isnt( $web, $actual,
    'bind retry reserves the actual public serving port from stale configuration' );
isnt( $other, $actual,
    'bind retry reserves the actual public serving port from the alien fixture' );
close $custom_port_blocker or die "close custom-port bind-race blocker: $!";
close $alien or die "close final alien listener: $!" if $alien;

eval { $server->stop } if $server;
my $test_process_wait_status = $?;
is( $test_process_wait_status, 0,
    'test cleanup leaves no stale child wait status for the test runner' );
done_testing();

__END__

=head1 NAME

t/1262-issue729-ws-serving-port.t - WebSocket handshake serving-port judge

=head1 PURPOSE

Prove the handshake judges a browser source by trusted name and
the actual serving web port, on the real RuntimeManager road too.

=head1 WHY IT EXISTS

A page on any other localhost service upgraded at 101 and a
loopback peer reaches cmd subscriptions with no session; the
web layer already refused those sources, the handshake did not.

=head1 SYNOPSIS

    prove -j 10 -Iblib/lib -Iblib/arch -lv t/1262-issue729-ws-serving-port.t

=head1 DESCRIPTION

Issue 729. The handshake judged a browser source by trusted name
only, so a page on any other localhost service upgraded at 101;
a loopback peer is exempt for every subscription kind including
cmd, so that reached command subscriptions with no session.
These pins hold the ruled contract: one explicit actual serving
web port in handshake state (overridden actual before stale
config, no valid port a loud refusal), the Host-equality bypass
removed, absent or empty Host skipping the Host check only, an
explicit Host port naming the bound listener, scheme defaults
80 and 443, LAN not widened. Real upgrades, distinct ports
asserted, duplicate Host/Origin/Referer rejected before a trusted
last value can hide a hostile one, skips are never passes.

=head1 WHEN TO USE

When changing the WebSocket handshake trust checks, the serving
port plumbing, or the 595 companion boundary, whose composed
delta must prove this judge still stands.

=head1 HOW TO USE

Run from the repository root after building the local library. Run
beside the 630 port-aware alias pins; this ticket's gate also names
t/1048-websocket-handshake-trust.t.

=head1 WHAT USES IT

The WebSocket handshake implementation and RuntimeManager consume the
behaviour pinned here. The test itself uses Local::WebSocketProbe and
starts isolated WebSocket listeners and RuntimeManager web services.

=head1 EXAMPLES

A cross-port Origin with no Host at all is refused 403 by name. The
dashboard's own page on an overridden public port upgrades, while the
stale configured port is refused. Duplicate Host, Origin and Referer
headers are refused even if their last values look trusted. The SSL
front-proxy serves HTTPS on its public port; a TLS handshake with the
WebSocket companion carries that public HTTPS port in its Origin, and stale
or alien HTTPS ports are refused.

The bind-race blocker uses address reuse on POSIX to avoid a false collision
from recent accepted sockets. Windows keeps the default exclusive bind so the
fixture blocks the server reliably instead of allowing two listeners to share
the port.

=head2 Internal test helpers

=over 4

=item C<_child_signal_capability()>

Checks whether this interpreter can terminate and reap one disposable child
process. It takes no arguments and returns a success flag and an explicit
reason. On non-Windows systems, the test uses this before its process lifecycle
assertions and skips the file with that reason when the environment denies the
signal. This is an environment capability check, not evidence that those
assertions passed; the native ticket workflow must run the full test where the
required signal operation is available.

=item C<_collect_distinct_ports($count, $limit, $next_port)>

Collects distinct candidates using at most C<$limit> calls to the supplied
port source. The arguments are the number of ports required, the maximum
number of attempts, and a callback that returns the next candidate. It
returns an array reference of unique non-default ports and the number of
attempts used, including when the budget is exhausted. The deterministic
callback lets this test pin both duplicate retries and bounded failure
without relying on host port pressure.

=item C<distinct_ports($count)>

Gets the requested number of distinct available TCP port numbers, excluding
the HTTP and HTTPS defaults. It fails the test with C<BAIL_OUT> if the bounded
search cannot find enough ports. The argument is the requested count; the
return value is the list of selected port numbers.

=item C<start_with(%web_settings)>

Writes isolated web settings and starts the WebSocket listener for the test.
The arguments are the web setting key/value pairs, including listener and
serving ports. It returns no value and bails out with the startup error if the
listener cannot bind. The bailout also records the loaded WebSocket source,
generation, run-context name, and live Perl thread states when setup does not
complete, so a startup stall can be traced without broad process inspection.

=item C<hs(@header_lines)>

Opens a real TCP connection and sends a WebSocket handshake with the supplied
header lines. It returns the HTTP status and named refusal text, or a
connection-failure status when the listener cannot be reached.

=item C<hs_tls($port, @header_lines)>

Opens a TLS connection to the supplied WebSocket companion listener port and
sends a handshake with the supplied header lines. HTTPS Origin headers carry
the separate public serving port being tested. It returns the HTTP status and
named refusal text, or a connection-failure status when TLS or the listener
cannot be reached. The socket read uses the TLS-aware socket method after an
I/O readiness check so the handshake remains bounded without bypassing TLS.

=item C<cell($status, $name, @header_lines)>

Runs one handshake assertion. The arguments are the expected HTTP status, a
descriptive test name, and request header lines. It returns the refusal cause
and adds a named-refusal assertion for expected 403 responses.

=item C<cell_tls($port, $status, $name, @header_lines)>

Runs one handshake assertion over TLS on the supplied WebSocket companion
listener port. The arguments are the listener port, expected HTTP status,
descriptive test name, and request header lines. It returns the refusal cause
and adds a named-refusal assertion for expected 403 responses.

=item C<_command_available($name)>

Checks PATH for one executable, adding the Windows executable suffix and
using the platform's executable rule. The first argument is a basename; an
optional list of PATH directories supports deterministic lookup tests. With
no directory list, the helper uses the process PATH. The return value is true
when an executable is found and false otherwise.

=item C<_diagnostic_log_tail($path, $limit, $after_seek)>

Reads at most the final C<$limit> bytes from a startup log and labels the
result with its path. The arguments are a log path, a positive byte limit,
and an optional callback that receives the path after the initial seek. The
callback models a log that grows during the read. It returns the labelled
tail or an explicit unavailable reason if the file cannot be opened, sized,
sought, read, or closed. This keeps startup failure reports useful while
bounding their size.

=item C<_startup_failure_diagnostics($stdout_path, $stderr_path)>

Builds labelled diagnostics for both child streams from their paths. It uses
the same fixed 8 KB tail bound for each stream and returns the combined text
for C<diag> before the startup failure is reported with C<BAIL_OUT>.

=item C<_run_child_command(@command)>

Runs the executable and arguments in list form under C<Capture::Tiny> and
returns standard output, standard error, and the raw C<system> wait status.
The raw status preserves signal deaths and command-launch failures instead of
turning them into a successful zero exit code.

=item C<_child_socket_load()>

Runs the current interpreter as a child with one C<-I> argument for every
filesystem path in the parent C<@INC>, matching dashboard detached process
launches. It loads C<Socket> and returns the child's standard output, standard
error, and raw C<system> wait status, preserving signal termination and spawn
failure. The output identifies both the Perl module and the loaded native XS
library so the test can catch a split module and bootstrap path before
starting the server.

=item C<_child_dashboard_auth_load()>

Re-executes the current interpreter with the dashboard helper's early imports
and Perl library bootstrap, then loads C<Developer::Dashboard::Auth>. It takes
no arguments and returns the child's standard output, standard error, and raw
C<system> wait status. The output reports the interpreter, Socket module path,
and loaded native XS library paths so a standalone Socket probe cannot hide a
helper startup load-order failure. The report check accepts interpreter paths
that contain spaces.

=back

=head1 EXPECTED STATE

The ticket-specific thread-capable native workflow must pass every named
cell without skips, including the process lifecycle and TLS upgrade cells. A
threadless Perl skips this file by name because the real serving loop requires
interpreter threads. A non-Windows runtime that cannot signal its own
disposable child skips with the exact capability error before assertions; this
is not a pass and does not replace the native workflow proof.

=cut
