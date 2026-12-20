# Issue 631 pins, t/1221 assigned by Ryan 19 Dec 2026: Play and
# autosave client
# robustness - timeout duration, keepalive quota decay, stuck
# intent, synchronous throw.
#
# A new file rather than
# t/1191: on 19 Dec 2026 four branches in flight already touch
# t/1191 (625, 626, 627, 651) and it stands at 12,772 lines;
# these cells need its harness shape, not its file. The harness
# below is that shape cut to what 631 stages - the real served
# editor script in Node's vm, DOM stubs, a virtual clock (timers,
# Date and performance on the one clock, so a bound kept by a
# timeout, an interval or a stamp comparison is judged alike),
# and every successful fetch or beacon bridged byte for byte to
# the real app, so no test code spells an acknowledgement.
# Synthetic answers are fault injection only: 500, 409, a held
# fetch, a synchronous throw, a beacon refused or throwing.
#
# Ryan's rulings, 19 Dec 2026, govern every cell: the timeout is
# 30 seconds; a browser with no AbortController gets a race timer
# into the lost-answer path, disk unknown and never refused;
# keepalive holds are timestamped; beacon holds decay after 120
# seconds and so does ONLY the frozen closing carrier (beacon
# refused, closing fetch held, page frozen and restored over it)
# - a frozen autosave flight is not such a hold, its 30 second
# abort settles it and settle releases the share; flight holds
# release on settle; intent is
# cleared by events only, mouseup and window blur, no watchdog,
# so a held press never autosaves under itself; a sendBeacon
# throw falls through to fetch and a closing carrier is recorded
# only when handed over; a large close pins behaviour only,
# no invented exact string - warning in words, save started as
# an ordinary fetch while the page stands, no closing carrier
# claimed, no rescue promise, no silent drop; contract
# substance for Tim's Pages.pod: an edit past the quota cannot
# be guaranteed saved on close, save before closing, and a
# confirmed close may lose it. The coverage percentage
# line in the ticket is dead (Michael, 18 Dec 2026) and no cell
# checks it. Pages.pod is Tim's and is not touched here.
#
# Stub honesty, quota: the stub holds the spec's cumulative
# 64KiB keepalive budget for fetches in flight and for a beacon
# until the bridge answers it, as a browser holds it until the
# beacon is sent. What the decay cells judge is the page's own
# accounting - warned or not, keepalive asked or not - never the
# stub agreeing with itself. A frozen flight the stub still holds
# is judged the same way, by the warning and the flag the page
# sets, not by stub acceptance.

# Maya pin attack corrections, 19 Dec 2026 (her eight faults):
# wire bytes only, whole and uncapped, exact method and the
# exact same-origin route served, acceptance only as the real
# saved ack, a held fetch never accepted, end markers and full
# runs at 40KiB and 80KiB; the timeout judged as a settle (a
# second 40KiB after the bound, alert words read for leaks, a
# newer edit between timeout and late landing); decay at
# 119,999 and 120,000, two holds of different ages beside a
# live flight, frozen autosave flight and frozen no-Abort
# flight cells; events bubble through document to window,
# held press exact (one submit, nothing beside it), Save
# beside Play, carrier premises asserted, beacon throw
# keepalive checked; the large close whole on the wire; the
# driver, bridge, vm and timer advance all bounded, a hang a
# red cell; t/1221 excluded in MANIFEST.SKIP and dist.ini with
# its t/15 sample, as t/1191 stands. Preview is unreachable:
# no editor-preview-button is served in the real page (the
# script only looks for one), so that cell skips by name and
# wakes if one is ever served. Coined terms rescue-masking and
# bridge origin stripping are dropped, not pinned; blur and
# focusout beyond the ruled mouseup and window blur are not
# pinned either.
#
# Ryan rulings 19 Dec 2026, ticket comment 7871379131:
# handover is provisional, never saved - a closing fetch
# handed over that later rejects, or answers without the
# saved acknowledgement, while the page stands or is restored
# clears the carrier, leaves the disk unknown, tells the user,
# releases the share on settle and the next autosave or close
# re-sends the whole edit; both faces are pinned below.
# Rescue-masking and bridge origin stripping are dropped, not
# residuals; focusout and element blur beyond window blur are
# out; Pages.pod is Tim's gate before merge. Proof is the
# normal proof, all legs, DD_REQUIRE_NODE on, zero Node skips;
# the only standing skip is preview. Windows ARM64 has no
# Jenkins node and is not claimed.
#
# Maya delta corrections, 19 Dec 2026, on her NOT PASS at
# 2e69938f06f9: words read for meaning in honest families, never
# one invented string - unknown or not confirmed, never saved,
# never refused on a lost answer, leaks judged by the actual
# route, page, typed markers and runs and every secret-like
# value the fixture serves (no token field is served today, and
# any that appears stands in that list live); a banner or status
# notice counts as words exactly as an alert does. Handover
# gains the loaded-text twin, carrier clearing through a whole
# freeze, restore and silent close, the close directly after the
# rejection, and saved as 0 and a wrong-page ack beside the
# rejection and the HTML 200. The frozen flights move the
# generation provably first, a late probe ack discarded beside
# the standing flight, before the bound is judged. The large
# close asserts the warned snapshot at the warning itself,
# before any pagehide, and both restore faces, acked silent and
# unanswered owed. Harness: a beacon queued by the stub is never
# saved, the real app ack bridged whole judges it; ordered
# markers, instruction and mode fields and the urlencoded
# content type on every carrier, the exact same-origin path with
# a query string tolerated, cross-origin never stripped and
# never acked, the submit method read live, every beacon attempt
# recorded throwing ones included, response json and clone
# beside text, one total bridge bound, the late-landing premise
# and the loaded second body asserted whole. Limits named: a
# carrier record cleared at the rejection and one cleared by the
# ack that follows it leave the same observable page, and the
# restore cell judges that page; word families are broad but a
# wording outside every family still reds for a human to judge.
#
# Red record, product head 59830558c96d (the branch base; the
# branch is test-only past it, so no pin head stands in the
# product's place), 60 cells, exact plan, 1 named skip (preview
# unreachable), 25 red, two whole runs identical: 5 the abort
# timeout words claim the edit could not be saved, no unknown;
# 8 no-Abort race timer absent, no words at 30s; 9 no second
# 40KiB fetch after the bound; 10 same text never retries; 11
# and 12 the late landing, no bound words and the newer edit
# only leaving when the hung fetch landed; 13 loaded text
# dropped as saved; 19 and 20 beacon hold undecayed at 120,000;
# 22 and 23 the frozen closing carrier the same; 25 the first of
# two holds undecayed beside the live flight; 31 frozen no-Abort
# flight never settles across the provably moved generation; 32
# Play mouseup clears nothing; 33 Save mouseup the same; 35
# window blur clears nothing; 39 sendBeacon throw escapes
# pagehide; 41 a carrier recorded though nothing was handed
# over; 45, 47, 49 and 51 the four handover faces - rejection,
# HTML 200, saved 0, wrong page - no words and the share still
# held; 52 the loaded twin, no unknown words; 54 the close
# directly after the rejection, no words and no keepalive; 60
# that throw in the page script. Every other cell green,
# controls and premises included: both generation premises, all
# four handover premises, carrier clearing as the restore leaves
# it today, the large close at the warning and both its restore
# faces, every carrier whole at the exact route.
#
# Composition seam pin, 19 Dec 2026 (June hostile at b1715df5f,
# cells 61-68, appended so the standing record above keeps its
# numbers): ddClosingAckStands claims the acknowledgement
# required whole exactly as the autosave requires it, but master
# past this branch's base also requires ddAckContentTypeStands
# on the autosave (issue 630 - application/json whole, never a
# prefix, no header is no name) and the closing judge does not.
# At composition a genuine saved-1 ack body under text/html,
# with no header, or under application/jsonx would be believed
# as a closing ack - share released, no unknown words - while
# 630 ruled that name is never a save. The pin is written
# pre-compose over b1715df5f and reds there too, for the same
# reason: this branch's closing judge never reads the name at
# all, so the words never come. The answer bridged is genuine
# whole in every face, disk really written, only the presented
# content type relabelled; the genuine-name control beside them
# stands silent, so a fix doubting every closing ack reds. The
# fix owed in the compose is the autosave's own content type
# judge on the closing seat, or Ryan ruling closing exempt in
# writing.
#
# 627 composition de-stale, 19 Dec 2026 (cells 11, 12, 69, 70):
# cells 11 and 12 were written when a hung older fetch landing
# after a newer edit acked was itself acked by the real app, so
# their premise counted two accepted fetches and a real ack on
# the hung carrier. Issue 627 ordering refuses exactly that
# carrier - stale base, 409, conflict named, saved 0 - and a
# late ack after a newer ack is no longer reachable without
# spelling a synthetic acknowledgement, which this harness
# never does. The premise now pins that refusal exact, never a
# bare 409, and every client silence beside it stands unchanged.
# That alone would lose bite: the given-up guard sits before the
# status is judged and the race has already settled, so a late
# refusal has no client side effect to catch. Cells 69 and 70,
# appended so the records above keep their numbers, stage the
# reachable late ack instead - no newer save stands, so the real
# app acks the hung text whole past the bound - and judge it
# unbelieved: the same text blurred again must leave whole
# again, where a believed late ack would drop it as saved.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET ();
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);
use Test::More tests => 70;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform qw(command_in_path_direct);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Node discovery through the shared Platform resolver (633):
# direct, so a Windows leg gets node.exe itself, never an
# extensionless file a list spawn cannot run, and the cwd is
# never searched (File::Spec::Win32::path prepends '.'; the
# hand-rolled search this replaces carried that hazard).
my $NODE = command_in_path_direct('node');
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the editor cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !$NODE;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store, sessions => $sessions );

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

# The real-ack bridge, t/1191's shape cut down: the exact wire
# bytes the vm encoded are served by this very app object over a
# loopback socket while node runs beside it, redirects followed
# as a browser follows them. Nothing here decides saved.
sub _run_driver {
    my ( $driver_text, $script_text, $spec ) = @_;
    my $listen = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 16, ReuseAddr => 1,
    ) or die "bridge listen: $!";
    my $port = $listen->sockport;
    require IO::Select;
    my $serve_one = sub {
        my ($client) = @_;
        # Bounded reads (Maya pin attack, 19 Dec 2026): a stuck
        # bridge client reds the driver cell, never hangs the leg.
        my $readable = IO::Select->new($client);
        # One total bound for the whole bridge request, head and
        # body together (Maya delta, 19 Dec 2026): per-read bounds
        # alone let a client dripping a byte at a time stand for
        # ever inside the driver bound.
        my $bridge_deadline = time() + 10;
        my $can_read_total = sub {
            my $left = $bridge_deadline - time();
            return $left > 0 && $readable->can_read($left);
        };
        my $head = '';
        while ( $head !~ /\r\n\r\n/ ) {
            last if !$can_read_total->();
            my $got = sysread( $client, my $chunk, 8192 );
            last if !$got;
            $head .= $chunk;
        }
        my ( $headers, $body ) = split /\r\n\r\n/, $head, 2;
        $body //= '';
        my ($length) = ( $headers // '' ) =~ /content-length:\s*(\d+)/i;
        while ( length($body) < ( $length // 0 ) && length($body) <= 2097152 ) {
            last if !$can_read_total->();
            my $got = sysread( $client, my $chunk, 65536 );
            last if !$got;
            $body .= $chunk;
        }
        my $ask  = eval { JSON::PP->new->decode($body) } || {};
        my $wire = decode_base64( $ask->{body_b64} // '' );
        my $destination = $ask->{url} // '/';
        # Origin is never stripped into an acknowledgement: only
        # the exact origin the form itself was served on (path
        # only today) may be bridged. A cross-origin or
        # protocol-relative carrier answers 403 with no ack, as
        # CORS leaves it, so it can never green as saved.
        my ($served_origin) = ( $spec->{form_action} // '' ) =~ m{\A(https?://[^/]+)};
        if ( defined $served_origin && $destination =~ m{\A\Q$served_origin\E(/.*)\z}s ) {
            $destination = $1;
        }
        elsif ( $destination =~ m{\A(?:[A-Za-z][A-Za-z0-9+.-]*:)?//} ) {
            $destination = '/__pin631_cross_origin_never_acked__';
        }
        my $method = $ask->{method} || 'GET';
        my ( $status, $type, $answer, $redirected ) = ( 500, 'text/plain', 'bridge: no answer', 0 );
        for my $hop ( 1 .. 6 ) {
            my ( $path, $query ) = split /\?/, $destination, 2;
            my $r = eval {
                $app->handle(
                    path => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method => $method,
                    ( $method eq 'GET' ? () : ( body => $wire ) ),
                    remote_addr => '127.0.0.1',
                    headers     => {
                        host           => '127.0.0.1',
                        'content-type' => $ask->{contentType} // '',
                        'Content-Type' => $ask->{contentType} // '',
                    },
                );
            };
            if ( !$r ) { $answer = "bridge: the app died: $@"; last }
            ( $status, $type, $answer ) = ( $r->[0], $r->[1], _drain( $r->[2] ) // '' );
            my $location = ( $r->[3] || {} )->{Location};
            last if $status !~ /\A30[12378]\z/ || !$location || $location =~ m{\Ahttps?://};
            $destination = $location;
            $method      = 'GET';
            $redirected  = 1;
        }
        my $json = JSON::PP->new->encode( {
            status => $status + 0, contentType => $type,
            body_b64 => encode_base64( $answer, '' ),
            url => $destination, redirected => $redirected,
        } );
        print {$client} "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
          . length($json) . "\r\nConnection: close\r\n\r\n" . $json;
        close $client;
    };
    my $dir = tempdir( CLEANUP => 1 );
    my $write = sub {
        my ( $name, $content ) = @_;
        my $path = File::Spec->catfile( $dir, $name );
        open my $fh, '>', $path or die "write $path: $!";
        binmode $fh;
        print {$fh} $content;
        close $fh or die "close $path: $!";
        return $path;
    };
    my $out_path = File::Spec->catfile( $dir, 'node-out.txt' );
    my $err_path = File::Spec->catfile( $dir, 'node-err.txt' );
    open my $out_fh, '>', $out_path or die "write $out_path: $!";
    open my $err_fh, '>', $err_path or die "write $err_path: $!";
    require IPC::Open3;
    require POSIX;
    my $pid = IPC::Open3::open3( my $node_in, '>&' . fileno($out_fh), '>&' . fileno($err_fh),
        $NODE, $write->( 'driver.js', $driver_text ), $write->( 'editor.js', $script_text ),
        $write->( 'spec.json', JSON::PP->new->encode( { %$spec, bridge_port => $port } ) ) );
    close $node_in;
    my $select = IO::Select->new($listen);
    my $exit;
    # The whole driver is bounded: a page script that hangs a
    # handler, a bridge that never answers or a timer that spins
    # past the advance guard is killed and reported as a red
    # driver cell with the reason, never a hung proof leg.
    my $deadline = time() + 90;
    my $timed_out = 0;
    while (1) {
        if ( $select->can_read(0.05) ) {
            my $client = $listen->accept;
            $serve_one->($client) if $client;
        }
        my $done = waitpid( $pid, POSIX::WNOHANG() );
        if ( $done == $pid || $done == -1 ) { $exit = $?; last }
        if ( time() >= $deadline ) {
            $timed_out = 1;
            kill 'KILL', $pid;
            waitpid( $pid, 0 );
            $exit = -1;
            last;
        }
    }
    close $listen;
    close $out_fh;
    close $err_fh;
    my $slurp = sub {
        my ($path) = @_;
        open my $fh, '<', $path or die "read $path: $!";
        binmode $fh;
        my $content = do { local $/; <$fh> };
        close $fh;
        return $content // '';
    };
    return ( $slurp->($out_path),
        ( $timed_out ? 'driver bound: node killed at 90 seconds, a hang is a red cell. ' : '' )
          . $slurp->($err_path),
        $exit );
}

my $sep = ':' . ( '-' x 80 ) . ':';
$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Pin631\n$sep\nBOOKMARK: pin631\n$sep\nHTML: <p>old-631</p>\n" ) );
my $edit = $app->handle(
    path => '/app/pin631/edit', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
my $html = _drain( $edit->[2] );
is( $edit->[0], 200, 'setup: the real editor serves for the saved page' );
my ($script) = grep { /ddPlayButton/ } ( $html =~ /<script>(.*?)<\/script>/gs );
ok( defined $script && $script =~ /focusout/,
    'setup: the served editor script is extracted whole, focusout wiring included' );
my ( $form_attrs, $form_html ) = $html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
my ($form_action) = ( $form_attrs // '' ) =~ /\baction="([^"]*)"/;
my ($form_method) = ( $form_attrs // '' ) =~ /\bmethod="([^"]*)"/;
my ($play_attrs)  = $html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
my ($play_url)    = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
$play_url //= '';
my $has_preview = $html =~ /id="editor-preview-button"/ ? 1 : 0;
my @inputs;
while ( ( $form_html // '' ) =~ /<input([^>]*)>/g ) {
    my $attrs = $1;
    my %input = map { $_ => ( ( $attrs =~ /\b$_="([^"]*)"/ )[0] // '' ) } qw(id name value type);
    push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
}
# Actual secret-like values in the fixture, by value and never
# by banned name (Maya delta): every hidden input value and any
# token, csrf, auth or secret attribute the real page serves.
# No token field is served today; if one ever is, its real value
# stands here live, so an alert leaking it in any spelling that
# carries the value reds however it avoids the word token.
my @fixture_secrets;
while ( $html =~ /<input([^>]*)>/g ) {
    my $attrs = $1;
    next if $attrs !~ /\btype="hidden"/i;
    my ($value) = $attrs =~ /\bvalue="([^"]*)"/;
    push @fixture_secrets, $value if defined $value && length($value) >= 8;
}
while ( $html =~ /\b[\w-]*(?:token|csrf|secret|auth)[\w-]*="([^"]{8,})"/gi ) {
    push @fixture_secrets, $1;
}
push @fixture_secrets, grep { length($_) >= 8 } map { $_->{value} } @inputs;
{ my %seen; @fixture_secrets = grep { !$seen{$_}++ } @fixture_secrets; }
# Block loading needs a full DOM and is not under test; remove
# only those two load lines, keep every handler the page ships.
my $wiring = $script // '';
$wiring =~ s/^ddSource\.value = .*;$//m;
$wiring =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;

my $driver = <<'JS';
'use strict';
const fs = require('fs');
const vm = require('vm');
const http = require('http');
const script = fs.readFileSync(process.argv[2], 'utf8');
const spec = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'));
const PLAY_URL = spec.play_url || '';
const FORM_ACTION = spec.form_action || '';
const LOADED = 'TITLE: Pin631';

async function scenario(name) {
  const out = { submits: [], fetches: [], beacons: [], navigations: [],
    alerts: [], errors: [], snaps: {} };
  let now = 0, seq = 0, carrierSeq = 0;
  const bridgePending = new Set();
  function bridgeRequest(method, url, body, contentType) {
    // Cross-origin is never bridged into the real ack: the page
    // was served path-only (or on the form's own origin), and a
    // carrier naming any other origin rejects as CORS leaves it.
    const servedOrigin = (FORM_ACTION.match(/^https?:\/\/[^/]+/) || [])[0] || '';
    if (/^(?:[A-Za-z][A-Za-z0-9+.-]*:)?\/\//.test(String(url))
        && !(servedOrigin && String(url).startsWith(servedOrigin + '/')))
      return Promise.reject(new TypeError('cross-origin carrier, no acknowledgement'));
    const ask = JSON.stringify({ method, url: String(url),
      body_b64: Buffer.from(body || '', 'utf8').toString('base64'),
      contentType: contentType || '' });
    const promise = new Promise((resolve, reject) => {
      const req = http.request({ host: '127.0.0.1', port: spec.bridge_port, path: '/', method: 'POST',
        headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(ask) } }, res => {
        const chunks = [];
        res.on('data', c => chunks.push(c));
        res.on('end', () => {
          try { const a = JSON.parse(Buffer.concat(chunks).toString('utf8'));
            a.body = Buffer.from(a.body_b64 || '', 'base64').toString('utf8'); resolve(a); }
          catch (e) { reject(e); }
        });
      });
      req.setTimeout(10000, () => req.destroy(new Error('bridge bound: no answer in 10s')));
      req.on('error', reject);
      req.end(ask);
    });
    bridgePending.add(promise);
    promise.then(() => bridgePending.delete(promise), () => bridgePending.delete(promise));
    return promise;
  }
  const timers = new Map();
  function setTimeoutStub(fn, ms) { const id = ++seq; timers.set(id, { fn, due: now + (ms || 0) }); return id; }
  function clearTimeoutStub(id) { timers.delete(id); }
  function setIntervalStub(fn, ms) { const id = ++seq;
    const every = Math.max(1, ms || 0);
    timers.set(id, { fn, due: now + every, every }); return id; }
  const epoch = Date.now();
  class VirtualDate extends Date {
    constructor(...args) { super(...(args.length ? args : [epoch + now])); }
    static now() { return epoch + now; }
  }
  async function settle() {
    for (;;) {
      for (let i = 0; i < 5; i++) await Promise.resolve();
      if (!bridgePending.size) return;
      await Promise.allSettled(Array.from(bridgePending));
    }
  }
  async function advance(ms) {
    const end = now + ms;
    let firings = 0;
    for (;;) {
      // Spin guard: a 1ms interval under a ten minute advance
      // would fire 600,000 times and hang the leg. 20,000
      // firings in one advance is past any honest bound timer
      // (a one second interval fires 600); past it the guard
      // records an error, so the no-throw cell reds in words.
      if (++firings > 20000) { out.errors.push('timer spin guard: over 20000 firings in one advance'); break; }
      let next = null;
      for (const [id, t] of timers) if (t.due <= end && (!next || t.due < next.t.due)) next = { id, t };
      if (!next) break;
      if (next.t.every) next.t.due += next.t.every; else timers.delete(next.id);
      now = Math.max(now, next.t.due - (next.t.every || 0));
      try { next.t.fn(); } catch (e) { out.errors.push(String(e)); }
      await settle();
    }
    now = end; await settle();
  }

  class El {
    constructor(id) {
      this.id = id || ''; this.listeners = {}; this.dataset = {}; this.style = {};
      this.attrs = {}; this.children = []; this.value = ''; this.disabled = false;
      this._text = '';
      const classes = new Set();
      this.classList = { add: c => classes.add(c), remove: c => classes.delete(c),
        contains: c => classes.has(c),
        toggle: c => classes.has(c) ? classes.delete(c) : classes.add(c) };
    }
    get textContent() { return this._text; }
    set textContent(v) {
      this._text = String(v);
      // Words told in a banner or status notice count exactly as
      // an alert does: a correct fix choosing a banner over
      // window.alert must not false-red for the channel alone.
      if (this._text && ((this.attrs && /^(status|alert)$/.test(this.attrs.role || ''))
          || /notice|banner|warning/i.test(String(this.className || ''))))
        out.alerts.push(this._text);
    }
    get innerHTML() { return this._text; }
    set innerHTML(v) { this._text = String(v).replace(/<[^>]*>/g, ' '); }
    addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); }
    removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter(f => f !== fn); }
    setAttribute(k, v) { this.attrs[k] = String(v); }
    getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
    removeAttribute(k) { delete this.attrs[k]; }
    appendChild(c) { this.children.push(c); c.parentNode = this; return c; }
    insertBefore(c, ref) { const i = this.children.indexOf(ref);
      if (i < 0) return this.appendChild(c);
      this.children.splice(i, 0, c); c.parentNode = this; return c; }
    remove() { if (this.parentNode) this.parentNode.children =
      this.parentNode.children.filter(child => child !== this); }
    focus() { document.activeElement = this; }
    blur() {}
    contains(el) { return el === this || this.children.includes(el); }
    setSelectionRange() {}
    querySelectorAll() { return []; }
    querySelector() { return null; }
    click() { dispatch(this, 'click', {}); }
  }
  function dispatch(el, type, ev) {
    ev = Object.assign({ type, target: el, currentTarget: el,
      preventDefault() { this.defaultPrevented = true; },
      stopPropagation() { this._stopped = true; } }, ev || {});
    // Bubbling, as a browser does it: the target, then document,
    // then window, unless stopped. A correct document mouseup
    // must pass exactly as a window one does - the first cut
    // dispatched to one node only and would have false-redded it.
    const chain = [el];
    if (typeof document !== 'undefined' && el !== document && el !== window) chain.push(document);
    if (typeof window !== 'undefined' && el !== window) chain.push(window);
    for (const node of chain) {
      if (ev._stopped) break;
      ev.currentTarget = node;
      for (const fn of ((node.listeners || {})[type] || []).slice()) {
        try { fn.call(node, ev); } catch (e) { out.errors.push(type + ': ' + e); } }
    }
    return ev;
  }

  const form = new El('instruction-form');
  form.action = FORM_ACTION; form.method = spec.form_method || 'get';
  const source = new El('instruction-source');
  const mode = new El('instruction-mode'); mode.value = 'edit';
  const blocks = new El('instruction-blocks');
  const editor = new El('');
  editor.value = LOADED;
  const block = new El('');
  block.querySelector = sel => sel.includes('instruction-block-editor') ? editor : null;
  blocks.querySelectorAll = sel => sel.includes('editor-block') ? [block] : [];
  form.contains = el => el === form || el === editor || el === source || el === blocks || el === block;
  const play = new El('play-button');
  if (PLAY_URL) { play.dataset.playUrl = PLAY_URL; play.attrs['data-play-url'] = PLAY_URL; }
  const save = new El('editor-save-button');
  const preview = spec.has_preview ? new El('editor-preview-button') : null;
  const byId = { 'instruction-form': form, 'instruction-source': source, 'instruction-mode': mode,
    'instruction-blocks': blocks, 'play-button': play, 'editor-save-button': save };
  if (preview) byId['editor-preview-button'] = preview;
  mode.name = 'mode'; source.name = 'instruction';
  for (const input of (spec.inputs || [])) {
    const el = new El(input.id || '');
    el.name = input.name || ''; el.value = input.value || ''; el.type = input.type || '';
    form.appendChild(el);
    if (input.id) byId[input.id] = el;
  }
  function formFields() {
    const fields = { mode: mode.value, instruction: source.value };
    for (const el of form.children) if (el.name) fields[el.name] = String(el.value == null ? '' : el.value);
    return fields;
  }
  form.querySelector = sel => {
    const nm = (sel.match(/\[name=["']?([^"'\]]+)/) || [])[1];
    if (nm) return form.children.find(el => el.name === nm)
      || (nm === 'mode' ? mode : nm === 'instruction' ? source : null);
    return null;
  };
  form.submit = () => {
    // The wire a browser would send, fields encoded whole -
    // never the DOM instruction judged in its place.
    const params = new URLSearchParams();
    for (const [k, v] of Object.entries(formFields())) params.append(k, String(v));
    const body = params.toString();
    // The method the form stands at when it submits, read live,
    // never a hardcoded POST a changed form would green under.
    out.submits.push({ n: ++carrierSeq, url: String(form.action),
      method: String(form.method || 'get').toUpperCase(),
      contentType: 'application/x-www-form-urlencoded',
      body, bytes: Buffer.byteLength(body, 'utf8'), at: now });
  };
  form.requestSubmit = () => { const ev = dispatch(form, 'submit', {}); if (!ev.defaultPrevented) form.submit(); };
  const document = { activeElement: null, body: new El('body'), listeners: {},
    visibilityState: 'visible', hidden: false,
    getElementById: id => byId[id] || null,
    createElement: () => new El(''),
    querySelector: () => null, querySelectorAll: () => [],
    addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); },
    removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter(f => f !== fn); } };
  const location = { _href: FORM_ACTION,
    get href() { return this._href; },
    set href(v) { this._href = String(v); out.navigations.push(String(v)); },
    assign(v) { out.navigations.push(String(v)); }, replace(v) { out.navigations.push(String(v)); } };
  class FormDataStub {
    constructor(from) { this.pairs = [];
      if (from === form) for (const [k, v] of Object.entries(formFields())) this.pairs.push([k, String(v)]); }
    append(k, v) { this.pairs.push([String(k), String(v)]); }
    forEach(fn) { for (const [k, v] of this.pairs) fn(v, k, this); }
    [Symbol.iterator]() { return this.pairs.map(p => p.slice())[Symbol.iterator](); }
  }
  class BlobStub {
    constructor(parts, opts) { this.parts = (parts || []).map(String); this.type = (opts && opts.type) || ''; }
    get size() { return this.parts.join('').length; }
  }
  function wireEncode(data) {
    if (data == null) return { body: '', contentType: '' };
    if (data instanceof URLSearchParams)
      return { body: data.toString(), contentType: 'application/x-www-form-urlencoded;charset=UTF-8' };
    if (data instanceof BlobStub) return { body: data.parts.join(''), contentType: data.type };
    if (data instanceof FormDataStub) {
      const boundary = '----Pin631FormBoundary';
      return { body: data.pairs.map(([k, v]) => '--' + boundary
          + '\r\nContent-Disposition: form-data; name="' + k + '"\r\n\r\n' + v + '\r\n').join('')
          + '--' + boundary + '--\r\n',
        contentType: 'multipart/form-data; boundary=' + boundary };
    }
    return { body: String(data), contentType: 'text/plain;charset=UTF-8' };
  }

  // Fault plans, labelled. Success is only ever the bridge.
  let keepaliveInFlight = 0;
  let fetchQueue = [];        // 'ok' | '500' | '409' | 'reject' | 'sync_throw' | 'hold'
  let beaconPlan = 'ok';      // 'ok' | 'false' | 'throw'
  const held = [];
  class AbortControllerStub {
    constructor() {
      const listeners = [];
      this.signal = { aborted: false,
        addEventListener(type, fn) { if (type === 'abort') listeners.push(fn); },
        removeEventListener() {} };
      this._listeners = listeners;
    }
    abort() { this.signal.aborted = true; for (const fn of this._listeners.splice(0)) fn(); }
  }
  // A whole response face: text, json and clone alike, so a
  // correct fix reading response.json() or cloning first never
  // false-reds on a harness that only spelled text().
  function responseFace(status, url, redirected, contentType, bodyText) {
    return { ok: status >= 200 && status < 300, status, url: String(url),
      redirected: !!redirected,
      headers: { get: name => /^content-type$/i.test(String(name)) ? contentType : null },
      text: () => Promise.resolve(bodyText),
      json: () => { try { return Promise.resolve(JSON.parse(bodyText)); }
        catch (e) { return Promise.reject(e); } },
      clone: () => responseFace(status, url, redirected, contentType, bodyText) };
  }
  function headerContentType(opts) {
    const h = opts && opts.headers;
    if (!h) return '';
    if (typeof h.get === 'function') return h.get('Content-Type') || '';
    if (Array.isArray(h)) { const pair = h.find(x => /^content-type$/i.test(String(x[0])));
      return pair ? String(pair[1]) : ''; }
    for (const k of Object.keys(h)) if (/^content-type$/i.test(k)) return String(h[k]);
    return '';
  }
  const fetchStub = (url, opts) => {
    const wire = wireEncode(opts && opts.body);
    if (headerContentType(opts)) wire.contentType = headerContentType(opts);
    const bytes = Buffer.byteLength(wire.body, 'utf8');
    const planned = fetchQueue.length ? fetchQueue.shift() : 'ok';
    // Wire bytes whole, no cap and no DOM copy: a truncated
    // 40KiB body must be visible to the end marker and the
    // byte count. A held fetch is handed over, never accepted:
    // acceptance is the real saved ack, judged in Perl.
    const record = { n: ++carrierSeq, url: String(url), method: (opts && opts.method) || 'GET',
      body: wire.body, bytes, contentType: wire.contentType,
      keepalive: !!(opts && opts.keepalive),
      accepted: 0, outcome: planned, at: now };
    out.fetches.push(record);
    if (planned === 'sync_throw') { record.accepted = 0; throw new TypeError('fetch threw where it stood'); }
    if (record.keepalive && keepaliveInFlight + bytes > 65536) {
      record.accepted = 0; record.outcome = 'keepalive-quota';
      const refused = Promise.reject(new TypeError('keepalive bodies over the cumulative 64KiB quota'));
      refused.catch(() => {});
      return refused;
    }
    if (record.keepalive) keepaliveInFlight += bytes;
    let settled = false;
    const answer = new Promise((resolveAnswer, rejectAnswer) => {
      const finish = outcome => {
        if (settled) return;
        settled = true;
        let released = false;
        const releaseQuota = () => { if (!released) { released = true;
          if (record.keepalive) keepaliveInFlight -= bytes; } };
        const resolve = v => { releaseQuota(); resolveAnswer(v); };
        const reject = e => { releaseQuota(); rejectAnswer(e); };
        record.outcome = outcome;
        if (outcome === 'reject' || outcome === 'aborted') {
          record.accepted = 0;
          const error = new TypeError(outcome === 'aborted' ? 'The operation was aborted' : 'Failed to fetch');
          if (outcome === 'aborted') error.name = 'AbortError';
          reject(error); return;
        }
        if (outcome === 'noack' || outcome === 'savedzero' || outcome === 'wrongid') {
          // 200s carrying no saved acknowledgement for this edit:
          // a stale editor page, saved as the number 0, and a
          // saved ack naming another page whole (the instruction
          // names no BOOKMARK, so the editor route names the page
          // owed). None is a save this page may trust.
          record.accepted = 0;
          if (outcome === 'noack')
            resolve(responseFace(200, url, false, 'text/html; charset=utf-8',
              '<html><body>editor</body></html>'));
          else if (outcome === 'savedzero')
            resolve(responseFace(200, url, false, 'application/json',
              JSON.stringify({ saved: 0, id: spec.page_id,
                play_url: '/app/' + spec.page_id })));
          else
            resolve(responseFace(200, url, false, 'application/json',
              JSON.stringify({ saved: 1, id: 'other631', play_url: '/app/other631' })));
          return;
        }
        if (outcome === '500' || outcome === '409') {
          record.accepted = 0;
          resolve(responseFace(Number(outcome), url, false,
            'text/plain; charset=utf-8', 'save failed'));
          return;
        }
        // Composition seam fault injection (631 hostile, 19 Dec
        // 2026): the genuine bridged answer whole - real ack
        // body, real status, the disk really written - presented
        // under a wrong name, no name, or a prefix name. Only
        // the presented content type differs, so a closing judge
        // believing the body alone is the one thing that can red;
        // no ack is spelled by hand here either.
        const relabel = { ackhtml: 'text/html; charset=utf-8',
          acknoheader: null, ackjsonx: 'application/jsonx' };
        bridgeRequest(record.method, url, wire.body, wire.contentType).then(a => {
          record.answerStatus = a.status;
          record.redirected = a.redirected ? 1 : 0;
          let ack = null; try { ack = JSON.parse(a.body); } catch (e) {}
          record.ack = ack && typeof ack === 'object'
            ? { saved: ack.saved, id: ack.id, play_url: ack.play_url, conflict: ack.conflict } : null;
          record.genuineContentType = a.contentType || null;
          record.answerContentType = outcome in relabel
            ? relabel[outcome] : (a.contentType || null);
          record.accepted = !(outcome in relabel) && a.status === 200
            && !a.redirected && ack && ack.saved === 1 ? 1 : 0;
          resolve(responseFace(a.status, a.url, a.redirected,
            record.answerContentType, a.body));
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
      };
      const signal = opts && opts.signal;
      if (signal) {
        if (signal.aborted) { finish('aborted'); return; }
        if (typeof signal.addEventListener === 'function')
          signal.addEventListener('abort', () => finish('aborted'));
      }
      if (planned === 'hold') held.push(() => finish('ok'));
      else if (planned.startsWith('hold_')) held.push(() => finish(planned.slice(5)));
      else finish(planned);
    });
    // A browser never kills the page over an unhandled rejection;
    // Node would kill the driver. This guard answers nothing -
    // every handler the page attaches still sees the rejection.
    answer.catch(() => {});
    return answer;
  };
  const navigator = { sendBeacon(url, data) {
    // Every attempt stands recorded, throwing and refused ones
    // included: an intent or close cell counting fetches alone
    // must never miss a beacon that left beside them. Accepted
    // here is only the browser stub queueing it inside quota;
    // saved is judged in Perl as the real app ack on the record.
    const wire = wireEncode(data);
    const bytes = Buffer.byteLength(wire.body, 'utf8');
    const accepted = beaconPlan === 'ok' && keepaliveInFlight + bytes <= 65536 ? 1 : 0;
    const record = { n: ++carrierSeq, url: String(url), method: 'POST', body: wire.body, bytes,
      contentType: wire.contentType, outcome: beaconPlan, accepted, at: now };
    out.beacons.push(record);
    if (beaconPlan === 'throw') throw new TypeError('sendBeacon threw where it stood');
    if (accepted) {
      keepaliveInFlight += bytes;
      // A queued beacon reaches the real app whole, and the
      // browser share is freed once it is sent - what stands
      // past that is the page's own accounting, the thing judged.
      bridgeRequest('POST', url, wire.body, wire.contentType).then(a => {
        record.answerStatus = a.status;
        let ack = null; try { ack = JSON.parse(a.body); } catch (e) {}
        record.ack = ack && typeof ack === 'object'
          ? { saved: ack.saved, id: ack.id, play_url: ack.play_url, conflict: ack.conflict } : null;
        keepaliveInFlight -= bytes;
      }, () => { keepaliveInFlight -= bytes; });
    }
    return !!accepted;
  } };
  const window = { setTimeout: setTimeoutStub, clearTimeout: clearTimeoutStub, listeners: {},
    addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); },
    removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter(f => f !== fn); },
    setInterval: setIntervalStub, clearInterval: clearTimeoutStub,
    location, document, navigator, fetch: fetchStub,
    alert: m => out.alerts.push(String(m)),
    confirm: m => { out.alerts.push(String(m)); return true; } };
  const ctx = { document, window, location, console, fetch: fetchStub, FormData: FormDataStub,
    Blob: BlobStub, setTimeout: setTimeoutStub, clearTimeout: clearTimeoutStub,
    setInterval: setIntervalStub, clearInterval: clearTimeoutStub,
    Date: VirtualDate, performance: { now: () => now },
    requestAnimationFrame: fn => setTimeoutStub(fn, 16), alert: window.alert,
    URL, URLSearchParams, navigator };
  // A browser with no AbortController carries no such name at
  // all, window included - not a name standing undefined by hand.
  if (!name.includes('no_abort')) { ctx.AbortController = AbortControllerStub;
    window.AbortController = AbortControllerStub; }
  window.window = window;
  vm.createContext(ctx);
  vm.runInContext(script, ctx, { timeout: 5000 });

  function typeText(value) {
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    editor.value = value;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
  }
  async function blur(ms) {
    document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
    dispatch(editor, 'blur', { relatedTarget: document.body });
    await advance(ms == null ? 1000 : ms);
  }
  function pressIntent(events, button) {
    button = button || play;
    for (const type of events) dispatch(button, type, { button: 0, pointerId: 1 });
    document.activeElement = button;
    dispatch(form, 'focusout', { relatedTarget: button, target: editor });
  }
  function beforeUnload() {
    const ev = dispatch(window, 'beforeunload', {});
    return { warned: ev.defaultPrevented ? 1 : 0, words: String(ev.returnValue || '') };
  }
  function snap(key) {
    out.snaps[key] = { at: now, fetches: out.fetches.length, beacons: out.beacons.length,
      submits: out.submits.length, alerts: out.alerts.length,
      navigations: out.navigations.length, errors: out.errors.length,
      acceptedFetches: out.fetches.filter(r => r.accepted).length };
  }
  // Start and end markers with the run between them, so a body
  // truncated anywhere fails on the wire, never greens on a
  // marker that stood at the front.
  const big = (marker, ch, n) => 'TITLE: Pin631 ' + marker + '-start '
    + ch.repeat(n) + ' ' + marker + '-end';
  const A40 = big('first-631', 'x', 40000);
  const B40 = big('newer-631', 'y', 40000);

  if (name === 'timeout_abort_30s' || name === 'timeout_no_abort_30s') {
    // 40KiB hung, then 40KiB after the bound: an alert-only
    // timer that never settles the flight leaves the promise
    // standing and the share held, so no second fetch, or no
    // keepalive on it, can follow - settle is judged, not the
    // alert. Tiny texts leaked the share invisibly; these cannot.
    fetchQueue = ['hold'];
    typeText(A40);
    await blur(300);
    snap('posted');
    await advance(29999);
    snap('justBefore');
    await advance(1);
    snap('onBound');
    typeText(B40);
    await blur(1000);
  }
  else if (name === 'timeout_no_abort_retry' || name === 'timeout_no_abort_unknown'
      || name === 'timeout_no_abort_late'
      || name === 'timeout_no_abort_late_ack') {
    fetchQueue = ['hold'];
    typeText(big('hung-631', 'x', 10000));
    await blur(300);
    snap('posted');
    await advance(30000);
    snap('onBound');
    if (name === 'timeout_no_abort_unknown') {
      typeText(LOADED);
      await blur(1000);
    } else if (name === 'timeout_no_abort_retry') {
      await blur(1000);
    } else if (name === 'timeout_no_abort_late_ack') {
      // No newer save stands, so the hung fetch landing past the
      // bound is acked by the real app whole - the reachable late
      // ack once 627 refuses a stale one. Believed, it would mark
      // this text saved and the blur below would post nothing;
      // given up, the disk stands unknown to this page and the
      // same text leaves whole again.
      while (held.length) held.shift()();
      await settle(); await advance(1000);
      snap('lateAcked');
      await blur(1000);
    } else {
      // A newer edit between the timeout and the late landing,
      // so the two texts can be told apart: the newer edit acks,
      // then the hung fetch lands whole and late. Under 627 its
      // base is stale and the real app refuses it 409 with the
      // conflict named; the page, which gave it up at the bound,
      // alerts nothing over it and the close on the newer text
      // is silent.
      typeText(big('after-631', 'y', 10000));
      await blur(1000);
      snap('newerAcked');
      while (held.length) held.shift()();
      await settle(); await advance(1000);
      snap('lateLanded');
      dispatch(window, 'pagehide', { persisted: false });
      await settle(); await advance(500);
    }
  }
  else if (name === 'refused_control') {
    fetchQueue = ['409'];
    typeText(big('refused-631', 'x', 0));
    await blur(1000);
    snap('refused');
    await blur(1000);
  }
  else if (name === 'sync_throw_autosave') {
    fetchQueue = ['sync_throw'];
    typeText(big('throw-631', 'x', 0));
    await blur(1000);
    snap('thrown');
    await blur(1000);
  }
  else if (name === 'flight_release_success' || name === 'flight_release_failure') {
    if (name === 'flight_release_failure') fetchQueue = ['500'];
    typeText(A40);
    await blur(1000);
    snap('settled');
    typeText(B40);
    await blur(1000);
  }
  else if (name.startsWith('beacon_decay_') || name.startsWith('frozen_decay_')) {
    // The boundary itself, 119,999 against 120,000 from the
    // carrier: a hold stamped at the carrier or at the restore
    // stands at the same moment here, and a decay by timer, by
    // stamp comparison or by pruning on read is judged alike.
    const wait = name.endsWith('_119999') ? 119999 : 120000;
    if (name.startsWith('beacon_')) {
      typeText(A40);
      dispatch(window, 'pagehide', { persisted: true });
      await settle();
    } else {
      // The frozen closing carrier: beacon refused, the closing
      // fetch held with no timeout and no settle handler on it,
      // the page frozen and restored over it - the one hold that
      // can stand for the page life, and the one decay is owed for.
      beaconPlan = 'false';
      fetchQueue = ['hold'];
      typeText(A40);
      dispatch(window, 'pagehide', { persisted: true });
      await settle();
    }
    dispatch(window, 'pageshow', { persisted: true });
    snap('restored');
    typeText(B40);
    await advance(wait);
    out.closeProbe = beforeUnload();
    await settle();
    snap('probed');
    if (!out.closeProbe.warned) await blur(1000);
  }
  else if (name === 'decay_two_holds_flight') {
    // Two beacon holds of different ages beside a live flight,
    // the shapes a scalar or a zero-everything decay cannot
    // pass. 15KiB at 0, 15KiB at 60s; at 120s the first has
    // decayed and the second stands. A 15KiB flight then stands
    // live: held 30KiB whole. A 25KiB close fits (a scalar
    // refreshed by the second hold still counts 45KiB and
    // warns); a 40KiB close does not (a decay that zeroed every
    // hold counts the flight alone and stays silent).
    typeText(big('holdone-631', 'x', 15000));
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    dispatch(window, 'pageshow', { persisted: true });
    await advance(60000);
    typeText(big('holdtwo-631', 'y', 15000));
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    dispatch(window, 'pageshow', { persisted: true });
    await advance(60000);
    snap('aged');
    fetchQueue = ['hold'];
    typeText(big('flight-631', 'z', 15000));
    await blur(300);
    snap('flying');
    typeText(big('fits-631', 'q', 25000));
    out.fitsProbe = beforeUnload();
    await settle();
    typeText(big('over-631', 'w', 40000));
    out.overProbe = beforeUnload();
    await settle();
  }
  else if (name === 'frozen_flight_held') {
    fetchQueue = ['hold', 'hold'];
    typeText(A40);
    await blur(300);
    snap('posted');
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    dispatch(window, 'pageshow', { persisted: true });
    snap('restored');
    await advance(29999);
    typeText(B40);
    out.closeProbe = beforeUnload();
    await settle();
  }
  else if (name === 'frozen_flight_settled' || name === 'frozen_no_abort_flight') {
    // The generation is moved provably before the bound is judged
    // (Maya delta): a small probe flight is frozen and restored,
    // a 40KiB flight then stands, and the probe landing late is
    // discarded - a blur posts nothing beside the standing 40KiB
    // flight, which a restore that never bumped the generation
    // cannot show, its late ack clearing the standing promise
    // and the blur re-posting. The same restore handler, proven
    // to move the generation, then freezes the 40KiB flight
    // itself: its thirty second bound - abort, or the race timer
    // with no AbortController - settles it across that restore
    // and the settle releases the share. A release standing
    // after a generation return strands the share and reds.
    fetchQueue = ['hold', 'hold'];
    typeText(big('genprobe-631', 'x', 0));
    await blur(300);
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    dispatch(window, 'pageshow', { persisted: true });
    typeText(A40);
    await blur(300);
    snap('posted');
    held.shift()();
    await settle();
    await blur(1000);
    snap('generationMoved');
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    dispatch(window, 'pageshow', { persisted: true });
    snap('restored');
    // The 40KiB flight posted at 600; its bound stands at 30,600.
    await advance(29000);
    snap('settled');
    typeText(B40);
    out.closeProbe = beforeUnload();
    await settle();
    if (!out.closeProbe.warned) { fetchQueue = []; await blur(1000); }
  }
  else if (name === 'intent_mouseup' || name === 'intent_mouseup_save'
      || name === 'intent_mouseup_preview') {
    // A mouse with no pointer events, released off the button:
    // the mouseup lands on the body and bubbles through document
    // to window, so either honest home for the handler passes.
    const button = name === 'intent_mouseup_save' ? save
      : name === 'intent_mouseup_preview' ? preview : play;
    if (button) {
      typeText(big('mouse-631', 'x', 0));
      pressIntent(['mousedown'], button);
      await advance(1000);
      snap('heldPress');
      dispatch(document.body, 'mouseup', { button: 0 });
      await advance(3000);
    }
  }
  else if (name === 'intent_window_blur') {
    typeText(big('blur-631', 'x', 0));
    pressIntent(['pointerdown', 'mousedown']);
    await advance(1000);
    snap('heldPress');
    dispatch(window, 'blur', {});
    await advance(3000);
  }
  else if (name === 'intent_held_press') {
    // Events only, no watchdog: ten virtual minutes held, no
    // autosave under the press, and the click that finally lands
    // is exactly one render submit, no fetch beside it.
    typeText(big('held-631', 'x', 0));
    pressIntent(['pointerdown', 'mousedown']);
    await advance(600000);
    snap('heldPress');
    dispatch(document.body, 'pointerup', { button: 0, pointerId: 1 });
    dispatch(document.body, 'mouseup', { button: 0 });
    dispatch(play, 'click', {});
    await settle(); await advance(2000);
  }
  else if (name === 'intent_pointercancel_control') {
    typeText(big('cancel-631', 'x', 0));
    pressIntent(['pointerdown', 'mousedown']);
    await advance(1000);
    dispatch(window, 'pointercancel', {});
    await advance(3000);
  }
  else if (name === 'beacon_throw_fetch') {
    beaconPlan = 'throw';
    typeText(big('beacon-throw-631', 'x', 20000));
    dispatch(window, 'pagehide', { persisted: false });
    await settle(); await advance(1000);
  }
  else if (name === 'carrier_not_handed' || name === 'carrier_handed_control') {
    // Recorded only when handed over, judged by the restore, as
    // a pair: either half alone could pass on a page that doubts
    // everything or nothing. Both premises are asserted in Perl.
    if (name === 'carrier_not_handed') { beaconPlan = 'false'; fetchQueue = ['sync_throw']; }
    typeText(big('closing-631', 'x', 0));
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    snap('closed');
    dispatch(window, 'pageshow', { persisted: true });
    typeText(LOADED);
    dispatch(window, 'pagehide', { persisted: false });
    await settle(); await advance(1000);
  }
  else if (name === 'handover_reject' || name === 'handover_no_ack'
      || name === 'handover_saved_zero' || name === 'handover_wrong_id'
      || name === 'handover_loaded_probe' || name === 'handover_close_reject'
      || name === 'handover_ack_html' || name === 'handover_ack_no_header'
      || name === 'handover_ack_jsonx' || name === 'handover_ack_genuine') {
    // Ryan ruling 2, ticket comment 7871379131: handover is
    // provisional, never saved. The beacon is refused, the
    // closing fetch returns a promise without a synchronous
    // throw - handed over, 40KiB of quota held - the page is
    // frozen and restored over it, and only then the promise
    // rejects, or answers 200 with no saved acknowledgement.
    // The edit stands disk-unknown, never saved and never
    // refused, the user gets words, the share releases on
    // settle, and the next blur re-sends the same text whole
    // with keepalive: a share still held, a refusal remembered
    // against the text, or a generation check discarding the
    // answer across the restore each red. The close after that
    // ack is silent, no carrier doubt standing beside it.
    beaconPlan = 'false';
    fetchQueue = [name === 'handover_no_ack' ? 'hold_noack'
      : name === 'handover_saved_zero' ? 'hold_savedzero'
      : name === 'handover_wrong_id' ? 'hold_wrongid'
      : name === 'handover_ack_html' ? 'hold_ackhtml'
      : name === 'handover_ack_no_header' ? 'hold_acknoheader'
      : name === 'handover_ack_jsonx' ? 'hold_ackjsonx'
      : name === 'handover_ack_genuine' ? 'hold' : 'hold_reject'];
    typeText(big('handover-631', 'x', 40000));
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    snap('closed');
    dispatch(window, 'pageshow', { persisted: true });
    snap('restored');
    while (held.length) held.shift()();
    await settle(); await advance(1000);
    snap('settled');
    if (name === 'handover_close_reject') {
      // The close half of the ruling, directly after the
      // rejection with no autosave between: the next close
      // itself re-sends the whole edit, keepalive asked again
      // because the share released on settle.
      dispatch(window, 'pagehide', { persisted: false });
      await settle(); await advance(500);
    } else if (name === 'handover_loaded_probe') {
      // The loaded-text twin (Maya delta): re-sending the same
      // text proves dirty alone, never disk-unknown. The loaded
      // text typed back exact saving and acking proves the disk
      // stood unknown. Then a whole freeze, restore and close
      // on that acked text stands silent: a closing carrier
      // record never cleared on the rejection would doubt the
      // ack at the restore and carry the text again.
      typeText(LOADED);
      await blur(1000);
      snap('resent');
      dispatch(window, 'pagehide', { persisted: true });
      await settle();
      dispatch(window, 'pageshow', { persisted: true });
      dispatch(window, 'pagehide', { persisted: false });
      await settle(); await advance(500);
    } else {
      await blur(1000);
      snap('resent');
      dispatch(window, 'pagehide', { persisted: false });
      await settle(); await advance(500);
    }
  }
  else if (name === 'large_close_warning' || name === 'large_restore_acked'
      || name === 'large_restore_owed') {
    // Past the quota whole: warned in words, the save started as
    // an ordinary fetch while the page stands, its 80,000 byte
    // run and end marker on the wire at the exact route - an
    // empty fetch beside warning words reds - and no closing
    // carrier claimed. Behaviour only, ruled: no invented string.
    fetchQueue = ['hold'];
    typeText(big('large-631', 'x', 80000));
    out.closeProbe = beforeUnload();
    await settle();
    snap('warned');
    if (name === 'large_close_warning') {
      dispatch(window, 'pagehide', { persisted: false });
      await settle(); await advance(1000);
    } else if (name === 'large_restore_acked') {
      // No internal closing carrier, judged through a restore:
      // the warned fetch acks while frozen, and the restored
      // page closing on that acked text is silent. A carrier
      // recorded at the warning or the freeze would doubt the
      // ack at the restore and carry the large text again.
      dispatch(window, 'pagehide', { persisted: true });
      await settle();
      while (held.length) held.shift()();
      await settle();
      snap('acked');
      dispatch(window, 'pageshow', { persisted: true });
      dispatch(window, 'pagehide', { persisted: false });
      await settle(); await advance(500);
    } else {
      // The other restore face: the warned fetch never answers,
      // so the restored page owes the large edit whole again on
      // the next blur - no silent drop across the cache.
      dispatch(window, 'pagehide', { persisted: true });
      await settle();
      dispatch(window, 'pageshow', { persisted: true });
      snap('restored');
      await blur(1000);
    }
  }
  return out;
}

(async () => {
  const names = ['timeout_abort_30s', 'timeout_no_abort_30s',
    'timeout_no_abort_retry', 'timeout_no_abort_late', 'timeout_no_abort_unknown',
    'refused_control', 'sync_throw_autosave',
    'flight_release_success', 'flight_release_failure',
    'beacon_decay_119999', 'beacon_decay_120000',
    'frozen_decay_119999', 'frozen_decay_120000', 'decay_two_holds_flight',
    'frozen_flight_held', 'frozen_flight_settled', 'frozen_no_abort_flight',
    'intent_mouseup', 'intent_mouseup_save', 'intent_mouseup_preview',
    'intent_window_blur', 'intent_held_press',
    'intent_pointercancel_control', 'beacon_throw_fetch',
    'carrier_not_handed', 'carrier_handed_control',
    'handover_reject', 'handover_no_ack', 'handover_saved_zero',
    'handover_wrong_id', 'handover_loaded_probe', 'handover_close_reject',
    'handover_ack_html', 'handover_ack_no_header', 'handover_ack_jsonx',
    'handover_ack_genuine',
    'large_close_warning', 'large_restore_acked', 'large_restore_owed',
    'timeout_no_abort_late_ack'];
  const facts = {};
  for (const name of names) facts[name] = await scenario(name);
  process.stdout.write(JSON.stringify(facts));
})().catch(e => { console.error(String(e && e.stack || e)); process.exit(1); });
JS

SKIP: {
    skip 'node is not available on this machine', 68 if !$NODE;
    skip 'the editor script was not served', 68 if !defined $script;

    my ( $out, $err, $exit ) = _run_driver( $driver, $wiring, {
        play_url => $play_url, form_action => $form_action // '', inputs => \@inputs,
        form_method => $form_method // 'get', page_id => 'pin631',
        has_preview => $has_preview } );
    my $f = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
    ok( $f, 'driver: the real served editor script ran every scenario in the vm' )
      or diag "node exit $exit: $err";
    SKIP: {
        skip 'the driver produced no facts', 67 if !$f;
        # Wire judges only (Maya, 19 Dec 2026): exact method and
        # the exact same-origin editor route the page was served,
        # the whole body - start marker, the full run, end marker,
        # byte count agreeing - and acceptance only as the real
        # saved ack naming this page. The DOM instruction is not
        # recorded at all, a held fetch is never accepted, and a
        # cross-origin or wrong-route carrier reds on the route.
        my $route = $form_action // '';
        my $whole = sub {
            my ( $r, $marker, $ch, $n ) = @_;
            return 0 if !$r;
            my $body = $r->{body} // '';
            # Ordered, in the one field: start marker, then the
            # full run, then the end marker. Markers standing in
            # any other order, or a run beside them, red.
            my $run = $n ? qr/\Q$ch\E{$n}/ : qr//;
            return $body =~ /\Q$marker\E-start.*$run.*\Q$marker\E-end/s
              && ( $r->{bytes} // -1 ) == length($body);
        };
        my $editor_post = sub {
            my ($r) = @_;
            # Exact same-origin path (a query string the page adds
            # is tolerated, an origin or another path never is),
            # exact method, the instruction and mode fields, and
            # the urlencoded content type the server parses.
            return $r && ( $r->{method} // '' ) eq 'POST'
              && ( $r->{url} // '' ) =~ /\A\Q$route\E(?:\?[^#]*)?\z/
              && ( $r->{contentType} // '' ) =~ m{\Aapplication/x-www-form-urlencoded\b}i
              && ( $r->{body} // '' ) =~ /(?:\A|&)instruction=/
              && ( $r->{body} // '' ) =~ /(?:\A|&)mode=edit(?:&|\z)/;
        };
        my $acked = sub {
            my ($r) = @_;
            return $r && ( $r->{answerStatus} // 0 ) == 200 && !( $r->{redirected} // 0 )
              && $r->{ack} && ( $r->{ack}{saved} // 0 ) == 1
              && ( $r->{ack}{id} // '' ) eq 'pin631'
              && ( $r->{ack}{play_url} // '' ) =~ m{\A/app/} && ( $r->{ack}{play_url} // '' ) =~ /pin631/;
        };
        my $loaded_body = sub {
            my ($r) = @_;
            return $r && ( $r->{body} // '' ) =~ /(?:\A|&)instruction=TITLE%3A\+Pin631%0A(?:&|\z)/
              && ( $r->{body} // '' ) !~ /-631-(?:start|end)/;
        };
        # Words are read for meaning, never counted and never one
        # invented string (Maya delta). Honest phrasings stand in
        # families: unknown, not or never confirmed, no answer,
        # timed out, may or may not, not sure, no guarantee.
        # "Edit saved" reds as a saved claim however clean it
        # looks, a definite refusal reds on a lost answer, and a
        # leak is judged against the actual route, page, typed
        # markers, typed runs and every secret-like value the
        # real fixture serves, by value.
        my $leaks = sub {
            my ($words) = @_;
            return 1 if !defined $words;
            return 1 if $words =~ m{/app/|pin631|https?://|-631}i;
            return 1 if $words =~ /(.)\1{19,}/s;
            for my $secret (@fixture_secrets) {
                return 1 if index( lc($words), lc($secret) ) >= 0;
            }
            return 0;
        };
        my $claims_saved = sub {
            my $w = lc( $_[0] // '' );
            $w =~ s/\b(?:whether|if)\b[^.;]*//g;
            $w =~ s/\b(?:may|might|could)(?:\s+or\s+(?:may|might)\s+not)?\s+(?:have\s+been|have|be)?\s*(?:saved|stored)\b//g;
            $w =~ s/\b(?:may|might|could)\s+not\s+(?:have\s+been|have|be)?\s*(?:saved|stored)\b//g;
            $w =~ s/\bnot\s+(?:yet\s+)?(?:confirmed|guaranteed)(?:\s+to\s+be)?\s*(?:saved|stored)?\b//g;
            $w =~ s/\b(?:cannot|can not|can't|could not)\s+be\s+guaranteed(?:\s+to\s+be)?\s*(?:saved|stored)?\b//g;
            $w =~ s/\bno\s+guarantee\b[^.;]*//g;
            $w =~ s/\bunsaved\b//g;
            $w =~ s/\bsaved\s+(?:status|state)\b//g;
            $w =~ s/\bnot\s+(?:yet\s+)?saved\b//g;
            $w =~ s/\bcould\s+not\s+be\s+saved\b//g;
            return $w =~ /\b(?:saved|stored)\b/ || $w =~ /\b(?:is|are)\s+safe\b/ ? 1 : 0;
        };
        my $claims_refused = sub {
            return ( $_[0] // '' ) =~ /\b(?:refused|rejected|declined)\b
              |\b(?:could\s+not|cannot|can\s+not|can't)\s+be\s+saved\b
              |\b(?:was|has|have|is)\s+not\s+(?:been\s+)?(?:saved|stored)\b
              |\bnot\s+(?:yet\s+)?(?:saved|stored)\b
              |\b(?:did\s+not|didn't|failed\s+to)\s+save\b
              |\bnothing\s+was\s+(?:saved|stored)\b/ix ? 1 : 0;
        };
        my $clean_alert = sub {
            my ($words) = @_;
            return defined $words && $words =~ /save|saving|edit|changes|page|work/i
              && !$leaks->($words) && !$claims_saved->($words);
        };
        my $unknown_meaning = sub {
            return ( $_[0] // '' ) =~ /\bunknown\b|\bunconfirmed\b
              |\bnot\s+(?:yet\s+)?confirmed\b|\bnever\s+confirmed\b
              |\b(?:could\s+not|cannot|can\s+not|can't|unable\s+to)\s+confirm\b
              |\bno\s+(?:confirmation|answer|response|reply|guarantee)\b
              |\b(?:did\s+not|didn't|has\s+not|haven't)\s+(?:answer|respond|reply|confirm)\b
              |\btimed?\s*out\b|\btimeout\b
              |\b(?:may|might|could)\s+(?:or\s+(?:may|might)\s+not\s+)?(?:have|be|not)\b
              |\bnot\s+sure\b|\bunsure\b|\bdo(?:es)?\s+not\s+know\b|\bdon't\s+know\b
              |\bwhether\b[^.;]*\b(?:saved|stored|landed|reached)\b
              |\bnot\s+guaranteed\b|\bcannot\s+be\s+guaranteed\b/ix ? 1 : 0;
        };
        # The words told up to a snapshot: at least one conveys
        # unknown or not confirmed, and none beside it claims
        # saved, claims refused or leaks. Alert or banner alike.
        my $told_unknown = sub {
            my ( $alerts, $count ) = @_;
            $count //= scalar @$alerts;
            return 0 if !$count || $count > @$alerts;
            my @words = @{$alerts}[ 0 .. $count - 1 ];
            return ( grep { $clean_alert->($_) && $unknown_meaning->($_) } @words )
              && !( grep { $leaks->($_) || $claims_saved->($_) || $claims_refused->($_) } @words );
        };
        my $large_words = sub {
            my ($words) = @_;
            return defined $words && $words ne '' && !$leaks->($words)
              && !$claims_saved->($words)
              && $words !~ /\b(?:will|we'll|can)\s+(?:be\s+)?(?:recovered|rescued|restored)\b|\bsafe\s+to\s+close\b|\brescue\b/i
              && $words =~ /\bunsaved\b|\bstill\s+saving\b|\bsaving\b|\bnot\s+(?:yet\s+)?(?:confirmed|guaranteed|finished)\b|\bunknown\b|\bno\s+guarantee\b|\b(?:may|might|could|will)\s+(?:be\s+)?(?:lose|lost)\b|\blose\s+it\b|\bsave\s+before\b|\bin\s+progress\b/i;
        };
        my $brief = sub {
            my ($facts) = @_;
            my $copy = JSON::PP->new->decode( JSON::PP->new->encode($facts) );
            for my $list (qw(fetches beacons submits)) {
                for my $r ( @{ $copy->{$list} // [] } ) {
                    $r->{body} = substr( $r->{body} // '', 0, 140 ) . '...[' . length( $r->{body} // '' ) . ' chars]';
                }
            }
            return JSON::PP->new->encode($copy);
        };

        my $t = $f->{timeout_abort_30s};
        ok( $t->{snaps}{posted}{fetches} == 1 && $t->{snaps}{justBefore}{alerts} == 0
              && $editor_post->( $t->{fetches}[0] ) && $whole->( $t->{fetches}[0], 'first-631', 'x', 40000 )
              && $t->{fetches}[0]{keepalive},
            '631 timeout control: a 40KiB hung save stands whole at the exact editor route, unalerted one millisecond before thirty seconds' )
          or diag( $brief->($t) );
        ok( $told_unknown->( $t->{alerts}, $t->{snaps}{onBound}{alerts} ),
            '631 timeout: told on the thirty second bound that the save stands unknown or not confirmed, never saved and never refused, leaking no route, id, text or fixture secret, AbortController standing' )
          or diag( $brief->($t) );
        ok( @{ $t->{fetches} } == 2 && $t->{fetches}[1]{keepalive}
              && $editor_post->( $t->{fetches}[1] ) && $whole->( $t->{fetches}[1], 'newer-631', 'y', 40000 )
              && $acked->( $t->{fetches}[1] ),
            '631 timeout is a settle, not an alert: after the bound a second 40KiB edit posts with keepalive and acks, so the flight and its share both ended' )
          or diag( $brief->($t) );

        my $n = $f->{timeout_no_abort_30s};
        ok( $n->{snaps}{posted}{fetches} == 1 && $n->{snaps}{justBefore}{alerts} == 0
              && !$n->{fetches}[0]{accepted},
            '631 no AbortController: the hung 40KiB save still stands, never accepted, one millisecond before the bound' )
          or diag( $brief->($n) );
        ok( $told_unknown->( $n->{alerts}, $n->{snaps}{onBound}{alerts} ),
            '631 no AbortController: a race timer gives the hung save up at thirty seconds and tells the user the save stands unknown or not confirmed, never saved, never refused, never a flight hung for the page life' )
          or diag( $brief->($n) );
        # Keepalive asked is the page accounting judged: the stub,
        # like a browser, still holds the unaborted hung fetch in
        # its own quota, so its refusal of the second 40KiB is not
        # the page's fault and acceptance is not asked here.
        ok( @{ $n->{fetches} } == 2 && $n->{fetches}[1]{keepalive}
              && $editor_post->( $n->{fetches}[1] ) && $whole->( $n->{fetches}[1], 'newer-631', 'y', 40000 ),
            '631 no AbortController settle: after the bound a second 40KiB edit posts whole and asks keepalive, so the race ended the flight and released the share - an alert-only timer reds' )
          or diag( $brief->($n) );

        my $rt = $f->{timeout_no_abort_retry};
        ok( $told_unknown->( $rt->{alerts}, $rt->{snaps}{onBound}{alerts} ) && @{ $rt->{fetches} } == 2
              && $whole->( $rt->{fetches}[1], 'hung-631', 'x', 10000 )
              && $editor_post->( $rt->{fetches}[1] ) && $acked->( $rt->{fetches}[1] ),
            '631 no AbortController: the same timed out text blurred again retries whole and acks - a lost answer, never a refusal' )
          or diag( $brief->($rt) );

        my $la = $f->{timeout_no_abort_late};
        ok( $la->{snaps}{posted}{fetches} == 1
              && $editor_post->( $la->{fetches}[0] )
              && $whole->( $la->{fetches}[0], 'hung-631', 'x', 10000 )
              && $told_unknown->( $la->{alerts}, $la->{snaps}{onBound}{alerts} )
              && $la->{snaps}{newerAcked}{fetches} == 2
              && $la->{snaps}{newerAcked}{acceptedFetches} == 1
              && $whole->( $la->{fetches}[1], 'after-631', 'y', 10000 )
              && $acked->( $la->{fetches}[1] )
              && $la->{snaps}{lateLanded}{acceptedFetches} == 1
              && !$la->{fetches}[0]{accepted}
              && ( $la->{fetches}[0]{answerStatus} // 0 ) == 409
              && !$la->{fetches}[0]{redirected}
              && $la->{fetches}[0]{ack}
              && ( $la->{fetches}[0]{ack}{saved} // 1 ) == 0
              && ( $la->{fetches}[0]{ack}{conflict} // 0 ) == 1,
            '631 late landing premise: the hung text really stood whole and unaccepted past the bound, the newer edit acked whole beside it, and the hung fetch then really landed and was refused 409 with the conflict named and nothing saved, never a bare 409 - the landing judged next is no empty stage' )
          or diag( $brief->($la) );
        ok( $told_unknown->( $la->{alerts}, $la->{snaps}{onBound}{alerts} )
              && $la->{snaps}{lateLanded}{acceptedFetches} == 1
              && @{ $la->{alerts} } == $la->{snaps}{onBound}{alerts} && !@{ $la->{navigations} }
              && @{ $la->{fetches} } == 2 && !@{ $la->{beacons} } && !@{ $la->{submits} },
            '631 late landing: the hung fetch refused after that ack alerts nothing, navigates nowhere and is not believed - the close on the newer text is silent, no re-carry' )
          or diag( $brief->($la) );

        my $u = $f->{timeout_no_abort_unknown};
        ok( $told_unknown->( $u->{alerts}, $u->{snaps}{onBound}{alerts} )
              && @{ $u->{fetches} } == 2
              && $editor_post->( $u->{fetches}[1] ) && $loaded_body->( $u->{fetches}[1] )
              && $acked->( $u->{fetches}[1] ),
            '631 no AbortController: past the bound the disk stands unknown, so the loaded text typed back exact saves and acks again instead of dropping as already saved' )
          or diag( $brief->($u) );

        my $r = $f->{refused_control};
        ok( $r->{snaps}{refused}{alerts} == 1 && $clean_alert->( $r->{alerts}[0] )
              && @{ $r->{fetches} } == 1,
            '631 control: an explicit 409 refusal is told once in clean words and the same text on a passive blur is suppressed - the distinction the lost-answer cells judge against' )
          or diag( $brief->($r) );

        my $s = $f->{sync_throw_autosave};
        ok( $s->{snaps}{thrown}{alerts} == 1 && $clean_alert->( $s->{alerts}[0] )
              && !@{ $s->{errors} } && @{ $s->{fetches} } == 2
              && $whole->( $s->{fetches}[1], 'throw-631', 'x', 0 ) && $acked->( $s->{fetches}[1] ),
            '631 synchronous throw: a fetch throwing where it stands is caught, told, and the edit retries whole and acks on the next blur' )
          or diag( $brief->($s) );

        for my $cell ( [ flight_release_success => 'acked' ], [ flight_release_failure => 'failed' ] ) {
            my $c = $f->{ $cell->[0] };
            ok( $c->{snaps}{settled}{fetches} == 1 && @{ $c->{fetches} } == 2
                  && $c->{fetches}[1]{keepalive} && $editor_post->( $c->{fetches}[1] )
                  && $whole->( $c->{fetches}[1], 'newer-631', 'y', 40000 )
                  && $acked->( $c->{fetches}[1] ),
                "631 flight hold: a 40KiB flight $cell->[1] releases its share on settle, so the next 40KiB edit still asks keepalive and acks whole" )
              or diag( $brief->($c) );
        }

        for my $kind (qw(beacon frozen)) {
            my $before = $f->{"${kind}_decay_119999"};
            my $after  = $f->{"${kind}_decay_120000"};
            my $premise = $kind eq 'beacon'
              ? ( @{ $before->{beacons} } == 1 && $before->{beacons}[0]{accepted}
                  && $editor_post->( $before->{beacons}[0] )
                  && $acked->( $before->{beacons}[0] )
                  && $whole->( $before->{beacons}[0], 'first-631', 'x', 40000 ) )
              : ( @{ $before->{beacons} } == 1 && !$before->{beacons}[0]{accepted}
                  && $editor_post->( $before->{beacons}[0] )
                  && $editor_post->( $before->{fetches}[0] )
                  && $before->{fetches}[0]{keepalive} && !$before->{fetches}[0]{accepted}
                  && $whole->( $before->{fetches}[0], 'first-631', 'x', 40000 ) );
            ok( $premise && $before->{closeProbe}{warned},
                "631 $kind hold: the 40KiB carrier really stood, and 119,999 milliseconds on its share still stands - a 40KiB close beside it is warned, never dropped" )
              or diag( $brief->($before) );
            ok( !$after->{closeProbe}{warned},
                "631 $kind hold: at 120,000 milliseconds the share has decayed, so the same close is not warned over a carrier long since gone" )
              or diag( $brief->($after) );
            my @later = grep { $whole->( $_, 'newer-631', 'y', 40000 ) } @{ $after->{fetches} };
            ok( @later && $later[-1]{keepalive} && $editor_post->( $later[-1] ),
                "631 $kind hold: past the decay the newer 40KiB edit posts whole at the exact route and asks keepalive again, the accounting free and not only the warning gone" )
              or diag( $brief->($after) );
        }

        my $dh = $f->{decay_two_holds_flight};
        ok( @{ $dh->{beacons} } == 2 && $dh->{beacons}[0]{accepted} && $dh->{beacons}[1]{accepted}
              && $editor_post->( $dh->{beacons}[0] ) && $acked->( $dh->{beacons}[0] )
              && $whole->( $dh->{beacons}[0], 'holdone-631', 'x', 15000 )
              && $editor_post->( $dh->{beacons}[1] ) && $acked->( $dh->{beacons}[1] )
              && $whole->( $dh->{beacons}[1], 'holdtwo-631', 'y', 15000 )
              && $editor_post->( $dh->{fetches}[0] )
              && $dh->{snaps}{flying}{fetches} == 1 && $dh->{fetches}[0]{keepalive}
              && !$dh->{fetches}[0]{accepted}
              && $whole->( $dh->{fetches}[0], 'flight-631', 'z', 15000 ),
            '631 decay premise: two beacon holds of different ages really stood and a 15KiB flight stands live and unaccepted beside them' )
          or diag( $brief->($dh) );
        ok( !$dh->{fitsProbe}{warned},
            '631 decay is per hold: at 120 seconds the first hold has decayed though the second stands, so a 25KiB close beside the live flight fits - a scalar refreshed by the second hold reds' )
          or diag( $brief->($dh) );
        ok( $dh->{overProbe}{warned},
            '631 decay is per hold: the second hold and the live flight still count, so a 40KiB close is warned - a decay that zeroed everything reds' )
          or diag( $brief->($dh) );

        my $fh = $f->{frozen_flight_held};
        ok( $fh->{snaps}{posted}{fetches} == 1 && $fh->{fetches}[0]{keepalive}
              && !$fh->{fetches}[0]{accepted} && $fh->{closeProbe}{warned},
            '631 frozen autosave flight: one millisecond before its thirty second bound the restored page still counts the 40KiB share and warns a 40KiB close' )
          or diag( $brief->($fh) );
        for my $cell ( [ frozen_flight_settled => 'autosave flight' ],
            [ frozen_no_abort_flight => 'no AbortController flight' ] ) {
            my $g = $f->{ $cell->[0] };
            ok( $g->{snaps}{posted}{fetches} == 2
                  && $whole->( $g->{fetches}[0], 'genprobe-631', 'x', 0 )
                  && $acked->( $g->{fetches}[0] )
                  && $editor_post->( $g->{fetches}[1] )
                  && $whole->( $g->{fetches}[1], 'first-631', 'x', 40000 )
                  && $g->{fetches}[1]{keepalive}
                  && $g->{snaps}{generationMoved}{fetches} == 2
                  && $g->{snaps}{generationMoved}{alerts} == 0,
                "631 frozen $cell->[1] premise: the generation provably moved before the bound - the probe flight landing late with the real ack was discarded and a blur posted nothing beside the standing 40KiB flight" )
              or diag( $brief->($g) );
        }
        my $fs = $f->{frozen_flight_settled};
        ok( !$fs->{closeProbe}{warned} && @{ $fs->{fetches} } == 3
              && $fs->{fetches}[2]{keepalive} && $editor_post->( $fs->{fetches}[2] )
              && $whole->( $fs->{fetches}[2], 'newer-631', 'y', 40000 )
              && $acked->( $fs->{fetches}[2] ),
            '631 frozen autosave flight: its abort settles it across the restore that provably moved the generation and the settle releases the share, so the next 40KiB asks keepalive and acks - a release after a generation return reds' )
          or diag( $brief->($fs) );
        my $fn = $f->{frozen_no_abort_flight};
        ok( !$fn->{closeProbe}{warned} && @{ $fn->{fetches} } == 3
              && $fn->{fetches}[2]{keepalive} && $editor_post->( $fn->{fetches}[2] )
              && $whole->( $fn->{fetches}[2], 'newer-631', 'y', 40000 ),
            '631 frozen no AbortController flight: the race timer settles it across the restore that provably moved the generation and releases the share, judged by the warning and the keepalive asked, the stub still holding the unaborted fetch' )
          or diag( $brief->($fn) );

        for my $cell ( [ intent_mouseup => 'Play' ], [ intent_mouseup_save => 'Save' ] ) {
            my $m = $f->{ $cell->[0] };
            ok( $m->{snaps}{heldPress}{fetches} == 0 && $m->{snaps}{heldPress}{beacons} == 0
                  && $m->{snaps}{heldPress}{submits} == 0
                  && @{ $m->{fetches} } == 1 && !@{ $m->{beacons} } && !@{ $m->{submits} }
                  && $editor_post->( $m->{fetches}[0] )
                  && $whole->( $m->{fetches}[0], 'mouse-631', 'x', 0 )
                  && $acked->( $m->{fetches}[0] ),
                "631 intent: mousedown on $cell->[1] with no pointer events, mouseup off the button bubbling through document, autosaves the deferred edit whole exactly once" )
              or diag( $brief->($m) );
        }
        SKIP: {
            skip 'no editor-preview-button is served, so preview intent is unreachable in the real page', 1
              if !$has_preview;
            my $m = $f->{intent_mouseup_preview};
            ok( @{ $m->{fetches} } == 1 && $acked->( $m->{fetches}[0] ),
                '631 intent: preview beside Play releases the deferred autosave on mouseup too' )
              or diag( $brief->($m) );
        }

        my $b = $f->{intent_window_blur};
        ok( $b->{snaps}{heldPress}{fetches} == 0 && $b->{snaps}{heldPress}{beacons} == 0
              && $b->{snaps}{heldPress}{submits} == 0
              && @{ $b->{fetches} } == 1 && !@{ $b->{beacons} } && !@{ $b->{submits} }
              && $editor_post->( $b->{fetches}[0] ) && $whole->( $b->{fetches}[0], 'blur-631', 'x', 0 )
              && $acked->( $b->{fetches}[0] ),
            '631 intent: the window losing focus mid-press, no pointerup ever arriving, autosaves the deferred edit whole exactly once' )
          or diag( $brief->($b) );

        my $h = $f->{intent_held_press};
        ok( $h->{snaps}{heldPress}{fetches} == 0 && $h->{snaps}{heldPress}{beacons} == 0
              && $h->{snaps}{heldPress}{submits} == 0
              && $h->{snaps}{heldPress}{alerts} == 0,
            '631 intent, no watchdog: a press held ten virtual minutes autosaves nothing under itself and says nothing' )
          or diag( $brief->($h) );
        my $play_post = $play_url . ( $play_url =~ /\?/ ? '&' : '?' ) . 'dd_play=1';
        ok( @{ $h->{submits} } == 1 && !@{ $h->{fetches} } && !@{ $h->{beacons} }
              && $h->{submits}[0]{method} eq 'POST' && $h->{submits}[0]{url} eq $play_post
              && $h->{submits}[0]{contentType} =~ m{\Aapplication/x-www-form-urlencoded\b}
              && $h->{submits}[0]{body} =~ /(?:\A|&)instruction=/
              && $h->{submits}[0]{body} =~ /(?:\A|&)mode=render(?:&|\z)/
              && $whole->( $h->{submits}[0], 'held-631', 'x', 0 ),
            '631 intent exact: the click ending that held press is one render submit of the typed text to the exact Play route, no fetch, beacon or second submit beside it' )
          or diag( $brief->($h) );

        my $c = $f->{intent_pointercancel_control};
        ok( @{ $c->{fetches} } == 1 && $whole->( $c->{fetches}[0], 'cancel-631', 'x', 0 )
              && $acked->( $c->{fetches}[0] ),
            '631 control: pointercancel still releases the deferred autosave whole, the standing event beside the two new ones' )
          or diag( $brief->($c) );

        my $bt = $f->{beacon_throw_fetch};
        ok( !@{ $bt->{errors} } && @{ $bt->{beacons} } == 1
              && $bt->{beacons}[0]{outcome} eq 'throw' && !$bt->{beacons}[0]{accepted}
              && $editor_post->( $bt->{beacons}[0] )
              && @{ $bt->{fetches} } == 1 && $bt->{fetches}[0]{keepalive}
              && $editor_post->( $bt->{fetches}[0] )
              && $whole->( $bt->{fetches}[0], 'beacon-throw-631', 'x', 20000 )
              && $acked->( $bt->{fetches}[0] ),
            '631 closing carrier: sendBeacon throwing falls through to a keepalive fetch carrying the edit whole at the exact route, nothing thrown out of pagehide' )
          or diag( $brief->($bt) );

        my $nh = $f->{carrier_not_handed};
        ok( $nh->{snaps}{closed}{fetches} == 1 && $nh->{snaps}{closed}{beacons} == 1
              && !$nh->{beacons}[0]{accepted}
              && $nh->{fetches}[0]{outcome} eq 'sync_throw' && !$nh->{fetches}[0]{accepted},
            '631 closing carrier premise: the beacon really was refused and the closing fetch really threw, so no handover stood to record' )
          or diag( $brief->($nh) );
        ok( @{ $nh->{fetches} } == $nh->{snaps}{closed}{fetches}
              && @{ $nh->{beacons} } == $nh->{snaps}{closed}{beacons},
            '631 closing carrier: nothing handed over, so nothing stands recorded - the restored page closing on the loaded text exact is silent, no doubt invented' )
          or diag( $brief->($nh) );

        my $hc = $f->{carrier_handed_control};
        ok( $hc->{snaps}{closed}{beacons} == 1 && $hc->{beacons}[0]{accepted}
              && $editor_post->( $hc->{beacons}[0] )
              && $whole->( $hc->{beacons}[0], 'closing-631', 'x', 0 )
              && $acked->( $hc->{beacons}[0] ),
            '631 control premise: the beacon really was handed over whole at the exact route and the real app acked it' )
          or diag( $brief->($hc) );
        ok( @{ $hc->{fetches} } + @{ $hc->{beacons} }
              > $hc->{snaps}{closed}{fetches} + $hc->{snaps}{closed}{beacons}
              && ( grep { $loaded_body->($_) && $editor_post->($_) }
                    @{ $hc->{fetches} }, @{ $hc->{beacons} } ),
            '631 control: a beacon handed over does stand recorded, so the restored page doubts the disk and the loaded text typed back is carried again' )
          or diag( $brief->($hc) );

        for my $cell ( [ handover_reject => 'rejects' ],
            [ handover_no_ack => 'answers 200 with no saved acknowledgement' ],
            [ handover_saved_zero => 'answers 200 with saved as the number 0' ],
            [ handover_wrong_id => 'answers 200 with a saved ack naming another page' ] ) {
            my $v = $f->{ $cell->[0] };
            ok( $v->{snaps}{closed}{fetches} == 1 && $v->{snaps}{closed}{beacons} == 1
                  && !$v->{beacons}[0]{accepted} && $editor_post->( $v->{beacons}[0] )
                  && $whole->( $v->{beacons}[0], 'handover-631', 'x', 40000 )
                  && $v->{fetches}[0]{keepalive}
                  && !$v->{fetches}[0]{accepted} && $editor_post->( $v->{fetches}[0] )
                  && $whole->( $v->{fetches}[0], 'handover-631', 'x', 40000 )
                  && $v->{snaps}{restored}{alerts} == 0,
                "631 handover premise: the beacon really was refused and the 40KiB closing fetch really was handed over whole with keepalive, unanswered across the restore, before it $cell->[1]" )
              or diag( $brief->($v) );
            ok( $told_unknown->( $v->{alerts}, $v->{snaps}{settled}{alerts} )
                  && $v->{snaps}{resent}{fetches} == 2 && $v->{fetches}[1]{keepalive}
                  && $editor_post->( $v->{fetches}[1] )
                  && $whole->( $v->{fetches}[1], 'handover-631', 'x', 40000 )
                  && $acked->( $v->{fetches}[1] )
                  && @{ $v->{fetches} } == 2 && @{ $v->{beacons} } == 1,
                "631 handover provisional: a closing fetch that $cell->[1] on the restored page is told the save stands unknown or not confirmed, never saved and never refused, its share releases, so the same 40KiB text re-sends whole with keepalive and acks, and the close after that ack is silent" )
              or diag( $brief->($v) );
        }

        my $hp = $f->{handover_loaded_probe};
        ok( $hp->{snaps}{closed}{fetches} == 1 && $hp->{snaps}{restored}{alerts} == 0
              && $told_unknown->( $hp->{alerts}, $hp->{snaps}{settled}{alerts} )
              && $hp->{snaps}{resent}{fetches} == 2
              && $editor_post->( $hp->{fetches}[1] ) && $loaded_body->( $hp->{fetches}[1] )
              && $acked->( $hp->{fetches}[1] ),
            '631 handover unknown, loaded twin: after the closing fetch rejects the loaded text typed back exact saves and acks again - the disk stood unknown, not merely the same text dirty' )
          or diag( $brief->($hp) );
        ok( @{ $hp->{fetches} } == $hp->{snaps}{resent}{fetches}
              && @{ $hp->{beacons} } == $hp->{snaps}{resent}{beacons}
              && @{ $hp->{submits} } == $hp->{snaps}{resent}{submits},
            '631 handover carrier cleared: a whole freeze, restore and close on the text acked after the rejection is silent - a closing carrier record standing past the rejection would doubt that ack and carry it again' )
          or diag( $brief->($hp) );

        my $hcl = $f->{handover_close_reject};
        ok( $told_unknown->( $hcl->{alerts}, $hcl->{snaps}{settled}{alerts} )
              && $hcl->{snaps}{settled}{fetches} == 1 && @{ $hcl->{fetches} } == 2
              && $hcl->{fetches}[1]{keepalive} && $editor_post->( $hcl->{fetches}[1] )
              && $whole->( $hcl->{fetches}[1], 'handover-631', 'x', 40000 )
              && $acked->( $hcl->{fetches}[1] ),
            '631 handover close directly: the close itself, with no autosave between it and the rejection, re-sends the whole 40KiB edit with keepalive at the exact route - autosave or close, both halves of the ruling' )
          or diag( $brief->($hcl) );

        my $l = $f->{large_close_warning};
        ok( $l->{closeProbe}{warned} && $large_words->( $l->{closeProbe}{words} ),
            '631 large close: an edit past the quota whole warns the close in words meaning unsaved, still saving or not guaranteed - never saved, no rescue promise, nothing leaked, never a silent drop' )
          or diag( $brief->($l) );
        ok( $l->{snaps}{warned}{fetches} == 1 && $l->{snaps}{warned}{beacons} == 0
              && $l->{snaps}{warned}{submits} == 0
              && $l->{fetches}[0]{at} == $l->{snaps}{warned}{at}
              && @{ $l->{fetches} } == 1 && !$l->{fetches}[0]{keepalive} && !@{ $l->{beacons} }
              && $editor_post->( $l->{fetches}[0] )
              && $whole->( $l->{fetches}[0], 'large-631', 'x', 80000 )
              && $l->{fetches}[0]{bytes} > 65536 && !$l->{fetches}[0]{accepted},
            '631 large close timing: at the warning itself, while the page stands and before any pagehide, one ordinary fetch already carries all 80,000 bytes in order at the exact route and no beacon or submit stands beside it - a fetch only at pagehide reds' )
          or diag( $brief->($l) );
        my $lra = $f->{large_restore_acked};
        ok( $lra->{closeProbe}{warned} && $lra->{snaps}{warned}{fetches} == 1
              && $acked->( $lra->{fetches}[0] )
              && @{ $lra->{fetches} } == 1 && !@{ $lra->{beacons} } && !@{ $lra->{submits} },
            '631 large close restore: the warned fetch acking while frozen leaves the restored page closing silent - no internal closing carrier was claimed at the warning or the freeze' )
          or diag( $brief->($lra) );
        my $lro = $f->{large_restore_owed};
        ok( $lro->{closeProbe}{warned} && $lro->{snaps}{restored}{fetches} == 1
              && @{ $lro->{fetches} } == 2 && !$lro->{fetches}[1]{keepalive}
              && $editor_post->( $lro->{fetches}[1] )
              && $whole->( $lro->{fetches}[1], 'large-631', 'x', 80000 )
              && $acked->( $lro->{fetches}[1] ),
            '631 large close restore owed: the warned fetch never answering leaves the restored page owing the large edit whole again as an ordinary fetch - no silent drop across the cache' )
          or diag( $brief->($lro) );

        # Every carrier in every scenario, route and fields whole:
        # a carrier no single cell named cannot leave cross-origin,
        # at another path, or in a spelling the server never parses.
        my @all_editor = map { @{ $f->{$_}{fetches} }, @{ $f->{$_}{beacons} } } keys %$f;
        my @all_submits = map { @{ $f->{$_}{submits} } } keys %$f;
        ok( @all_editor && !( grep { !$editor_post->($_) } @all_editor )
              && !( grep { ( $_->{method} // '' ) ne 'POST'
                    || ( $_->{contentType} // '' ) !~ m{\Aapplication/x-www-form-urlencoded\b}
                    || ( $_->{body} // '' ) !~ /(?:\A|&)instruction=/ } @all_submits ),
            '631 carriers whole: every fetch and beacon attempt in every scenario is a POST to the exact same-origin editor path with the instruction and mode fields urlencoded, and every submit posts the instruction urlencoded - cross-origin never acks and never greens' )
          or diag( $brief->( { fetches => [ grep { !$editor_post->($_) } @all_editor ],
              beacons => [], submits => \@all_submits } ) );

        my @errors = map { @{ $f->{$_}{errors} } } keys %$f;
        is( scalar @errors, 0, '631: no scenario throws in the page script, and no timer spins past the advance guard' )
          or diag join "\n", @errors;

        # Composition seam (631 hostile at b1715df5f): the closing
        # acknowledgement believed only under its own name, exactly
        # as the composed autosave requires it. Every face bridges
        # the genuine answer whole - the premise asserts the real
        # saved ack for this page under the real JSON name before
        # the relabel, so no synthetic body and no refused write
        # can stand in for it - and only the presented content
        # type differs.
        for my $cell ( [ handover_ack_html => 'text/html; charset=utf-8',
                'under text/html' ],
            [ handover_ack_no_header => undef, 'with no content type header at all' ],
            [ handover_ack_jsonx => 'application/jsonx',
                'under the prefix name application/jsonx' ] ) {
            my $v = $f->{ $cell->[0] };
            my $first = $v->{fetches}[0] // {};
            ok( $v->{snaps}{closed}{fetches} == 1 && $v->{snaps}{closed}{beacons} == 1
                  && !$v->{beacons}[0]{accepted} && $editor_post->( $v->{beacons}[0] )
                  && $whole->( $v->{beacons}[0], 'handover-631', 'x', 40000 )
                  && $first->{keepalive} && $editor_post->($first)
                  && $whole->( $first, 'handover-631', 'x', 40000 )
                  && $v->{snaps}{restored}{alerts} == 0
                  && ( $first->{answerStatus} // 0 ) == 200 && !$first->{redirected}
                  && $first->{ack} && ( $first->{ack}{saved} // 0 ) == 1
                  && ( $first->{ack}{id} // '' ) eq 'pin631'
                  && ( $first->{genuineContentType} // '' )
                    =~ m{\A\s*application/json(?:\s*;|\s*\z)}i
                  && ( defined $cell->[1]
                    ? ( $first->{answerContentType} // '' ) eq $cell->[1]
                    : !defined $first->{answerContentType} )
                  && !$first->{accepted},
                "631 closing content type premise: the 40KiB closing fetch really was handed over whole with keepalive, unanswered across the restore, and the real app really acked it saved for this page under its JSON name, presented to the page $cell->[2] and nothing else changed" )
              or diag( $brief->($v) );
            ok( $told_unknown->( $v->{alerts}, $v->{snaps}{settled}{alerts} )
                  && $v->{snaps}{resent}{fetches} == 2 && $v->{fetches}[1]{keepalive}
                  && $editor_post->( $v->{fetches}[1] )
                  && $whole->( $v->{fetches}[1], 'handover-631', 'x', 40000 )
                  && $acked->( $v->{fetches}[1] )
                  && @{ $v->{fetches} } == 2 && @{ $v->{beacons} } == 1,
                "631 closing content type: a genuine saved ack $cell->[2] is no acknowledgement this page may trust - the user is told the save stands unknown or not confirmed, never saved and never refused, the carrier clears and its share releases, so the same 40KiB text re-sends whole with keepalive and acks, and the close after that ack is silent" )
              or diag( $brief->($v) );
        }

        my $hg = $f->{handover_ack_genuine};
        ok( $hg->{snaps}{closed}{fetches} == 1 && $hg->{snaps}{closed}{beacons} == 1
              && !$hg->{beacons}[0]{accepted}
              && $hg->{fetches}[0]{keepalive} && $editor_post->( $hg->{fetches}[0] )
              && $whole->( $hg->{fetches}[0], 'handover-631', 'x', 40000 )
              && $hg->{snaps}{restored}{alerts} == 0
              && $acked->( $hg->{fetches}[0] ) && $hg->{fetches}[0]{accepted}
              && ( $hg->{fetches}[0]{answerContentType} // '' )
                eq ( $hg->{fetches}[0]{genuineContentType} // 'none' )
              && ( $hg->{fetches}[0]{answerContentType} // '' )
                =~ m{\A\s*application/json(?:\s*;|\s*\z)}i,
            '631 closing content type control premise: the same 40KiB closing fetch, unanswered across the restore, answered by the real app whole under the genuine JSON name it serves, nothing relabelled' )
          or diag( $brief->($hg) );
        ok( $hg->{snaps}{settled}{alerts} == 0
              && $hg->{snaps}{resent}{fetches} == 2 && $hg->{fetches}[1]{keepalive}
              && $editor_post->( $hg->{fetches}[1] )
              && $whole->( $hg->{fetches}[1], 'handover-631', 'x', 40000 )
              && $acked->( $hg->{fetches}[1] )
              && @{ $hg->{fetches} } == 2 && @{ $hg->{beacons} } == 1
              && !@{ $hg->{alerts} },
            '631 closing content type control: the genuine name is believed - no unknown words at the settle or after, the share releases so the restored page re-carries the doubted text whole with keepalive and acks, and the close after that ack is silent - a fix doubting every closing ack reds here' )
          or diag( $brief->($hg) );

        # 627 composition: the reachable late ack, unbelieved.
        my $lk = $f->{timeout_no_abort_late_ack};
        ok( $lk->{snaps}{posted}{fetches} == 1
              && $editor_post->( $lk->{fetches}[0] )
              && $whole->( $lk->{fetches}[0], 'hung-631', 'x', 10000 )
              && $lk->{snaps}{onBound}{acceptedFetches} == 0
              && $told_unknown->( $lk->{alerts}, $lk->{snaps}{onBound}{alerts} )
              && $lk->{snaps}{lateAcked}{fetches} == 1
              && $lk->{snaps}{lateAcked}{acceptedFetches} == 1
              && $acked->( $lk->{fetches}[0] )
              && $lk->{snaps}{lateAcked}{alerts} == $lk->{snaps}{onBound}{alerts},
            '631 late ack premise: the hung text stood whole and unaccepted at the bound, was told unknown, and then really landed with the real ack for this page, alerting nothing - the ack judged next is no empty stage' )
          or diag( $brief->($lk) );
        ok( @{ $lk->{fetches} } == 2
              && $editor_post->( $lk->{fetches}[1] )
              && $whole->( $lk->{fetches}[1], 'hung-631', 'x', 10000 )
              && $acked->( $lk->{fetches}[1] )
              && @{ $lk->{alerts} } == $lk->{snaps}{onBound}{alerts}
              && !@{ $lk->{navigations} } && !@{ $lk->{beacons} }
              && !@{ $lk->{submits} },
            '631 late ack: a flight given up at the bound is believed by nobody when it lands - the same text blurred again leaves whole again and acks, where a believed late ack would drop it as already saved' )
          or diag( $brief->($lk) );
    }
}


__END__

=head1 NAME

t/1221-issue631-client-robustness - Play and autosave client robustness

=head1 PURPOSE

The 612 residuals Ryan ruled on 19 Dec 2026: the thirty second
fetch bound with and without AbortController, the lost answer
never a refusal and the disk unknown past it; keepalive holds
timestamped, flight shares released on settle, beacon and
only the frozen closing carrier decayed after 120 seconds
(a frozen autosave flight settles on its 30 second abort),
judged at 119,999 and 120,000 milliseconds, per hold beside a
live flight, the frozen flight cells beside them;
action intent cleared by mouseup and window blur, events only,
a press held ten virtual minutes autosaving nothing under
itself and ending in exactly one render submit; a sendBeacon
throw falling through to a keepalive fetch; a closing
carrier recorded only when handed over, judged as a pair
through a cache restore; a synchronous fetch throw caught and
told; and a large close warned with no carrier claimed.

Named, not pinned here: no invented exact large-close string,
ruled - behaviour is pinned, and Tim's Pages.pod carries the
contract substance (an edit past the quota cannot be guaranteed
saved on close; save before closing, and a confirmed close may
lose it) in his wording. The t/1191 POD residuals update is
June's at composition. A
browser aborting a non-keepalive fetch on a confirmed close,
and real back-forward cache fetch behaviour, are machine
limits no vm stub stands honestly; the cells judge the page's
own accounting and carriers, never the stub agreeing with
itself. Preview intent is unreachable while no
editor-preview-button is served, and that cell skips by name.
Handover is provisional (Ryan, ticket comment 7871379131):
a closing fetch handed over that later rejects, or answers
without the saved acknowledgement, on the restored page is
told in words, its share releases, the disk stands unknown
and the same edit re-sends whole. Proof is all legs with
DD_REQUIRE_NODE on and zero Node skips; Windows ARM64 is not
claimed. Words are judged by meaning in broad honest families,
alert or banner, never one exact string; a beacon is saved only
as the real app acknowledgement bridged whole, never as stub
quota; cross-origin carriers are never bridged into an ack. No
token field is served today, and any secret-like value the page
ever serves is checked by its actual value. The closing
acknowledgement is believed only under its own JSON name,
exactly as the composed autosave requires it: the genuine
bridged ack relabelled text/html, stripped of its header, or
under a prefix name leaves the disk unknown in words, and the
genuine name beside them stands silent.

=head1 WHY IT EXISTS

A hung save in a browser without AbortController hung for the
page life, a beacon share stood held for ever on a long-lived
page, a press whose pointerup never arrived stranded the
autosave, and a throwing sendBeacon lost the closing edit
whole. Each stood named in the t/1191 residuals and pinned by
nobody.

=head1 WHEN TO USE

Run it when the editor autosave, its timeout, its keepalive
accounting, action intent or the closing carriers change.

=head1 HOW TO USE

    prove -lv t/1221-issue631-client-robustness.t

It skips where node is not available; a skip is not a pass, and
DD_REQUIRE_NODE=1 bails out instead.

=head1 WHAT USES IT

The issue 631 branch proof, beside t/1191.

=head1 EXAMPLES

Type, blur, hold the fetch: unalerted at 29,999 milliseconds
past the post, told at 30,000, with AbortController and without
it alike.

=cut
