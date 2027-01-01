use strict;
use warnings;

use Encode qw(encode_utf8 decode_utf8);
use Errno ();
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select;
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads, so the WebSocket server cannot start here'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use JSON::PP ();

my $JSON = JSON::PP->new->utf8->allow_nonref;

my $workflow_path = File::Spec->catfile(
    $Bin, '..', '.github', 'workflows', 'issue-549-native-websocket.yml' );
SKIP: {
    skip 'repository workflow metadata is unavailable in a source distribution', 17
      if !-f $workflow_path;
    open my $workflow_fh, '<', $workflow_path or die "Cannot read $workflow_path: $!";
    local $/;
    my $workflow = <$workflow_fh>;
    close $workflow_fh or die "Cannot close $workflow_path: $!";
    my ($tools_step) = $workflow =~ /(^      - name: Require Unix liveness driver tools\n.*?)(?=^      - name:|\z)/ms;
    ok( defined $tools_step, 'Unix proof has an explicit liveness driver tools check' );
    like( $tools_step // '', qr/command -v node/,
        'Unix proof fails clearly if Node is unavailable' );
    like( $tools_step // '', qr/command -v timeout/,
        'Unix proof fails clearly if timeout is unavailable' );
    my ($unix_step) = $workflow =~ /(^      - name: Run Issue 549 liveness tests on Unix\n.*?)(?=^      - name:|\z)/ms;
    like( $unix_step // '', qr/ulimit -c unlimited/,
        'Unix proof enables core dumps before the liveness process tree runs' );
    my ($windows_step) = $workflow =~ /(^      - name: Run Issue 549 liveness tests on Windows\n.*?)(?=^      - name:|\z)/ms;
    ok( defined $windows_step, 'Windows proof has a dedicated liveness test step' );
    like( $windows_step // '', qr/\$env:DD_REQUIRE_NODE = '1'/,
        'Windows proof fails instead of passing when Node is unavailable' );
    my ($macos_step) = $workflow =~ /(^      - name: Install GNU timeout on macOS\n.*?)(?=^      - name:|\z)/ms;
    ok( defined $macos_step, 'macOS proof installs GNU timeout before its preflight' );
    like( $macos_step // '', qr/brew install coreutils/,
        'macOS proof installs coreutils when the runner lacks timeout' );
    like( $macos_step // '', qr{libexec/gnubin.*GITHUB_PATH}s,
        'macOS proof adds the GNU coreutils commands to PATH' );
    like( $workflow, qr/^  pull_request:\n/m,
        'native proof runs for the pull request' );
    unlike( $workflow, qr/^  push:\n/m,
        'native proof avoids duplicate push and pull request runs' );
    like( $workflow, qr/runner: macos-26\n/,
        'macOS proof uses the current native ARM64 runner label' );
    my ($diagnostic_step) = $workflow =~ /(^      - name: Diagnose macOS liveness crashes\n.*?)(?=^      - name:|\z)/ms;
    ok( defined $diagnostic_step,
        'macOS proof has a crash diagnostic step' );
    like( $diagnostic_step // '', qr/\blldb\b.*thread backtrace all/s,
        'macOS crash diagnostics print the native all-thread backtrace' );
    like( $diagnostic_step // '', qr/lldb --batch -c .*thread backtrace all' <\/dev\/null/s,
        'lldb cannot consume later core dump paths from the diagnostic loop' );
    like( $diagnostic_step // '', qr/kern\.corefile/s,
        'macOS crash diagnostics read the runner core dump location' );
    like( $diagnostic_step // '', qr/-name 'core\.\*'/,
        'macOS crash diagnostics inspect only core dump files' );
}

my $guide_path = File::Spec->catfile(
    $Bin, '..', 'lib', 'Developer', 'Dashboard', 'Guide', 'WebSocket.pod' );
SKIP: {
    skip 'WebSocket guide is unavailable in a source distribution', 3
      if !-f $guide_path;
    open my $guide_fh, '<', $guide_path or die "Cannot read $guide_path: $!";
    local $/;
    my $guide = <$guide_fh>;
    close $guide_fh or die "Cannot close $guide_path: $!";
    like( $guide,
        qr/The C<attach_attempt_id> field is optional;/,
        'WebSocket guide marks attach refusal metadata as optional' );
    like( $guide, qr/some refusal\s+paths do not include it\./,
        'WebSocket guide describes refusal paths without attach metadata' );
    like( $guide,
        qr/Raw clients correlate through the echoed attach\s+identity when the field is absent/,
        'WebSocket guide gives raw clients the identity correlation fallback' );
}

# Issue 549, ruled 17 Dec 2026: decode once at the boundary with
# invalid sequences replaced by U+FFFD; a server ping rides the
# liveness beat, any received frame stamps last-received, and 45
# seconds of received silence drops and reclaims the socket and
# its producers. The constructor seam liveness_seconds carries
# the drop bound for tests, 45 in production, the ping at a third
# of it, as idle_seconds already does for the idle window.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
SKIP: {
    skip 'server not loaded', 3 if !$LOADED;
    my ( $parsed_attach, $attach_error ) =
      Developer::Dashboard::WebSocket::_parse_subscription(
        'ws:attach:literal-hash549:wsfixture549.echo#42?attach_attempt_id=731' );
    is( $attach_error, undef,
        'attach attempt metadata is not confused with a literal hash in a command name (issue 549)' );
    is( $parsed_attach ? $parsed_attach->{identity} : '',
        'ws:cmd:literal-hash549:wsfixture549.echo#42',
        'the attach parser preserves the exact hash-bearing command identity (issue 549)' );
    is( $parsed_attach ? $parsed_attach->{attempt_id} : '', '731',
        'the attach parser returns query metadata as the attempt id (issue 549)' );
}
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $store = Developer::Dashboard::Collector->new( paths => $paths );

# AC1 to the letter (Maya, PR 566; Ryan ruling 19 Dec 2026,
# ACs never amended down to byte-width classes): cafe-acute,
# tick, green circle, pound, CJK and emoji, byte-exact in the
# data line AND in the collector name that routes it.
my $unicode_line = "caf\x{00E9} tick \x{2713} green \x{1F7E2} pound \x{00A3} cjk \x{4E2D}\x{6587} emoji \x{1F600}";
my $ac1_name     = "ws.caf\x{00E9}\x{2713}\x{1F7E2}\x{00A3}\x{4E2D}\x{6587}\x{1F600}";

for my $name ( 'ws.unicode', $ac1_name ) {
    my $bytes_name = encode_utf8($name);
    $store->write_job( $bytes_name,
        { name => $bytes_name, command => 'true', cwd => 'home', interval => 60 } );
    my $dir = $paths->collector_dir($bytes_name);
    make_path($dir);
    open my $fh, '>', File::Spec->catfile( $dir, 'combined' ) or die $!;
    binmode $fh;
    print {$fh} encode_utf8($unicode_line) . "\n";
    if ( $name eq 'ws.unicode' ) {
        print {$fh} "invalid \xFF\xFE here\n";
        print {$fh} "truncated \xC3 end\n";
        print {$fh} "overlong \xC0\xAF end\n";
        print {$fh} "lone \x80 end\n";
    }
    close $fh;
}


my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
    for my $skill_name ( 'wsfixture549', encode_utf8("caf\x{00E9}skill549") ) {
    my $skill_dir = $paths->skill_root($skill_name);
    make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
    for my $pair (
        [ 'SKILL.md', "# wsf\n" ],
        [ File::Spec->catfile( 'cli', 'echo' ),
          "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\nprint qq(args: ) . join(q( ), \@ARGV) . qq(; argc: ) . scalar(\@ARGV) . qq(\\n);\n"
          . "while (my \$line = <STDIN>) { chomp \$line; print qq(echo: \$line\\n); }\n" ] )
    {
        open my $fh, '>', File::Spec->catfile( $skill_dir, $pair->[0] ) or die $!;
        print {$fh} $pair->[1];
        close $fh;
    }
    chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'echo' );
    }
}
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new(
    paths => $paths, idle_seconds => 2, liveness_seconds => 6 )
  : undef;
my $producer_run_id_builder = Developer::Dashboard::WebSocket->can('_producer_run_id');
ok( $producer_run_id_builder,
    'producer run ids are built from a helper that accepts the server generation' );
SKIP: {
    skip 'producer run id helper is unavailable', 1 if !$producer_run_id_builder;
    my $first_generation = $producer_run_id_builder->(
        { server_id => 'ws-test', server_generation => 1 } );
    my $next_generation = $producer_run_id_builder->(
        { server_id => 'ws-test', server_generation => 2 } );
    isnt( $first_generation, $next_generation,
        'producer run ids differ across server generations even when worker counters restart' );
}
my $started = $server && eval { $server->start; 1 };
ok( $started, 'server starts' ) or diag $@;
{
    my $plain = Developer::Dashboard::WebSocket->new( paths => $paths );
    is( $plain->{liveness_seconds}, 45,
        'the production liveness bound is 45 seconds, ping at a third' );
}

{
    # Non-vacuous AC1 premise: every named character really
    # stands in both the data and the name judged below, so
    # trimming either string reds here by name, never passes
    # the roundtrip on a smaller set than the AC names.
    my @named = ( "caf\x{00E9}", "\x{2713}", "\x{1F7E2}",
        "\x{00A3}", "\x{4E2D}\x{6587}", "\x{1F600}" );
    ok( !( grep { index( $unicode_line, $_ ) < 0 || index( $ac1_name, $_ ) < 0 } @named ),
        'AC1 premise: cafe-acute, tick, green circle, pound, CJK and emoji stand in data and name' );
}

sub _payloads {
    my (@frames) = @_;
    return map {
        my $env = eval { $JSON->decode($_) };
        $env && ref $env eq 'HASH' ? $env : ()
    } @frames;
}

SKIP: {
    skip 'server did not start', 27 if !$started;

    my ($sock) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:ws.unicode' );
    my @envs = _payloads( Local::WebSocketProbe::ws_collect_text( $sock, 4 ) );
    my @payloads = map { $_->{payload} } grep { defined $_->{payload} && !ref $_->{payload} } @envs;
    ok( ( grep { $_ eq $unicode_line } @payloads ),
        'valid Unicode roundtrips byte-exact, no mojibake' )
      or diag 'payloads: ' . join( ' | ', map { encode_utf8($_) } @payloads );
    ok( ( grep { /\Ainvalid \x{FFFD}+ here\z/ } @payloads ),
        'invalid UTF-8 is replaced by U+FFFD by named rule' );
    for my $shape (qw(truncated overlong lone)) {
        ok( ( grep { /\A$shape \x{FFFD}+ end\z/ } @payloads ),
            "$shape UTF-8 is replaced, never passed through or died on" );
    }
    # A live line written after the subscription, not only recent.
    my $combined = File::Spec->catfile( $paths->collector_dir('ws.unicode'), 'combined' );
    open my $afh, '>>', $combined or die $!;
    binmode $afh;
    print {$afh} encode_utf8("live \x{00A3}\x{4E2D}") . "\n";
    close $afh;
    my @live = map { $_->{payload} // '' }
      _payloads( Local::WebSocketProbe::ws_collect_text( $sock, 5 ) );
    ok( ( grep { $_ eq "live \x{00A3}\x{4E2D}" } @live ),
        'a live Unicode line roundtrips too' );
    # A refusal naming a non-ASCII collector keeps its identity.
    my ($refusal_sock) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $refusal_sock,
        encode_utf8("ws:collector:no-\x{4E2D}") );
    my ( @raw_ref, @other_ref );
    my $ref_deadline = Time::HiRes::time() + 4;
    while ( Time::HiRes::time() < $ref_deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame(
            $refusal_sock, $ref_deadline - Time::HiRes::time() );
        last if !defined $opcode;
        if ( $opcode == 1 ) {
            push @raw_ref, $payload;
        }
        else {
            push @other_ref, $opcode . ':' . unpack( 'H*', $payload // '' );
        }
        last if $opcode == 8;
    }
    my @ref = _payloads(@raw_ref);
    ok( ( grep { ( $_->{identity} // '' ) eq "ws:collector:no-\x{4E2D}" } @ref ),
        'a non-ASCII refusal answers under its own identity' )
      or diag 'refusal frames: ' . join( ' | ', @raw_ref )
        . '; control frames: ' . join( ' | ', @other_ref )
        . '; identities: '
        . join( ' | ', map { encode_utf8( $_->{identity} // '?' ) } @ref );
    close $refusal_sock;
    close $sock;

    my ($named) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $named,
        encode_utf8("ws:collector:$ac1_name") );
    my @named_envs = _payloads( Local::WebSocketProbe::ws_collect_text( $named, 4 ) );
    ok( ( grep { ( $_->{identity} // '' ) eq "ws:collector:$ac1_name"
              && ( $_->{payload} // '' ) eq $unicode_line } @named_envs ),
        'a non-ASCII collector name routes and answers under its own identity' )
      or diag 'identities: ' . join( ' | ', map { encode_utf8( $_->{identity} // '?' ) } @named_envs );
    # The registry answers under the same identity the
    # subscriber used (CodeRabbit, PR 566): a character
    # string, judged while this socket still stands open,
    # so the idle window cannot reap the producer first.
    # Red today: the snapshot that crosses from the serving
    # routine keys it by its UTF-8 bytes, and the character
    # identity counts no producer while one stands.
    is( $server->producer_count("ws:collector:$ac1_name"), 1,
        'producer_count finds a non-ASCII collector under its character identity' );
    close $named;

    # Half-open: subscribe, then go silent without closing. The
    # socket must be dropped inside the liveness bound and its
    # producer reclaimed, never held for ever.
    my ($dead) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $dead, 'ws:collector:ws.unicode' );
    my @dead_envs = _payloads( Local::WebSocketProbe::ws_collect_text( $dead, 2 ) );
    # Premise (CodeRabbit, PR 566): the subscription really
    # registered and its producer stands, or the reclaim
    # below accepts a count that was already zero.
    ok( ( grep { ( $_->{identity} // '' ) eq 'ws:collector:ws.unicode' } @dead_envs )
          && $server->producer_count('ws:collector:ws.unicode') == 1,
        'half-open premise: the subscription answered and its producer stands' );
    Time::HiRes::sleep(9);
    ok( Local::WebSocketProbe::ws_socket_closed( $dead, 5 ),
        'a half-open socket is dropped inside the liveness bound' );
    my $freed = 0;
    for ( 1 .. 20 ) {
        if ( $server->producer_count('ws:collector:ws.unicode') == 0 ) { $freed = 1; last }
        Time::HiRes::sleep(0.5);
    }
    ok( $freed, 'its producer is reclaimed with it' );
    close $dead;
    my ($fresh) = Local::WebSocketProbe::ws_handshake($port);
    ok( $fresh, 'the dropped slot takes a fresh client' );
    close $fresh if $fresh;

    # Healthy idle: stay connected through two bounds on
    # the server's own pings alone (CodeRabbit, PR 566).
    # Unsolicited pongs every second proved only that any
    # received frame stamps the clock - a server that never
    # pinged would pass. This socket sends nothing of its
    # own: a receive loop answers each actual protocol
    # ping, and nothing else, for thirteen seconds against
    # the six second bound. The probe helper's receive
    # path pongs pings but counts none, so the loop is
    # spelled here and the pings seen are the premise.
    my ($idle) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $idle, 'ws:collector:ws.unicode' );
    Local::WebSocketProbe::ws_collect_text( $idle, 2 );
    my ( $pings, $idle_buf, $idle_eof ) = ( 0, '', 0 );
    {
        require IO::Select;
        my $sel = IO::Select->new($idle);
        my $end = Time::HiRes::time() + 13;
        while ( Time::HiRes::time() < $end && !$idle_eof ) {
            next if !$sel->can_read(0.2);
            my $chunk = '';
            my $n = sysread( $idle, $chunk, 16384 );
            if ( !defined $n || $n == 0 ) { $idle_eof = 1; last }
            $idle_buf .= $chunk;
            while ( length($idle_buf) >= 2 ) {
                my ( $b1, $b2 ) = unpack( 'CC', substr( $idle_buf, 0, 2 ) );
                my $len  = $b2 & 0x7F;
                my $head = 2;
                if ( $len == 126 ) { last if length($idle_buf) < 4; $len = unpack( 'n', substr( $idle_buf, 2, 2 ) ); $head = 4 }
                elsif ( $len == 127 ) { last if length($idle_buf) < 10; $len = unpack( 'N', substr( $idle_buf, 6, 4 ) ); $head = 10 }
                last if length($idle_buf) < $head + $len;
                my $payload = substr( $idle_buf, $head, $len );
                substr( $idle_buf, 0, $head + $len ) = '';
                if ( ( $b1 & 0x0F ) == 9 ) {
                    $pings++;
                    Local::WebSocketProbe::ws_send_frame(
                        $idle, opcode => 10, payload => $payload );
                }
            }
        }
    }
    ok( $pings >= 2 && !$idle_eof,
        'premise: the server really pinged the idle socket through two bounds' )
      or diag "pings=$pings eof=$idle_eof";
    Local::WebSocketProbe::ws_send_text( $idle, 'ws:collector:no-such-idle549' );
    my @after = _payloads( Local::WebSocketProbe::ws_collect_text( $idle, 4 ) );
    ok( ( grep { ( $_->{identity} // '' ) eq 'ws:collector:no-such-idle549' } @after ),
        'a socket answering only real pings is never dropped and still answers after two bounds' );
    close $idle;
    # Inbound: an invalid UTF-8 text frame closes with 1007, the
    # RFC's invalid payload code; a binary frame is bytes and is
    # never UTF-8 judged, so the stdin road stays untouched.
    my ($bad) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_frame( $bad, opcode => 1, payload => "ws:collector:\xFF\xFE" );
    my ( $op, $payload ) = Local::WebSocketProbe::ws_recv_frame( $bad, 5 );
    ok( defined $op && $op == 8 && length($payload) >= 2
          && unpack( 'n', substr( $payload, 0, 2 ) ) == 1007,
        'an invalid inbound text frame closes with 1007' );
    close $bad;

    # Subscription-shaped binary (CodeRabbit, PR 566):
    # random invalid bytes alone cannot tell a binary frame
    # left unrouted from one routed and refused somewhere
    # unheard. A binary frame spelling a whole subscription
    # must draw no envelope under that identity, the invalid
    # bytes stay unjudged, and a text subscription under a
    # different identity is the survival control.
    my ($bin) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_frame( $bin, opcode => 2,
        payload => 'ws:collector:no-such-binary549' );
    Local::WebSocketProbe::ws_send_frame( $bin, opcode => 2, payload => "\xFF\xFE\x00\x80" );
    Local::WebSocketProbe::ws_send_text( $bin, 'ws:collector:no-such-text549' );
    my @bin_envs = _payloads( Local::WebSocketProbe::ws_collect_text( $bin, 4 ) );
    ok( !( grep { ( $_->{identity} // '' ) eq 'ws:collector:no-such-binary549' } @bin_envs ),
        'a subscription-shaped binary frame is never routed' )
      or diag 'identities: ' . join( ' | ', map { $_->{identity} // '?' } @bin_envs );
    ok( ( grep { ( $_->{identity} // '' ) eq 'ws:collector:no-such-text549' } @bin_envs ),
        'a binary frame is never UTF-8 judged and the connection stands' );
    close $bin;
    # Measured: a protocol ping arrives on the beat, and the
    # drop lands at the bound, not at once and not for ever.
    my ($raw) = Local::WebSocketProbe::ws_handshake($port);
    my $t0 = Time::HiRes::time();
    my ( $ping_at, $drop_at, $buf, $evict_close ) = ( undef, undef, '', undef );
    require IO::Select;
    my $sel = IO::Select->new($raw);
    while ( Time::HiRes::time() - $t0 < 14 ) {
        if ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n = sysread( $raw, $chunk, 16384 );
            if ( !defined $n || $n == 0 ) { $drop_at = Time::HiRes::time() - $t0; last }
            $buf .= $chunk;
            while ( length($buf) >= 2 ) {
                my ( $b1, $b2 ) = unpack( 'CC', substr( $buf, 0, 2 ) );
                my $len = $b2 & 0x7F;
                my $head = 2;
                if ( $len == 126 ) { last if length($buf) < 4; $len = unpack( 'n', substr( $buf, 2, 2 ) ); $head = 4 }
                elsif ( $len == 127 ) { last if length($buf) < 10; $len = unpack( 'N', substr( $buf, 6, 4 ) ); $head = 10 }
                last if length($buf) < $head + $len;
                $ping_at //= Time::HiRes::time() - $t0 if ( $b1 & 0x0F ) == 9;
                $evict_close //= substr( $buf, $head, $len ) if ( $b1 & 0x0F ) == 8;
                substr( $buf, 0, $head + $len ) = '';
            }
        }
    }
    ok( defined $ping_at && $ping_at < 4.5, 'a protocol ping rides the liveness beat, measured' );
    # Six second bound, two seconds of explicit scheduling
    # allowance for a loaded leg; the exact boundary is
    # held by the controlled tick cells below, never by
    # asking a wire clock for one 0.05 second loop slice.
    ok( defined $drop_at && $drop_at >= 5 && $drop_at < 8,
        'the drop lands at the bound, measured, not at once' )
      or diag 'drop_at: ' . ( $drop_at // 'never' );
    # Server eviction is distinguishable on the wire
    # (Ryan ruling, 19 Dec 2026): a plain socket close
    # reads to the page as an ordinary network drop, and
    # its replay restarts short-form commands that finished
    # during the silence. The eviction close frame carries
    # application code 4001, reason d2-liveness, before
    # the socket goes. Red today: no close frame at all.
    ok( defined $evict_close && length($evict_close) >= 2
          && unpack( 'n', substr( $evict_close, 0, 2 ) ) == 4001
          && substr( $evict_close, 2 ) eq 'd2-liveness',
        'a liveness eviction closes with 4001 d2-liveness, never a plain drop' )
      or diag 'evict close: ' . ( defined $evict_close
        ? unpack( 'H*', $evict_close ) : 'none' );
    close $raw;
    my ($declaration) = Local::WebSocketProbe::ws_handshake(
        $port, cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $declaration,
        'd2-declare 731 ws:cmd@wsfixture549.echo' );
    my @declaration_envs = _payloads(
        Local::WebSocketProbe::ws_collect_text( $declaration, 3 ) );
    my ($declaration_ack) = grep {
        ( $_->{kind} // '' ) eq 'declaration'
          && ( $_->{identity} // '' ) =~ /\Aws:cmd(?::wsfixture549\.echo:wsfixture549\.echo|\@wsfixture549\.echo)\z/
          && ( $_->{declaration_id} // '' ) eq '731'
          && ( $_->{run_id} // '' ) ne ''
      } @declaration_envs;
    ok( $declaration_ack,
        'a correlated redeclaration receives its exact producer run id before output (issue 549)' )
      or diag 'correlated declaration frames: '
        . join( ' | ', map { $JSON->canonical->encode($_) } @declaration_envs );
    close $declaration;
    # Stdin: Unicode sent to a command reaches it as the same
    # UTF-8 bytes and echoes back as itself.
    my ($cmd) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $cmd, 'ws:cmd@wsfixture549.echo' );
    Local::WebSocketProbe::ws_collect_text( $cmd, 3 );
    Local::WebSocketProbe::ws_send_text( $cmd,
        encode_utf8("send ws:cmd\@wsfixture549.echo caf\x{00E9} \x{4E2D}") );
    my @echo_envs = _payloads( Local::WebSocketProbe::ws_collect_text( $cmd, 5 ) );
    my @echoed = map { $_->{payload} // '' } @echo_envs;
    ok( ( grep { $_ eq "echo: caf\x{00E9} \x{4E2D}" } @echoed ),
        'Unicode stdin reaches the command byte-exact and echoes itself' )
      or diag 'echoed: ' . join( ' | ', map { encode_utf8($_) } @echoed );
    ok( ( grep { ( $_->{identity} // '' ) eq 'ws:cmd@wsfixture549.echo'
          && defined $_->{run_id} && $_->{run_id} ne '' } @echo_envs ),
        'command producer envelopes carry a non-empty run id for declaration correlation' );
    close $cmd;
    my ($attach) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    my $attach_attempt = 'ws:attach:missing549:wsfixture549.echo#731';
    Local::WebSocketProbe::ws_send_text( $attach, $attach_attempt );
    my @attach_refusals = _payloads( Local::WebSocketProbe::ws_collect_text( $attach, 2 ) );
    my ($attach_refusal) = grep {
        ( $_->{identity} // '' ) eq $attach_attempt
          && ( $_->{kind} // '' ) eq 'refusal'
      } @attach_refusals;
    is( $attach_refusal ? ( $attach_refusal->{attach_attempt_id} // '' ) : '', '731',
        'attach refusal echoes the request correlation id (issue 549)' );
    close $attach;
    # A busy client, traffic every second, is never dropped.
    my ($busy) = Local::WebSocketProbe::ws_handshake($port);
    for ( 1 .. 9 ) {
        Local::WebSocketProbe::ws_send_text( $busy, 'ws:collector:no-such-one' );
        Time::HiRes::sleep(1);
    }
    # Drain whatever the interval buffered, then ask under a
    # distinct identity: only a fresh answer proves the
    # client still stands, never an early refusal left in
    # the buffer by a socket since dropped.
    Local::WebSocketProbe::ws_collect_text( $busy, 1 );
    Local::WebSocketProbe::ws_send_text( $busy, 'ws:collector:no-such-fresh549' );
    my @busy_envs = _payloads( Local::WebSocketProbe::ws_collect_text( $busy, 3 ) );
    ok( ( grep { ( $_->{identity} // '' ) eq 'ws:collector:no-such-fresh549' } @busy_envs ),
        'a busy client is never dropped by the liveness clock' );
    close $busy;
    my ($argcmd) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $argcmd,
        encode_utf8("ws:cmd\@wsfixture549.echo?caf\x{00E9}") );
    my @args = map { $_->{payload} // '' }
      _payloads( Local::WebSocketProbe::ws_collect_text( $argcmd, 5 ) );
    ok( ( grep { $_ eq "args: caf\x{00E9}; argc: 1" } @args ),
        'a Unicode command argument reaches argv as UTF-8 bytes' )
      or diag 'args: ' . join( ' | ', map { encode_utf8($_) } @args );
    close $argcmd;
    # Decoding once must not re-tokenise: a nonbreaking
    # space inside an argument was one argument on the byte
    # road, and stays one. Only the ASCII separators the
    # protocol always split on may split.
    my ($nbsp) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $nbsp,
        encode_utf8("ws:cmd\@wsfixture549.echo?a\x{00A0}b c") );
    my @nbsp_args = map { $_->{payload} // '' }
      _payloads( Local::WebSocketProbe::ws_collect_text( $nbsp, 5 ) );
    # The count beside the line (CodeRabbit, PR 566): the
    # joined args line alone is the same for one argument
    # and two, so a router that stopped splitting on ASCII
    # spaces would pass it.
    ok( ( grep { $_ eq "args: a\x{00A0}b c; argc: 2" } @nbsp_args ),
        'a nonbreaking space stays inside its argument, ASCII alone splits' )
      or diag 'nbsp: ' . join( ' | ', map { encode_utf8($_) } @nbsp_args );
    close $nbsp;
    my ($uskill) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $uskill,
        encode_utf8("ws:cmd\@caf\x{00E9}skill549.echo") );
    my @uruns = map { $_->{payload} // '' }
      _payloads( Local::WebSocketProbe::ws_collect_text( $uskill, 5 ) );
    ok( ( grep { !ref $_ && $_ =~ /\Aargs:/ } @uruns ),
        'a Unicode skill name resolves against the byte roots and runs' )
      or diag 'uskill: ' . join( ' | ', map { ref $_ ? 'obj' : encode_utf8($_) } @uruns );
    close $uskill;
}

{
    # Receive-silence bounds must use a monotonic clock. A wall
    # clock step cannot evict an otherwise healthy connection.
    my $mono = 100;
    my $wall = 200000;
    local *Developer::Dashboard::WebSocket::_monotonic_now = sub { $mono };
    local *Time::HiRes::time = sub { $wall };
    my $path = File::Spec->catfile( $home, "monotonic549-$$" );
    open my $sock, '>', $path or die $!;
    binmode $sock;
    my $client = { fd => 549, phase => 'open', sock => $sock,
        subs => {}, out => '', liveness_seq => 0,
        last_received_at => $mono, last_sent_at => $mono + 3600 };
    my $state = { clients => { 549 => $client }, producers => {} };
    my $tick = Developer::Dashboard::WebSocket->can('_tick_liveness');
    $tick->( { liveness_seconds => 6 }, $state );
    ok( $state->{clients}{549},
        'wall-clock jump does not count as received silence (issue 549)' );
    close $sock;
}

{
    # The server bound may be widened by an embedding caller,
    # but the browser's application clock still expires at 45s.
    # Keep the server heartbeat safely below that client bound.
    my $now = 1000;
    local *Developer::Dashboard::WebSocket::_monotonic_now = sub { $now };
    my $tick = Developer::Dashboard::WebSocket->can('_tick_liveness');
    my $path = File::Spec->catfile( $home, "wide-heartbeat549-$$" );
    open my $sock, '>', $path or die $!;
    binmode $sock;
    my $client = { fd => 549, phase => 'open', sock => $sock,
        subs => {}, out => '', liveness_seq => 0,
        last_received_at => $now - 20, last_sent_at => $now - 20 };
    my $state = { clients => { 549 => $client }, producers => {} };
    $tick->( { liveness_seconds => 600 }, $state );
    close $sock;
    open my $fh, '<', $path or die $!;
    binmode $fh;
    local $/;
    my $wire = <$fh> // '';
    close $fh;
    ok( $wire =~ /ws:liveness/,
        'wide liveness bound still sends an application heartbeat before browser stale' );
    ok( index( $wire, pack( 'CC', 0x89, 0 ) ) >= 0,
        'wide liveness bound sends the protocol ping on the same capped beat' );
}

{
    # An overflow discovered while flushing a protocol ping
    # enters draining. The liveness tick must not fall through
    # to the application heartbeat and flush that same client a
    # second time in the same slice.
    my $tick = Developer::Dashboard::WebSocket->can('_tick_liveness');
    my $client = { fd => 549, phase => 'open', sock => undef,
        subs => {}, out => '', overflow => 0, liveness_seq => 0,
        last_received_at => 7, last_sent_at => 0 };
    my $state = { clients => { 549 => $client }, producers => {} };
    my $flushes = 0;
    local *Time::HiRes::time = sub { 10 };
    local *Developer::Dashboard::WebSocket::_monotonic_now = sub { 10 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub {
        my ( $flush_state, $flush_client ) = @_;
        $flushes++;
        $flush_client->{phase} = 'draining';
        $flush_client->{drain_deadline} = 16;
        return;
    };
    $tick->( { liveness_seconds => 6 }, $state );
    is( $flushes, 1, 'ping overflow enters draining without a second flush this slice' );
    is( $client->{phase}, 'draining', 'ping overflow remains in its bounded draining phase' );
}

{
    # Controlled boundary: just under the bound the tick
    # pings and the client stands; at the bound the same
    # tick drops it. No wire clock, no scheduling window:
    # the clock the tick reads is frozen for the whole
    # block, so a pause between building the fixture and
    # ticking it can never walk the under-bound client
    # over the bound on a loaded leg.
    my $frozen = Developer::Dashboard::WebSocket::_monotonic_now();
    local *Developer::Dashboard::WebSocket::_monotonic_now = sub { $frozen };
    my $tick = Developer::Dashboard::WebSocket->can('_tick_liveness');
    my $made = sub {
        my ($silence) = @_;
        open my $sock, '>', File::Spec->catfile( $home, "tick549-$$" ) or die $!;
        my $client = { fd => 549, phase => 'open', sock => $sock,
            subs => {}, out => '', liveness_seq => 0,
            last_received_at => $frozen - $silence,
            last_sent_at => $frozen };
        return ( { clients => { 549 => $client }, producers => {} }, $client );
    };
    my ( $under, $under_client ) = $made->(5.5);
    $tick->( { liveness_seconds => 6 }, $under );
    ok( $under->{clients}{549}, 'controlled tick: under the bound the client stands' );
    close $under_client->{sock};
    # Exactly the bound, on the frozen clock (CodeRabbit,
    # PR 566): 6.5 also passes a predicate weakened to
    # strictly greater.
    my ($at) = $made->(6);
    $tick->( { liveness_seconds => 6 }, $at );
    ok( !$at->{clients}{549}, 'controlled tick: at the bound the client is dropped' );

    # Ping lower bound (requirement 1: protocol ping AFTER a
    # third of the bound of nothing received; Maya, PR 566).
    # The wire cell above only bounds the ping from above, so
    # a ping-immediately or ping-every-tick mutant passed it.
    # Same frozen clock, bound 6, beat 2: the socket is a
    # file, so the exact bytes flushed are the witness. The
    # sent clock is parked ahead so the ws:liveness envelope
    # can never confound those bytes on a loaded leg; the
    # envelope has its own cells.
    my $ping_cell = sub {
        my ( $tag, $silence ) = @_;
        my $path = File::Spec->catfile( $home, "ping549-$tag-$$" );
        open my $sock, '>', $path or die $!;
        binmode $sock;
        my $client = { fd => 549, phase => 'open', sock => $sock,
            subs => {}, out => '', liveness_seq => 0,
            last_received_at => $frozen - $silence,
            last_sent_at => $frozen + 3600 };
        return ( { clients => { 549 => $client }, producers => {} },
            $client, $path );
    };
    my $wire = sub {
        my ($path) = @_;
        open my $fh, '<', $path or die $!;
        binmode $fh;
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return defined $bytes ? $bytes : '';
    };
    for my $cell ( [ 'fresh', 0, 'a client that just received a frame' ],
        [ 'under', 1.9, 'received silence under the beat' ] )
    {
        my ( $state, $client, $path ) = $ping_cell->( $cell->[0], $cell->[1] );
        $tick->( { liveness_seconds => 6 }, $state );
        ok( $state->{clients}{549} && !defined $client->{last_ping_at}
              && $client->{out} eq '' && $wire->($path) eq '',
            "controlled tick: no ping for $cell->[2]" )
          or diag 'wire: ' . unpack( 'H*', $wire->($path) );
        close $client->{sock};
    }
    my ( $beat_state, $beat_client, $beat_path ) = $ping_cell->( 'beat', 2 );
    $tick->( { liveness_seconds => 6 }, $beat_state );
    ok( $beat_state->{clients}{549}
          && ( $beat_client->{last_ping_at} // 0 ) == $frozen
          && $wire->($beat_path) eq "\x89\x00",
        'controlled tick: at the beat exactly one protocol ping, opcode 9, empty payload' )
      or diag 'wire: ' . unpack( 'H*', $wire->($beat_path) );
    $tick->( { liveness_seconds => 6 }, $beat_state );
    ok( $wire->($beat_path) eq "\x89\x00",
        'controlled tick: an immediate retick pings no second time inside the beat' )
      or diag 'wire: ' . unpack( 'H*', $wire->($beat_path) );
    close $beat_client->{sock};
}

SKIP: {
    # The eviction close frame drains, it is not discarded
    # (CodeRabbit Major, PR 566). A trickling client is not
    # stale: application frames keep arriving and restamp its
    # clock, the ping rides behind the same backlog and is
    # never reached, so no pong stands and the server evicts
    # with bytes still pending under the out cap. One flush
    # then an unconditional drop discards the 4001 frame with
    # the backlog; the page sees 1006, an ordinary drop, and
    # replays standing short-form commands, restarting one
    # that finished during the silence - exactly what Ryan
    # ruled eviction must never do. Contract pinned: the
    # logical slot and subscriptions are reclaimed at
    # eviction, no further application frame is routed to
    # that transport, the pending bytes and the 4001 frame
    # drain on the existing serving slices (_flush_pending
    # and _tick_liveness, driven here), and a peer that never
    # reads loses the transport inside a drain deadline no
    # longer than the liveness bound itself.
    require IO::Socket::INET;
    require Socket;
    my $clock = Developer::Dashboard::WebSocket::_monotonic_now();
    local *Developer::Dashboard::WebSocket::_monotonic_now = sub { $clock };
    my $pair = sub {
        my $listen = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0,
            Listen => 1, ReuseAddr => 1 ) or return;
        my $peer = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $listen->sockport ) or return;
        my $sock = $listen->accept or return;
        close $listen;
        for my $h ( $sock, $peer ) { binmode $h; $h->blocking(0) }
        setsockopt( $sock, Socket::SOL_SOCKET(), Socket::SO_SNDBUF(), 4096 );
        setsockopt( $peer, Socket::SOL_SOCKET(), Socket::SO_RCVBUF(), 4096 );
        # Fill the kernel until it refuses, premise not hope.
        my $full = 0;
        for ( 1 .. 400 ) {
            my $w = syswrite( $sock, 'K' x 8192 );
            if ( !defined $w ) { $full = 1; last }
        }
        return $full ? ( $sock, $peer ) : ();
    };
    my ( $sock, $peer ) = $pair->();
    skip 'platform will not stage a full kernel buffer', 5 if !$sock;
    my $stage = sub {
        my ($s) = @_;
        my $fd = fileno $s;
        my $client = { fd => $fd, phase => 'open', sock => $s,
            subs => { 'ws:cmd@fix549.drain' => 1 },
            out => 'PENDING549' . ( 'P' x 4000 ), liveness_seq => 0,
            last_received_at => $clock - 6, last_sent_at => $clock };
        my $state = { clients => { $fd => $client },
            producers => { 'ws:cmd@fix549.drain' =>
                { subscribers => { $fd => $client } } } };
        return ( $state, $client );
    };
    my $slices = sub {
        my ($state) = @_;
        Developer::Dashboard::WebSocket::_flush_pending($state);
        Developer::Dashboard::WebSocket::_tick_liveness(
            { liveness_seconds => 6 }, $state );
    };
    my ( $state, $client ) = $stage->($sock);
    ok( length $client->{out} > 0 && !$client->{overflow},
        'drain premise: kernel full, application bytes pending under the cap' );
    $slices->($state);
    ok( !( grep { ( $_->{phase} // '' ) eq 'open' } values %{ $state->{clients} } )
          && !keys %{ $state->{producers}{'ws:cmd@fix549.drain'}{subscribers} },
        'eviction reclaims the slot and subscriptions at once, drain or not' );
    Developer::Dashboard::WebSocket::_queue_text( $client, 'AFTER-EVICTION549' );
    my ( $got, $eof ) = ( '', 0 );
    for ( 1 .. 250 ) {
        $slices->($state);
        my $n = sysread( $peer, my $chunk, 65536 );
        if ( defined $n ) { $n ? ( $got .= $chunk ) : ( $eof = 1 ) }
        last if $eof;
        Time::HiRes::sleep(0.02);
    }
    my $close_frame = Developer::Dashboard::WebSocket::_frame_bytes(
        8, pack( 'n', 4001 ) . 'd2-liveness' );
    ok( index( $got, 'PENDING549' ) >= 0
          && substr( $got, -length $close_frame ) eq $close_frame,
        'a resumed reader drains the backlog and ends on 4001, never 1006' )
      or diag 'bytes ' . length($got) . ' eof ' . $eof
        . ' tail ' . unpack( 'H*', substr( $got, -24 ) );
    ok( index( $got, 'AFTER-EVICTION549' ) < 0,
        'no application frame is routed to the closing transport' );
    close $peer;

    my ( $sock2, $peer2 ) = $pair->();
    skip 'second full buffer would not stage', 1 if !$sock2;
    my ( $state2, $client2 ) = $stage->($sock2);
    $slices->($state2);
    $clock += 7;
    $slices->($state2) for 1 .. 3;
    my $closed = 0;
    for ( 1 .. 100 ) {
        my $n = sysread( $peer2, my $chunk, 65536 );
        if ( defined $n && $n == 0 ) { $closed = 1; last }
        Time::HiRes::sleep(0.02) if !defined $n;
    }
    ok( $closed,
        'a peer that never reads loses the transport inside the drain deadline' );
    close $peer2;
}

SKIP: {
    # The output-overflow drop is loud and bounded, never
    # silent (Ryan ruling, 19 Dec 2026). _queue_frame sets
    # the overflow latch once queued output passes
    # MAX_OUT_BUFFER and refuses further queueing, and
    # _flush_client then drops the client whole: no close
    # frame, so the page sees 1006, an ordinary drop, and
    # replays standing short-form commands, restarting one
    # that finished while its output was being discarded -
    # the same harm the 4001 eviction close above exists to
    # stop, through the one drop path left silent. Contract
    # pinned: application close code 4002, reason
    # d2-overflow (4002 stands on no other wire in the
    # product or the tests - the only 4002s in the tree are
    # process ids), distinct from 4001 because the cause is
    # a discarded stream, not silence. The logical slot and
    # subscriptions are reclaimed the slice the overflow is
    # met, nothing further is routed, and the transport
    # drains on the existing serving slices (_flush_pending
    # and _tick_liveness, driven here; the serving state
    # carries cfg, so the flush path knows the bound) inside
    # a drain deadline following the same liveness_seconds
    # bound as the eviction drain, never longer. What a
    # resumed reader is owed is a parseable stream ending
    # on 4002, whole frames only - not one named mechanism:
    # draining the whole buffered backlog behind the close
    # (the eviction shape) passes, and so would truncating
    # at a frame boundary, since the stream past the latch
    # is already discarded and the connection is ending
    # either way. Discarding the buffer blind fails, as it
    # should: the kernel can end mid-frame, and close bytes
    # behind a truncated frame parse as its payload, never
    # as a close. The under-cap slow client is not re-pinned
    # here: t/1052 finding 1 holds it, still subscribed and
    # delivering after a pause.
    require IO::Socket::INET;
    require Socket;
    my $real  = \&Developer::Dashboard::WebSocket::_monotonic_now;
    my $clock = $real->();
    local *Developer::Dashboard::WebSocket::_monotonic_now = sub { $clock };
    my $pair = sub {
        my $listen = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0,
            Listen => 1, ReuseAddr => 1 ) or return;
        my $peer = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $listen->sockport ) or return;
        my $sock = $listen->accept or return;
        close $listen;
        for my $h ( $sock, $peer ) { binmode $h; $h->blocking(0) }
        setsockopt( $sock, Socket::SOL_SOCKET(), Socket::SO_SNDBUF(), 65536 );
        setsockopt( $peer, Socket::SOL_SOCKET(), Socket::SO_RCVBUF(), 65536 );
        # 64k buffers, not the eviction arm's 4k: the drain
        # below carries over a megabyte, and through 4k
        # buffers it judged TCP timers for 27 seconds on the
        # throwaway mutant, against 10 milliseconds here.
        # Fill the kernel with whole text frames until it
        # refuses, keeping the unsent remainder as the head
        # of the queued output. The frames are large against
        # the buffers so the kernel ordinarily ends mid-frame
        # (8k frames landed it on a boundary, where a blind
        # discard would have parsed by luck),
        # exactly as a partial syswrite leaves it. Raw filler
        # would make a parseable stream impossible to judge.
        my ( $pending, $full, $seq ) = ( '', 0, 0 );
        for ( 1 .. 4000 ) {
            $pending .= Developer::Dashboard::WebSocket::_frame_bytes(
                1, 'FILL549-' . ++$seq . '-' . ( 'K' x 50000 ) )
              if length $pending < 51000;
            my $w = syswrite( $sock, $pending );
            if ( !defined $w ) { $full = 1; last }
            substr( $pending, 0, $w ) = '' if $w;
        }
        return $full ? ( $sock, $peer, $pending ) : ();
    };
    my $stage = sub {
        my ( $s, $pending ) = @_;
        my $fd = fileno $s;
        my $client = { fd => $fd, phase => 'open', sock => $s,
            subs => { 'ws:cmd@fix549.overflow' => 1 },
            out => $pending, liveness_seq => 0,
            last_received_at => $clock, last_sent_at => $clock };
        my $state = { clients => { $fd => $client },
            cfg => { liveness_seconds => 6 },
            producers => { 'ws:cmd@fix549.overflow' =>
                { subscribers => { $fd => $client } } } };
        # Through the product queue path, so the latch is the
        # product's own, set on genuinely queued output.
        for my $i ( 1 .. 500 ) {
            last if $client->{overflow};
            Developer::Dashboard::WebSocket::_queue_text(
                $client, "OVER549-$i-" . ( 'O' x 16000 ) );
        }
        return ( $state, $client );
    };
    my $slices = sub {
        my ($state) = @_;
        Developer::Dashboard::WebSocket::_flush_pending($state);
        Developer::Dashboard::WebSocket::_tick_liveness(
            { liveness_seconds => 6 }, $state );
    };
    my ( $sock, $peer, $pending ) = $pair->();
    skip 'platform will not stage a full kernel buffer', 5 if !$sock;
    my ( $state, $client ) = $stage->( $sock, $pending );
    my $latched = length $client->{out};
    Developer::Dashboard::WebSocket::_queue_text( $client, 'AFTER-LATCH549' );
    # Trued for the retained-bytes ceiling (Hugo scan, PR 566,
    # 19 Dec 2026): this premise once asserted the latch stood
    # PAST MAX_OUT_BUFFER, which is the defect itself - the
    # crossing frame was appended whole before the latch was
    # set, so one frame could retain megabytes past the cap.
    # The ceiling contract is the latch set with the retained
    # queue never past the cap (the crossing frame refused
    # whole, the frames before it kept, so the whole-frame
    # stream below still parses to its close), and the staging
    # loop above still terminates: it queues until the latch,
    # and the frame that would cross is the one that sets it.
    # The loud close appended later may carry the draining
    # buffer a close frame past the cap; queue time is what is
    # judged here.
    ok( $client->{overflow}
          && $latched <= Developer::Dashboard::WebSocket::MAX_OUT_BUFFER()
          && $latched > Developer::Dashboard::WebSocket::MAX_OUT_BUFFER() / 2
          && length( $client->{out} ) == $latched
          && $client->{phase} eq 'open'
          && keys %{ $state->{producers}{'ws:cmd@fix549.overflow'}{subscribers} },
        'overflow premise: kernel full, latch set at the crossing frame, retained queue never past MAX_OUT_BUFFER, queueing refused, subscription standing' )
      or diag 'queued ' . $latched . ' overflow ' . ( $client->{overflow} // 0 )
        . ' cap ' . Developer::Dashboard::WebSocket::MAX_OUT_BUFFER();
    # The frozen clock is set to the real one at the trigger,
    # so a deadline stamped on either clock is judged alike.
    $clock = $real->();
    $client->{last_received_at} = $clock;
    $slices->($state);
    ok( !( grep { ( $_->{phase} // '' ) eq 'open' } values %{ $state->{clients} } )
          && !keys %{ $state->{producers}{'ws:cmd@fix549.overflow'}{subscribers} },
        'overflow reclaims the slot and subscriptions at once, drain or not' );
    Developer::Dashboard::WebSocket::_queue_text( $client, 'AFTER-OVERFLOW549' );
    my ( $got, $eof ) = ( '', 0 );
    my $until = $real->() + 30;
    while ( !$eof && $real->() < $until ) {
        $slices->($state);
        my $moved = 0;
        while (1) {
            my $n = sysread( $peer, my $chunk, 65536 );
            last if !defined $n;
            if ( !$n ) { $eof = 1; last }
            $got .= $chunk;
            $moved = 1;
        }
        Time::HiRes::sleep(0.005) if !$moved && !$eof;
    }
    my @frames;
    my $rest = $got;
    while ( length $rest >= 2 ) {
        my ( $b1, $b2 ) = unpack( 'CC', substr( $rest, 0, 2 ) );
        my $len  = $b2 & 0x7F;
        my $head = 2;
        if ( $len == 126 ) { last if length($rest) < 4; $len = unpack( 'n', substr( $rest, 2, 2 ) ); $head = 4 }
        elsif ( $len == 127 ) { last if length($rest) < 10; $len = unpack( 'N', substr( $rest, 6, 4 ) ); $head = 10 }
        last if ( $b2 & 0x80 ) || length($rest) < $head + $len;
        push @frames, [ $b1 & 0x0F, substr( $rest, $head, $len ) ];
        substr( $rest, 0, $head + $len ) = '';
    }
    my $last_frame = @frames ? $frames[-1] : [ -1, '' ];
    ok( $eof && !length($rest) && @frames >= 2
          && !( grep { $_->[0] != 1 } @frames[ 0 .. $#frames - 1 ] )
          && $last_frame->[0] == 8
          && $last_frame->[1] eq pack( 'n', 4002 ) . 'd2-overflow',
        'a resumed reader gets a parseable whole-frame stream ending on 4002 d2-overflow, never 1006' )
      or diag 'bytes ' . length($got) . ' eof ' . $eof . ' frames ' . scalar(@frames)
        . ' leftover ' . length($rest)
        . ' last opcode ' . $last_frame->[0]
        . ' tail ' . unpack( 'H*', substr( $got, -24 ) );
    ok( length($got) > 0 && index( $got, 'AFTER-LATCH549' ) < 0
          && index( $got, 'AFTER-OVERFLOW549' ) < 0,
        'nothing is routed past the latch or to the closing transport' );
    close $peer;

    my ( $sock2, $peer2, $pending2 ) = $pair->();
    skip 'second full buffer would not stage', 1 if !$sock2;
    my ( $state2, $client2 ) = $stage->( $sock2, $pending2 );
    my $staged2 = $client2->{overflow}
      && length( $client2->{out} )
         <= Developer::Dashboard::WebSocket::MAX_OUT_BUFFER()
      && length( $client2->{out} )
         > Developer::Dashboard::WebSocket::MAX_OUT_BUFFER() / 2;
    my $retained2 = length $client2->{out};
    $clock = $real->();
    $client2->{last_received_at} = $clock;
    $slices->($state2);
    # The six second bound plus one serving slice of
    # allowance: a deadline longer than the bound stands
    # here with the transport still held.
    $clock += 6.25;
    $slices->($state2) for 1 .. 3;
    my $closed = 0;
    for ( 1 .. 400 ) {
        my $n = sysread( $peer2, my $chunk, 65536 );
        if ( defined $n && $n == 0 ) { $closed = 1; last }
        Time::HiRes::sleep(0.02) if !defined $n;
    }
    ok( $staged2 && $closed,
        'an overflowing peer that never reads loses the transport inside the liveness bound' )
      or diag 'staged ' . ( $staged2 ? 1 : 0 ) . ' retained ' . $retained2
        . ' closed ' . $closed;
    close $peer2;
}

{
    # The transport bounds (Hugo security scan, PR 566,
    # 19 Dec 2026, exact 5fcfe672e). The open cap counts the
    # open phase alone, a draining close keeps its whole
    # backlog for one liveness bound with no draining count
    # or retained-bytes ceiling, the handshake phase is
    # uncapped until its reap, _queue_frame appends a whole
    # frame before setting the overflow latch, a control
    # frame is judged only by the 4 MiB frame cap and a ping
    # is echoed whole, and the refusal roads echo a hostile
    # identity or token unbounded (control characters escape
    # sixfold in JSON). Repeated cycles therefore pin
    # transports, file descriptors and memory past every
    # number the product names. The pins below take their
    # invariants from the standing constants alone -
    # MAX_CLIENTS, MAX_OUT_BUFFER, MAX_HANDSHAKE_BYTES,
    # MAX_FRAME_PAYLOAD and the RFC 6455 control-frame
    # bound of 125 bytes - and pin no mechanism: a total
    # transport cap and a per-phase cap both pass the phase
    # cells (the draining cell arrives by the real accept
    # and handshake road, so a cap enforced at either gate
    # or at the draining transition is met where it stands,
    # and dropping the oldest or refusing the new both
    # pass), and a refusal may be bounded and named or the
    # connection may be ended, never echoed unbounded and
    # never silently swallowed while it stands open.
    require IO::Socket::INET;
    require IO::Select;
    require Socket;
    {
        package Local549Auth;
        sub ip_is_loopback     { 1 }
        sub host_is_local_alias { 1 }
        package Local549Collectors;
        sub read_job { undef }
    }
    my $MAX_CLIENTS = Developer::Dashboard::WebSocket::MAX_CLIENTS();
    my $MAX_OUT     = Developer::Dashboard::WebSocket::MAX_OUT_BUFFER();
    my $MAX_HEAD    = Developer::Dashboard::WebSocket::MAX_HANDSHAKE_BYTES();
    my $MAX_FRAME   = Developer::Dashboard::WebSocket::MAX_FRAME_PAYLOAD();
    my $auth        = bless {}, 'Local549Auth';
    my $collectors  = bless {}, 'Local549Collectors';
    my $record = sub {
        my ( $sock, $phase, %over ) = @_;
        return { fd => fileno $sock, sock => $sock, phase => $phase,
            in => '', out => '', subs => {}, ended_subs => {},
            frag_opcode => undef, frag_data => '', liveness_seq => 0,
            last_received_at => Time::HiRes::time(),
            last_sent_at => time(), accepted_at => time(),
            peer => '127.0.0.1', peer_is_loopback => 1,
            cookie => undef, %over };
    };
    my $devnull = sub {
        open my $handle, '>', File::Spec->devnull or die $!;
        binmode $handle;
        return $handle;
    };
    my $count = sub {
        my ( $state, $phase ) = @_;
        return scalar grep { ( $_->{phase} // '' ) eq $phase }
          values %{ $state->{clients} };
    };
    # One masked client frame, any length form, built by
    # string xor so a half-megabyte hostile frame stages at
    # once.
    my $masked = sub {
        my ( $fin, $opcode, $payload ) = @_;
        my $mask = "\x11\x22\x33\x44";
        my $len  = length $payload;
        my $head = chr( ( $fin ? 0x80 : 0 ) | $opcode );
        if    ( $len < 126 )    { $head .= chr( 0x80 | $len ) }
        elsif ( $len < 65_536 ) { $head .= chr( 0x80 | 126 ) . pack( 'n', $len ) }
        else { $head .= chr( 0x80 | 127 ) . pack( 'NN', 0, $len ) }
        my $pad = substr( $mask x int( ( $len + 3 ) / 4 ), 0, $len );
        return $head . $mask . ( $payload ^ $pad );
    };
    my $pending = sub {
        my $listen = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0,
            Listen => 5, ReuseAddr => 1 ) or return;
        $listen->blocking(0);
        my $peer = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $listen->sockport ) or return;
        binmode $peer;
        $peer->blocking(0);
        setsockopt( $peer, Socket::SOL_SOCKET(), Socket::SO_RCVBUF(), 4096 );
        my $readable = IO::Select->new($listen)->can_read(5) ? 1 : 0;
        return ( $listen, $peer, $readable );
    };
    my $fill = sub {
        my ($sock) = @_;
        setsockopt( $sock, Socket::SOL_SOCKET(), Socket::SO_SNDBUF(), 4096 );
        # A large write can block while the platform still has
        # room for a short close or refusal frame. Fill in smaller
        # steps until even one byte is refused, or reject this pair
        # as an unproven backpressure fixture.
        my $filled = 0;
        for my $size ( 8192, 4096, 2048, 1024, 512, 256, 128, 64, 32, 16, 8, 4, 2, 1 ) {
            my $attempts = $size == 1 ? 16_384 : 400;
            for ( 1 .. $attempts ) {
                my $written = syswrite( $sock, 'K' x $size );
                if ( defined $written && $written > 0 ) {
                    $filled += $written;
                    next;
                }
                return 0 if defined $written;
                my $errno = $! + 0;
                return 0
                  if $errno != Errno::EAGAIN() && $errno != Errno::EWOULDBLOCK();
                return ( 1, $filled ) if $size == 1;
                last;
            }
        }
        return 0;
    };
    my $full_pair = sub {
        my ( $listen, $peer, $readable ) = $pending->();
        return if !$listen || !$readable;
        my $sock = $listen->accept or return;
        close $listen;
        binmode $sock;
        $sock->blocking(0);
        return ( $sock, $peer );
    };
    my $consume_full = sub {
        my ( $state, $client, $collectors ) = @_;
        my $full;
        my $flush_ran = 0;
        my $flush = \&Developer::Dashboard::WebSocket::_flush_client;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::WebSocket::_flush_client = sub {
                my ( $flush_state, $flush_client ) = @_;
                if ( $flush_client == $client ) {
                    $flush_ran = 1;
                    my ( $blocked, $filled ) = $fill->( $flush_client->{sock} );
                    $full = $blocked;
                    $client->{fixture_filler_bytes} = $filled;
                }
                return $flush->(@_);
            };
            Developer::Dashboard::WebSocket::_consume_frames(
                {}, $state, $client, $collectors, undef, undef );
        }
        return ( $full, $flush_ran );
    };
    my $observed_output = sub {
        my ( $peer, $filler_bytes, $client ) = @_;
        my $wire = '';
        my $quiet = 0;
        my $deadline = Time::HiRes::time() + 1;
        my $hard_deadline = $deadline + 9;
        my $select = IO::Select->new($peer);
        while ( Time::HiRes::time() < $deadline
            || ( ( $filler_bytes // 0 ) > length($wire)
                && Time::HiRes::time() < $hard_deadline ) ) {
            if ( $select->can_read(0.025) ) {
                my $chunk = '';
                my $read = sysread( $peer, $chunk, 65536 );
                last if !defined $read || !$read;
                $wire .= $chunk;
                $quiet = 0;
                next;
            }
            if ( length($wire) >= ( $filler_bytes // 0 ) ) {
                $quiet += 0.025;
                last if $quiet >= 0.1;
            }
        }
        if ( length($wire) >= ( $filler_bytes // 0 ) ) {
            substr( $wire, 0, $filler_bytes, '' );
        }
        return $wire . ( $client->{out} // '' );
    };
    # _judge_full($full, $flush_ran, $reason, $check)
    # Runs one backpressure assertion, or skips only that assertion
    # when this platform cannot prove the socket-full premise.
    # Input: socket-fill premise, flush observation, skip reason,
    # and assertion callback.
    # Output: nothing.
    my $judge_full = sub {
        my ( $full, $flush_ran, $reason, $check ) = @_;
        SKIP: {
            skip $reason, 1 if defined $full && !$full;
            ok( defined $full && $flush_ran,
                'backpressure path reached output flush after proving the socket full' ) or last;
            $check->();
        }
        return;
    };

    {
        # Retained bytes at queue time. The latch is the only
        # signal _queue_frame can give (it holds no state to
        # drop a client from), so a frame refused without it
        # would be a silent discard and the stream would go
        # on with a hole in it; the frames already queued
        # stay, because the kernel may end mid-frame and the
        # loud close behind them must still parse.
        my $client = $record->( $devnull->(), 'open' );
        my $huge   = 'X' x $MAX_FRAME;
        ok( length($huge) == $MAX_FRAME && $MAX_FRAME > $MAX_OUT
              && !length( $client->{out} ) && !$client->{overflow},
            'retained premise: one whole frame-cap payload, an empty open queue, no latch' );
        Developer::Dashboard::WebSocket::_queue_frame( $client, 1, $huge );
        my $retained = length $client->{out};
        Developer::Dashboard::WebSocket::_queue_text( $client, 'AFTER-HUGE549' );
        ok( $client->{overflow} && $retained <= $MAX_OUT
              && length( $client->{out} ) == $retained,
            'one oversized frame latches the overflow and retains no more than MAX_OUT_BUFFER, never a silent discard' )
          or diag 'retained ' . $retained . ' cap ' . $MAX_OUT
            . ' overflow ' . ( $client->{overflow} // 0 );
        close $client->{sock};

        my $near = $record->( $devnull->(), 'open' );
        # Ten bytes of frame head at this length form, so the
        # queue stands exactly a thousand bytes under the cap:
        # a ceiling quietly tightened far under MAX_OUT_BUFFER
        # reds here, not on a live page.
        Developer::Dashboard::WebSocket::_queue_frame(
            $near, 1, 'N' x ( $MAX_OUT - 1010 ) );
        my $before = $near->{out};
        ok( length($before) == $MAX_OUT - 1000 && !$near->{overflow},
            'retained premise: a queue a thousand bytes under MAX_OUT_BUFFER stands unlatched' )
          or diag 'queued ' . length($before)
            . ' overflow ' . ( $near->{overflow} // 0 );
        Developer::Dashboard::WebSocket::_queue_text( $near, 'C' x 16000 );
        my $crossed = length $near->{out};
        Developer::Dashboard::WebSocket::_queue_text( $near, 'AFTER-CROSS549' );
        ok( $near->{overflow} && $crossed <= $MAX_OUT
              && substr( $near->{out}, 0, length $before ) eq $before
              && length( $near->{out} ) == $crossed,
            'the crossing frame sets the latch, the retained queue stays inside MAX_OUT_BUFFER and the frames before it are kept whole' )
          or diag 'retained ' . $crossed . ' cap ' . $MAX_OUT
            . ' overflow ' . ( $near->{overflow} // 0 );
        close $near->{sock};
    }

    {
        # RFC 6455 control frames: 125 bytes at most, never
        # fragmented. A lawful ping is answered with its own
        # payload; anything past the bound or in fragments is
        # a protocol error that ends the open connection
        # (dropped whole or closed loudly, as the other
        # frame-layer errors are), and its payload is never
        # echoed back as a pong. An oversized close is not
        # pinned: the close road drops the client today
        # whatever it carries, so it discriminates nothing.
        my $drive = sub {
            my ( $fin, $opcode, $payload ) = @_;
            my $client = $record->( $devnull->(), 'open' );
            $client->{in} = $masked->( $fin, $opcode, $payload );
            my $state = { clients => { $client->{fd} => $client },
                producers => {}, cfg => { liveness_seconds => 6 } };
            my $staged = length $client->{in};
            Developer::Dashboard::WebSocket::_consume_frames(
                {}, $state, $client, $collectors, undef, undef );
            return ( $state, $client, $staged );
        };
        my $lawful = 'PING549-' . ( 'p' x 117 );
        my ( $s0, $c0, $staged0 ) = $drive->( 1, 9, $lawful );
        ok( length($lawful) == 125 && $staged0 > 125
              && $s0->{clients}{ $c0->{fd} } && $c0->{phase} eq 'open'
              && $c0->{out} eq Developer::Dashboard::WebSocket::_frame_bytes( 10, $lawful ),
            'control control: a 125 byte ping is answered with a pong carrying the same payload' )
          or diag 'out ' . length( $c0->{out} ) . ' phase ' . $c0->{phase};
        close $c0->{sock};
        for my $case (
            [ 'a 126 byte ping, one past the RFC bound', 1, 9, 'PING549-' . ( 'q' x 118 ) ],
            [ 'a 4096 byte ping',                        1, 9, 'PING549-' . ( 'r' x 4088 ) ],
            [ 'a fragmented ping',                       0, 9, 'PING549-fragment' ],
            [ 'a 4096 byte pong',                        1, 10, 'PONG549-' . ( 's' x 4088 ) ] )
        {
            my ( $label, $fin, $opcode, $payload ) = @$case;
            my ( $state, $client, $staged ) = $drive->( $fin, $opcode, $payload );
            my $standing = $state->{clients}{ $client->{fd} } ? 1 : 0;
            ok( $staged > length($payload)
                  && ( !$standing || $client->{phase} ne 'open' )
                  && index( $client->{out}, $payload ) < 0
                  && length( $client->{out} ) <= $MAX_HEAD,
                "protocol error: $label ends the open connection and is never echoed" )
              or diag 'staged ' . $staged . ' payload ' . length($payload)
                . ' standing ' . $standing . ' phase ' . $client->{phase}
                . ' out ' . length( $client->{out} );
            close $client->{sock};
        }
    }

    SKIP: {
        # Hostile refusal identities. Every road is driven
        # through the frame boundary with the kernel buffer
        # filled immediately before the output flush, so a
        # flush can never drain the evidence away and a bound
        # at any layer - frame, router, refusal
        # or queue - is met where it stands. The whole answer
        # to one hostile frame, queued from an empty queue,
        # fits MAX_HANDSHAKE_BYTES, the bound the server
        # already sets on a whole request head; it is either
        # a named refusal or the end of the open connection.
        # Five hundred thousand control characters escape
        # sixfold in JSON, so an unbounded echo is megabytes,
        # and the bare token road echoes them raw at half a
        # megabyte, inside MAX_OUT_BUFFER - a retained-bytes
        # ceiling alone cannot pass this block.
        my $controls = "\x01" x 500_000;
        my @cases = (
            [ 'malformed ws:collectors identity', 'ws:collectors' . $controls ],
            [ 'unknown collector identity',       'ws:collector:' . $controls ],
            [ 'unsubscribe of an unheld target',  'unsubscribe ws:collector:' . $controls ],
            [ 'send to an unheld token',          'send ' . $controls ],
            [ 'bare protocol token',              $controls ],
        );
        my @pairs = map { [ $full_pair->() ] } 1 .. 6;
        skip 'platform will not stage six backpressure peers', 7
          if grep { !$_->[0] } @pairs;
        ok( ( !grep { length( $_->[1] ) < 500_000 } @cases )
              && $MAX_HEAD < 500_000 && $MAX_HEAD < $MAX_OUT,
            'refusal premise: five half-megabyte control-character frames, every kernel full, the bound far under the echo' );
        for my $i ( 0 .. $#cases ) {
            my ( $label, $message ) = @{ $cases[$i] };
            my ( $sock, $peer ) = @{ $pairs[$i] };
            my $client = $record->( $sock, 'open' );
            $client->{in} = $masked->( 1, 1, $message );
            my $state = { clients => { $client->{fd} => $client },
                producers => {}, cfg => { liveness_seconds => 6 } };
            my ( $full, $flush_ran ) = $consume_full->( $state, $client, $collectors );
            $judge_full->( $full, $flush_ran,
                'platform no longer blocks a one-byte write when the hostile frame is judged',
                sub {
                    my $response = $observed_output->( $peer,
                        $client->{fixture_filler_bytes}, $client );
                    my $standing = $state->{clients}{ $client->{fd} } ? 1 : 0;
                    my $named = $response =~ /refused|Protocol error/ ? 1 : 0;
                    ok( length($response) <= $MAX_HEAD
                          && ( $named || !$standing || $client->{phase} ne 'open' ),
                        "hostile refusal bounded: $label draws a named refusal inside MAX_HANDSHAKE_BYTES or the end of the connection" )
                      or diag 'message ' . length($message)
                        . ' response ' . length($response)
                        . ' bound ' . $MAX_HEAD . ' named ' . $named
                        . ' standing ' . $standing . ' phase ' . $client->{phase};
                } );
            close $peer;
            close $sock;
        }
        my ( $sock, $peer ) = @{ $pairs[5] };
        SKIP: {
            my $client = $record->( $sock, 'open' );
            $client->{in} = $masked->( 1, 1, 'unsubscribe ws:collector:fix549.short' );
            my $state = { clients => { $client->{fd} => $client },
                producers => {}, cfg => { liveness_seconds => 6 } };
            my $filled = $fill->($sock);
            skip 'platform no longer blocks a one-byte write when the refusal control is judged', 1
              if !$filled;
            my $flush = \&Developer::Dashboard::WebSocket::_flush_client;
            {
                no warnings 'redefine';
                local *Developer::Dashboard::WebSocket::_flush_client = sub {
                    my ( $flush_state, $flush_client ) = @_;
                    return 0 if $flush_client == $client;
                    return $flush->(@_);
                };
                Developer::Dashboard::WebSocket::_consume_frames(
                    {}, $state, $client, $collectors, undef, undef );
            }
            my $rest = $client->{out} // '';
            my $payload = '';
            if ( length($rest) >= 2 ) {
                my $len  = unpack( 'C', substr( $rest, 1, 1 ) ) & 0x7F;
                my $head = 2;
                if ( $len == 126 ) { $len = unpack( 'n', substr( $rest, 2, 2 ) ); $head = 4 }
                $payload = substr( $rest, $head, $len );
            }
            my $env = eval { $JSON->decode($payload) };
            ok( $state->{clients}{ $client->{fd} } && $client->{phase} eq 'open'
                  && $env && ( $env->{identity} // '' ) eq 'ws:collector:fix549.short'
                  && index( $env->{payload} // '', 'ws:collector:fix549.short' ) >= 0,
                'refusal control: a short unheld identity is still refused by its exact name and the connection stands' )
              or diag 'out ' . length( $client->{out} ) . ' phase ' . $client->{phase}
                . ' payload ' . $payload;
        }
        close $peer;
        close $sock;
    }

    SKIP: {
        # Close frames must survive a peer that cannot currently
        # accept output. Invalid text is answered with 1007, and a
        # client close is echoed with its original payload; neither
        # close may be lost by one partial flush followed by a drop.
        my @close_pairs = map { [ $full_pair->() ] } 1 .. 6;
        skip 'platform will not stage six backpressure peers', 6
          if grep { !$_->[0] } @close_pairs;

        my ( $bad_sock, $bad_peer ) = @{ $close_pairs[0] };
        my $bad_client = $record->( $bad_sock, 'open' );
        $bad_client->{in} = $masked->( 1, 1, "ws:collector:\xFF" );
        my $bad_state = { clients => { $bad_client->{fd} => $bad_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $bad_full, $bad_flush_ran ) = $consume_full->( $bad_state, $bad_client, $collectors );
        $judge_full->( $bad_full, $bad_flush_ran,
            'platform no longer blocks a one-byte write when invalid text is judged',
            sub {
                my $bad_output = $observed_output->( $bad_peer,
                    $bad_client->{fixture_filler_bytes}, $bad_client );
                my $bad_close = Developer::Dashboard::WebSocket::_frame_bytes( 8, pack( 'n', 1007 ) );
                my $bad_closed = !$bad_state->{clients}{ $bad_client->{fd} };
                my $bad_draining = $bad_state->{clients}{ $bad_client->{fd} }
                  && $bad_client->{phase} eq 'draining';
                ok( ( $bad_closed || $bad_draining ) && $bad_output eq $bad_close,
                    'invalid UTF-8 retains its 1007 close while the peer applies backpressure' )
                  or diag 'standing ' . ( $bad_state->{clients}{ $bad_client->{fd} } ? 1 : 0 )
                    . ' phase ' . $bad_client->{phase}
                    . ' close queued ' . ( index( $bad_client->{out}, $bad_close ) >= 0 ? 1 : 0 )
                    . ' close received ' . ( $bad_output eq $bad_close ? 1 : 0 );
            } );
        close $bad_peer;
        close $bad_sock;

        my ( $echo_sock, $echo_peer ) = @{ $close_pairs[1] };
        my $echo_client = $record->( $echo_sock, 'open' );
        my $close_payload = pack( 'n', 1000 ) . 'client says bye';
        $echo_client->{in} = $masked->( 1, 8, $close_payload );
        my $echo_state = { clients => { $echo_client->{fd} => $echo_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $echo_full, $echo_flush_ran ) = $consume_full->( $echo_state, $echo_client, $collectors );
        $judge_full->( $echo_full, $echo_flush_ran,
            'platform no longer blocks a one-byte write when a close is judged',
            sub {
                my $echo_output = $observed_output->( $echo_peer,
                    $echo_client->{fixture_filler_bytes}, $echo_client );
                my $echo_frame = Developer::Dashboard::WebSocket::_frame_bytes( 8, $close_payload );
                ok( $echo_state->{clients}{ $echo_client->{fd} }
                      && $echo_client->{phase} eq 'draining'
                      && $echo_output eq $echo_frame,
                    'a close received under backpressure is echoed byte-for-byte and drained' )
                  or diag 'standing ' . ( $echo_state->{clients}{ $echo_client->{fd} } ? 1 : 0 )
                    . ' phase ' . $echo_client->{phase}
                    . ' echo queued ' . ( index( $echo_client->{out}, $echo_frame ) >= 0 ? 1 : 0 );
            } );
        close $echo_peer;
        close $echo_sock;

        my ( $short_sock, $short_peer ) = @{ $close_pairs[2] };
        my $short_client = $record->( $short_sock, 'open' );
        $short_client->{in} = $masked->( 1, 8, "\x03" );
        my $short_state = { clients => { $short_client->{fd} => $short_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $short_full, $short_flush_ran ) = $consume_full->( $short_state, $short_client, $collectors );
        $judge_full->( $short_full, $short_flush_ran,
            'platform no longer blocks a one-byte write when a malformed close is judged',
            sub {
                my $short_output = $observed_output->( $short_peer,
                    $short_client->{fixture_filler_bytes}, $short_client );
                my $protocol_error = Developer::Dashboard::WebSocket::_frame_bytes( 8, pack( 'n', 1002 ) );
                my $short_standing = $short_state->{clients}{ $short_client->{fd} } ? 1 : 0;
                ok( $short_output eq $protocol_error
                      && ( !$short_standing || $short_client->{phase} eq 'draining' )
                      && ( $short_standing || !length( $short_client->{out} // '' ) ),
                    'a one-byte close payload is rejected with bounded 1002, not echoed as a malformed close' )
                  or diag 'standing ' . $short_standing
                    . ' phase ' . $short_client->{phase}
                    . ' protocol error queued ' . ( index( $short_client->{out}, $protocol_error ) >= 0 ? 1 : 0 )
                    . ' output bytes ' . length($short_output)
                    . ' output hex ' . unpack( 'H*', $short_output );
            } );
        close $short_peer;
        close $short_sock;

        my ( $status_sock, $status_peer ) = @{ $close_pairs[3] };
        my $status_client = $record->( $status_sock, 'open' );
        $status_client->{in} = $masked->( 1, 8, pack( 'n', 1005 ) );
        my $status_state = { clients => { $status_client->{fd} => $status_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $status_full, $status_flush_ran ) = $consume_full->( $status_state, $status_client, $collectors );
        $judge_full->( $status_full, $status_flush_ran,
            'platform no longer blocks a one-byte write when a reserved close is judged',
            sub {
                my $status_output = $observed_output->( $status_peer,
                    $status_client->{fixture_filler_bytes}, $status_client );
                my $status_error = Developer::Dashboard::WebSocket::_frame_bytes(
                    8, pack( 'n', 1002 ) );
                ok( $status_client->{phase} eq 'draining'
                      && $status_output eq $status_error,
                    'a reserved close status is rejected with bounded 1002' );
            } );
        close $status_peer;
        close $status_sock;

        my ( $reason_sock, $reason_peer ) = @{ $close_pairs[4] };
        my $reason_client = $record->( $reason_sock, 'open' );
        $reason_client->{in} = $masked->( 1, 8, pack( 'n', 1000 ) . "\xFF" );
        my $reason_state = { clients => { $reason_client->{fd} => $reason_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $reason_full, $reason_flush_ran ) = $consume_full->( $reason_state, $reason_client, $collectors );
        $judge_full->( $reason_full, $reason_flush_ran,
            'platform no longer blocks a one-byte write when an invalid reason is judged',
            sub {
                my $reason_output = $observed_output->( $reason_peer,
                    $reason_client->{fixture_filler_bytes}, $reason_client );
                my $invalid_reason = Developer::Dashboard::WebSocket::_frame_bytes( 8, pack( 'n', 1007 ) );
                ok( $reason_client->{phase} eq 'draining'
                      && $reason_output eq $invalid_reason,
                    'an invalid UTF-8 close reason is rejected with bounded 1007' );
            } );
        close $reason_peer;
        close $reason_sock;

        my ( $overflow_sock, $overflow_peer ) = @{ $close_pairs[5] };
        my $overflow_client = $record->( $overflow_sock, 'open', overflow => 1 );
        $overflow_client->{in} = $masked->( 1, 8, pack( 'n', 1000 ) . 'normal close' );
        my $overflow_state = { clients => { $overflow_client->{fd} => $overflow_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $overflow_full, $overflow_flush_ran ) = $consume_full->( $overflow_state, $overflow_client, $collectors );
        $judge_full->( $overflow_full, $overflow_flush_ran,
            'platform no longer blocks a one-byte write when overflow close is judged',
            sub {
                my $overflow_output = $observed_output->( $overflow_peer,
                    $overflow_client->{fixture_filler_bytes}, $overflow_client );
                my $overflow_close = Developer::Dashboard::WebSocket::_frame_bytes(
                    8, pack( 'n', 4002 ) . 'd2-overflow' );
                ok( $overflow_client->{phase} eq 'draining'
                      && $overflow_output eq $overflow_close,
                    'an already-latched output loss keeps its 4002 classification when a close arrives' );
            } );
        close $overflow_peer;
        close $overflow_sock;
    }

    SKIP: {
        my ( $mixed_sock, $mixed_peer ) = $full_pair->();
        skip 'platform will not stage the mixed overflow and invalid-text peer', 2
          if !$mixed_sock;
        my $mixed_client = $record->( $mixed_sock, 'open' );
        my $near_cap_payload = 'Q' x ( $MAX_OUT - 74 );
        Developer::Dashboard::WebSocket::_queue_frame(
            $mixed_client, 1, $near_cap_payload );
        ok( !$mixed_client->{overflow}
              && length( $mixed_client->{out} ) == $MAX_OUT - 64,
            'collision premise: a standing whole-frame queue remains just below MAX_OUT_BUFFER' );
        my $ping_payload = 'P' x 125;
        $mixed_client->{in} = $masked->( 1, 9, $ping_payload )
          . $masked->( 1, 1, "ws:collector:\xFF" );
        my $mixed_state = { clients => { $mixed_client->{fd} => $mixed_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        my ( $mixed_full, $mixed_flush_ran ) = $consume_full->(
            $mixed_state, $mixed_client, $collectors );
        $judge_full->( $mixed_full, $mixed_flush_ran,
            'platform no longer blocks a one-byte write when overflow and invalid text share a read',
            sub {
                my $mixed_output = $observed_output->( $mixed_peer,
                    $mixed_client->{fixture_filler_bytes}, $mixed_client );
                my $overflow_close = Developer::Dashboard::WebSocket::_frame_bytes(
                    8, pack( 'n', 4002 ) . 'd2-overflow' );
                ok( !$mixed_client->{overflow}
                      && $mixed_client->{phase} eq 'draining'
                      && $mixed_client->{drain_loud}
                      && substr( $mixed_output, -length($overflow_close) ) eq $overflow_close,
                    'overflow latched by pong precedes invalid text in the same read and closes with 4002' )
                  or diag 'phase ' . $mixed_client->{phase}
                    . ' output tail ' . unpack( 'H*', substr( $mixed_output, -16 ) );
            } );
        close $mixed_peer;
        close $mixed_sock;
    }

    {
        my $fragment_client = $record->( $devnull->(), 'open',
            in => 'raw-fragment-buffer', frag_opcode => 1,
            frag_data => 'F' x Developer::Dashboard::WebSocket::MAX_FRAME_PAYLOAD() );
        my $fragment_state = { clients => { $fragment_client->{fd} => $fragment_client },
            producers => {}, cfg => { liveness_seconds => 6 } };
        Developer::Dashboard::WebSocket::_begin_draining_close(
            $fragment_state, $fragment_client, 1000, '', 6, 1 );
        is( length( $fragment_client->{frag_data} // '' ), 0,
            'entering bounded close drain releases incomplete fragmented input payload' );
        ok( !defined $fragment_client->{frag_opcode},
            'entering bounded close drain clears incomplete fragment opcode state' );
        close $fragment_client->{sock};
    }

    {
        my $cap = Developer::Dashboard::WebSocket::MAX_CLIENTS();
        my $state = { clients => {}, producers => {}, cfg => { liveness_seconds => 6 } };
        my @loud;
        for my $i ( 1 .. $cap ) {
            my $client = $record->( $devnull->(), 'draining', out => 'D',
                drain_deadline => 100 + $i, drain_loud => 1 );
            $state->{clients}{ $client->{fd} } = $client;
            push @loud, $client;
        }
        my $normal = $record->( $devnull->(), 'open' );
        $state->{clients}{ $normal->{fd} } = $normal;
        Developer::Dashboard::WebSocket::_begin_draining_close(
            $state, $normal, 1000, '', 6, 1 );
        ok( !$state->{clients}{ $normal->{fd} }
              && $state->{clients}{ $loud[0]{fd} }
              && ( scalar grep { ( $_->{phase} // '' ) eq 'draining' } values %{ $state->{clients} } ) == $cap,
            'an ordinary peer close cannot displace a pending server eviction close at the drain cap' );
        close $_->{sock} for values %{ $state->{clients} };
    }

    {
        my $cap = Developer::Dashboard::WebSocket::MAX_CLIENTS();
        my $state = { clients => {}, producers => {}, cfg => { liveness_seconds => 6 } };
        my @loud;
        for my $i ( 1 .. $cap - 1 ) {
            my $client = $record->( $devnull->(), 'draining', out => 'D',
                drain_deadline => 100 + $i, drain_loud => 1 );
            $state->{clients}{ $client->{fd} } = $client;
            push @loud, $client;
        }
        my $older_loud = $loud[0];
        my $ordinary = $record->( $devnull->(), 'draining', out => 'D',
            drain_deadline => 1000, drain_loud => 0 );
        $state->{clients}{ $ordinary->{fd} } = $ordinary;
        my $normal = $record->( $devnull->(), 'open' );
        $state->{clients}{ $normal->{fd} } = $normal;
        Developer::Dashboard::WebSocket::_begin_draining_close(
            $state, $normal, 1000, '', 6, 1 );
        ok( $state->{clients}{ $older_loud->{fd} }
              && !$state->{clients}{ $ordinary->{fd} }
              && $state->{clients}{ $normal->{fd} }
              && ( scalar grep { ( $_->{phase} // '' ) eq 'draining' } values %{ $state->{clients} } ) == $cap,
            'a mixed drain cap evicts an ordinary drain before the oldest priority drain' );
        close $_->{sock} for values %{ $state->{clients} };
    }

    {
        my $cap = Developer::Dashboard::WebSocket::MAX_CLIENTS();
        my $state = { clients => {}, producers => {}, cfg => { liveness_seconds => 6 } };
        my @loud;
        for my $i ( 1 .. $cap ) {
            my $client = $record->( $devnull->(), 'draining', out => 'D',
                drain_deadline => 100 + $i, drain_loud => 1 );
            $state->{clients}{ $client->{fd} } = $client;
            push @loud, $client;
        }
        my $peer = $record->( $devnull->(), 'open' );
        $peer->{in} = $masked->( 1, 8, pack( 'n', 4001 ) . 'd2-liveness' );
        $state->{clients}{ $peer->{fd} } = $peer;
        Developer::Dashboard::WebSocket::_consume_frames(
            {}, $state, $peer, $collectors, undef, undef );
        ok( !$state->{clients}{ $peer->{fd} }
              && $state->{clients}{ $loud[0]{fd} }
              && ( scalar grep { ( $_->{phase} // '' ) eq 'draining' } values %{ $state->{clients} } ) == $cap,
            'a peer-supplied 4001 close cannot claim priority or displace a server close' );
        close $_->{sock} for values %{ $state->{clients} };
    }

    SKIP: {
        # The handshake phase. A socket that never speaks is
        # held until the handshake reap, so an uncapped accept
        # is an uncapped file-descriptor table whatever the
        # open cap says. Refusing the new connection and
        # dropping the oldest stalled one both pass.
        my ( $l0, $p0, $r0 ) = $pending->();
        my ( $listen, $peer, $readable ) = $pending->();
        skip 'platform will not stage a pending connection', 3
          if !$l0 || !$r0 || !$listen || !$readable;
        my $empty = { clients => {}, producers => {}, listener => $l0,
            auth => $auth, sans => [], cfg => { liveness_seconds => 6 } };
        Developer::Dashboard::WebSocket::_accept_clients( {}, $empty );
        ok( $count->( $empty, 'handshake' ) == 1,
            'handshake control: under the cap a pending connection is accepted' )
          or diag 'handshake ' . $count->( $empty, 'handshake' );
        close $_->{sock} for values %{ $empty->{clients} };
        close $l0;
        close $p0;
        my $state = { clients => {}, producers => {}, listener => $listen,
            auth => $auth, sans => [], cfg => { liveness_seconds => 6 } };
        for my $i ( 1 .. $MAX_CLIENTS ) {
            my $client = $record->( $devnull->(), 'handshake',
                accepted_at => Developer::Dashboard::WebSocket::_monotonic_now() - $i );
            $state->{clients}{ $client->{fd} } = $client;
        }
        ok( $count->( $state, 'handshake' ) == $MAX_CLIENTS && $readable,
            'handshake premise: MAX_CLIENTS stalled handshakes standing, one real connection pending' );
        Developer::Dashboard::WebSocket::_accept_clients( {}, $state );
        ok( $count->( $state, 'handshake' ) <= $MAX_CLIENTS,
            'one connection past a full handshake table takes the phase no further than MAX_CLIENTS' )
          or diag 'handshake ' . $count->( $state, 'handshake' )
            . ' cap ' . $MAX_CLIENTS;
        close $_->{sock} for values %{ $state->{clients} };
        close $listen;
        close $peer;
    }

    SKIP: {
        # The draining phase, arrived at honestly: a full
        # draining table with bytes pending on every transport
        # and every deadline far away, then one real connection
        # through accept and the upgrade, its kernel filled so
        # its eviction close cannot flush away and leave the
        # cell vacuous, and the liveness tick that evicts it.
        # A total cap refuses it at the door or at the upgrade,
        # a draining cap drops the oldest draining transport
        # or ends this one without a drain; every shape leaves
        # no open slot held and the phase inside MAX_CLIENTS.
        # The total across phases is deliberately not pinned
        # to MAX_CLIENTS: the slot-reclaim contract lets a
        # fresh page in while a close drains.
        my $clock = Developer::Dashboard::WebSocket::_monotonic_now();
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { $clock };
        my ( $listen, $peer, $readable ) = $pending->();
        skip 'platform will not stage a pending connection', 2
          if !$listen || !$readable;
        my $state = { clients => {}, producers => {}, listener => $listen,
            auth => $auth, sans => [], cfg => { liveness_seconds => 6 } };
        for my $i ( 1 .. $MAX_CLIENTS ) {
            my $client = $record->( $devnull->(), 'draining',
                out => 'D' x 4000, accepted_at => Developer::Dashboard::WebSocket::_monotonic_now() - $i,
                drain_deadline => $clock + 1000 + $i );
            $state->{clients}{ $client->{fd} } = $client;
        }
        ok( $count->( $state, 'draining' ) == $MAX_CLIENTS
              && !( grep { !length $_->{out} } values %{ $state->{clients} } )
              && $readable,
            'draining premise: MAX_CLIENTS transports draining with bytes pending, one real connection pending' );
        Developer::Dashboard::WebSocket::_accept_clients( {}, $state );
        my ($fresh) = grep { $_->{phase} eq 'handshake' }
          values %{ $state->{clients} };
        my $admitted = 0;
        if ($fresh) {
            $fresh->{in} = "GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n"
              . "Upgrade: websocket\r\nConnection: Upgrade\r\n"
              . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n";
            Developer::Dashboard::WebSocket::_answer_handshake( {}, $state, $fresh );
            $admitted = ( $state->{clients}{ $fresh->{fd} }
                  && $fresh->{phase} eq 'open' ) ? 1 : 0;
        }
        if ($admitted) {
            skip 'platform will not stage a full kernel buffer', 1
              if !$fill->( $fresh->{sock} );
            $fresh->{out} .= 'PENDING549' . ( 'P' x 4000 );
            $fresh->{last_received_at} = $clock - 6;
            Developer::Dashboard::WebSocket::_tick_liveness(
                { liveness_seconds => 6 }, $state );
        }
        ok( $count->( $state, 'draining' ) <= $MAX_CLIENTS
              && $count->( $state, 'open' ) == 0,
            'an eviction past a full draining table takes the phase no further than MAX_CLIENTS and holds no open slot' )
          or diag 'draining ' . $count->( $state, 'draining' )
            . ' open ' . $count->( $state, 'open' )
            . ' handshake ' . $count->( $state, 'handshake' )
            . ' admitted ' . $admitted . ' cap ' . $MAX_CLIENTS;
        close $_->{sock} for values %{ $state->{clients} };
        close $listen;
        close $peer;
    }

    SKIP: {
        # Handshake bulk accept (Faye pin attack, PR 566,
        # 19 Dec 2026). _accept_clients drains the listener
        # in a while loop, so a cap counted once before the
        # loop admits the whole backlog past it: MAX_CLIENTS
        # less one stalled, several real connections pending
        # in one call. The bound must hold inside the loop.
        # Exactly MAX_CLIENTS afterwards, not merely inside
        # it: one slot stood free and connections were
        # pending, so refusing the lot is not a cap either.
        # Stopping at the cap and dropping the oldest stalled
        # handshake per newcomer both land on that number.
        my $listen = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0,
            Listen => 32, ReuseAddr => 1 );
        skip 'platform will not stage a listener', 2 if !$listen;
        $listen->blocking(0);
        my @peers;
        for ( 1 .. 8 ) {
            my $peer = IO::Socket::INET->new(
                PeerAddr => '127.0.0.1', PeerPort => $listen->sockport );
            push @peers, $peer if $peer;
        }
        my $readable = IO::Select->new($listen)->can_read(5) ? 1 : 0;
        skip 'platform will not stage eight pending connections', 2
          if @peers != 8 || !$readable;
        binmode $_ for @peers;
        my $state = { clients => {}, producers => {}, listener => $listen,
            auth => $auth, sans => [], cfg => { liveness_seconds => 6 } };
        for my $i ( 1 .. $MAX_CLIENTS - 1 ) {
            my $client = $record->( $devnull->(), 'handshake',
                accepted_at => Developer::Dashboard::WebSocket::_monotonic_now() - $i );
            $state->{clients}{ $client->{fd} } = $client;
        }
        ok( $count->( $state, 'handshake' ) == $MAX_CLIENTS - 1
              && @peers == 8 && $readable,
            'bulk handshake premise: MAX_CLIENTS less one stalled, eight real connections pending in one backlog' );
        Developer::Dashboard::WebSocket::_accept_clients( {}, $state );
        ok( $count->( $state, 'handshake' ) == $MAX_CLIENTS,
            'one bulk accept past a near-full handshake table lands the phase exactly on MAX_CLIENTS, never past it' )
          or diag 'handshake ' . $count->( $state, 'handshake' )
            . ' cap ' . $MAX_CLIENTS . ' pending staged 8';
        close $_->{sock} for values %{ $state->{clients} };
        close $listen;
        close $_ for @peers;
    }

    SKIP: {
        # Draining by the overflow road (Faye pin attack).
        # _begin_draining_close has two callers: the liveness
        # eviction above and the overflow flush, close 4002.
        # A draining cap inside _tick_liveness alone leaves
        # Hugo's repeated-cycle road itself uncapped, every
        # overflowing client draining beside a full table.
        # Arrived at as the eviction cell is, by the real
        # accept and upgrade, so a total cap at either gate
        # passes too; the latch is set by _queue_frame itself
        # on one frame-cap payload, never written in by hand,
        # and the kernel is full so the drain cannot flush
        # away and leave the cell vacuous.
        my ( $listen, $peer, $readable ) = $pending->();
        skip 'platform will not stage a pending connection', 2
          if !$listen || !$readable;
        my $state = { clients => {}, producers => {}, listener => $listen,
            auth => $auth, sans => [], cfg => { liveness_seconds => 6 } };
        for my $i ( 1 .. $MAX_CLIENTS ) {
            my $client = $record->( $devnull->(), 'draining',
                out => 'D' x 4000, accepted_at => Developer::Dashboard::WebSocket::_monotonic_now() - $i,
                drain_deadline => Developer::Dashboard::WebSocket::_monotonic_now() + 1000 + $i );
            $state->{clients}{ $client->{fd} } = $client;
        }
        ok( $count->( $state, 'draining' ) == $MAX_CLIENTS
              && !( grep { !length $_->{out} } values %{ $state->{clients} } )
              && $readable,
            'overflow draining premise: MAX_CLIENTS transports draining with bytes pending, one real connection pending' );
        Developer::Dashboard::WebSocket::_accept_clients( {}, $state );
        my ($fresh) = grep { $_->{phase} eq 'handshake' }
          values %{ $state->{clients} };
        my $admitted = 0;
        if ($fresh) {
            $fresh->{in} = "GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n"
              . "Upgrade: websocket\r\nConnection: Upgrade\r\n"
              . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n";
            Developer::Dashboard::WebSocket::_answer_handshake( {}, $state, $fresh );
            $admitted = ( $state->{clients}{ $fresh->{fd} }
                  && $fresh->{phase} eq 'open' ) ? 1 : 0;
        }
        my $latched = 0;
        if ($admitted) {
            skip 'platform will not stage a full kernel buffer', 1
              if !$fill->( $fresh->{sock} );
            Developer::Dashboard::WebSocket::_queue_frame(
                $fresh, 1, 'X' x $MAX_FRAME );
            $latched = $fresh->{overflow} ? 1 : 0;
            Developer::Dashboard::WebSocket::_flush_client( $state, $fresh );
        }
        ok( $count->( $state, 'draining' ) <= $MAX_CLIENTS
              && $count->( $state, 'open' ) == 0
              && ( !$admitted || $latched ),
            'an overflow flush past a full draining table takes the phase no further than MAX_CLIENTS and holds no open slot' )
          or diag 'draining ' . $count->( $state, 'draining' )
            . ' open ' . $count->( $state, 'open' )
            . ' handshake ' . $count->( $state, 'handshake' )
            . ' admitted ' . $admitted . ' latched ' . $latched
            . ' cap ' . $MAX_CLIENTS;
        close $_->{sock} for values %{ $state->{clients} };
        close $listen;
        close $peer;
    }
}

{
    # The recent block's already-settled compare is on the
    # raw bytes, never the decoded lines (CodeRabbit,
    # PR 566). A settled log line x+0xFF and a latest
    # combined x+0xFE both decode to x+U+FFFD, but they
    # are different runs: comparing decoded suppressed the
    # newer one and a first subscriber never saw it. A
    # byte-identical latest run is the control - that one
    # really is the settled run, delivered once.
    my $recent = sub {
        my ($latest) = @_;
        my $log = File::Spec->catfile( $home, "recent549-$$.log" );
        my $combined = File::Spec->catfile( $home, "recent549-$$.combined" );
        open my $lfh, '>', $log or die $!;
        binmode $lfh;
        print {$lfh} "=== collector recent549\n[stdout]\nx\xFF\n";
        close $lfh;
        open my $cfh, '>', $combined or die $!;
        binmode $cfh;
        print {$cfh} $latest;
        close $cfh;
        return Developer::Dashboard::WebSocket::_recent_block(
            { log_file => $log, file => $combined } );
    };
    my $different = $recent->("x\xFE\n");
    ok( @{$different} == 2
          && !( grep { $_ ne "x\x{FFFD}" } @{$different} ),
        'recent block: runs differing only in invalid bytes are both delivered' )
      or diag 'lines: ' . scalar( @{$different} );
    my $identical = $recent->("x\xFF\n");
    ok( @{$identical} == 1 && $identical->[0] eq "x\x{FFFD}",
        'recent block: a byte-identical latest run is still delivered once' )
      or diag 'lines: ' . scalar( @{$identical} );
}

# Let the idle window reap the echo commands before stop:
# stopping with a command steward still standing left it
# holding the Windows leg after every cell had passed.
Time::HiRes::sleep(8);
$server->stop if $server && $started;

SKIP: {
    # A regular executable by its platform name, as t/1095
    # resolves it (CodeRabbit, PR 566): command_in_path
    # accepts a non-executable file, and a directory named
    # node is executable to -x and is no interpreter.
    my $node;
    {
        my $name = $^O eq 'MSWin32' ? 'node.exe' : 'node';
        for my $dir ( File::Spec->path ) {
            next if !defined $dir || $dir eq '';
            next if $dir eq '.' || File::Spec->canonpath($dir) eq '.';
            my $candidate = File::Spec->catfile( $dir, $name );
            if ( -f $candidate && -x $candidate ) { $node = $candidate; last }
        }
    }
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !$node;
    skip 'node is not available', 42 if !$node;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-549-driver.js' );
    # The node driver never ships (MANIFEST.SKIP and dist.ini
    # exclude it, as every JavaScript driver), but the Perl
    # cells in this file do: in a tarball the client half is
    # a named skip, never five reds on a missing driver.
    skip 'ws-549-driver.js is not in this tree (tarball shape)', 42
      if !-f $driver;
    my $lib = File::Spec->catfile( $Bin, '..', 'share', 'public', 'js', 'websocket.js' );
    # One checked launch for every mode (CodeRabbit, PR
    # 566): a driver that prints a report and then exits
    # nonzero is a failed driver, never a report.
    my $run_node = sub {
        my (@mode) = @_;
        my $out = '';
        if ( open my $nfh, '-|', $node, $driver, $lib, @mode ) {
            local $/;
            $out = <$nfh> // '';
            if ( !close $nfh ) {
                diag 'ws-549 driver ' . ( $mode[0] // 'main' )
                  . " exited badly: status $?";
                return {};
            }
        }
        return eval { JSON::PP->new->decode($out) } // {};
    };
    my $obs = $run_node->();
    ok( $obs->{staleClosed}, 'client half: a stale socket is closed, never permanent' );
    ok( ( $obs->{sockets} // 0 ) >= 2, 'client half: and the library reconnects' );
    ok( $obs->{replayed}, 'client half: subscriptions replay on the reconnect' );
    ok( ( grep { $_ eq 'stale' } @{ $obs->{states} // [] } )
          && ( grep { $_ eq 'reconnected' } @{ $obs->{states} // [] } ),
        'client half: states run stale then reconnected' );
    ok( ( $obs->{reconnectDelay} // 0 ) >= 0.7,
        'client half: reconnect waits its backoff, never a hot loop' );
    ok( ( $obs->{sharedSettled} // '' ) eq 'rejected:connection'
          && ( grep { /shared549/ } @{ $obs->{replaySent} // [] } ),
        'client half: one-shot cleanup keeps the ordinary shared interest live' )
      or diag 'shared: ' . ( $obs->{sharedSettled} // '?' )
        . ' replay: ' . join( ' | ', @{ $obs->{replaySent} // [] } );
    ok( ( $obs->{deferSettled} // '' ) eq 'rejected:cancelled'
          && ( grep { $_ eq 'before' } @{ $obs->{deferGot} // [] } )
          && ( grep { $_ eq 'after-refusal' } @{ $obs->{deferGot} // [] } )
          && !( $obs->{deferLeaves} // 1 ),
        'client half: a refused replacement leaves the page entry live and delivering' )
      or diag 'deferred: settled=' . ( $obs->{deferSettled} // '?' )
        . ' got=' . join( ',', @{ $obs->{deferGot} // [] } )
        . ' leaves=' . ( $obs->{deferLeaves} // '?' );
    ok( ( $obs->{endedFirst} // '' ) eq 'resolved:line1'
          && ( $obs->{endedSecond} // '' ) eq 'rejected:timeout'
          && ( $obs->{endedLeaves} // 0 ) >= 1,
        'client half: leaving an ended entry clears page interest, so a revived helper still leaves' )
      or diag 'ended: first=' . ( $obs->{endedFirst} // '?' )
        . ' second=' . ( $obs->{endedSecond} // '?' )
        . ' leaves=' . ( $obs->{endedLeaves} // '?' );
    # Bounded close watchdog (Ryan ruling, 18 Dec 2026, on
    # Lucas's discriminator: raw close answered in 2 ms,
    # reconnected in 1016 ms; the library transport's close
    # 28757 ms on Windows, output lost, cell 60 failing 7 of
    # 10). Reconnect was armed only in onclose, so a close
    # event that never lands stood for ever. Named bound:
    # five second watchdog, then the standing one second
    # reconnect; the allowances below are poll and loaded-leg
    # scheduling only. Windows leg decides the real shape.
    my $w = $obs->{watch} // {};
    my $sp = $w->{stalePremise} // {};
    ok( ( $sp->{closeCalls} // 0 ) >= 1 && ( $sp->{readyState} // 0 ) == 2
          && ( $sp->{sockets} // 0 ) == 2
          && ( $sp->{settled} // '' ) eq 'pending'
          && ( grep { $_ eq 'stale' } @{ $sp->{states} // [] } )
          && !( grep { $_ eq 'close' } @{ $sp->{states} // [] } ),
        'watchdog premise: stale really asked, transport in CLOSING firing nothing, call pending, no successor' )
      or diag 'watch: ' . JSON::PP->new->canonical->encode($w);
    ok( $w->{staleNoEarly} && $w->{staleSuccessor}
          && ( $w->{staleDelay} // 0 ) >= 5.5 && ( $w->{staleDelay} // 99 ) <= 8.5,
        'watchdog: five seconds discriminated - nothing at four, successor after watchdog plus standing timer' )
      or diag 'staleDelay=' . ( $w->{staleDelay} // '?' );
    ok( ( $w->{settled} // '' ) eq 'rejected:connection'
          && ( $w->{output} // '' ) =~ /watch-partial/
          && ( $w->{message} // '' ) =~ /connection closed/,
        'watchdog: output loss is named, never silent - connection rejection carrying the partial output' );
    ok( $w->{replayed} && $w->{lateQuiet},
        'watchdog: subscriptions replay, and the late close event publishes and arms nothing' );
    my $xp = $w->{externalPremise} // {};
    ok( ( $xp->{closeCalls} // 9 ) == 0 && ( $xp->{readyState} // 0 ) == 2
          && ( $xp->{sockets} // 0 ) == 3 && $w->{externalNoEarly}
          && $w->{externalSuccessor}
          && ( $w->{externalDelay} // 0 ) >= 5.5 && ( $w->{externalDelay} // 99 ) <= 9.5,
        'watchdog: a transport stuck in CLOSING on its own is completed too, five seconds discriminated' )
      or diag 'externalDelay=' . ( $w->{externalDelay} // '?' );
    ok( $w->{normalSuccessor} && ( $w->{normalDelay} // 99 ) <= 3.5,
        'watchdog: a normal close is unchanged, the standing timer alone' );
    my $ep = $w->{errorPremise} // {};
    ok( ( $ep->{closeCalls} // 0 ) >= 1 && ( $ep->{readyState} // 0 ) == 2
          && ( $ep->{sockets} // 0 ) == 5 && $w->{errorNoEarly}
          && $w->{errorSuccessor}
          && ( $w->{errorDelay} // 0 ) >= 5.5 && ( $w->{errorDelay} // 99 ) <= 8.5,
        'watchdog: onerror whose close never fires onclose reconnects too, five seconds discriminated' )
      or diag 'errorDelay=' . ( $w->{errorDelay} // '?' )
        . ' premise=' . JSON::PP->new->canonical->encode($ep);
    ok( ( $w->{errorSettled} // '' ) eq 'rejected:connection'
          && ( $w->{errorOutput} // '' ) =~ /err-partial/
          && $w->{errorReplayed} && $w->{errorLateQuiet},
        'watchdog: the error arm names its loss, replays, and its late close arms nothing' );
    ok( ( $w->{sockets} // 0 ) == 6 && ( $w->{normalDelay} // 0 ) >= 0.7,
        'watchdog: no busy loop - one successor per close, backoff kept' );
    # Explicit close (Iris re-attack): its own invocation, so
    # it stands independent of the arms above. A genuine
    # stale close arms the watchdog first, the page then
    # closes the library itself, and neither the armed
    # watchdog nor the late close event may open a successor
    # or publish a state. A control today - no watchdog
    # stands yet - and proven to bite: an unguarded five
    # second timer injected at the stale close opened a
    # second socket and published reconnecting under it.
    my $x = $run_node->('explicit-close')->{explicit} // {};
    my $xp2 = $x->{premise} // {};
    my $xa  = $xp2->{armed} // {};
    ok( ( $xa->{closeCalls} // 0 ) >= 1 && ( $xa->{readyState} // 0 ) == 2
          && ( $xa->{sockets} // 0 ) == 1
          && ( $xa->{settled} // '' ) eq 'pending'
          && ( grep { $_ eq 'stale' } @{ $xa->{states} // [] } )
          && ( $xp2->{settled} // '' ) eq 'rejected:connection'
          && ( $x->{output} // '' ) =~ /explicit-partial/
          && ( $x->{afterWatchdog}{sockets} // 0 ) == 1
          && ( $x->{sockets} // 0 ) == 1
          && join( ',', @{ $xp2->{states} // [] } )
             eq join( ',', @{ $xa->{states} // [] } )
          && join( ',', @{ $x->{states} // [] } )
             eq join( ',', @{ $xa->{states} // [] } ),
        'watchdog: an explicit D2WS.close() stays closed - armed watchdog and late close open nothing, publish nothing' )
      or diag 'explicit: ' . JSON::PP->new->canonical->encode($x);
    my $run_mode = $run_node;
    # Late frame on a stale-closing socket (CodeRabbit,
    # PR 566), its own invocation. Red today: noteFrame
    # clears stale and fires open for a socket standing in
    # CLOSING under the watchdog. Whether the frame itself
    # reaches its handler is left open - dropping frames
    # on a closing socket is a sound fix too - so only the
    # published states are judged.
    my $late = $run_mode->('late-frame')->{late} // {};
    my $lp   = $late->{premise} // {};
    ok( ( $lp->{closeCalls} // 0 ) >= 1 && ( $lp->{readyState} // 0 ) == 2
          && ( $lp->{sockets} // 0 ) == 1
          && join( ',', @{ $lp->{states} // [] } ) eq 'stale'
          && ( grep { $_ eq 'before' } @{ $lp->{got} // [] } ),
        'late frame premise: stale fired, close asked, transport in CLOSING, no successor' )
      or diag 'late: ' . JSON::PP->new->canonical->encode($late);
    ok( !( grep { $_ eq 'open' } @{ $late->{states} // [] } )
          && ( $late->{readyState} // 0 ) == 2,
        'client half: a late frame on a stale-closing socket publishes no open' )
      or diag 'late states: ' . join( ',', @{ $late->{states} // [] } );
    # Old-socket frame and the successor stale clock
    # (Amazon Q, PR 566 at 2e10e9cb, mechanism trued in
    # the driver): onopen stamps the clock, so a closing
    # frame before the successor opens delays nothing;
    # an in-flight frame on the old socket after the
    # successor stands open and silent must not advance
    # the successor clock either. Delivery left open.
    my $old_clock = $run_mode->('old-socket-clock')->{oldClock} // {};
    my $op        = $old_clock->{premise} // {};
    ok( ( $op->{sockets} // 0 ) == 2 && ( $op->{oldReadyState} // 0 ) == 2
          && ( $op->{oldCloseCalls} // 0 ) >= 1
          && ( $op->{nextReadyState} // 0 ) == 1
          && !( $op->{nextCloseCalls} // 1 )
          && ( grep { $_ eq 'reconnected' } @{ $op->{states} // [] } ),
        'old clock premise: watchdog successor stands open and silent, old socket still CLOSING' )
      or diag 'old clock: ' . JSON::PP->new->canonical->encode($old_clock);
    ok( ( $old_clock->{nextCloseCalls} // 0 ) >= 1
          && 2 == grep { $_ eq 'stale' } @{ $old_clock->{states} // [] },
        'client half: an old socket frame does not advance the successor stale clock' )
      or diag 'old clock: ' . JSON::PP->new->canonical->encode($old_clock);
    # A resubscribed inactive entry keeps its page
    # ownership (CodeRabbit, PR 566), its own invocation.
    # Red today: the inactive unsubscribe cleared the page
    # handlers, the resubscribe revived the subscription
    # without restoring them, so the helper timeout sent
    # the leave and the page heard nothing after it.
    my $revived = $run_mode->('resubscribed-page')->{revived} // {};
    my $rp      = $revived->{premise} // {};
    ok( ( $rp->{firstSettled} // '' ) eq 'resolved:line1'
          && ( grep { $_ eq 'ws:cmd:revived549:fix549.echo' }
               @{ $rp->{resubscribed} // [] } )
          && ( grep { $_ eq 'revived-line' } @{ $rp->{got} // [] } ),
        'resubscribed premise: the helper completed, the page revived the entry, its handler delivered' )
      or diag 'revived: ' . JSON::PP->new->canonical->encode($revived);
    ok( ( $revived->{secondSettled} // '' ) eq 'rejected:timeout'
          && !( $revived->{leaves} // 1 )
          && ( grep { $_ eq 'after-timeout' } @{ $revived->{got} // [] } ),
        'client half: a helper timeout leaves a resubscribed page subscription live and delivering' )
      or diag 'revived: ' . JSON::PP->new->canonical->encode($revived);
    # Short-form replay after a stale close (Ryan ruling,
    # 19 Dec 2026, CodeRabbit PR 566 Major): never replay
    # the short form without a fresh page declaration. The
    # short form has no attach, so replaying it is an
    # ordinary subscription and starts a fresh run where
    # the old one finished during the silence, repeating
    # side effects. Red today, run evidence: the successor
    # was sent ws:cmd@fix549.echo?side and the long-spelled
    # short form ws:cmd@fix549.other unasked, and the page
    # re-declaring the identity afterwards sent nothing,
    # the entry still held as live. A normal drop is not
    # judged here; this is the stale close Ryan ruled.
    my $sr  = $run_mode->('short-replay')->{shortReplay} // {};
    my $srp = $sr->{premise} // {};
    ok( ( grep { $_ eq 'ws:cmd@fix549.echo?side' } @{ $srp->{sent} // [] } )
          && ( grep { $_ eq 'ws:cmd@fix549.other' } @{ $srp->{sent} // [] } )
          && ( grep { $_ eq 'before-stale' } @{ $srp->{got} // [] } )
          && $sr->{staleClosed}
          && ( grep { $_ eq 'stale' } @{ $sr->{statesAtReplay} // [] } )
          && ( grep { $_ eq 'reconnected' } @{ $sr->{statesAtReplay} // [] } ),
        'short replay premise: both short spellings stood and delivered, the socket went stale and reconnected' )
      or diag 'short: ' . JSON::PP->new->canonical->encode($sr);
    ok( !( grep { $_ eq 'ws:cmd@fix549.echo?side' } @{ $sr->{replay} // [] } )
          && !( grep { $_ eq 'ws:cmd@fix549.other' } @{ $sr->{replay} // [] } )
          && ( grep { $_ eq 'ws:attach:named549:fix549.echo' } @{ $sr->{replay} // [] } )
          && ( grep { $_ eq 'ws:collector:flow549' } @{ $sr->{replay} // [] } ),
        'client half: a stale close replays no short form standing at it, while the named attach and collector replay' )
      or diag 'short replay sent: ' . join( ' | ', @{ $sr->{replay} // [] } );
    ok( ( grep { $_ eq 'ws:cmd@fix549.fresh' } @{ $sr->{replay} // [] } )
          && ( grep { $_ eq 'window-line' } @{ $sr->{freshGot} // [] } )
          && ( grep { $_ eq 'ws:cmd@fix549.echo?side' } @{ $sr->{freshSent} // [] } )
          && ( grep { $_ eq 'after-fresh' } @{ $sr->{got} // [] } ),
        'client half: a fresh page declaration sends the short form - declared in the window, and re-declared after the reconnect' )
      or diag 'short fresh: sent=' . join( ' | ', @{ $sr->{freshSent} // [] } )
        . ' replay=' . join( ' | ', @{ $sr->{replay} // [] } );
    ok( $sr->{staleClosed2}
          && !( grep { /\Aws:cmd\@/ } @{ $sr->{replay2} // [] } )
          && ( grep { $_ eq 'ws:attach:named549:fix549.echo' } @{ $sr->{replay2} // [] } ),
        'client half: a second stale close replays no short form either, freshly declared ones included' )
      or diag 'short replay2 sent: ' . join( ' | ', @{ $sr->{replay2} // [] } );
    # The declared-after-stale mark must not outlive its
    # socket (hostile read, 19 Dec 2026): stale socket in
    # CLOSING, fresh short-form declaration inside the
    # window, explicit D2WS.close() before the watchdog
    # bound so that socket's close path never runs,
    # reconnect where the entry legitimately stands and
    # delivers, then a second stale close with no fresh
    # declaration since. A leaked mark leaves the entry
    # live at the second close and the next reconnect
    # sends the short form unasked.
    my $rl  = $run_mode->('stale-retire-leak')->{retireLeak} // {};
    my $rla = $rl->{armed}    // {};
    my $rld = $rl->{declared} // {};
    ok( ( $rla->{closeCalls} // 0 ) >= 1 && ( $rla->{readyState} // 0 ) == 2
          && ( $rla->{sockets} // 0 ) == 1
          && ( grep { $_ eq 'stale' } @{ $rla->{states} // [] } )
          && ( $rld->{sockets} // 0 ) == 1
          && !( grep { /\Aws:cmd\@/ } @{ $rld->{firstSent} // [] } ),
        'retire leak premise: stale socket in CLOSING, fresh short form declared inside the window and sent nowhere yet' )
      or diag 'retire: ' . JSON::PP->new->canonical->encode($rl);
    ok( ( grep { $_ eq 'ws:cmd@fix549.retire' } @{ $rl->{stoodSent} // [] } )
          && ( grep { $_ eq 'stood-line' } @{ $rl->{got} // [] } )
          && $rl->{staleClosed2},
        'retire leak premise: after explicit close and reconnect the entry stood and delivered, then that socket went stale' )
      or diag 'retire stood: ' . join( ' | ', @{ $rl->{stoodSent} // [] } );
    ok( !( grep { /\Aws:cmd\@/ } @{ $rl->{replay} // [] } )
          && ( grep { $_ eq 'ws:collector:flow549' } @{ $rl->{replay} // [] } ),
        'client half: an explicit close inside the stale window leaks no fresh-declaration mark - the next stale close replays no short form' )
      or diag 'retire replay sent: ' . join( ' | ', @{ $rl->{replay} // [] } );
    # Retained page handlers (CodeRabbit PR 566 Major,
    # 19 Dec 2026). Red today, run evidence: both
    # sequences sent the helper leave once and the frame
    # after it was discarded - the second unsubscribe and
    # the reviving helper's cleanup each overwrote the
    # saved page handlers with an empty list, so the
    # page's resubscribe restored no ownership.
    my $rh  = $run_mode->('retained-handlers')->{retained} // {};
    my $rha = $rh->{premiseA} // {};
    my $rhb = $rh->{premiseB} // {};
    ok( ( grep { $_ eq 'a-revived' } @{ $rha->{got} // [] } )
          && ( grep { $_ eq 'ws:cmd:double549:fix549.echo' }
               @{ $rha->{resubscribed} // [] } )
          && ( $rhb->{reviveSettled} // '' ) eq 'rejected:timeout'
          && ( grep { $_ eq 'unsubscribe ws:cmd:helper549:fix549.echo' }
               @{ $rhb->{reviveSent} // [] } )
          && ( grep { $_ eq 'b-revived' } @{ $rhb->{got} // [] } )
          && ( grep { $_ eq 'ws:cmd:helper549:fix549.echo' }
               @{ $rhb->{resubscribed} // [] } ),
        'retained premise: both entries were left with none active, resubscribed, and delivering again' )
      or diag 'retained: ' . JSON::PP->new->canonical->encode($rh);
    ok( ( $rh->{settledA} // '' ) eq 'rejected:timeout'
          && !( $rh->{leavesA} // 1 )
          && ( grep { $_ eq 'a-after' } @{ $rh->{gotA} // [] } ),
        'client half: a double unsubscribe keeps the saved page handlers - a later helper timeout sends no leave' )
      or diag 'retained A: leaves=' . ( $rh->{leavesA} // '?' )
        . ' got=' . join( ',', @{ $rh->{gotA} // [] } );
    ok( ( $rh->{settledB} // '' ) eq 'rejected:timeout'
          && !( $rh->{leavesB} // 1 )
          && ( grep { $_ eq 'b-after' } @{ $rh->{gotB} // [] } ),
        'client half: a reviving helper cleanup keeps the saved page handlers - a later helper timeout sends no leave' )
      or diag 'retained B: leaves=' . ( $rh->{leavesB} // '?' )
        . ' got=' . join( ',', @{ $rh->{gotB} // [] } );
    # The connection outcome after the stale mark
    # (CodeRabbit, PR 566). The header contract: a call
    # still silent at the stale mark rejects as connection
    # carrying what it collected. Red today, run evidence:
    # timeoutMs expiring inside the watchdog window
    # rejected as timeout, so the close never delivered
    # the documented outcome.
    my $st  = $run_mode->('stale-timeout')->{staleTimeout} // {};
    my $stp = $st->{premise} // {};
    ok( ( $stp->{control} // '' ) eq 'rejected:timeout'
          && ( $stp->{pendingBefore} // '' ) eq 'pending'
          && ( $stp->{closeCalls} // 0 ) >= 1
          && ( $stp->{readyState} // 0 ) == 2
          && ( grep { $_ eq 'stale' } @{ $stp->{states} // [] } ),
        'stale timeout premise: a timeout before the mark stays timeout, the judged call stood pending into a stuck stale close' )
      or diag 'stale timeout: ' . JSON::PP->new->canonical->encode($st);
    ok( ( $st->{settled} // '' ) eq 'rejected:connection'
          && ( $st->{output} // '' ) =~ /stale-partial/,
        'client half: a timeout expiring after the stale mark never replaces the connection outcome' )
      or diag 'stale timeout settled: ' . ( $st->{settled} // '?' );
    # Server liveness eviction, client half (Ryan ruling,
    # 19 Dec 2026): on close 4001 d2-liveness no short-form
    # command standing at the close replays, the read-only
    # ws:cmd@d2.ws.status alone excepted, a lookalike not.
    # A fresh page declaration sends again, and an ordinary
    # 1006 drop keeps the documented replay, so the code
    # distinguishes and not every close is punished.
    my $ev  = $run_mode->('server-eviction')->{eviction} // {};
    my $evp = $ev->{premise} // {};
    ok( ( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $evp->{sent} // [] } )
          && ( grep { $_ eq 'ws:cmd@fix549.other' } @{ $evp->{sent} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.status' } @{ $evp->{sent} // [] } )
          && ( grep { $_ eq 'before-eviction' } @{ $evp->{got} // [] } )
          && ( grep { $_ eq 'status-before' } @{ $evp->{statusGot} // [] } ),
        'eviction premise: short commands, lookalike and status all stood and delivered' )
      or diag 'eviction: ' . JSON::PP->new->canonical->encode($ev);
    ok( !( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $ev->{replay} // [] } )
          && !( grep { $_ eq 'ws:cmd@fix549.other' } @{ $ev->{replay} // [] } )
          && !( grep { $_ eq 'ws:cmd@d2.ws.statusx' } @{ $ev->{replay} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.status' } @{ $ev->{replay} // [] } )
          && ( grep { $_ eq 'status-after-eviction' } @{ $ev->{statusGot} // [] } )
          && ( grep { $_ eq 'ws:attach:named549:fix549.echo' } @{ $ev->{replay} // [] } )
          && ( grep { $_ eq 'ws:collector:flow549' } @{ $ev->{replay} // [] } ),
        'client half: a 4001 eviction replays no short command, read-only status alone replays and delivers' )
      or diag 'eviction replay sent: ' . join( ' | ', @{ $ev->{replay} // [] } );
    ok( ( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $ev->{freshSent} // [] } )
          && ( grep { $_ eq 'after-fresh' } @{ $ev->{got} // [] } )
          && ( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $ev->{replayOrdinary} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.status' } @{ $ev->{replayOrdinary} // [] } ),
        'client half: a fresh declaration after eviction sends, and an ordinary 1006 drop keeps the documented replay' )
      or diag 'eviction fresh/ordinary: ' . join( ' | ', @{ $ev->{freshSent} // [] } )
        . ' // ' . join( ' | ', @{ $ev->{replayOrdinary} // [] } );
    # Server output overflow, client half (Ryan ruling,
    # 19 Dec 2026): close 4002 d2-overflow ends short-form
    # commands standing at the close exactly as 4001 does,
    # the read-only ws:cmd@d2.ws.status alone excepted, a
    # lookalike not, named and collector entries replaying
    # as controls. The driver runs the eviction arm itself
    # under the other code, so the two are judged on one
    # staging. Red today: 4002 is an ordinary drop to the
    # client, and every short form replays.
    my $of  = $run_mode->('server-overflow')->{eviction} // {};
    my $ofp = $of->{premise} // {};
    ok( ( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $ofp->{sent} // [] } )
          && ( grep { $_ eq 'ws:cmd@fix549.other' } @{ $ofp->{sent} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.statusx' } @{ $ofp->{sent} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.status' } @{ $ofp->{sent} // [] } )
          && ( grep { $_ eq 'before-eviction' } @{ $ofp->{got} // [] } )
          && ( grep { $_ eq 'status-before' } @{ $ofp->{statusGot} // [] } ),
        'overflow premise: short commands, lookalike and status all stood and delivered' )
      or diag 'overflow: ' . JSON::PP->new->canonical->encode($of);
    ok( !( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $of->{replay} // [] } )
          && !( grep { $_ eq 'ws:cmd@fix549.other' } @{ $of->{replay} // [] } )
          && !( grep { $_ eq 'ws:cmd@d2.ws.statusx' } @{ $of->{replay} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.status' } @{ $of->{replay} // [] } )
          && ( grep { $_ eq 'status-after-eviction' } @{ $of->{statusGot} // [] } )
          && ( grep { $_ eq 'ws:attach:named549:fix549.echo' } @{ $of->{replay} // [] } )
          && ( grep { $_ eq 'ws:collector:flow549' } @{ $of->{replay} // [] } ),
        'client half: a 4002 overflow replays no short command, read-only status alone replays and delivers' )
      or diag 'overflow replay sent: ' . join( ' | ', @{ $of->{replay} // [] } );
    ok( ( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $of->{freshSent} // [] } )
          && ( grep { $_ eq 'after-fresh' } @{ $of->{got} // [] } )
          && ( grep { $_ eq 'ws:cmd@fix549.evict?side' } @{ $of->{replayOrdinary} // [] } )
          && ( grep { $_ eq 'ws:cmd@d2.ws.status' } @{ $of->{replayOrdinary} // [] } ),
        'client half: a fresh declaration after overflow sends, and an ordinary 1006 drop keeps the documented replay' )
      or diag 'overflow fresh/ordinary: ' . join( ' | ', @{ $of->{freshSent} // [] } )
        . ' // ' . join( ' | ', @{ $of->{replayOrdinary} // [] } );

}


{
    # The slot is real: fill every client slot, the next client
    # is dropped, and after the liveness bound reclaims the
    # silent ones a fresh client stands.
    my $port2 = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port2 } );
    my $server2 = Developer::Dashboard::WebSocket->new(
        paths => $paths, idle_seconds => 2, liveness_seconds => 30 );
    # Thirty, not ten: sixty-four sequential handshakes on a
    # slow leg outran a 10 second bound, so liveness reclaimed
    # the earliest clients before the cap ever filled.
    my $started2 = eval { $server2->start; 1 };
    SKIP: {
        skip 'slot server did not start', 2 if !$started2;
        my @socks;
        my $answered = 0;
        my $fill_t0 = Time::HiRes::time();
        for ( 1 .. 64 ) {
            my ( $c, $status ) = Local::WebSocketProbe::ws_handshake($port2);
            $answered++ if defined $status && $status =~ /101/;
            push @socks, $c if $c;
        }
        diag sprintf 'slot fill: %d sockets, %d answered 101, %.1f seconds',
          scalar(@socks), $answered, Time::HiRes::time() - $fill_t0;
        my ($over) = Local::WebSocketProbe::ws_handshake($port2);
        ok( $over && Local::WebSocketProbe::ws_socket_closed( $over, 4 ),
            'premise: past the client cap the next client is dropped' );
        close $over if $over;
        Time::HiRes::sleep(34);
        my ($fresh) = Local::WebSocketProbe::ws_handshake($port2);
        Local::WebSocketProbe::ws_send_text( $fresh, 'ws:collector:no-such-one' ) if $fresh;
        my @envs = $fresh ? _payloads( Local::WebSocketProbe::ws_collect_text( $fresh, 4 ) ) : ();
        ok( ( grep { ( $_->{identity} // '' ) eq 'ws:collector:no-such-one' } @envs ),
            'liveness reclaims the slots and a fresh client is answered' );
        close $fresh if $fresh;
        close $_ for @socks;
    }
    $server2->stop if $started2;
}


# A UTF-8 home root joined to a decoded skill name.
SKIP: {
    skip 'server not loaded', 3 if !$LOADED;
    my $uhome = File::Spec->catdir( Local::WebSocketProbe::make_home(),
        encode_utf8("caf\x{00E9}home549") );
    make_path($uhome);
    local $ENV{HOME} = $uhome;
    # Built directly, never through paths_and_config: that
    # road reads the folder registry, whose paths object is
    # cached from the first home this process stood in, so
    # this cell once judged the ASCII home above and passed
    # on nothing. The premise below holds the staging.
    # Hold the cwd inside this UTF-8 home so the worktree from
    # which prove ran cannot contribute a deeper project layer.
    my $upaths  = Developer::Dashboard::PathRegistry->new(
        home => $uhome,
        cwd  => $uhome,
    );
    my $uconfig = Developer::Dashboard::Config->for_paths($upaths);
    my $ufiles = Developer::Dashboard::FileRegistry->new( paths => $upaths );
    my $uauth = Developer::Dashboard::Auth->new( paths => $upaths, files => $ufiles );
    $uauth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $usessions = Developer::Dashboard::SessionStore->new( paths => $upaths );
    my $usession = $usessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    my $ucookie = 'dashboard_session=' . $usession->{session_id};
    my $udir = $upaths->skill_root( encode_utf8("caf\x{00E9}uhome549") );
    make_path( File::Spec->catdir( $udir, 'cli' ) );
    open my $sf, '>', File::Spec->catfile( $udir, 'SKILL.md' ) or die $!;
    print {$sf} "# u\n"; close $sf;
    open my $ef, '>', File::Spec->catfile( $udir, 'cli', 'echo' ) or die $!;
    print {$ef} "#!$^X\n\$| = 1;\nprint qq(args: home\\n);\nsleep 5;\n";
    close $ef;
    chmod 0755, File::Spec->catfile( $udir, 'cli', 'echo' );
    open my $cf, '>', File::Spec->catfile( $udir, 'cli', encode_utf8("caf\x{00E9}cho") ) or die $!;
    print {$cf} "#!$^X\n\$| = 1;\nprint qq(args: home\\n);\nsleep 5;\n";
    close $cf;
    chmod 0755, File::Spec->catfile( $udir, 'cli', encode_utf8("caf\x{00E9}cho") );
    ok( $upaths->home eq $uhome && index( $udir, $uhome ) == 0,
        'premise: the registry and the skill stand in the UTF-8 home itself' );
    my $uport = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $uconfig, { websocket_port => $uport } );
    my $userver = Developer::Dashboard::WebSocket->new(
        paths => $upaths, idle_seconds => 2, liveness_seconds => 30 );
    my $ustarted = eval { $userver->start; 1 };
    if ( !$ustarted ) {
        fail('a Unicode skill under a UTF-8 home runs');
        fail('a Unicode command under a UTF-8 home runs');
        diag "utf8 home server did not start: $@";
    }
    else {
        my ($uc) = Local::WebSocketProbe::ws_handshake( $uport, cookie => $ucookie );
        Local::WebSocketProbe::ws_send_text( $uc,
            encode_utf8("ws:cmd\@caf\x{00E9}uhome549.echo") );
        my @uruns = map { $_->{payload} // '' }
          _payloads( Local::WebSocketProbe::ws_collect_text( $uc, 6 ) );
        ok( ( grep { !ref $_ && $_ =~ /\Aargs:/ } @uruns ),
            'a Unicode skill under a UTF-8 home runs' )
          or diag 'uhome: ' . join( ' | ', map { ref $_ ? 'obj' : encode_utf8($_) } @uruns );
        close $uc;
        # The command segment crosses the same boundary: a
        # decoded name joined to a byte root mojibakes the
        # root, whichever segment carries the characters.
        my ($ucc) = Local::WebSocketProbe::ws_handshake( $uport, cookie => $ucookie );
        Local::WebSocketProbe::ws_send_text( $ucc,
            encode_utf8("ws:cmd\@caf\x{00E9}uhome549.caf\x{00E9}cho") );
        my @ucruns = map { $_->{payload} // '' }
          _payloads( Local::WebSocketProbe::ws_collect_text( $ucc, 6 ) );
        ok( ( grep { !ref $_ && $_ =~ /\Aargs:/ } @ucruns ),
            'a Unicode command under a UTF-8 home runs' )
          or diag 'uhome command: ' . join( ' | ', map { ref $_ ? 'obj' : encode_utf8($_) } @ucruns );
        close $ucc;
        Time::HiRes::sleep(8);
        $userver->stop;
    }
}

# Discriminating close-path probe (proof 1215: a client close
# frame on Windows took 28.7 seconds to answer late in t/1125,
# and a later one never answered inside 25). One server with
# liveness and idle far away, so nothing here can be reaped by
# another road, and four arms whose outcomes separate the
# candidates. Every arm diags its times whether it passes or
# not, and every wait is bounded:
# - baseline slow: the close path itself, no load needed.
# - only the many-idle arm slow: select accumulation or
#   chunking (62 clients crosses SELECT_SET_BOUND), producers
#   not needed. A slow close beside a fast concurrent text
#   answer means that socket was not reported or not read,
#   not a blocked loop; both slow together means the loop
#   itself was elsewhere.
# - only the producers arm slow: a serving slice blocked in
#   producer tick or reap. Both the close and the concurrent
#   text slow together confirms a blocked slice; text fast
#   beside a slow close points back at select/sysread.
# - the mass-close arm slow or short: closes are not being
#   read as they accumulate, the table-growth shape.
# - only the killpg arm slow: the idle reap itself held the
#   loop - a process-table snapshot per producer, the group
#   TERM (kill on the negative pid; the Job Object on
#   Windows), the census signals, then the KILL completion a
#   second later. Close witnesses fired across the whole reap
#   window say which step, by which offsets went slow.
# - everything fast: none of these stagings alone reproduces
#   it, and the t/1125 history (producers plus many scenarios
#   plus time) is load-bearing; next probe combines arms.
SKIP: {
    skip 'server not loaded', 9 if !$LOADED;
    require IO::Select;
    my $pport = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $pport } );
    my $pserver = Developer::Dashboard::WebSocket->new(
        paths => $paths, idle_seconds => 600, liveness_seconds => 600 );
    my $pstarted = eval { $pserver->start; 1 };
    skip 'probe server did not start', 9 if !$pstarted;

    # Wait for named opcodes on named sockets at once, so a
    # close and a concurrent text answer are timed against
    # each other, never one after the other. A text want
    # may also name its envelope identity (CodeRabbit,
    # PR 566): any text at all - a producer's queued args
    # line, a liveness beat - satisfied the old opcode-only
    # witness, so the concurrent answer judged here is the
    # refusal actually asked for. Close wants keep opcode
    # matching alone. Returns a hash of name to seconds
    # from $t0, absent names never arrived.
    my $await = sub {
        my ( $t0, $bound, %want ) = @_;    # name => [sock, opcode, identity?]
        my ( %buf, %seen );
        my $sel = IO::Select->new( map { $_->[0] } values %want );
        while ( keys %seen < keys %want && Time::HiRes::time() - $t0 < $bound ) {
            for my $sock ( $sel->can_read(0.05) ) {
                my $chunk = '';
                my $n = sysread( $sock, $chunk, 16384 );
                if ( !defined $n || $n == 0 ) { $sel->remove($sock); next }
                $buf{"$sock"} .= $chunk;
                while ( length( $buf{"$sock"} ) >= 2 ) {
                    my ( $b1, $b2 ) = unpack( 'CC', substr( $buf{"$sock"}, 0, 2 ) );
                    my $len = $b2 & 0x7F;
                    my $head = 2;
                    if ( $len == 126 ) {
                        last if length( $buf{"$sock"} ) < 4;
                        $len = unpack( 'n', substr( $buf{"$sock"}, 2, 2 ) ); $head = 4;
                    }
                    elsif ( $len == 127 ) {
                        last if length( $buf{"$sock"} ) < 10;
                        $len = unpack( 'N', substr( $buf{"$sock"}, 6, 4 ) ); $head = 10;
                    }
                    last if length( $buf{"$sock"} ) < $head + $len;
                    my $payload = substr( $buf{"$sock"}, $head, $len );
                    substr( $buf{"$sock"}, 0, $head + $len ) = '';
                    for my $name ( keys %want ) {
                        next if exists $seen{$name}
                          || $want{$name}[0] != $sock
                          || ( $b1 & 0x0F ) != $want{$name}[1];
                        if ( defined $want{$name}[2] ) {
                            my $env = eval { $JSON->decode($payload) };
                            next if !$env || ref $env ne 'HASH'
                              || ( $env->{identity} // '' ) ne $want{$name}[2];
                        }
                        $seen{$name} = Time::HiRes::time() - $t0;
                    }
                }
            }
        }
        return %seen;
    };
    my $fmt = sub { defined $_[0] ? sprintf( '%.2fs', $_[0] ) : 'never' };

    # Arm 1, baseline.
    {
        my ($c) = Local::WebSocketProbe::ws_handshake($pport);
        my $t0 = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_close($c);
        my %s = $await->( $t0, 10, close => [ $c, 8 ] );
        diag 'probe549 baseline: close ' . $fmt->( $s{close} );
        ok( defined $s{close} && $s{close} < 8, 'probe: a lone close is answered promptly' );
        close $c;
    }

    # Arm 2, many idle clients past the select bound.
    {
        my @socks;
        my $t0 = Time::HiRes::time();
        for ( 1 .. 62 ) {
            my ( $c, $status ) = Local::WebSocketProbe::ws_handshake($pport);
            push @socks, $c if $c && defined $status && $status =~ /101/;
        }
        diag sprintf 'probe549 idle: %d clients in %.2fs', scalar(@socks), Time::HiRes::time() - $t0;
        my $t1 = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_close( $socks[-1] );
        Local::WebSocketProbe::ws_send_text( $socks[0], 'ws:collector:no-such-probe549' );
        my %s = $await->( $t1, 10, close => [ $socks[-1], 8 ],
            text => [ $socks[0], 1, 'ws:collector:no-such-probe549' ] );
        diag 'probe549 idle: last close ' . $fmt->( $s{close} )
          . ', concurrent text ' . $fmt->( $s{text} );
        ok( @socks >= 60 && defined $s{close} && $s{close} < 8,
            'probe: a late close among many idle clients is answered promptly' );

        # Arm 3, mass close: every remaining client closes at
        # once; count the replies inside the bound.
        my @rest = @socks[ 0 .. $#socks - 1 ];
        my %want = map { ( "c$_" => [ $rest[$_], 8 ] ) } 0 .. $#rest;
        my $t2 = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_close($_) for @rest;
        my %m = $await->( $t2, 10, %want );
        my @times = sort { $a <=> $b } values %m;
        diag sprintf 'probe549 mass: %d of %d close replies, first %s last %s',
          scalar(@times), scalar(@rest), $fmt->( $times[0] ), $fmt->( $times[-1] );
        ok( @times == @rest && $times[-1] < 8,
            'probe: mass closes are all read and answered promptly' );
        close $_ for @socks;
    }

    # Arm 4, standing command producers.
    {
        my @socks;
        for my $i ( 1 .. 10 ) {
            my ($c) = Local::WebSocketProbe::ws_handshake( $pport, cookie => $COOKIE );
            next if !$c;
            Local::WebSocketProbe::ws_send_text( $c, "ws:cmd\@wsfixture549.echo?probe$i" );
            push @socks, $c;
        }
        my $stood = 0;
        my $t0 = Time::HiRes::time();
        while ( Time::HiRes::time() - $t0 < 20 ) {
            $stood = $pserver->producer_count;
            last if $stood >= 10;
            Time::HiRes::sleep(0.2);
        }
        diag sprintf 'probe549 producers: %d standing after %.2fs', $stood, Time::HiRes::time() - $t0;
        # Drain queued output so only the answers below are timed.
        my $sel = IO::Select->new(@socks);
        my $drain_end = Time::HiRes::time() + 1;
        while ( Time::HiRes::time() < $drain_end ) {
            for my $sock ( $sel->can_read(0.05) ) { my $x = ''; sysread( $sock, $x, 16384 ) }
        }
        my $t1 = Time::HiRes::time();
        Local::WebSocketProbe::ws_send_close( $socks[-1] );
        Local::WebSocketProbe::ws_send_text( $socks[0], 'ws:collector:no-such-probe549b' );
        my %s = $await->( $t1, 10, close => [ $socks[-1], 8 ],
            text => [ $socks[0], 1, 'ws:collector:no-such-probe549b' ] );
        diag 'probe549 producers: close ' . $fmt->( $s{close} )
          . ', concurrent text ' . $fmt->( $s{text} );
        ok( $stood >= 10, 'premise: the command producers actually stood' );
        ok( defined $s{close} && $s{close} < 8,
            'probe: a close beside standing producers is answered promptly' );
        ok( defined $s{text} && $s{text} < 8,
            'probe: a text frame beside standing producers is answered promptly' );
        close $_ for @socks;
    }
    $pserver->stop;

    # Arm 5, killpg: many command producers idle-reaped in one
    # sweep while close witnesses are fired across the reap
    # window. The other arms hold liveness and idle at 600 so
    # nothing is reaped; this arm is the reap, on its own
    # server with a three-second idle window. Twelve standing
    # echo producers lose their listeners together, so one
    # sweep snapshots the process table per producer and TERMs
    # every group (the Job Object on Windows), and the KILL
    # completion lands about a second later. idle and
    # last_empty_at are whole seconds, so the sweep falls
    # somewhere in the two to three seconds after the leaves:
    # witnesses close every 0.4 seconds from 1.6 to 6.0, each
    # latency judged from its own send, the producer count
    # sampled at every send. A slow band at the TERM offsets
    # names the snapshot and group signal; a band a second
    # later names the completion; all fast clears the reap at
    # this scale. Limit, named: echo spawns no children, so
    # the census target sets are empty and descendant signals
    # are not exercised here.
    SKIP: {
        my $kport = Local::WebSocketProbe::free_port();
        Local::WebSocketProbe::set_web_config( $config, { websocket_port => $kport } );
        my $kserver = Developer::Dashboard::WebSocket->new(
            paths => $paths, idle_seconds => 3, liveness_seconds => 600 );
        my $kstarted = eval { $kserver->start; 1 };
        skip 'killpg probe server did not start', 3 if !$kstarted;
        my ( @psocks, @identities );
        for my $i ( 1 .. 12 ) {
            my ($c) = Local::WebSocketProbe::ws_handshake( $kport, cookie => $COOKIE );
            next if !$c;
            my $identity = "ws:cmd\@wsfixture549.echo?killpg$i";
            Local::WebSocketProbe::ws_send_text( $c, $identity );
            push @psocks, $c;
            push @identities, $identity;
        }
        my $stood = 0;
        my $t0 = Time::HiRes::time();
        while ( Time::HiRes::time() - $t0 < 30 ) {
            $stood = $kserver->producer_count;
            last if $stood >= 12;
            Time::HiRes::sleep(0.2);
        }
        diag sprintf 'probe549 killpg: %d producers standing after %.2fs',
          $stood, Time::HiRes::time() - $t0;
        my @witnesses;
        for ( 1 .. 12 ) {
            my ($c) = Local::WebSocketProbe::ws_handshake($kport);
            push @witnesses, $c if $c;
        }
        Local::WebSocketProbe::ws_send_text( $psocks[$_], 'unsubscribe ' . $identities[$_] )
          for 0 .. $#psocks;
        my $empty = Time::HiRes::time();
        # Witnesses are read continuously, between sends as
        # well as after them: a reader that starts only once
        # every close is sent times its own start, not the
        # replies, which sat buffered in the first local run.
        my ( %sent, %seen, %wbuf, @timeline );
        my $poll = sub {
            my $sel = IO::Select->new(
                map { $witnesses[$_] }
                grep { $sent{"w$_"} && !$seen{"w$_"} } 0 .. $#witnesses );
            return if !$sel->count;
            for my $sock ( $sel->can_read(0.05) ) {
                my $chunk = '';
                my $n = sysread( $sock, $chunk, 16384 );
                next if !defined $n || $n == 0;
                $wbuf{"$sock"} .= $chunk;
                while ( length( $wbuf{"$sock"} ) >= 2 ) {
                    my ( $b1, $b2 ) = unpack( 'CC', substr( $wbuf{"$sock"}, 0, 2 ) );
                    my $len = $b2 & 0x7F;
                    my $head = 2;
                    if ( $len == 126 ) {
                        last if length( $wbuf{"$sock"} ) < 4;
                        $len = unpack( 'n', substr( $wbuf{"$sock"}, 2, 2 ) ); $head = 4;
                    }
                    elsif ( $len == 127 ) {
                        last if length( $wbuf{"$sock"} ) < 10;
                        $len = unpack( 'N', substr( $wbuf{"$sock"}, 6, 4 ) ); $head = 10;
                    }
                    last if length( $wbuf{"$sock"} ) < $head + $len;
                    substr( $wbuf{"$sock"}, 0, $head + $len ) = '';
                    for my $i ( 0 .. $#witnesses ) {
                        $seen{"w$i"} = Time::HiRes::time() - $empty
                          if $witnesses[$i] == $sock && ( $b1 & 0x0F ) == 8
                          && !$seen{"w$i"};
                    }
                }
            }
        };
        for my $i ( 0 .. $#witnesses ) {
            my $at = 1.6 + 0.4 * $i;
            while ( Time::HiRes::time() - $empty < $at ) { $poll->(); Time::HiRes::sleep(0.02) }
            push @timeline,
              sprintf '%.1fs:%d', Time::HiRes::time() - $empty, $kserver->producer_count;
            $sent{"w$i"} = Time::HiRes::time() - $empty;
            Local::WebSocketProbe::ws_send_close( $witnesses[$i] );
        }
        while ( keys %seen < @witnesses && Time::HiRes::time() - $empty < 25 ) {
            $poll->();
            Time::HiRes::sleep(0.02);
        }
        my @latency = map {
            defined $seen{"w$_"} ? $seen{"w$_"} - $sent{"w$_"} : undef
        } 0 .. $#witnesses;
        diag 'probe549 killpg: producers by offset ' . join( ' ', @timeline );
        diag 'probe549 killpg: close latencies by send offset ' . join( ' ',
            map { sprintf '%.1fs:%s', $sent{"w$_"}, $fmt->( $latency[$_] ) }
              0 .. $#witnesses );
        my $reaped = 0;
        my $r0 = Time::HiRes::time();
        while ( Time::HiRes::time() - $r0 < 15 ) {
            if ( $kserver->producer_count == 0 ) { $reaped = 1; last }
            Time::HiRes::sleep(0.2);
        }
        ok( $stood >= 12, 'premise: the killpg producers actually stood' );
        ok( $reaped, 'probe: the idle sweep reaped every producer' );
        my @slow = grep { !defined $_ || $_ >= 8 } @latency;
        ok( @witnesses == 12 && !@slow,
            'probe: closes across the killpg reap are answered promptly' );
        close $_ for @psocks, @witnesses;
        $kserver->stop;
    }
}

done_testing();

__END__

=head1 NAME

t/1177-issue549-websocket-unicode-liveness.t - Unicode and liveness pins

=head1 PURPOSE

Pins issue 549: byte-exact Unicode in data and names, invalid
UTF-8 replaced by U+FFFD, half-open sockets reclaimed inside the
liveness bound, ponging idle sockets kept, and valid, invalid,
and backpressured close-frame handling. In a repository checkout it
also pins that the Unix workflow requires Node and timeout rather
than accepting skipped driver assertions as a green proof, and that
the native proof runs on the pull request without a duplicate push run. The
malformed-close backpressure check requires the exact 1002 response and
accepts a completed drain that has already removed its client record.
The peer observation waits up to ten seconds only while known filler bytes
remain unread, and a removed client counts as a completed drain only when its
output queue is empty.

=head1 WHY IT EXISTS

Raw bytes double-encoded through the utf8 JSON encoder, and no
last-received clock made a dead socket permanent.

=head1 WHEN TO USE

When changing WebSocket text handling or liveness.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1177-issue549-websocket-unicode-liveness.t

=head1 WHAT USES IT

The issue 549 TDD cycle and its branch proof.

=head1 EXAMPLES

A collector line with a pound sign and CJK arrives as itself.
Invalid text stages 1007, a valid peer close echoes its exact
status and reason, and a one-byte close payload stages a bounded
1002 response. Hostile refusal and close tests fill the output
socket immediately before flush and inspect the complete response
across peer bytes and the application queue; a platform skip is
limited to its single unsupported backpressure assertion. When a
ping's pong latches output overflow before invalid text in the same
read, the terminal close remains 4002; invalid text without that
latch remains 1007. A mixed
drain-cap test makes an ordinary close choose the oldest ordinary
drain before a priority close, and a peer-supplied 4001 cannot claim
server priority. Expected at
master: mojibake, unrouted name, half-open held, malformed close
echoed unchanged, and both priority-drain assertions failing.

=head1 EXPECTED STATE

Red at master on the Unicode, invalid, name, refusal, live,
default-bound and half-open cells; the ponging control green.
Stdin semantic, recorded: the send verb is a text frame, so
its payload is decoded once and re-encoded as UTF-8 bytes for
the command; arbitrary binary stdin is not a shape this
protocol carries, and binary frames stay unjudged bytes.
The client stale contract in t/1069 stays a neighbour: browsers
pong protocol pings themselves, so a healthy page is never
dropped by the server clock.

=cut
