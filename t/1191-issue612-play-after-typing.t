# Issue 612 pins: top-bar Play after typing opens the rendered page.
#
# Trace on master (lib/Developer/Dashboard/Web/App.pm): the form
# focusout handler at line 2867 arms a zero-millisecond timer that
# sets mode edit and submits; the Play click handler at line 2879
# sets mode render and submits; the button carrying data-play-url
# is emitted at line 3164 (a second chrome copy stands at 4750)
# and no script reads that attribute. Pointerdown on Play moves
# focus out of the form, the timer fires before the click arrives,
# and the edit submit navigates first: Play after typing only
# saves. Tabbing to Play has the same shape before Enter or Space.
#
# These pins run the real served editor script in Node's vm with
# DOM stubs and a virtual clock (the standing JS test shape, no
# browser automation), drive browser event order, and judge the
# outcome - what was saved, how many times, and whether the render
# opened - never handler presence. The mechanism is the
# developer's: intent on pointerdown, a relatedTarget check, a
# cancelled timer or a fetch save all pass if the outcome holds.
# data-play-url is judged conditionally: carried means the Play
# outcome must use that destination, removed means the render
# submit stands alone. No dead carrier either way.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Encode qw(decode encode FB_CROAK);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET ();
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);
use Test::More;
use URI::Escape qw(uri_escape uri_unescape uri_escape_utf8);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# A skip is not a pass, and most of this file is node: where a
# proof claims the editor cells, DD_REQUIRE_NODE=1 makes a machine
# with no node bail out whole instead of answering green over the
# server half alone. Deliberately not keyed on AUTOMATED_TESTING,
# which CPAN testers set on machines nobody provisioned; the
# Jenkins half - provision node, set this - stands in RESIDUALS.
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the editor cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');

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
    auth     => $auth,
    config   => $config,
    pages    => $store,
    sessions => $sessions,
);
# One cell answers the bridge from a second app object over the
# same home, a server restart in everything but the process: the
# editor still comes from $app above, only the bridged answers
# move. Unset everywhere else.
my $bridge_app;

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

# The real-ack bridge. No test code spells a successful
# acknowledgement any more: every fetch or beacon the real editor
# script makes, in the exact wire bytes the vm encoded for it, is
# handed over a loopback socket to this very fixture, served in
# this process while node runs beside it (t/246: no direct Perl
# process duplication in lib or tests) - the same app object, the
# same home on disk, as a real server holds them - and the
# app's own status, content type and body bytes come back as the
# fetch answer. A held fetch is held before the bridge, so the
# slow-server windows stand; when it is released it is bridged
# and answered for real. Redirects are followed here as a
# browser follows them, and the final url and redirected flag
# are reported, never invented. The one deliberate mutation is
# drop_instruction, a fault injection that loses the instruction
# field on the way so the server answers that damaged request
# itself. Form submits are navigations, not bridged live; the
# capture cells replay them to the same app whole.
sub _run_driver {
    my ( $driver_text, $script_text, $spec ) = @_;
    my $listen = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 16, ReuseAddr => 1,
    ) or die "bridge listen: $!";
    my $port = $listen->sockport;
    my $serve_one = sub {
        my ($client) = @_;
        {
            my $head = '';
            while ( $head !~ /\r\n\r\n/ ) {
                my $got = sysread( $client, my $chunk, 8192 );
                last if !$got;
                $head .= $chunk;
            }
            my ( $headers, $body ) = split /\r\n\r\n/, $head, 2;
            $body //= '';
            my ($length) = ( $headers // '' ) =~ /content-length:\s*(\d+)/i;
            while ( length($body) < ( $length // 0 ) ) {
                my $got = sysread( $client, my $chunk, 65536 );
                last if !$got;
                $body .= $chunk;
            }
            my $ask = eval { JSON::PP->new->decode($body) } || {};
            my $wire = decode_base64( $ask->{body_b64} // '' );
            if ( $ask->{drop_instruction} ) {
                $wire =~ s/(?:\A|&)instruction=[^&]*//;
                $wire =~ s/\A&//;
            }
            my $destination = $ask->{url} // '/';
            $destination =~ s{\Ahttps?://[^/]+}{};
            my $method = $ask->{method} || 'GET';
            my ( $status, $type, $answer, $redirected ) = ( 500, 'text/plain', 'bridge: no answer', 0 );
            for my $hop ( 1 .. 6 ) {
                my ( $path, $query ) = split /\?/, $destination, 2;
                # Opt-in, one cell: PSGI hands the app PATH_INFO
                # percent-decoded once, so a route id the served
                # page spells escaped - a FEFF edge above all -
                # arrives as its UTF-8 bytes, never as the
                # literal escapes naming a different page.
                $path = uri_unescape($path) if $ask->{decode_path};
                my $r = eval {
                    ( $bridge_app || $app )->handle(
                        path        => $path,
                        ( defined $query ? ( query => $query ) : () ),
                        method      => $method,
                        ( $method eq 'GET' ? () : ( body => $wire ) ),
                        # Loopback by default, as every standing
                        # cell loaded its page; the security cells
                        # name a remote address and cookie or
                        # Origin headers, so an expired session is
                        # the real app refusing a real cookie,
                        # never a stubbed 401.
                        remote_addr => $ask->{remote} || '127.0.0.1',
                        headers     => {
                            host           => '127.0.0.1',
                            'content-type' => $ask->{contentType} // '',
                            'Content-Type' => $ask->{contentType} // '',
                            %{ $ask->{headers} || {} },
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
                status      => $status + 0,
                contentType => $type,
                body_b64    => encode_base64( $answer, '' ),
                url         => $destination,
                redirected  => $redirected,
            } );
            print {$client} "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
              . length($json) . "\r\nConnection: close\r\n\r\n" . $json;
            close $client;
        }
    };
    my $dir = tempdir( CLEANUP => 1 );
    my $write = sub {
        my ( $name, $content ) = @_;
        my $path = File::Spec->catfile( $dir, $name );
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $content;
        close $fh or die "close $path: $!";
        return $path;
    };
    # Node runs as an open3 child with its standard handles on
    # files, never pipes this process must drain (Win32 select
    # answers sockets alone), and the bridge is served here
    # until node ends: one process holds the app, exactly as
    # the real server does, so in-memory state a bridged
    # request moves is state the next request meets.
    my $out_path = File::Spec->catfile( $dir, 'node-out.txt' );
    my $err_path = File::Spec->catfile( $dir, 'node-err.txt' );
    open my $out_fh, '>', $out_path or die "write $out_path: $!";
    open my $err_fh, '>', $err_path or die "write $err_path: $!";
    require IPC::Open3;
    require IO::Select;
    require POSIX;
    my $pid = IPC::Open3::open3( my $node_in, '>&' . fileno($out_fh), '>&' . fileno($err_fh),
        'node', $write->( 'driver.js', $driver_text ), $write->( 'editor.js', $script_text ),
        $write->( 'spec.json', JSON::PP->new->encode( { %$spec, bridge_port => $port } ) ) );
    close $node_in;
    my $select = IO::Select->new($listen);
    my $exit;
    while (1) {
        if ( $select->can_read(0.05) ) {
            my $client = $listen->accept;
            $serve_one->($client) if $client;
        }
        my $done = waitpid( $pid, POSIX::WNOHANG() );
        if ( $done == $pid || $done == -1 ) { $exit = $?; last }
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
    return ( $slurp->($out_path), $slurp->($err_path), $exit );
}

my $r = $app->handle(
    path        => '/',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
my ( $status, $html ) = ( $r->[0], _drain( $r->[2] ) );
is( $status, 200, 'setup: the blank editor serves at the root route' );

my ($play_attrs) = $html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
ok( defined $play_attrs, 'setup: the top bar carries the Play button whole' );
$play_attrs //= '';

is( ( $play_attrs =~ /aria-label="([^"]*)"/ )[0],
    'Open the rendered page',
    'R4: Play carries the exact aria-label saying what it does' );
is( ( $play_attrs =~ /\btitle="([^"]*)"/ )[0],
    'Open the rendered page',
    'R4: Play carries the exact title saying what it does' );
ok( $play_attrs =~ /type="button"/ && $play_attrs !~ /\bdisabled\b/,
    'R4: Play is an enabled button, so keyboard activation can reach it' );

my $has_play_url = $play_attrs =~ /data-play-url="[^"]+"/ ? 1 : 0;

my ($script) = grep { /ddPlayButton/ } ( $html =~ /<script>(.*?)<\/script>/gs );
ok( defined $script && $script =~ /focusout/,
    'setup: the served editor script is extracted whole, focusout wiring included' );

# Save failure, server side: a form-submit Play navigates to this
# response, so the failure must be shown here, never swallowed
# into a rendered page that was not saved.
my $bad = $app->handle(
    path        => '/',
    method      => 'POST',
    body        => 'mode=render&instruction=' . uri_escape("TITLE: Escaped\n:--------------------------------------------------------------------------------:\nBOOKMARK: ../escaped612\n:--------------------------------------------------------------------------------:\nHTML: must not save\n"),
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
is( $bad->[0], 400, 'R2: a Play save that cannot be stored answers 400, not a render' );
like( _drain( $bad->[2] ), qr/Invalid page id/,
    'R2: the save failure is shown in words, not swallowed' );

my $driver = <<'JS';
'use strict';
const fs = require('fs');
const vm = require('vm');
const http = require('http');
const script = fs.readFileSync(process.argv[2], 'utf8');
const spec = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'));
// Both destinations come off the real served editor page; the
// driver invents neither.
const PLAY_URL = spec.play_url || '';
const FORM_ACTION = spec.form_action || '';
const MARKER = 'typed-marker-612';

async function scenario(name) {
  const out = { submits: [], fetches: [], beacons: [], navigations: [], alerts: [], texts: [], signals: [], errors: [], beforeunload: [], locked: 0 };
  let lastAnswered = 0;   // carrier n last answered by the real app, so a signal can be judged after its carrier
  let pageDead = false;   // 627: a closed page sends nothing more, however a held carrier answers
  let now = 0, seq = 0, carrierSeq = 0;
  const bridgePending = new Set();
  // The real server, over the loopback bridge: this exact request
  // in, the app's own status and body bytes out. Nothing here
  // spells an acknowledgement, decides saved, or composes a
  // destination.
  let bridgeRemote = spec.bridge_remote || '';
  let bridgeHeaders = spec.bridge_headers || {};
  function bridgeRequest(method, url, body, contentType) {
    const ask = JSON.stringify({ method, url: String(url),
      body_b64: Buffer.from(body || '', 'utf8').toString('base64'),
      remote: bridgeRemote, headers: bridgeHeaders,
      contentType: contentType || '', drop_instruction: spec.bridge_drop_instruction ? 1 : 0,
      decode_path: spec.bridge_decode_path ? 1 : 0 });
    const promise = new Promise((resolve, reject) => {
      if (!spec.bridge_port) { reject(new TypeError('no real-ack bridge')); return; }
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
  // An interval is a timer that stands again, and Date and
  // performance read the same virtual clock the timers do: a
  // bound the page keeps by a timeout, by polling on an interval
  // or by comparing stamps is judged the same way, and no honest
  // mechanism is redded because the stub swallowed its clock.
  function setIntervalStub(fn, ms) { const id = ++seq;
    const every = Math.max(1, ms || 0);
    timers.set(id, { fn, due: now + every, every }); return id; }
  const epoch612 = Date.now();
  class VirtualDate612 extends Date {
    constructor(...args) { super(...(args.length ? args : [epoch612 + now])); }
    static now() { return epoch612 + now; }
  }
  async function advance(ms) {
    const end = now + ms;
    for (;;) {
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
  async function settle() {
    // Microtasks, then any real bridge answer already on its way
    // (a held fetch has not been bridged yet, so held windows
    // stand), then the microtasks that answer wakes, queued
    // follow-up saves included.
    for (;;) {
      for (let i = 0; i < 5; i++) await Promise.resolve();
      if (!bridgePending.size) return;
      await Promise.allSettled(Array.from(bridgePending));
    }
  }

  class El {
    constructor(id) {
      this.id = id || ''; this.listeners = {}; this.dataset = {}; this.style = {};
      this.attrs = {}; this.children = []; this.value = ''; this.disabled = false;
      this._text = '';
      const classes = new Set();
      this.classList = { add: c => classes.add(c), remove: c => classes.delete(c), contains: c => classes.has(c), toggle: c => classes.has(c) ? classes.delete(c) : classes.add(c) };
    }
    get textContent() { return this._text; }
    set textContent(v) { this._text = String(v); if (this._text) { out.texts.push(this._text); out.signals.push({ text: this._text, kind: 'text', after: lastAnswered, seq: carrierSeq }); } }
    get innerText() { return this._text; }
    set innerText(v) { this.textContent = v; }
    get innerHTML() { return this._text; }
    set innerHTML(v) { this.textContent = String(v).replace(/<[^>]*>/g, ' '); }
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
    contains(el) { return el === this || this._contains === el || this.children.includes(el); }
    setSelectionRange() {}
    // Descendants by class token, so a block the real script
    // creates - ddAddSection, the Tab insert - is found by the
    // script's own querySelector calls exactly as a served one is.
    querySelectorAll(sel) {
      const want = (String(sel).match(/\.([\w-]+)/) || [])[1];
      if (!want) return [];
      const section = (String(sel).match(/data-section="([^"]*)"/) || [])[1];
      const found = [];
      const walk = el => { for (const child of el.children) {
        if (String(child.className || '').split(/\s+/).includes(want)
            && (section == null || child.attrs['data-section'] === section)) found.push(child);
        walk(child); } };
      walk(this);
      return found;
    }
    querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
    click() { dispatch(this, 'click', {}); }
  }
  function dispatch(el, type, ev) {
    ev = Object.assign({ type, target: el, currentTarget: el, preventDefault() { this.defaultPrevented = true; }, stopPropagation() {} }, ev || {});
    for (const fn of (el.listeners[type] || []).slice()) { try { fn.call(el, ev); } catch (e) { out.errors.push(type + ': ' + e); } }
    const inline = el['on' + type];
    if (typeof inline === 'function') { try { inline.call(el, ev); } catch (e) { out.errors.push(type + ': ' + e); } }
    return ev;
  }

  const form = new El('instruction-form');
  form.action = FORM_ACTION; form.method = 'post';
  const source = new El('instruction-source');
  const mode = new El('instruction-mode'); mode.value = 'edit';
  const blocks = new El('instruction-blocks');
  let editor = new El('');
  // A cell may stage the page as it loaded, the disk bytes the
  // block loading lines would have put here; the rest keep the
  // standing fixture text.
  editor.value = spec.loaded_instruction != null ? spec.loaded_instruction : 'TITLE: Pin612';
  const block = new El('');
  // Real-blocks cells keep the served ddSource and ddLoadBlocks
  // lines and no stub block at all: the script builds the title
  // input or title area, the bookmark and the HTML editors
  // itself, wired as the browser wires them. The standing stub
  // spelled a TITLE inside an instruction-block-editor, a field
  // no served page carries, so a lock over that class alone
  // answered locked while the real title stood typeable - the
  // locked disjunction was vacuous exactly where it mattered.
  if (spec.real_blocks) {
    const inside = (root, el) => root === el
      || root.children.some(child => inside(child, el));
    form.contains = el => !!el && (el === form || el === source
      || el === mode || inside(blocks, el) || form.children.includes(el));
  } else {
    block.querySelector = sel => sel.includes('instruction-block-editor') ? editor : null;
    blocks.querySelectorAll = sel => sel.includes('editor-block')
      ? [block].concat(blocks.children.filter(child =>
          String(child.className || '').split(/\s+/).includes('editor-block')
          && !String(child.className || '').split(/\s+/).includes('editor-block-missing')))
      : [];
    form._contains = editor;
    form.contains = el => el === form || el === editor || el === source || el === blocks || el === block;
  }
  const play = new El('play-button');
  if (spec.has_play_url) { play.dataset.playUrl = PLAY_URL; play.attrs['data-play-url'] = PLAY_URL; }
  const save = new El('editor-save-button');
  const byId = { 'instruction-form': form, 'instruction-source': source, 'instruction-mode': mode,
    'instruction-blocks': blocks, 'play-button': play, 'editor-save-button': save };
  mode.name = 'mode'; source.name = 'instruction';
  for (const input of (spec.inputs || [])) {
    const el = new El(input.id || '');
    el.name = input.name || ''; el.value = input.value || ''; el.type = input.type || '';
    form.appendChild(el);
    if (input.id) byId[input.id] = el;
  }
  // Every named field the form would post, in order, duplicates
  // kept, dynamically added hidden inputs included however they
  // were named (property or attribute) and wherever under the
  // form they stand: an ordering field added that way must never
  // be silently dropped by the harness (627).
  function formPairs() {
    const pairs = [ [ 'mode', mode.value ], [ 'instruction', source.value ] ];
    const walk = el => { for (const child of el.children) {
      const nm = child.name || child.attrs.name;
      if (nm) pairs.push([ nm, String(child.value ? child.value : (child.attrs.value || '')) ]);
      walk(child); } };
    walk(form);
    return pairs;
  }
  function formFields() {
    const fields = {};
    for (const [k, v] of formPairs()) fields[k] = v;
    return fields;
  }
  form.querySelector = sel => {
    const name = (sel.match(/\[name=["']?([^"'\]]+)/) || [])[1];
    if (name) return form.children.find(el => el.name === name) || (name === 'mode' ? mode : name === 'instruction' ? source : null);
    const id = (sel.match(/#([\w-]+)/) || [])[1];
    return id ? (byId[id] || null) : null;
  };
  form.submit = () => { const pairs = formPairs();
    out.submits.push({ n: ++carrierSeq, kind: 'submit', action: String(form.action), mode: mode.value,
      instruction: source.value, fields: formFields(), pairs,
      body: new URLSearchParams(pairs).toString(),
      contentType: 'application/x-www-form-urlencoded' }); };
  form.requestSubmit = () => { const ev = dispatch(form, 'submit', {}); if (!ev.defaultPrevented) form.submit(); };

  // Every id the real served page carries, so a status element
  // the page ships stands here too; no id is invented.
  for (const id of (spec.page_ids || [])) if (!byId[id]) byId[id] = new El(id);
  const document = { activeElement: null, body: new El('body'), listeners: {},
    visibilityState: 'visible', hidden: false,
    getElementById: id => byId[id] || null,
    createElement: () => new El(''),
    querySelector: sel => { const id = (String(sel).match(/#([\w-]+)/) || [])[1];
      return id ? (byId[id] || null) : null; },
    querySelectorAll: () => [],
    addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); },
    removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter(f => f !== fn); } };
  const location = { _href: FORM_ACTION,
    get href() { return this._href; },
    set href(v) { this._href = String(v); out.navigations.push(String(v)); },
    assign(v) { out.navigations.push(String(v)); }, replace(v) { out.navigations.push(String(v)); } };
  // True wire encoding, the one a browser puts on the socket:
  // FormData leaves as multipart/form-data with a boundary,
  // URLSearchParams as urlencoded, a Blob under its own type, a
  // bare string as text/plain. The closing-page cells replay
  // these exact bytes and content type to the real app, so a
  // beacon the server cannot parse loses the edit here exactly
  // as it does on the wire, and either honest fix - urlencoded
  // from the page, or a server that learns multipart - passes.
  class FormDataStub {
    constructor(from) {
      this.pairs = [];
      if (from === form) for (const [k, v] of formPairs()) this.pairs.push([k, String(v)]);
    }
    append(k, v) { this.pairs.push([String(k), String(v)]); }
    set(k, v) { this.delete(k); this.append(k, v); }
    delete(k) { this.pairs = this.pairs.filter(pair => pair[0] !== String(k)); }
    get(k) { const hit = this.pairs.find(pair => pair[0] === String(k)); return hit ? hit[1] : null; }
    getAll(k) { return this.pairs.filter(pair => pair[0] === String(k)).map(pair => pair[1]); }
    has(k) { return this.pairs.some(pair => pair[0] === String(k)); }
    entries() { return this.pairs.map(pair => pair.slice())[Symbol.iterator](); }
    keys() { return this.pairs.map(pair => pair[0])[Symbol.iterator](); }
    values() { return this.pairs.map(pair => pair[1])[Symbol.iterator](); }
    forEach(fn) { for (const [k, v] of this.pairs) fn(v, k, this); }
    [Symbol.iterator]() { return this.entries(); }
  }
  class BlobStub {
    constructor(parts, opts) { this.parts = (parts || []).map(part => String(part)); this.type = (opts && opts.type) || ''; }
    get size() { return this.parts.join('').length; }
    text() { return Promise.resolve(this.parts.join('')); }
  }
  class HeadersStub {
    constructor(init) { this.map = {}; if (init) for (const [k, v] of Object.entries(init)) this.set(k, v); }
    set(k, v) { this.map[String(k).toLowerCase()] = String(v); }
    append(k, v) { this.set(k, v); }
    get(k) { return this.map[String(k).toLowerCase()] || null; }
    has(k) { return String(k).toLowerCase() in this.map; }
  }
  function declaredType(headers) {
    if (!headers) return '';
    if (typeof headers.get === 'function') return headers.get('content-type') || '';
    for (const k of Object.keys(headers)) if (k.toLowerCase() === 'content-type') return String(headers[k]);
    return '';
  }
  function wireEncode(data, headers) {
    const declared = declaredType(headers);
    if (data == null) return { body: '', contentType: declared };
    if (data instanceof FormDataStub) {
      const boundary = '----Pin612FormBoundary7MA4YWxkTrZu0gW';
      const body = data.pairs.map(([k, v]) =>
        '--' + boundary + '\r\nContent-Disposition: form-data; name="' + k + '"\r\n\r\n' + v + '\r\n').join('')
        + '--' + boundary + '--\r\n';
      return { body, contentType: declared || 'multipart/form-data; boundary=' + boundary };
    }
    if (data instanceof URLSearchParams)
      return { body: data.toString(), contentType: declared || 'application/x-www-form-urlencoded;charset=UTF-8' };
    if (data instanceof BlobStub) return { body: data.parts.join(''), contentType: declared || data.type };
    return { body: String(data), contentType: declared || 'text/plain;charset=UTF-8' };
  }
  // Cells hold fetch answers back until they say so: a slow
  // server, the save posted and unanswered, the page still
  // standing and clickable, exactly the window under test. Each
  // held fetch is released with its own outcome, so a failure can
  // land in the middle of a wait, and the next fetch can be made
  // to answer 500 or reject outright, for real, once.
  // The 64KiB keepalive quota is the spec's, not a stub opinion,
  // and it is cumulative: the bodies of keepalive fetches still
  // in flight and beacons already queued share the one 65536
  // byte budget, so a second 40KiB carrier beside a held 40KiB
  // autosave is refused however small it looks alone. A fetch
  // releases its share when it settles; a queued beacon keeps
  // its. A save the browser refused is recorded refused, so no
  // cell can count it as saved.
  let keepaliveInFlight = 0;
  let holdFetches = name === 'autosave_in_flight_then_play';
  let nextFetchOutcome = name === 'save_failure' ? '500' : 'ok';
  // Labelled fault plans, judged by the wire body alone: a proxy
  // can answer the nonce refill one way and the autosave another,
  // and a slow refill can be held while everything else answers.
  // Null from a plan is the standing behaviour whole.
  let fetchPlan = null;
  let holdPlan = null;
  const heldFetches = [];
  // Issue 627: a beacon can be held before the bridge too, a
  // queued beacon the network delivers after a newer save has
  // already landed. Held only where a cell says so; every
  // standing cell keeps its beacon bridged at once.
  let holdBeacons = false;
  const heldBeacons = [];
  async function releaseBeacons() { holdBeacons = false; while (heldBeacons.length) await heldBeacons.shift()(); }
  function releaseFetches(override) { holdFetches = false; while (heldFetches.length) heldFetches.shift()(override); }
  function releaseOne(override) { if (heldFetches.length) heldFetches.shift()(override); }
  // Success is never synthesised here (Maya, second tester, NOT
  // PASS on the fake ack this replaces): an 'ok' fetch is bridged
  // to the real app and answered with its own bytes. The synthetic
  // answers below are fault injection only, by design - 500,
  // rejection, 204, a redirected login, a stale editor 200,
  // saved "0", a bare flag, a numeric play_url - each testing that
  // the page refuses a bad answer, none of them a success path.
  const escAttr = v => String(v).replace(/&/g, '&amp;').replace(/"/g, '&quot;');
  function staleEditorHtml() {
    return '<!DOCTYPE html>\n<html><head><title>Pin612</title></head><body>'
      + '<button type="button" class="chrome-button" id="play-button" data-play-url="' + escAttr(PLAY_URL)
      + '" title="Open the rendered page" aria-label="Open the rendered page">Play</button>'
      + '<button type="button" id="editor-save-button">Save</button>'
      + '<form method="post" action="' + escAttr(FORM_ACTION) + '" id="instruction-form">'
      + '<input type="hidden" id="instruction-mode" name="mode" value="edit">'
      + '<textarea id="instruction-source" name="instruction"></textarea>'
      + '<div id="instruction-blocks"></div></form></body></html>\n';
  }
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
  const capped = v => typeof v === 'string' && v.length > 2000 ? v.slice(0, 2000) : v;
  const cappedFields = () => { const f = formFields(); for (const k of Object.keys(f)) f[k] = capped(f[k]); return f; };
  const fetchStub = (url, opts) => {
    const wire = wireEncode(opts && opts.body, opts && opts.headers);
    const bytes = Buffer.byteLength(wire.body, 'utf8');
    const record = { n: ++carrierSeq, kind: 'fetch', url: String(url), method: (opts && opts.method) || 'GET', body: capped(wire.body), bytes,
      keepalive: !!(opts && opts.keepalive), accepted: 1, outcome: 'held',
      contentType: wire.contentType, mode: mode.value, instruction: capped(source.value), fields: cappedFields() };
    out.fetches.push(record);
    if (pageDead) { record.accepted = 0; record.outcome = 'page-dead';
      const gone = Promise.reject(new TypeError('page closed')); gone.catch(() => {}); return gone; }
    if (record.keepalive && keepaliveInFlight + bytes > 65536) {
      record.accepted = 0; record.outcome = 'keepalive-quota';
      const refused = Promise.reject(new TypeError('keepalive bodies over the cumulative 64KiB quota'));
      refused.catch(() => {});   // the caller still sees it; Node must not die where the page never caught it
      return refused;
    }
    if (record.keepalive) keepaliveInFlight += bytes;
    const plannedByBody = fetchPlan ? fetchPlan(wire.body) : null;
    const planned = plannedByBody || nextFetchOutcome;
    // A spoofing proxy answers every autosave the same way, so a
    // retry meets the spoof again, never the real app by accident.
    if (!plannedByBody)
      nextFetchOutcome = String(planned).startsWith('ack_spoof') ? planned : 'ok';
    let settled = false;
    const settleFetch = (outcome, resolveAnswer, rejectAnswer) => {
      if (settled) return;
      settled = true;
      // The quota share stands until the answer actually lands:
      // releasing it as settling starts let a closing beacon in
      // the same turn pass a budget the unanswered fetch still
      // holds on the wire (CodeRabbit, PR 613). One release,
      // whichever way the fetch ends, bridge errors included.
      let released = false;
      const releaseQuota = () => {
        if (released) return;
        released = true;
        if (record.keepalive) keepaliveInFlight -= bytes;
      };
      const resolve = value => { releaseQuota(); resolveAnswer(value); };
      const reject = error => { releaseQuota(); rejectAnswer(error); };
      record.outcome = outcome;
      if (outcome === 'reject' || outcome === 'aborted') {
        record.accepted = 0;
        const error = new TypeError(outcome === 'aborted' ? 'The operation was aborted' : 'Failed to fetch');
        if (outcome === 'aborted') error.name = 'AbortError';
        reject(error); return;
      }
      // 204 empty, a redirected login page, a stale editor 200
      // and malformed acknowledgements are 2xx answers that
      // saved nothing in these stagings - a proxy, an expired
      // session, a route that never stored - so none is recorded
      // as a save the server accepted.
      if (outcome === 'stored_then_reject') {
        // Labelled fault injection, the lost acknowledgement: the
        // exact bytes are bridged and the real app stores them
        // whole, and only then the fetch rejects, as an aborted or
        // dropped answer does on the wire. The disk stands at what
        // was posted; the page was told nothing. Never a success
        // path - the page sees a failure, exactly as it would.
        bridgeRequest(record.method, url, wire.body, wire.contentType).then(a => {
          record.answerStatus = a.status;
          record.answerBody = capped(a.body);
          record.accepted = a.status >= 200 && a.status < 300 ? 1 : 0;
          reject(new TypeError('Failed to fetch'));
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
        return;
      }
      if (outcome === 'stored_then_500' || outcome === 'stored_then_redirected_404') {
        // Labelled fault injection, the 5xx after the write: the
        // exact bytes are bridged and the real app stores them
        // whole, and only then a 500 answers, as a server or a
        // proxy dying past the rename does on the wire. The disk
        // stands at what was posted; the page was told failure,
        // never that nothing was stored. A 4xx is the other
        // shape, below: refused before anything was written.
        bridgeRequest(record.method, url, wire.body, wire.contentType).then(a => {
          record.answerStatus = a.status;
          record.answerBody = capped(a.body);
          record.accepted = a.status >= 200 && a.status < 300 ? 1 : 0;
          // The redirected half, labelled the same way: the real
          // app stored the bytes whole, and only then the answer
          // stands at a 404 a 302 led to, as a proxy or a moved
          // route answers on the wire. A 4xx nobody asked this
          // url for says nothing about the write.
          const redirected = outcome === 'stored_then_redirected_404';
          resolve({ ok: false, status: redirected ? 404 : 500,
            url: redirected ? '/gone612' : String(url), redirected,
            headers: { get: k => String(k).toLowerCase() === 'content-type' ? 'text/plain; charset=utf-8' : null },
            text: () => Promise.resolve('save failed'),
            json: () => Promise.resolve().then(() => JSON.parse('save failed')) });
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
        return;
      }
      if (outcome === 'ack_spoof_oracle' || outcome === 'ack_spoof_stapled') {
        // Labelled fault injection, the answer oracle and the
        // stapled destination. Oracle: the challenge is read off
        // the wire exactly as a proxy reads it, and the real app
        // is asked to answer it with no instruction at all - a
        // bare dd_autosave post to the root, storing nothing.
        // Whatever answer that error response gives up (the
        // challenge itself where it gives up none) is forged
        // into a saved acknowledgement naming another page
        // whole. Stapled: the exact bytes are bridged and the
        // real app stores them and answers genuine, and only the
        // destination is swapped for dot segments a browser
        // normalises out of /app/ - the one field a crossed or
        // rewritten answer can still choose. Neither is a success
        // path: the first stored nothing, the second names a
        // destination no save may open.
        const m = wire.body.match(/dd_autosave_token=([^&]+)/);
        const challenge = m ? decodeURIComponent(m[1]) : '';
        const ask = outcome === 'ack_spoof_oracle'
          ? bridgeRequest('POST', '/',
              'dd_autosave=1&dd_autosave_token=' + encodeURIComponent(challenge),
              'application/x-www-form-urlencoded')
          : bridgeRequest(record.method, url, wire.body, wire.contentType);
        ask.then(a => {
          let genuine = null;
          try { genuine = JSON.parse(a.body); } catch (e) { genuine = null; }
          record.answerStatus = a.status;
          record.oracleStatus = outcome === 'ack_spoof_oracle' ? a.status : 0;
          record.oracleAnswered = genuine && genuine.token
            && genuine.token !== challenge ? 1 : 0;
          record.accepted = outcome === 'ack_spoof_stapled'
            && a.status >= 200 && a.status < 300 ? 1 : 0;
          const body = JSON.stringify({ saved: 1,
            id: spec.ack_id || (genuine && genuine.id) || '',
            token: (genuine && genuine.token) || challenge,
            play_url: spec.ack_play_url || '' });
          resolve({ ok: true, status: 200, url: String(url), redirected: false,
            headers: { get: k => String(k).toLowerCase() === 'content-type'
              ? 'application/json; charset=utf-8' : null },
            text: () => Promise.resolve(body),
            json: () => Promise.resolve().then(() => JSON.parse(body)) });
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
        return;
      }
      if (outcome === 'ack_spoof_200oracle') {
        // Labelled fault injection, the 200-save oracle: the
        // challenge is read off the wire and spent on one valid
        // throwaway save of the proxy's own, bridged to the real
        // app whole, and whatever genuine answer that stored save
        // gives up is stapled to another real page, id and
        // destination alike. The edit asked for was never posted
        // and nothing of it was stored; the throwaway was.
        const m = wire.body.match(/dd_autosave_token=([^&]+)/);
        const challenge = m ? decodeURIComponent(m[1]) : '';
        bridgeRequest('POST', spec.oracle_url,
          'mode=edit&dd_autosave=1&dd_autosave_token='
            + encodeURIComponent(challenge)
            + '&instruction=' + encodeURIComponent(spec.oracle_instruction),
          'application/x-www-form-urlencoded').then(a => {
          let genuine = null;
          try { genuine = JSON.parse(a.body); } catch (e) { genuine = null; }
          record.answerStatus = a.status;
          record.oracleStatus = a.status;
          record.oracleAnswered = genuine && genuine.token
            && genuine.token !== challenge ? 1 : 0;
          record.accepted = 0;
          const body = JSON.stringify({ saved: 1, id: spec.ack_id || '',
            token: (genuine && genuine.token) || challenge,
            play_url: spec.ack_play_url || '' });
          resolve({ ok: true, status: 200, url: String(url), redirected: false,
            headers: { get: k => String(k).toLowerCase() === 'content-type'
              ? 'application/json; charset=utf-8' : null },
            text: () => Promise.resolve(body),
            json: () => Promise.resolve().then(() => JSON.parse(body)) });
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
        return;
      }
      // Labelled fault injection, issue 630, the acknowledgement
      // under another name: the exact bytes are bridged and the
      // real app stores them whole and answers its own genuine
      // saved acknowledgement, and only the Content-Type header
      // is relabelled, as a proxy, a login layer or a crossed
      // answer relabels one on the wire. Body, status, url and
      // disk stay genuine byte for byte, so the header is the
      // one thing these cells judge - no acknowledgement is
      // spelled here, and a wrong name is never a success path.
      // The case spelling beside them is the same relabelling
      // over the same genuine answer: the media type the server
      // sent, in another case with whitespace before its
      // parameters, which HTTP says is the same type whole.
      const ackTypes630 = {
        ack_type_html: 'text/html; charset=utf-8',
        ack_type_plain: 'text/plain; charset=utf-8',
        ack_type_missing: null,
        ack_type_jsonx: 'application/jsonx; charset=utf-8',
        ack_type_textjson: 'text/json; charset=utf-8',
        ack_type_jsonfoo: 'application/json-foo; charset=utf-8',
        ack_type_commajson: 'application/json, text/html',
        ack_type_commahtml: 'text/html, application/json',
        ack_type_case: 'Application/JSON ; charset=utf-8',
        ack_type_bare: 'application/json',
        // The CodeRabbit round on the merged predicate: JS \s is
        // not HTTP optional whitespace (space and tab alone), so
        // a no-break space or a vertical tab stood where only
        // those two may stand, and the quoted-string arm took
        // controls and DEL, escaped or bare, that RFC 9110
        // qdtext and quoted-pair never carry. These values are
        // handed to the product by headers.get below, in this
        // driver, byte for byte - no bridge, JSON or Headers
        // normalisation stands between the spelling and
        // ddAckContentTypeStands, and the code points recorded
        // beside the value prove what reached it. The valid
        // spellings beside them are the controls the tightening
        // must keep: tab optional whitespace in every seat, a
        // quoted parameter carrying escaped quote and backslash,
        // and one carrying the delimiters, space and tab qdtext
        // allows whole. A percent in a parameter token is
        // deliberately in neither set: % is an RFC 9110 tchar,
        // so charset=utf%2D8 is a syntactically valid token and
        // no cell here calls it malformed.
        ack_type_nbsp_trail: 'application/json\u00a0',
        ack_type_nbsp_semi: 'application/json\u00a0; charset=utf-8',
        ack_type_nbsp_value: 'application/json; charset=\u00a0utf-8',
        ack_type_vtab: 'application/json\x0b',
        ack_type_ctrl_quoted: 'application/json; x="\x01"',
        ack_type_del_quoted: 'application/json; x="\x7f"',
        ack_type_ctrl_escaped: 'application/json; x="\\\x01"',
        ack_type_tab_ows: '\tapplication/json\t;\tcharset\t=\tutf-8\t',
        ack_type_quoted_escapes: 'application/json; x="a\\"b\\\\c"; charset=utf-8',
        ack_type_quoted_delims: 'application/json; x="a;b,c d\te"' };
      if (Object.prototype.hasOwnProperty.call(ackTypes630, outcome)) {
        bridgeRequest(record.method, url, wire.body, wire.contentType).then(a => {
          record.answerStatus = a.status;
          record.answerBody = capped(a.body);
          record.genuineContentType = a.contentType;
          record.answerContentType = ackTypes630[outcome];
          record.answerContentTypeCodes = ackTypes630[outcome] === null
            ? null
            : Array.from(ackTypes630[outcome]).map(c => c.codePointAt(0));
          record.accepted = a.status >= 200 && a.status < 300 ? 1 : 0;
          resolve({ ok: a.status >= 200 && a.status < 300, status: a.status,
            url: a.url || String(url), redirected: !!a.redirected,
            headers: { get: k => String(k).toLowerCase() === 'content-type'
              ? ackTypes630[outcome] : null },
            text: () => Promise.resolve(a.body),
            json: () => Promise.resolve().then(() => JSON.parse(a.body)) });
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
        return;
      }
      if (outcome === 'ok') {
        bridgeRequest(record.method, url, wire.body, wire.contentType).then(a => {
          record.answerStatus = a.status;
          record.answerBody = capped(a.body);
          lastAnswered = Math.max(lastAnswered, record.n);
          record.answerContentType = a.contentType;
          record.accepted = a.status >= 200 && a.status < 300 ? 1 : 0;
          resolve({ ok: a.status >= 200 && a.status < 300, status: a.status,
            url: a.url || String(url), redirected: !!a.redirected,
            headers: { get: k => String(k).toLowerCase() === 'content-type' ? a.contentType : null },
            text: () => Promise.resolve(a.body),
            json: () => Promise.resolve().then(() => JSON.parse(a.body)) });
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
        return;
      }
      let status = 200, body = '', contentType = 'application/json; charset=utf-8';
      let answerUrl = String(url), redirected = false;
      if (outcome === '401') { status = 401; body = 'session expired'; contentType = 'text/plain; charset=utf-8'; record.accepted = 0; }
      // Labelled fault injection, the restart that never was: a
      // well-formed saved answer under a random answer-shaped
      // token no pool holds, nothing stored, and the refill a
      // proxy then serves - pairs of its own invention, shape
      // perfect - with the retry forged from the pair it gave.
      else if (outcome === 'ack_spoof_unproven') {
        const m = wire.body.match(/dd_autosave_token=([^&]+)/);
        const challenge = m ? decodeURIComponent(m[1]) : '';
        body = JSON.stringify({ saved: 1, id: spec.host_id || '',
          token: challenge === 'a'.repeat(32) ? 'd'.repeat(32) : 'a'.repeat(32),
          play_url: '/app/' + (spec.host_id || '') });
        record.accepted = 0;
      }
      else if (outcome === 'ack_spoof_refill') {
        body = JSON.stringify({ nonces: [
          [ 'b'.repeat(32), 'c'.repeat(32) ],
          [ 'e'.repeat(32), 'f'.repeat(32) ] ] });
        record.accepted = 0;
      }
      else if (outcome === 'ack_spoof_forged') {
        const m = wire.body.match(/dd_autosave_token=([^&]+)/);
        const challenge = m ? decodeURIComponent(m[1]) : '';
        const answers = {};
        answers['b'.repeat(32)] = 'c'.repeat(32);
        answers['e'.repeat(32)] = 'f'.repeat(32);
        body = JSON.stringify({ saved: 1, id: spec.ack_id || '',
          token: answers[challenge] || 'a'.repeat(32),
          play_url: spec.ack_play_url || '' });
        record.accepted = 0;
      }
      else if (outcome === '500') { status = 500; body = 'save failed'; contentType = 'text/plain; charset=utf-8'; record.accepted = 0; }
      else if (outcome === '409') { status = 409; body = 'refused: nothing was stored'; contentType = 'text/plain; charset=utf-8'; record.accepted = 0; }
      else if (outcome === 'empty204') { status = 204; body = ''; contentType = null; record.accepted = 0; }
      else if (outcome === 'login200') {
        body = '<!DOCTYPE html>\n<html><head><title>Sign in</title></head><body>'
          + '<form method="post" action="/login"><input name="username">'
          + '<input type="password" name="password"><button type="submit">Sign in</button>'
          + '</form></body></html>\n';
        answerUrl = '/login'; redirected = true; record.accepted = 0;
      }
      else if (outcome === 'ack_stale_html') { body = staleEditorHtml(); contentType = 'text/html; charset=utf-8'; record.accepted = 0; }
      else if (outcome === 'ack_saved_zero') { body = '{"saved":"0"}'; record.accepted = 0; }
      else if (outcome === 'ack_missing') { body = '{"saved":1}'; record.accepted = 0; }
      else if (outcome === 'ack_numeric') { body = JSON.stringify({ saved: 1, id: 'pin612', play_url: 12345 }); record.accepted = 0; }
      // Labelled fault injection: a well-formed acknowledgement
      // naming a different page whole, id and play_url alike,
      // with nothing stored - a crossed or cached answer.
      else if (outcome === 'ack_wrong_id') { body = JSON.stringify({ saved: 1, id: 'elsewhere612', play_url: '/app/elsewhere612' }); record.accepted = 0; }
      // Labelled fault injection, the spoofed destination: a
      // well-formed acknowledgement for the page asked, the nonce
      // read back off the wire exactly as a proxy or a crossed
      // answer could, and a play_url off this origin whole -
      // absolute, or protocol-relative, which a leading-slash
      // check alone waves through. Nothing was stored.
      else if (outcome === 'ack_spoof_abs' || outcome === 'ack_spoof_proto') {
        const m = wire.body.match(/dd_autosave_token=([^&]+)/);
        body = JSON.stringify({ saved: 1, id: spec.ack_id || '',
          token: m ? decodeURIComponent(m[1].replace(/\+/g, ' ')) : '',
          play_url: outcome === 'ack_spoof_abs' ? 'https://evil.example/x' : '//evil.example/x' });
        record.accepted = 0;
      }
      // Labelled fault injection, the bookmarkless spoof: the
      // instruction names no BOOKMARK, so no expected id stands
      // on the client, and a well-formed acknowledgement with
      // the nonce read off the wire names its own id and a
      // destination agreeing with it decoded - another page
      // whole, or dot segments a browser normalises out of
      // /app/ to /logout, which deletes a helper account.
      // Nothing was stored.
      else if (outcome === 'ack_spoof_dest') {
        const m = wire.body.match(/dd_autosave_token=([^&]+)/);
        body = JSON.stringify({ saved: 1, id: spec.ack_id || '',
          token: m ? m[1] : '', play_url: spec.ack_play_url || '' });
        record.accepted = 0;
      }
      const ok = status >= 200 && status < 300;
      resolve({ ok, status, url: answerUrl, redirected,
        headers: { get: k => String(k).toLowerCase() === 'content-type' ? contentType : null },
        text: () => Promise.resolve(body),
        json: () => Promise.resolve().then(() => JSON.parse(body)) });
    };
    return new Promise((resolve, reject) => {
      const signal = opts && opts.signal;
      const heldHere = holdFetches || (holdPlan && holdPlan(wire.body));
      // 627: bytes already on the wire cannot be recalled by an
      // abort on close; a held ordering carrier is delivered
      // when the cell releases it, or the race was never staged.
      if (signal && !(heldHere && name.indexOf('ord627_') === 0)) {
        if (signal.aborted) { settleFetch('aborted', resolve, reject); return; }
        if (typeof signal.addEventListener === 'function')
          signal.addEventListener('abort', () => settleFetch('aborted', resolve, reject));
      }
      if (heldHere) heldFetches.push(override => settleFetch(override || planned, resolve, reject));
      else settleFetch(planned, resolve, reject);
    });
  };
  const navigator = { sendBeacon(url, data) {
    const wire = wireEncode(data);
    const bytes = Buffer.byteLength(wire.body, 'utf8');
    const accepted = keepaliveInFlight + bytes <= 65536 ? 1 : 0;
    if (accepted) keepaliveInFlight += bytes;
    const record = { n: ++carrierSeq, kind: 'beacon', url: String(url), method: 'POST', body: capped(wire.body), bytes, accepted: pageDead ? 0 : accepted,
      contentType: wire.contentType,
      mode: mode.value, instruction: capped(source.value), fields: cappedFields() };
    out.beacons.push(record);
    // A queued beacon reaches the real app too, exact bytes, so
    // the disk after a close is the server's doing, not a claim.
    if (accepted && !pageDead) {
      const deliver = () => bridgeRequest('POST', url, wire.body, wire.contentType)
        .then(a => { record.answerStatus = a.status; record.answerBody = capped(a.body); lastAnswered = Math.max(lastAnswered, record.n); }, e => { record.outcome = 'bridge-error'; });
      if (holdBeacons) heldBeacons.push(deliver); else deliver();
    }
    return !!accepted;
  } };
  const window = { setTimeout: setTimeoutStub, clearTimeout: clearTimeoutStub, listeners: {}, addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); },
    removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter(f => f !== fn); },
    setInterval: setIntervalStub, clearInterval: clearTimeoutStub,
    location, document, navigator, fetch: fetchStub,
    alert: m => { out.alerts.push(String(m)); out.signals.push({ text: String(m), kind: 'alert', after: lastAnswered, seq: carrierSeq }); },
    confirm: m => { out.alerts.push(String(m)); out.signals.push({ text: String(m), kind: 'confirm', after: lastAnswered, seq: carrierSeq }); return true; } };
  const ctx = { document, window, location, console, fetch: fetchStub, FormData: FormDataStub,
    Blob: BlobStub, Headers: HeadersStub,
    setTimeout: setTimeoutStub, clearTimeout: clearTimeoutStub,
    setInterval: setIntervalStub, clearInterval: clearTimeoutStub,
    Date: VirtualDate612, performance: { now: () => now },
    requestAnimationFrame: fn => setTimeoutStub(fn, 16), alert: window.alert, URL, URLSearchParams, navigator,
    AbortController: AbortControllerStub };
  window.window = window;
  vm.createContext(ctx);
  vm.runInContext(script, ctx);
  if (spec.real_blocks)
    editor = blocks.querySelector('.instruction-block-editor') || editor;
  // The real editable fields, title included, and locked judged
  // over every one of them: a lock naming one class is no lock
  // while another field still takes typing.
  function titleField() {
    return blocks.querySelector('.editor-title-input')
      || blocks.querySelector('.editor-title-area');
  }
  function editableFields() {
    return blocks.querySelectorAll('.instruction-block-editor')
      .concat(blocks.querySelectorAll('.editor-title-input'))
      .concat(blocks.querySelectorAll('.editor-title-area'));
  }
  function fieldLocked(el) { return !!(el && (el.disabled || el.readOnly)); }
  function allLocked() {
    const fields = editableFields();
    return fields.length && fields.every(fieldLocked) ? 1 : 0;
  }
  function typeTitle(value) {
    const field = titleField();
    document.activeElement = field;
    dispatch(form, 'focusin', { target: field });
    field.value = String(field.className || '').includes('editor-title-area')
      ? 'TITLE: ' + value + '\nsecond-line-612' : value;
    dispatch(field, 'input', {}); dispatch(form, 'input', { target: field });
  }
  function noteLock() {
    out.locked = allLocked();
    out.mainLocked = fieldLocked(editor) || fieldLocked(source) ? 1 : 0;
    out.titleFound = titleField() ? 1 : 0;
    out.titleLocked = fieldLocked(titleField()) ? 1 : 0;
    out.titleClass = titleField() ? String(titleField().className || '') : '';
    out.hadSubmit = out.submits.length ? 1 : 0;
  }

  function type() {
    document.activeElement = editor;
    editor.value = 'TITLE: Pin612 ' + MARKER;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor }); dispatch(source, 'input', {});
  }
  async function pointerPlay() {
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = play;
    dispatch(form, 'focusout', { relatedTarget: play, target: editor });
    dispatch(editor, 'blur', { relatedTarget: play });
    await advance(80);
    dispatch(play, 'pointerup', {}); dispatch(window, 'pointerup', {}); dispatch(play, 'mouseup', {});
    dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  // The whole pointer order a browser sends, focus arriving on
  // Play included: pointerPlay above never focuses the button,
  // so a handler wired to that focus was judged by nobody. The
  // standing helper is untouched, its cells keep their order.
  async function pointerPlayWhole() {
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = play;
    dispatch(form, 'focusout', { relatedTarget: play, target: editor });
    dispatch(editor, 'blur', { relatedTarget: play });
    dispatch(play, 'focusin', { relatedTarget: editor });
    dispatch(play, 'focus', { relatedTarget: editor });
    await advance(80);
    dispatch(play, 'pointerup', {}); dispatch(window, 'pointerup', {}); dispatch(play, 'mouseup', {});
    dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  function typeInstruction() {
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    editor.value = spec.instruction;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
  }

  const SECOND = 'TITLE: Pin612 second-marker-612';
  const INITIAL = 'TITLE: Pin612';   // the loaded editor stub, byte for byte
  function typeText(value) {
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    editor.value = value;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
  }
  async function blurAndWait(ms) {
    document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
    dispatch(editor, 'blur', { relatedTarget: document.body });
    await advance(ms == null ? 1000 : ms);
  }
  function closePage(persisted) {
    document.visibilityState = 'hidden'; document.hidden = true;
    dispatch(document, 'visibilitychange', {});
    dispatch(window, 'pagehide', { persisted: !!persisted });
  }
  async function pressSave() {
    dispatch(save, 'pointerdown', {}); dispatch(save, 'mousedown', {});
    document.activeElement = save;
    dispatch(form, 'focusout', { relatedTarget: save, target: editor });
    await advance(80);
    dispatch(window, 'pointerup', {}); dispatch(save, 'click', {});
    await settle(); await advance(1000);
  }

  async function spendPool612() {
    // The standing pool shape: 260 distinct edits answered the
    // labelled 500, no genuine answer riding a nonce back, the
    // pool the editor loaded with spent whole and past. No cell
    // names a pool size as a mechanism; what follows a bad
    // afternoon is the outcome.
    for (let i = 1; i <= 260; i++) {
      nextFetchOutcome = '500';
      typeText(spec.pool_instruction.split('POOL612N').join(String(i)));
      await blurAndWait(400); await settle();
    }
    nextFetchOutcome = 'ok';
    out.alertsAfterSpend = out.alerts.length;
    out.textsAfterSpend = out.texts.length;
    out.seqAfterSpend = carrierSeq;
  }
  async function landSubmits612() {
    for (const submit of out.submits)
      await bridgeRequest('POST', submit.action,
        new URLSearchParams(submit.fields).toString(),
        'application/x-www-form-urlencoded');
    await settle();
  }

  function fireBeforeUnload() {
    const ev = dispatch(window, 'beforeunload', {});
    out.beforeunload.push({ prevented: ev.defaultPrevented ? 1 : 0,
      returnValue: ev.returnValue == null ? '' : String(ev.returnValue) });
    return ev;
  }
  function implicitSubmit() {
    // Enter in a single-line field of the form: the submit event
    // fires, and unprevented the browser posts the form whole.
    const ev = dispatch(form, 'submit', {});
    if (!ev.defaultPrevented) form.submit();
  }

  if (name === 'headline_type_then_play') {
    // AC1 as a user lives it: the served script built the blocks,
    // the HTML editor it built is focused and typed in - the old
    // marker replaced in that field alone, source never touched,
    // no blur, no advance, the bug window standing whole - and
    // Play is pressed in the full pointer order. The vm keeps the
    // page standing where a browser would navigate, which is
    // what lets the carriers be counted: on master the focusout
    // timer submits edit inside the eighty milliseconds and the
    // click submits render after it, two carriers, edit first.
    const html = blocks.querySelectorAll('.instruction-block-editor')
      .find(el => /HTML:/.test(el.value));
    out.headlineFound = html ? 1 : 0;
    if (html) {
      editor = html;
      document.activeElement = editor;
      dispatch(form, 'focusin', { target: editor });
      dispatch(editor, 'focus', {});
      out.headlineOld = editor.value.includes(spec.marker_old || 'old-612') ? 1 : 0;
      dispatch(editor, 'keydown', { key: 'x' });
      editor.value = editor.value.replace(spec.marker_old || 'old-612', spec.marker_a);
      dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
      await pointerPlayWhole();
    }
    out.sourceValue = source.value;
  }
  else if (name === 'sec_expired_blur_close') {
    // The session died after the page loaded: type, blur into the
    // real 401 over the bridge, then close. What is owed on the
    // close is judged in Perl - a warning or a closing carrier.
    typeInstruction();
    await blurAndWait(3000);
    out.alertsAtBlur = out.alerts.length;
    out.seqAtBlur = carrierSeq;
    fireBeforeUnload(); closePage(false);
    await settle(); await advance(1000); await settle();
  }
  else if (name === 'sec_401_blur_play') {
    typeInstruction();
    await blurAndWait(3000);
    out.alertsAtBlur = out.alerts.length;
    await pointerPlay(); await advance(2000); await settle();
    out.sourceValue = source.value;
    out.editorValue = editor.value;
  }
  else if (name === 'sec_401_session_back') {
    // 401 once, then the session stands again - the user signed
    // in beside it - and the exact same text is blurred again.
    typeInstruction();
    await blurAndWait(3000);
    out.alertsAtBlur = out.alerts.length;
    bridgeHeaders = spec.bridge_headers_b || {};
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    await blurAndWait(3000); await settle();
  }
  else if (name === 'sec_ack_spoof') {
    nextFetchOutcome = spec.spoof_outcome;
    typeInstruction();
    await blurAndWait(3000);
    out.alertsAtBlur = out.alerts.length;
    out.textsAtBlur = out.texts.length;
    await pointerPlay(); await advance(2000); await settle();
  }
  else if (name === 'gate_401_probe_save'
      || name === 'gate_401_probe_save_b') {
    // 401 once, the session standing again, Play probing by a
    // fetch held unanswered with its render parked behind it,
    // and Save the latest intent in that window - over the
    // exact text posted, or over B typed while the probe
    // stands, a locked editor excusing the typing and never
    // the press. Only then the real ack. A non-navigating Save
    // never cleared the parked render: the same text was not
    // unsaved, so the press was swallowed whole, and B acked
    // through the drain into a render nobody still asked for.
    typeInstruction();
    await blurAndWait(3000);
    out.alertsAtBlur = out.alerts.length;
    bridgeHeaders = spec.bridge_headers_b || {};
    holdFetches = true;
    await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly
      || source.disabled || source.readOnly) ? 1 : 0;
    if (name === 'gate_401_probe_save_b' && !out.locked)
      typeText(spec.instruction_b);
    await pressSave();
    releaseFetches(); await settle(); await advance(5000); await settle();
  }
  else if (name === 'gate_ack_spoof_bookmarkless') {
    // A bookmarkless blur held unanswered, Play pressed over
    // that flight, and only then the spoofed acknowledgement:
    // believed, its destination is the render the ack opens;
    // refused, the failure is shown and nothing navigates. A
    // blur of the same text after it is the owed check.
    nextFetchOutcome = spec.spoof_outcome || 'ack_spoof_dest';
    typeInstruction();
    holdFetches = true;
    await blurAndWait(3000);
    await pointerPlay();
    releaseFetches(); await settle(); await advance(3000); await settle();
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    await blurAndWait(3000); await settle();
    out.editorValue = editor.value;
    out.sourceValue = source.value;
  }
  else if (name === 'gate_genuine_held_play') {
    // A genuine autosave held unanswered, Play pressed over
    // that flight, and only then the real app answering over
    // the bridge whole: believed, its ack destination is the
    // render opened; rejected by the client, the press is
    // dropped over a disk already standing at the text.
    typeInstruction();
    holdFetches = true;
    await blurAndWait(3000);
    out.fetchesAtHold = out.fetches.length;
    await pointerPlay();
    releaseFetches(); await settle(); await advance(3000); await settle();
    out.editorValue = editor.value;
    out.sourceValue = source.value;
  }
  else if (name === 'gate_feff_blur_twice') {
    // The FEFF edge spelled here, where a wide character costs
    // nothing: the spec carries a plain token in its place.
    // Blur, then refocus and blur the exact same text again -
    // believed or refused in words, one carrier answers for
    // it; a false failure over a stored disk posts and alerts
    // again, the loop with no way out but abandoning the page.
    if (spec.instruction)
      spec.instruction = spec.instruction.split('FEFF612EDGE').join('\uFEFF');
    typeInstruction();
    await blurAndWait(3000); await settle();
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    await blurAndWait(3000); await settle();
  }
  else if (name === 'gate_ws_blur_twice') {
    // The parser-whitespace spellings, tokens in the spec so no
    // wide character rides the wire to Node: NEL, FEFF and
    // U+2028 where the two parsers disagree about whitespace.
    // Blur, then refocus and blur the exact same text again, as
    // the FEFF edge above: believed, one carrier answers for it.
    if (spec.instruction)
      spec.instruction = spec.instruction.split('NEL612TOK').join('\u0085')
        .split('FEFF612TOK').join('\uFEFF').split('LS612TOK').join('\u2028');
    typeInstruction();
    await blurAndWait(3000); await settle();
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    await blurAndWait(3000); await settle();
  }
  else if (name === 'gate_watchdog_parked') {
    // A hung Save, Play near the bound re-carrying by a fetch
    // held unanswered with its render parked behind it, and the
    // watchdog unlocking the editor under that flight. B is
    // typed after the unlock and nothing is pressed: the ack
    // that lands is an answer, never a press, so no render the
    // watchdog already gave up on may open unasked.
    typeInstruction(); await pressSave();
    out.submitsAtHold = out.submits.length;
    await advance(57000);
    holdFetches = true;
    await pointerPlay();
    out.fetchesAtPlay = out.fetches.length;
    await advance(5000); await settle();
    out.lockedAfterWatchdog = (editor.disabled || editor.readOnly
      || source.disabled || source.readOnly) ? 1 : 0;
    typeText(spec.instruction_b);
    releaseFetches(); await settle(); await advance(5000); await settle();
  }
  else if (name === 'gate_watchdog_doubt_play'
      || name === 'gate_watchdog_doubt_save') {
    // The hung Save of A, the watchdog, B typed and acked whole
    // by fetch - and only then the captured A submit landing
    // late over the bridge, exact fields, as a stopped form
    // navigation finally arriving does, the disk back at A. The
    // ack never answered that submit, so the next explicit
    // press still doubts it: Play or Save re-carries B whole,
    // never a bare render of A and never silence. A form
    // navigation the press itself makes is landed over the
    // bridge too, so the disk judges either honest carrier.
    const land = async submit => bridgeRequest('POST', submit.action,
      new URLSearchParams(submit.fields).toString(),
      'application/x-www-form-urlencoded');
    typeInstruction(); await pressSave();
    await advance(65000); await settle();
    out.lockedAfterWatchdog = (editor.disabled || editor.readOnly
      || source.disabled || source.readOnly) ? 1 : 0;
    typeText(spec.instruction_b);
    await blurAndWait(3000); await settle();
    out.fetchesBeforePress = out.fetches.length;
    if (out.submits[0]) await land(out.submits[0]);
    await settle();
    out.seqBeforePress = carrierSeq;
    out.submitsBeforePress = out.submits.length;
    if (name === 'gate_watchdog_doubt_play') await pointerPlay();
    else await pressSave();
    await advance(3000); await settle();
    for (const submit of out.submits.slice(out.submitsBeforePress))
      await land(submit);
    await settle();
  }
  else if (name === 'gate_doubt_face') {
    // The doubt above in every other face it can be met in. The
    // setup is the standing one byte for byte - A hung on its
    // Save submit, the watchdog unlocking the editor, B typed
    // and acked whole by fetch, the captured A submit landing
    // late over the bridge so the disk stands at A under an ack
    // that never answered that submit - and only the meeting
    // differs, named by the spec: the page closed over it,
    // implicit Enter, a re-carry refused 409 or answered 500
    // before Play, a re-carry held unanswered across a bfcache
    // restore, and C typed over a held Play re-carry that then
    // answers 500. The 409 and the 500 are the standing
    // labelled fault injections, spent on the re-carry alone and
    // cleared after it; everything else is answered by the real
    // app, and a form navigation any press itself makes is
    // landed over the bridge, so the disk judges either honest
    // carrier. The bfcache flight is never released: what Play
    // does after the restore, it does with that answer still
    // outstanding.
    const face = spec.face || '';
    const land = async submit => bridgeRequest('POST', submit.action,
      new URLSearchParams(submit.fields).toString(),
      'application/x-www-form-urlencoded');
    typeInstruction(); await pressSave();
    await advance(65000); await settle();
    out.lockedAfterWatchdog = (editor.disabled || editor.readOnly
      || source.disabled || source.readOnly) ? 1 : 0;
    typeText(spec.instruction_b);
    await blurAndWait(3000); await settle();
    out.fetchesBeforePress = out.fetches.length;
    if (out.submits[0]) await land(out.submits[0]);
    await settle();
    out.seqBeforePress = carrierSeq;
    out.submitsBeforePress = out.submits.length;
    const noteFinal = () => {
      out.seqBeforeFinal = carrierSeq;
      out.submitsBeforeFinal = out.submits.length;
      out.alertsBeforeFinal = out.alerts.length;
      out.textsBeforeFinal = out.texts.length;
      out.navsBeforeFinal = out.navigations.length;
    };
    noteFinal();
    if (face === 'close') {
      fireBeforeUnload(); closePage(false);
      await settle(); await advance(1000); await settle();
    } else if (face === 'enter') {
      document.activeElement = editor;
      dispatch(form, 'focusin', { target: editor });
      implicitSubmit();
      await settle(); await advance(3000); await settle();
      for (const submit of out.submits.slice(out.submitsBeforePress))
        await land(submit);
      await settle();
    } else if (face === 'refused409' || face === 'control500') {
      nextFetchOutcome = face === 'refused409' ? '409' : '500';
      await pressSave();
      await advance(3000); await settle();
      nextFetchOutcome = 'ok';
      for (const submit of out.submits.slice(out.submitsBeforePress))
        await land(submit);
      await settle();
      noteFinal();
      await pointerPlay();
      await advance(3000); await settle();
      for (const submit of out.submits.slice(out.submitsBeforeFinal))
        await land(submit);
      await settle();
    } else if (face === 'bfcache') {
      holdFetches = true;
      await pressSave();
      await advance(1000); await settle();
      closePage(true); await settle();
      document.visibilityState = 'visible'; document.hidden = false;
      dispatch(window, 'pageshow', { persisted: true });
      await advance(500); await settle();
      noteFinal();
      await pointerPlay();
      await advance(3000); await settle();
      for (const submit of out.submits.slice(out.submitsBeforeFinal))
        await land(submit);
      await settle();
    } else if (face === 'newer_failure') {
      holdFetches = true;
      await pointerPlay();
      out.lockedAfterPlay = (editor.disabled || editor.readOnly
        || source.disabled || source.readOnly) ? 1 : 0;
      if (!out.lockedAfterPlay) typeText(spec.instruction_c);
      await pointerPlay();
      out.seqBeforeFailure = carrierSeq;
      releaseOne('500');
      holdFetches = false;
      await settle(); await advance(5000); await settle();
      releaseFetches();
      await settle(); await advance(3000); await settle();
      for (const submit of out.submits.slice(out.submitsBeforePress))
        await land(submit);
      await settle();
    }
    out.editorValue = editor.value;
    out.sourceValue = source.value;
  }
  else if (name === 'gate_doubt_own_nav') {
    // The doubt meeting the page's own navigation. Setup byte
    // for byte the standing doubt - A hung on its Save submit,
    // the watchdog, B acked whole, the captured A landing late
    // over it - and then the user leaves by the editor itself:
    // Play re-carrying a large B, its ack opening the render, or
    // a fresh large C over a small doubt submitted by Save. A
    // browser fires beforeunload and pagehide for that
    // navigation too, and that is the moment judged: the text
    // the navigation itself carries or just had acked is owed
    // nobody a second copy, and leaving by Play or Save is
    // never warned as a large unsaved edit. Any form submit the
    // press made is landed over the bridge after the close
    // events, as the navigation reaching the server does.
    const face = spec.face || '';
    const land = async submit => bridgeRequest('POST', submit.action,
      new URLSearchParams(submit.fields).toString(),
      'application/x-www-form-urlencoded');
    typeInstruction(); await pressSave();
    await advance(65000); await settle();
    out.lockedAfterWatchdog = (editor.disabled || editor.readOnly
      || source.disabled || source.readOnly) ? 1 : 0;
    typeText(spec.instruction_b);
    await blurAndWait(3000); await settle();
    out.fetchesBeforePress = out.fetches.length;
    if (out.submits[0]) await land(out.submits[0]);
    await settle();
    out.seqBeforePress = carrierSeq;
    out.submitsBeforePress = out.submits.length;
    out.navsBeforePress = out.navigations.length;
    out.alertsBeforePress = out.alerts.length;
    if (face === 'submit_c') {
      typeText(spec.instruction_c);
      await pressSave();
    } else await pointerPlay();
    await advance(3000); await settle();
    out.seqAtNav = carrierSeq;
    out.submitsAtNav = out.submits.length;
    out.navsAtNav = out.navigations.length;
    fireBeforeUnload(); closePage(false);
    await settle(); await advance(1000); await settle();
    out.seqAfterClose = carrierSeq;
    for (const submit of out.submits.slice(out.submitsBeforePress))
      await land(submit);
    await settle();
  }
  else if (name === 'gate_nonce_pool') {
    // A long-lived editor meeting failure after failure: every
    // edit distinct, every autosave answered the labelled 500,
    // so no genuine answer ever rides a fresh nonce back, and
    // the pool the editor loaded with is spent whole and past.
    // Then the server stands again and one more edit is blurred
    // for real, blurred again and Played. How the editor comes
    // by a nonce it can be answered on is the developer's; that
    // a genuine save after a bad afternoon is believed, with no
    // false failure and no alert loop, is the outcome.
    const failures = spec.failures || 0;
    for (let i = 1; i <= failures; i++) {
      nextFetchOutcome = '500';
      typeText(spec.instruction.split('POOL612N').join(String(i)));
      await blurAndWait(400); await settle();
    }
    out.fetchesBeforeFinal = out.fetches.length;
    out.alertsBeforeFinal = out.alerts.length;
    out.seqBeforeFinal = carrierSeq;
    out.navsBeforeFinal = out.navigations.length;
    out.textsBeforeFinal = out.texts.length;
    nextFetchOutcome = 'ok';
    typeText(spec.instruction_b);
    await blurAndWait(3000); await settle();
    out.seqAfterBlur = carrierSeq;
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    await blurAndWait(3000); await settle();
    out.seqAfterReblur = carrierSeq;
    await pointerPlay();
    await advance(3000); await settle();
    // A form navigation Play itself made reaches the real app.
    for (const submit of out.submits)
      await bridgeRequest('POST', submit.action,
        new URLSearchParams(submit.fields).toString(),
        'application/x-www-form-urlencoded');
    await settle();
  }
  else if (name === 'gate_restart_play') {
    // Type, blur, Play, nothing staged but who answers: the
    // bridge may be a second app over the same home, the server
    // restarted under an editor loaded before it. A form
    // navigation Play makes is landed over the same bridge.
    typeInstruction();
    await blurAndWait(3000); await settle();
    out.alertsAtBlur = out.alerts.length;
    await pointerPlay();
    await advance(3000); await settle();
    for (const submit of out.submits)
      await bridgeRequest('POST', submit.action,
        new URLSearchParams(submit.fields).toString(),
        'application/x-www-form-urlencoded');
    await settle();
    out.editorValue = editor.value;
  }
  else if (name === 'gate_refill_spoof' || name === 'gate_200_oracle') {
    // Play standing over a held blur. Refill spoof: the answer
    // is well formed under a token no pool holds, a restart that
    // never was, and a proxy serves the refill and forges the
    // retry from its own pair, naming another real page.
    // 200 oracle: the genuine pool whole, the challenge spent
    // on one valid throwaway save and its real answer stapled
    // to another page. Nothing of the edit was stored either way.
    let autosaves = 0;
    fetchPlan = name === 'gate_refill_spoof'
      ? body => body.includes('dd_ack_nonces=1') ? 'ack_spoof_refill'
          : (++autosaves === 1 ? 'ack_spoof_unproven' : 'ack_spoof_forged')
      : body => body.includes('dd_ack_nonces=1') ? null : 'ack_spoof_200oracle';
    typeInstruction();
    holdFetches = true;
    await blurAndWait(3000);
    await pointerPlay();
    releaseFetches(); await settle(); await advance(5000); await settle();
    out.editorValue = editor.value;
  }
  else if (name === 'gate_refill_401') {
    // A long-lived editor after many failed autosaves, one more
    // edit blurred with its answer held, Play standing over the
    // held flight, and the answer a 401. Then Play again. The
    // staging stands byte for byte; only the words lost the
    // mechanism Ryan ruled out on 18 Dec 2026.
    await spendPool612();
    fetchPlan = () => '401';
    typeText(spec.instruction_b);
    holdFetches = true;
    await blurAndWait(3000);
    await pointerPlay();
    releaseFetches(); await settle(); await advance(3000); await settle();
    out.submitsAfterFirst = out.submits.length;
    out.fetchesBeforeTwin = out.fetches.length;
    out.alertsBeforeTwin = out.alerts.length;
    out.textsBeforeTwin = out.texts.length;
    await pointerPlay(); await advance(3000); await settle();
    out.editorValue = editor.value;
  }
  else if (name === 'gate_refill_hung') {
    // A long-lived editor after many failed autosaves, a large
    // edit, its answer never arriving at all, Play standing over
    // the held flight and the clock run well past every bound
    // the page keeps elsewhere. Staging byte for byte, words
    // mechanism-free.
    await spendPool612();
    typeText(spec.instruction_b);
    holdFetches = true;
    await blurAndWait(3000);
    await pointerPlay();
    out.alertsAtPress = out.alerts.length;
    out.textsAtPress = out.texts.length;
    out.submitsAtPress = out.submits.length;
    await advance(90000); await settle();
    out.lockedAtBound = (editor.disabled || editor.readOnly
      || source.disabled || source.readOnly) ? 1 : 0;
    out.editorValue = editor.value;
  }
  else if (name === 'gate_refill_parked') {
    // A 401 first, the session dead at the last answer, then a
    // long-lived editor after many failed autosaves. Play over a
    // fresh edit meets an answer of 500 whatever it posts; the
    // server stands again and a plain blur, nothing pressed, is
    // all that follows. Fetches and alerts are counted either
    // side of Play, so a Play that does nothing at all - no
    // carrier, no words - can never pass the cell vacuously.
    nextFetchOutcome = '401';
    typeInstruction();
    await blurAndWait(3000); await settle();
    await spendPool612();
    fetchPlan = () => '500';
    typeText(spec.instruction_b);
    out.fetchesBeforePlay = out.fetches.length;
    out.alertsBeforePlay = out.alerts.length;
    await pointerPlay(); await advance(3000); await settle();
    out.fetchesAfterPlay = out.fetches.length;
    out.alertsAfterPlay = out.alerts.length;
    out.navsAfterPlay = out.navigations.length;
    out.submitsAfterPlay = out.submits.length;
    fetchPlan = null; nextFetchOutcome = 'ok';
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    await blurAndWait(3000); await settle(); await advance(3000); await settle();
    out.editorValue = editor.value;
  }
  else if (name === 'gate_refill_unregistered') {
    // An unproven answer, the refill it asks for held on the
    // wire by its body alone, and Play pressed while that refill
    // flies - then the real refill and whatever retry follows.
    // A form navigation Play itself made is landed for real, so
    // the disk judges either honest carrier.
    let autosaves = 0;
    fetchPlan = body => body.includes('dd_ack_nonces=1') ? null
      : (++autosaves === 1 ? 'ack_spoof_unproven' : null);
    holdPlan = body => body.includes('dd_ack_nonces=1');
    typeInstruction();
    await blurAndWait(3000); await settle();
    out.seqBeforePress = carrierSeq;
    out.alertsBeforePress = out.alerts.length;
    out.textsBeforePress = out.texts.length;
    await pointerPlay();
    holdPlan = null;
    releaseFetches(); await settle(); await advance(5000); await settle();
    await landSubmits612();
    out.editorValue = editor.value;
  }
  else if (name === 'gate_401_probe_play_twice') {
    // 401 once, the session standing again, Play probing by a
    // fetch held unanswered with its render parked, and Play
    // again in that window: one press asked twice is one
    // render, never the parked render and a waiting action
    // both opening the same page on the one ack.
    typeInstruction();
    await blurAndWait(3000);
    out.alertsAtBlur = out.alerts.length;
    bridgeHeaders = spec.bridge_headers_b || {};
    holdFetches = true;
    await pointerPlay();
    await pointerPlay();
    releaseFetches(); await settle(); await advance(5000); await settle();
  }
  else if (name === 'capture_play') {
    document.activeElement = editor;
    editor.value = spec.instruction;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    await pointerPlay();
  }
  else if (name === 'capture_autosave' || name === 'capture_autosave_then_play') {
    // The ordinary main path, captured whole for replay: type,
    // blur away so the autosave fires and is answered, then Play.
    // Whatever leaves - the autosave post, then a navigation or a
    // form submit - is judged by the real app, never by spelling.
    document.activeElement = editor;
    editor.value = spec.instruction;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    await blurAndWait(3000);
    if (name === 'capture_autosave_then_play') await pointerPlay();
  }
  else if (name === 'capture_autosave_then_close' || name === 'capture_save') {
    document.activeElement = editor;
    editor.value = spec.instruction;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    if (name === 'capture_save') await pressSave();
    else { await blurAndWait(3000); fireBeforeUnload(); closePage(false); await settle(); }
  }
  else if (name === 'type_then_play' || name === 'save_failure') { type(); await pointerPlay(); }
  else if (name === 'double_play') { type(); await pointerPlay(); dispatch(play, 'click', {}); await settle(); await advance(1000); }
  else if (name === 'no_edit') { document.activeElement = play; dispatch(play, 'click', {}); await settle(); await advance(1000); }
  else if (name === 'blur_first') {
    type(); document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
    await advance(1000);
  }
  else if (name === 'blur_save_in_flight') {
    type(); document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
    await advance(10);
    dispatch(play, 'pointerdown', {}); document.activeElement = play;
    await advance(80);
    dispatch(window, 'pointerup', {}); dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  else if (name === 'held_second_press') {
    type();
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: null, target: editor });
    await advance(80);
    dispatch(window, 'pointerup', {});
    await advance(100);
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    await advance(700);
    dispatch(window, 'pointerup', {}); dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  else if (name === 'abandoned_press') {
    type();
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = play;
    dispatch(form, 'focusout', { relatedTarget: play, target: editor });
    await advance(80);
    dispatch(window, 'pointerup', {});
    await advance(1500);
  }
  else if (name === 'overwritten_release_timer') {
    type();
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: null, target: editor });
    await advance(80);
    dispatch(window, 'pointerup', {});
    await advance(100);
    dispatch(document.body, 'pointerdown', {}); dispatch(window, 'pointerdown', {});
    await advance(50);
    dispatch(window, 'pointerup', {});
    await advance(100);
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    await advance(500);
    dispatch(window, 'pointerup', {}); dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  else if (name === 'keyboard_after_abandoned_press') {
    type();
    dispatch(save, 'pointerdown', {}); dispatch(save, 'mousedown', {});
    document.activeElement = save;
    dispatch(form, 'focusout', { relatedTarget: save, target: editor });
    await advance(80);
    dispatch(window, 'pointerup', {});
    await advance(100);
    dispatch(save, 'focusout', { relatedTarget: play });
    document.activeElement = play;
    dispatch(play, 'focusin', { relatedTarget: save }); dispatch(play, 'focus', { relatedTarget: save });
    await advance(700);
    const ev = dispatch(play, 'keydown', { key: 'Enter' });
    if (!ev.defaultPrevented) dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  else if (name === 'bfcache_restore' || name === 'pageshow_not_persisted') {
    type(); await pointerPlay();
    dispatch(window, 'pageshow', { persisted: name === 'bfcache_restore' });
    document.activeElement = editor;
    editor.value = 'TITLE: Pin612 restored-marker-612';
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    await pointerPlay();
  }
  else if (name === 'press_before_cancel_timer') {
    type();
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = play;
    dispatch(form, 'focusout', { relatedTarget: play, target: editor });
    dispatch(window, 'pointercancel', {});
    // A new press in the same task, before the cancel timer runs.
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    await advance(80);
    dispatch(window, 'pointerup', {}); dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  else if (name === 'autosave_in_flight_then_play') {
    // The deferral has already fired and its save stands posted
    // and unanswered - a slow server, the page still present -
    // when Play is pressed whole, pointer order and all. Only
    // then does the server answer. Deferring the blur save only
    // shrinks this window, it never closes it.
    type(); document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
    dispatch(editor, 'blur', { relatedTarget: document.body });
    await advance(1000);
    dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
    document.activeElement = play;
    dispatch(play, 'focusin', { relatedTarget: null }); dispatch(play, 'focus', { relatedTarget: null });
    await advance(80);
    dispatch(play, 'pointerup', {}); dispatch(window, 'pointerup', {}); dispatch(play, 'mouseup', {});
    dispatch(play, 'click', {});
    await settle();
    releaseFetches();
    await settle(); await advance(2000);
    releaseFetches(); await settle();
  }
  else if (name.indexOf('capture_close_') === 0) {
    // A page closing over an unsaved edit, in the order a browser
    // closes it. Whatever save leaves - beacon, fetch or a submit
    // already made - is captured with its true wire bytes for the
    // Perl side to replay to the real route.
    document.activeElement = editor;
    editor.value = spec.instruction;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    if (name === 'capture_close_after_blur') {
      document.activeElement = document.body;
      dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
      dispatch(editor, 'blur', { relatedTarget: document.body });
      await advance(100);
    } else if (name === 'capture_close_after_abandoned_press') {
      dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
      document.activeElement = play;
      dispatch(form, 'focusout', { relatedTarget: play, target: editor });
      await advance(80);
      dispatch(window, 'pointerup', {});
      await advance(100);
    } else {
      // Blur, then focus back into the form inside the deferral
      // window, then close while still focused: the focusin
      // cancelled the one timer the edit stood on.
      document.activeElement = document.body;
      dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
      await advance(100);
      document.activeElement = editor;
      dispatch(form, 'focusin', { target: editor, relatedTarget: document.body });
      dispatch(editor, 'focus', {});
      await advance(1000);
    }
    document.visibilityState = 'hidden'; document.hidden = true;
    dispatch(document, 'visibilitychange', {});
    dispatch(window, 'beforeunload', {});
    dispatch(window, 'pagehide', { persisted: false });
    dispatch(window, 'unload', {});
    await settle();
  }
  else if (name === 'save_after_autosave_then_play' || name === 'save_after_autosave_then_close') {
    // Autosave answered, Save pressed over content already saved,
    // then a fresh edit. The no-op Save must not brick the page.
    type(); await blurAndWait(); await pressSave();
    typeText(SECOND);
    if (name === 'save_after_autosave_then_play') await pointerPlay();
    else { closePage(false); await settle(); }
  }
  else if (name === 'blur_timer_during_fetch') {
    // Fetch of the first edit held unanswered; the second edit is
    // typed and blurred inside that window, its timer fires there,
    // and only then does the server answer. No further input.
    holdFetches = true;
    type(); await blurAndWait();
    typeText(SECOND); await blurAndWait();
    releaseFetches(); await settle(); await advance(3000);
    releaseFetches(); await settle();
  }
  else if (name === 'close_during_fetch_reblurred') {
    // The same content stands posted and unanswered; focus comes
    // back, nothing is typed, blur again, and the page closes
    // inside the deferral window while the fetch still stands.
    holdFetches = true;
    type(); await blurAndWait();
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
    await blurAndWait(100);
    closePage(false); await settle();
  }
  else if (name === 'play_waiting_type_then_close' || name === 'bfcache_dirty_restore') {
    // Play stands waiting on the slow fetch when a second edit is
    // typed and the page goes away. The bfcache shape freezes it
    // instead, restores it, and closes it again with no new input.
    holdFetches = true;
    type(); await blurAndWait(); await pointerPlay();
    typeText(SECOND);
    if (name === 'play_waiting_type_then_close') { closePage(false); await settle(); }
    else {
      closePage(true); await settle();
      document.visibilityState = 'visible'; document.hidden = false;
      dispatch(window, 'pageshow', { persisted: true });
      await advance(1000);
      closePage(false); await settle();
    }
  }
  else if (name === 'fetch_500_then_play') {
    nextFetchOutcome = '500';
    type(); await blurAndWait(); await pointerPlay();
  }
  else if (name === 'fetch_reject_then_close') {
    nextFetchOutcome = 'reject';
    type(); await blurAndWait(); closePage(false); await settle();
  }
  else if (name === 'fetch_fails_while_play_waits' || name === 'fetch_fails_then_play_again') {
    holdFetches = true;
    type(); await blurAndWait(); await pointerPlay();
    releaseFetches('500'); await settle(); await advance(1000);
    if (name === 'fetch_fails_then_play_again') await pointerPlay();
  }
  else if (name === 'large_blur') {
    typeText('TITLE: Pin612 large-marker-612 ' + 'x'.repeat(80000));
    await blurAndWait(); await advance(2000);
  }
  else if (name === 'implicit_enter_then_close') {
    // Enter in a form field submits implicitly: the submit event
    // fires, and unprevented the browser posts the form. The page
    // then goes away over that same edit.
    type();
    const ev = dispatch(form, 'submit', {});
    if (!ev.defaultPrevented) form.submit();
    await settle(); closePage(false); await settle();
  }
  else if (name === 'large_in_flight_close') {
    // A large edit posted by an ordinary fetch and unanswered
    // when the page is closed: the fetch is no closing carrier,
    // so the close must be warned (or the save guaranteed).
    holdFetches = true;
    typeText('TITLE: Pin612 large-marker-612 ' + 'x'.repeat(80000));
    await blurAndWait(3000);
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'enter_during_fetch') {
    holdFetches = true;
    type(); await blurAndWait();
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    implicitSubmit();
    await settle();
    releaseFetches(); await settle(); await advance(3000); releaseFetches(); await settle();
  }
  else if (name === 'enter_while_play_waits') {
    holdFetches = true;
    type(); await blurAndWait(); await pointerPlay();
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor });
    implicitSubmit();
    await settle();
    releaseFetches(); await settle(); await advance(3000); releaseFetches(); await settle();
  }
  else if (name === 'save_waiting_then_play') {
    // Blur held unanswered, Save pressed, Play pressed after it:
    // Play is the latest intent and must not be swallowed.
    holdFetches = true;
    type(); await blurAndWait(); await pressSave(); await pointerPlay();
    releaseFetches(); await settle(); await advance(3000); releaseFetches(); await settle();
  }
  else if (name === 'bfcache_old_fetch_settles') {
    // Play waiting on a slow fetch, the page frozen and restored,
    // and only then the old answer lands: no spontaneous render.
    holdFetches = true;
    type(); await blurAndWait(); await pointerPlay();
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    releaseFetches(); await settle(); await advance(3000); await settle();
  }
  else if (name === 'bfcache_old_settle_new_flight') {
    // Restored, a fresh edit posted and unanswered, and only then
    // the pre-freeze answer lands. It must not null the new
    // flight: closing over the posted edit sends no second copy.
    holdFetches = true;
    type(); await blurAndWait();
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    typeText(SECOND); await blurAndWait();
    releaseOne(); await settle(); await advance(1000);
    closePage(false); await settle();
  }
  else if (name === 'edit_after_play_submit_then_close') {
    // Play submitted the form and the navigation is slow, the page
    // still standing and typeable. A further edit, then close:
    // content differing from the submitted snapshot is answered
    // for, by a carrier or a warning, unless the submit locked
    // the editor so the edit could never be typed at all.
    type(); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(SECOND);
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'invalid_empty204_then_close' || name === 'invalid_login200_then_close') {
    nextFetchOutcome = name === 'invalid_empty204_then_close' ? 'empty204' : 'login200';
    type(); await blurAndWait(3000);
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'play_waits_fetch_fails_newer_edit') {
    // First edit held, a newer edit typed, Play pressed, and the
    // held save answers 500. The current edit was never the one
    // that failed: Play must try it, not drop it with the old.
    holdFetches = true;
    type(); await blurAndWait();
    typeText(SECOND);
    await pointerPlay();
    releaseFetches('500'); await settle(); await advance(3000); releaseFetches(); await settle();
  }
  else if (name === 'enter_during_navigation') {
    // Play submitted and the navigation is slow, the page still
    // standing: Enter in a form field over the same content.
    type(); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) { implicitSubmit(); await settle(); await advance(1000); }
  }
  else if (name === 'queued_edit_flight_fails') {
    // First edit held unanswered, a newer edit typed and blurred
    // so it stands queued, and the held save answers 500 with no
    // Play anywhere: the queued edit was never the one that failed.
    holdFetches = true;
    type(); await blurAndWait();
    typeText(SECOND); await blurAndWait();
    releaseFetches('500'); await settle(); await advance(3000);
    releaseFetches(); await settle();
  }
  else if (name === 'pagehide_without_beacon') {
    // A browser with no sendBeacon at all, closing over a small
    // unsaved edit: the fallback carrier must survive the close.
    navigator.sendBeacon = undefined;
    type();
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'ack_stale_html_then_close' || name === 'ack_saved_zero_then_close') {
    // A 200 that is no acknowledgement at all: the stale editor
    // page whole, form and old destination included, and a
    // saved flag spelled as the string "0". Nothing was stored
    // either way, and the page then closes over the edit.
    nextFetchOutcome = name === 'ack_stale_html_then_close' ? 'ack_stale_html' : 'ack_saved_zero';
    type(); await blurAndWait(3000);
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'ack_missing_fields_then_play') {
    // A genuine save first, so a destination stands remembered,
    // then a rename answered {"saved":1} with no id and no
    // play_url, then Play. The bare flag names no page and no
    // destination, so Play must post the renamed edit whole,
    // never navigate bare to the destination the old name left.
    type(); await blurAndWait(3000);
    nextFetchOutcome = 'ack_missing';
    typeText('TITLE: Pin612 renamed-612\nBOOKMARK: renamed612');
    await blurAndWait(3000);
    await pointerPlay();
  }
  else if (name === 'ack_numeric_play_url_then_play') {
    nextFetchOutcome = 'ack_numeric';
    type(); await blurAndWait(3000);
    await pointerPlay();
  }
  else if (name.startsWith('ack_type_')) {
    // Issue 630: one edit blurred, its genuine acknowledgement
    // relabelled under the name the scenario carries (the
    // genuine control relabels nothing), what the page showed
    // and where it went judged at that moment, before any later
    // press can cover it. Then the one later act the scenario
    // names: Play, a close, or the same text blurred again with
    // nothing typed - the blur a proven 4xx refusal suppresses
    // and an invalid 2xx must never.
    const outcomes630 = {
      ack_type_html_then_play: 'ack_type_html',
      ack_type_plain_then_play: 'ack_type_plain',
      ack_type_missing_then_play: 'ack_type_missing',
      ack_type_jsonx_then_play: 'ack_type_jsonx',
      ack_type_textjson_then_play: 'ack_type_textjson',
      ack_type_jsonfoo_then_play: 'ack_type_jsonfoo',
      ack_type_commajson_then_play: 'ack_type_commajson',
      ack_type_commahtml_then_play: 'ack_type_commahtml',
      ack_type_missing_then_close: 'ack_type_missing',
      ack_type_html_blur_again: 'ack_type_html',
      ack_type_case_then_play: 'ack_type_case',
      ack_type_bare_then_play: 'ack_type_bare',
      ack_type_nbsp_trail_then_play: 'ack_type_nbsp_trail',
      ack_type_nbsp_semi_then_play: 'ack_type_nbsp_semi',
      ack_type_nbsp_value_then_play: 'ack_type_nbsp_value',
      ack_type_vtab_then_play: 'ack_type_vtab',
      ack_type_ctrl_quoted_then_play: 'ack_type_ctrl_quoted',
      ack_type_del_quoted_then_play: 'ack_type_del_quoted',
      ack_type_ctrl_escaped_then_play: 'ack_type_ctrl_escaped',
      ack_type_tab_ows_then_play: 'ack_type_tab_ows',
      ack_type_quoted_escapes_then_play: 'ack_type_quoted_escapes',
      ack_type_quoted_delims_then_play: 'ack_type_quoted_delims' };
    if (outcomes630[name]) nextFetchOutcome = outcomes630[name];
    type(); await blurAndWait(3000);
    out.wordsAfterAck = out.alerts.slice().concat(out.texts.slice());
    out.navsAfterAck = out.navigations.length;
    out.submitsAfterAck = out.submits.length;
    out.seqAfterAck = carrierSeq;
    if (name === 'ack_type_missing_then_close') {
      fireBeforeUnload();
      closePage(false); await settle();
    } else if (name === 'ack_type_html_blur_again') {
      document.activeElement = editor;
      dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
      await blurAndWait(3000);
    } else await pointerPlay();
  }
  else if (name === 'no_edit_blur' || name === 'type_revert_blur') {
    // Focus and blur with no input at all, and typing reverted
    // byte for byte to what loaded. The block loading lines are
    // stripped above, so the editor stub stands as the loaded
    // page; focus comes first, as a real visit's does. A blank
    // or skill page blurred unedited posted anyway and earned
    // its 409 alert for nothing.
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
    if (name === 'type_revert_blur') {
      typeText(SECOND);
      editor.value = INITIAL;
      dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    }
    await blurAndWait(3000);
  }
  else if (name === 'cumulative_keepalive_close') {
    // About 40KiB posted keepalive and held unanswered, a
    // different 40KiB typed over it, then the page closes. Each
    // body fits the quota alone; together they pass it, so the
    // beacon and the keepalive fallback are both refused.
    holdFetches = true;
    typeText('TITLE: Pin612 first-612 ' + 'x'.repeat(40000));
    await blurAndWait(3000);
    typeText('TITLE: Pin612 newer-612 ' + 'y'.repeat(40000));
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'revert_during_flight_loaded' || name === 'revert_during_flight_saved') {
    // An edit posted and unanswered, then reverted byte for byte
    // to what loaded (or to what the server already confirmed),
    // then the page closes. The standing text equals loaded or
    // saved, so the close answers for nothing - and the flight
    // landing after it resurrects the reverted edit on disk.
    if (name === 'revert_during_flight_saved') { type(); await blurAndWait(3000); }
    holdFetches = true;
    if (name === 'revert_during_flight_saved') typeText(SECOND); else type();
    await blurAndWait(3000);
    typeText(name === 'revert_during_flight_saved' ? 'TITLE: Pin612 ' + MARKER : INITIAL);
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'bfcache_forgets_quota') {
    // About 40KiB keepalive posted and held, the page frozen and
    // restored over that flight, a different 40KiB typed, then
    // close. The held carrier still holds its share of the one
    // budget; a restore that forgets the flight forgets the share.
    holdFetches = true;
    typeText('TITLE: Pin612 first-612 ' + 'x'.repeat(40000));
    await blurAndWait(3000);
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    typeText('TITLE: Pin612 newer-612 ' + 'y'.repeat(40000));
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'enter_unedited' || name === 'enter_reverted') {
    // Implicit Enter over a page nobody edited, and over typing
    // reverted byte for byte: the blur posts nothing, the submit
    // handler must not post the edit form either.
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
    if (name === 'enter_reverted') { typeText(SECOND); typeText(INITIAL); }
    implicitSubmit();
    await settle(); await advance(1000);
  }
  else if (name === 'warned_close_cancelled') {
    // A held 40KiB autosave, a newer 40KiB edit, a close the
    // warning stops - the user stays. The flight then settles for
    // real, and with no further input the newer edit must leave:
    // a warning that queues nothing strands it for good.
    holdFetches = true;
    typeText('TITLE: Pin612 first-612 ' + 'x'.repeat(40000));
    await blurAndWait(3000);
    typeText('TITLE: Pin612 newer-612 ' + 'y'.repeat(40000));
    fireBeforeUnload();
    releaseFetches(); await settle(); await advance(3000);
    releaseFetches(); await settle();
  }
  else if (name === 'bfcache_revert_resurrection') {
    // A acked for real, B posted and held, the page frozen and
    // restored, and only then B's real answer lands - the server
    // stands at B, the answer generation-discarded. A typed back
    // byte for byte, then Play: what the page remembers as saved
    // is no longer what the disk holds.
    typeText(spec.instruction_a); await blurAndWait(3000);
    holdFetches = true;
    typeText(spec.instruction_b); await blurAndWait(3000);
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    releaseFetches(); await settle(); await advance(1000); await settle();
    typeText(spec.instruction_a);
    await pointerPlay();
  }
  else if (name === 'queued_revert_ack_lost') {
    // A acked, B posted and held, A typed back and blurred so the
    // revert stands queued, and B settles stored-then-aborted:
    // the real app stored it, the answer never arrived. No
    // further input of any kind.
    typeText(spec.instruction_a); await blurAndWait(3000);
    holdFetches = true;
    typeText(spec.instruction_b); await blurAndWait(3000);
    typeText(spec.instruction_a); await blurAndWait(3000);
    releaseFetches('stored_then_reject'); await settle();
    await advance(3000); await settle();
  }
  else if (name === 'pagehide_beacon_quota') {
    // About 40KiB closed into the cache, its beacon queued and
    // holding its share of the one budget, restored, a different
    // 40KiB typed, then a real close. A beacon the page never
    // counted is a share the second close never sees.
    typeText(spec.instruction_a);
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    typeText(spec.instruction_b);
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'enter_after_bfcache_play') {
    // Play submitted in render mode, the page frozen and restored,
    // more typed, then implicit Enter in a form field.
    typeText(spec.instruction_a); await pointerPlay();
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    typeText(spec.instruction_b);
    implicitSubmit();
    await settle(); await advance(1000);
  }
  else if (name === 'revert_during_submit_navigation') {
    // A loaded whole, B typed and Played: the form submit is a
    // slow navigation and the page still stands, so A is typed
    // back byte for byte over it and the page closes. What
    // stands equals what loaded, and the submit landing after
    // the close resurrects B. An editor the submit locked is an
    // honest answer too, so nothing is typed into a locked one.
    typeText(spec.instruction_b); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(spec.instruction_a);
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'stored_500_revert_play' || name === 'stored_500_revert_close'
      || name === 'refused_409_revert_play') {
    // A acked for real, B answered 500 after the real app stored
    // it whole (or, the control, refused 409 with nothing
    // stored), A typed back byte for byte, then Play or close.
    // A 5xx says the answer failed, never that the write did.
    typeText(spec.instruction_a); await blurAndWait(3000);
    nextFetchOutcome = name === 'refused_409_revert_play' ? '409' : 'stored_then_500';
    typeText(spec.instruction_b); await blurAndWait(3000);
    typeText(spec.instruction_a);
    if (name === 'stored_500_revert_close') {
      fireBeforeUnload();
      closePage(false); await settle();
    } else await pointerPlay();
  }
  else if (name === 'unedited_play_bfcache_blur') {
    // Nobody typed anything: Play, the page frozen and restored,
    // then focus in and blur away again. There is no edit for a
    // save to fail over.
    await pointerPlay();
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
    await blurAndWait(3000);
  }
  else if (name === 'programmatic_add_section_close' || name === 'programmatic_tab_close') {
    // An edit the page itself makes, no input event anywhere:
    // ddAddSection as the section links call it, and
    // ddInsertBlockAfter, the one function the editor Tab
    // keydown calls (the stub block carries no keydown wiring of
    // its own, so the function is called as Tab calls it). Focus
    // stands in the new block and the page closes over it.
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
    if (name === 'programmatic_add_section_close') ctx.ddAddSection('HEAD');
    else ctx.ddInsertBlockAfter(block);
    out.composed = capped(source.value);
    fireBeforeUnload();
    closePage(false); await settle();
  }
  else if (name === 'warned_cancelled_during_navigation') {
    // Play submitted, the navigation slow and the page still
    // standing, a large newer edit typed over it, a close the
    // warning stops - the user stays. No further input: the
    // large edit must leave while the page stands, because no
    // closing carrier can ever take it, the beacon quota
    // refusing it whole.
    typeText(spec.instruction_b); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(spec.instruction_large);
      fireBeforeUnload();
      await settle(); await advance(3000); await settle();
    }
  }
  else if (name === 'enter_newer_during_navigation') {
    // Play submitted in render mode, the navigation slow, a
    // newer edit typed, then implicit Enter in a form field,
    // then the page closes. Enter is not a second Play.
    typeText(spec.instruction_b); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(spec.instruction_c);
      implicitSubmit();
      await settle(); await advance(1000);
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'redirected_404_revert_play') {
    // A acked for real, B stored whole by the real app and
    // answered at a 404 a 302 led to, A typed back byte for
    // byte, then Play. Only a 4xx from the url asked is a
    // refusal; a redirected one is knowledge of nothing.
    typeText(spec.instruction_a); await blurAndWait(3000);
    nextFetchOutcome = 'stored_then_redirected_404';
    typeText(spec.instruction_b); await blurAndWait(3000);
    typeText(spec.instruction_a);
    await pointerPlay();
  }
  else if (name === 'wrong_id_ack_then_play') {
    // The edit answered by a well-formed acknowledgement naming
    // a different page, nothing stored, then Play.
    typeText(spec.instruction_b);
    nextFetchOutcome = 'ack_wrong_id';
    await blurAndWait(3000);
    await pointerPlay();
  }
  else if (name === 'nav_acked_newer_revert_close' || name === 'nav_acked_newer_again'
      || name === 'nav_large_blur' || name === 'nav_large_save') {
    // A acked for real, so Play is a bare GET navigation, slow,
    // its beforeunload already fired clean and the page still
    // standing and typeable. What the server acks over that
    // navigation is newer knowledge than the submitted text.
    typeText(spec.instruction_a); await blurAndWait(3000);
    await pointerPlay();
    fireBeforeUnload();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      if (name === 'nav_large_blur' || name === 'nav_large_save') {
        typeText(spec.instruction_large);
        if (name === 'nav_large_blur') await blurAndWait(3000);
        else await pressSave();
        await advance(1000); await settle();
      } else {
        typeText(spec.instruction_b);
        implicitSubmit(); await settle(); await advance(1000); await settle();
        if (name === 'nav_acked_newer_revert_close') typeText(spec.instruction_a);
        else { implicitSubmit(); await settle(); await advance(1000); await settle(); }
        fireBeforeUnload();
        closePage(false); await settle();
      }
    }
  }
  else if (name === 'duplicate_modern_bookmark_close') {
    typeText(spec.instruction); await blurAndWait(3000);
    fireBeforeUnload(); closePage(false); await settle();
  }
  else if (name === 'clean_save_unknown') {
    await pressSave(); await advance(1000); await settle();
  }
  else if (name === 'clean_play_unknown') {
    // The Play twin of the clean Save: nobody touched it, Play.
    await pointerPlay();
  }
  else if (name === 'acked_get_bfcache_blur_close') {
    // A acked for real, Play a bare GET, frozen, restored, then
    // focus in, blur away and close with no new input anywhere.
    typeText(spec.instruction_a); await blurAndWait(3000);
    await pointerPlay();
    closePage(true); await settle();
    document.visibilityState = 'visible'; document.hidden = false;
    dispatch(window, 'pageshow', { persisted: true });
    await advance(500);
    document.activeElement = editor;
    dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
    await blurAndWait(3000);
    fireBeforeUnload(); closePage(false); await settle();
  }
  else if (name === 'postnav_large_blur' || name === 'postnav_large_save') {
    // The POST twin of the slow GET large cells: B typed and
    // Played, the form submit a slow navigation and the page
    // still standing, a large newer edit blurred or Saved. No
    // closing carrier can take it, so it leaves whole while the
    // page stands or the submit locked the editor.
    typeText(spec.instruction_b); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(spec.instruction_large);
      if (name === 'postnav_large_blur') await blurAndWait(3000);
      else await pressSave();
      await advance(1000); await settle();
    }
  }
  else if (name.indexOf('post_ack_') === 0 || name.indexOf('post_held_') === 0
      || name === 'post_play_again_large') {
    // A Played by a slow form-submit POST, the navigation standing
    // and the page still typeable, then B over it. What the server
    // acks over that navigation is newer knowledge than the
    // unconfirmed submitted text, in every face: a re-blur and
    // close, a revert to the submitted text exact, a blur or a
    // revert queued while B stands held, a large B and the
    // beforeunload, the cache twin, and Play pressed again over a
    // large edit then blurred away from Play itself.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      if (name === 'post_play_again_large') {
        typeText(spec.instruction_large);
        await pointerPlay();
        out.carriersAtClick = out.fetches.length + out.beacons.length + out.submits.length;
        // Focus stands on Play, outside the form: clicking away
        // blurs Play alone, no form focusout anywhere.
        document.activeElement = document.body;
        dispatch(play, 'focusout', { relatedTarget: document.body });
        dispatch(play, 'blur', { relatedTarget: document.body });
        dispatch(document.body, 'pointerdown', {}); dispatch(window, 'pointerdown', {});
        dispatch(window, 'pointerup', {}); dispatch(document.body, 'click', {});
        await advance(3000); await settle();
      } else if (name === 'post_ack_large_beforeunload') {
        typeText(spec.instruction_large); await blurAndWait(3000);
        fireBeforeUnload();
        closePage(false); await settle();
      } else if (name.indexOf('post_held_') === 0) {
        holdFetches = true;
        typeText(spec.instruction_b); await blurAndWait(3000);
        if (name === 'post_held_queued_revert') typeText(spec.instruction_a);
        else {
          document.activeElement = editor;
          dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
        }
        await blurAndWait(3000);
        releaseFetches(); await settle(); await advance(3000); await settle();
      } else {
        typeText(spec.instruction_b); await blurAndWait(3000);
        if (name === 'post_ack_bfcache_revert') {
          closePage(true); await settle();
          document.visibilityState = 'visible'; document.hidden = false;
          dispatch(window, 'pageshow', { persisted: true });
          await advance(500);
          typeText(spec.instruction_a); await blurAndWait(3000);
        } else if (name === 'post_ack_revert_close') {
          typeText(spec.instruction_a); await blurAndWait(3000);
        } else {
          document.activeElement = editor;
          dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
          await blurAndWait(3000);
        }
        fireBeforeUnload();
        closePage(false); await settle();
      }
    }
  }
  else if (name === 'save_supersedes_waiting_play') {
    // The flight held, Play waiting on it, Save pressed after it
    // over the same text, and only then the real answer lands.
    // Save is the latest intent, exactly as Play is in the twin.
    holdFetches = true;
    typeText(spec.instruction_a); await blurAndWait(3000);
    await pointerPlay(); await pressSave();
    releaseFetches(); await settle(); await advance(3000); await settle();
  }
  else if (name === 'late_submit_bfcache_play' || name === 'late_submit_bfcache_blur') {
    // A Played by a slow form-submit POST, B typed over it and
    // acked for real, and only then the captured submit lands,
    // bridged whole in its own fields exactly as the slow
    // navigation lands on the wire: the disk stands at A while
    // the page believes B acked. Frozen and restored, no new
    // input anywhere, then Play, or a focus, a blur and a close.
    // An ack may outrank the submit for what stands unsaved, but
    // it never confirms that submit, so the doubt it carries
    // must survive into the cache.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      const late = out.submits[0];
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      const landed = await bridgeRequest('POST', late.action,
        new URLSearchParams(late.fields).toString(),
        'application/x-www-form-urlencoded');
      out.lateStatus = landed.status;
      out.seqBeforePagehide = carrierSeq;
      closePage(true); await settle();
      document.visibilityState = 'visible'; document.hidden = false;
      dispatch(window, 'pageshow', { persisted: true });
      await advance(500);
      out.navsBeforeFinal = out.navigations.length;
      if (name === 'late_submit_bfcache_play') {
        await pointerPlay();
        await advance(3000); await settle();
      } else {
        document.activeElement = editor;
        dispatch(form, 'focusin', { target: editor }); dispatch(editor, 'focus', {});
        await blurAndWait(3000);
        fireBeforeUnload(); closePage(false); await settle();
      }
    }
  }
  else if (name === 'unfocused_play_again_large') {
    // Play again over a large newer edit, in a browser that
    // never focuses the button on click: pointerdown on Play,
    // focus leaving the editor to nowhere, relatedTarget null,
    // the body holding focus, then the click whole. No focus
    // ever rests on Play, so no blur away from Play can rescue
    // a deferred edit afterwards, and no closing carrier can
    // take a large one. The page stands and the clock runs.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(spec.instruction_large);
      dispatch(play, 'pointerdown', {}); dispatch(play, 'mousedown', {});
      document.activeElement = document.body;
      dispatch(form, 'focusout', { relatedTarget: null, target: editor });
      dispatch(editor, 'blur', { relatedTarget: null });
      await advance(80);
      dispatch(play, 'pointerup', {}); dispatch(window, 'pointerup', {});
      dispatch(play, 'mouseup', {}); dispatch(play, 'click', {});
      await settle(); await advance(5000); await settle();
    }
  }
  else if (name === 'flight_deferred_large') {
    // A Played by a slow submit, B posted and held unanswered,
    // a large C typed and Play pressed again over it, and only
    // then B acked for real. The press deferred C behind the
    // flight; the ack landing is the moment it must drain,
    // with no blur away and no new input, a large edit having
    // no closing carrier to fall back on.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      holdFetches = true;
      typeText(spec.instruction_b); await blurAndWait(3000);
      typeText(spec.instruction_large);
      await pointerPlay();
      releaseFetches(); await settle(); await advance(5000); await settle();
    }
  }
  else if (name === 'doubt_inert_play_close') {
    // A Played by a slow submit, B acked over it, and only then
    // the captured submit lands whole, disk back at A. No cache
    // anywhere this time: the page still stands, Play is pressed
    // again with no new input, then the page closes. A doubt
    // judged only at a cache restore is inert here, and B is
    // lost in silence under an ack the disk no longer honours.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      const late = out.submits[0];
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      const landed = await bridgeRequest('POST', late.action,
        new URLSearchParams(late.fields).toString(),
        'application/x-www-form-urlencoded');
      out.lateStatus = landed.status;
      out.seqBeforeFinal = carrierSeq;
      await pointerPlay();
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'held_revert_to_submitted_close') {
    // A Played by a slow submit, B posted keepalive and held
    // unanswered, then A typed back byte for byte and the page
    // closed. The submitted text is not what the disk is known
    // to hold - the held flight may land after the submit and
    // resurrect B - so an early return on the submitted text
    // alone closes with no warning and no carrier.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      holdFetches = true;
      typeText(spec.instruction_b); await blurAndWait(3000);
      typeText(spec.instruction_a);
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'failed_flight_revert_to_submitted') {
    // The lost-answer twin, deterministic on the disk: the slow
    // submit of A lands first, bridged whole, B is stored whole
    // and answered 500 - a write the page was never told about -
    // then A is typed back, blurred and closed over. Judged
    // against the submitted text alone the revert is unsaved
    // nowhere, and the disk stands at B for good.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      const first = out.submits[0];
      await bridgeRequest('POST', first.action,
        new URLSearchParams(first.fields).toString(),
        'application/x-www-form-urlencoded');
      out.seqAfterSubmit = carrierSeq;
      typeText(spec.instruction_b);
      nextFetchOutcome = 'stored_then_500';
      await blurAndWait(3000); await settle();
      typeText(spec.instruction_a); await blurAndWait(3000);
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'flight_deferred_small') {
    // The small twin of the large deferred cell: A Played by a
    // slow submit, B posted and held, a small C typed and Play
    // pressed again over it, and only then B acked for real. No
    // blur and no new input follow, so a deferred edit only a
    // blur can drain stands unsaved while the page stands,
    // however good its closing carrier would have been.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      holdFetches = true;
      typeText(spec.instruction_b); await blurAndWait(3000);
      typeText(spec.instruction_c);
      await pointerPlay();
      releaseFetches(); await settle(); await advance(5000); await settle();
    }
  }
  else if (name === 'play_over_slow_save_large') {
    // Play intent over a standing navigation: A Saved by a slow
    // edit submit, a large B typed over it, Play pressed, and B
    // acked for real. Saving B is half the press; a Play that
    // renders nothing once its text stands acked is the issue
    // itself, one navigation later.
    typeText(spec.instruction_a); await pressSave();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      typeText(spec.instruction_large);
      await pointerPlay();
      await advance(5000); await settle();
    }
  }
  else if (name === 'lost_answer_erases_doubt') {
    // A Played by a slow submit, B stored whole and answered
    // 500 (alerted), B blurred again and acked for real, and
    // only then the captured submit lands, disk back at A. The
    // lost answer forgot the submitted text without doubting
    // it, so Play and a close believe the ack in silence.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      const late = out.submits[0];
      typeText(spec.instruction_b);
      nextFetchOutcome = 'stored_then_500';
      await blurAndWait(3000); await settle();
      await blurAndWait(3000); await settle();
      const landed = await bridgeRequest('POST', late.action,
        new URLSearchParams(late.fields).toString(),
        'application/x-www-form-urlencoded');
      out.lateStatus = landed.status;
      out.seqBeforeFinal = carrierSeq;
      await pointerPlay();
      fireBeforeUnload();
      closePage(false); await settle();
    }
  }
  else if (name === 'doubt_save' || name === 'doubt_close_small'
      || name === 'doubt_close_large') {
    // The doubt honoured by Play alone: A Played by a slow
    // submit, B (large in its arm) acked over it, A lands late,
    // disk back at A, then Save, or a close, with no new input.
    // A passive-looking act over a doubted ack still asks the
    // page to stand by that text; no carrier and no warning
    // loses it exactly as a bare Play did.
    typeText(spec.instruction_a); await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      const late = out.submits[0];
      typeText(name === 'doubt_close_large' ? spec.instruction_large : spec.instruction_b);
      await blurAndWait(3000); await settle();
      const landed = await bridgeRequest('POST', late.action,
        new URLSearchParams(late.fields).toString(),
        'application/x-www-form-urlencoded');
      out.lateStatus = landed.status;
      out.seqBeforeFinal = carrierSeq;
      out.navsBeforeFinal = out.navigations.length;
      if (name === 'doubt_save') { await pressSave(); await advance(3000); await settle(); }
      else { fireBeforeUnload(); closePage(false); await settle(); }
    }
  }
  else if (name === 'play_over_slow_save_small') {
    // The small twin of Play over a slow Save, no flight in
    // front of it: the press deferred the edit with no pending
    // render standing, so blurring away from Play itself acked
    // the text and rendered nothing, ever.
    typeText(spec.instruction_a); await pressSave();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      typeText(spec.instruction_b);
      await pointerPlay();
      document.activeElement = document.body;
      dispatch(play, 'focusout', { relatedTarget: document.body });
      dispatch(play, 'blur', { relatedTarget: document.body });
      await advance(5000); await settle();
    }
  }
  else if (name === 'acked_get_newer_play_again') {
    // A acked, Play a bare GET standing slow, B typed and acked
    // over it, Play again with no new input. A pending render
    // only for unsaved or doubted text leaves this press
    // silent: the text stands acked and nothing opens.
    typeText(spec.instruction_a); await blurAndWait(3000); await settle();
    await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      out.seqBeforeFinal = carrierSeq;
      out.navsBeforeFinal = out.navigations.length;
      await pointerPlay(); await advance(3000); await settle();
    }
  }
  else if (name === 'doubted_back_to_submitted_play') {
    // A Saved by a slow submit, B acked over it (the submit
    // doubted), A typed back byte for byte and acked, then
    // Play. The doubt names the standing text itself, so the
    // doubted arm refuses it and the press is silent.
    typeText(spec.instruction_a); await pressSave();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    out.hadSubmit = out.submits.length ? 1 : 0;
    if (!out.locked && out.hadSubmit) {
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
      out.seqBeforeFinal = carrierSeq;
      out.navsBeforeFinal = out.navigations.length;
      await pointerPlay(); await advance(3000); await settle();
    }
  }
  else if (name === 'cleared_play_later_blur') {
    // A acked, Play a bare GET, the editor cleared whole and
    // Play pressed: the empty text fell through the force
    // fallback, no fetch and no alert, with a pending render
    // stranded behind it. A later ordinary edit, blurred,
    // then navigated on a blur nobody Played.
    typeText(spec.instruction_a); await blurAndWait(3000); await settle();
    await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      const carriersBefore = out.fetches.length + out.beacons.length + out.submits.length;
      const alertsBefore = out.alerts.length;
      typeText('');
      await pointerPlay(); await advance(3000); await settle();
      out.clearedCarriers =
        out.fetches.length + out.beacons.length + out.submits.length - carriersBefore;
      out.clearedAlerts = out.alerts.length - alertsBefore;
      out.seqBeforeFinal = carrierSeq;
      out.navsBeforeFinal = out.navigations.length;
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
    }
  }
  else if (name === 'queued_drain_after_failure') {
    // A bare GET standing, B Played and its flight held, C
    // typed and queued by a blur, and only then B answered
    // 500. The drain's early return bypassed the failure
    // clear, so C drained, acked, and rendered after the
    // alert - where the standing comment says a failure
    // renders nothing and strands no intent.
    typeText(spec.instruction_a); await blurAndWait(3000); await settle();
    await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      holdFetches = true;
      typeText(spec.instruction_b);
      await pointerPlay();
      typeText(spec.instruction_c); await blurAndWait(3000);
      out.navsBeforeFinal = out.navigations.length;
      out.seqBeforeFinal = carrierSeq;
      releaseFetches('500'); await settle(); await advance(5000); await settle();
    }
  }
  else if (name === 'enter_supersedes_pending_render') {
    // A bare GET standing, B Played and its flight held, then
    // Enter in the form over the same text, and only then the
    // ack. Save supersedes a pending render; Enter, the same
    // edit intent, left it standing and the ack navigated.
    typeText(spec.instruction_a); await blurAndWait(3000); await settle();
    await pointerPlay();
    out.locked = (editor.disabled || editor.readOnly || source.disabled || source.readOnly) ? 1 : 0;
    if (!out.locked) {
      holdFetches = true;
      typeText(spec.instruction_b);
      await pointerPlay();
      document.activeElement = editor;
      dispatch(form, 'focusin', { target: editor });
      implicitSubmit();
      out.navsBeforeFinal = out.navigations.length;
      out.seqBeforeFinal = carrierSeq;
      releaseFetches(); await settle(); await advance(5000); await settle();
    }
  }
  else if (name === 'real_title_lock' || name === 'real_tab_locked'
      || name === 'real_rail_locked') {
    // The served blocks whole: Play submits and the navigation
    // stands slow. The title field the script itself built, Tab
    // in a locked editor (keydown fires on a read-only field in
    // every browser), and the rail HEAD link exactly as its
    // onclick calls ddAddSection.
    typeTitle(spec.marker_a); await pointerPlay(); noteLock();
    out.blocksBefore = blocks.querySelectorAll('.editor-block').length;
    out.textBefore = source.value;
    if (name === 'real_tab_locked') {
      // What the handler did to the key itself, editor and title
      // alike: a refused mint that still preventDefaults is a
      // focus trap, Tab moving focus nowhere for good.
      out.tabEditorPrevented =
        dispatch(editor, 'keydown', { key: 'Tab' }).defaultPrevented ? 1 : 0;
      const title = titleField();
      out.tabTitleFound = title ? 1 : 0;
      out.tabTitlePrevented = title
        ? (dispatch(title, 'keydown', { key: 'Tab' }).defaultPrevented ? 1 : 0) : 0;
    }
    else if (name === 'real_rail_locked') ctx.ddAddSection('HEAD');
    await settle(); await advance(1000);
    out.blocksAfter = blocks.querySelectorAll('.editor-block').length;
    out.textAfter = source.value;
    out.unlockedFields = editableFields().filter(el => !fieldLocked(el)).length;
  }
  else if (name === 'real_play_over_held_save') {
    // A Played by a slow submit, B typed in the real title and
    // Saved, its flight held unanswered, Play pressed over that
    // flight, and only then the real ack. The posted text is not
    // unsaved, so the press found nothing to do and was dropped.
    typeTitle(spec.marker_a); await pointerPlay(); noteLock();
    if (!out.locked) {
      holdFetches = true;
      typeTitle(spec.marker_b); await pressSave();
      out.navsBeforeFinal = out.navigations.length;
      out.seqBeforeFinal = carrierSeq;
      await pointerPlay();
      releaseFetches(); await settle(); await advance(3000); await settle();
    }
  }
  else if (name === 'real_get_over_unacked_flight') {
    // A acked, Play a bare GET standing slow, B typed in the
    // title and blurred, its flight held, Play again. The acked
    // arm never asked whether a flight stood, so a bare GET
    // opened over a disk still holding A.
    typeTitle(spec.marker_a); await blurAndWait(3000); await settle();
    await pointerPlay(); noteLock();
    if (!out.locked) {
      holdFetches = true;
      typeTitle(spec.marker_b); await blurAndWait(3000);
      out.navsBeforeFinal = out.navigations.length;
      out.seqBeforeFinal = carrierSeq;
      await pointerPlay();
      out.navsWhileHeld = out.navigations.length;
      releaseFetches(); await settle(); await advance(3000); await settle();
    }
  }
  else if (name === 'real_doubt_enter') {
    // A Played by a slow submit, B acked over it, the captured
    // submit landing late whole, disk back at A, then Enter in
    // the form with no new input. Play and Save honour the
    // doubt; Enter judged unsaved alone and said nothing.
    typeTitle(spec.marker_a); await pointerPlay(); noteLock();
    if (!out.locked && out.hadSubmit) {
      const late = out.submits[0];
      typeTitle(spec.marker_b); await blurAndWait(3000); await settle();
      const landed = await bridgeRequest('POST', late.action,
        new URLSearchParams(late.fields).toString(),
        'application/x-www-form-urlencoded');
      out.lateStatus = landed.status;
      out.seqBeforeFinal = carrierSeq;
      out.navsBeforeFinal = out.navigations.length;
      document.activeElement = titleField();
      dispatch(form, 'focusin', { target: titleField() });
      implicitSubmit();
      await settle(); await advance(3000); await settle();
    }
  }
  else if (name === 'real_deferred_play_strands'
      || name === 'real_deferred_play_refocus') {
    // A small B Played over a slow submit, no flight in front of
    // it: the press deferred the edit with no timer standing, so
    // a page left standing saved and rendered nothing, ever. The
    // twin refocuses the form - the user resumed editing, the
    // deferred flag cleared - and an ordinary blur later fired
    // the stale pending render nobody still asked for. Fetches
    // stand held over the refocus twin's press, so a press that
    // posts at once is judged at the same moment.
    typeTitle(spec.marker_a); await pointerPlay(); noteLock();
    if (!out.locked) {
      if (name === 'real_deferred_play_refocus') holdFetches = true;
      typeTitle(spec.marker_b);
      out.navsBeforeFinal = out.navigations.length;
      out.seqBeforeFinal = carrierSeq;
      await pointerPlay();
      if (name === 'real_deferred_play_refocus') {
        dispatch(play, 'focusout', { relatedTarget: titleField() });
        document.activeElement = titleField();
        dispatch(form, 'focusin', { target: titleField() });
        out.navsBeforeFinal = out.navigations.length;
        releaseFetches(); await settle();
        await blurAndWait(3000); await settle();
      }
      await advance(5000); await settle();
    }
  }
  else if (name === 'real_play_over_slow_save_same'
      || name === 'real_play_over_slow_enter_same'
      || name === 'real_play_again_slow_play_same') {
    // The same text, no new input anywhere: Save, implicit
    // Enter or Play itself submits and that navigation stands
    // slow or hung, the editor locked over it, and then Play is
    // pressed on the text standing. A Save or Enter submit
    // carries an edit, so the press still asks for a render
    // nobody has opened; a Play submit already carries the
    // render, the control. The button is no editable field, so
    // a locked editor never excuses silence here.
    typeTitle(spec.marker_a);
    if (name === 'real_play_over_slow_save_same') await pressSave();
    else if (name === 'real_play_over_slow_enter_same') {
      implicitSubmit(); await settle(); await advance(1000);
    }
    else await pointerPlay();
    noteLock();
    out.seqBeforeFinal = carrierSeq;
    out.navsBeforeFinal = out.navigations.length;
    await pointerPlay(); await advance(5000); await settle();
  }
  else if (name === 'real_play_again_acked_get_same') {
    // A acked for real on the blur, Play opens the render by a
    // bare GET standing slow, and Play is pressed again on the
    // same snapshot, no new input. The standing render is the
    // one navigation: a second GET for the same text can run
    // the page CODE twice where the first already started.
    typeTitle(spec.marker_a); await blurAndWait(3000); await settle();
    await pointerPlay();
    noteLock();
    out.seqBeforeFinal = carrierSeq;
    out.navsBeforeFinal = out.navigations.length;
    await pointerPlay(); await advance(5000); await settle();
  }
  else if (name === 'real_typed_play_direct'
      || name === 'real_slow_save_play_retry') {
    // A skill editor, its title typed: Play straight away, the
    // control, and Play over a Save standing slow or hung, then
    // Play again. The autosave a skill page is refused with is
    // the real app's answer over the bridge, never spelled here,
    // and a retry that meets the same refusal for ever renders
    // nothing however often the button is pressed.
    typeTitle(spec.marker_a);
    if (name === 'real_slow_save_play_retry') await pressSave();
    noteLock();
    out.seqBeforeFinal = carrierSeq;
    out.navsBeforeFinal = out.navigations.length;
    await pointerPlay(); await advance(2000); await settle();
    if (name === 'real_slow_save_play_retry') {
      await pointerPlay(); await advance(5000); await settle();
    }
  }
  else if (name.startsWith('real_recarry_refused_')) {
    // Labelled fault injection, the one synthetic answer: Save
    // or implicit Enter stands slow or hung, Play re-carries the
    // standing text and that carrier is refused 409, nothing
    // stored. The injection is spent on the Play press alone -
    // cleared after it, so a page that renders without a fetch
    // never has its next ordinary save poisoned - and everything
    // after is answered by the real app over the bridge. Then
    // Save again, or the page closed.
    typeTitle(spec.marker_a);
    if (name.includes('_enter_')) {
      implicitSubmit(); await settle(); await advance(1000);
    } else await pressSave();
    noteLock();
    out.seqBeforeFinal = carrierSeq;
    out.navsBeforeFinal = out.navigations.length;
    nextFetchOutcome = '409';
    await pointerPlay(); await advance(2000); await settle();
    nextFetchOutcome = 'ok';
    if (name.endsWith('_close')) {
      fireBeforeUnload(); closePage(false);
      await settle(); await advance(1000); await settle();
    } else {
      await pressSave(); await advance(3000); await settle();
    }
  }
  else if (name === 'real_slow_play_control_5s'
      || name.startsWith('real_stopped_')) {
    // A navigation that never lands. The vm captures a form submit
    // or a location change and lands neither, which is exactly
    // the page a user is left on after Esc or Stop on a slow
    // Play, or a server that hangs: no pageshow, persisted or
    // otherwise, ever arrives, because no browser guarantees one
    // for a stop. Only time passes. The control stands about
    // five seconds, a slow Play still honestly in flight, and
    // Play again must post no duplicate. The stopped cells stand
    // ten virtual minutes, well past the thirty seconds the
    // page's own fetch abort already treats as unanswered, with
    // a benign focus and visibility change at the end so a bound
    // checked on return to the page is judged as kindly as a
    // timer. Nothing is clicked, typed or closed inside the hold,
    // so any carrier or navigation there is the page acting on
    // its own. Typing after the hold is attempted only where the
    // fields stand typeable, as a browser allows it: a stub that
    // typed into a read-only field would prove the stub.
    const stopped = name.startsWith('real_stopped_');
    if (!stopped || name.startsWith('real_stopped_play_')) {
      typeTitle(spec.marker_a);
      await pointerPlay();
    } else if (name.startsWith('real_stopped_save_')) {
      typeTitle(spec.marker_a);
      await pressSave();
    } else if (name.startsWith('real_stopped_noedit_')) {
      document.activeElement = play;
      dispatch(play, 'click', {});
      await settle(); await advance(1000);
    } else {
      // Acked first, then Play: today a bare GET carrying
      // nothing, the editor locked over a navigation that owes
      // no save at all. Judged on the page left standing, never
      // on which carrier the press chose.
      typeTitle(spec.marker_a);
      await blurAndWait(3000);
      await pointerPlay();
    }
    noteLock();
    out.lockedAtHold = allLocked();
    out.seqAtHold = carrierSeq;
    out.navsAtHold = out.navigations.length;
    out.submitsAtHold = out.submits.length;
    const alertsAtHold = out.alerts.length;
    const textsAtHold = out.texts.length;
    if (!stopped) {
      await advance(3000);
      dispatch(play, 'click', {});
      await settle(); await advance(1000);
      out.seqAfterHold = carrierSeq;
      out.navsAfterHold = out.navigations.length;
      out.lockedAfterHold = allLocked();
    } else {
      await advance(600000);
      dispatch(window, 'focus', {});
      dispatch(document, 'visibilitychange', {});
      await advance(1000); await settle();
      const fields = editableFields();
      out.fieldsAfterHold = fields.length;
      out.unlockedAfterHold =
        fields.length && fields.every(el => !fieldLocked(el)) ? 1 : 0;
      out.lockedAfterHold = allLocked();
      out.seqAfterHold = carrierSeq;
      out.navsAfterHold = out.navigations.length;
      out.wordsAfterHold = out.alerts.slice(alertsAtHold)
        .concat(out.texts.slice(textsAtHold));
      out.seqBeforeFinal = carrierSeq;
      out.navsBeforeFinal = out.navigations.length;
      if (name.endsWith('_close')) {
        fireBeforeUnload(); closePage(false);
        await settle(); await advance(1000); await settle();
      } else if (name.endsWith('_retry_play')) {
        await pointerPlay(); await advance(3000); await settle();
      } else if (name.endsWith('_type_save')) {
        if (out.unlockedAfterHold) typeTitle(spec.marker_b);
        await pressSave(); await advance(3000); await settle();
      } else {
        await pressSave(); await advance(3000); await settle();
      }
    }
  }
  else if (name.indexOf('ord627_') === 0) {
    // Issue 627, ordering whole. Every carrier below is the real
    // page's own, in its own wire bytes, answered by the real
    // app; the cells only choose the order the network delivers
    // them in, which no client controls. No revision, sequence,
    // hash or field spelling is named anywhere: whatever ordering
    // the page and server agree between themselves rides in these
    // bytes whole, and the disk after the last delivery, with no
    // further input to rescue it, is the outcome judged.
    if (name === 'ord627_close_late_fetch' || name === 'ord627_rename_late_fetch'
        || name === 'ord627_in_order_close') {
      // The concrete cell (CodeRabbit, PR 613): autosave A posted
      // and unanswered, B typed over it, the page closed so B
      // leaves on its closing carrier without waiting for A, and
      // only then A delivered. The rename twin types both texts
      // under a BOOKMARK that is not the route. The control
      // delivers A before the close, the order the page meant.
      holdFetches = true;
      typeText(spec.instruction_a); await blurAndWait(3000);
      out.seqAfterA = carrierSeq;
      if (name === 'ord627_in_order_close') { releaseFetches(); await settle(); await advance(1000); await settle(); }
      holdFetches = false;
      typeText(spec.instruction_b);
      fireBeforeUnload();
      closePage(false); await settle();
      out.seqAfterClose = carrierSeq;
      pageDead = true; timers.clear();   // closed: no timer or retry can rescue the disk
      releaseFetches(); await settle();
    } else if (name === 'ord627_late_beacon') {
      // A closed into the cache, its beacon delayed on the wire,
      // the page restored, B typed and acked for real, and only
      // then the older beacon delivered. No input follows it.
      holdBeacons = true;
      typeText(spec.instruction_a);
      closePage(true); await settle();
      out.seqAfterA = carrierSeq;
      document.visibilityState = 'visible'; document.hidden = false;
      dispatch(window, 'pageshow', { persisted: true });
      await advance(1000); await settle();
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      out.seqAfterClose = carrierSeq;
      pageDead = true; timers.clear();
      await releaseBeacons(); await settle();
    } else if (name === 'ord627_tab_play') {
      // One tab Playing: its form submit is a navigation the
      // bridge never saw, captured whole with every field the
      // page put on it. The cell delivers it when the network
      // would, which can be after another tab has saved: the
      // standing navigation locks this page, never the other tab.
      typeText(spec.instruction_a); await pointerPlay();
      await advance(1000); await settle();
      out.hadSubmit = out.submits.length ? 1 : 0;
    } else if (name === 'ord627_tab_save') {
      // One tab, loaded whenever the cell loaded it: a text typed
      // whole and blurred, the real answer whole. Two-tab cells
      // load both editors before either saves, so a stale tab is
      // stale in everything the server served it, not by claim.
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
      await advance(1000); await settle();
    } else if (name === 'ord627_tab_close') {
      typeText(spec.instruction_a);
      fireBeforeUnload();
      closePage(false); await settle(); pageDead = true; timers.clear();
    } else if (name === 'ord627_tab_sequential') {
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
    } else if (name === 'ord627_tab_revert') {
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
      typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
    } else if (name === 'ord627_stale_restore') {
      // This editor was loaded before the disk moved on. Its owed
      // text is closed into the cache, the beacon delayed, the
      // page restored and blurred so the page itself tries the
      // owed text again while it stands, and only then the delayed
      // beacon delivered too. Both roads carry the stale text.
      holdBeacons = true;
      typeText(spec.instruction_a);
      closePage(true); await settle();
      document.visibilityState = 'visible'; document.hidden = false;
      dispatch(window, 'pageshow', { persisted: true });
      await advance(1000); await settle();
      await blurAndWait(3000); await settle();
      out.alertsBeforeBeacon = out.alerts.length;
      out.textsBeforeBeacon = out.texts.length;
      out.seqBeforeBeacon = carrierSeq;
      pageDead = true; timers.clear();
      await releaseBeacons(); await settle();
    } else if (name.indexOf('ord627_refused_then_') === 0) {
      // The stale save first, answered for real; only then the
      // road under test, its carriers counted from there.
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
      out.seqAtRefusal = carrierSeq;
      out.navsAtRefusal = out.navigations.length;
      out.submitsAtRefusal = out.submits.length;
      if (name === 'ord627_refused_then_play') { await pointerPlay(); await settle(); }
      else if (name === 'ord627_refused_then_retype') {
        typeText(spec.instruction_b); await blurAndWait(3000); await settle();
      } else { fireBeforeUnload(); closePage(false); await settle(); pageDead = true; timers.clear(); }
      out.editorValue = editor.value;
      out.sourceValue = source.value;
    } else if (name === 'ord627_normalisation_echo') {
      // Non-canonical bytes saved, then the page left standing
      // and blurred again with nothing typed: a page dirty
      // against its own snapshot re-carries and meets itself.
      typeText(spec.instruction_a); await blurAndWait(3000); await settle();
      out.seqAfterSave = carrierSeq;
      await blurAndWait(3000); await advance(3000); await settle();
    } else if (name === 'ord627_hung_own_save') {
      // The standing hung-navigation shape, judged for ordering:
      // the older text on its own Save submit, captured whole and
      // never delivered here, the watchdog unlocking the editor
      // the page still stands in, a newer edit typed in that same
      // editor and acked whole by the real app. Only the cell
      // chooses when the hung submit finally lands, which is the
      // network's choice, never the page's.
      typeText(spec.instruction_a); await pressSave();
      await advance(65000); await settle();
      out.lockedAfterWatchdog = (editor.disabled || editor.readOnly
        || source.disabled || source.readOnly) ? 1 : 0;
      typeText(spec.instruction_b);
      await blurAndWait(3000); await settle();
    } else if (name === 'ord627_press_save' || name === 'ord627_press_play') {
      // One explicit press in the editor as served, its real
      // script running whole over its real inputs: the text
      // standing in it when nothing is typed, a correction typed
      // whole when the cell names one. A form navigation the
      // press makes is captured in its wire bytes for the cell to
      // deliver; a fetch is answered by the real app here.
      if (spec.instruction_a != null) typeText(spec.instruction_a);
      if (name === 'ord627_press_save') await pressSave();
      else await pointerPlay();
      await advance(1000); await settle();
    }
  }
  else if (name === 'capture_play_651') {
    // Issue 651: capture_play whole - typed, no blur, Play straight
    // away - plus the page left standing recorded at the end, so a
    // fix that checks the save before leaving is judged on the
    // editor the user still holds, not only on its carriers.
    document.activeElement = editor;
    editor.value = spec.instruction;
    dispatch(editor, 'input', {}); dispatch(form, 'input', { target: editor });
    await pointerPlay();
    await settle(); await advance(3000); await settle();
    out.finalEditorValue = editor.value;
    out.finalSourceValue = source.value;
    out.finalEditorLocked = fieldLocked(editor) ? 1 : 0;
    out.finalSourceLocked = fieldLocked(source) ? 1 : 0;
  }
  else if (name === 'trim_651') {
    // Issue 651: the real served ddTrimSectionText, judged on what
    // it answers, never on the clock. The long interior run is the
    // quadratic shape's own input, answered exact here; the cost
    // shape is pinned in Perl over the served script.
    const trim = ctx.ddTrimSectionText;
    out.trimFound = typeof trim === 'function' ? 1 : 0;
    if (out.trimFound) {
      const run = ' '.repeat(16000);
      out.trimInterior = trim('  x' + run + 'y \t\r\n') === 'x' + run + 'y' ? 1 : 0;
      out.trimAllSpace = trim(' \t\r\n  ') === '' ? 1 : 0;
      out.trimFeff = trim(' \uFEFFx\uFEFF ') === '\uFEFFx\uFEFF' ? 1 : 0;
      out.trimEdges = trim('\t\n a\tb \n\r') === 'a\tb' ? 1 : 0;
      out.trimEmpty = trim('') === '' && trim('x') === 'x' ? 1 : 0;
    }
  }
  else if (name === 'keyboard_enter' || name === 'keyboard_space') {
    type(); document.activeElement = play;
    dispatch(form, 'focusout', { relatedTarget: play, target: editor });
    dispatch(play, 'focus', {});
    await advance(250);
    if (name === 'keyboard_enter') {
      const ev = dispatch(play, 'keydown', { key: 'Enter' });
      if (!ev.defaultPrevented) dispatch(play, 'click', {});
    } else {
      dispatch(play, 'keydown', { key: ' ' });
      const ev = dispatch(play, 'keyup', { key: ' ' });
      if (!ev.defaultPrevented) dispatch(play, 'click', {});
    }
    await settle(); await advance(1000);
  }
  return out;
}
(async () => {
  const facts = {};
  for (const name of (spec.scenarios || ['type_then_play','no_edit','blur_first','save_failure','double_play','keyboard_enter','keyboard_space','blur_save_in_flight','held_second_press','abandoned_press','overwritten_release_timer','keyboard_after_abandoned_press','bfcache_restore','pageshow_not_persisted','press_before_cancel_timer','autosave_in_flight_then_play','save_after_autosave_then_play','save_after_autosave_then_close','blur_timer_during_fetch','close_during_fetch_reblurred','play_waiting_type_then_close','bfcache_dirty_restore','fetch_500_then_play','fetch_reject_then_close','fetch_fails_while_play_waits','fetch_fails_then_play_again','large_blur','implicit_enter_then_close','large_in_flight_close','enter_during_fetch','enter_while_play_waits','save_waiting_then_play','bfcache_old_fetch_settles','bfcache_old_settle_new_flight','edit_after_play_submit_then_close','invalid_empty204_then_close','invalid_login200_then_close','play_waits_fetch_fails_newer_edit','enter_during_navigation','queued_edit_flight_fails','pagehide_without_beacon','ack_stale_html_then_close','ack_saved_zero_then_close','ack_missing_fields_then_play','ack_numeric_play_url_then_play','no_edit_blur','type_revert_blur','cumulative_keepalive_close','revert_during_flight_loaded','revert_during_flight_saved','bfcache_forgets_quota','enter_unedited','enter_reverted','warned_close_cancelled']))
    facts[name] = await scenario(name);
  process.stdout.write(JSON.stringify(facts));
})();
JS

SKIP: {
    skip 'node is not available on this machine', 82 if !command_in_path('node');
    skip 'the editor script was not served', 82 if !defined $script;

    # The main batch stands on a real saved page served by the
    # real app, its own form action, data-play-url, inputs and
    # script bytes - the invented pin612-render-destination this
    # replaces is gone, so every autosave below is answered by
    # the bridge with the server's own ack and lands on this disk.
    # The scenarios share that one page in sequence, as visits to
    # it would; each types its own text whole before it acts.
    my $main_sep = ':' . ( '-' x 80 ) . ':';
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin612\n$main_sep\nBOOKMARK: pin612\n$main_sep\nHTML: <p>old-612</p>\n" ) );
    my $main_edit = $app->handle(
        path => '/app/pin612/edit', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
    my $main_html = _drain( $main_edit->[2] );
    my ($main_script) = grep { /ddPlayButton/ } ( $main_html =~ /<script>(.*?)<\/script>/gs );
    $main_script //= $script;
    my ( $main_form_attrs, $main_form_html ) =
      $main_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
    my ($main_form_action) = ( $main_form_attrs // '' ) =~ /\baction="([^"]*)"/;
    my ($main_play_attrs)  = $main_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
    my ($main_play_url)    = ( $main_play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
    $main_play_url    //= '';
    $main_form_action //= '';
    my @main_inputs;
    while ( ( $main_form_html // '' ) =~ /<input([^>]*)>/g ) {
        my $attrs = $1;
        my %input = map { $_ => ( ( $attrs =~ /\b$_="([^"]*)"/ )[0] // '' ) } qw(id name value type);
        push @main_inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
    }

    # Block loading needs a full DOM and is not under test; the
    # wiring under test stands before it. Remove only those two
    # load lines, keep every handler the page ships.
    my $wiring = $main_script;
    $wiring =~ s/^ddSource\.value = .*;$//m;
    $wiring =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;

    my ( $out, $err, $exit ) = _run_driver( $driver, $wiring, {
        has_play_url => $main_play_url ne '' ? 1 : 0,
        play_url     => $main_play_url,
        form_action  => $main_form_action,
        inputs       => \@main_inputs,
    } );
    my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
    ok( $facts, 'driver: the real served editor script ran in the vm' )
      or diag "node exit $exit: $err";

    SKIP: {
        skip 'the driver produced no facts', 81 if !$facts;

        my $saves = sub { my ($f) = @_; return [ @{ $f->{submits} }, @{ $f->{fetches} }, @{ $f->{beacons} } ] };
        my $render_opened = sub {
            my ($f) = @_;
            return 1 if grep { ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} };
            return 1 if $main_play_url ne ''
              && grep { /\A\Q$main_play_url\E(?:\?|\z)/ } @{ $f->{navigations} };
            return 1 if $main_play_url ne ''
              && grep { ( $_->{action} // '' ) =~ /\A\Q$main_play_url\E(?:\?|\z)/ } @{ $f->{submits} };
            return 0;
        };
        my $typed_saved = sub {
            my ($f) = @_;
            return grep { ( $_->{instruction} // '' ) =~ /typed-marker-612/ || ( $_->{body} // '' ) =~ /typed-marker-612/ } @{ $saves->($f) };
        };

        my $t = $facts->{type_then_play};
        is( scalar @{ $saves->($t) }, 1,
            'AC1: type then Play saves exactly once, the focusout timer adds no second submit' );
        ok( $typed_saved->($t), 'AC1: the one save carries the typed content' );
        ok( $render_opened->($t),
            'AC1: type then Play opens the rendered page, it does not only save' )
          or diag( JSON::PP->new->encode($t) );
        ok( !( grep { ( $_->{mode} // '' ) eq 'edit' } @{ $t->{submits} } ) || $render_opened->($t) && @{ $saves->($t) } == 1 && @{ $t->{navigations} },
            'AC1: no edit-mode submit navigates instead of the render' );
        ok( $main_play_url eq ''
              || ( grep { /\A\Q$main_play_url\E(?:\?|\z)/ } @{ $t->{navigations} } )
              || ( grep { ( $_->{action} // $_->{url} // '' ) =~ /\A\Q$main_play_url\E(?:\?|\z)/ } @{ $saves->($t) } ),
            'R3: data-play-url, while carried, is the destination Play actually uses; removed, the render submit stands' );

        my $n = $facts->{no_edit};
        ok( $render_opened->($n), 'AC2: Play with no edit opens the rendered page' );
        ok( @{ $saves->($n) } <= 1, 'AC2: Play with no edit submits at most once' );

        my $b = $facts->{blur_first};
        is( scalar @{ $saves->($b) }, 1,
            'AC2: blur to elsewhere first still autosaves exactly once' );
        ok( $typed_saved->($b), 'AC2: the blur autosave carries the typed content, no lost edit' );

        my $f = $facts->{save_failure};
        ok( @{ $f->{fetches} }
              ? ( !$render_opened->($f) || !@{ $f->{navigations} } )
                && ( @{ $f->{alerts} } || grep { /fail|error|could not/i } @{ $f->{texts} } )
              : @{ $f->{submits} } == 1,
            'AC2: save failure is shown, never a silent render (fetch shows it; form submit lands on the 400 above)' )
          or diag( JSON::PP->new->encode($f) );

        my $d = $facts->{double_play};
        is( scalar @{ $saves->($d) }, 1, 'AC2: double Play saves once, no duplicate submit' );
        ok( $render_opened->($d), 'AC2: double Play still opens the rendered page' );

        for my $case ( [ keyboard_enter => 'Enter' ], [ keyboard_space => 'Space' ] ) {
            my $k = $facts->{ $case->[0] };
            is( scalar @{ $saves->($k) }, 1,
                "AC2: tab to Play then $case->[1] saves exactly once" );
            ok( $typed_saved->($k) && $render_opened->($k),
                "R4: tab to Play then $case->[1] saves the typed content and opens the render" )
              or diag( JSON::PP->new->encode($k) );
        }

        my $flight = $facts->{blur_save_in_flight};
        ok( $typed_saved->($flight), '612 Minor: blur save in flight carries the typed content' );
        ok( $render_opened->($flight),
            '612 Minor: Play clicked while the blur save is in flight still opens the render, not dropped' )
          or diag( JSON::PP->new->encode($flight) );
        is( scalar @{ $saves->($flight) }, 1,
            '612 Minor: Play after a blur autosave still saves exactly once, no second POST of the same edit' )
          or diag( JSON::PP->new->encode($flight) );
        my $held = $facts->{held_second_press};
        is( scalar @{ $saves->($held) }, 1,
            '612 Minor: a held second press saves exactly once, the first timer adds none' );
        ok( $typed_saved->($held) && $render_opened->($held),
            '612 Minor: the held second Play press opens the render with the typed content' )
          or diag( JSON::PP->new->encode($held) );
        my $abandoned = $facts->{abandoned_press};
        is( scalar @{ $saves->($abandoned) }, 1,
            '612 Minor: an abandoned press with Play focused still saves once' );
        ok( $typed_saved->($abandoned),
            '612 Minor: the abandoned press save carries the typed content, no lost edit' );

        my $overwritten = $facts->{overwritten_release_timer};
        is( scalar @{ $saves->($overwritten) }, 1,
            '612 timer: a second release never orphans the first timer to autosave under a held Play press' )
          or diag( JSON::PP->new->encode($overwritten) );
        ok( $typed_saved->($overwritten) && $render_opened->($overwritten),
            '612 timer: the held Play press after two releases opens the render with the typed content' );
        my $shift_tab = $facts->{keyboard_after_abandoned_press};
        is( scalar @{ $saves->($shift_tab) }, 1,
            '612 timer: fresh keyboard focus on Play invalidates the abandoned press timer' )
          or diag( JSON::PP->new->encode($shift_tab) );
        ok( $typed_saved->($shift_tab) && $render_opened->($shift_tab),
            '612 timer: Enter on Play after an abandoned Save press opens the render, no edit submit first' );

        my $bf = $facts->{bfcache_restore};
        is( scalar @{ $saves->($bf) }, 2,
            '612 bfcache: a page restored from bfcache can save again, the submit-once flags do not stand for good' )
          or diag( JSON::PP->new->encode($bf) );
        ok( ( grep { ( $_->{instruction} // '' ) =~ /restored-marker-612/ || ( $_->{body} // '' ) =~ /restored-marker-612/ } @{ $saves->($bf) } )
              && $render_opened->($bf),
            '612 bfcache: the save after the restore carries the new edit and opens the render' );
        is( scalar @{ $saves->( $facts->{pageshow_not_persisted} ) }, 1,
            '612 bfcache: a pageshow that is no restore resets nothing, the double-submit guard stands' );
        my $cancel = $facts->{press_before_cancel_timer};
        is( scalar @{ $saves->($cancel) }, 1,
            '612 timer: a new press before the pointercancel timer runs is never autosaved before its activation' )
          or diag( JSON::PP->new->encode($cancel) );
        ok( $typed_saved->($cancel) && $render_opened->($cancel),
            '612 timer: that press opens the render with the typed content, no edit submit first' );

        # Hostile read, second fault: the deferral only shrinks
        # the in-flight window CodeRabbit named, it never closes
        # it. Blur, wait the deferral out so the autosave stands
        # posted and unanswered on a slow server, then press Play
        # whole. The explicit action judged only its own flag, so
        # the same edit posted twice. R2 says no duplicate submit
        # and the render still opens, so both stand here together:
        # blocking Play behind the edit submit keeps the count and
        # loses the render, and this cell reds either way. Said
        # plainly, it may force the autosave onto fetch - posted
        # once, awaited by Play, then the render opened - because
        # a form submit already navigating to the editor cannot
        # be turned into the render. Any mechanism with that
        # outcome passes; no spelling is pinned.
        my $slow = $facts->{autosave_in_flight_then_play};
        is( scalar @{ $saves->($slow) }, 1,
            '612 in flight: Play pressed while the fired blur autosave stands unanswered posts no second save of the same edit' )
          or diag( JSON::PP->new->encode($slow) );
        ok( $typed_saved->($slow),
            '612 in flight: the one save in that window carries the typed content' );
        ok( $render_opened->($slow),
            '612 in flight: that Play press still opens the rendered page once the server answers, never dropped' )
          or diag( JSON::PP->new->encode($slow) );

        # Hostile read on the fetch autosave, blocking faults
        # proven on the code. A Save pressed over content the
        # autosave already saved set the action flag and returned
        # without clearing it (App.pm ddSubmitEditor: the saved
        # branch, mode not render), so the next edit could never
        # Play and pagehide answered for nothing - a bricked page
        # and a lost edit. A blur timer that fired while a fetch
        # stood unanswered was discarded against the standing
        # promise and nothing rechecked the dirty edit when the
        # answer landed. A close over the same content reblurred
        # during the fetch beaconed a second copy of the save
        # already posted. An edit typed while Play waited on a
        # slow fetch was dropped by pagehide's action guard, and
        # a bfcache restore cleared the dirty flag over it too.
        # The failure cells drive the fetch for real at last - the
        # save_failure cell above never fetches, its Play submits
        # the form - 500, rejection, and failure landing in the
        # middle of a Play wait. The large cell stands on the
        # spec's 64KiB keepalive quota: keepalive on every
        # autosave makes a large page unsavable by blur, refused
        # by the browser before the server is asked. No cell pins
        # a large beacon on close: past the quota a closing page
        # has no honest carrier, so what a large unsaved edit
        # gets on close - a warning on the way out, an earlier
        # save, an accepted loss - needs a ruling, named in the
        # POD below, never a pin demanding the impossible.
        my $accepted = sub {
            my ($f) = @_;
            return [ @{ $f->{submits} },
                grep { $_->{accepted} } @{ $f->{fetches} }, @{ $f->{beacons} } ];
        };
        my $carrying = sub {
            my ( $f, $marker ) = @_;
            return grep { ( $_->{instruction} // '' ) =~ /\Q$marker\E/ || ( $_->{body} // '' ) =~ /\Q$marker\E/ }
              @{ $accepted->($f) };
        };
        my $alerted = sub {
            my ($f) = @_;
            return @{ $f->{alerts} } || grep { /fail|error|could not/i } @{ $f->{texts} };
        };

        my $brick = $facts->{save_after_autosave_then_play};
        is( scalar $carrying->( $brick, 'second-marker-612' ), 1,
            '612 brick: Save over an autosaved page, then a fresh edit, Play saves that edit exactly once' )
          or diag( JSON::PP->new->encode($brick) );
        ok( $render_opened->($brick),
            '612 brick: that Play opens the rendered page, the no-op Save bricks nothing' );
        is( scalar $carrying->( $facts->{save_after_autosave_then_close}, 'second-marker-612' ), 1,
            '612 brick: closing over the fresh edit after that Save carries it out exactly once' )
          or diag( JSON::PP->new->encode( $facts->{save_after_autosave_then_close} ) );

        is( scalar $carrying->( $facts->{blur_timer_during_fetch}, 'second-marker-612' ), 1,
            '612 in flight: an edit blurred while the first fetch stands unanswered is autosaved once the answer lands, no further input' )
          or diag( JSON::PP->new->encode( $facts->{blur_timer_during_fetch} ) );
        is( scalar @{ $saves->( $facts->{close_during_fetch_reblurred} ) }, 1,
            '612 in flight: closing over the same content reblurred during its fetch saves exactly once, no beacon beside the posted fetch' )
          or diag( JSON::PP->new->encode( $facts->{close_during_fetch_reblurred} ) );
        is( scalar $carrying->( $facts->{play_waiting_type_then_close}, 'second-marker-612' ), 1,
            '612 in flight: an edit typed while Play waits on a slow fetch is carried out on close, never dropped by the wait' )
          or diag( JSON::PP->new->encode( $facts->{play_waiting_type_then_close} ) );
        ok( $carrying->( $facts->{bfcache_dirty_restore}, 'second-marker-612' ),
            '612 bfcache: that unsaved edit frozen, restored and closed with no new input still leaves the page saved' )
          or diag( JSON::PP->new->encode( $facts->{bfcache_dirty_restore} ) );

        my $five = $facts->{fetch_500_then_play};
        ok( $alerted->($five), '612 failure: a blur fetch answered 500 is shown, never swallowed' );
        ok( $render_opened->($five) && $carrying->( $five, 'typed-marker-612' ),
            '612 failure: Play after that 500 retries the edit whole and opens the render' )
          or diag( JSON::PP->new->encode($five) );
        my $rejected = $facts->{fetch_reject_then_close};
        ok( $alerted->($rejected), '612 failure: a blur fetch rejected outright is shown too' );
        ok( $carrying->( $rejected, 'typed-marker-612' ),
            '612 failure: closing after the rejected fetch still carries the edit out' )
          or diag( JSON::PP->new->encode($rejected) );
        my $waited = $facts->{fetch_fails_while_play_waits};
        ok( !$render_opened->($waited),
            '612 failure: Play waiting on a fetch that answers 500 opens no render of an unsaved edit' )
          or diag( JSON::PP->new->encode($waited) );
        ok( $alerted->($waited), '612 failure: that failure in the middle of the wait is shown' );
        ok( $render_opened->( $facts->{fetch_fails_then_play_again} )
              && $carrying->( $facts->{fetch_fails_then_play_again}, 'typed-marker-612' ),
            '612 failure: Play pressed again after it retries the edit and opens the render' )
          or diag( JSON::PP->new->encode( $facts->{fetch_fails_then_play_again} ) );

        my $large = $facts->{large_blur};
        ok( ( grep { ( $_->{bytes} // 0 ) > 65536 || length( $_->{instruction} // '' ) > 65536 }
              $carrying->( $large, 'large-marker-612' ) ),
            '612 large: a blur autosave past the 64KiB keepalive quota is accepted whole, never refused by the browser' )
          or diag( JSON::PP->new->encode( { fetches => $large->{fetches}, alerts => $large->{alerts} } ) );
        ok( !$alerted->($large), '612 large: that large blur shows no save failure' );

        is( scalar @{ $saves->( $facts->{implicit_enter_then_close} ) }, 1,
            '612 enter: an implicit Enter submit then close saves the edit exactly once, no beacon beside the submit' )
          or diag( JSON::PP->new->encode( $facts->{implicit_enter_then_close} ) );

        # Hostile read on the one state machine, the unambiguous
        # in-scope faults, outcome only. A large edit posted by an
        # ordinary non-keepalive fetch counted as posted, so
        # beforeunload and pagehide both returned and a close lost
        # it in silence. An implicit Enter submit bypassed the
        # machine whole: during a held fetch it posted the same
        # content again, and while Play waited it navigated beside
        # the render the answer then opened. A Save waiting on the
        # fetch swallowed a later Play outright, no render and no
        # word. A bfcache restore reset the guards with no
        # generation, so the pre-freeze answer could render a page
        # nobody pressed Play on since, or null the fresh flight
        # standing in its place. The navigating latch answered for
        # nothing typed after a slow Play submit. And response.ok
        # alone marked a 204 and a redirected login page saved.
        # The queued cell is the plain R2 half of a failure
        # mid-wait: the edit that failed is not the edit standing,
        # so Play tries the current one; whether that also renders
        # past the shown failure is not pinned. No cell demands a
        # large beacon, a stopped-navigation detector, or an
        # acknowledgement spelling.
        my $warned = sub {
            my ($f) = @_;
            return grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' } @{ $f->{beforeunload} || [] };
        };

        my $large_flight = $facts->{large_in_flight_close};
        my @large_fetches = grep { $_->{accepted} } @{ $large_flight->{fetches} };
        my $large_bytes = 0;
        $large_bytes += $_->{bytes} // 0 for @large_fetches;
        ok( $warned->($large_flight)
              || ( @large_fetches && $large_bytes > 65536 && !grep { !$_->{keepalive} } @large_fetches ),
            '612 large: closing over a large edit in flight on an ordinary fetch is warned, or its carrier is guaranteed, never silent' )
          or diag( JSON::PP->new->encode( { fetches => $large_flight->{fetches},
                beforeunload => $large_flight->{beforeunload}, beacons => $large_flight->{beacons} } ) );

        is( scalar @{ $accepted->( $facts->{enter_during_fetch} ) }, 1,
            '612 enter: Enter in a form field during a held fetch saves the same content exactly once, no duplicate submit beside it' )
          or diag( JSON::PP->new->encode( $facts->{enter_during_fetch} ) );
        is( scalar @{ $accepted->( $facts->{enter_while_play_waits} ) }, 1,
            '612 enter: Enter while Play waits on the fetch still saves exactly once' )
          or diag( JSON::PP->new->encode( $facts->{enter_while_play_waits} ) );
        # Enter is the latest edit intent, exactly as Save is in
        # the save-supersedes cell below: this cell once demanded
        # the one navigation, and the hostile read ruled that
        # navigation the fault - a waiting Play, not only a
        # pending render, is superseded by the Enter after it.
        is( @{ $facts->{enter_while_play_waits}{submits} } + @{ $facts->{enter_while_play_waits}{navigations} }, 0,
            '612 enter: and no navigation follows at all, Enter superseding the waiting Play exactly as Save does, never a render the latest intent never asked for' );

        my $swallowed = $facts->{save_waiting_then_play};
        ok( $render_opened->($swallowed),
            '612 intent: Save waiting on a slow fetch, then Play, opens the render when the answer lands, the latest intent is never swallowed' )
          or diag( JSON::PP->new->encode($swallowed) );
        is( scalar @{ $accepted->($swallowed) }, 1,
            '612 intent: that Save then Play saves the edit exactly once' );

        is( @{ $facts->{bfcache_old_fetch_settles}{submits} }
              + @{ $facts->{bfcache_old_fetch_settles}{navigations} }, 0,
            '612 bfcache: a pre-freeze fetch settling after the restore navigates nowhere, no spontaneous render' )
          or diag( JSON::PP->new->encode( $facts->{bfcache_old_fetch_settles} ) );
        is( scalar $carrying->( $facts->{bfcache_old_settle_new_flight}, 'second-marker-612' ), 1,
            '612 bfcache: that old answer nulls no fresh flight, closing over the posted new edit sends no second copy' )
          or diag( JSON::PP->new->encode( $facts->{bfcache_old_settle_new_flight} ) );

        my $latched = $facts->{edit_after_play_submit_then_close};
        ok( $latched->{locked} || $warned->($latched)
              || $carrying->( $latched, 'second-marker-612' ) == 1,
            '612 latch: an edit typed after a slow Play submit, differing from the submitted snapshot, is carried out or warned on close, unless the submit locked the editor' )
          or diag( JSON::PP->new->encode($latched) );

        for my $case ( [ invalid_empty204_then_close => 'a 204 with no body' ],
            [ invalid_login200_then_close => 'a redirected login page answering 200' ] )
        {
            my $invalid = $facts->{ $case->[0] };
            ok( $alerted->($invalid) || $warned->($invalid)
                  || $carrying->( $invalid, 'typed-marker-612' ) == 1,
                "612 answer: $case->[1] is never marked saved, the failure is shown or the edit still leaves on close" )
              or diag( JSON::PP->new->encode($invalid) );
        }

        is( scalar $carrying->( $facts->{play_waits_fetch_fails_newer_edit}, 'second-marker-612' ), 1,
            '612 failure: Play waiting on a held save that answers 500 tries the newer edit standing, exactly once, never drops it with the old' )
          or diag( JSON::PP->new->encode( $facts->{play_waits_fetch_fails_newer_edit} ) );

        # Hostile read on the acknowledged machine, client half.
        # The submit handler judged the flight, the wait and the
        # saved snapshot, never the navigating latch, so Enter
        # during a slow Play navigation posted the same content
        # again. A queued newer edit was retried only when the
        # flight it queued behind saved (saved and queued), so a
        # 500 for the old edit discarded the new one in silence
        # with no Play to rescue it. And the pagehide fallback
        # where sendBeacon stands absent was a plain fetch, which
        # a closing page aborts: small, it had an honest carrier
        # and never asked for it. Outcome only: one save, the
        # newer edit saved, a carrier that survives the close or
        # a warning - no latch or flag spelling is pinned.
        my $navigating = $facts->{enter_during_navigation};
        ok( $navigating->{locked} || @{ $saves->($navigating) } == 1,
            '612 latch: Enter during a slow Play navigation saves the same content exactly once, no duplicate submit' )
          or diag( JSON::PP->new->encode($navigating) );
        is( scalar $carrying->( $facts->{queued_edit_flight_fails}, 'second-marker-612' ), 1,
            '612 failure: a newer edit queued behind a flight that answers 500 is saved exactly once, never discarded with the old' )
          or diag( JSON::PP->new->encode( $facts->{queued_edit_flight_fails} ) );
        my $no_beacon = $facts->{pagehide_without_beacon};
        ok( $warned->($no_beacon)
              || ( grep { $_->{keepalive} && $_->{accepted} } @{ $no_beacon->{fetches} } )
              || $carrying->( { %$no_beacon, fetches => [], beacons => [] }, 'typed-marker-612' ),
            '612 close: without sendBeacon a small unsaved edit leaves on a carrier that survives the close, or the close is warned, never a plain fetch the close aborts' )
          or diag( JSON::PP->new->encode($no_beacon) );

        # Hostile read on the structured ack, client half: the
        # ack was never required. An editor-shaped fallback stood
        # beside it, so a stale editor 200 marked the edit saved
        # whole; the string "0" is truthy, so {"saved":"0"} did
        # too; {"saved":1} with no id and no play_url left Play
        # navigating bare to the destination a prior save left,
        # rename and all; and a numeric play_url threw where the
        # destination was spelled, guards already latched, a
        # bricked page. Outcome only: an answer that is no ack
        # marks nothing saved, Play posts the standing edit
        # whole, and nothing throws. A well-formed ack naming
        # the wrong id is not pinned. Beside them: an unedited
        # blur posted a save for nothing (the blank and skill 409
        # alert), typing reverted byte for byte included, and
        # the cumulative keepalive budget, where a held 40KiB
        # autosave leaves no room for the newer 40KiB on close.
        for my $case ( [ ack_stale_html_then_close => 'a stale editor page answering 200' ],
            [ ack_saved_zero_then_close => 'a saved flag spelled as the string 0' ] )
        {
            my $unacked = $facts->{ $case->[0] };
            ok( $alerted->($unacked) || $warned->($unacked)
                  || $carrying->( $unacked, 'typed-marker-612' ) == 1,
                "612 ack: $case->[1] is never marked saved, the failure is shown or the edit still leaves on close" )
              or diag( JSON::PP->new->encode($unacked) );
        }
        my $missing = $facts->{ack_missing_fields_then_play};
        ok( $carrying->( $missing, 'renamed-612' ) == 1 && $render_opened->($missing),
            '612 ack: saved 1 with no id and no play_url after a rename posts the renamed edit whole and opens its render, never a bare navigation to the stale destination' )
          or diag( JSON::PP->new->encode($missing) );
        my $numeric = $facts->{ack_numeric_play_url_then_play};
        ok( !@{ $numeric->{errors} } && $carrying->( $numeric, 'typed-marker-612' ) == 1
              && $render_opened->($numeric),
            '612 ack: a numeric play_url throws nothing and bricks nothing, Play still posts the edit whole and opens the render' )
          or diag( JSON::PP->new->encode($numeric) );

        for my $case ( [ no_edit_blur => 'focus and blur with no input at all' ],
            [ type_revert_blur => 'typing reverted byte for byte to what loaded, then blur' ] )
        {
            my $unedited = $facts->{ $case->[0] };
            is( @{ $unedited->{fetches} } + @{ $unedited->{submits} }
                  + @{ $unedited->{beacons} } + @{ $unedited->{alerts} }, 0,
                "612 unedited: $case->[1] posts nothing and alerts nothing, no 409 for a page nobody touched" )
              or diag( JSON::PP->new->encode($unedited) );
        }

        my $cumulative = $facts->{cumulative_keepalive_close};
        ok( $warned->($cumulative)
              || $carrying->(
                {   submits => $cumulative->{submits},
                    fetches => [ grep { $_->{keepalive} } @{ $cumulative->{fetches} } ],
                    beacons => [ grep { $_->{accepted} } @{ $cumulative->{beacons} } ],
                },
                'newer-612' ) == 1,
            '612 quota: a held 40KiB autosave and a newer 40KiB edit on close are warned, or the newer leaves on an accepted carrier that survives, never refused by the cumulative budget in silence' )
          or diag( JSON::PP->new->encode( { fetches => [ map { +{ bytes => $_->{bytes}, keepalive => $_->{keepalive}, accepted => $_->{accepted}, outcome => $_->{outcome} } } @{ $cumulative->{fetches} } ],
                beacons => [ map { +{ bytes => $_->{bytes}, accepted => $_->{accepted} } } @{ $cumulative->{beacons} } ], beforeunload => $cumulative->{beforeunload} } ) );


        # Play-scope hostile pins from the real-ack round. A revert
        # during a flight is answered for by nobody, so the flight
        # resurrects it; a bfcache restore forgets the held
        # carrier's quota share; implicit Enter posts a page nobody
        # edited; and a warned close the user cancels queues
        # nothing, so the newer edit strands when the flight settles.
        # Outcome only, and every answer these cells get is the real
        # app's through the bridge.
        my $carrier_after = sub {
            my ( $f, $posted_marker, $standing ) = @_;
            my @all = ( @{ $f->{fetches} }, @{ $f->{beacons} } );
            my ($posted) = grep { ( $_->{instruction} // '' ) =~ /\Q$posted_marker\E/ } @all;
            return 0 if !$posted;
            return grep {
                $_->{accepted} && ( $_->{n} // 0 ) > ( $posted->{n} // 0 )
                  && ( $_->{instruction} // '' ) =~ /\Q$standing\E/
                  && ( $_->{instruction} // '' ) !~ /\Q$posted_marker\E/
            } @all;
        };
        ok( $warned->( $facts->{revert_during_flight_loaded} )
              || $carrier_after->( $facts->{revert_during_flight_loaded}, 'typed-marker-612', 'TITLE: Pin612' ),
            '612 revert: an edit reverted to what loaded while its autosave stands in flight is warned on close, or the standing text leaves on an accepted carrier after the posted one, never resurrected in silence' )
          or diag( JSON::PP->new->encode( $facts->{revert_during_flight_loaded} ) );
        ok( $warned->( $facts->{revert_during_flight_saved} )
              || $carrier_after->( $facts->{revert_during_flight_saved}, 'second-marker-612', 'typed-marker-612' ),
            '612 revert: the same over a confirmed save, reverted to what the server acked, is warned or carried after the flight, never overwritten by it' )
          or diag( JSON::PP->new->encode( $facts->{revert_during_flight_saved} ) );

        my $quota_bf = $facts->{bfcache_forgets_quota};
        ok( $warned->($quota_bf)
              || $carrying->(
                {   submits => $quota_bf->{submits},
                    fetches => [ grep { $_->{keepalive} } @{ $quota_bf->{fetches} } ],
                    beacons => [ grep { $_->{accepted} } @{ $quota_bf->{beacons} } ],
                },
                'newer-612' ) == 1,
            '612 quota: a bfcache restore over a held 40KiB keepalive flight still counts its share, so a newer 40KiB edit on close is warned or leaves on an accepted carrier, never refused in silence' )
          or diag( JSON::PP->new->encode( { fetches => [ map { +{ bytes => $_->{bytes}, keepalive => $_->{keepalive}, accepted => $_->{accepted}, outcome => $_->{outcome} } } @{ $quota_bf->{fetches} } ],
                beacons => [ map { +{ bytes => $_->{bytes}, accepted => $_->{accepted} } } @{ $quota_bf->{beacons} } ], beforeunload => $quota_bf->{beforeunload} } ) );

        for my $case ( [ enter_unedited => 'a page nobody edited' ],
            [ enter_reverted => 'typing reverted byte for byte to what loaded' ] )
        {
            my $entered = $facts->{ $case->[0] };
            is( @{ $entered->{submits} } + @{ $entered->{fetches} }
                  + @{ $entered->{beacons} } + @{ $entered->{alerts} }, 0,
                "612 enter: implicit Enter over $case->[1] posts no edit form, fetch or beacon and alerts nothing" )
              or diag( JSON::PP->new->encode($entered) );
        }

        is( scalar $carrying->( $facts->{warned_close_cancelled}, 'newer-612' ), 1,
            '612 warned: a close the warning stops queues the newer edit, so when the held flight settles for real it leaves exactly once with no further input' )
          or diag( JSON::PP->new->encode( { fetches => [ map { +{ bytes => $_->{bytes}, accepted => $_->{accepted}, outcome => $_->{outcome}, answerStatus => $_->{answerStatus} } } @{ $facts->{warned_close_cancelled}{fetches} } ],
                beforeunload => $facts->{warned_close_cancelled}{beforeunload} } ) );

        ok( !( grep { @{ $facts->{$_}{errors} } } keys %$facts ),
            'no scenario throws in the page script' )
          or diag( JSON::PP->new->encode( { map { $_ => $facts->{$_}{errors} } keys %$facts } ) );
    }
}

# CodeRabbit Majors on PR 613, judged on the code and all three true.
#
# 1. Play must not render after a failed write: save_page opened
#    with O_TRUNC and checked neither print nor close, so a write
#    that failed part way returned the pathname as success, the
#    old bookmark was gone and Play rendered the in-memory page.
#    Pre-existing in the editor POST; the Play route inherits it,
#    and R2 (failure shown, no lost edit) covers it.
# 2. An instruction field alone does not make a Play save: a saved
#    URL bookmark forwards POST parameters to its destination, and
#    the branch sent any instruction body to the editor handler -
#    a plain field died in the parser and a valid document
#    overwrote the bookmark.
# 3. Nested ids collide with the source and action routes:
#    team/source Play posted to /app/team/source and answered 404
#    from the source matcher; team/action/run died in the action
#    matcher looking for page team. Neither edit was saved.
#
# The collision cells are mechanism-free: they serve the real edit
# page, run its real script in the vm above, capture whatever
# submission Play actually makes - destination, query and every
# form field, hidden or added - and replay that submission to the
# app. A dedicated endpoint, an editor discriminator, a reordered
# dispatch or the edit route all pass if the full id saves and
# renders; no spelling is pinned.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $request = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $decoded_attr = sub {
        my ($value) = @_;
        return '' if !defined $value;
        $value =~ s/&lt;/</g;
        $value =~ s/&gt;/>/g;
        $value =~ s/&quot;/"/g;
        $value =~ s/&#39;/'/g;
        $value =~ s/&amp;/&/g;
        return $value;
    };

    my @collisions;
    for my $case ( [ 'team/source', 'new-source-612' ], [ 'team/action/run', 'new-action-612' ] ) {
        my ( $id, $marker ) = @$case;
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'old-612' ) ) );
        my ( $edit, $edit_err ) = $request->( path => "/app/$id/edit" );
        is( $edit && $edit->[0], 200, "setup: the nested id $id serves its editor whole" )
          or diag $edit_err;
        push @collisions, { id => $id, marker => $marker, html => $edit ? $edit->[2] : '' };
    }

    SKIP: {
        skip 'node is not available on this machine', 8 if !command_in_path('node');

        for my $case (@collisions) {
            my ( $id, $marker, $edit_html ) = @{$case}{qw(id marker html)};
            my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
            $page_script //= '';
            $page_script =~ s/^ddSource\.value = .*;$//m;
            $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
            my ( $form_attrs, $form_html ) =
              $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            $form_attrs //= '';
            $form_html  //= '';
            my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
            my ($play_attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
            my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
            my @inputs;
            while ( $form_html =~ /<input([^>]*)>/g ) {
                my $attrs = $1;
                my %input = map { $_ => $decoded_attr->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
                push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
            }

            my $dir = tempdir( CLEANUP => 1 );
            my $write = sub {
                my ( $name, $content ) = @_;
                my $path = File::Spec->catfile( $dir, $name );
                open my $fh, '>', $path or die "write $path: $!";
                print {$fh} $content;
                close $fh or die "close $path: $!";
                return $path;
            };
            my $spec = {
                scenarios    => ['capture_play'],
                has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                play_url     => $decoded_attr->($play_url),
                form_action  => $decoded_attr->($form_action),
                inputs       => \@inputs,
                instruction  => $instruction_for->( $id, $marker ),
            };
            my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, $spec );
            my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            my $played = $facts ? $facts->{capture_play} : {};
            my @submissions = ( @{ $played->{submits} || [] }, @{ $played->{fetches} || [] } );
            is( scalar @submissions, 1, "612 route: Play on $id makes exactly one submission to replay" )
              or diag "node exit $exit: $err " . JSON::PP->new->encode( $played || {} );

            my $submission = $submissions[0] || {};
            # A fetch already reached the real app through the
            # bridge: its own answer is judged, never a second
            # POST replayed here counting as the one submission
            # (CodeRabbit, PR 613). Only a form submit, a
            # navigation the vm captured, is replayed.
            my $bridged = @{ $played->{fetches} || [] } && !@{ $played->{submits} || [] };
            my $destination = $submission->{action} // $submission->{url} // '';
            my ( $path, $query ) = split /\?/, $destination, 2;
            my $body = ( $submission->{body} // '' ) =~ /(?:^|&)instruction=/
              ? $submission->{body}
              : join '&',
              map { uri_escape($_) . '=' . uri_escape( $submission->{fields}{$_} // '' ) }
              sort keys %{ $submission->{fields} || {} };
            my ( $response, $response_err ) = $bridged
              ? ( [ $submission->{answerStatus} // 0, '', $submission->{answerBody} // '' ], '' )
              : @submissions
              ? $request->(
                path   => $path,
                ( defined $query ? ( query => $query ) : () ),
                method => 'POST',
                body   => $body,
              )
              : ( undef, 'no submission captured' );
            is( $response && $response->[0], 200,
                "612 route: Play on $id is answered by the save, not the source or action matcher" )
              or diag "destination $destination: $response_err";
            my $rendered_body = $response ? $response->[2] : '';
            if ( $bridged && @{ $played->{navigations} || [] } ) {
                my $nav = $played->{navigations}[-1];
                $nav =~ s{\Ahttps?://[^/]+}{};
                my ( $nav_path, $nav_query ) = split /\?/, $nav, 2;
                my ($nav_response) = $request->(
                    path => $nav_path,
                    ( defined $nav_query ? ( query => $nav_query ) : () ) );
                $rendered_body = $nav_response ? $nav_response->[2] : '';
            }
            like( $rendered_body, qr/\Q$marker\E/,
                "612 route: Play on $id opens the rendered page with the typed content" );
            like( eval { $store->read_saved_entry($id) } // '', qr/\Q$marker\E/,
                "612 route: the full nested id $id is the bookmark Play saved" );
        }
    }

    # Ordinary render POSTs keep the legacy path. Issue 657
    # supersedes the external half (Ryan, 20 Dec 2026): one
    # shared strip list on every face, instruction not leaked,
    # so an external redirect carries the ordinary pairs exact
    # and no instruction, where 612 pinned it forwarded. The
    # redirect itself and the untouched bookmark stand.
    my $forward_file = $store->page_file('forward612');
    make_path( dirname($forward_file) );
    my $forward_target = 'https://example.test/bookmark?from=saved';
    my $stand_forward = sub {
        open my $fh, '>', $forward_file or die "write $forward_file: $!";
        print {$fh} $forward_target;
        close $fh or die "close $forward_file: $!";
    };
    $stand_forward->();
    my ( $plain, $plain_err ) =
      $request->( path => '/app/forward612', method => 'POST', body => 'instruction=Keep+upright&keep612=1&token=t612&mode=render&dd_ordering=o612' );
    is( $plain && $plain->[0], 302, '612 ordinary POST: a forwarded instruction field still redirects' )
      or diag $plain_err;
    is( $plain ? ( $plain->[3]{Location} // '' ) : '',
        'https://example.test/bookmark?from=saved&keep612=1',
        '612 ordinary POST: 657 - the external Location is the target and ordinary pair exact, no instruction, token, mode or dd_ordering leaving the machine' );
    is( $store->read_saved_entry('forward612'), $forward_target,
        '612 ordinary POST: the URL bookmark stands untouched' );

    $stand_forward->();
    my ( $document, $document_err ) = $request->(
        path   => '/app/forward612',
        method => 'POST',
        body   => 'instruction=' . uri_escape( $instruction_for->( 'forward612', 'hijack-612' ) ),
    );
    ok( $document && $document->[0] == 302
          && ( $document->[3]{Location} // '' ) !~ /[?&]instruction(?:=|&|\z)/,
        '612 ordinary POST: even a valid bookmark document in a forwarded field redirects, and 657 leaks no instruction externally' )
      or diag $document_err;
    is( $store->read_saved_entry('forward612'), $forward_target,
        '612 ordinary POST: a forwarded document never overwrites the bookmark' );

    # Failed write, staged for real: a child under a one-block file
    # size limit saves a page far past the limit. SIGXFSZ is ignored
    # so the write itself fails, as a full disk would fail it. The
    # save must die where the editor handler can show it - a falsy
    # return would still read as success there - and the previous
    # bookmark must stand byte for byte.
    $store->save_page(
        Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'write612', 'old-612' ) ) );
    my $before = $store->read_saved_entry('write612');
    like( $before, qr/old-612/, 'setup: the bookmark a failed Play write must preserve stands saved' );

    SKIP: {
        skip 'the file size limit staging is POSIX only', 2 if $^O eq 'MSWin32';

        my $child_source = <<'CHILD';
use strict;
use warnings;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
my ( $home, $mode ) = @ARGV;
$ENV{HOME} = $home;
$SIG{XFSZ} = 'IGNORE';
if ( $mode eq 'probe' ) {
    my $probe = "$home/probe612";
    open my $fh, '>', $probe or die "probe open: $!";
    print {$fh} 'x' x 8000;
    close $fh;
    print 'PROBE ', -s $probe, "\n";
    exit 0;
}
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $sep = ':' . ( '-' x 80 ) . ':';
my $marker = 'new-612 ' . ( 'x' x 8000 );
my $page = Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Pin612\n$sep\nBOOKMARK: write612\n$sep\nHTML: <p>$marker</p>\n" );
my $saved = eval { $store->save_page($page) };
print $@ ? "DIED $@" : 'RETURNED ' . ( defined $saved ? $saved : 'undef' ) . "\n";
CHILD
        my $dir = tempdir( CLEANUP => 1 );
        my $child_path = File::Spec->catfile( $dir, 'write612.pl' );
        open my $cfh, '>', $child_path or die "write $child_path: $!";
        print {$cfh} $child_source;
        close $cfh or die "close $child_path: $!";
        my $limited_child = sub {
            my ($mode) = @_;
            my ( $out, $err ) = capture {
                system( 'sh', '-c', 'ulimit -f 1; exec "$@"', 'sh', $^X,
                    "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
                    $child_path, $home, $mode );
            };
            return $out . $err;
        };
        my ($probe_size) = $limited_child->('probe') =~ /PROBE (\d+)/;
        skip 'this machine does not enforce the file size limit', 2
          if !defined $probe_size || $probe_size >= 8000;

        my $outcome = $limited_child->('save');
        like( $outcome, qr/^DIED \S/m,
            '612 failed write: a save that cannot be written dies, never reports success to render from' )
          or diag $outcome;
        is( eval { $store->read_saved_entry('write612') }, $before,
            '612 failed write: the previous bookmark stands intact, byte for byte' );
    }
}


# CodeRabbit staging Minors on PR 613, both true on the code.
# The staging name is the bookmark id plus pid, time, sequence and
# .pending (PageStore.pm:98), so a valid 240-character id that
# saved directly before now dies on a 255-byte component limit,
# in save_page and in legacy migration through the same writer.
# The staging file also sits in the scanned dashboards tree with
# no exclusion, so discovery during the write, or after a writer
# terminated before the rename, returns it as a saved page.
#
# Neither pin names a staging spelling. The long id must simply
# save where a direct file stands. Discovery is judged in a child
# whose rename hook lists the saved pages at the one moment the
# staging file stands whole beside its target, and in a child
# terminated at that same moment: no new id may appear either
# way, whatever namespace or directory the fix chooses.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };

    my $long_id   = 'a' x 240;
    my $long_file = $store->page_file($long_id);
    make_path( dirname($long_file) );
    my $direct = eval {
        open my $fh, '>', $long_file or die "direct $long_file: $!";
        print {$fh} $instruction_for->( $long_id, 'old-612' ) or die $!;
        close $fh or die $!;
        1;
    };
    SKIP: {
        skip 'this filesystem cannot stand a 240-character bookmark at all', 4 if !$direct;
        ok( -f $long_file,
            'setup: a 240-character bookmark id stands saved directly on this filesystem' );
        my $saved = eval {
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $long_id, 'long-new-612' ) ) );
            1;
        };
        ok( $saved, '612 staging: updating that bookmark never dies on the staging basename' )
          or diag $@;
        like( eval { $store->read_saved_entry($long_id) } // '', qr/long-new-612/,
            '612 staging: the long bookmark carries the new content whole' );

        my $legacy_id = 'b' x 240;
        my $legacy    = File::Spec->catfile( dirname($long_file), 'legacy612.json' );
        open my $lfh, '>', $legacy or die "write $legacy: $!";
        print {$lfh} JSON::PP->new->encode( { id => $legacy_id, title => 'Legacy612' } );
        close $lfh or die "close $legacy: $!";
        my $migrated = eval { $store->migrate_legacy_json_pages } || [];
        ok( ( grep { $_->{id} eq $legacy_id } @$migrated ) && -f $store->page_file($legacy_id),
            '612 staging: legacy migration of a 240-character id lands through the same writer' )
          or diag $@;
    }

    my $child_source = <<'CHILD';
use strict;
use warnings;
our $HOOK;
BEGIN {
    *CORE::GLOBAL::rename = sub {
        my ( $from, $to ) = @_;
        $main::HOOK->( $from, $to ) if $main::HOOK;
        return CORE::rename( $from, $to );
    };
}
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use POSIX ();
my ( $home, $mode, $report ) = @ARGV;
$ENV{HOME} = $home;
delete $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $sep = ':' . ( '-' x 80 ) . ':';
$HOOK = sub {
    if ( $mode eq 'orphan' ) { POSIX::_exit(0) }
    my @ids = $store->list_saved_pages;
    open my $fh, '>', $report or die "report $report: $!";
    print {$fh} join( "\n", @ids );
    close $fh or die "close $report: $!";
};
$store->save_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin612\n$sep\nBOOKMARK: stage612\n$sep\nHTML: <p>stage-612</p>\n" ) );
print "SAVED\n";
CHILD
    my $dir = tempdir( CLEANUP => 1 );
    my $child_path = File::Spec->catfile( $dir, 'stage612.pl' );
    open my $cfh, '>', $child_path or die "write $child_path: $!";
    print {$cfh} $child_source;
    close $cfh or die "close $child_path: $!";
    my $run_child = sub {
        my ( $child_home, $mode, $report ) = @_;
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
                $child_path, $child_home, $mode, $report );
        };
        return ( $out . $err, $exit );
    };
    my $store_for = sub {
        my ($child_home) = @_;
        return Developer::Dashboard::PageStore->new(
            paths => Developer::Dashboard::PathRegistry->new( home => $child_home ) );
    };

    my $during_home   = tempdir( CLEANUP => 1 );
    my $during_report = File::Spec->catfile( $dir, 'during612' );
    my ( $during_out, $during_exit ) = $run_child->( $during_home, 'discover', $during_report );
    is( $during_exit, 0, 'setup: the discovery child saved its page whole' ) or diag $during_out;
    my $during_ids = '';
    if ( open my $rfh, '<', $during_report ) { local $/; $during_ids = <$rfh> // ''; close $rfh }
    is( $during_ids, '',
        '612 staging: discovery at the rename moment returns no staging page, concurrent enumeration stays clean' );
    is_deeply( [ $store_for->($during_home)->list_saved_pages ], ['stage612'],
        '612 staging: after the write the one saved page is the bookmark itself' );

    my $orphan_home = tempdir( CLEANUP => 1 );
    my ( $orphan_out, $orphan_exit ) =
      $run_child->( $orphan_home, 'orphan', File::Spec->catfile( $dir, 'unused612' ) );
    my $orphan_store = $store_for->($orphan_home);
    ok( $orphan_exit == 0 && !-e $orphan_store->page_file('stage612'),
        'setup: the writer terminated before the rename, the target never landed' )
      or diag $orphan_out;
    is_deeply( [ $orphan_store->list_saved_pages ], [],
        '612 staging: a staging file a terminated writer left never surfaces as a saved page' );
}

# CodeRabbit Minor, true: discovery excludes the staging spelling
# outright, so a real bookmark whose accepted id matches it saves
# and loads directly yet vanishes from the listing. Outcome only:
# the valid page lists, and the staging cells above still demand no
# staging page ever appears, whatever namespace the fix chooses.
{
    my $sep  = ':' . ( '-' x 80 ) . ':';
    my $home2 = tempdir( CLEANUP => 1 );
    my $store2 = Developer::Dashboard::PageStore->new(
        paths => Developer::Dashboard::PathRegistry->new( home => $home2 ) );
    for my $id ( '.dd-pending-1-2-3', 'team/.dd-pending-4-5-6',
        '.dd-page-staging-dashboards', '.dd-page-staging-other/inner612',
        'team/.dd-page-staging-dashboards' )
    {
        $store2->save_page(
            Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>valid-612</p>\n" ) );
    }
    like( eval { $store2->read_saved_entry('.dd-pending-1-2-3') } // '', qr/valid-612/,
        'setup: a bookmark matching the staging spelling saves and loads directly' );
    is_deeply( [ sort $store2->list_saved_pages ],
        [   '.dd-page-staging-dashboards', '.dd-page-staging-other/inner612',
            '.dd-pending-1-2-3', 'team/.dd-page-staging-dashboards', 'team/.dd-pending-4-5-6',
        ],
        '612 staging: valid saved-page ids, staging spellings included, are never hidden from discovery' );
}

# Hostile read, first fault: the pagehide beacon was lost on the
# wire. The handler sent navigator.sendBeacon(action, new
# FormData(form)), and FormData leaves a browser as
# multipart/form-data, while the server parses urlencoded only -
# _parse_query splits on & and =, and no multipart reader stands
# anywhere in lib - so an edit pending in the deferral window on
# navigation or close was posted in a spelling nothing could read
# and lost. Two more closings lost the same edit with no beacon
# at all, because the handler answered only for the blur timer:
# an abandoned press, whose edit stands on the deferred flag and
# the release timer, and a blur undone by focus back into the
# form inside the window, whose focusin cancelled the one timer
# the edit stood on, closed while still focused. Master saved
# that last edit at the blur itself, so the deferral brought the
# loss in; a dirty edit answered for on the way out covers all
# three, and no narrower timer list covers the third.
#
# Outcome only, as the route cells above: serve the real editor,
# run its real script, close the page in browser order, capture
# whatever save leaves with its true wire bytes and content type
# (the vm encodes FormData multipart, URLSearchParams
# urlencoded, a Blob under its own type), replay that exact post
# to the real app, and judge the bookmark on disk. Urlencoded
# from the page, a server that learns multipart, a keepalive
# fetch or a save already made before the close all pass. One
# caveat the replay cannot judge: it hands the app the content
# type a browser sent, and DancerApp forwards no content type
# today, so a multipart fix must carry it through there too.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $request = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ) ];
        };
        return ( $response, $@ );
    };
    my $decoded_attr = sub {
        my ($value) = @_;
        return '' if !defined $value;
        $value =~ s/&lt;/</g;
        $value =~ s/&gt;/>/g;
        $value =~ s/&quot;/"/g;
        $value =~ s/&#39;/'/g;
        $value =~ s/&amp;/&/g;
        return $value;
    };

    SKIP: {
        skip 'node is not available on this machine', 9 if !command_in_path('node');

        for my $case (
            [ 'capture_close_after_blur', 'close612', 'beacon-612',
                'closing inside the blur deferral window' ],
            [ 'capture_close_after_abandoned_press', 'abandon612', 'abandoned-612',
                'closing over an abandoned press, its release timer still standing' ],
            [ 'capture_close_after_refocus', 'refocus612', 'refocus-612',
                'closing while focused after focus came back inside the window' ],
          )
        {
            my ( $scenario, $id, $marker, $label ) = @$case;
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'old-612' ) ) );
            my ( $edit, $edit_err ) = $request->( path => "/app/$id/edit" );
            is( $edit && $edit->[0], 200, "setup: $id serves its editor whole for the closing cell" )
              or diag $edit_err;
            my $edit_html = $edit ? $edit->[2] : '';
            my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
            $page_script //= '';
            $page_script =~ s/^ddSource\.value = .*;$//m;
            $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
            my ( $form_attrs, $form_html ) =
              $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            $form_attrs //= '';
            $form_html  //= '';
            my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
            my ($play_attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
            my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
            my @inputs;
            while ( $form_html =~ /<input([^>]*)>/g ) {
                my $attrs = $1;
                my %input = map { $_ => $decoded_attr->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
                push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
            }

            my $dir = tempdir( CLEANUP => 1 );
            my $write = sub {
                my ( $name, $content ) = @_;
                my $path = File::Spec->catfile( $dir, $name );
                open my $fh, '>', $path or die "write $path: $!";
                print {$fh} $content;
                close $fh or die "close $path: $!";
                return $path;
            };
            my $spec = {
                scenarios    => [$scenario],
                has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                play_url     => $decoded_attr->($play_url),
                form_action  => $decoded_attr->($form_action),
                inputs       => \@inputs,
                instruction  => $instruction_for->( $id, $marker ),
            };
            my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, $spec );
            my $facts  = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            my $closed = $facts ? $facts->{$scenario} : {};

            # Every save the page made, in its true wire shape: a
            # form submit urlencoded as a browser posts it, a
            # fetch or beacon in the exact bytes and content type
            # the vm encoded for it.
            my @posts = (
                ( map {
                        my $submit = $_;
                        +{  destination => $submit->{action},
                            method      => 'POST',
                            contentType => 'application/x-www-form-urlencoded',
                            body        => join '&',
                            map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                              sort keys %{ $submit->{fields} || {} },
                        }
                    } @{ $closed->{submits} || [] } ),
                ( map { +{ destination => $_->{url}, method => $_->{method} || 'POST',
                            contentType => $_->{contentType} // '', body => $_->{body} // '', bridged => $_->{answerStatus} } }
                      @{ $closed->{fetches} || [] }, @{ $closed->{beacons} || [] } ),
            );
            is( scalar @posts, 1, "612 close: $label sends exactly one save of the typed edit" )
              or diag "node exit $exit: $err " . JSON::PP->new->encode( $closed || {} );

            my @answers;
            for my $post (@posts) {
                # A fetch or beacon already reached the real app
                # through the bridge in its exact wire bytes; only
                # a form-submit navigation is replayed here.
                if ( defined $post->{bridged} ) { push @answers, $post->{bridged}; next }
                my $destination = $post->{destination} // '';
                $destination =~ s{\Ahttps?://[^/]+}{};
                my ( $path, $query ) = split /\?/, $destination, 2;
                my ( $response, $response_err ) = $request->(
                    path    => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method  => $post->{method},
                    body    => $post->{body},
                    headers => {
                        host           => '127.0.0.1',
                        'content-type' => $post->{contentType},
                        'Content-Type' => $post->{contentType},
                    },
                );
                push @answers, $response ? $response->[0] : "died: $response_err";
            }
            like( eval { $store->read_saved_entry($id) } // '', qr/\Q$marker\E/,
                "612 close: $label leaves the typed edit saved on disk, delivered in the exact wire encoding the page sent" )
              or diag 'posted '
              . join( ', ', map { "$_->{method} $_->{destination} as $_->{contentType}" } @posts )
              . '; answered ' . join( ', ', @answers );
        }
    }
}

# Hostile read on the staging home beside the root. The staging
# directory is spelled from dirname and basename of the root as
# given, so three ordinary layouts break it: a root spelled with
# a trailing /. puts the staging inside the scanned tree itself
# (basename is the dot), a root whose own basename stands near
# the component limit pushes the prefixed staging name past it
# and every save dies, and a regular file already standing where
# the staging directory wants to be kills every save the same
# way. Outcome only: discovery at the rename moment stays clean
# and the save lands, whatever home the fix chooses; a fix that
# moves the staging elsewhere passes the occupied cell by never
# meeting the file.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $store_at = sub {
        my ($root) = @_;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        return Developer::Dashboard::PageStore->new(
            paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
    };
    my $save_at = sub {
        my ( $root, $id, $marker ) = @_;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my $store = $store_at->($root);
        my $saved = eval {
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, $marker ) ) );
            1;
        };
        return ( $saved, $@, $store );
    };

    SKIP: {
        skip 'the trailing dot root spelling is POSIX only', 3 if $^O eq 'MSWin32';
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'dashboards' );
        make_path($root);
        my $dotted = "$root/.";
        my $child_source = <<'CHILD';
use strict;
use warnings;
our $HOOK;
BEGIN {
    *CORE::GLOBAL::rename = sub {
        my ( $from, $to ) = @_;
        $main::HOOK->( $from, $to ) if $main::HOOK;
        return CORE::rename( $from, $to );
    };
}
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use File::Temp qw(tempdir);
my ( $root, $report ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $store = Developer::Dashboard::PageStore->new(
    paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
my $sep = ':' . ( '-' x 80 ) . ':';
$HOOK = sub {
    my @ids = $store->list_saved_pages;
    open my $fh, '>', $report or die "report $report: $!";
    print {$fh} join( "\n", @ids );
    close $fh or die "close $report: $!";
};
$store->save_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin612\n$sep\nBOOKMARK: dot612\n$sep\nHTML: <p>dot-612</p>\n" ) );
print "SAVED\n";
CHILD
        my $dir        = tempdir( CLEANUP => 1 );
        my $child_path = File::Spec->catfile( $dir, 'dot612.pl' );
        open my $cfh, '>', $child_path or die "write $child_path: $!";
        print {$cfh} $child_source;
        close $cfh or die "close $child_path: $!";
        my $report = File::Spec->catfile( $dir, 'during-dot612' );
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
                $child_path, $dotted, $report );
        };
        is( $exit, 0, 'setup: the trailing dot root child saved its page whole' )
          or diag $out . $err;
        my $during = '';
        if ( open my $rfh, '<', $report ) { local $/; $during = <$rfh> // ''; close $rfh }
        is( $during, '',
            '612 staging: a root spelled with a trailing dot keeps the staging out of discovery at the rename moment' );
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $dotted;
        is_deeply( [ $store_at->($dotted)->list_saved_pages ], ['dot612'],
            '612 staging: after that write the one saved page is the bookmark itself' );
    }

    {
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'r' x 240 );
        my $made = eval { make_path($root); -d $root };
        SKIP: {
            skip 'this filesystem refuses a 240-character root at all', 2 if !$made;
            my ( $saved, $error, $store ) = $save_at->( $root, 'longroot612', 'longroot-612' );
            ok( $saved, '612 staging: a save under a 240-character root basename lands, the staging name adds no overflow' )
              or diag $error;
            local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
            like( eval { $store->read_saved_entry('longroot612') } // '', qr/longroot-612/,
                '612 staging: that bookmark carries its content whole' );
        }
    }

    {
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'dashboards' );
        make_path($root);
        my $occupied = File::Spec->catfile( $base, '.dd-page-staging-dashboards' );
        open my $ofh, '>', $occupied or die "write $occupied: $!";
        print {$ofh} 'keep-612';
        close $ofh or die "close $occupied: $!";
        my ( $saved, $error, $store ) = $save_at->( $root, 'occupied612', 'occupied-612' );
        ok( $saved, '612 staging: a regular file standing at the staging name kills no save' )
          or diag $error;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        like( eval { $store->read_saved_entry('occupied612') } // '', qr/occupied-612/,
            '612 staging: that bookmark lands whole beside the occupied name' );
        my $kept = '';
        if ( open my $kfh, '<', $occupied ) { local $/; $kept = <$kfh> // ''; close $kfh }
        is( $kept, 'keep-612', '612 staging: the file that stood there is never destroyed for the save' );
    }
}

# Hostile read, the main path the direct-Play cells above never
# drove. Direct Play posts with its marker and the save is judged
# before the matchers, but the ordinary path is blur first: the
# autosave is answered, Play then only navigates, and the GET it
# lands on for team/source meets the source matcher and for
# team/edit the editor matcher, never the render. The skill page
# is the same shape one step worse: its edit POST answers 200 and
# stores nothing, the fetch marks the edit saved, and Play opens
# the stale page in silence.
#
# Outcome only, replayed whole: serve the real editor, run its
# real script, blur so the autosave fires, press Play, replay
# every post the page made to the real app in its wire encoding,
# then follow the actual destination - a navigation as a GET, a
# form submit as its POST - and judge what stands there. A render
# marker, a query, a reordered dispatch or a Play that posts
# again all pass if the rendered typed page opens; no spelling is
# pinned. The skill cell is bridged in two passes so no honest fix
# is redded by the stub: the first pass captures the autosave and
# replays it for the real app's own answer, the second hands that
# answer to the page byte for byte, so a server that refuses or
# stores the skill edit and a page that never autosaves one are
# judged on what they actually do.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $request = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $decoded_attr = sub {
        my ($value) = @_;
        return '' if !defined $value;
        $value =~ s/&lt;/</g;
        $value =~ s/&gt;/>/g;
        $value =~ s/&quot;/"/g;
        $value =~ s/&#39;/'/g;
        $value =~ s/&amp;/&/g;
        return $value;
    };
    my $capture = sub {
        my ( $edit_html, $scenario, $instruction, $extra ) = @_;
        my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
        $page_script //= '';
        $page_script =~ s/^ddSource\.value = .*;$//m;
        $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
        my ( $form_attrs, $form_html ) =
          $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
        $form_attrs //= '';
        $form_html  //= '';
        my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
        my ($play_attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
        my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
        my @inputs;
        while ( $form_html =~ /<input([^>]*)>/g ) {
            my $attrs = $1;
            my %input = map { $_ => $decoded_attr->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
            push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
        }
        my $dir = tempdir( CLEANUP => 1 );
        my $write = sub {
            my ( $name, $content ) = @_;
            my $path = File::Spec->catfile( $dir, $name );
            open my $fh, '>', $path or die "write $path: $!";
            print {$fh} $content;
            close $fh or die "close $path: $!";
            return $path;
        };
        my $spec = {
            scenarios    => [$scenario],
            has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
            play_url     => $decoded_attr->($play_url),
            form_action  => $decoded_attr->($form_action),
            inputs       => \@inputs,
            instruction  => $instruction,
            %{ $extra || {} },
        };
        my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, $spec );
        my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
        return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
    };
    my $post_of = sub {
        my ($record) = @_;
        return {
            destination => $record->{url} // $record->{action} // '',
            method      => $record->{method} || 'POST',
            contentType => $record->{contentType} // 'application/x-www-form-urlencoded',
            body        => defined $record->{body} && $record->{body} ne '' ? $record->{body}
            : join '&',
            map { uri_escape($_) . '=' . uri_escape( $record->{fields}{$_} // '' ) }
              sort keys %{ $record->{fields} || {} },
        };
    };
    my $follow = sub {
        my ($post) = @_;
        my $destination = $post->{destination} // '';
        $destination =~ s{\Ahttps?://[^/]+}{};
        my ( $path, $query ) = split /\?/, $destination, 2;
        return $request->(
            path => $path,
            ( defined $query ? ( query => $query ) : () ),
            ( $post->{method} ? ( method => $post->{method} ) : () ),
            ( defined $post->{body} ? ( body => $post->{body} ) : () ),
            headers => {
                host           => '127.0.0.1',
                'content-type' => $post->{contentType} // '',
                'Content-Type' => $post->{contentType} // '',
            },
        );
    };
    # The rendered page, never its neighbours: HTML carrying the
    # marker with no editor form standing in it. The source route
    # answers plain text and the editor carries the form, so
    # neither can pass for the render however the marker spells.
    my $rendered = sub {
        my ( $response, $marker ) = @_;
        return $response && $response->[0] == 200
          && ( $response->[1] // '' ) =~ m{text/html}
          && $response->[2] =~ /\Q$marker\E/
          && $response->[2] !~ /id="instruction-form"/;
    };
    my $destination_of = sub {
        my ($played) = @_;
        return $post_of->( $played->{submits}[-1] ) if @{ $played->{submits} || [] };
        return { destination => $played->{navigations}[-1] } if @{ $played->{navigations} || [] };
        return undef;
    };

    SKIP: {
        skip 'node is not available on this machine', 22 if !command_in_path('node');

        for my $case ( [ 'team/source', 'main-source-612' ], [ 'team/edit', 'main-edit-612' ] ) {
            my ( $id, $marker ) = @$case;
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'old-612' ) ) );
            my ( $edit, $edit_err ) = $request->( path => "/app/$id/edit" );
            is( $edit && $edit->[0], 200, "setup: $id serves its editor for the autosave main path" )
              or diag $edit_err;
            my ( $played, $node_err ) = $capture->(
                $edit ? $edit->[2] : '', 'capture_autosave_then_play', $instruction_for->( $id, $marker ) );
            # Fetches and beacons were bridged to the real app live; only the navigation is followed here.
            my $destination = $destination_of->($played);
            my ( $response, $response_err ) =
              $destination ? $follow->($destination) : ( undef, 'Play went nowhere' );
            ok( $rendered->( $response, $marker ),
                "612 main path: blur autosave then Play on $id opens the rendered typed page, never the source or editor matcher" )
              or diag "$node_err; destination "
              . ( $destination ? $destination->{destination} : 'none' )
              . ' answered '
              . ( $response ? "$response->[0] $response->[1]" : "died: $response_err" );
            like( eval { $store->read_saved_entry($id) } // '', qr/\Q$marker\E/,
                "612 main path: the full nested id $id stands saved with the typed content" );
        }

        # The skill page, staged as an installed skill shipping its
        # own dashboards folder, the fixture shape t/1014 stands on.
        my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skill612', 'dashboards' );
        make_path($skill_dir);
        my $skill_file = File::Spec->catfile( $skill_dir, 'page612' );
        open my $sfh, '>', $skill_file or die "write $skill_file: $!";
        print {$sfh} $instruction_for->( 'skill612/page612', 'skill-old-612' );
        close $sfh or die "close $skill_file: $!";
        my ( $edit, $edit_err ) = $request->( path => '/app/skill612/page612/edit' );
        is( $edit && $edit->[0], 200, 'setup: the skill page serves its editor whole' ) or diag $edit_err;
        my $edit_html   = $edit ? $edit->[2] : '';
        my $instruction = $instruction_for->( 'skill612/page612', 'skill-new-612' );

        # The skill autosave is bridged live, so the 409 the page
        # answers for is the real app's own, never a staged one.
        my ( $first, $first_err ) = $capture->( $edit_html, 'capture_autosave', $instruction );
        my ( $played, $node_err ) = $capture->( $edit_html, 'capture_autosave_then_play', $instruction );
        # Fetches and beacons were bridged to the real app live; only the navigation is followed here.
        my $destination = $destination_of->($played);
        my ( $response, $response_err ) =
          $destination ? $follow->($destination) : ( undef, 'Play went nowhere' );
        my $shown = @{ $played->{alerts} || [] }
          || grep { /fail|error|could not|read.only|not saved/i } @{ $played->{texts} || [] };
        ok( $rendered->( $response, 'skill-new-612' )
              || ( $shown && !$rendered->( $response, 'skill-old-612' ) ),
            '612 skill: blur autosave then Play on a skill page opens the typed page, or shows the failure, never the stale page in silence' )
          or diag "$first_err; $node_err; destination "
          . ( $destination ? $destination->{destination} : 'none' )
          . ' answered '
          . ( $response ? "$response->[0] $response->[1]" : "died: $response_err" )
          . '; alerts ' . scalar @{ $played->{alerts} || [] };
        ok( !( grep { @{ $_->{errors} || [] } } $first, $played ),
            '612 skill: no skill capture throws in the page script' );
        # Hostile read on the acknowledged autosave, server half.
        # The acknowledgement was editor-shaped, so any 200 editor
        # marked an edit saved whether anything was stored or not:
        # an autosave post whose instruction never arrived fell
        # through to the editor GET and answered 200 whole, and a
        # transient page with no BOOKMARK answered the same editor
        # with nothing on disk, so the close that followed sent
        # nothing and dropped the edit. Both cells are bridged like
        # the skill one above - the real app's own answer to the
        # real captured post, handed to a fresh page byte for byte,
        # then the page closes - so no acknowledgement spelling is
        # pinned: a server that refuses, a page that validates what
        # was stored, or a transient edit genuinely persisted all
        # pass, and only marked-saved-in-silence reds. Beside them:
        # the autosave ran the whole runtime, so blurring out of a
        # page executed its CODE side effects; the render marker
        # Play adds was forwarded whole by URL bookmarks, into an
        # internal editor route it turned into a missing page and
        # out to an external destination; and an explicit Save on
        # a skill page answered 200 showing the new text with
        # nothing stored, a lie the autosave refusal never covered.
        my $not_marked_saved = sub {
            my ($f) = @_;
            return @{ $f->{alerts} || [] }
              || ( grep { /fail|error|could not|read.only|not saved/i } @{ $f->{texts} || [] } )
              || ( grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' } @{ $f->{beforeunload} || [] } )
              || @{ $f->{beacons} || [] }
              || @{ $f->{fetches} || [] } > 1
              || @{ $f->{submits} || [] };
        };

        {
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'ack612', 'old-612' ) ) );
            my ($ack_edit) = $request->( path => '/app/ack612/edit' );
            my $ack_html = $ack_edit ? $ack_edit->[2] : '';
            my $ack_instruction = $instruction_for->( 'ack612', 'ack-new-612' );
            # Fault injection at the bridge, the one mutation it
            # allows: the instruction field is lost on the way, every
            # other field the page sent standing, and the real app
            # answers that damaged request itself.
            my ( $closed, $closed_err ) = $capture->(
                $ack_html, 'capture_autosave_then_close', $ack_instruction,
                { bridge_drop_instruction => 1 } );
            my ($post) = @{ $closed->{fetches} || [] };
            my $real = $post && $post->{answerStatus} ? { status => $post->{answerStatus} } : undef;
            ok( $post && $not_marked_saved->($closed),
                '612 answer: an autosave answered without its instruction ever arriving is never marked saved, the failure is shown or the edit still leaves on close' )
              or diag "$closed_err; answered "
              . ( $real ? $real->{status} : 'no autosave post captured' )
              . '; disk ' . ( ( eval { $store->read_saved_entry('ack612') } // '' ) =~ /ack-new-612/ ? 'new' : 'old' );
        }

        {
            local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
            my ($root_edit) = $request->( path => '/' );
            my $root_html = $root_edit ? $root_edit->[2] : '';
            my $transient = "TITLE: Pin612\n$sep\nHTML: <p>transient-612</p>\n";
            my ( $closed, $closed_err ) = $capture->( $root_html, 'capture_autosave_then_close', $transient );
            my ($post) = @{ $closed->{fetches} || [] };
            my $real = $post && $post->{answerStatus} ? { status => $post->{answerStatus} } : undef;
            my $persisted = grep {
                ( eval { $store->read_saved_entry($_) } // '' ) =~ /transient-612/
            } $store->list_saved_pages;
            ok( $persisted || $not_marked_saved->($closed)
                  || ( !$post && ( @{ $closed->{fetches} || [] } || @{ $closed->{beacons} || [] } ) ),
                '612 answer: a transient edit with no BOOKMARK is stored, refused in words, or still leaves on close, never marked saved and dropped' )
              or diag "$closed_err; answered " . ( $real ? $real->{status} : 'no autosave post' );
        }

        {
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'code612', 'old-612' ) ) );
            my ($code_edit) = $request->( path => '/app/code612/edit' );
            my $side_dir = tempdir( CLEANUP => 1 );
            my $side     = File::Spec->catfile( $side_dir, 'ran612' );
            my $spelled  = $side;
            $spelled =~ s{\\}{/}g;
            $spelled =~ s/'/\\'/g;
            my $coded = $instruction_for->( 'code612', 'code-new-612' )
              . "$sep\nCODE1: open my \$fh, '>', '$spelled'; print \$fh 'ran'; close \$fh;\n";
            my ($blurred) = $capture->( $code_edit ? $code_edit->[2] : '', 'capture_autosave', $coded );
            # Fetches and beacons were bridged to the real app live; only the navigation is followed here.
            like( eval { $store->read_saved_entry('code612') } // '', qr/code-new-612/,
                '612 code: the blur autosave of a page carrying CODE saves the typed content whole' );
            ok( !-e $side,
                '612 code: and runs none of it, a blur is a save and never an execution of the page side effects' );
        }

        {
            # The internal query is whatever Play itself added: the
            # editor destination carried no query, so every pair on
            # the navigation it made is the page's own marker, no
            # spelling named here. The marker is the unconditional
            # contract now - every Play destination carries it - so
            # an empty one reds every cell in the group, never the
            # ok(1) disjunction that stood here: empty also means
            # Play navigated nowhere at all, the regression the
            # disjunction masked whole.
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'crew612', 'crew-612' ) ) );
            my ($crew_edit) = $request->( path => '/app/crew612/edit' );
            my ($played) = $capture->(
                $crew_edit ? $crew_edit->[2] : '', 'capture_autosave_then_play',
                $instruction_for->( 'crew612', 'crew-612' ) );
            my $navigation = @{ $played->{navigations} || [] } ? $played->{navigations}[-1] : '';
            my ( undef, $marker_query ) = split /\?/, $navigation, 2;
            $marker_query //= '';
            my $stand = sub {
                my ( $id, $target ) = @_;
                my $file = $store->page_file($id);
                make_path( dirname($file) );
                open my $fh, '>', $file or die "write $file: $!";
                print {$fh} $target;
                close $fh or die "close $file: $!";
            };
            $stand->( 'jump612', '/app/crew612/edit' );
            $stand->( 'out612',  'https://example.test/bookmark?from=saved' );
            {
                my $query = "$marker_query&keep612=1";
                my ( $internal, $internal_err ) = $request->( path => '/app/jump612', query => $query );
                ok( $marker_query ne '' && !@{ $played->{errors} || [] }
                      && $internal && $internal->[0] == 200 && $internal->[2] =~ /crew-612/,
                    '612 marker: an internal bookmark to an editor route still opens that editor under the render marker, never re-dispatched as a missing render' )
                  or diag "query $query answered "
                  . ( $internal ? $internal->[0] : "died: $internal_err" );
                my ( $external, $external_err ) = $request->( path => '/app/out612', query => $query );
                my $location = $external ? ( $external->[3]{Location} // '' ) : '';
                my @keys = map { ( split /=/, $_, 2 )[0] } split /&/, $marker_query;
                ok( $marker_query ne '' && $external && $external->[0] == 302 && $location =~ /[?&]keep612=1(?:&|\z)/
                      && !( grep { $location =~ /[?&]\Q$_\E(?:=|&|\z)/ } @keys ),
                    '612 marker: an external redirect forwards the ordinary parameters and leaks no internal render marker' )
                  or diag "location $location $external_err";
                # The same marker with one letter of each name
                # percent-encoded: the raw query was filtered by
                # spelling, so the encoded name walked straight
                # through to the external destination, where it
                # decodes to the marker whole. Judged decoded:
                # no pair the Location carries may decode to a
                # marker name, and the ordinary pair stands.
                my $encoded = join '&', map {
                    my ( $name, $value ) = split /=/, $_, 2;
                    $name =~ s/([A-Za-z])/sprintf '%%%02X', ord $1/e;
                    defined $value ? "$name=$value" : $name;
                } split /&/, $marker_query;
                my ( $leaked, $leaked_err ) =
                  $request->( path => '/app/out612', query => "$encoded&keep612=1" );
                my $leaked_location = $leaked ? ( $leaked->[3]{Location} // '' ) : '';
                my ( undef, $leaked_query ) = split /\?/, $leaked_location, 2;
                my @decoded = map {
                    my $name = ( split /=/, $_, 2 )[0];
                    $name =~ s/\+/ /g;
                    $name =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
                    $name;
                } split /&/, ( $leaked_query // '' );
                ok( $marker_query ne '' && $leaked && $leaked->[0] == 302
                      && ( grep { $_ eq 'keep612' } @decoded )
                      && !( grep { my $key = $_; grep { $_ eq $key } @decoded } @keys ),
                    '612 marker: an external redirect leaks no render marker in an encoded spelling either, ordinary parameters intact' )
                  or diag "encoded $encoded location $leaked_location $leaked_err";
                # Semicolon separators, both orders: the strip read
                # ampersands only, so marker-first swallowed the
                # ordinary pair whole and ordinary-first forwarded
                # the marker to the external destination.
                for my $case ( [ "$marker_query;keep612=1", 'marker first' ],
                    [ "keep612=1;$marker_query", 'ordinary first' ] )
                {
                    my ( $semi, $semi_err ) = $request->( path => '/app/out612', query => $case->[0] );
                    my $semi_location = $semi ? ( $semi->[3]{Location} // '' ) : '';
                    ok( $marker_query ne '' && $semi && $semi->[0] == 302
                          && $semi_location =~ /[?&;]keep612=1(?:[&;]|\z)/
                          && !( grep { $semi_location =~ /[?&;]\Q$_\E(?:=|[&;]|\z)/ } @keys ),
                        "612 marker: a semicolon-separated external redirect, $case->[1], drops the render marker and keeps the ordinary parameter standing" )
                      or diag "query $case->[0] location $semi_location $semi_err";
                }
            }
        }


        {
            # Rename through BOOKMARK, end to end on the real ack:
            # blur autosave of the renamed instruction, then Play.
            # The destination Play uses can only be the one the
            # server's own ack named, and following it must render
            # the typed marker from the new bookmark on disk.
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'renameold612', 'old-612' ) ) );
            my ( $rename_edit, $rename_err ) = $request->( path => '/app/renameold612/edit' );
            is( $rename_edit && $rename_edit->[0], 200, 'setup: the page to rename serves its editor whole' )
              or diag $rename_err;
            my ( $renamed, $renamed_err ) = $capture->(
                $rename_edit ? $rename_edit->[2] : '', 'capture_autosave_then_play',
                $instruction_for->( 'renamenew612', 'renamed-real-612' ) );
            my $rename_destination = $destination_of->($renamed);
            my ( $rename_response, $rename_response_err ) =
              $rename_destination ? $follow->($rename_destination) : ( undef, 'Play went nowhere' );
            ok( $rendered->( $rename_response, 'renamed-real-612' )
                  && ( $rename_destination->{destination} // '' ) =~ m{/app/renamenew612(?:\?|\z)},
                '612 rename: blur autosave of a BOOKMARK rename then Play lands the new destination the real ack named and renders the typed marker' )
              or diag "$renamed_err; destination "
              . ( $rename_destination ? $rename_destination->{destination} : 'none' )
              . ' answered ' . ( $rename_response ? $rename_response->[0] : "died: $rename_response_err" )
              . '; ack ' . join( ',', map { $_->{answerBody} // '' } @{ $renamed->{fetches} || [] } );
            like( eval { $store->read_saved_entry('renamenew612') } // '', qr/renamed-real-612/,
                '612 rename: the new bookmark stands on disk with the typed content' );
        }

        {
            my ($save_tag) = $edit_html =~ /(<button[^>]*\bid="editor-save-button"[^>]*>)/;
            my $save_instruction = $instruction_for->( 'skill612/page612', 'skill-save-612' );
            my ($saved_capture) = $capture->( $edit_html, 'capture_save', $save_instruction );
            my @submissions = ( @{ $saved_capture->{submits} || [] }, @{ $saved_capture->{fetches} || [] } );
            my $response;
            # Fetches were bridged live and carry their own
            # answer; only form submits are replayed, so the app
            # never receives a second POST nobody pressed.
            for my $submission ( @{ $saved_capture->{submits} || [] } ) {
                my ($answer) = $follow->( $post_of->($submission) );
                $response = $answer if $answer;
            }
            for my $fetch ( @{ $saved_capture->{fetches} || [] } ) {
                $response = [ $fetch->{answerStatus} // 0, '', $fetch->{answerBody} // '' ]
                  if defined $fetch->{answerStatus};
            }
            my $visible = $response ? $response->[2] : '';
            $visible =~ s/<script>.*?<\/script>//gs;
            my $on_disk = '';
            if ( open my $dfh, '<', $skill_file ) { local $/; $on_disk = <$dfh> // ''; close $dfh }
            ok( ( $save_tag // '' ) =~ /\bdisabled\b/
                  || $on_disk =~ /skill-save-612/
                  || ( !@submissions && @{ $saved_capture->{alerts} || [] } )
                  || ( $response && ( $response->[0] < 200 || $response->[0] >= 300 ) )
                  || $visible =~ /read.only|not saved|could not be saved|save failed/i,
                '612 skill: an explicit Save on a skill page stores it, is refused in words, or is not offered, never 200 showing the new text over an untouched file' )
              or diag 'answered ' . ( $response ? $response->[0] : 'nothing' )
              . '; submissions ' . scalar @submissions;
        }
    }
}

# Hostile read, the staging home beside the root, the layout that
# kills every save: a writable dashboards root under a read-only
# parent saved directly for good before staging, and now the
# sibling staging directory can never be claimed, so every update
# dies. The same home rethink owes the crossed-device layout too -
# a root mounted or linked from another filesystem, where a
# sibling rename answers EXDEV - named in the POD, unpinned here
# because no test machine hands a suite two filesystems to stand
# it on. Beside it the open outside the eval: the staging
# directory claimed, the open inside it failing, and the directory
# left standing for good. A umask that strips the claimed
# directory whole stages that open failure for real in a child.
# Outcome only both ways: the update lands, and no orphan stands
# beside or inside the root afterwards, whatever home the fix
# chooses. POSIX permission cells, skipped as root, where mode
# bits stop nothing.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $store_at = sub {
        my ($root) = @_;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        return Developer::Dashboard::PageStore->new(
            paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
    };
    my $save_at = sub {
        my ( $root, $id, $marker ) = @_;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my $store = $store_at->($root);
        my $saved = eval {
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, $marker ) ) );
            1;
        };
        return ( $saved, $@, $store );
    };

    SKIP: {
        skip 'the read-only parent staging cell is POSIX only', 2 if $^O eq 'MSWin32';
        skip 'mode bits stop nothing as root, the read-only parent cannot stand', 2 if $> == 0;
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'dashboards' );
        make_path($root);
        $save_at->( $root, 'readonly612', 'old-612' );
        chmod 0555, $base or die "chmod $base: $!";
        my ( $saved, $error, $store ) = $save_at->( $root, 'readonly612', 'readonly-new-612' );
        my $writable_parent = -w $base;
        chmod 0755, $base;
        skip 'this filesystem does not enforce the read-only parent', 2 if $writable_parent;
        ok( $saved,
            '612 staging: updating a bookmark in a writable root under a read-only parent lands, staging kills no save the direct write made' )
          or diag $error;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        like( eval { $store->read_saved_entry('readonly612') } // '', qr/readonly-new-612/,
            '612 staging: that bookmark carries the new content whole' );
    }

    SKIP: {
        skip 'the umask open-failure staging cell is POSIX only', 3 if $^O eq 'MSWin32';
        skip 'mode bits stop nothing as root, the open failure cannot stand', 3 if $> == 0;
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'dashboards' );
        make_path($root);
        $save_at->( $root, 'orphan612', 'old-612' );
        my $names = sub {
            my @names;
            for my $dir ( $base, $root ) {
                opendir my $dh, $dir or die "opendir $dir: $!";
                push @names, map { "$dir/$_" } grep { $_ ne '.' && $_ ne '..' } readdir $dh;
                closedir $dh;
            }
            return [ sort @names ];
        };
        my $before = $names->();

        my $child_source = <<'CHILD';
use strict;
use warnings;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use File::Temp qw(tempdir);
my ($root) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $store = Developer::Dashboard::PageStore->new(
    paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
my $sep = ':' . ( '-' x 80 ) . ':';
my $page = Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Pin612\n$sep\nBOOKMARK: orphan612\n$sep\nHTML: <p>orphan-new-612</p>\n" );
umask 0777;
my $saved = eval { $store->save_page($page); 1 };
print $saved ? "SAVED\n" : "DIED $@";
CHILD
        my $dir        = tempdir( CLEANUP => 1 );
        my $child_path = File::Spec->catfile( $dir, 'orphan612.pl' );
        open my $cfh, '>', $child_path or die "write $child_path: $!";
        print {$cfh} $child_source;
        close $cfh or die "close $child_path: $!";
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
                $child_path, $root );
        };
        my $after = $names->();
        chmod 0755, grep { -d $_ } @$after;
        like( $out . $err, qr/^(?:SAVED|DIED \S)/m,
            'setup: the umask child reached the save and answered for it' )
          or diag "exit $exit: $out$err";
        is_deeply( $after, $before,
            '612 staging: a staging open that fails leaves no orphan directory beside or inside the root' )
          or diag 'standing now: ' . join( ', ', @$after );
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        like( eval { $store_at->($root)->read_saved_entry('orphan612') } // '',
            $out =~ /^SAVED/m ? qr/orphan-new-612/ : qr/old-612/,
            '612 staging: the bookmark stands whole either way, new if the save landed, old if it died' );
    }
}

# Hostile read on the staging fallback and the rename window. A
# read-only parent now falls back to staging in the page's own
# directory, inside the scanned tree with no exclusion, so the
# discovery fault the sibling home cured stands again in exactly
# the layout the fallback was built for: discovery at the rename
# moment returns the staging file as a saved page, and a writer
# terminated before the rename leaves a phantom page for good.
# And the mode is settled after the rename - the staging file
# takes whatever the umask left it, renamed whole, chmodded only
# then - so a crash in that window leaves the bookmark itself
# unreadable and unlisted under a stripping umask. Outcome only,
# as the staging cells above: no new id at the rename moment or
# after a terminated writer, and a page whose rename landed
# stands readable and listed, whatever home or mode order the
# fix chooses. POSIX permission cells, skipped as root.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $store_at = sub {
        my ($root) = @_;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        return Developer::Dashboard::PageStore->new(
            paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
    };
    my $child_source = <<'CHILD';
use strict;
use warnings;
our ( $HOOK, $AFTER );
BEGIN {
    *CORE::GLOBAL::rename = sub {
        my ( $from, $to ) = @_;
        $main::HOOK->( $from, $to ) if $main::HOOK;
        my $done = CORE::rename( $from, $to );
        $main::AFTER->( $from, $to ) if $done && $main::AFTER;
        return $done;
    };
}
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use File::Temp qw(tempdir);
use POSIX ();
my ( $root, $mode, $report, $id, $marker ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $store = Developer::Dashboard::PageStore->new(
    paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
my $sep = ':' . ( '-' x 80 ) . ':';
$HOOK = sub {
    if ( $mode eq 'orphan' ) { POSIX::_exit(0) }
    return if $mode ne 'discover';
    my @ids = $store->list_saved_pages;
    open my $fh, '>', $report or die "report $report: $!";
    print {$fh} join( "\n", @ids );
    close $fh or die "close $report: $!";
};
$AFTER = sub { POSIX::_exit(0) if $mode eq 'crash' };
umask 0777 if $mode eq 'crash';
$store->save_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n" ) );
print "SAVED\n";
CHILD
    my $dir        = tempdir( CLEANUP => 1 );
    my $child_path = File::Spec->catfile( $dir, 'fallback612.pl' );
    open my $cfh, '>', $child_path or die "write $child_path: $!";
    print {$cfh} $child_source;
    close $cfh or die "close $child_path: $!";
    my $run_child = sub {
        my ( $root, $mode, $report, $id, $marker ) = @_;
        my ( $out, $err, $exit ) = capture {
            system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
                $child_path, $root, $mode, $report, $id, $marker );
        };
        return ( $out . $err, $exit );
    };

    SKIP: {
        skip 'the read-only parent discovery cells are POSIX only', 5 if $^O eq 'MSWin32';
        skip 'mode bits stop nothing as root, the read-only parent cannot stand', 5 if $> == 0;

        my $layout = sub {
            my $base = tempdir( CLEANUP => 1 );
            my $root = File::Spec->catdir( $base, 'dashboards' );
            make_path($root);
            chmod 0555, $base or die "chmod $base: $!";
            return ( $base, $root, -w $base ? 1 : 0 );
        };
        my ( $during_base, $during_root, $writable ) = $layout->();
        if ($writable) {
            chmod 0755, $during_base;
            skip 'this filesystem does not enforce the read-only parent', 5;
        }
        my $report = File::Spec->catfile( $dir, 'during-fallback612' );
        my ( $during_out, $during_exit ) =
          $run_child->( $during_root, 'discover', $report, 'fallback612', 'fallback-612' );
        chmod 0755, $during_base;
        is( $during_exit, 0, 'setup: the read-only parent discovery child saved its page whole' )
          or diag $during_out;
        my $during = '';
        if ( open my $rfh, '<', $report ) { local $/; $during = <$rfh> // ''; close $rfh }
        is( $during, '',
            '612 staging: discovery at the rename moment under a read-only parent returns no fallback staging page' );
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $during_root;
        is_deeply( [ $store_at->($during_root)->list_saved_pages ], ['fallback612'],
            '612 staging: after that write the one saved page is the bookmark itself' );

        my ( $orphan_base, $orphan_root ) = $layout->();
        my ( $orphan_out, $orphan_exit ) = $run_child->(
            $orphan_root, 'orphan', File::Spec->catfile( $dir, 'unused-fallback612' ),
            'phantom612', 'phantom-612' );
        chmod 0755, $orphan_base;
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $orphan_root;
        my $orphan_store = $store_at->($orphan_root);
        ok( $orphan_exit == 0 && !-e $orphan_store->page_file('phantom612'),
            'setup: the fallback writer terminated before the rename, the target never landed' )
          or diag $orphan_out;
        is_deeply( [ $orphan_store->list_saved_pages ], [],
            '612 staging: a fallback staging file a terminated writer left under a read-only parent never surfaces as a phantom page' );
    }

    SKIP: {
        skip 'the crash after rename cell is POSIX only', 3 if $^O eq 'MSWin32';
        skip 'mode bits stop nothing as root, an unreadable page cannot stand', 3 if $> == 0;
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'dashboards' );
        make_path($root);
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my $store = $store_at->($root);
        {
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction(
                    "TITLE: Pin612\n$sep\nBOOKMARK: crash612\n$sep\nHTML: <p>old-612</p>\n" ) );
        }
        chmod 0644, $store->page_file('crash612');
        my ( $out, $exit ) = $run_child->(
            $root, 'crash', File::Spec->catfile( $dir, 'unused-crash612' ),
            'crash612', 'crash-new-612' );
        ok( $exit == 0 && -e $store->page_file('crash612'),
            'setup: the writer crashed after the rename landed, the bookmark stands in place' )
          or diag $out;
        like( eval { $store->read_saved_entry('crash612') } // '', qr/crash-new-612/,
            '612 staging: that page stands readable whole under a stripping umask, its mode settled before it can be stranded' );
        is_deeply( [ $store->list_saved_pages ], ['crash612'],
            '612 staging: and it stands listed, never an unreadable page discovery drops' );
        chmod 0644, $store->page_file('crash612');
    }
}

# Hostile read on the structured ack, server half. An empty or
# garbage instruction died in the parser and a BOOKMARK naming a
# directory died in the writer, so the server above answered 500
# carrying the absolute path and the .pm line whole - a cleared
# editor Played directly included. Outcome only: a refusal that
# is no 2xx and no 500, no path or module line in it, nothing
# saved, and the previous bookmark byte for byte. No autosave or
# Play marker spelling is used: these are the plain form fields.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $request = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $leaks = sub {
        my ($body) = @_;
        return $body =~ /\Q$home\E/
          || $body =~ /\.pm\s+line\s+\d+/
          || $body =~ m{(?:\A|[\s"'(=])/(?:home|tmp|var|usr|opt)/}m
          || $body =~ /[A-Za-z]:\\/;
    };
    $store->save_page(
        Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'folder612/inner612', 'inner-612' ) ) );

    for my $case (
        [ 'an empty instruction', '' ],
        [ 'a garbage instruction with no sections', "just words\nno directives at all\n" ],
        [ 'a BOOKMARK naming a directory standing in the tree', $instruction_for->( 'folder612', 'folder-new-612' ) ],
      )
    {
        my ( $label, $instruction ) = @$case;
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'refuse612', 'old-612' ) ) );
        my $before = $store->read_saved_entry('refuse612');
        my $listed = join "\n", sort $store->list_saved_pages;
        my ( $response, $error ) = $request->(
            path   => '/app/refuse612/edit',
            method => 'POST',
            body   => 'mode=edit&instruction=' . uri_escape($instruction),
        );
        ok( $response && ( $response->[0] < 200 || $response->[0] >= 300 ) && $response->[0] != 500
              && !$leaks->( $response->[2] )
              && ( eval { $store->read_saved_entry('refuse612') } // '' ) eq $before
              && ( eval { $store->read_saved_entry('folder612/inner612') } // '' ) =~ /inner-612/
              && join( "\n", sort $store->list_saved_pages ) eq $listed,
            "612 refuse: $label is refused, no 2xx and no 500, no absolute path or module line, nothing saved and the previous bookmark whole" )
          or diag $response ? "answered $response->[0]: " . substr( $response->[2], 0, 200 ) : "died: $error";
    }

    my $before = $store->read_saved_entry('refuse612');
    my ( $played, $played_err ) = $request->(
        path   => '/app/refuse612/edit',
        method => 'POST',
        body   => 'mode=render&instruction=',
    );
    ok( $played && $played->[0] >= 400 && $played->[0] < 500
          && $played->[2] =~ /empty|invalid|instruction|section|nothing|could not|not saved|required|missing|bad|error/i
          && !$leaks->( $played->[2] )
          && ( eval { $store->read_saved_entry('refuse612') } // '' ) eq $before,
        '612 refuse: Play posted directly over a cleared editor answers 4xx in words, never a 500, and the bookmark stands whole' )
      or diag $played ? "answered $played->[0]: " . substr( $played->[2], 0, 200 ) : "died: $played_err";
}

# Hostile read, the staging marker as a page id. Discovery pruned
# any directory carrying the marker file, so a real bookmark
# named as the marker at the root hid the whole tree, and one in
# a folder hid that folder. The marker spelling is derived, not
# named: a writer terminated before its rename leaves its staging
# home standing, the pending page is the entry carrying the typed
# marker, and the other entry is whatever names the home. Where a
# fix leaves no such entry the spelling that shipped stands in,
# as a plain valid id that must list like any other.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $child_source = <<'CHILD';
use strict;
use warnings;
BEGIN { *CORE::GLOBAL::rename = sub { require POSIX; POSIX::_exit(0) } }
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use File::Temp qw(tempdir);
my ($root) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $store = Developer::Dashboard::PageStore->new(
    paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
my $sep = ':' . ( '-' x 80 ) . ':';
$store->save_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin612\n$sep\nBOOKMARK: probe612\n$sep\nHTML: <p>probe-612</p>\n" ) );
CHILD
    my $dir        = tempdir( CLEANUP => 1 );
    my $child_path = File::Spec->catfile( $dir, 'marker612.pl' );
    open my $cfh, '>', $child_path or die "write $child_path: $!";
    print {$cfh} $child_source;
    close $cfh or die "close $child_path: $!";
    my $base = tempdir( CLEANUP => 1 );
    my $root = File::Spec->catdir( $base, 'dashboards' );
    make_path($root);
    capture {
        system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch", $child_path, $root );
    };
    my @files;
    my $walk;
    $walk = sub {
        my ($at) = @_;
        opendir my $dh, $at or return;
        my @names = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        for my $name (@names) {
            my $path = File::Spec->catfile( $at, $name );
            if    ( -d $path ) { $walk->($path) }
            elsif ( -f $path ) { push @files, $path }
        }
    };
    $walk->($base);
    my $slurp = sub {
        my ($path) = @_;
        open my $fh, '<', $path or return '';
        local $/;
        my $content = <$fh> // '';
        close $fh;
        return $content;
    };
    my ($pending) = grep { $slurp->($_) =~ /probe-612/ } @files;
    my $marker = '.dd-staging-home';
    if ($pending) {
        my $home_dir = dirname($pending);
        my @others = grep { $_ ne $pending && dirname($_) eq $home_dir } @files;
        $marker = File::Basename::basename( $others[0] ) if @others;
    }

    my $fresh_base = tempdir( CLEANUP => 1 );
    my $fresh_root = File::Spec->catdir( $fresh_base, 'dashboards' );
    make_path($fresh_root);
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $fresh_root;
    my $fresh = Developer::Dashboard::PageStore->new(
        paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
    $fresh->save_page( Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $_, 'listed-612' ) ) )
      for 'real612', 'team/inner612', $marker, "team/$marker";
    is_deeply( [ sort $fresh->list_saved_pages ],
        [ sort 'real612', 'team/inner612', $marker, "team/$marker" ],
        '612 staging: a bookmark named as the staging marker, at the root and in a folder, lists whole and hides no tree' )
      or diag "marker $marker";
}

# Hostile read, the unreadable page updated. The old mode was
# carried across the rename unbounded, so a 0000 or 0200 bookmark
# saved "successfully" into a page nobody could read or list.
# Either honest outcome passes: the save dies with the old page
# intact, or it lands readable whole and listed. POSIX permission
# cells, skipped as root, where mode bits stop nothing.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    SKIP: {
        skip 'the unreadable page cells are POSIX only', 2 if $^O eq 'MSWin32';
        skip 'mode bits stop nothing as root, an unreadable page cannot stand', 2 if $> == 0;
        my $base = tempdir( CLEANUP => 1 );
        my $root = File::Spec->catdir( $base, 'dashboards' );
        make_path($root);
        local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $root;
        my $store = Developer::Dashboard::PageStore->new(
            paths => Developer::Dashboard::PathRegistry->new( home => tempdir( CLEANUP => 1 ) ) );
        for my $case ( [ 0000, 'unread612a' ], [ 0200, 'unread612b' ] ) {
            my ( $mode, $id ) = @$case;
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'old-612' ) ) );
            my $file   = $store->page_file($id);
            my $before = $store->read_saved_entry($id);
            chmod $mode, $file or die "chmod $file: $!";
            my $saved = eval {
                $store->save_page(
                    Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'new-612' ) ) );
                1;
            };
            my $error = $@;
            my $honest;
            if ($saved) {
                $honest = ( eval { $store->read_saved_entry($id) } // '' ) =~ /new-612/
                  && ( grep { $_ eq $id } $store->list_saved_pages );
            }
            else {
                chmod 0644, $file;
                $honest = ( eval { $store->read_saved_entry($id) } // '' ) eq $before;
            }
            chmod 0644, $file;
            ok( $honest,
                sprintf '612 mode: updating a %04o bookmark dies with the old page intact, or lands readable whole and listed, never saved unreadable', $mode )
              or diag $saved ? 'saved, then unreadable or unlisted' : "died: $error";
        }
    }
}

# Falsy id 0, Play scope: BOOKMARK cleared, and renamed to 0.
# Perl falsiness read 0 as no id at all, so the rename was acked
# under the old name in silence. Either honest outcome passes for
# the rename - it lands and the ack names 0, or it is refused in
# words - and a cleared BOOKMARK never answers a 500 or a path.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin612\n$sep\nBOOKMARK: falsy612\n$sep\nHTML: <p>old-612</p>\n" ) );
    my $autosave = sub {
        my ($instruction) = @_;
        my $r = eval {
            $app->handle(
                path        => '/app/falsy612/edit',
                method      => 'POST',
                body        => 'mode=edit&dd_autosave=1&instruction=' . uri_escape($instruction),
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
            );
        };
        return $r ? [ $r->[0], _drain( $r->[2] ) // '' ] : [ 500, "died: $@" ];
    };
    my $cleared = $autosave->("TITLE: Pin612\n$sep\nBOOKMARK:\n$sep\nHTML: <p>cleared-612</p>\n");
    ok( $cleared->[0] < 500 && $cleared->[1] !~ /\Q$home\E/ && $cleared->[1] !~ /\.pm line \d+/,
        '612 falsy: an autosave with BOOKMARK cleared answers no 500 and leaks no absolute path or module line' )
      or diag "answered $cleared->[0]: $cleared->[1]";
    my $zero = $autosave->("TITLE: Pin612\n$sep\nBOOKMARK: 0\n$sep\nHTML: <p>zero-612</p>\n");
    my $ack  = eval { JSON::PP->new->decode( $zero->[1] ) };
    ok( ( $zero->[0] >= 400 && $zero->[0] < 500 && $zero->[1] =~ /[A-Za-z]{3,}/ && $zero->[1] !~ /\Q$home\E/ )
          || ( $zero->[0] >= 200 && $zero->[0] < 300 && $ack && ( $ack->{id} // '' ) eq '0'
            && ( eval { $store->read_saved_entry('0') } // '' ) =~ /zero-612/ ),
        '612 falsy: a rename to BOOKMARK 0 lands with the ack naming 0, or is refused in words, never acked under the old name' )
      or diag "answered $zero->[0]: $zero->[1]";
}

# Hostile read, latest round, every fault proven before it was
# pinned. Client: a revert typed back after a bfcache restore
# discarded the answer that stored the newer text, so Play
# navigated bare over a disk holding the wrong page; a queued
# revert dropped when the flight was stored and its answer lost;
# a pagehide beacon never counted against the cumulative quota,
# so the next close went unwarned and both its carriers were
# refused; and implicit Enter after a restore from Play, the
# render mode still standing in the form. Server: a BOOKMARK
# under a standing page file and an overlong component dying
# instead of refusing; ordinary semicolon values split by the
# marker strip; and the semicolon marker itself surviving an
# internal bookmark on its way out. Outcome only throughout, the
# real app answering through the bridge, the one labelled fault
# injection the stored-then-aborted answer.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $request = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $leaks = sub {
        my ($body) = @_;
        return $body =~ /\Q$home\E/
          || $body =~ /\.pm\s+line\s+\d+/
          || $body =~ m{(?:\A|[\s\"'(=])/(?:home|tmp|var|usr|opt)/}m
          || $body =~ /[A-Za-z]:\\/;
    };
    my $stand = sub {
        my ( $id, $target ) = @_;
        my $file = $store->page_file($id);
        make_path( dirname($file) );
        open my $fh, '>', $file or die "write $file: $!";
        print {$fh} $target;
        close $fh or die "close $file: $!";
    };

    $store->save_page(
        Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'crew612', 'crew-612' ) ) );
    for my $case (
        [ 'a BOOKMARK under a standing page file', 'crew612/child' ],
        [ 'a BOOKMARK component past 256 characters', 'a' x 300 ],
      )
    {
        my ( $label, $id ) = @$case;
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'refuse612', 'old-612' ) ) );
        my $before = $store->read_saved_entry('refuse612');
        my ( $response, $error ) = $request->(
            path   => '/app/refuse612/edit',
            method => 'POST',
            body   => 'mode=edit&instruction=' . uri_escape( $instruction_for->( $id, 'new-612' ) ),
        );
        ok( $response && ( $response->[0] < 200 || $response->[0] >= 300 ) && $response->[0] != 500
              && !$leaks->( $response->[2] )
              && ( eval { $store->read_saved_entry('refuse612') } // '' ) eq $before
              && ( eval { $store->read_saved_entry('crew612') } // '' ) =~ /crew-612/,
            "612 refuse: $label is refused, no 2xx and no 500, no absolute path or module line, and the previous bookmark whole" )
          or diag $response ? "answered $response->[0]: " . substr( $response->[2], 0, 200 ) : "died: $error";
    }

    # An ordinary semicolon value is one parameter, not two: with
    # no marker anywhere in the query the strip has nothing to do,
    # and the destination is owed the bytes the visitor sent.
    $stand->( 'outlate612', 'https://example.test/bookmark?from=saved' );
    my ( $plain, $plain_err ) =
      $request->( path => '/app/outlate612', query => 'filter=size:L;color:red' );
    my $plain_location = $plain ? ( $plain->[3]{Location} // '' ) : '';
    ok( $plain && $plain->[0] == 302
          && $plain_location =~ /[?&]\Qfilter=size:L;color:red\E(?:&|\z)/,
        '612 marker: an external redirect with no marker in it forwards an ordinary semicolon value byte for byte, never split into two parameters' )
      or diag "location $plain_location $plain_err";

    SKIP: {
        skip 'node is not available on this machine', 7 if !command_in_path('node');

        my $decoded_attr = sub {
            my ($value) = @_;
            return '' if !defined $value;
            $value =~ s/&lt;/</g;
            $value =~ s/&gt;/>/g;
            $value =~ s/&quot;/"/g;
            $value =~ s/&#39;/'/g;
            $value =~ s/&amp;/&/g;
            return $value;
        };
        my $capture = sub {
            my ( $id, $scenario, $extra ) = @_;
            my ($edit) = $request->( path => "/app/$id/edit" );
            my $edit_html = $edit ? $edit->[2] : '';
            my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
            $page_script //= '';
            if ( !( $extra || {} )->{real_blocks} ) {
                $page_script =~ s/^ddSource\.value = .*;$//m;
                $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
            }
            my ( $form_attrs, $form_html ) =
              $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            $form_attrs //= '';
            $form_html  //= '';
            my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
            my ($play_attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
            my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
            my @inputs;
            while ( $form_html =~ /<input([^>]*)>/g ) {
                my $attrs = $1;
                my %input = map { $_ => $decoded_attr->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
                push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
            }
            my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                scenarios    => [$scenario],
                has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                play_url     => $decoded_attr->($play_url),
                form_action  => $decoded_attr->($form_action),
                inputs       => \@inputs,
                %{ $extra || {} },
            } );
            my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
        };
        my $carriers = sub {
            my ($f) = @_;
            return sort { ( $a->{n} // 0 ) <=> ( $b->{n} // 0 ) }
              ( @{ $f->{fetches} || [] }, @{ $f->{beacons} || [] }, @{ $f->{submits} || [] } );
        };
        my $carries = sub {
            my ( $record, $marker ) = @_;
            return ( $record->{instruction} // '' ) =~ /\Q$marker\E/
              || ( $record->{body} // '' ) =~ /\Q$marker\E/;
        };
        # A form submit is a navigation the bridge never saw; the
        # browser would post it, so it is replayed whole before
        # the disk is judged, and an honest submit fix stands.
        my $replay_submits = sub {
            my ($f) = @_;
            for my $submit ( @{ $f->{submits} || [] } ) {
                my $destination = $submit->{action} // '';
                $destination =~ s{\Ahttps?://[^/]+}{};
                my ( $path, $query ) = split /\?/, $destination, 2;
                $request->(
                    path   => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method => 'POST',
                    body   => join '&',
                    map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                      sort keys %{ $submit->{fields} || {} },
                );
            }
        };
        my $summary = sub {
            my ($f) = @_;
            return JSON::PP->new->encode( {
                fetches => [ map { +{ n => $_->{n}, bytes => $_->{bytes}, keepalive => $_->{keepalive},
                        accepted => $_->{accepted}, outcome => $_->{outcome}, mode => $_->{mode} } }
                      @{ $f->{fetches} || [] } ],
                beacons      => [ map { +{ n => $_->{n}, bytes => $_->{bytes}, accepted => $_->{accepted} } } @{ $f->{beacons} || [] } ],
                submits      => [ map { +{ n => $_->{n}, mode => $_->{mode}, action => $_->{action} } } @{ $f->{submits} || [] } ],
                navigations  => $f->{navigations},
                beforeunload => $f->{beforeunload},
                errors       => $f->{errors},
            } );
        };
        my $stage = sub {
            my ( $id, $scenario, $a, $b ) = @_;
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'old-612' ) ) );
            return $capture->( $id, $scenario, {
                instruction_a => $instruction_for->( $id, $a ),
                instruction_b => $instruction_for->( $id, $b ),
            } );
        };

        my ( $bf, $bf_err ) = $stage->( 'bfrevert612', 'bfcache_revert_resurrection', 'bf-a-612', 'bf-b-612' );
        my ($bf_b) = grep { $carries->( $_, 'bf-b-612' ) } $carriers->($bf);
        my @bf_a = grep { $bf_b && ( $_->{n} // 0 ) > ( $bf_b->{n} // 0 )
              && $carries->( $_, 'bf-a-612' ) && ( $_->{accepted} // 1 ) } $carriers->($bf);
        $replay_submits->($bf);
        my $bf_disk = eval { $store->read_saved_entry('bfrevert612') } // '';
        ok( @bf_a && $bf_disk =~ /bf-a-612/ && $bf_disk !~ /bf-b-612/
              && ( @{ $bf->{navigations} || [] }
                || grep { ( $_->{mode} // '' ) eq 'render' } @{ $bf->{submits} || [] } ),
            '612 bfcache: a revert typed back after the discarded answer stored the newer text leaves on an accepted carrier before the render, and the disk stands at the reverted page, never a bare navigation over the wrong one' )
          or diag "$bf_err; " . $summary->($bf) . '; disk holds ' . ( $bf_disk =~ /bf-b-612/ ? 'B' : $bf_disk =~ /bf-a-612/ ? 'A' : 'neither' );

        my ( $lost, $lost_err ) = $stage->( 'acklost612', 'queued_revert_ack_lost', 'lost-a-612', 'lost-b-612' );
        my ($lost_b) = grep { $carries->( $_, 'lost-b-612' ) } $carriers->($lost);
        my @lost_a = grep { $lost_b && ( $_->{n} // 0 ) > ( $lost_b->{n} // 0 )
              && $carries->( $_, 'lost-a-612' ) && ( $_->{accepted} // 1 ) } $carriers->($lost);
        $replay_submits->($lost);
        my $lost_disk = eval { $store->read_saved_entry('acklost612') } // '';
        ok( @lost_a && $lost_disk =~ /lost-a-612/ && $lost_disk !~ /lost-b-612/,
            '612 revert: a queued revert whose flight was stored and its answer lost still leaves on an accepted follow-up with no further input, and the disk stands reverted' )
          or diag "$lost_err; " . $summary->($lost) . '; disk holds ' . ( $lost_disk =~ /lost-b-612/ ? 'B' : $lost_disk =~ /lost-a-612/ ? 'A' : 'neither' );

        my ( $quota, $quota_err ) = $stage->( 'beaconquota612', 'pagehide_beacon_quota',
            'quota-first-612 ' . ( 'x' x 40000 ), 'quota-newer-612 ' . ( 'y' x 40000 ) );
        my $warned = grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' } @{ $quota->{beforeunload} || [] };
        my @quota_carried = grep { $carries->( $_, 'quota-newer-612' ) }
          ( ( grep { $_->{accepted} } @{ $quota->{beacons} || [] } ),
            ( grep { $_->{accepted} && $_->{keepalive} } @{ $quota->{fetches} || [] } ),
            @{ $quota->{submits} || [] } );
        ok( $warned || @quota_carried,
            '612 quota: a pagehide beacon counts against the cumulative budget, so a different 40KiB edit on the next close is warned or leaves on an accepted carrier, never unwarned with both carriers refused' )
          or diag "$quota_err; " . $summary->($quota);

        my ( $enter, $enter_err ) = $stage->( 'enterbf612', 'enter_after_bfcache_play', 'enter-a-612', 'enter-b-612' );
        my ($played) = @{ $enter->{submits} || [] };
        my @after = grep { $played && ( $_->{n} // 0 ) > ( $played->{n} // 0 ) && $carries->( $_, 'enter-b-612' ) }
          $carriers->($enter);
        ok( @after && ( grep { ( $_->{mode} // '' ) eq 'edit' } @after )
              && !( grep { ( $_->{mode} // '' ) eq 'render' } @after ),
            '612 enter: implicit Enter after a bfcache restore from Play saves in edit mode, the render mode Play left standing never submitted again' )
          or diag "$enter_err; " . $summary->($enter);

        # The marker is whatever Play itself added, derived as the
        # standing cells derive it, no spelling named here, and
        # unconditional: an empty marker reds the group whole.
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'marklate612', 'mark-612' ) ) );
        my ($played_mark) = $capture->( 'marklate612', 'capture_autosave_then_play',
            { instruction => $instruction_for->( 'marklate612', 'mark-612' ) } );
        my $navigation = @{ $played_mark->{navigations} || [] } ? $played_mark->{navigations}[-1] : '';
        my ( undef, $marker_query ) = split /\?/, $navigation, 2;
        $marker_query //= '';
        {
            my @keys = map { ( split /=/, $_, 2 )[0] } split /&/, $marker_query;
            my ( $beside, $beside_err ) = $request->(
                path  => '/app/outlate612',
                query => "$marker_query&filter=size:L;color:red",
            );
            my $beside_location = $beside ? ( $beside->[3]{Location} // '' ) : '';
            ok( $marker_query ne '' && !@{ $played_mark->{errors} || [] }
                  && $beside && $beside->[0] == 302
                  && $beside_location =~ /[?&]\Qfilter=size:L;color:red\E(?:&|\z)/
                  && !( grep { $beside_location =~ /[?&;]\Q$_\E(?:=|[&;]|\z)/ } @keys ),
                '612 marker: an ampersand marker dropped from an external redirect leaves the ordinary semicolon value whole beside it' )
              or diag "query $marker_query location $beside_location $beside_err";

            # The internal half, observable at the Location: a
            # bookmark to a bookmark that leaves. The semicolon
            # strip read ampersands only on this path, so one order
            # swallowed the ordinary pair and the other forwarded
            # the marker encoded inside it.
            $stand->( 'jumplate612', '/app/outlate612' );
            for my $case ( [ "$marker_query;keep612=1", 'marker first' ],
                [ "keep612=1;$marker_query", 'ordinary first' ] )
            {
                my ( $semi, $semi_err ) = $request->( path => '/app/jumplate612', query => $case->[0] );
                my $semi_location = $semi ? ( $semi->[3]{Location} // '' ) : '';
                ok( $marker_query ne '' && $semi && $semi->[0] == 302
                      && $semi_location =~ /[?&;]keep612=1(?:[&;]|\z)/
                      && !( grep { $semi_location =~ /[?&;]\Q$_\E(?:=|[&;]|\z)/ } @keys ),
                    "612 marker: a semicolon marker through an internal bookmark to an external one, $case->[1], is dropped and the ordinary parameter stands as its own pair" )
                  or diag "query $case->[0] location $semi_location $semi_err";
            }
        }
    }
}

# Hostile read, the round after, every fault proven before it was
# pinned. Client: a revert typed back while the Play form submit
# navigates slowly, closed unwarned with no beacon, the submit
# resurrecting the reverted text; a 5xx read as an explicit
# refusal, so a write stored whole and answered 500 left the
# remembered state standing and a revert Played bare over it or
# dropped on close, a 4xx refusal beside it as the control; and
# an unedited skill page Played, restored from the cache and
# blurred, alerting Save failed over the real 409 for nothing.
# Server: a total path past the filesystem limit in legal
# components dying, absolute path and all, on autosave and Play;
# a semicolon marker between two ordinary parameters through an
# internal bookmark swallowing the second, an ordinary semicolon
# value whole as the control; an acknowledgement whose play_url
# is dead on arrival, a newline BOOKMARK and the %2F and %2e%2e
# spellings; and a NUL id overwriting the standing page a under
# a lying acknowledgement. Outcome only throughout, the real
# app answering through the bridge, the labelled fault
# injections the stored-then-500 and the 409 refusal.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $instruction_for = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    };
    my $request = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $leaks = sub {
        my ($body) = @_;
        return $body =~ /\Q$home\E/
          || $body =~ /\.pm\s+line\s+\d+/
          || $body =~ m{(?:\A|[\s\"'(=])/(?:home|tmp|var|usr|opt)/}m
          || $body =~ /[A-Za-z]:\\/;
    };
    my $refused_in_words = sub {
        my ($response) = @_;
        return $response && $response->[0] >= 400 && $response->[0] < 500
          && $response->[2] =~ /[A-Za-z]{3,}/ && !$leaks->( $response->[2] );
    };
    my $stand = sub {
        my ( $id, $target ) = @_;
        my $file = $store->page_file($id);
        make_path( dirname($file) );
        open my $fh, '>', $file or die "write $file: $!";
        print {$fh} $target;
        close $fh or die "close $file: $!";
    };
    my $autosave = sub {
        my ( $id, $instruction ) = @_;
        return $request->(
            path   => "/app/$id/edit",
            method => 'POST',
            body   => 'mode=edit&dd_autosave=1&instruction=' . uri_escape($instruction),
        );
    };

    # Every component legal, the whole path past what any
    # filesystem here holds: the writer died in mkdir and the
    # server above answered that death as a 500 carrying the
    # absolute path whole, on the autosave and on Play alike.
    my $long_id = join '/', map { chr( 98 + $_ % 20 ) x 200 } 1 .. 25;
    for my $case (
        [ 'an autosave', sub { $autosave->( 'longpath612', $instruction_for->( $long_id, 'long-612' ) ) } ],
        [ 'Play', sub {
            $request->(
                path   => '/app/longpath612/edit',
                method => 'POST',
                body   => 'mode=render&instruction=' . uri_escape( $instruction_for->( $long_id, 'long-612' ) ),
            );
        } ],
      )
    {
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'longpath612', 'old-612' ) ) );
        my $before = $store->read_saved_entry('longpath612');
        my ( $response, $error ) = $case->[1]->();
        ok( $refused_in_words->($response)
              && ( eval { $store->read_saved_entry('longpath612') } // '' ) eq $before,
            "612 refuse: a total path past the filesystem limit in legal components, on $case->[0], is refused 4xx in words, never a 500 carrying the absolute path, and the previous bookmark whole" )
          or diag $response ? "answered $response->[0]: " . substr( $response->[2], 0, 200 )
          : 'died: ' . substr( $error // '', 0, 200 );
    }

    # The control beside the semicolon marker below: with no
    # marker anywhere, an ordinary semicolon value through an
    # internal bookmark is one parameter, whole, however it is
    # encoded on the way out.
    $stand->( 'outdead612',  'https://example.test/bookmark?from=saved' );
    $stand->( 'jumpdead612', '/app/outdead612' );
    my ( $whole, $whole_err ) =
      $request->( path => '/app/jumpdead612', query => 'filter=size:L;color:red' );
    my $whole_location = $whole ? ( $whole->[3]{Location} // '' ) : '';
    my ($whole_query) = $whole_location =~ /\?(.*)\z/;
    my %whole_params = map { my ( $k, $v ) = split /=/, $_, 2; $k => ( $v // '' ) }
      split /&/, ( $whole_query // '' );
    ok( $whole && $whole->[0] == 302
          && uri_unescape( $whole_params{filter} // '' ) eq 'size:L;color:red',
        '612 marker: an ordinary semicolon value through an internal bookmark, no marker in it, stands whole as one parameter' )
      or diag "location $whole_location $whole_err";

    # The acknowledgement must name a page Play can open. The
    # play_url is followed as the server hands it to the app,
    # PATH_INFO decoded once, exactly as the Dancer layer passes
    # it: a newline met a route no line can match and answered
    # 404, and %2F and %2e%2e were judged a decode further on
    # and answered 400, each under an ack saying saved. Refused
    # in words at the save, or rendered whole at the destination,
    # are the honest outcomes; acked then dead is the fault.
    for my $case (
        [ 'a newline BOOKMARK', "nldead612\nsecond612", 'nl-dead-612' ],
        [ 'a %2F BOOKMARK',     '%2F',                  'slash-dead-612' ],
        [ 'a %2e%2e BOOKMARK',  '%2e%2e',               'dots-dead-612' ],
      )
    {
        my ( $label, $id, $marker ) = @$case;
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'dead612', 'old-612' ) ) );
        my $before = $store->read_saved_entry('dead612');
        my ( $response, $error ) = $autosave->( 'dead612', $instruction_for->( $id, $marker ) );
        my $ack = $response ? eval { JSON::PP->new->decode( $response->[2] ) } : undef;
        my ( $followed, $followed_err );
        if ( $ack && ( $ack->{play_url} // '' ) ne '' ) {
            my ( $path, $query ) = split /\?/, $ack->{play_url}, 2;
            ( $followed, $followed_err ) = $request->(
                path => uri_unescape($path),
                ( defined $query ? ( query => $query ) : () ),
            );
        }
        ok( ( $refused_in_words->($response)
                && ( eval { $store->read_saved_entry('dead612') } // '' ) eq $before )
              || ( $followed && $followed->[0] == 200
                && ( $followed->[1] // '' ) =~ m{text/html}
                && $followed->[2] =~ /\Q$marker\E/
                && $followed->[2] !~ /id="instruction-form"/ ),
            "612 ack: $label is refused in words at the save with the previous bookmark whole, or its ack play_url renders the typed page, never acked then 404 or 400" )
          or diag( ( $response ? "save answered $response->[0]: " . substr( $response->[2], 0, 160 ) : "save died: $error" )
          . '; '
          . ( $followed ? "play_url answered $followed->[0]" : 'no play_url followed ' . ( $followed_err // '' ) ) );
    }

    # A NUL in the id truncated the path at the filesystem, so
    # the write landed on the standing page a and the ack named
    # the NUL id saved. No rendering of that is honest: refused,
    # and the victim byte for byte.
    $store->save_page(
        Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'a', 'victim-612' ) ) );
    my $victim = $store->read_saved_entry('a');
    my ( $nul, $nul_err ) = do {
        # Perl's own pathname warnings for the NUL the staging
        # posts; the answer and the victim are what is judged.
        local $SIG{__WARN__} = sub { };
        $autosave->( 'dead612', $instruction_for->( "a\0junk612", 'attacker-612' ) );
    };
    ok( $refused_in_words->($nul)
          && ( eval { $store->read_saved_entry('a') } // '' ) eq $victim,
        '612 refuse: a NUL id is refused 4xx in words and the standing page a stands byte for byte, never overwritten under a lying ack' )
      or diag $nul ? "answered $nul->[0]: " . substr( $nul->[2], 0, 200 ) : "died: $nul_err";

    SKIP: {
        skip 'node is not available on this machine', 68 if !command_in_path('node');

        my $decoded_attr = sub {
            my ($value) = @_;
            return '' if !defined $value;
            $value =~ s/&lt;/</g;
            $value =~ s/&gt;/>/g;
            $value =~ s/&quot;/"/g;
            $value =~ s/&#39;/'/g;
            $value =~ s/&amp;/&/g;
            return $value;
        };
        my $capture = sub {
            my ( $id, $scenario, $extra ) = @_;
            my ($edit) = $request->( path => "/app/$id/edit" );
            my $edit_html = $edit ? $edit->[2] : '';
            my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
            $page_script //= '';
            if ( !( $extra || {} )->{real_blocks} ) {
                $page_script =~ s/^ddSource\.value = .*;$//m;
                $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
            }
            my ( $form_attrs, $form_html ) =
              $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            $form_attrs //= '';
            $form_html  //= '';
            my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
            my ($play_attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
            my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
            my @inputs;
            while ( $form_html =~ /<input([^>]*)>/g ) {
                my $attrs = $1;
                my %input = map { $_ => $decoded_attr->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
                push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
            }
            my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                scenarios    => [$scenario],
                has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                play_url     => $decoded_attr->($play_url),
                form_action  => $decoded_attr->($form_action),
                inputs       => \@inputs,
                %{ $extra || {} },
            } );
            my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
        };
        my $carriers = sub {
            my ($f) = @_;
            return sort { ( $a->{n} // 0 ) <=> ( $b->{n} // 0 ) }
              ( @{ $f->{fetches} || [] }, @{ $f->{beacons} || [] }, @{ $f->{submits} || [] } );
        };
        my $carries = sub {
            my ( $record, $marker ) = @_;
            return ( $record->{instruction} // '' ) =~ /\Q$marker\E/
              || ( $record->{body} // '' ) =~ /\Q$marker\E/;
        };
        my $after = sub {
            my ( $f, $first, $marker ) = @_;
            my ($standing) = grep { $carries->( $_, $first ) } $carriers->($f);
            return grep { $standing && ( $_->{n} // 0 ) > ( $standing->{n} // 0 )
                  && $carries->( $_, $marker ) && ( $_->{accepted} // 1 ) } $carriers->($f);
        };
        my $warned = sub {
            my ($f) = @_;
            return grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' } @{ $f->{beforeunload} || [] };
        };
        my $opened = sub {
            my ($f) = @_;
            return @{ $f->{navigations} || [] }
              || grep { ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} || [] };
        };
        # A form submit is a navigation the bridge never saw; the
        # browser would post it, so it is replayed whole before
        # the disk is judged, and an honest submit fix stands.
        my $replay_submits = sub {
            my ($f) = @_;
            for my $submit ( @{ $f->{submits} || [] } ) {
                my $destination = $submit->{action} // '';
                $destination =~ s{\Ahttps?://[^/]+}{};
                my ( $path, $query ) = split /\?/, $destination, 2;
                $request->(
                    path   => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method => 'POST',
                    body   => join '&',
                    map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                      sort keys %{ $submit->{fields} || {} },
                );
            }
        };
        my $summary = sub {
            my ($f) = @_;
            return JSON::PP->new->encode( {
                fetches => [ map { +{ n => $_->{n}, accepted => $_->{accepted}, outcome => $_->{outcome},
                        answerStatus => $_->{answerStatus}, mode => $_->{mode} } } @{ $f->{fetches} || [] } ],
                beacons      => [ map { +{ n => $_->{n}, accepted => $_->{accepted} } } @{ $f->{beacons} || [] } ],
                submits      => [ map { +{ n => $_->{n}, mode => $_->{mode}, action => $_->{action} } } @{ $f->{submits} || [] } ],
                navigations  => $f->{navigations},
                beforeunload => $f->{beforeunload},
                alerts       => $f->{alerts},
                errors       => $f->{errors},
            } );
        };
        my $stage = sub {
            my ( $id, $scenario, $a, $b, $extra ) = @_;
            $store->save_page(
                Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( $id, 'old-612' ) ) );
            return $capture->( $id, $scenario, {
                instruction_a => $instruction_for->( $id, $a ),
                instruction_b => $instruction_for->( $id, $b ),
                %{ $extra || {} },
            } );
        };

        # The disk is not judged here, plainly: the slow submit
        # and a closing carrier race on the wire, and no order
        # this vm replays them in proves the browser's. A carrier
        # for the revert, a warning, or an editor the submit
        # locked are what silence is judged against.
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction_for->( 'navrevert612', 'nav-a-612' ) ) );
        my ( $nav, $nav_err ) = $capture->( 'navrevert612', 'revert_during_submit_navigation', {
            loaded_instruction => $instruction_for->( 'navrevert612', 'nav-a-612' ),
            instruction_a      => $instruction_for->( 'navrevert612', 'nav-a-612' ),
            instruction_b      => $instruction_for->( 'navrevert612', 'nav-b-612' ),
        } );
        ok( $nav->{locked} || $warned->($nav) || $after->( $nav, 'nav-b-612', 'nav-a-612' ),
            '612 navigation: a revert typed back while the Play submit navigates slowly leaves on an accepted carrier or is warned on close, never closed in silence for the submit to resurrect' )
          or diag "$nav_err; " . $summary->($nav);

        my ( $five, $five_err ) = $stage->( 'fiveplay612', 'stored_500_revert_play', 'five-a-612', 'five-b-612' );
        my @five_a = $after->( $five, 'five-b-612', 'five-a-612' );
        $replay_submits->($five);
        my $five_disk = eval { $store->read_saved_entry('fiveplay612') } // '';
        ok( @five_a && $five_disk =~ /five-a-612/ && $five_disk !~ /five-b-612/ && $opened->($five),
            '612 5xx: a revert after a write stored whole and answered 500 leaves on an accepted carrier before the render, and the disk stands reverted, never a bare navigation over the text the 500 stored' )
          or diag "$five_err; " . $summary->($five) . '; disk holds ' . ( $five_disk =~ /five-b-612/ ? 'B' : $five_disk =~ /five-a-612/ ? 'A' : 'neither' );

        my ( $shut, $shut_err ) = $stage->( 'fiveclose612', 'stored_500_revert_close', 'shut-a-612', 'shut-b-612' );
        my @shut_a = $after->( $shut, 'shut-b-612', 'shut-a-612' );
        $replay_submits->($shut);
        my $shut_disk = eval { $store->read_saved_entry('fiveclose612') } // '';
        ok( $warned->($shut) || ( @shut_a && $shut_disk =~ /shut-a-612/ && $shut_disk !~ /shut-b-612/ ),
            '612 5xx: the same revert on close is warned or leaves on an accepted carrier with the disk reverted, never dropped as already saved' )
          or diag "$shut_err; " . $summary->($shut) . '; disk holds ' . ( $shut_disk =~ /shut-b-612/ ? 'B' : $shut_disk =~ /shut-a-612/ ? 'A' : 'neither' );

        my ( $four, $four_err ) = $stage->( 'four612', 'refused_409_revert_play', 'four-a-612', 'four-b-612' );
        $replay_submits->($four);
        my $four_disk = eval { $store->read_saved_entry('four612') } // '';
        ok( $four_disk =~ /four-a-612/ && $four_disk !~ /four-b-612/ && $opened->($four),
            '612 4xx: a revert after an explicit 409 refusal, nothing stored, still opens the render over the reverted page, the control beside the 5xx' )
          or diag "$four_err; " . $summary->($four) . '; disk holds ' . ( $four_disk =~ /four-b-612/ ? 'B' : $four_disk =~ /four-a-612/ ? 'A' : 'neither' );

        # The skill page as the standing cells stage it, an
        # installed skill shipping its own dashboards folder, and
        # loaded with its disk bytes whole. The 409 is the real
        # app's, bridged live; nobody typed, so no alert is owed.
        my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skilldead612', 'dashboards' );
        make_path($skill_dir);
        my $skill_file = File::Spec->catfile( $skill_dir, 'page612' );
        open my $sfh, '>', $skill_file or die "write $skill_file: $!";
        print {$sfh} $instruction_for->( 'skilldead612/page612', 'skill-dead-612' );
        close $sfh or die "close $skill_file: $!";
        my ( $skill, $skill_err ) = $capture->( 'skilldead612/page612', 'unedited_play_bfcache_blur', {
            loaded_instruction => $instruction_for->( 'skilldead612/page612', 'skill-dead-612' ),
        } );
        ok( !@{ $skill->{alerts} || [] } && !@{ $skill->{errors} || [] },
            '612 skill: an unedited skill page Played, restored from the cache and blurred alerts nothing, no Save failed over a 409 for an edit nobody made' )
          or diag "$skill_err; " . $summary->($skill);

        # The marker is whatever Play itself added, derived as the
        # standing cells derive it, no spelling named here, and
        # unconditional: an empty marker reds every marker cell
        # below, this one, the empty segment and the middle alike.
        # Between
        # two ordinary parameters the internal strip dropped it and
        # folded the second parameter into the first one's value.
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'markdead612', 'mark-612' ) ) );
        my ($played_mark) = $capture->( 'markdead612', 'capture_autosave_then_play',
            { instruction => $instruction_for->( 'markdead612', 'mark-612' ) } );
        my $navigation = @{ $played_mark->{navigations} || [] } ? $played_mark->{navigations}[-1] : '';
        my ( undef, $marker_query ) = split /\?/, $navigation, 2;
        $marker_query //= '';
        {
            my @keys = map { ( split /=/, $_, 2 )[0] } split /&/, $marker_query;
            my ( $semi, $semi_err ) =
              $request->( path => '/app/jumpdead612', query => "a=1;$marker_query;b=2" );
            my $semi_location = $semi ? ( $semi->[3]{Location} // '' ) : '';
            ok( $marker_query ne '' && !@{ $played_mark->{errors} || [] }
                  && $semi && $semi->[0] == 302
                  && $semi_location =~ /[?&;]a=1(?:[&;]|\z)/
                  && $semi_location =~ /[?&;]b=2(?:[&;]|\z)/
                  && !( grep { $semi_location =~ /[?&;]\Q$_\E(?:=|[&;]|\z)/ } @keys ),
                '612 marker: a semicolon marker between two ordinary parameters through an internal bookmark is dropped and both parameters stand as their own pairs, the second never swallowed into the first' )
              or diag "query a=1;$marker_query;b=2 location $semi_location $semi_err";
        }

        # Hostile read, the next round, every fault proven before
        # it was pinned. Client: an edit the page itself makes,
        # ddAddSection and the Tab insert, no input event anywhere,
        # closed while focused in silence behind the dirty gate; a
        # warned close cancelled while a slow Play navigation
        # stands, the large newer edit saving nothing at all and
        # no closing carrier ever able to take it; Enter over a
        # newer edit during that navigation posting a second
        # submit in render mode; a write stored whole and answered
        # at a 404 a 302 led to read as an explicit refusal, the
        # revert dropped; and a well-formed acknowledgement naming
        # a different page accepted as saved. The real ack for the
        # page asked stands green beside them. Synthetic answers
        # are the labelled fault injections only, the redirected
        # 404 over a bridged write and the wrong-id ack.
        for my $case (
            [ 'progadd612', 'programmatic_add_section_close',
                'ddAddSection, as the section links call it' ],
            [ 'progtab612', 'programmatic_tab_close',
                'the Tab insert, ddInsertBlockAfter as the keydown calls it' ],
          )
        {
            my ( $id, $scenario, $label ) = @$case;
            my $loaded = $instruction_for->( $id, 'prog-old-612' );
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction($loaded) );
            my ( $f, $err ) = $capture->( $id, $scenario, { loaded_instruction => $loaded } );
            my $composed = $f->{composed} // '';
            ok( $composed ne '' && $composed ne $loaded
                  && ( $warned->($f)
                    || grep { ( $_->{accepted} // 1 ) && ( $_->{instruction} // '' ) eq $composed }
                        $carriers->($f) ),
                "612 programmatic: $label, no input event anywhere, closed while focused leaves on an accepted carrier whole or is warned, never silent behind the dirty gate" )
              or diag "$err; composed [$composed]; " . $summary->($f);
        }

        my ( $navlarge, $navlarge_err ) = $stage->(
            'navlarge612', 'warned_cancelled_during_navigation', 'navlarge-a-612', 'navlarge-b-612',
            { instruction_large =>
                  $instruction_for->( 'navlarge612', 'large-nav-612 ' . ( 'x' x 80000 ) ) } );
        ok( $navlarge->{locked} || $after->( $navlarge, 'navlarge-b-612', 'large-nav-612' ),
            '612 navigation: a warned close cancelled while the Play submit navigates slowly saves the large newer edit while the page stands, never nothing at all under a beacon quota that would refuse it whole' )
          or diag "$navlarge_err; " . $summary->($navlarge);

        my ( $enternav, $enternav_err ) = $stage->(
            'enternav612', 'enter_newer_during_navigation', 'enternav-a-612', 'enternav-b-612',
            { instruction_c => $instruction_for->( 'enternav612', 'enternav-c-612' ) } );
        my @render_submits = grep { ( $_->{mode} // '' ) eq 'render' } @{ $enternav->{submits} || [] };
        ok( $enternav->{locked}
              || ( @render_submits <= 1
                && ( $warned->($enternav)
                    || $after->( $enternav, 'enternav-b-612', 'enternav-c-612' ) ) ),
            '612 enter: Enter over a newer edit during a slow Play navigation posts no second render submit, and the newer edit is carried out or warned on close' )
          or diag "$enternav_err; " . $summary->($enternav);

        my ( $gone, $gone_err ) =
          $stage->( 'gone612page', 'redirected_404_revert_play', 'gone-a-612', 'gone-b-612' );
        my @gone_a = $after->( $gone, 'gone-b-612', 'gone-a-612' );
        $replay_submits->($gone);
        my $gone_disk = eval { $store->read_saved_entry('gone612page') } // '';
        ok( @gone_a && $gone_disk =~ /gone-a-612/ && $gone_disk !~ /gone-b-612/ && $opened->($gone),
            '612 redirect: a revert after a write stored whole and answered at a 404 a 302 led to leaves on an accepted carrier before the render, and the disk stands reverted, a redirected 4xx never a refusal' )
          or diag "$gone_err; " . $summary->($gone) . '; disk holds '
          . ( $gone_disk =~ /gone-b-612/ ? 'B' : $gone_disk =~ /gone-a-612/ ? 'A' : 'neither' );

        my ( $wrong, $wrong_err ) =
          $stage->( 'ackid612', 'wrong_id_ack_then_play', 'ackid-a-612', 'ackid-b-612' );
        $replay_submits->($wrong);
        my $wrong_disk = eval { $store->read_saved_entry('ackid612') } // '';
        { local $TODO = 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding';
        ok( $wrong_disk =~ /ackid-b-612/ && $opened->($wrong)
              && !( grep { /elsewhere612/ } @{ $wrong->{navigations} || [] } ),
            '612 ack: a well-formed acknowledgement naming a different page, id and play_url alike, marks nothing saved, Play posts the standing edit whole and never opens the page the ack named' )
          or diag "$wrong_err; " . $summary->($wrong) . '; disk holds '
          . ( $wrong_disk =~ /ackid-b-612/ ? 'B' : 'not B' ); }

        my ( $right, $right_err ) = $stage->(
            'ackright612', 'capture_autosave_then_play', 'ackright-a-612', 'ackright-b-612',
            { instruction => $instruction_for->( 'ackright612', 'ackright-b-612' ) } );
        $replay_submits->($right);
        my $right_disk = eval { $store->read_saved_entry('ackright612') } // '';
        ok( $right_disk =~ /ackright-b-612/ && $opened->($right),
            '612 ack: the real acknowledgement for the page asked still saves and opens the render, the control beside the wrong id' )
          or diag "$right_err; " . $summary->($right);

        # The empty segment is the user's too: filter=a;;b is one
        # value with an empty segment in it, and the marker strip
        # dropped that segment in either order. The marker is the
        # one Play itself added above, no spelling named here.
        for my $case (
            [ "filter=a;;b;$marker_query", 'ordinary first' ],
            [ "$marker_query;filter=a;;b", 'marker first' ],
          )
        {
            my @marker_keys = map { ( split /=/, $_, 2 )[0] } split /&/, $marker_query;
            my ( $semi, $semi_err ) = do {
                # The strip's own uninitialized warnings over the
                # empty segment; the Location is what is judged.
                local $SIG{__WARN__} = sub { };
                $request->( path => '/app/jumpdead612', query => $case->[0] );
            };
            my $semi_location = $semi ? ( $semi->[3]{Location} // '' ) : '';
            my ($semi_query) = $semi_location =~ /\?(.*)\z/;
            my %semi_params = map { my ( $k, $v ) = split /=/, $_, 2; $k => ( $v // '' ) }
              split /&/, ( $semi_query // '' );
            ok( $marker_query ne '' && !@{ $played_mark->{errors} || [] }
                  && $semi && $semi->[0] == 302
                  && uri_unescape( $semi_params{filter} // '' ) eq 'a;;b'
                  && !( grep { exists $semi_params{$_} } @marker_keys ),
                "612 marker: an empty semicolon segment through an internal bookmark, $case->[1], stands whole as filter a;;b and the marker alone is dropped" )
              or diag "query $case->[0] location $semi_location $semi_err";
        }

        # Hostile read, the slow GET navigation. A acked, Play a
        # bare GET, beforeunload already fired clean, the page
        # still standing: the submitted text was judged pending
        # for good, so a newer edit acked over the navigation
        # changed nothing the page believed - a revert to the
        # submitted text closed in silence over the newer disk,
        # the acked newer text itself was unsaved for ever and
        # posted again on Enter and again on close, and a large
        # newer edit blurred or Saved left nothing at all while
        # the page stood, no closing carrier able to take it.
        # Beside them: duplicate modern BOOKMARK headers, the
        # server taking the last and the page expecting the
        # first, so a stored save alerted and stayed unsaved; a
        # clean Save over an unknown section posting a canonical
        # rewrite of a page nobody touched; and the marker in
        # the middle of a semicolon value. Outcome only, the real
        # app answering through the bridge.
        my ( $getnav, $getnav_err ) =
          $stage->( 'getnav612', 'nav_acked_newer_revert_close', 'getnav-a-612', 'getnav-b-612' );
        my @getnav_a = $after->( $getnav, 'getnav-b-612', 'getnav-a-612' );
        $replay_submits->($getnav);
        my $getnav_disk = eval { $store->read_saved_entry('getnav612') } // '';
        ok( $getnav->{locked} || $warned->($getnav)
              || ( @getnav_a && $getnav_disk =~ /getnav-a-612/ && $getnav_disk !~ /getnav-b-612/ ),
            '612 navigation: a revert to the submitted text after a newer edit was acked over a slow Play GET leaves on an accepted carrier after the newer, disk reverted, or is warned or locked, never closed in silence over the newer page' )
          or diag "$getnav_err; " . $summary->($getnav) . '; disk holds '
          . ( $getnav_disk =~ /getnav-b-612/ ? 'B' : $getnav_disk =~ /getnav-a-612/ ? 'A' : 'neither' );

        my ( $again, $again_err ) =
          $stage->( 'getagain612', 'nav_acked_newer_again', 'again-a-612', 'again-b-612' );
        my @again_b = grep { $carries->( $_, 'again-b-612' ) } $carriers->($again);
        ok( $again->{locked} || ( @again_b == 1 && !$warned->($again) ),
            '612 navigation: a newer edit acked over a slow Play GET, Enter again and close, leaves exactly one carrier for it and no warning, never unsaved for ever beside the submitted text' )
          or diag "$again_err; carriers for B " . scalar(@again_b) . '; ' . $summary->($again);

        for my $case ( [ 'nav_large_blur', 'blurred only' ], [ 'nav_large_save', 'Saved by click' ] ) {
            my ( $scenario, $label ) = @$case;
            my $id = $scenario eq 'nav_large_blur' ? 'getlarge612' : 'getsavelarge612';
            my ( $f, $err ) = $stage->( $id, $scenario, "$id-a-612", "$id-b-612",
                { instruction_large => $instruction_for->( $id, "large-$id-612 " . ( 'x' x 80000 ) ) } );
            ok( $f->{locked}
                  || ( grep { ( $_->{accepted} // 1 ) && $carries->( $_, "large-$id-612" )
                        && ( ( $_->{bytes} // 0 ) > 65536 || length( $_->{instruction} // '' ) > 65536 ) }
                      $carriers->($f) ),
                "612 navigation: a large newer edit during a slow Play GET, $label, leaves whole on an accepted carrier while the page stands or the editor is locked, its beforeunload long since fired" )
              or diag "$err; " . $summary->($f);
        }

        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction_for->( 'dupmark612', 'dup-old-612' ) ) );
        my $dup_before = $store->read_saved_entry('dupmark612');
        my ( $dup, $dup_err ) = $capture->( 'dupmark612', 'duplicate_modern_bookmark_close', {
            instruction => "=== TITLE ===\nPin612\n=== BOOKMARK ===\nfirstdup612\n"
              . "=== BOOKMARK ===\ndupmark612\n=== HTML ===\n<p>dup-new-612</p>\n",
        } );
        my ($dup_first) = $carriers->($dup);
        my $dup_disk = eval { $store->read_saved_entry('dupmark612') } // '';
        ok( ( $dup_first && ( $dup_first->{answerStatus} // 0 ) >= 400
                && ( $dup_first->{answerStatus} // 0 ) < 500 && $dup_disk eq $dup_before )
              || ( !@{ $dup->{alerts} || [] } && @{ [ $carriers->($dup) ] } == 1
                && $dup_disk =~ /dup-new-612/ ),
            '612 bookmark: duplicate modern BOOKMARK headers save accepted with no alert and no second carrier on close, page and server naming the same page, or are refused 4xx with the previous bookmark whole' )
          or diag "$dup_err; " . $summary->($dup);

        # Nobody touched it: the disk bytes loaded whole, an
        # unknown section and all, then Save. A canonical rewrite
        # drops what the parser never knew.
        my $clean_text = "TITLE: Pin612\n$sep\nBOOKMARK: clean612\n$sep\n"
          . "FUTURE612: keep-me-612\n$sep\nHTML: <p>clean-612</p>\n";
        $stand->( 'clean612', $clean_text );
        my ( $clean, $clean_err ) =
          $capture->( 'clean612', 'clean_save_unknown', { loaded_instruction => $clean_text } );
        $replay_submits->($clean);
        ok( !@{ [ $carriers->($clean) ] }
              || ( eval { $store->read_saved_entry('clean612') } // '' ) eq $clean_text,
            '612 clean: Save over a page nobody touched, unknown section and all, posts nothing or leaves the disk byte for byte, never a canonical rewrite for nothing' )
          or diag "$clean_err; " . $summary->($clean);

        # Play over the same untouched page posted the canonical
        # rewrite the clean Save was just forbidden: opened, and
        # either no instruction carrier at all or the disk byte
        # for byte, unknown section and all.
        my $cleanplay_text = "TITLE: Pin612\n$sep\nBOOKMARK: cleanplay612\n$sep\n"
          . "FUTURE612: keep-me-612\n$sep\nHTML: <p>cleanplay-612</p>\n";
        $stand->( 'cleanplay612', $cleanplay_text );
        my ( $cleanplay, $cleanplay_err ) = $capture->( 'cleanplay612', 'clean_play_unknown',
            { loaded_instruction => $cleanplay_text } );
        $replay_submits->($cleanplay);
        { local $TODO = 'pre-existing on master, ruled out of 612 by Ryan 18 Dec 2026: follow-up ticket for non-ASCII editor source, clean Play rewrite and encoded internal bookmarks, to be raised by Ryan';
        ok( $opened->($cleanplay)
              && ( !@{ [ $carriers->($cleanplay) ] }
                || ( eval { $store->read_saved_entry('cleanplay612') } // '' ) eq $cleanplay_text ),
            '612 clean: Play over a loaded page nobody touched, unknown section and all, opens the render and posts no instruction carrier or leaves the disk byte for byte, never a canonical rewrite for nothing' )
          or diag "$cleanplay_err; " . $summary->($cleanplay); }

        # The restore forgot the ack the GET stood on, so a blur
        # and a close with no new input posted the acked text
        # again. One carrier in the whole scenario, the acked one.
        my ( $bfack, $bfack_err ) =
          $stage->( 'bfack612', 'acked_get_bfcache_blur_close', 'bfack-a-612', 'bfack-b-612' );
        ok( @{ [ $carriers->($bfack) ] } == 1 && $opened->($bfack),
            '612 bfcache: an acked edit Played by bare GET, frozen, restored, blurred and closed with no new input leaves exactly one carrier in the whole scenario, the restore never forgetting the ack' )
          or diag "$bfack_err; carriers " . scalar @{ [ $carriers->($bfack) ] } . '; ' . $summary->($bfack);

        for my $case ( [ 'postnav_large_blur', 'blurred only' ], [ 'postnav_large_save', 'Saved by click' ] ) {
            my ( $scenario, $label ) = @$case;
            my $id = $scenario eq 'postnav_large_blur' ? 'postlarge612' : 'postsavelarge612';
            my ( $f, $err ) = $stage->( $id, $scenario, "$id-a-612", "$id-b-612",
                { instruction_large => $instruction_for->( $id, "large-$id-612 " . ( 'x' x 80000 ) ) } );
            ok( $f->{locked}
                  || ( grep { ( $_->{accepted} // 1 ) && $carries->( $_, "large-$id-612" )
                        && ( ( $_->{bytes} // 0 ) > 65536 || length( $_->{instruction} // '' ) > 65536 ) }
                      $carriers->($f) ),
                "612 navigation: a large newer edit during a slow Play form-submit POST, $label, leaves whole on an accepted carrier while the page stands or the editor is locked, never stranded behind the submitted text" )
              or diag "$err; " . $summary->($f);
        }

        # Hostile read, the ack over a slow form-submit POST. A
        # Played, the navigation standing, B blurred and acked for
        # real - and the unconfirmed submitted text short-circuited
        # the ack for good: B unsaved for ever and posted again, a
        # revert to A exact dropped, queued faces the same, a large
        # acked B warned over. The cache twin guards the other
        # side: a restore still forgets the unconfirmed submit, so
        # A typed back leaves honestly. Beside them Play pressed
        # again over a large newer edit, consuming the press and
        # stranding it on a blur away from Play, and Save unable to
        # supersede a waiting Play over the same text. No carrier
        # is forbidden at that second click: saving there is an
        # honest fix, so only the outcome is judged.
        my ( $pagain, $pagain_err ) =
          $stage->( 'pagain612', 'post_ack_reblur_close', 'pagain-a-612', 'pagain-b-612' );
        my @pagain_all = $carriers->($pagain);
        ok( $pagain->{locked}
              || ( @pagain_all == 2
                && ( grep { $carries->( $_, 'pagain-a-612' ) } @pagain_all ) == 1
                && ( grep { $carries->( $_, 'pagain-b-612' ) } @pagain_all ) == 1 ),
            '612 navigation: an edit acked over a slow Play form-submit POST, re-blurred and closed with no new input, leaves exactly the submit and one carrier for the acked text, never unsaved for ever beside the submitted text' )
          or diag "$pagain_err; carriers " . scalar(@pagain_all) . '; ' . $summary->($pagain);

        for my $case (
            [ 'prev612', 'post_ack_revert_close',
                'a revert to the submitted text exact after a newer edit was acked over a slow Play POST, blurred and closed' ],
            [ 'pheldrev612', 'post_held_queued_revert',
                'the same revert queued while the newer edit stands held, the ack then landing' ],
            [ 'pbf612', 'post_ack_bfcache_revert',
                'the cache twin, frozen and restored over the ack, the submitted text typed back' ],
          )
        {
            my ( $id, $scenario, $label ) = @$case;
            my ( $f, $err ) = $stage->( $id, $scenario, "$id-a-612", "$id-b-612" );
            ok( $f->{locked} || $after->( $f, "$id-b-612", "$id-a-612" ),
                "612 navigation: $label, leaves on an accepted carrier after the newer text, the unconfirmed submit never believed over the ack" )
              or diag "$err; " . $summary->($f);
        }

        my ( $pheld, $pheld_err ) =
          $stage->( 'pheld612', 'post_held_queued_blur', 'pheld-a-612', 'pheld-b-612' );
        my @pheld_b = grep { $carries->( $_, 'pheld-b-612' ) } $carriers->($pheld);
        ok( $pheld->{locked} || @pheld_b == 1,
            '612 navigation: a blur queued while the newer edit stands held over a slow Play POST, the ack then landing, leaves exactly one carrier for it, never a second copy of what the server just confirmed' )
          or diag "$pheld_err; carriers for B " . scalar(@pheld_b) . '; ' . $summary->($pheld);

        my ( $plarge, $plarge_err ) = $stage->(
            'plargeack612', 'post_ack_large_beforeunload', 'plargeack-a-612', 'plargeack-b-612',
            { instruction_large =>
                  $instruction_for->( 'plargeack612', 'large-plargeack-612 ' . ( 'x' x 80000 ) ) } );
        my @plarge_b = grep { $carries->( $_, 'large-plargeack-612' ) } $carriers->($plarge);
        ok( $plarge->{locked} || ( @plarge_b == 1 && !$warned->($plarge) ),
            '612 navigation: a large edit acked whole over a slow Play POST closes with no warning and no second fetch, the ack believed however large the text' )
          or diag "$plarge_err; carriers for large " . scalar(@plarge_b) . '; ' . $summary->($plarge);

        my ( $pplay, $pplay_err ) = $stage->(
            'pplay612', 'post_play_again_large', 'pplay-a-612', 'pplay-b-612',
            { instruction_large =>
                  $instruction_for->( 'pplay612', 'large-pplay-612 ' . ( 'x' x 70000 ) ) } );
        my @pplay_b = grep { ( $_->{accepted} // 1 ) && $carries->( $_, 'large-pplay-612' )
              && ( ( $_->{bytes} // 0 ) > 65536 || length( $_->{instruction} // '' ) > 65536 ) }
          $carriers->($pplay);
        ok( $pplay->{locked} || @pplay_b == 1,
            '612 navigation: Play pressed again over a large newer edit during a slow Play POST, then blurred away from Play itself, leaves the large text whole on exactly one accepted carrier while the page stands, the press never consumed for nothing' )
          or diag "$pplay_err; carriers at click " . ( $pplay->{carriersAtClick} // 'none' )
          . '; ' . $summary->($pplay);

        my ( $ssup, $ssup_err ) =
          $stage->( 'ssup612', 'save_supersedes_waiting_play', 'ssup-a-612', 'ssup-b-612' );
        ok( ( grep { $carries->( $_, 'ssup-a-612' ) && ( $_->{accepted} // 1 ) } $carriers->($ssup) )
              && !@{ $ssup->{navigations} || [] }
              && !( grep { ( $_->{mode} // '' ) eq 'render' } @{ $ssup->{submits} || [] } ),
            '612 intent: Save pressed after a Play waiting on the held flight, same text, is the latest intent - the ack lands and nothing renders or navigates, the twin of Play superseding a waiting Save' )
          or diag "$ssup_err; " . $summary->($ssup);

        # Hostile read, the ack erasing the cache doubt and the
        # deferred edit with no timer. An ack over a slow submit
        # cleared the submitted text whole, so a submit landing
        # after that ack - the disk back at A, the page believing
        # B - left the restore doubting nothing: Play with no new
        # input opened a bare GET over A, and a blur and a close
        # carried nothing at all. Beside them Play again deferring
        # a large edit with no timer standing: unfocused, no blur
        # away from Play ever comes; held behind a flight, the ack
        # drained only what was queued, never what was deferred.
        # The late submit is bridged in the vm in its own captured
        # fields, so the disk at A is the real app's doing; only
        # submits standing after it are replayed here, never the
        # late one a second time. A page that never submitted a
        # form at all has no unconfirmed carrier to doubt, and an
        # editor the submit locked typed nothing over it.
        my $replay_after = sub {
            my ( $f, $seq ) = @_;
            for my $submit ( grep { ( $_->{n} // 0 ) > ( $seq // 0 ) } @{ $f->{submits} || [] } ) {
                my $destination = $submit->{action} // '';
                $destination =~ s{\Ahttps?://[^/]+}{};
                my ( $path, $query ) = split /\?/, $destination, 2;
                $request->(
                    path   => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method => 'POST',
                    body   => join '&',
                    map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                      sort keys %{ $submit->{fields} || {} },
                );
            }
        };
        for my $case (
            [ 'bfdoubt612', 'late_submit_bfcache_play',
                'Play with no new input re-carries the acked text and opens the render over it, never a bare GET over the late submit' ],
            [ 'bfdoubtb612', 'late_submit_bfcache_blur',
                'a focus, a blur and a close with no new input re-carry the acked text whole, never nothing over the late submit' ],
          )
        {
            my ( $id, $scenario, $label ) = @$case;
            my ( $f, $err ) = $stage->( $id, $scenario, "$id-a-612", "$id-b-612" );
            my @recarried = grep { ( $_->{n} // 0 ) > ( $f->{seqBeforePagehide} // 0 )
                  && ( $_->{accepted} // 1 ) && $carries->( $_, "$id-b-612" ) } $carriers->($f);
            $replay_after->( $f, $f->{seqBeforePagehide} );
            my $disk = eval { $store->read_saved_entry($id) } // '';
            my $opened_new = $scenario ne 'late_submit_bfcache_play'
              || @{ $f->{navigations} || [] } > ( $f->{navsBeforeFinal} // 0 )
              || grep { ( $_->{n} // 0 ) > ( $f->{seqBeforePagehide} // 0 )
                  && ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} || [] };
            ok( $f->{locked} || !$f->{hadSubmit}
                  || ( @recarried && $opened_new
                    && $disk =~ /\Q$id-b-612\E/ && $disk !~ /\Q$id-a-612\E/ ),
                "612 bfcache: a submit landing after the ack over it, disk back at the submitted text, frozen and restored - $label, or the editor stood locked" )
              or diag "$err; late status " . ( $f->{lateStatus} // 'none' )
              . '; re-carried ' . scalar(@recarried) . '; disk holds '
              . ( $disk =~ /\Q$id-b-612\E/ ? 'B' : $disk =~ /\Q$id-a-612\E/ ? 'A' : 'neither' )
              . '; ' . $summary->($f);
        }

        my ( $unf, $unf_err ) = $stage->(
            'unfplay612', 'unfocused_play_again_large', 'unfplay-a-612', 'unfplay-b-612',
            { instruction_large =>
                  $instruction_for->( 'unfplay612', 'large-unfplay-612 ' . ( 'x' x 70000 ) ) } );
        ok( $unf->{locked}
              || ( grep { ( $_->{accepted} // 1 ) && $carries->( $_, 'large-unfplay-612' )
                    && ( ( $_->{bytes} // 0 ) > 65536 || length( $_->{instruction} // '' ) > 65536 ) }
                  $carriers->($unf) ),
            '612 navigation: Play again over a large newer edit with no focus on the button, relatedTarget null and the body holding focus, leaves the large text whole on an accepted carrier while the page stands, before any pagehide, the deferred edit never stranded with no timer and no blur to come' )
          or diag "$unf_err; " . $summary->($unf);

        my ( $flt, $flt_err ) = $stage->(
            'fltdefer612', 'flight_deferred_large', 'fltdefer-a-612', 'fltdefer-b-612',
            { instruction_large =>
                  $instruction_for->( 'fltdefer612', 'large-fltdefer-612 ' . ( 'x' x 70000 ) ) } );
        ok( $flt->{locked}
              || ( grep { ( $_->{accepted} // 1 ) && $carries->( $_, 'large-fltdefer-612' )
                    && ( ( $_->{bytes} // 0 ) > 65536 || length( $_->{instruction} // '' ) > 65536 ) }
                  $carriers->($flt) ),
            '612 navigation: a large edit deferred by Play again behind a held flight drains whole on an accepted carrier when that flight is acked, no blur and no new input, never left standing for a closing carrier that cannot take it' )
          or diag "$flt_err; " . $summary->($flt);

        # Hostile read, the doubt and the submitted text outside
        # the cache. The cache cells above let a doubt only a
        # restore judges pass, and the submitted text still
        # answers for the disk alone in three faces: a held
        # keepalive flight beside a revert to it, a flight stored
        # whole and answered 500 beside the same revert, and a
        # small edit deferred behind a flight no blur ever drains.
        # Beside them Play over a slow Save, its large text acked
        # and nothing rendered. The held-flight disk is not judged,
        # plainly: the flight and a closing carrier race on the
        # wire, and no order this vm lands them in proves the
        # browser's, so a carrier standing after the flight or a
        # warning is what silence is judged against there. The
        # lost-answer twin is deterministic and its disk is judged.
        my ( $inert, $inert_err ) =
          $stage->( 'inert612', 'doubt_inert_play_close', 'inert-a-612', 'inert-b-612' );
        $replay_after->( $inert, $inert->{seqBeforeFinal} );
        my $inert_disk = eval { $store->read_saved_entry('inert612') } // '';
        ok( $inert->{locked} || !$inert->{hadSubmit} || $warned->($inert)
              || ( $inert_disk =~ /inert-b-612/ && $inert_disk !~ /inert-a-612/ ),
            '612 doubt: a submit landing after the ack over it, no cache anywhere, Play again with no new input and a close - the acked text stands back on disk or the close is warned, never lost in silence to a doubt only a restore judges' )
          or diag "$inert_err; late status " . ( $inert->{lateStatus} // 'none' )
          . '; disk holds ' . ( $inert_disk =~ /inert-b-612/ ? 'B' : $inert_disk =~ /inert-a-612/ ? 'A' : 'neither' )
          . '; ' . $summary->($inert);

        my ( $held, $held_err ) = $stage->(
            'heldrev612', 'held_revert_to_submitted_close', 'heldrev-a-612', 'heldrev-b-612' );
        ok( $held->{locked} || $warned->($held) || $after->( $held, 'heldrev-b-612', 'heldrev-a-612' ),
            '612 navigation: a revert to the submitted text exact while a keepalive flight of a newer text stands held leaves on an accepted carrier after that flight or is warned on close, never an early return with no warning and no carrier for the flight to resurrect' )
          or diag "$held_err; " . $summary->($held);

        my ( $lost, $lost_err ) = $stage->(
            'lostrev612', 'failed_flight_revert_to_submitted', 'lostrev-a-612', 'lostrev-b-612' );
        $replay_after->( $lost, $lost->{seqAfterSubmit} );
        my $lost_disk = eval { $store->read_saved_entry('lostrev612') } // '';
        ok( $lost->{locked} || !$lost->{hadSubmit} || $warned->($lost)
              || ( $lost_disk =~ /lostrev-a-612/ && $lost_disk !~ /lostrev-b-612/ ),
            '612 5xx: a newer text stored whole and answered 500 over a landed submit, then the submitted text typed back, blurred and closed over - the revert stands back on disk or the close is warned, never judged unsaved nowhere' )
          or diag "$lost_err; disk holds "
          . ( $lost_disk =~ /lostrev-b-612/ ? 'B' : $lost_disk =~ /lostrev-a-612/ ? 'A' : 'neither' )
          . '; ' . $summary->($lost);

        my ( $small, $small_err ) = $stage->(
            'smalldefer612', 'flight_deferred_small', 'smalldefer-a-612', 'smalldefer-b-612',
            { instruction_c => $instruction_for->( 'smalldefer612', 'smalldefer-c-612' ) } );
        my ($small_flight) = grep { $carries->( $_, 'smalldefer-b-612' ) } $carriers->($small);
        $replay_after->( $small, $small_flight ? $small_flight->{n} : 0 );
        my $small_disk = eval { $store->read_saved_entry('smalldefer612') } // '';
        ok( $small->{locked}
              || ( $small_flight && $small_disk =~ /smalldefer-c-612/
                && $small_disk !~ /smalldefer-b-612/ ),
            '612 navigation: a small edit deferred by Play again behind a held flight drains whole to disk when that flight is acked, no blur and no new input, never left standing for a blur that may never come' )
          or diag "$small_err; disk holds "
          . ( $small_disk =~ /smalldefer-c-612/ ? 'C' : $small_disk =~ /smalldefer-b-612/ ? 'B' : 'neither' )
          . '; ' . $summary->($small);

        my ( $intent, $intent_err ) = $stage->(
            'intent612', 'play_over_slow_save_large', 'intent-a-612', 'intent-b-612',
            { instruction_large =>
                  $instruction_for->( 'intent612', 'large-intent-612 ' . ( 'x' x 70000 ) ) } );
        my ($intent_submit) = @{ $intent->{submits} || [] };
        $replay_after->( $intent, $intent_submit ? $intent_submit->{n} : 0 );
        my $intent_disk = eval { $store->read_saved_entry('intent612') } // '';
        ok( $intent->{locked} || !$intent->{hadSubmit}
              || ( $intent_disk =~ /large-intent-612/
                && ( @{ $intent->{navigations} || [] }
                  || grep { ( $_->{n} // 0 ) > ( $intent_submit ? $intent_submit->{n} : 0 )
                      && ( $_->{mode} // '' ) eq 'render' } @{ $intent->{submits} || [] } ) ),
            '612 intent: Play over a large newer edit during a slow Save submit saves it whole and opens the render once it stands acked, never a save alone for a Play press' )
          or diag "$intent_err; disk large " . ( $intent_disk =~ /large-intent-612/ ? 1 : 0 )
          . '; ' . $summary->($intent);


        # Hostile read, the pending render and the doubt in every
        # face but Play's. A lost answer forgot the submitted
        # text without doubting it; the doubt was honoured by
        # Play alone, Save and close (small and large) losing the
        # acked text over a late submit; a small Play over a slow
        # Save deferred with no render standing; a pending render
        # only for unsaved or doubted text left an acked press
        # silent twice over; a cleared editor fell through the
        # force fallback and stranded a render a later blur
        # fired; the queued drain's early return bypassed the
        # failure clear, rendering after the alert where the
        # standing comment says a failure renders nothing; and
        # Enter never superseded a pending render as Save does.
        my $rendered_after = sub {
            my ($f) = @_;
            return @{ $f->{navigations} || [] } > ( $f->{navsBeforeFinal} // 0 )
              || grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 )
                  && ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} || [] };
        };
        my ( $ld, $ld_err ) =
          $stage->( 'lostdoubt612', 'lost_answer_erases_doubt', 'lostdoubt-a-612', 'lostdoubt-b-612' );
        $replay_after->( $ld, $ld->{seqBeforeFinal} );
        my $ld_disk = eval { $store->read_saved_entry('lostdoubt612') } // '';
        ok( $ld->{locked} || !$ld->{hadSubmit} || $warned->($ld)
              || ( $ld_disk =~ /lostdoubt-b-612/ && $ld_disk !~ /lostdoubt-a-612/ ),
            '612 doubt: a newer text stored whole and answered 500, blurred again and acked, the slow submit landing after it, then Play and a close - the acked text stands back on disk or the close is warned, the lost answer never erasing the doubt' )
          or diag "$ld_err; disk holds "
          . ( $ld_disk =~ /lostdoubt-b-612/ ? 'B' : $ld_disk =~ /lostdoubt-a-612/ ? 'A' : 'neither' )
          . '; ' . $summary->($ld);

        for my $case (
            [ 'doubtsave612', 'doubt_save', 'doubtsave-b-612', undef,
                'Save with no new input re-carries the acked text whole and renders nothing, Save being no Play' ],
            [ 'doubtshut612', 'doubt_close_small', 'doubtshut-b-612', undef,
                'a close with no new input re-carries the acked text or is warned' ],
            [ 'doubtlarge612', 'doubt_close_large', 'large-doubtlarge-612',
                { instruction_large =>
                      $instruction_for->( 'doubtlarge612', 'large-doubtlarge-612 ' . ( 'x' x 70000 ) ) },
                'a close over the large acked text is warned or stands it back on disk, no closing carrier able to take it in silence' ],
          )
        {
            my ( $id, $scenario, $marker, $extra, $label ) = @$case;
            my ( $f, $err ) = $stage->( $id, $scenario, "$id-a-612", "$id-b-612", $extra );
            $replay_after->( $f, $f->{seqBeforeFinal} );
            my $disk = eval { $store->read_saved_entry($id) } // '';
            my $whole = $disk =~ /\Q$marker\E/ && $disk !~ /\Q$id-a-612\E/;
            ok( $f->{locked} || !$f->{hadSubmit}
                  || ( $scenario eq 'doubt_save' ? $whole && !$rendered_after->($f)
                    : $warned->($f) || $whole ),
                "612 doubt: a submit landing after the ack over it, disk back at the submitted text - $label, the doubt never Play's alone" )
              or diag "$err; disk marker " . ( $whole ? 1 : 0 ) . '; ' . $summary->($f);
        }

        my ( $sps, $sps_err ) =
          $stage->( 'smallplaysave612', 'play_over_slow_save_small', 'sps-a-612', 'sps-b-612' );
        my ($sps_submit) = @{ $sps->{submits} || [] };
        $replay_after->( $sps, $sps_submit ? $sps_submit->{n} : 0 );
        my $sps_disk = eval { $store->read_saved_entry('smallplaysave612') } // '';
        ok( $sps->{locked} || !$sps->{hadSubmit}
              || ( $sps_disk =~ /sps-b-612/
                && ( @{ $sps->{navigations} || [] }
                  || grep { ( $_->{n} // 0 ) > ( $sps_submit ? $sps_submit->{n} : 0 )
                      && ( $_->{mode} // '' ) eq 'render' } @{ $sps->{submits} || [] } ) ),
            '612 intent: Play over a small newer edit during a slow Save submit, no flight in front of it, then blurred away from Play itself - the text acked and the render opened, never a deferred save with no render standing' )
          or diag "$sps_err; disk B " . ( $sps_disk =~ /sps-b-612/ ? 1 : 0 ) . '; ' . $summary->($sps);

        for my $case (
            [ 'getplay612', 'acked_get_newer_play_again', 'getplay-b-612',
                'a newer edit acked over a slow bare GET, Play again with no new input opens the render' ],
            [ 'backplay612', 'doubted_back_to_submitted_play', 'backplay-a-612',
                'the submitted text typed back and acked over its own doubt, Play opens the render' ],
          )
        {
            my ( $id, $scenario, $marker, $label ) = @$case;
            my ( $f, $err ) = $stage->( $id, $scenario, "$id-a-612", "$id-b-612" );
            $replay_after->( $f, $f->{seqBeforeFinal} );
            my $disk = eval { $store->read_saved_entry($id) } // '';
            ok( $f->{locked} || ( $scenario eq 'doubted_back_to_submitted_play' && !$f->{hadSubmit} )
                  || ( $disk =~ /\Q$marker\E/ && $rendered_after->($f) ),
                "612 intent: $label, never silence because a pending render stands only for unsaved or doubted text" )
              or diag "$err; disk marker " . ( $disk =~ /\Q$marker\E/ ? 1 : 0 ) . '; ' . $summary->($f);
        }

        my ( $clr, $clr_err ) =
          $stage->( 'cleared612', 'cleared_play_later_blur', 'cleared-a-612', 'cleared-b-612' );
        $replay_after->( $clr, $clr->{seqBeforeFinal} );
        my $clr_disk = eval { $store->read_saved_entry('cleared612') } // '';
        ok( $clr->{locked}
              || ( ( ( $clr->{clearedCarriers} // 0 ) || ( $clr->{clearedAlerts} // 0 ) )
                && !$rendered_after->($clr) && $clr_disk =~ /cleared-b-612/ ),
            '612 intent: a cleared editor Played over a slow GET is answered, a carrier or an alert, and strands no render - a later ordinary edit blurred saves whole and navigates nowhere' )
          or diag "$clr_err; cleared carriers " . ( $clr->{clearedCarriers} // 'none' )
          . '; cleared alerts ' . ( $clr->{clearedAlerts} // 'none' )
          . '; disk B ' . ( $clr_disk =~ /cleared-b-612/ ? 1 : 0 ) . '; ' . $summary->($clr);

        my ( $qdf, $qdf_err ) = $stage->(
            'qdfail612', 'queued_drain_after_failure', 'qdfail-a-612', 'qdfail-b-612',
            { instruction_c => $instruction_for->( 'qdfail612', 'qdfail-c-612' ) } );
        my $qdf_disk = eval { $store->read_saved_entry('qdfail612') } // '';
        ok( $qdf->{locked}
              || ( $qdf_disk =~ /qdfail-c-612/ && @{ $qdf->{alerts} || [] }
                && !$rendered_after->($qdf) ),
            '612 intent: a Play flight answered 500 with a newer edit queued behind it - the queued text drains whole to disk, the failure is alerted, and nothing renders after that alert, a failure rendering nothing and stranding no intent' )
          or diag "$qdf_err; disk C " . ( $qdf_disk =~ /qdfail-c-612/ ? 1 : 0 ) . '; ' . $summary->($qdf);

        my ( $ent, $ent_err ) =
          $stage->( 'enterpend612', 'enter_supersedes_pending_render', 'enterpend-a-612', 'enterpend-b-612' );
        my $ent_disk = eval { $store->read_saved_entry('enterpend612') } // '';
        ok( $ent->{locked}
              || ( $ent_disk =~ /enterpend-b-612/ && !$rendered_after->($ent) ),
            '612 intent: Enter in the form after a Play waiting on the held flight, same text, is the latest intent exactly as Save is - the ack lands, the text stands on disk and nothing renders' )
          or diag "$ent_err; disk B " . ( $ent_disk =~ /enterpend-b-612/ ? 1 : 0 ) . '; ' . $summary->($ent);

        # Hostile read, the lock that locked one class. The served
        # page builds a title input (a title area over two lines)
        # beside the instruction editors, and the harness stub
        # spelled the title inside an editor, so locked answered
        # true while the real title took typing whole. These cells
        # keep the served load lines and no stub block, locked is
        # judged over every editable field, and the state machine
        # behind the leak is driven through the title itself: a
        # lock over every field passes each one honestly, and so
        # does a machine that answers the typing right. Tab and
        # the rail are judged only where a lock stands at all.
        my $real = sub {
            my ( $id, $scenario, $raw ) = @_;
            if ( defined $raw ) { $stand->( $id, $raw ) }
            else {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $id, 'old-612' ) ) );
            }
            return $capture->( $id, $scenario, {
                real_blocks => 1,
                marker_a    => "$id-a-612",
                marker_b    => "$id-b-612",
            } );
        };
        # AC1, the headline end to end (Maya: missing). The
        # standing cells each left a half unjudged - a stub block
        # carrying a TITLE, the render read as a mode string and
        # never followed, the disk never judged; capture_play
        # nested and mechanism-biased; the main path blurred
        # first, the bug window gone. Here an ordinary page, the
        # served script building its own blocks, the HTML editor
        # typed in with no blur and no advance, Play in the full
        # pointer order, and the outcome resolved without naming
        # a mechanism: exactly one carrier of the new text, a
        # form submit replayed once whole as the browser would
        # post it, a fetch or beacon already bridged to the real
        # app and never replayed, its one navigation followed,
        # redirects and all, to the page the user lands on.
        {
            my $id  = 'headline612';
            my $new = 'headline612-a-612';
            $stand->( $id, $instruction_for->( $id, 'old-612' ) );
            my ($edit) = $request->( path => "/app/$id/edit" );
            my ( $f, $err ) = $real->( $id, 'headline_type_then_play',
                $instruction_for->( $id, 'old-612' ) );
            ok( $edit && $edit->[0] == 200 && $f->{headlineFound} && $f->{headlineOld}
                  && !@{ $f->{errors} || [] },
                '612 headline: the ordinary editor serves 200 and the served script itself builds the HTML field carrying the old text, no stub block and no script error' )
              or diag "$err; " . $summary->($f);
            my @carrying = grep { $carries->( $_, $new ) } $carriers->($f);
            ok( @carrying == 1 && ( $carrying[0]{accepted} // 1 ),
                '612 headline: typing in the HTML field then Play, no blur first, sends exactly one accepted carrier of the new text, never the edit submit and the render behind it' )
              or diag "$err; carriers " . scalar(@carrying) . '; ' . $summary->($f);
            my $get_url = sub {
                my ($url) = @_;
                $url //= '';
                $url =~ s{\Ahttps?://[^/]+}{};
                my ( $path, $query ) = split /\?/, $url, 2;
                my ($response) = $request->(
                    path => $path, ( defined $query ? ( query => $query ) : () ) );
                return $response;
            };
            my $follow_nav = sub {
                my ($response) = @_;
                for my $hop ( 1 .. 6 ) {
                    last if !$response || $response->[0] !~ /\A30[12378]\z/;
                    my $location = $response->[3]{Location} // '';
                    last if $location eq '' || $location =~ m{\Ahttps?://};
                    $response = $get_url->($location);
                }
                return $response;
            };
            my ($carrier) = @carrying;
            my $is_submit = $carrier
              && grep { ( $_->{n} // 0 ) == ( $carrier->{n} // -1 ) } @{ $f->{submits} || [] };
            my ( $landed, $honest );
            if ($is_submit) {
                my $destination = $carrier->{action} // '';
                $destination =~ s{\Ahttps?://[^/]+}{};
                my ( $path, $query ) = split /\?/, $destination, 2;
                my ($posted) = $request->(
                    path   => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method => 'POST',
                    body   => join '&',
                    map { uri_escape($_) . '=' . uri_escape( $carrier->{fields}{$_} // '' ) }
                      sort keys %{ $carrier->{fields} || {} },
                );
                $honest = $posted ? 1 : 0;
                $landed = $follow_nav->($posted);
            }
            elsif ($carrier) {
                $honest = ( $carrier->{answerStatus} // 0 ) >= 200
                  && ( $carrier->{answerStatus} // 0 ) < 300
                  && @{ $f->{navigations} || [] } == 1;
                $landed = $follow_nav->( $get_url->( $f->{navigations}[0] ) )
                  if @{ $f->{navigations} || [] } == 1;
            }
            ok( $honest,
                '612 headline: the one carrier is answered honestly - a submit the real app answers, or a bridged save answered 2xx beside exactly one navigation, never a save with nowhere to land' )
              or diag "$err; " . $summary->($f);
            ok( $landed && $landed->[0] == 200
                  && ( $landed->[1] // '' ) =~ m{text/html}
                  && $landed->[2] =~ /\Q$new\E/ && $landed->[2] !~ /old-612/
                  && $landed->[2] !~ /id="instruction-form"/,
                '612 headline: following it lands on the rendered page whole, 200 text/html carrying the typed text and not the old, no editor form standing in it' )
              or diag( "$err; landed "
                  . ( $landed ? "$landed->[0] $landed->[1]" : 'nowhere' )
                  . '; ' . $summary->($f) );
            my $disk = eval { $store->read_saved_entry($id) } // '';
            ok( $disk =~ /\Q$new\E/ && $disk !~ /old-612/
                  && $disk =~ /BOOKMARK: \Q$id\E/,
                '612 headline: the disk stands at the typed text under its own BOOKMARK intact, the old text gone' )
              or diag "$err; disk holds " . ( $disk =~ /\Q$new\E/ ? 'new' : $disk =~ /old-612/ ? 'old' : 'neither' );
            ok( !@{ $f->{alerts} || [] },
                '612 headline: and nothing alerted on the way, the main use case clean' )
              or diag "$err; " . $summary->($f);
        }
        for my $case (
            [ 'titlein612', 'the title input', 'editor-title-input', undef ],
            [ 'titlearea612', 'the title area over two lines', 'editor-title-area',
                "TITLE: Old612\nsecond-line-612\n$sep\nBOOKMARK: titlearea612\n$sep\nHTML: <p>area-612</p>\n" ],
          )
        {
            my ( $id, $label, $class, $raw ) = @$case;
            my ( $f, $err ) = $real->( $id, 'real_title_lock', $raw );
            ok( $f->{titleFound} && ( $f->{titleClass} // '' ) =~ /\Q$class\E/
                  && ( !$f->{mainLocked} || $f->{titleLocked} ),
                "612 lock: $label the served script itself built stands locked beside the editors while the Play navigation stands slow, or no lock stands at all, never one class read-only and the title typeable" )
              or diag "$err; title class " . ( $f->{titleClass} // 'none' )
              . '; main locked ' . ( $f->{mainLocked} // 'none' )
              . '; title locked ' . ( $f->{titleLocked} // 'none' ) . '; ' . $summary->($f);
        }
        for my $case (
            [ 'tablock612', 'real_tab_locked',
                'Tab in a locked editor mints no block, keydown firing on a read-only field in every browser, never a fresh unlocked block behind the navigation' ],
            [ 'raillock612', 'real_rail_locked',
                'the rail HEAD link while locked adds no section, never an unlocked HEAD minted behind the navigation' ],
          )
        {
            my ( $id, $scenario, $label ) = @$case;
            my ( $f, $err ) = $real->( $id, $scenario );
            ok( $f->{titleFound}
                  && ( !$f->{mainLocked}
                    || ( ( $f->{blocksAfter} // -1 ) == ( $f->{blocksBefore} // -2 )
                      && ( $f->{textAfter} // '' ) eq ( $f->{textBefore} // 'x' ) ) ),
                "612 lock: $label" )
              or diag "$err; blocks " . ( $f->{blocksBefore} // 'none' ) . ' to '
              . ( $f->{blocksAfter} // 'none' ) . '; unlocked fields '
              . ( $f->{unlockedFields} // 'none' ) . '; ' . $summary->($f);
        }
        {
            my ( $f, $err ) = $real->( 'heldsave612', 'real_play_over_held_save' );
            my $disk = eval { $store->read_saved_entry('heldsave612') } // '';
            ok( $f->{locked} || ( $disk =~ /heldsave612-b-612/ && $rendered_after->($f) ),
                '612 intent: Play pressed over a held Save flight of the standing text, the real ack then landing, opens the render over that text, never dropped because the posted text was not unsaved' )
              or diag "$err; disk B " . ( $disk =~ /heldsave612-b-612/ ? 1 : 0 ) . '; ' . $summary->($f);
        }
        {
            my ( $f, $err ) = $real->( 'getflight612', 'real_get_over_unacked_flight' );
            my $disk = eval { $store->read_saved_entry('getflight612') } // '';
            ok( $f->{locked}
                  || ( ( $f->{navsWhileHeld} // -1 ) == ( $f->{navsBeforeFinal} // -2 )
                    && $disk =~ /getflight612-b-612/ && $rendered_after->($f) ),
                '612 intent: Play again over an unacked flight of the standing text navigates nowhere while that flight stands, then opens the render at its ack, never a bare GET over a disk still holding the older page' )
              or diag "$err; navs before " . ( $f->{navsBeforeFinal} // 'none' )
              . '; while held ' . ( $f->{navsWhileHeld} // 'none' )
              . '; disk B ' . ( $disk =~ /getflight612-b-612/ ? 1 : 0 ) . '; ' . $summary->($f);
        }
        {
            my ( $f, $err ) = $real->( 'doubtenter612', 'real_doubt_enter' );
            $replay_after->( $f, $f->{seqBeforeFinal} );
            my $disk = eval { $store->read_saved_entry('doubtenter612') } // '';
            ok( $f->{locked} || !$f->{hadSubmit}
                  || ( $disk =~ /doubtenter612-b-612/ && $disk !~ /doubtenter612-a-612/ ),
                '612 doubt: Enter with no new input over a doubted ack, the late submit standing on disk, re-carries the standing text whole exactly as Play and Save do, never silent because unsaved alone was judged' )
              or diag "$err; late status " . ( $f->{lateStatus} // 'none' )
              . '; disk holds ' . ( $disk =~ /doubtenter612-b-612/ ? 'B' : $disk =~ /doubtenter612-a-612/ ? 'A' : 'neither' )
              . '; ' . $summary->($f);
        }
        {
            my ( $f, $err ) = $real->( 'deferstrand612', 'real_deferred_play_strands' );
            my $disk = eval { $store->read_saved_entry('deferstrand612') } // '';
            ok( $f->{locked} || ( $disk =~ /deferstrand612-b-612/ && $rendered_after->($f) ),
                '612 intent: a small edit Played over a slow submit, no flight in front of it and no blur ever coming, saves whole and opens the render while the page stands, never deferred with no timer for good' )
              or diag "$err; disk B " . ( $disk =~ /deferstrand612-b-612/ ? 1 : 0 ) . '; ' . $summary->($f);
        }
        {
            my ( $f, $err ) = $real->( 'deferrefocus612', 'real_deferred_play_refocus' );
            my $disk = eval { $store->read_saved_entry('deferrefocus612') } // '';
            ok( $f->{locked}
                  || ( $disk =~ /deferrefocus612-b-612/ && !$rendered_after->($f) ),
                '612 intent: a deferred Play, the form refocused and editing resumed, then an ordinary blur - the text saves whole and nothing renders, the stale pending render never firing on a blur nobody Played' )
              or diag "$err; disk B " . ( $disk =~ /deferrefocus612-b-612/ ? 1 : 0 ) . '; ' . $summary->($f);
        }

        {
            my ( $mid, $mid_err ) = do {
                local $SIG{__WARN__} = sub { };
                $request->( path => '/app/jumpdead612', query => "filter=a;$marker_query;;b" );
            };
            my $mid_location = $mid ? ( $mid->[3]{Location} // '' ) : '';
            my ($mid_query) = $mid_location =~ /\?(.*)\z/;
            my %mid_params = map { my ( $k, $v ) = split /=/, $_, 2; $k => ( $v // '' ) }
              split /&/, ( $mid_query // '' );
            ok( $marker_query ne '' && !@{ $played_mark->{errors} || [] }
                  && $mid && $mid->[0] == 302
                  && uri_unescape( $mid_params{filter} // '' ) eq 'a;;b'
                  && join( ',', sort keys %mid_params ) eq 'filter,from',
                '612 marker: the marker in the middle of filter=a;marker;;b is dropped alone, the value stands whole as a;;b and no spurious parameter stands beside it' )
              or diag "query filter=a;$marker_query;;b location $mid_location $mid_err";
        }
    }

    # The same round, server half. An acknowledgement must name
    # the page typed and a play_url Play can open, in the bytes a
    # browser and the Dancer layer actually hand over: PATH_INFO
    # percent-decoded once and read as UTF-8, so a lone Latin-1
    # byte is no path at all. A Chinese and a U+0100 BOOKMARK were
    # acked under mojibake and their play_urls died on the wide
    # character; cafe with a Latin-1 e-acute was acked mojibake
    # and its editor carried a data-play-url no UTF-8 path can
    # spell; and the double-encoded %252F612 and a%2500b were
    # acked then answered 400 at the destination, the second
    # decode judging what the save never did. Refused in words at
    # the save with the previous bookmark whole, or named whole
    # and rendered at the destination, are the honest outcomes.
    my $path_info = sub {
        my ($path) = @_;
        return undef if !defined $path;
        my $bytes = uri_unescape( utf8::is_utf8($path) ? encode( 'UTF-8', $path ) : $path );
        return eval { decode( 'UTF-8', $bytes, FB_CROAK ) };
    };
    my $ack_of = sub {
        my ($response) = @_;
        return undef if !$response;
        my $body = $response->[2] // '';
        $body = encode( 'UTF-8', $body ) if utf8::is_utf8($body);
        return eval { JSON::PP->new->utf8(1)->decode($body) };
    };
    my $follow = sub {
        my ($url) = @_;
        return ( undef, 'no url' ) if !defined $url || $url eq '';
        my ( $path, $query ) = split /\?/, $url, 2;
        my $info = $path_info->($path);
        return ( undef, 'no UTF-8 PATH_INFO' ) if !defined $info;
        return $request->( path => $info, ( defined $query ? ( query => $query ) : () ) );
    };
    my $renders = sub {
        my ( $response, $marker ) = @_;
        return $response && $response->[0] == 200
          && ( $response->[1] // '' ) =~ m{text/html}
          && $response->[2] =~ /\Q$marker\E/
          && $response->[2] !~ /id="instruction-form"/;
    };
    my $autosave_utf8 = sub {
        my ( $id, $instruction ) = @_;
        return $request->(
            path   => "/app/$id/edit",
            method => 'POST',
            body   => 'mode=edit&dd_autosave=1&instruction=' . uri_escape_utf8($instruction),
        );
    };
    my %cafe;
    for my $case (
        [ 'a Chinese BOOKMARK', "\x{4e2d}\x{6587}612", 'zh-dead-612' ],
        [ 'a U+0100 BOOKMARK',  "a\x{100}612",          'u100-dead-612' ],
        [ 'a cafe Latin-1 BOOKMARK', "caf\x{e9}612",    'cafe-dead-612' ],
        [ 'a double-encoded %252F612 BOOKMARK', '%252F612', 'dbl-dead-612' ],
        [ 'a double-encoded a%2500b BOOKMARK',  'a%2500b',  'dblnul-dead-612' ],
      )
    {
        my ( $label, $id, $marker ) = @$case;
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction( $instruction_for->( 'dead612', 'old-612' ) ) );
        my $before = $store->read_saved_entry('dead612');
        my ( $response, $error ) = $autosave_utf8->( 'dead612', $instruction_for->( $id, $marker ) );
        my $ack = $ack_of->($response);
        my ( $followed, $followed_err ) = $follow->( $ack ? $ack->{play_url} : undef );
        %cafe = ( response => $response, ack => $ack, before => $before, marker => $marker )
          if $marker eq 'cafe-dead-612';
        # The cafe editor stands in its own cell just below; here
        # the ack itself is judged, id whole and destination open.
        ok( ( $refused_in_words->($response)
                && ( eval { $store->read_saved_entry('dead612') } // '' ) eq $before )
              || ( $ack && ( $ack->{id} // '' ) eq $id && $renders->( $followed, $marker ) ),
            "612 ack: $label is refused in words at the save with the previous bookmark whole, or acked under the id typed whole with a play_url that renders it, never mojibake, a wide-character death or acked then 400" )
          or diag( ( $response ? "save answered $response->[0]" : "save died: $error" )
          . '; ack id codepoints '
          . ( $ack ? join( ',', map { sprintf '%X', ord } split //, $ack->{id} // '' ) : 'none' )
          . '; '
          . ( $followed ? "play_url answered $followed->[0]" : 'no play_url followed ' . ( $followed_err // '' ) ) );
        if ( $marker eq 'cafe-dead-612' ) {
            my ( $edit, $edit_err );
            if ( $cafe{ack} && ( $cafe{ack}{play_url} // '' ) ne '' ) {
                my ($path) = split /\?/, $cafe{ack}{play_url}, 2;
                my $info = $path_info->($path);
                ( $edit, $edit_err ) = $request->( path => "$info/edit" ) if defined $info;
            }
            my ($play_url) = $edit ? $edit->[2] =~ /data-play-url="([^"]*)"/ : ();
            $play_url =~ s/&amp;/&/g if defined $play_url;
            my ( $opened, $opened_err ) = $follow->($play_url);
            ok( $refused_in_words->( $cafe{response} ) || $renders->( $opened, $marker ),
                '612 cafe: the editor data-play-url for a Latin-1 BOOKMARK spells a UTF-8 path that renders the typed page, or the save refused it in words, never a lone Latin-1 byte no browser path can carry' )
              or diag 'data-play-url ' . ( $play_url // 'none' ) . '; '
              . ( $opened ? "answered $opened->[0]" : 'not followed ' . ( $opened_err // $edit_err // '' ) );
        }
    }

    # The control beside the empty segment: with no marker
    # anywhere it already stands whole, so the strip is the only
    # thing the marker cells above can blame.
    my ( $empty, $empty_err ) = do {
        local $SIG{__WARN__} = sub { };
        $request->( path => '/app/jumpdead612', query => 'filter=a;;b' );
    };
    my $empty_location = $empty ? ( $empty->[3]{Location} // '' ) : '';
    my ($empty_query) = $empty_location =~ /\?(.*)\z/;
    my %empty_params = map { my ( $k, $v ) = split /=/, $_, 2; $k => ( $v // '' ) }
      split /&/, ( $empty_query // '' );
    ok( $empty && $empty->[0] == 302 && uri_unescape( $empty_params{filter} // '' ) eq 'a;;b',
        '612 marker: an empty semicolon segment through an internal bookmark, no marker in it, stands whole as filter a;;b, the control' )
      or diag "location $empty_location $empty_err";

    # Hostile read, non-ASCII must work. The disjunctive cells
    # above let a refusal in words pass for a Chinese or cafe
    # BOOKMARK; that disjunction is the fault now, not an honest
    # outcome, and these cells tighten it - the old cells stand
    # as the refusal shape for the spellings beside them. Real
    # PATH_INFO is unflagged UTF-8 bytes, percent-decoded once by
    # the server, so every path here is those bytes, never a
    # decoded character string a production stack never hands
    # over. A Chinese and a cafe NFC id save, ack exact, render
    # at the ack destination, edit and list; the same names
    # standing on disk already list, render and edit; STASH text
    # stands on disk encoded once; Play through the real Dancer2
    # response carries Chinese whole; a cafe action id
    # dispatches; and a Chinese nav fragment never kills an
    # unrelated ASCII page.
    my $bytes_path = sub {
        my ($url) = @_;
        return ( undef, undef ) if !defined $url || $url eq '';
        my ( $path, $query ) = split /\?/, $url, 2;
        return ( uri_unescape( utf8::is_utf8($path) ? encode( 'UTF-8', $path ) : $path ), $query );
    };
    my $listed = sub {
        my ($id) = @_;
        return grep {
            my $name = utf8::is_utf8($_) ? $_ : eval { decode( 'UTF-8', $_, FB_CROAK ) };
            defined $name && $name eq $id
        } eval { $store->list_saved_pages };
    };
    my $root612 = dirname( $store->page_file('root612') );
    my $disk_bytes = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return '';
        binmode $fh;
        local $/;
        return <$fh> // '';
    };
    my $zh612   = "\x{4e2d}\x{6587}";
    my $cafe612 = "caf\x{e9}";

    for my $case (
        [ 'Chinese',  $zh612 . 'work612',   'zh-work-612' ],
        [ 'cafe NFC', $cafe612 . 'work612', 'cafe-work-612' ],
      )
    {
        my ( $label, $id, $marker ) = @$case;
        my ( $response, $error ) = $autosave_utf8->( 'dead612', $instruction_for->( $id, $marker ) );
        my $ack = $ack_of->($response);
        my ( $path, $query ) = $bytes_path->( $ack ? $ack->{play_url} : undef );
        my ( $followed, $edited, $resaved );
        if ( defined $path ) {
            ($followed) = $request->( path => $path, ( defined $query ? ( query => $query ) : () ) );
            ($edited) = $request->( path => "$path/edit" );
            ($resaved) = $request->(
                path   => "$path/edit",
                method => 'POST',
                body   => 'mode=edit&dd_autosave=1&instruction='
                  . uri_escape_utf8( $instruction_for->( $id, "$marker-updated" ) ),
            );
        }
        my $reack = $ack_of->($resaved);
        ok( $response && $response->[0] == 200 && $ack && ( $ack->{id} // '' ) eq $id
              && defined $path && !utf8::is_utf8($path)
              && $renders->( $followed, $marker )
              && $edited && $edited->[0] == 200 && $edited->[2] =~ /id="instruction-form"/
              && $reack && ( $reack->{id} // '' ) eq $id
              && $disk_bytes->( $root612 . '/' . encode( 'UTF-8', $id ) ) =~ /\Q$marker-updated\E/
              && $listed->($id),
            "612 unicode: a $label BOOKMARK must work whole - autosave acked under the id exact, its play_url followed as unflagged UTF-8 PATH_INFO bytes renders it, the editor opens and saves it again, and it stands on disk and in the list, a refusal is a failure" )
          or diag( ( $response ? "save answered $response->[0]" : "save died: $error" )
          . '; ack id codepoints '
          . ( $ack ? join( ',', map { sprintf '%X', ord } split //, $ack->{id} // '' ) : 'none' )
          . '; followed ' . ( $followed ? $followed->[0] : 'none' )
          . '; editor ' . ( $edited ? $edited->[0] : 'none' )
          . '; listed ' . ( $listed->($id) ? 1 : 0 ) );
    }

    for my $case (
        [ 'Chinese',  $zh612 . 'stand612',   'zh-stand-612' ],
        [ 'cafe NFC', $cafe612 . 'stand612', 'cafe-stand-612' ],
      )
    {
        my ( $label, $id, $marker ) = @$case;
        my $bytes_id = encode( 'UTF-8', $id );
        open my $fh, '>', "$root612/$bytes_id" or die "seed $label page: $!";
        binmode $fh;
        print {$fh} encode( 'UTF-8', $instruction_for->( $id, $marker ) );
        close $fh or die "seed $label page: $!";
        my ( $rendered, $render_err ) = $request->( path => "/app/$bytes_id" );
        my ( $edited,   $edit_err )   = $request->( path => "/app/$bytes_id/edit" );
        ok( $listed->($id) && $renders->( $rendered, $marker )
              && $edited && $edited->[0] == 200 && $edited->[2] =~ /id="instruction-form"/
              && $edited->[2] =~ /\Q$marker\E/,
            "612 unicode: a standing $label file, UTF-8 bytes on disk, is listed, renders and opens in the editor over unflagged PATH_INFO bytes, never invisible or refused" )
          or diag 'listed ' . ( $listed->($id) ? 1 : 0 )
          . '; render ' . ( $rendered ? $rendered->[0] : "died $render_err" )
          . '; editor ' . ( $edited ? $edited->[0] : "died $edit_err" );
    }

    # STASH encoded once: the legacy cache answered the second
    # save with the bytes read as characters, and a JSON STASH
    # did it on the first, title and body alike. Correct UTF-8
    # text on disk, or its JSON escapes, never the mojibake a
    # double encode spells.
    my $holds_once = sub {
        my ( $disk, $text ) = @_;
        my $decoded = eval { decode( 'UTF-8', $disk, FB_CROAK ) };
        return 0 if !defined $decoded;
        my $escaped = $text;
        $escaped =~ s/([^\x00-\x7f])/sprintf '\\u%04x', ord $1/ge;
        return index( $decoded, $text ) >= 0 || index( lc $decoded, lc $escaped ) >= 0;
    };
    for my $case (
        [ 'legacy STASH, second save', 'stashleg612',
            "STASH: word => '$zh612 $cafe612 body612'", 2 ],
        [ 'JSON STASH, first save', 'stashjson612',
            "STASH: {\"word\":\"$zh612 $cafe612 body612\"}", 1 ],
      )
    {
        my ( $label, $id, $stash, $saves ) = @$case;
        my $instruction = "TITLE: $zh612 $cafe612 title612\n$sep\nBOOKMARK: $id\n$sep\n"
          . "$stash\n$sep\nHTML: <p>$id</p>\n";
        my $response;
        ($response) = $autosave_utf8->( $id, $instruction ) for 1 .. $saves;
        my $disk = $disk_bytes->( $store->page_file($id) );
        ok( $response && $response->[0] == 200
              && $holds_once->( $disk, "$zh612 $cafe612 title612" )
              && $holds_once->( $disk, "$zh612 $cafe612 body612" ),
            "612 stash: a $label stands on disk with the Chinese and cafe title and body encoded exactly once, never double-encoded mojibake" )
          or diag( ( $response ? "save answered $response->[0]" : 'no save' )
          . '; disk hex ' . unpack( 'H*', substr( $disk, 0, 160 ) ) );
    }

    # The Dancer2 wire whole, not the backend alone: a Play POST
    # carrying Chinese through build_psgi_app and the repository
    # PSGI harness, which hands PATH_INFO percent-decoded once
    # as bytes exactly as Starman does, so the response encode
    # is judged on the bytes a browser reads.
    {
        require Developer::Dashboard::Web::DancerApp;
        require HTTP::Request;
        local @INC = ( "$Bin/lib", @INC );
        require Local::PSGITest;
        my $psgi = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $app );
        my $body = 'mode=render&instruction=' . uri_escape_utf8(
            "TITLE: $zh612 dancer612\n$sep\nBOOKMARK: dancer612\n$sep\n"
              . "HTML: <p>$zh612 $cafe612 wire612</p>\n" );
        my $request612 = HTTP::Request->new(
            POST => 'http://127.0.0.1/app/dancer612?dd_play=1',
            [ 'Content-Type' => 'application/x-www-form-urlencoded' ], $body );
        my $wire = eval { Local::PSGITest::request( $psgi, $request612 ) };
        my $wire_bytes = $wire ? $wire->content : '';
        $wire_bytes = encode( 'UTF-8', $wire_bytes ) if utf8::is_utf8($wire_bytes);
        ok( $wire && $wire->code == 200
              && $holds_once->( $wire_bytes, "$zh612 $cafe612 wire612" )
              && $holds_once->( $disk_bytes->( $store->page_file('dancer612') ),
                "$zh612 $cafe612 wire612" ),
            '612 dancer: a Play POST with Chinese and cafe content through the real Dancer2 response encode answers 200 with the text encoded exactly once on the wire and on disk, never mojibake or a wide-character death' )
          or diag( $wire ? 'answered ' . $wire->code . '; wire hex ' . unpack( 'H*', substr( $wire_bytes, 0, 160 ) )
          : "died: $@" );
    }

    # A cafe action id, its href percent-decoded once to the
    # unflagged bytes PATH_INFO carries: the page is a real
    # config provider, the runner the real one, and the builtin
    # action must run. Latent behind the non-ASCII refusal, it
    # reds with it and stays red if only the refusal is lifted
    # and the bytes never meet the action named.
    {
        require Developer::Dashboard::ActionRunner;
        require Developer::Dashboard::PageResolver;
        # The global config root, plainly: a repo config in a
        # home with no project root is read by nobody, and the
        # first shape of this cell proved only that.
        make_path( $paths->config_root );
        open my $cfh, '>', $paths->config_root . '/config.json' or die "provider config: $!";
        print {$cfh} '{"providers":[{"id":"actcafe612","page":{"id":"actcafe612",'
          . '"title":"Act","layout":{"body":"act body"},"state":{"alpha":"one612"},'
          . '"actions":[{"id":"caf\u00e9act612","label":"Cafe","kind":"builtin",'
          . '"builtin":"page.state","safe":1}]}}]}';
        close $cfh or die "provider config: $!";
        my $act_config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
        my $act_actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
        my $act_app     = Developer::Dashboard::Web::App->new(
            auth     => $auth,
            config   => $act_config,
            pages    => $store,
            sessions => $sessions,
            actions  => $act_actions,
            resolver => Developer::Dashboard::PageResolver->new(
                config => $act_config, pages => $store, paths => $paths, actions => $act_actions ),
        );
        my ($href_path) = $bytes_path->(
            '/app/actcafe612/action/' . uri_escape( encode( 'UTF-8', $cafe612 . 'act612' ) ) );
        my $acted = eval {
            my $r = $act_app->handle(
                path => $href_path, method => 'POST', body => '',
                remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
            [ $r->[0], _drain( $r->[2] ) ];
        };
        ok( $acted && $acted->[0] == 200 && $acted->[1] =~ /one612/,
            '612 action: a cafe action id href, percent-decoded once to unflagged PATH_INFO bytes, dispatches and the action runs whole, never refused or unmatched' )
          or diag $acted ? "answered $acted->[0]: " . substr( $acted->[1], 0, 160 ) : "died: $@";
        unlink $paths->config_root . '/config.json';
    }

    # Last, and removed after: a standing Chinese nav fragment
    # died in discovery, so every page carrying nav, an unrelated
    # ASCII one included, answered 500 for a file nobody asked for.
    {
        make_path("$root612/nav");
        my $nav_file = $root612 . '/nav/' . encode( 'UTF-8', $zh612 . 'nav612.tt' );
        open my $nfh, '>', $nav_file or die "seed nav fragment: $!";
        binmode $nfh;
        print {$nfh} encode( 'UTF-8', "<span>nav-$zh612-612</span>\n" );
        close $nfh or die "seed nav fragment: $!";
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction_for->( 'plainnav612', 'plain-nav-612' ) ) );
        my ( $plain, $plain_err ) = $request->( path => '/app/plainnav612' );
        unlink $nav_file;
        ok( $plain && $plain->[0] == 200 && $plain->[2] =~ /plain-nav-612/,
            '612 nav: a standing Chinese nav fragment leaves an unrelated ASCII page answering 200 whole, never a 500 for a file nobody asked for' )
          or diag $plain ? "answered $plain->[0]" : "died: $plain_err";
    }
    # Hostile read, the encoding fix's own fallout. Decoding the
    # form once left every consumer that still wanted bytes
    # holding characters: the editor's ddSource came back
    # mojibake, so one typed character re-saved the corruption
    # (and a Chinese id forked a mojibake page beside the real
    # one); a transient Chinese instruction died in the gzip; a
    # saved ajax file died escaping its query; an internal
    # bookmark to an encoded name opened a blank editor; and a
    # helper whose password was stored as UTF-8 bytes, the CLI
    # shape, was locked out or died at the login.
    my $emo612 = "\x{1F600}";
    my $as_text612 = sub {
        my ($s) = @_;
        $s //= '';
        return $s if utf8::is_utf8($s);
        return eval { decode( 'UTF-8', $s, FB_CROAK ) } // $s;
    };
    my $post_instruction = sub {
        my ( $path, $instruction ) = @_;
        return $request->(
            path => $path, method => 'POST',
            body => 'mode=edit&dd_autosave=1&instruction=' . uri_escape_utf8($instruction) );
    };
    for my $case (
        [ 'an ASCII id with Chinese, cafe and emoji text', 'edbody612' ],
        [ 'a Chinese id',                                  $zh612 . 'ed612' ],
      )
    {
        my ( $label, $id ) = @$case;
        my $instruction = "TITLE: $zh612 $cafe612 $emo612 t612\n$sep\nBOOKMARK: $id\n$sep\n"
          . "HTML: <p>$zh612 $cafe612 $emo612 body612</p>\n";
        $post_instruction->( '/app/seeded612/edit', $instruction );
        my ($path) = $bytes_path->( '/app/' . uri_escape( encode( 'UTF-8', $id ) ) );
        my ( $edit, $edit_err ) = $request->( path => "$path/edit" );
        my ($json) = $edit
          ? $as_text612->( $edit->[2] ) =~ /ddSource\.value = (".*")\s*;\nddLoadBlocks\(ddSource/s
          : ();
        my $source = defined $json ? eval { JSON::PP->new->decode($json) } : undef;
        my ( $resaved, $resave_err );
        if ( defined $source ) {
            my $typed = $source;
            $typed =~ s/body612<\/p>/body612X<\/p>/;
            ( $resaved, $resave_err ) = $post_instruction->( "$path/edit", $typed );
        }
        my $reack = $ack_of->($resaved);
        my $disk  = $disk_bytes->( $root612 . '/' . encode( 'UTF-8', $id ) );
        local $TODO = 'pre-existing on master, ruled out of 612 by Ryan 18 Dec 2026: follow-up ticket for non-ASCII editor source, clean Play rewrite and encoded internal bookmarks, to be raised by Ryan';
        ok( defined $source
              && index( $source, "$zh612 $cafe612 $emo612 body612" ) >= 0
              && index( $source, "BOOKMARK: $id" ) >= 0
              && index( $source, "\x{e4}\x{b8}\x{ad}" ) < 0
              && $resaved && $resaved->[0] == 200
              && $reack && ( $reack->{id} // '' ) eq $id
              && $holds_once->( $disk, "$zh612 $cafe612 $emo612 body612X" )
              && index( $disk, encode( 'UTF-8', "\x{e4}\x{b8}\x{ad}" ) ) < 0,
            "612 editor: $label loads into ddSource as the exact text, no mojibake, and one character typed from that source saves acked under the same id with the disk encoded once, never a forked mojibake page" )
          or diag 'editor ' . ( $edit ? $edit->[0] : "died $edit_err" )
          . '; source ' . ( defined $source ? 'decoded' : 'none' )
          . '; resave ' . ( $resaved ? $resaved->[0] : 'none ' . ( $resave_err // '' ) )
          . '; ack id codepoints '
          . ( $reack ? join( ',', map { sprintf '%X', ord } split //, $reack->{id} // '' ) : 'none' );
    }

    for my $case ( [ 'edit', '' ], [ 'render', 'mode=render&' ] ) {
        my ( $label, $prefix ) = @$case;
        my ( $response, $error ) = $request->(
            path  => '/',
            query => $prefix . 'instruction=' . uri_escape_utf8(
                "TITLE: $zh612 $emo612 t612\n$sep\nBOOKMARK: trans612\n$sep\n"
                  . "HTML: <p>$zh612 $emo612 trans-mk612</p>\n" ) );
        ok( $response && $response->[0] == 200
              && index( $as_text612->( $response->[2] ), 'trans-mk612' ) >= 0,
            "612 transient: a Chinese and emoji instruction in the query, $label, answers 200 whole, never a wide-character death in the token" )
          or diag $response ? "answered $response->[0]" : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        require Developer::Dashboard::Codec;
        my ( $response, $error ) = $request->(
            path  => '/',
            query => 'instruction=' . uri_escape_utf8(
                "TITLE: $cafe612 t612\n$sep\nBOOKMARK: trans612\n$sep\n"
                  . "HTML: <p>$cafe612 cafe-mk612</p>\n" ) );
        my ($token) = $response ? $as_text612->( $response->[2] ) =~ /token=([A-Za-z0-9%+\/=._-]+)/ : ();
        my $payload = $token
          ? eval { Developer::Dashboard::Codec::decode_payload( uri_unescape($token) ) }
          : undef;
        $payload = encode( 'UTF-8', $payload ) if defined $payload && utf8::is_utf8($payload);
        ok( defined $payload && index( $payload, encode( 'UTF-8', $cafe612 ) ) >= 0
              && index( $payload, "caf\xe9" ) < 0,
            '612 transient: the cafe token payload carries the text as UTF-8 encoded exactly once, never a lone Latin-1 byte' )
          or diag 'token ' . ( $token ? 'found' : 'none' ) . '; payload hex '
          . ( defined $payload ? unpack( 'H*', substr( $payload, 0, 40 ) ) : 'none' );
    }

    make_path("$root612/ajax");
    {
        open my $afh, '>', "$root612/ajax/echo612.pl" or die "seed ajax: $!";
        print {$afh} q{print "QS=" . ( $ENV{QUERY_STRING} // '' );};
        close $afh;
    }
    for my $case (
        [ 'GET',  { query => 'q=' . uri_escape_utf8($zh612) . '&c=' . uri_escape_utf8($cafe612) } ],
        [ 'POST', { method => 'POST',
                    body => 'q=' . uri_escape_utf8($zh612) . '&c=' . uri_escape_utf8($cafe612) } ],
      )
    {
        my ( $label, $args ) = @$case;
        my ( $response, $error ) = $request->( path => '/ajax/echo612.pl', %$args );
        my $body = $response ? $as_text612->( $response->[2] ) : '';
        ok( $response && $response->[0] == 200
              && $body =~ /q=%E4%B8%AD%E6%96%87/i
              && $body =~ /c=caf%C3%A9/i && $body !~ /%E9/i
              && !$leaks->($body),
            "612 ajax: a saved ajax file with a Chinese and cafe query, $label, runs with QUERY_STRING percent-encoded from UTF-8 exactly once, cafe as %C3%A9 never %E9, and no path leaked" )
          or diag $response ? "answered $response->[0]: " . substr( $body, 0, 200 )
          : 'died: ' . substr( $error // '', 0, 200 );
    }

    $post_instruction->( '/app/seeded612/edit',
        $instruction_for->( $zh612 . 'target612', 'zh-target-mk612' ) );
    $post_instruction->( '/app/seeded612/edit',
        $instruction_for->( 'a b target612', 'space-target-mk612' ) );
    for my $case (
        [ 'an encoded Chinese id', 'jumpzhenc612',
            '/app/' . uri_escape( encode( 'UTF-8', $zh612 . 'target612' ) ), 'zh-target-mk612' ],
        [ 'an encoded space id', 'jumpspace612', '/app/a%20b%20target612', 'space-target-mk612' ],
      )
    {
        my ( $label, $id, $target, $marker ) = @$case;
        $stand->( $id, $target );
        my ( $response, $error ) = $request->( path => "/app/$id", query => 'dd_render=1' );
        local $TODO = 'pre-existing on master, ruled out of 612 by Ryan 18 Dec 2026: follow-up ticket for non-ASCII editor source, clean Play rewrite and encoded internal bookmarks, to be raised by Ryan';
        ok( $renders->( $response, $marker ),
            "612 bookmark: an internal bookmark to $label renders the target marker whole, never a blank editor for a name that stands" )
          or diag $response ? "answered $response->[0]" : 'died: ' . substr( $error // '', 0, 160 );
    }

    # The encoding fix's next fallout. A provider page with
    # actions, wired as app.psgi wires it, died wide in the action
    # digest the moment the query carried Chinese or emoji, key or
    # value, a page master answered 200; a saved skill URL and the
    # request named the same non-ASCII keys in bytes and in text,
    # so both copies stood; and acmdx and Ajax escaped a Chinese
    # singleton and type to death and a cafe one to a lone %E9.
    {
        require Developer::Dashboard::ActionRunner;
        require Developer::Dashboard::PageResolver;
        make_path( $paths->config_root );
        open my $cfh, '>', $paths->config_root . '/config.json' or die "provider config: $!";
        print {$cfh} '{"providers":[{"id":"actq612","page":{"id":"actq612",'
          . '"title":"Act","layout":{"body":"act-q-612"},"state":{"alpha":"one612"},'
          . '"actions":[{"id":"go612","label":"Go","kind":"builtin",'
          . '"builtin":"page.state","safe":1}]}}]}';
        close $cfh or die "provider config: $!";
        my $act_config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
        my $act_actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
        my $act_app     = Developer::Dashboard::Web::App->new(
            auth     => $auth,
            config   => $act_config,
            pages    => $store,
            sessions => $sessions,
            actions  => $act_actions,
            resolver => Developer::Dashboard::PageResolver->new(
                config => $act_config, pages => $store, paths => $paths, actions => $act_actions ),
        );
        for my $case (
            [ 'a Chinese query value', 'q=' . uri_escape_utf8($zh612) ],
            [ 'an emoji query value',  'q=' . uri_escape_utf8($emo612) ],
            [ 'a Chinese query key',   uri_escape_utf8($zh612) . '=1' ],
            [ 'a cafe query value, the control', 'q=' . uri_escape_utf8($cafe612) ],
          )
        {
            my ( $label, $query ) = @$case;
            my $answered = eval {
                my $r = $act_app->handle(
                    path => '/app/actq612', query => $query,
                    remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
                [ $r->[0], _drain( $r->[2] ) ];
            };
            ok( $answered && $answered->[0] == 200 && $answered->[1] =~ /act-q-612/,
                "612 action: a provider page with actions, wired as production wires it, with $label answers 200 whole, never a wide-character death in the action digest" )
              or diag $answered ? "answered $answered->[0]" : 'died: ' . substr( $@ // '', 0, 160 );
        }
        unlink $paths->config_root . '/config.json';
    }

    {
        my $raw_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
            'rawmerge612', 'dashboards' );
        make_path($raw_dir);
        open my $rfh, '>', File::Spec->catfile( $raw_dir, 'link612' ) or die "seed raw url: $!";
        print {$rfh} 'https://example.test/p?' . uri_escape_utf8($cafe612) . '=saved612&'
          . uri_escape_utf8($zh612) . "=saved612&keep=1\n";
        close $rfh or die "seed raw url: $!";
        my ( $response, $error ) = $request->(
            path  => '/app/rawmerge612/link612',
            query => uri_escape_utf8($cafe612) . '=new612&' . uri_escape_utf8($zh612) . '=new612' );
        my $location = $response ? ( $response->[3]{Location} // '' ) : '';
        my $cafe_key = uri_escape_utf8($cafe612);
        my $zh_key   = uri_escape_utf8($zh612);
        ok( $response && $response->[0] == 302
              && ( () = $location =~ /\Q$cafe_key\E=/gi ) == 1
              && ( () = $location =~ /\Q$zh_key\E=/gi ) == 1
              && $location =~ /\Q$cafe_key\E=new612/i
              && $location =~ /\Q$zh_key\E=new612/i
              && $location !~ /saved612/ && $location =~ /[?&]keep=1(?:&|\z)/,
            '612 skill: a saved raw URL with cafe and Chinese keys, the request carrying the same keys with new values, redirects with exactly one copy of each and the incoming value winning, untouched keys whole' )
          or diag "location $location $error";
    }

    # Issue 651: a saved page named in the blank editor no
    # longer renders at the root it was typed into - the root
    # road answers a redirect to where the page was written,
    # before any preparation, so CODE runs once on the GET
    # that lands. These CODE cells post that identical root
    # render and judge the rendered page, so the fixture
    # follows the redirect as a browser does, and only that
    # one: a redirect whose path is not the named page under
    # /app/, encoded segment by segment, is handed back
    # unfollowed and the cell stands red on it, and a 200 in
    # place is handed back as it stands (the landing itself
    # is cell 563's to judge). The app is handed the landing
    # path percent-decoded once as bytes with the query raw,
    # as a production stack hands it PATH_INFO. No assertion
    # below moves: 200 and the CODE outcome whole, now read
    # where the browser reads them.
    my $root_render612 = sub {
        my ( $id, $instruction ) = @_;
        my ( $response, $error ) = $request->(
            path => '/', method => 'POST',
            body => 'mode=render&instruction=' . uri_escape_utf8($instruction) );
        return ( $response, $error )
          if !$response || $response->[0] !~ /\A30[12378]\z/;
        my ( $path, $query ) = split /\?/, ( $response->[3]{Location} // '' ), 2;
        my $expected = '/app/'
          . join '/', map { uri_escape( encode( 'UTF-8', $_ ) ) } split m{/+}, $id;
        return ( $response, $error ) if ( $path // '' ) ne $expected;
        return $request->(
            path => uri_unescape($path),
            ( defined $query ? ( query => $query ) : () ) );
    };

    for my $case (
        [ 'Chinese', 'codezh612',   $zh612,   '%E4%B8%AD%E6%96%87' ],
        [ 'cafe',    'codecafe612', $cafe612, 'caf%C3%A9' ],
      )
    {
        my ( $label, $id, $value, $escaped ) = @$case;
        my ( $response, $error ) = $root_render612->( $id,
                "TITLE: T612\n$sep\nBOOKMARK: $id\n$sep\n"
                  . "CODE0: my \$a = acmdx(code => 'print 1', singleton => '$value', type => '$value'); "
                  . "print 'URL612=' . \$a->{url}{tokenised} . '=END612';\n"
                  . "$sep\nHTML: <p>$id-mk</p>\n" );
        my $body = $response ? $as_text612->( $response->[2] ) : '';
        my ($url) = $body =~ /(URL612=.*?=END612)/s;
        $url //= '';
        ok( $response && $response->[0] == 200
              && ( () = $url =~ /\Q$escaped\E/gi ) == 2
              && $url !~ /%E9(?:&|=|\z)/i && $url !~ /caf%E9/i,
            "612 code: a transient render whose CODE calls acmdx with a $label singleton and type carries both percent-encoded from UTF-8 exactly once in the URL, never a CODE death or a lone Latin-1 byte" )
          or diag $response ? "answered $response->[0]; url $url" : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        # Truly transient, and said plainly: this cell first stood
        # with a BOOKMARK and the transient environment deleted,
        # so the page was saved, Ajax rightly demanded a file, and
        # it was red on master and red in ASCII alike - a fixture
        # fault, the tester's, not the product's. Transient URLs
        # allowed for this request alone, the token path is the
        # one under test; the saved-file shape stands just below.
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my ( $response, $error ) = $root_render612->( 'ajaxzh612',
                "TITLE: T612\n$sep\nBOOKMARK: ajaxzh612\n$sep\n"
                  . "CODE0: Ajax(jvar => 'window.x612', code => 'print 1', "
                  . "singleton => '$zh612', type => '$zh612');\n"
                  . "$sep\nHTML: <p>ajaxzh612-mk</p>\n" );
        my $body = $response ? $as_text612->( $response->[2] ) : '';
        ok( $response && $response->[0] == 200
              && ( () = $body =~ /%E4%B8%AD%E6%96%87/gi ) >= 2,
            '612 code: the Ajax twin, a Chinese singleton and type in transient CODE, emits its URL percent-encoded from UTF-8 exactly once, never a CODE death' )
          or diag $response ? "answered $response->[0]; marker "
          . ( $body =~ /x612/ ? 'present' : 'absent' ) : 'died: ' . substr( $error // '', 0, 160 );
    }

    # The capture that never decoded. CODE output was caught as
    # bytes and joined to a character page undecoded, so what
    # CODE printed came back mojibake under a Wide character
    # runtime error - a page master answered clean. The saved
    # Ajax URL escaped whole and its cleanup name did not: the
    # singleton the script would clean up was a mojibake name
    # nothing was ever registered under, the runtime error beside
    # it naming a module line. And a saved handler whose own code
    # carries Chinese died the same wide death on the way to
    # disk, absolute path and all in the page.
    {
        my ( $response, $error ) = $root_render612->( 'ajaxsaved612',
                "TITLE: T612\n$sep\nBOOKMARK: ajaxsaved612\n$sep\n"
                  . "CODE0: Ajax(jvar => 'window.x612', code => 'print 1', file => 'h612.pl', "
                  . "singleton => '$zh612', type => '$zh612');\n"
                  . "$sep\nHTML: <p>ajaxsaved612-mk</p>\n" );
        my $body = $response ? $as_text612->( $response->[2] ) : '';
        # Issue 626 disposition, Ryan ruling 19 Dec 2026 on issue
        # 626 comment 7866091661: the seven capture cells in this
        # family (saved Ajax, plain CODE, transient and saved
        # streamed, overload, both literal twins) are un-TODOed in
        # the 626 tester branch and red until the middle shape
        # lands; t/1212 pins the wider contract. No TODO-pass.
        ok( $response && $response->[0] == 200
              && ( () = $body =~ /%E4%B8%AD%E6%96%87/gi ) >= 2
              && ( index( $body, "dashboard_ajax_singleton_cleanup('$zh612')" ) >= 0
                || $body =~ /dashboard_ajax_singleton_cleanup\('(?:\\u4e2d\\u6587)'\)/i )
              && $body !~ /Wide character/ && $body !~ /class="runtime-error"/
              && !$leaks->($body),
            '612 code: a saved-file Ajax, file h612.pl with a Chinese singleton and type, emits the URL percent-encoded from UTF-8 exactly once and the cleanup name exact, no mojibake name, no Wide character runtime error and no path leaked' )
          or diag $response ? "answered $response->[0]; cleanup exact "
          . ( index( $body, "dashboard_ajax_singleton_cleanup('$zh612')" ) >= 0 ? 1 : 0 )
          . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        my ( $response, $error ) = $root_render612->( 'codeout612',
                "TITLE: T612\n$sep\nBOOKMARK: codeout612\n$sep\n"
                  . "CODE0: print 'OUT612=$zh612 $cafe612=END612';\n"
                  . "$sep\nHTML: <p>codeout612-mk</p>\n" );
        my $body = $response ? $as_text612->( $response->[2] ) : '';
        ok( $response && $response->[0] == 200
              && index( $body, "OUT612=$zh612 $cafe612=END612" ) >= 0
              && index( $body, "\x{e4}\x{b8}\x{ad}" ) < 0
              && $body !~ /Wide character/ && $body !~ /class="runtime-error"/,
            '612 code: plain CODE printing Chinese and cafe stands in the page exact, encoded once, never mojibake under a Wide character runtime error' )
          or diag $response ? "answered $response->[0]; exact "
          . ( index( $body, "OUT612=$zh612 $cafe612=END612" ) >= 0 ? 1 : 0 )
          . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        my ( $response, $error ) = $root_render612->( 'handler612',
                "TITLE: T612\n$sep\nBOOKMARK: handler612\n$sep\n"
                  . "CODE0: Ajax(jvar => 'window.y612', code => 'print \"$zh612\"', "
                  . "file => 'hz612.pl');\n"
                  . "$sep\nHTML: <p>handler612-mk</p>\n" );
        my $body = $response ? $as_text612->( $response->[2] ) : '';
        my $disk = $disk_bytes->("$root612/ajax/hz612.pl");
        ok( $response && $response->[0] == 200
              && $body =~ m{/ajax/hz612\.pl}
              && index( $disk, encode( 'UTF-8', $zh612 ) ) >= 0
              && $body !~ /Wide character/ && $body !~ /class="runtime-error"/
              && !$leaks->($body),
            '612 code: a saved handler whose code carries Chinese is written whole as UTF-8 exactly once and its URL emitted, never a Wide character runtime error leaking an absolute path into the page' )
          or diag $response ? "answered $response->[0]; disk bytes " . length($disk)
          . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 )
          . '; leaks ' . ( $leaks->($body) ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }

    # Hostile read, the text handles' own fallout. The streamed
    # carriers were never judged as wire bytes: a transient Ajax
    # chunk stood flagged wide, a syswrite to any real socket
    # dying on it, cafe a lone Latin-1 byte beside it; and the
    # saved child printed its decoded parameters to a byte handle,
    # the Wide character warning in the body whole. In CODE the
    # encoding handle killed a plain syswrite caller and every
    # block after it, and bytes a caller already held - j() JSON,
    # raw UTF-8 - came back double-encoded. Last, a subprocess
    # printing valid Chinese beside one invalid byte: the capture
    # decoded nothing, so the valid half joined the character
    # page as mojibake. The wire helper below syswrites every
    # chunk to a real file exactly as a server syswrites a socket,
    # so a wide chunk fails here as it fails there, and only the
    # bytes that survive are judged.
    my $wire_stream = sub {
        my (%args) = @_;
        my $r = eval {
            $app->handle( remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' }, %args );
        };
        return ( undef, '', $@ ) if !$r;
        my @chunks;
        my $stream_err = '';
        if ( ref( $r->[2] ) eq 'HASH' && ref( $r->[2]{stream} ) eq 'CODE' ) {
            eval { $r->[2]{stream}->( sub { push @chunks, $_[0] if defined $_[0] } ) };
            $stream_err = $@;
        }
        else { @chunks = ( $r->[2] // '' ) }
        my $file = File::Spec->catfile( $home, 'wire612.bin' );
        open my $wfh, '>', $file or die "wire file: $!";
        binmode $wfh;
        my $written = eval { syswrite( $wfh, $_ ) for @chunks; 1 };
        my $write_err = $@;
        close $wfh;
        return ( $r->[0], $written ? $disk_bytes->($file) : '', $write_err || $stream_err );
    };
    my $param_code612 =
      q{print 'P612='; print( params()->{q} // '' ); print ' '; print( params()->{c} // '' ); print '=END612';};
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my $token = Developer::Dashboard::Codec::encode_payload($param_code612);
        my ( $status, $bytes, $error ) = $wire_stream->(
            path  => '/ajax',
            query => 'token=' . uri_escape($token)
              . '&q=' . uri_escape_utf8($zh612) . '&c=' . uri_escape_utf8($cafe612) );
        ok( defined $status && $status == 200
              && index( $bytes, encode( 'UTF-8', "P612=$zh612 $cafe612=END612" ) ) >= 0
              && defined eval { decode( 'UTF-8', $bytes, FB_CROAK ) }
              && $bytes !~ /Wide character/,
            '612 ajax: a transient streamed Ajax printing a Chinese and cafe parameter syswrites whole as valid UTF-8 encoded exactly once, never a flagged wide chunk no socket can take or a lone Latin-1 cafe byte' )
          or diag 'answered ' . ( $status // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $bytes, 0, 80 ) ) . '; ' . substr( $error // '', 0, 160 );
    }
    {
        open my $cfh612, '>', "$root612/ajax/child612.pl" or die "seed child ajax: $!";
        print {$cfh612} $param_code612;
        close $cfh612;
        my ( $status, $bytes, $error ) = $wire_stream->(
            path  => '/ajax/child612.pl',
            query => 'q=' . uri_escape_utf8($zh612) . '&c=' . uri_escape_utf8($cafe612) );
        ok( defined $status && $status == 200
              && index( $bytes, encode( 'UTF-8', "P612=$zh612 $cafe612=END612" ) ) >= 0
              && defined eval { decode( 'UTF-8', $bytes, FB_CROAK ) }
              && $bytes !~ /Wide character/,
            '612 ajax: the saved child twin, Chinese and cafe parameters printed by the real child process, streams clean UTF-8 encoded exactly once, no Wide character warning in the body and no lone Latin-1 cafe byte' )
          or diag 'answered ' . ( $status // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $bytes, 0, 120 ) ) . '; ' . substr( $error // '', 0, 160 );
    }

    # The tension is stated, not dodged: the plain CODE cell above
    # demands Chinese text printed clean, and these demand a plain
    # syswrite caller whole, j() bytes and raw UTF-8 bytes encoded
    # once, and a later block running. No single text handle and
    # no single byte handle answers all four; the shape that does
    # is tied or flag-aware, and which is the developer's.
    my $code_page612 = sub {
        my ( $id, @blocks ) = @_;
        my $instruction = "TITLE: T612\n$sep\nBOOKMARK: $id\n$sep\n"
          . join( "$sep\n", map { "$_\n" } @blocks )
          . "$sep\nHTML: <p>$id-mk</p>\n";
        my ( $response, $error ) = $root_render612->( $id, $instruction );
        return ( $response, $response ? $as_text612->( $response->[2] ) : '', $error );
    };
    {
        my ( $response, $body, $error ) = $code_page612->(
            'syswrite612',
            q{CODE0: syswrite( STDOUT, 'SYS612-ok' );},
            q{CODE1: print 'LATER612-ok';},
        );
        ok( $response && $response->[0] == 200
              && index( $body, 'SYS612-ok' ) >= 0
              && index( $body, 'LATER612-ok' ) >= 0
              && $body !~ /class="runtime-error"/,
            '612 code: a plain syswrite to STDOUT in CODE lands whole and the block after it runs, never a fatal handle death taking every later block with it' )
          or diag $response ? "answered $response->[0]; syswrite "
          . ( index( $body, 'SYS612-ok' ) >= 0 ? 1 : 0 ) . '; later '
          . ( index( $body, 'LATER612-ok' ) >= 0 ? 1 : 0 ) . '; runtime error '
          . ( $body =~ /class="runtime-error"/ ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    for my $case (
        [ 'j() JSON bytes', 'jbytes612', 'J612',
            "CODE0: print 'J612=' . j( { name => '$zh612' } ) . '=END612';" ],
        [ 'raw UTF-8 bytes', 'rawbytes612', 'RAW612',
            q{CODE0: print "RAW612=\xe4\xb8\xad\xe6\x96\x87=END612";} ],
        # The child programme carries no space and no quote of
        # either kind, its bytes spelled in hex: proof 1245 on
        # Windows answered 200 with no segment at all, and a
        # list-form system argument holding spaces and double
        # quotes is exactly what Win32 spawn quoting mangles,
        # so the fixture must not stand or fall on quoting the
        # product never promised. The child's own exit status
        # is printed after it, so a leg that still shows no
        # segment says whether the child ran: status 0 and no
        # bytes is the capture losing a subprocess, a true
        # fault, never a fixture excuse.
        [ 'a subprocess printing valid Chinese beside one invalid byte', 'mixbytes612', 'MIX612',
            q{CODE0: my $rc612 = system( $^X, '-e', 'binmode(STDOUT);print(pack(q(H*),q(4d49583631323de4b8ade69687ff3d454e44363132)))' ); print chr(10) . 'MIXRC612=' . ( defined $rc612 ? $rc612 : 'undef' );} ],
      )
    {
        my ( $label, $id, $mark, $code ) = @$case;
        my ( $response, $body, $error ) = $code_page612->( $id, $code );
        my ($segment) = $body =~ /\Q$mark\E=(.*?)=END612/s;
        $segment //= '';
        ok( $response && $response->[0] == 200
              && index( $segment, $zh612 ) >= 0
              && index( $segment, "\x{e4}\x{b8}\x{ad}" ) < 0
              && $body !~ /class="runtime-error"/,
            "612 code: $label in CODE stands in the page with the Chinese exact, encoded exactly once, never double-encoded or mojibake on the join" )
          or diag $response ? "answered $response->[0]; segment codepoints "
          . join( ',', map { sprintf '%X', ord } split //, substr( $segment, 0, 40 ) )
          . '; child status ' . ( $body =~ /MIXRC612=(-?\d+|undef)/ ? $1 : 'none' )
          . '; marker ' . ( index( $body, $mark ) >= 0 ? 1 : 0 )
          . '; runtime error ' . ( $body =~ /class="runtime-error"/ ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }

    # Hostile read, the tied handle's own contract. Captured
    # CODE and the saved Ajax child only: the transient streamed
    # handle's faces of these are pre-existing and flagged in
    # the POD, never pinned here. PRINT dropped say's newline
    # and both separators; no OPEN made Capture::Tiny inside
    # CODE fatal; an overloaded object printing Chinese died
    # wide and leaked its path; CLOSE a no-op held a daemon's
    # stream open; BINMODE swallowed UTF-16LE and :crlf in
    # silence; a nonblocking syswrite claimed bytes the pipe
    # never took; seek and eof probes died outright; fileno
    # named a close-on-exec dup no subprocess inherits; and
    # printf under no warnings warned anyway, from the handle's
    # own file. Markers are built at run time, so source echoed
    # in an error can never answer for output.
    my $saved612 = sub {
        my ( $name, $code ) = @_;
        open my $fh, '>', "$root612/ajax/$name" or die "seed $name: $!";
        print {$fh} $code;
        close $fh;
        return $wire_stream->( path => "/ajax/$name" );
    };
    my $say612 = q{use feature 'say'; say 'SAY'.'612'; }
      . q{{ local $, = '-F'.'612-'; local $\ = '-R'.'612'; print 'A'.'612', 'B'.'612'; } }
      . q{print '=END'.'612';};
    {
        my ( $response, $body, $error ) = $code_page612->( 'saycode612', "CODE0: $say612" );
        ok( $response && $response->[0] == 200
              && index( $body, "SAY612\nA612-F612-B612-R612=END612" ) >= 0
              && $body !~ /class="runtime-error"/,
            '612 code: say keeps its newline and print keeps both separators, $, between the parts and $\ after them, never dropped by the tied PRINT' )
          or diag $response ? "answered $response->[0]; exact "
          . ( index( $body, "SAY612\nA612-F612-B612-R612=END612" ) >= 0 ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
        my ( $status, $bytes, $wire_err ) = $saved612->( 'say612.pl', $say612 );
        ok( defined $status && $status == 200
              && index( $bytes, "SAY612\nA612-F612-B612-R612=END612" ) >= 0,
            '612 ajax: the saved twin, say and both separators whole on the wire, newline, $, and $\ alike' )
          or diag 'answered ' . ( $status // 'none' ) . '; bytes '
          . substr( $bytes, 0, 120 ) . '; ' . substr( $wire_err // '', 0, 160 );
    }
    {
        my ( $response, $body, $error ) = $code_page612->(
            'capture612',
            q{CODE0: use Capture::Tiny qw(capture_stdout); my $o612 = capture_stdout { print 'IN'.'612' }; }
              . q{print 'CAP'.'612=' . $o612 . '=END'.'612';} );
        ok( $response && $response->[0] == 200
              && index( $body, 'CAP612=IN612=END612' ) >= 0
              && $body !~ /class="runtime-error"/ && !$leaks->($body),
            '612 code: Capture::Tiny capture_stdout inside CODE captures its own print whole and the page stands, never a fatal tied handle with no OPEN' )
          or diag $response ? "answered $response->[0]; exact "
          . ( index( $body, 'CAP612=IN612=END612' ) >= 0 ? 1 : 0 )
          . '; runtime error ' . ( $body =~ /class="runtime-error"/ ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        my ( $response, $body, $error ) = $code_page612->(
            'overload612',
            q{CODE0: { package Ov612; use overload q{""} => sub { "\x{4e2d}\x{6587}" . 'OV'.'612' }; } }
              . q{print 'OVL'.'612=', bless( {}, 'Ov612' ), '=END'.'612';} );
        ok( $response && $response->[0] == 200
              && index( $body, "OVL612=${zh612}OV612=END612" ) >= 0
              && $body !~ /Wide character/ && $body !~ /class="runtime-error"/
              && !$leaks->($body),
            '612 code: an overloaded object stringifying to Chinese prints exact, encoded once, never a Wide character death leaking a path' )
          or diag $response ? "answered $response->[0]; exact "
          . ( index( $body, "OVL612=${zh612}OV612=END612" ) >= 0 ? 1 : 0 )
          . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 )
          . '; leaks ' . ( $leaks->($body) ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    # Binmode table ruled out of issue 626 (Ryan, 19 Dec 2026,
    # issue 626 comment 7866091661): these two cells were green
    # on master and stand as 612 regression only, no new 626
    # binmode requirement and no further table pinned.
    for my $case (
        [ 'UTF-16LE', 'utf16612.pl', ':encoding(UTF-16LE)',
            q{print 'U'.'612Z';}, encode( 'UTF-16LE', 'U612Z' ) ],
        [ ':crlf', 'crlf612.pl', ':crlf',
            q{print 'L'.'612' . chr(10) . 'M'.'612' . chr(10);}, "L612\r\nM612\r\n" ],
      )
    {
        my ( $label, $name, $layer, $emit, $want ) = @$case;
        my ( $status, $bytes, $wire_err ) = $saved612->( $name,
            "my \$r612 = eval { binmode STDOUT, '$layer' }; "
              . q~if ( !$r612 ) { print 'REF'.'USED612'; } else { ~ . $emit . ' }' );
        ok( defined $status && $status == 200
              && ( index( $bytes, $want ) >= 0 || index( $bytes, 'REFUSED612' ) >= 0 ),
            "612 ajax: binmode $label either spells the layer's own bytes on the wire or refuses visibly, never swallowed in silence" )
          or diag 'answered ' . ( $status // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $bytes, 0, 60 ) ) . '; ' . substr( $wire_err // '', 0, 160 );
    }
    {
        my ( $response, $body, $error ) = $code_page612->(
            'probe612',
            q{CODE0: my $s612 = seek( STDOUT, 0, 1 ); my $e612 = eof(STDOUT); print 'PROBE'.'612-ok';} );
        local $TODO = 'Ryan ruling 19 Dec 2026 issue 626 comment 7866091661: probe612 seek/eof explicitly ruled out of 626, plain Perl handle/layer semantics not this capture defect; a TODO pass is to be reported, never accepted silently';
        ok( $response && $response->[0] == 200
              && index( $body, 'PROBE612-ok' ) >= 0
              && $body !~ /class="runtime-error"/ && $body !~ /locate object method/,
            '612 code: seek and eof probes on STDOUT answer, whatever they answer, and the block runs on, never a death for asking' )
          or diag $response ? "answered $response->[0]; marker "
          . ( index( $body, 'PROBE612-ok' ) >= 0 ? 1 : 0 )
          . '; runtime error ' . ( $body =~ /class="runtime-error"/ ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        my ( $response, $body, $error ) = $code_page612->(
            'printfwarn612',
            q{CODE0: { no warnings; printf 'PF'.'612=%d=END'.'612', 'abc'; }} );
        ok( $response && $response->[0] == 200
              && index( $body, 'PF612=0=END612' ) >= 0
              && $body !~ /isn.t numeric/ && $body !~ /StreamHandle/
              && !$leaks->($body),
            '612 code: printf under no warnings stays quiet whole, never a warning from the handle own file leaking its path into the page' )
          or diag $response ? "answered $response->[0]; exact "
          . ( index( $body, 'PF612=0=END612' ) >= 0 ? 1 : 0 )
          . '; numeric warning ' . ( $body =~ /isn.t numeric/ ? 1 : 0 )
          . '; leaks ' . ( $leaks->($body) ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }
    SKIP: {
        skip 'background spawn, fcntl and descriptor inheritance are POSIX faces here', 3
          if $^O eq 'MSWin32';
        # Load-proof, no clock bound: the daemon sleeps 30 and
        # the worker names its pid, so the stream ending with
        # the worker is judged by the answer standing while
        # the daemon still lives. A pipe the daemon holds can
        # only answer once it is dead, however slow the box,
        # and child startup under load can no longer red a
        # stream that ended right. Elapsed is diag alone.
        require Time::HiRes;
        my $started = Time::HiRes::time();
        my ( $status, $bytes, $wire_err ) = $saved612->( 'daemon612.pl',
            q{system( $^X . q{ -e 'close STDOUT; close STDERR; sleep 30' & echo DAEPID612=$!} ); }
              . q{print 'DAE'.'612-ok';} );
        my $elapsed = Time::HiRes::time() - $started;
        my ($daemon_pid612) = $bytes =~ /DAEPID612=(\d+)/;
        my $daemon_alive612 = $daemon_pid612 && kill( 0, $daemon_pid612 ) ? 1 : 0;
        kill 9, $daemon_pid612 if $daemon_pid612;
        ok( defined $status && $status == 200
              && index( $bytes, 'DAE612-ok' ) >= 0 && $daemon_alive612,
            '612 ajax: a daemon spawned inheriting the stream, both standard handles closed, sleeping past the request - the stream ends with the worker and answers while the daemon still lives, never held open by a close that did nothing' )
          or diag 'answered ' . ( $status // 'none' ) . '; elapsed '
          . sprintf( '%.2f', $elapsed ) . '; daemon pid ' . ( $daemon_pid612 // 'none' )
          . "; alive $daemon_alive612; bytes " . substr( $bytes, 0, 80 )
          . '; ' . substr( $wire_err // '', 0, 160 );

        my ( $nb_status, $nb_bytes, $nb_err ) = $saved612->( 'nonblock612.pl',
            q{use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK); my $fl612 = fcntl( STDOUT, F_GETFL, 0 ); }
              . q{fcntl( STDOUT, F_SETFL, $fl612 | O_NONBLOCK ); }
              . q{my $n612 = syswrite( STDOUT, 'x' x 200000 ); $n612 = 0 if !defined $n612; }
              . q{fcntl( STDOUT, F_SETFL, $fl612 ); }
              . q{print chr(10) . 'RET'.'612=' . $n612 . chr(10);} );
        my ($claimed) = $nb_bytes =~ /RET612=(\d+)/;
        my $on_wire = () = $nb_bytes =~ /x/g;
        ok( defined $nb_status && $nb_status == 200
              && defined $claimed && $claimed > 0 && $claimed == $on_wire,
            '612 ajax: a nonblocking syswrite past the pipe buffer claims exactly the bytes the wire took, a retry loop writing them all passing the same way, never the whole buffer claimed over a partial write' )
          or diag 'answered ' . ( $nb_status // 'none' ) . '; claimed '
          . ( $claimed // 'none' ) . "; x on wire $on_wire; " . substr( $nb_err // '', 0, 160 );

        my ( $response, $body, $error ) = $code_page612->(
            'inherit612',
            q{CODE0: my $fd612 = fileno(STDOUT); }
              . q{system( $^X, '-e', 'open my $f, ">&=", ' . $fd612 . ' or exit 3; print $f "INH" . "612-ok";' );} );
        ok( $response && $response->[0] == 200
              && index( $body, 'INH612-ok' ) >= 0
              && $body !~ /class="runtime-error"/,
            '612 code: fileno STDOUT names a descriptor a subprocess inherits and writes through whole, never a close-on-exec dup closed at the exec' )
          or diag $response ? "answered $response->[0]; marker "
          . ( index( $body, 'INH612-ok' ) >= 0 ? 1 : 0 )
          : 'died: ' . substr( $error // '', 0, 160 );
    }

    # Hostile read, the tied handle's OPEN and its neighbours.
    # OPEN handed its arguments to open in scalar context, so a
    # three-argument open opened the count: a file named 2 in the
    # working directory, append, dup, pipe list, scalar and
    # encoding all broken or refused for the wrong reason, and
    # no pipe pid ever answered. A pipe close waited on a child
    # whose write end the standard descriptor still held; a
    # daemon redirecting to /dev/null held the stream pipes; a
    # second close killed a descriptor since reused; the read
    # faces died naming the handle's own internals; syswrite
    # wrote a negative length, swallowed an offset past the
    # string and claimed bytes for characters; and printf
    # joined text and bytes in sprintf first, mojibake on the
    # wire. Saved Ajax children throughout, verdicts in files
    # the child writes itself where its STDOUT stands redirected,
    # alarms where a fault hangs so the cell reds instead of the
    # suite. POSIX faces, plainly: background spawn, descriptors, pipes.
    SKIP: {
        skip 'background spawn, descriptors and pipes are POSIX faces here', 13
          if $^O eq 'MSWin32';
        my $hdir612 = File::Spec->catdir( $home, 'handle612' );
        make_path($hdir612);
        open my $sink612, '>', "$hdir612/sink612.pl" or die "seed sink: $!";
        print {$sink612} q{local $/; my $in = <STDIN> // ''; open my $o, '>', $ARGV[0] or exit 3; print {$o} $in; close $o;};
        close $sink612;
        # A redirection or a close ends the stream pipe, and the
        # parent tidying a finished stream must not race the
        # child still writing its verdict: the child holds a dup
        # of the stream until its own last line. The daemon cell
        # below holds nothing, that being its whole point.
        my $hcode612 = sub {
            my ( $name, $code ) = @_;
            return $saved612->( $name,
                q{require POSIX; my $keep612 = POSIX::dup(1); } . $code
                  . q{ POSIX::close($keep612);} );
        };
        my $result612 = sub {
            my ($name) = @_;
            return q~sub res612 { open my $r612, '>', '~ . "$hdir612/$name"
              . q~' or return; print {$r612} $_[0]; close $r612; } ~;
        };

        make_path("$hdir612/cwd612");
        $hcode612->( 'openfile612.pl',
            "chdir '$hdir612/cwd612'; my \$o612 = open STDOUT, '>', '$hdir612/out612.txt'; "
              . q{if ($o612) { print 'FILE'.'612-ok'; }} );
        ok( $disk_bytes->("$hdir612/out612.txt") eq 'FILE612-ok'
              && !-e "$hdir612/cwd612/2",
            '612 handle: a three-argument open to a file writes that file whole and mints no file named 2 in the working directory, the argument count never the destination' )
          or diag 'file [' . $disk_bytes->("$hdir612/out612.txt") . ']; cwd 2 '
          . ( -e "$hdir612/cwd612/2" ? 1 : 0 );

        open my $seed612, '>', "$hdir612/app612.txt" or die "seed append: $!";
        print {$seed612} 'OLD612-';
        close $seed612;
        $hcode612->( 'openapp612.pl',
            "my \$o612 = open STDOUT, '>>', '$hdir612/app612.txt'; "
              . q{if ($o612) { print 'NEW'.'612'; }} );
        ok( $disk_bytes->("$hdir612/app612.txt") eq 'OLD612-NEW612',
            '612 handle: a three-argument append keeps what stood and adds whole, never truncated or refused' )
          or diag 'file [' . $disk_bytes->("$hdir612/app612.txt") . ']';

        $hcode612->( 'opendup612.pl',
            "open my \$f612, '>', '$hdir612/dup612.txt'; "
              . q{my $o612 = open STDOUT, '>&', $f612; if ($o612) { print 'DUP'.'612-ok'; }} );
        ok( $disk_bytes->("$hdir612/dup612.txt") eq 'DUP612-ok',
            '612 handle: a three-argument dup onto a standing handle writes through it whole' )
          or diag 'file [' . $disk_bytes->("$hdir612/dup612.txt") . ']';

        $hcode612->( 'openscalar612.pl',
            $result612->('scalar612.txt')
              . q{my $s612 = ''; my $o612 = open STDOUT, '>', \$s612; }
              . q{if ($o612) { print 'SCA'.'612-ok'; } res612($s612);} );
        { local $TODO = 'Ryan ruling 19 Dec 2026 issue 626 comment 7866091661: openscalar612 explicitly ruled out of 626, plain Perl handle/layer semantics not this capture defect; a TODO pass is to be reported, never accepted silently';
        ok( $disk_bytes->("$hdir612/scalar612.txt") eq 'SCA612-ok',
            '612 handle: an open onto a scalar reference captures the print whole in that scalar, no descriptor invented for it' )
          or diag 'scalar [' . $disk_bytes->("$hdir612/scalar612.txt") . ']'; }

        $hcode612->( 'openenc612.pl',
            $result612->('enc612.txt')
              . "my \$o612 = eval { open STDOUT, '>:encoding(UTF-16LE)', '$hdir612/enc-out612.bin' }; "
              . q{if ( !$o612 ) { res612('REFUSED612'); } else { print 'U'.'612Z'; close STDOUT; res612('WROTE612'); }} );
        { local $TODO = 'Ryan ruling 19 Dec 2026 issue 626 comment 7866091661: openenc612 UTF-16LE explicitly ruled out of 626, plain Perl handle/layer semantics not this capture defect; a TODO pass is to be reported, never accepted silently';
        ok( $disk_bytes->("$hdir612/enc-out612.bin") eq encode( 'UTF-16LE', 'U612Z' ),
            '612 handle: an open carrying an encoding layer spells that encoding on disk whole, as a real handle does, never raw bytes under a layer the caller asked for or a refusal for a count' )
          or diag 'verdict [' . $disk_bytes->("$hdir612/enc612.txt") . ']; bytes hex '
          . unpack( 'H*', $disk_bytes->("$hdir612/enc-out612.bin") ); }

        $hcode612->( 'openpipe612.pl',
            $result612->('pipe612.txt')
              . q{require POSIX; $SIG{ALRM} = sub { res612('HANG612'); POSIX::_exit(0); }; alarm 4; }
              . "my \$p612 = open STDOUT, '|-' , \$^X, '$hdir612/sink612.pl', '$hdir612/pipe-out612.txt'; "
              . q{if ($p612) { print 'PIPE'.'612-ok'; close STDOUT; } alarm 0; }
              . q{res612( 'pid=' . ( defined $p612 ? $p612 : 'undef' ) );} );
        my ($pipe_pid612) = $disk_bytes->("$hdir612/pipe612.txt") =~ /pid=(\d+)/;
        ok( defined $pipe_pid612 && $pipe_pid612 > 1
              && $disk_bytes->("$hdir612/pipe-out612.txt") eq 'PIPE612-ok',
            '612 handle: a list pipe open answers the child pid itself and the child takes the print whole, never a count, a bare true or a hang at the close' )
          or diag 'verdict [' . $disk_bytes->("$hdir612/pipe612.txt") . ']; sink ['
          . $disk_bytes->("$hdir612/pipe-out612.txt") . ']';

        $hcode612->( 'pipeclose612.pl',
            $result612->('pipeclose612.txt')
              . q{require POSIX; $SIG{ALRM} = sub { res612('HANG612'); POSIX::_exit(0); }; }
              . "my \$o612 = open STDOUT, \"| \$^X $hdir612/sink612.pl $hdir612/close-out612.txt\"; "
              . q{if ($o612) { print 'CLOSE'.'612-ok'; alarm 4; close STDOUT; alarm 0; } res612('DONE612');} );
        ok( $disk_bytes->("$hdir612/pipeclose612.txt") eq 'DONE612'
              && $disk_bytes->("$hdir612/close-out612.txt") eq 'CLOSE612-ok',
            '612 handle: closing a pipe STDOUT ends it, the child seeing end of file and the close returning, never a wait on a child whose write end the standard descriptor still holds' )
          or diag 'verdict [' . $disk_bytes->("$hdir612/pipeclose612.txt") . ']; sink ['
          . $disk_bytes->("$hdir612/close-out612.txt") . ']';

        # The twin of the closed-handles daemon above, judged
        # the same load-proof way: the answer standing while
        # the sleeping daemon still lives, no clock bound.
        require Time::HiRes;
        my $daemon_started612 = Time::HiRes::time();
        my ( $daemon_status612, $daemon_bytes612 ) = $saved612->( 'daemonnull612.pl',
            q{system( $^X . q{ -e 'open STDOUT, q{>}, q{/dev/null}; open STDERR, q{>}, q{/dev/null}; sleep 30' & echo DAENPID612=$!} ); }
              . q{print 'DAEN'.'612-ok';} );
        my $daemon_elapsed612 = Time::HiRes::time() - $daemon_started612;
        my ($daemon_null_pid612) = $daemon_bytes612 =~ /DAENPID612=(\d+)/;
        my $daemon_null_alive612 =
          $daemon_null_pid612 && kill( 0, $daemon_null_pid612 ) ? 1 : 0;
        kill 9, $daemon_null_pid612 if $daemon_null_pid612;
        ok( defined $daemon_status612 && $daemon_status612 == 200
              && index( $daemon_bytes612, 'DAEN612-ok' ) >= 0 && $daemon_null_alive612,
            '612 handle: a daemon redirecting both standard handles to /dev/null and sleeping past the request holds no stream pipe, the answer standing while it still lives, the old dup gone with the redirection' )
          or diag 'answered ' . ( $daemon_status612 // 'none' ) . '; elapsed '
          . sprintf( '%.2f', $daemon_elapsed612 )
          . '; daemon pid ' . ( $daemon_null_pid612 // 'none' )
          . "; alive $daemon_null_alive612";

        $hcode612->( 'doubleclose612.pl',
            $result612->('doubleclose612.txt')
              . q{close STDOUT; }
              . "open my \$f612, '>', '$hdir612/reused612.txt'; "
              . q{my $fd612 = fileno($f612); close STDOUT; }
              . q{my $ok612 = print {$f612} 'REUSED'.'612-ok'; close $f612; }
              . q{res612( 'fd=' . ( $fd612 // 'none' ) . ' ok=' . ( $ok612 ? 1 : 0 ) );} );
        ok( $disk_bytes->("$hdir612/reused612.txt") eq 'REUSED612-ok',
            '612 handle: a second close of STDOUT kills nothing, a file since opened on the reused descriptor writing whole' )
          or diag 'verdict [' . $disk_bytes->("$hdir612/doubleclose612.txt") . ']; file ['
          . $disk_bytes->("$hdir612/reused612.txt") . ']';

        my ( $read_status612, $read_bytes612 ) = $hcode612->( 'readfaces612.pl',
            q{my @e612; my $b612 = ''; }
              . q{eval { my $x612 = <STDOUT>; 1 } or push @e612, $@; }
              . q{eval { getc(STDOUT); 1 } or push @e612, $@; }
              . q{eval { sysread( STDOUT, $b612, 10 ); 1 } or push @e612, $@; }
              . q{eval { read( STDOUT, $b612, 10 ); 1 } or push @e612, $@; }
              . q{print 'READ'.'612=' . ( grep { /locate object method|StreamHandle/ } @e612 ) . '=END'.'612';} );
        ok( defined $read_status612 && $read_status612 == 200
              && index( $read_bytes612, 'READ612=0=END612' ) >= 0
              && $read_bytes612 !~ /locate object method|StreamHandle/,
            '612 handle: the read faces of STDOUT - readline, getc, sysread and read - answer as a write handle answers, never a death naming the tied internals' )
          or diag 'answered ' . ( $read_status612 // 'none' ) . '; bytes '
          . substr( $read_bytes612, 0, 160 );

        my ( $sw_status612, $sw_bytes612 ) = $hcode612->( 'syswriteshapes612.pl',
            q{print 'OFF'.'612='; syswrite( STDOUT, 'abcdef', 3, 2 ); }
              . q{print '=NEGOFF'.'612='; syswrite( STDOUT, 'abcdef', 2, -2 ); }
              . q{my $n612 = eval { syswrite( STDOUT, 'ZZZZZZ', -2 ) }; }
              . q{my $neg612 = ( $@ || !defined $n612 ) ? 'refused' : 'wrote'; }
              . q{my $p612 = eval { syswrite( STDOUT, 'QQQ', 2, 10 ) }; }
              . q{my $past612 = ( $@ || !defined $p612 ) ? 'refused' : 'wrote'; }
              . q{print '=NEG'.'612=' . $neg612 . '=PAST'.'612=' . $past612 . '=END'.'612';} );
        ok( defined $sw_status612 && $sw_status612 == 200
              && index( $sw_bytes612, 'OFF612=cde=NEGOFF612=ef=NEG612=refused=PAST612=refused=END612' ) >= 0
              && $sw_bytes612 !~ /ZZZ|QQQ/,
            '612 handle: syswrite honours its offset, a negative one included, and refuses a negative length and an offset past the string in the open, never bytes written for either or silence' )
          or diag 'answered ' . ( $sw_status612 // 'none' ) . '; bytes '
          . substr( $sw_bytes612, 0, 200 );

        my ( $wide_status612, $wide_bytes612 ) = $hcode612->( 'syswritewide612.pl',
            q{print 'W'.'612='; my $n612 = eval { syswrite( STDOUT, "\x{4e2d}\x{6587}" ) }; }
              . q{my $v612 = ( $@ || !defined $n612 ) ? 'refused' : $n612; }
              . q{print '=RET'.'612=' . $v612 . '=END'.'612';} );
        ok( defined $wide_status612 && $wide_status612 == 200
              && ( index( $wide_bytes612, 'W612==RET612=refused=END612' ) >= 0
                || index( $wide_bytes612,
                    encode( 'UTF-8', "W612=$zh612" ) . '=RET612=2=END612' ) >= 0 ),
            '612 handle: a wide syswrite is refused whole or writes the characters exact claiming the characters it consumed, never a byte count no retry loop can spend' )
          or diag 'answered ' . ( $wide_status612 // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $wide_bytes612, 0, 80 ) );

        my ( $pf_status612, $pf_bytes612 ) = $hcode612->( 'printfmix612.pl',
            q{printf 'PF'.'612=%s|%s=END'.'612', "\x{4e2d}\x{6587}", "\xe4\xb8\xad\xe6\x96\x87";} );
        local $TODO = 'Ryan ruling 19 Dec 2026 issue 626 comment 7866091661: printfmix612 explicitly ruled out of 626, plain Perl handle/layer semantics not this capture defect; a TODO pass is to be reported, never accepted silently';
        ok( defined $pf_status612 && $pf_status612 == 200
              && index( $pf_bytes612, encode( 'UTF-8', "PF612=$zh612|$zh612=END612" ) ) >= 0,
            '612 handle: printf over flagged text beside raw UTF-8 bytes spells both exact on the wire, each part judged alone, never the bytes upgraded in sprintf to mojibake' )
          or diag 'answered ' . ( $pf_status612 // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $pf_bytes612, 0, 80 ) );
    }

    # Hostile read, the regressions beside the handle. A handler
    # literal concatenated with a decoded parameter upgraded the
    # literal bytes to mojibake, saved and token alike; the
    # render marker hijacked an ordinary edit and source into a
    # 404 for a nested id nobody named; a skill raw URL forwarded
    # the editor marker outside; an action id of 0 was falsy and
    # answered 404; and standing pages spelled a%0A and a%7F,
    # percent literal in the file name, vanished under a second
    # decode.
    {
        my $lit612 = "print 'LIT612=$zh612 ' . ( params()->{q} // '' ) . '=END612';";
        open my $lfh612, '>', "$root612/ajax/lit612.pl" or die "seed literal ajax: $!";
        binmode $lfh612;
        print {$lfh612} encode( 'UTF-8', $lit612 );
        close $lfh612;
        my ( $status, $bytes, $error ) = $wire_stream->(
            path => '/ajax/lit612.pl', query => 'q=' . uri_escape_utf8($zh612) );
        # Both literal twins in this block are issue 626 cells, un-TODOed per comment 7866091661.
        ok( defined $status && $status == 200
              && index( $bytes, encode( 'UTF-8', "LIT612=$zh612 $zh612=END612" ) ) >= 0,
            '612 ajax: a saved handler concatenating a Chinese literal with a Chinese parameter spells both exact, never the literal upgraded to mojibake' )
          or diag 'answered ' . ( $status // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $bytes, 0, 80 ) ) . '; ' . substr( $error // '', 0, 120 );

        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my $token612 = Developer::Dashboard::Codec::encode_payload($lit612);
        my ( $t_status, $t_bytes, $t_error ) = $wire_stream->(
            path  => '/ajax',
            query => 'token=' . uri_escape($token612) . '&q=' . uri_escape_utf8($zh612) );
        ok( defined $t_status && $t_status == 200
              && index( $t_bytes, encode( 'UTF-8', "LIT612=$zh612 $zh612=END612" ) ) >= 0,
            '612 ajax: the token twin, a Chinese literal concatenated with a Chinese parameter exact on the wire, never mojibake' )
          or diag 'answered ' . ( $t_status // 'none' ) . '; bytes hex '
          . unpack( 'H*', substr( $t_bytes, 0, 80 ) ) . '; ' . substr( $t_error // '', 0, 120 );
    }
    {
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction_for->( 'hijack612', 'hijack-612' ) ) );
        my ( $edited, $edit_err ) =
          $request->( path => '/app/hijack612/edit', query => 'dd_render=1' );
        ok( $edited && $edited->[0] == 200 && $edited->[2] =~ /id="instruction-form"/,
            '612 marker: an ordinary editor carrying dd_render opens the editor whole, the marker naming a nested render only where that page stands, never a 404' )
          or diag $edited ? "answered $edited->[0]" : "died: $edit_err";
        my ( $sourced, $source_err ) =
          $request->( path => '/app/hijack612/source', query => 'dd_render=1' );
        ok( $sourced && $sourced->[0] == 200 && $sourced->[2] =~ /hijack-612/,
            '612 marker: an ordinary source carrying dd_render answers the source whole, never a 404 for a nested id nobody named' )
          or diag $sourced ? "answered $sourced->[0]" : "died: $source_err";
    }
    {
        my $raw_dir612 = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
            'rawmark612', 'dashboards' );
        make_path($raw_dir612);
        open my $rfh612, '>', File::Spec->catfile( $raw_dir612, 'link612' )
          or die "seed skill raw url: $!";
        print {$rfh612} "https://example.test/p?keep=1\n";
        close $rfh612 or die "close skill raw url: $!";
        my ( $response, $error ) = $request->(
            path => '/app/rawmark612/link612', query => 'dd_render=1&extra=2' );
        my $location = $response ? ( $response->[3]{Location} // '' ) : '';
        ok( $response && $response->[0] == 302 && $location !~ /dd_render/
              && $location =~ /[?&]keep=1(?:&|\z)/ && $location =~ /[?&]extra=2(?:&|\z)/,
            '612 skill: a skill raw URL redirects with the editor marker stripped and every ordinary pair whole, never the marker leaked outside' )
          or diag "location $location $error";
    }
    {
        require Developer::Dashboard::ActionRunner;
        require Developer::Dashboard::PageResolver;
        make_path( $paths->config_root );
        open my $cfh612, '>', $paths->config_root . '/config.json'
          or die "provider config: $!";
        print {$cfh612} '{"providers":[{"id":"actzero612","page":{"id":"actzero612",'
          . '"title":"Act","layout":{"body":"act body"},"state":{"alpha":"zero612"},'
          . '"actions":[{"id":"0","label":"Zero","kind":"builtin",'
          . '"builtin":"page.state","safe":1}]}}]}';
        close $cfh612 or die "provider config: $!";
        my $act_config612  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
        my $act_actions612 = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
        my $act_app612     = Developer::Dashboard::Web::App->new(
            auth     => $auth,
            config   => $act_config612,
            pages    => $store,
            sessions => $sessions,
            actions  => $act_actions612,
            resolver => Developer::Dashboard::PageResolver->new(
                config => $act_config612, pages => $store, paths => $paths,
                actions => $act_actions612 ),
        );
        my $acted612 = eval {
            my $r = $act_app612->handle(
                path => '/app/actzero612/action/0', method => 'POST', body => '',
                remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
            [ $r->[0], _drain( $r->[2] ) ];
        };
        my $acted_err612 = $@;
        unlink $paths->config_root . '/config.json';
        ok( $acted612 && $acted612->[0] == 200 && $acted612->[1] =~ /zero612/,
            '612 action: an action id of 0 dispatches and runs whole, falsy never missing, never a 404' )
          or diag $acted612 ? "answered $acted612->[0]: " . substr( $acted612->[1], 0, 160 )
          : 'died: ' . substr( $acted_err612 // '', 0, 160 );
    }
    for my $case (
        [ 'a%0A612', 'pct-lf-612' ],
        [ 'a%7F612', 'pct-del-612' ],
      )
    {
        my ( $id, $marker ) = @$case;
        open my $pfh612, '>', "$root612/$id" or die "seed $id page: $!";
        print {$pfh612} $instruction_for->( $id, $marker );
        close $pfh612 or die "seed $id page: $!";
        my ( $rendered, $render_err ) = $request->( path => "/app/$id" );
        my ( $edited,   $edit_err )   = $request->( path => "/app/$id/edit" );
        ok( $listed->($id) && $renders->( $rendered, $marker )
              && $edited && $edited->[0] == 200 && $edited->[2] =~ /id="instruction-form"/,
            "612 standing: a page file spelled $id, percent literal in the name, is listed, renders and opens in the editor, never vanished under a second decode" )
          or diag 'listed ' . ( $listed->($id) ? 1 : 0 )
          . '; render ' . ( $rendered ? $rendered->[0] : "died $render_err" )
          . '; editor ' . ( $edited ? $edited->[0] : "died $edit_err" );
    }

    # Hostile read, the faults the marker and lock fixes introduced.
    # dd_render now names a nested render only where a saved page
    # stands, and a skill page is no saved page: a skill shipping
    # index, edit and source dashboards had its edit and source
    # pages' own Play answered with the index editor and the index
    # source, the nested page standing on disk the whole time. The
    # twin skill without them is the control the fix was for. A
    # skill raw URL whose whole saved query is the editor marker,
    # plain or percent-encoded, leaked it outside: stripping the
    # marker left nothing merged, and an empty merge left the saved
    # query untouched. And the lock refused the Tab mint behind a
    # preventDefault already taken, so focus could never leave a
    # locked field by keyboard.
    {
        my $seed_skill612 = sub {
            my ( $skill, $name, $content ) = @_;
            my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
                $skill, 'dashboards' );
            make_path($dir);
            open my $fh, '>', File::Spec->catfile( $dir, $name )
              or die "seed $skill/$name: $!";
            print {$fh} $content;
            close $fh or die "close $skill/$name: $!";
        };
        $seed_skill612->( 'nestskill612', 'index',
            $instruction_for->( 'nestskill612/index', 'nest-index-612' ) );
        $seed_skill612->( 'nestskill612', 'edit',
            $instruction_for->( 'nestskill612/edit', 'nest-editpage-612' ) );
        $seed_skill612->( 'nestskill612', 'source',
            $instruction_for->( 'nestskill612/source', 'nest-sourcepage-612' ) );
        $seed_skill612->( 'twinskill612', 'index',
            $instruction_for->( 'twinskill612/index', 'twin-index-612' ) );

        for my $case (
            [ 'edit',   'nest-editpage-612',
                'the index editor' ],
            [ 'source', 'nest-sourcepage-612',
                'the index source' ],
          )
        {
            my ( $name, $marker, $wrong ) = @$case;
            # The real editor for the nested page, its own
            # data-play-url, and the render marker appended exactly
            # as the served script appends it on Play.
            my ( $editor, $editor_err ) =
              $request->( path => "/app/nestskill612/$name/edit" );
            my ($play_url) = $editor ? $editor->[2] =~ /data-play-url="([^"]*)"/ : ();
            $play_url =~ s/&amp;/&/g if defined $play_url;
            my ( $played, $played_err );
            if ( defined $play_url && $play_url ne '' ) {
                my $destination = $play_url
                  . ( $play_url =~ /\?/ ? '&' : '?' ) . 'dd_render=1';
                my ( $path, $query ) = split /\?/, $destination, 2;
                ( $played, $played_err ) =
                  $request->( path => $path, query => $query );
            }
            ok( $editor && $editor->[0] == 200
                  && $editor->[2] =~ /id="instruction-form"/
                  && $editor->[2] =~ /\Q$marker\E/
                  && defined $play_url && $play_url ne ''
                  && $played && $played->[0] == 200
                  && $played->[2] =~ /\Q$marker\E/
                  && $played->[2] !~ /nest-index-612/
                  && $played->[2] !~ /id="instruction-form"/
                  && $played->[2] !~ /BOOKMARK:/,
                "612 skill: Play from the real editor of a skill $name dashboard standing beside its index, data-play-url carrying dd_render, renders the $name page whole, never $wrong for a page that stands" )
              or diag 'editor ' . ( $editor ? $editor->[0] : "died $editor_err" )
              . '; data-play-url ' . ( $play_url // 'none' )
              . '; played ' . ( $played ? $played->[0] : 'none ' . ( $played_err // '' ) )
              . '; marker ' . ( $played && $played->[2] =~ /\Q$marker\E/ ? 1 : 0 )
              . '; index ' . ( $played && $played->[2] =~ /nest-index-612/ ? 1 : 0 )
              . '; form ' . ( $played && $played->[2] =~ /id="instruction-form"/ ? 1 : 0 )
              . '; source text ' . ( $played && $played->[2] =~ /BOOKMARK:/ ? 1 : 0 );
        }
        {
            my ( $edited, $edit_err ) =
              $request->( path => '/app/twinskill612/edit', query => 'dd_render=1' );
            ok( $edited && $edited->[0] == 200
                  && $edited->[2] =~ /id="instruction-form"/
                  && $edited->[2] =~ /twin-index-612/,
                '612 skill: the twin skill with no edit dashboard, its ordinary editor carrying dd_render opens the index editor whole, never a 404 for a nested page nobody shipped' )
              or diag $edited ? "answered $edited->[0]" : "died: $edit_err";
            my ( $sourced, $source_err ) =
              $request->( path => '/app/twinskill612/source', query => 'dd_render=1' );
            ok( $sourced && $sourced->[0] == 200
                  && $sourced->[2] =~ /BOOKMARK:/
                  && $sourced->[2] =~ /twin-index-612/
                  && $sourced->[2] !~ /id="instruction-form"/,
                '612 skill: the twin skill with no source dashboard, its ordinary source carrying dd_render answers the index source whole, never a 404' )
              or diag $sourced ? "answered $sourced->[0]" : "died: $source_err";
        }
        for my $case (
            [ 'rawonly612', 'https://example.test/p?dd_render=1',
                'the editor marker alone' ],
            [ 'rawenc612', 'https://example.test/p?%64d_render=1',
                'the editor marker alone, its first letter percent-encoded as %64' ],
          )
        {
            my ( $skill, $target, $label ) = @$case;
            $seed_skill612->( $skill, 'link612', "$target\n" );
            my ( $response, $error ) = $request->(
                path => "/app/$skill/link612", query => 'dd_render=1' );
            my $location = $response ? ( $response->[3]{Location} // '' ) : '';
            ok( $response && $response->[0] == 302
                  && uri_unescape($location) !~ /dd_render/
                  && $location =~ m{\Ahttps://example\.test/p\??\z},
                "612 skill: a skill raw URL whose whole saved query is $label redirects 302 to the bare target, no marker leaked outside because stripping it left nothing to merge" )
              or diag "location $location $error";
        }

        SKIP: {
            skip 'node is not available on this machine', 1 if !command_in_path('node');
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'tabtrap612', 'old-612' ) ) );
            my ($edit) = $request->( path => '/app/tabtrap612/edit' );
            my $edit_html = $edit ? $edit->[2] : '';
            my ($page_script) =
              grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
            $page_script //= '';
            my ( $form_attrs, $form_html ) =
              $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            $form_attrs //= '';
            $form_html  //= '';
            my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
            my ($play_attrs) =
              $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
            my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
            my $decoded612 = sub {
                my ($value) = @_;
                return '' if !defined $value;
                $value =~ s/&lt;/</g;
                $value =~ s/&gt;/>/g;
                $value =~ s/&quot;/"/g;
                $value =~ s/&#39;/'/g;
                $value =~ s/&amp;/&/g;
                return $value;
            };
            my @inputs;
            while ( $form_html =~ /<input([^>]*)>/g ) {
                my $attrs = $1;
                my %input = map {
                    $_ => $decoded612->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] )
                } qw(id name value type);
                push @inputs, \%input
                  if $input{id} ne 'instruction-mode' && $input{name} ne '';
            }
            my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                scenarios    => ['real_tab_locked'],
                has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                play_url     => $decoded612->($play_url),
                form_action  => $decoded612->($form_action),
                inputs       => \@inputs,
                real_blocks  => 1,
                marker_a     => 'tabtrap612-a-612',
                marker_b     => 'tabtrap612-b-612',
            } );
            my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            my $f = $facts ? $facts->{real_tab_locked} : {};
            ok( $f->{titleFound} && $f->{tabTitleFound}
                  && ( !$f->{mainLocked}
                    || ( ( $f->{blocksAfter} // -1 ) == ( $f->{blocksBefore} // -2 )
                      && !$f->{tabEditorPrevented}
                      && !$f->{tabTitlePrevented} ) ),
                '612 lock: Tab on a locked editor and a locked title, the mint refused, leaves the key its default so focus moves on, never a preventDefault taken before the refusal and a focus trap behind the navigation' )
              or diag "node exit $exit: $err; main locked " . ( $f->{mainLocked} // 'none' )
              . '; blocks ' . ( $f->{blocksBefore} // 'none' ) . ' to '
              . ( $f->{blocksAfter} // 'none' )
              . '; editor prevented ' . ( $f->{tabEditorPrevented} // 'none' )
              . '; title prevented ' . ( $f->{tabTitlePrevented} // 'none' )
              . '; errors ' . JSON::PP->new->encode( $f->{errors} || [] );
        }
    }

    # Hostile read, the next round of introduced faults. Play
    # over a slow Save of the same text was dropped whole: the
    # submitted mode stands nowhere, so an edit submit and a
    # render submit look alike, the standing text is not unsaved,
    # and the press found nothing to do - no render, no pending
    # render, no feedback, the editor locked over a navigation
    # that may hang for good. Implicit Enter is the same edit
    # submit by another key. Play again over a slow Play is the
    # control: that render already stands, and no second carrier
    # is owed. Beside them the skill raw-URL merge splitting on
    # the ampersand alone, so a semicolon marker took the
    # ordinary pair beside it down or leaked inside its value,
    # saved and incoming alike; and a saved raw or internal
    # bookmark named edit or source, no editable page for the
    # standing guard to find, answered a blank editor or a 404
    # under dd_render where its skill twin redirects whole. The
    # ordinary editor and source under the same marker, no nested
    # page standing, stand pinned above as the other control.
    {
        SKIP: {
            skip 'node is not available on this machine', 4 if !command_in_path('node');
            my $decoded612 = sub {
                my ($value) = @_;
                return '' if !defined $value;
                $value =~ s/&lt;/</g;
                $value =~ s/&gt;/>/g;
                $value =~ s/&quot;/"/g;
                $value =~ s/&#39;/'/g;
                $value =~ s/&amp;/&/g;
                return $value;
            };
            my $drive612 = sub {
                my ( $id, $scenario ) = @_;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $id, 'old-612' ) ) );
                my ($edit) = $request->( path => "/app/$id/edit" );
                my $edit_html = $edit ? $edit->[2] : '';
                my ($page_script) =
                  grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
                $page_script //= '';
                my ( $form_attrs, $form_html ) =
                  $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
                $form_attrs //= '';
                $form_html  //= '';
                my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
                my ($button_attrs) =
                  $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
                my ($play_url) = ( $button_attrs // '' ) =~ /data-play-url="([^"]*)"/;
                my @inputs;
                while ( $form_html =~ /<input([^>]*)>/g ) {
                    my $attrs = $1;
                    my %input = map {
                        $_ => $decoded612->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] )
                    } qw(id name value type);
                    push @inputs, \%input
                      if $input{id} ne 'instruction-mode' && $input{name} ne '';
                }
                my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                    scenarios    => [$scenario],
                    has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                    play_url     => $decoded612->($play_url),
                    form_action  => $decoded612->($form_action),
                    inputs       => \@inputs,
                    real_blocks  => 1,
                    marker_a     => "$id-a-612",
                    marker_b     => "$id-b-612",
                } );
                my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
                return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
            };
            # A form submit is a navigation the vm captures, never
            # lands, so submits standing after the press are
            # replayed to the real app whole, exactly as the
            # rounds above judge them. The slow first submit is
            # never replayed: hung is the case, and a bare
            # navigation over it renders the old page on disk.
            my $replay_after612 = sub {
                my ($f) = @_;
                for my $submit ( grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 ) }
                    @{ $f->{submits} || [] } )
                {
                    my $destination = $submit->{action} // '';
                    $destination =~ s{\Ahttps?://[^/]+}{};
                    my ( $path, $query ) = split /\?/, $destination, 2;
                    $request->(
                        path   => $path,
                        ( defined $query ? ( query => $query ) : () ),
                        method => 'POST',
                        body   => join '&',
                        map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                          sort keys %{ $submit->{fields} || {} },
                    );
                }
            };
            my $rendered_after612 = sub {
                my ($f) = @_;
                return @{ $f->{navigations} || [] } > ( $f->{navsBeforeFinal} // 0 )
                  || grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 )
                      && ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} || [] };
            };
            my $facts612 = sub {
                my ($f) = @_;
                return 'locked ' . ( $f->{locked} // 'none' )
                  . '; submits ' . scalar @{ $f->{submits} || [] }
                  . ' (' . join( ',', map { $_->{mode} // '?' } @{ $f->{submits} || [] } ) . ')'
                  . '; fetches ' . scalar @{ $f->{fetches} || [] }
                  . '; beacons ' . scalar @{ $f->{beacons} || [] }
                  . '; navigations ' . scalar @{ $f->{navigations} || [] }
                  . ' after ' . ( $f->{navsBeforeFinal} // 'none' )
                  . '; alerts ' . scalar @{ $f->{alerts} || [] }
                  . '; errors ' . JSON::PP->new->encode( $f->{errors} || [] );
            };
            for my $case (
                [ 'slowsave612', 'real_play_over_slow_save_same',
                    'Save pressed, its edit submit standing slow or hung and the editor locked over it' ],
                [ 'slowenter612', 'real_play_over_slow_enter_same',
                    'implicit Enter, its edit submit standing slow or hung and the editor locked over it' ],
              )
            {
                my ( $id, $scenario, $label ) = @$case;
                my ( $f, $err ) = $drive612->( $id, $scenario );
                $replay_after612->($f);
                my $disk = eval { $store->read_saved_entry($id) } // '';
                ok( $f->{titleFound} && $disk =~ /\Q$id-a-612\E/
                      && $rendered_after612->($f),
                    "612 intent: $label, then Play on the same text with no new input - the press is answered, a render submit or a navigation standing over that text on disk, never silence because the submitted text was not unsaved and its mode stood nowhere" )
                  or diag "$err; disk typed " . ( $disk =~ /\Q$id-a-612\E/ ? 1 : 0 )
                  . '; ' . $facts612->($f);
            }
            {
                my ( $f, $err ) = $drive612->( 'slowplay612', 'real_play_again_slow_play_same' );
                my @carriers_after = grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 ) }
                  ( @{ $f->{submits} || [] }, @{ $f->{fetches} || [] },
                    @{ $f->{beacons} || [] } );
                ok( $f->{titleFound}
                      && ( @{ $f->{navigations} || [] }
                        || grep { ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} || [] } )
                      && !@carriers_after,
                    '612 intent: Play again over a slow Play of the same text, the control - the render already standing stays standing and the second press posts no duplicate carrier of any kind' )
                  or diag "$err; carriers after " . scalar(@carriers_after)
                  . '; ' . $facts612->($f);
            }
            {
                # CodeRabbit PR 613, probed on the code: the acked
                # bare GET records no submitted instruction, so
                # the navigating branch falls to its last arm and
                # starts the same render again, against its own
                # no-second-navigation guard. Same snapshot only:
                # a newer acked edit and the watchdog retry stand
                # pinned elsewhere in this file.
                my ( $f, $err ) = $drive612->( 'ackedget612', 'real_play_again_acked_get_same' );
                my @carriers_after = grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 ) }
                  ( @{ $f->{submits} || [] }, @{ $f->{fetches} || [] },
                    @{ $f->{beacons} || [] } );
                ok( $f->{titleFound}
                      && ( $f->{navsBeforeFinal} // 0 ) >= 1
                      && @{ $f->{navigations} || [] } == ( $f->{navsBeforeFinal} // 0 )
                      && !@carriers_after,
                    '612 intent: an edit acked on the blur, Play opening the render by a slow bare GET, then Play again on the same snapshot - the standing render stays the one navigation, no second GET running the page CODE twice and no duplicate carrier' )
                  or diag "$err; carriers after " . scalar(@carriers_after)
                  . '; ' . $facts612->($f);
            }
        }

        my $seed_skill612 = sub {
            my ( $skill, $name, $content ) = @_;
            my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
                $skill, 'dashboards' );
            make_path($dir);
            open my $fh, '>', File::Spec->catfile( $dir, $name )
              or die "seed $skill/$name: $!";
            print {$fh} $content;
            close $fh or die "close $skill/$name: $!";
        };
        for my $case (
            [ 'semisave612', 'https://example.test/p?dd_render=1;a=1', 'dd_render=1',
                'a=1', 'a saved query dd_render=1;a=1, the marker first' ],
            [ 'semisaveb612', 'https://example.test/p?a=1;dd_render=1', 'dd_render=1',
                'a=1', 'a saved query a=1;dd_render=1, the ordinary pair first' ],
            [ 'semiin612', 'https://example.test/p?keep=1', 'dd_render=1;extra=2',
                'extra=2', 'an incoming dd_render=1;extra=2, the marker first' ],
            [ 'semiinb612', 'https://example.test/p?keep=1', 'extra=2;dd_render=1',
                'extra=2', 'an incoming extra=2;dd_render=1, the ordinary pair first' ],
            [ 'semitok612', 'https://example.test/p?dd_autosave_token=tok612;a=1',
                'dd_render=1', 'a=1',
                'a saved autosave token beside a=1 on a semicolon, the token first' ],
          )
        {
            my ( $skill, $target, $query, $pair, $label ) = @$case;
            $seed_skill612->( $skill, 'link612', "$target\n" );
            my ( $response, $error ) = $request->(
                path => "/app/$skill/link612", query => $query );
            my $location = $response ? ( $response->[3]{Location} // '' ) : '';
            ok( $response && $response->[0] == 302
                  && $location =~ /[?&]\Q$pair\E(?:&|\z)/
                  && ( $target !~ /keep=1/ || $location =~ /[?&]keep=1(?:&|\z)/ )
                  && uri_unescape($location) !~ /dd_render|dd_autosave_token|tok612/,
                "612 skill: a skill raw URL with $label redirects 302 with the ordinary pair whole and no editor marker or token anywhere in the unescaped Location, never split on the ampersand alone" )
              or diag "target $target; query $query; location $location $error";
        }

        $stand->( 'rawnest612/edit',   'https://example.test/edit612?keep=1' );
        $stand->( 'rawnest612/source', 'https://example.test/source612?keep=1' );
        $stand->( 'intnest612/edit',   '/app/outdead612' );
        $stand->( 'rawplain612',       'https://example.test/plain612?keep=1' );
        for my $case (
            [ '/app/rawnest612/edit', 'https://example.test/edit612', 'keep=1',
                'a saved external raw bookmark named edit' ],
            [ '/app/rawnest612/source', 'https://example.test/source612', 'keep=1',
                'a saved external raw bookmark named source' ],
            [ '/app/intnest612/edit', 'https://example.test/bookmark', 'from=saved',
                'a saved internal bookmark named edit, forwarded through its target' ],
            [ '/app/rawplain612', 'https://example.test/plain612', 'keep=1',
                'the plain saved raw bookmark beside them, the control' ],
          )
        {
            my ( $path, $destination, $pair, $label ) = @$case;
            my ( $response, $error ) = $request->(
                path => $path, query => 'dd_render=1&extra=2' );
            my $location = $response ? ( $response->[3]{Location} // '' ) : '';
            ok( $response && $response->[0] == 302
                  && index( $location, $destination ) == 0
                  && $location =~ /[?&]\Q$pair\E(?:&|\z)/
                  && $location =~ /[?&]extra=2(?:&|\z)/
                  && uri_unescape($location) !~ /dd_render/,
                "612 marker: $label, carrying dd_render, redirects 302 to its destination whole, every ordinary pair kept and the marker gone, never a blank editor or a 404 because no editable page stood under that name" )
              or diag "path $path; answered " . ( $response ? $response->[0] : 'none' )
              . "; location $location $error";
        }
    }

    # Hostile read, the round after the submitted mode. Client: a
    # skill page Played over a slow Save of the same text never
    # rendered at all - the re-carry is an autosave a skill page
    # is refused, the alert stood, the editor stayed locked and
    # every retry met the same refusal, where Play pressed
    # straight away renders the typed page whole. And a re-carry
    # refused 4xx on a saved page left the text standing nowhere:
    # Save again carried nothing and the page closed in silence,
    # no carrier and no warning, the edit submit that hung being
    # the only copy. Server: the bookmarks alias stripped in any
    # position, so a page literally named bookmarks under a team
    # folder lost its editor and source under the marker; a
    # disabled nested skill sharing a prefix with a shipping
    # dashboard 404ed that dashboard's own Play; a POST body
    # never stripped the way a query is, a semicolon marker
    # leaking inside the ordinary pair beside it or taking it
    # down; and the same semicolon marker in the runtime state
    # of every parsed page but a skill's, the token echoed in
    # the page or the ordinary pair gone. Outcome only: what
    # renders, what stands on disk, what a Location or a page
    # carries - the mechanism is the developer's.
    {
        my $seed612 = sub {
            my ( $skill, $name, $content ) = @_;
            my $file = File::Spec->catfile( $home, '.developer-dashboard', 'skills',
                $skill, 'dashboards', split m{/}, $name );
            make_path( dirname($file) );
            open my $fh, '>', $file or die "seed $skill/$name: $!";
            print {$fh} $content;
            close $fh or die "close $skill/$name: $!";
        };

        SKIP: {
            skip 'node is not available on this machine', 6 if !command_in_path('node');
            my $decoded612 = sub {
                my ($value) = @_;
                return '' if !defined $value;
                $value =~ s/&lt;/</g;
                $value =~ s/&gt;/>/g;
                $value =~ s/&quot;/"/g;
                $value =~ s/&#39;/'/g;
                $value =~ s/&amp;/&/g;
                return $value;
            };
            # The real served editor at a path, skill or saved
            # alike, its own action, data-play-url, inputs and
            # script bytes, the real blocks built by the script.
            my $drive612 = sub {
                my ( $path, $scenario, $marker ) = @_;
                my ($edit) = $request->( path => $path );
                my $edit_html = $edit ? $edit->[2] : '';
                my ($page_script) =
                  grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
                $page_script //= '';
                my ( $form_attrs, $form_html ) =
                  $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
                $form_attrs //= '';
                $form_html  //= '';
                my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
                my ($button_attrs) =
                  $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
                my ($play_url) = ( $button_attrs // '' ) =~ /data-play-url="([^"]*)"/;
                my @inputs;
                while ( $form_html =~ /<input([^>]*)>/g ) {
                    my $attrs = $1;
                    my %input = map {
                        $_ => $decoded612->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] )
                    } qw(id name value type);
                    push @inputs, \%input
                      if $input{id} ne 'instruction-mode' && $input{name} ne '';
                }
                my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                    scenarios    => [$scenario],
                    has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                    play_url     => $decoded612->($play_url),
                    form_action  => $decoded612->($form_action),
                    inputs       => \@inputs,
                    real_blocks  => 1,
                    marker_a     => $marker,
                    marker_b     => "$marker-b",
                } );
                my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
                return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
            };
            # Submits standing after the press, replayed to the
            # real app whole; the slow first submit is never
            # replayed, hung being the case, so nothing it alone
            # carried can pass a cell.
            my $replay_after612 = sub {
                my ($f) = @_;
                my @answered;
                for my $submit ( grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 ) }
                    @{ $f->{submits} || [] } )
                {
                    my $destination = $submit->{action} // '';
                    $destination =~ s{\Ahttps?://[^/]+}{};
                    my ( $path, $query ) = split /\?/, $destination, 2;
                    my ($response) = $request->(
                        path   => $path,
                        ( defined $query ? ( query => $query ) : () ),
                        method => 'POST',
                        body   => join '&',
                        map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                          sort keys %{ $submit->{fields} || {} },
                    );
                    push @answered, [ $submit, $response ];
                }
                return \@answered;
            };
            # The typed page rendered, however the press got
            # there: a render submit the real app answers 200
            # with the typed marker and no editor form, or a
            # navigation standing after the press that answers
            # the same. A bare navigation over the page as it
            # stood on disk carries no typed marker and passes
            # nothing; an alert is neither demanded nor refused.
            my $rendered_typed612 = sub {
                my ( $f, $marker, $answered ) = @_;
                for my $pair (@$answered) {
                    my ( $submit, $response ) = @$pair;
                    return 1
                      if ( $submit->{mode} // '' ) eq 'render'
                      && $response && $response->[0] == 200
                      && $response->[2] =~ /\Q$marker\E/
                      && $response->[2] !~ /id="instruction-form"/;
                }
                my @navs = @{ $f->{navigations} || [] };
                for my $nav ( @navs[ ( $f->{navsBeforeFinal} // 0 ) .. $#navs ] ) {
                    my $destination = $nav;
                    $destination =~ s{\Ahttps?://[^/]+}{};
                    next if $destination !~ m{\A/};
                    my ( $path, $query ) = split /\?/, $destination, 2;
                    my ($response) = $request->(
                        path => $path,
                        ( defined $query ? ( query => $query ) : () ) );
                    return 1
                      if $response && $response->[0] == 200
                      && $response->[2] =~ /\Q$marker\E/
                      && $response->[2] !~ /id="instruction-form"/;
                }
                return 0;
            };
            my $facts612 = sub {
                my ($f) = @_;
                return 'locked ' . ( $f->{locked} // 'none' )
                  . '; submits ' . scalar @{ $f->{submits} || [] }
                  . ' (' . join( ',', map { $_->{mode} // '?' } @{ $f->{submits} || [] } ) . ')'
                  . '; fetches ' . scalar @{ $f->{fetches} || [] }
                  . ' (' . join( ',', map { $_->{answerStatus} // $_->{outcome} // '?' }
                        @{ $f->{fetches} || [] } ) . ')'
                  . '; beacons ' . scalar @{ $f->{beacons} || [] }
                  . '; navigations ' . scalar @{ $f->{navigations} || [] }
                  . ' after ' . ( $f->{navsBeforeFinal} // 'none' )
                  . '; alerts ' . scalar @{ $f->{alerts} || [] }
                  . '; errors ' . JSON::PP->new->encode( $f->{errors} || [] );
            };

            $seed612->( 'skillslow612', 'page612',
                $instruction_for->( 'skillslow612/page612', 'skill-slow-old-612' ) );
            $seed612->( 'skilldirect612', 'page612',
                $instruction_for->( 'skilldirect612/page612', 'skill-direct-old-612' ) );
            {
                my ( $f, $err ) = $drive612->( '/app/skillslow612/page612/edit',
                    'real_slow_save_play_retry', 'skillslow-a-612' );
                my $answered = $replay_after612->($f);
                ok( $f->{titleFound} && $rendered_typed612->( $f, 'skillslow-a-612', $answered ),
                    '612 skill: a skill editor typed, Save standing slow or hung and the editor locked over it, then Play on the same text and Play again - the typed page renders whole, a render submit or a navigation over that text, never the refused autosave alerted and retried for ever with nothing rendered' )
                  or diag "$err; " . $facts612->($f);
            }
            {
                my ( $f, $err ) = $drive612->( '/app/skilldirect612/page612/edit',
                    'real_typed_play_direct', 'skilldirect-a-612' );
                my $answered = $replay_after612->($f);
                ok( $f->{titleFound} && $rendered_typed612->( $f, 'skilldirect-a-612', $answered ),
                    '612 skill: the same skill editor typed and Played straight away, the control - the typed page renders whole, so a typed skill page is a page Play can open' )
                  or diag "$err; " . $facts612->($f);
            }

            for my $case (
                [ 'recsave612', 'real_recarry_refused_save_then_save', 'save',
                    'Save standing slow or hung, Play re-carrying the text and that carrier refused 409 with nothing stored, then Save again' ],
                [ 'recclose612', 'real_recarry_refused_save_then_close', 'close',
                    'Save standing slow or hung, the Play re-carry refused 409, then the page closed' ],
                [ 'recentersave612', 'real_recarry_refused_enter_then_save', 'save',
                    'implicit Enter standing slow or hung, the Play re-carry refused 409, then Save again' ],
                [ 'rcenterclose612', 'real_recarry_refused_enter_then_close', 'close',
                    'implicit Enter standing slow or hung, the Play re-carry refused 409, then the page closed' ],
              )
            {
                my ( $id, $scenario, $ending, $label ) = @$case;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $id, 'old-612' ) ) );
                my ( $f, $err ) = $drive612->( "/app/$id/edit", $scenario, "$id-a-612" );
                $replay_after612->($f);
                my $disk = eval { $store->read_saved_entry($id) } // '';
                my $warned = grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' }
                  @{ $f->{beforeunload} || [] };
                ok( $f->{titleFound}
                      && ( $disk =~ /\Q$id-a-612\E/ || ( $ending eq 'close' && $warned ) ),
                    $ending eq 'close'
                    ? "612 refusal: $label - the text leaves on a carrier the real app stores whole or the close is warned, never closed in silence because a refused carrier was remembered as the text standing"
                    : "612 refusal: $label - that Save carries the text to disk whole, the real app answering it, never nothing because a refused carrier was remembered as the text standing" )
                  or diag "$err; disk typed " . ( $disk =~ /\Q$id-a-612\E/ ? 1 : 0 )
                  . '; warned ' . ( $warned ? 1 : 0 ) . '; ' . $facts612->($f);
            }
        }

        # The alias in its place and the literal name in its:
        # bookmarks leading is the alias, bookmarks under a
        # folder is a page somebody shipped.
        $seed612->( 'alias612', 'index',
            $instruction_for->( 'alias612/index', 'al-index-612' ) );
        $seed612->( 'alias612', 'team/bookmarks',
            $instruction_for->( 'alias612/team/bookmarks', 'al-teambm-612' ) );
        $seed612->( 'alias612', 'team/edit',
            $instruction_for->( 'alias612/team/edit', 'al-teamedit-612' ) );
        $seed612->( 'alias612', 'team/source',
            $instruction_for->( 'alias612/team/source', 'al-teamsource-612' ) );
        $seed612->( 'litbm612', 'index',
            $instruction_for->( 'litbm612/index', 'lit-index-612' ) );
        $seed612->( 'litbm612', 'bookmarks',
            $instruction_for->( 'litbm612/bookmarks', 'lit-bm-612' ) );
        {
            my ( $edited, $edit_err ) = $request->(
                path => '/app/alias612/team/bookmarks/edit', query => 'dd_render=1' );
            ok( $edited && $edited->[0] == 200
                  && $edited->[2] =~ /id="instruction-form"/
                  && $edited->[2] =~ /al-teambm-612/
                  && $edited->[2] !~ /al-teamedit-612/,
                '612 skill: a dashboard literally named bookmarks under a team folder, edit and source dashboards beside it, its editor carrying dd_render opens that page in the editor whole, never a 404 because the alias was stripped in any position' )
              or diag 'editor ' . ( $edited ? $edited->[0] : "died $edit_err" )
              . '; marker ' . ( $edited && $edited->[2] =~ /al-teambm-612/ ? 1 : 0 );
            my ( $sourced, $source_err ) = $request->(
                path => '/app/alias612/team/bookmarks/source', query => 'dd_render=1' );
            ok( $sourced && $sourced->[0] == 200
                  && $sourced->[2] =~ m{BOOKMARK: alias612/team/bookmarks}
                  && $sourced->[2] =~ /al-teambm-612/
                  && $sourced->[2] !~ /id="instruction-form"/,
                '612 skill: the same literal bookmarks dashboard, its source carrying dd_render answers that page source whole, never a 404 the same way' )
              or diag 'source ' . ( $sourced ? $sourced->[0] : "died $source_err" )
              . '; marker ' . ( $sourced && $sourced->[2] =~ /al-teambm-612/ ? 1 : 0 );
            my ( $aliased, $alias_err ) = $request->(
                path => '/app/alias612/bookmarks/team/edit', query => 'dd_render=1' );
            ok( $aliased && $aliased->[0] == 200
                  && $aliased->[2] =~ /al-teamedit-612/
                  && $aliased->[2] !~ /id="instruction-form"/,
                '612 skill: the true alias beside them, the control - bookmarks leading, then the team edit dashboard carrying dd_render, renders that nested page whole' )
              or diag 'alias ' . ( $aliased ? $aliased->[0] : "died $alias_err" )
              . '; marker ' . ( $aliased && $aliased->[2] =~ /al-teamedit-612/ ? 1 : 0 );
            my ( $literal, $literal_err ) = $request->(
                path => '/app/litbm612/bookmarks/edit', query => 'dd_render=1' );
            ok( $literal && $literal->[0] == 200
                  && $literal->[2] =~ /id="instruction-form"/
                  && $literal->[2] =~ /lit-bm-612/,
                '612 skill: a dashboard literally named bookmarks at the top, no edit dashboard shipped, its editor carrying dd_render opens that page whole, the literal face beside the alias' )
              or diag 'literal ' . ( $literal ? $literal->[0] : "died $literal_err" )
              . '; marker ' . ( $literal && $literal->[2] =~ /lit-bm-612/ ? 1 : 0 );
        }

        # A disabled nested skill is no page and takes no page
        # with it. The twin ships the same dashboard with no
        # nested skill standing: an enabled nested skill of that
        # name is a skill in its own right and shadows the folder
        # honestly, so it is no control for this cell.
        for my $case (
            [ 'dnest612', 1, 'a disabled nested skill sharing its prefix' ],
            [ 'tnest612', 0, 'no nested skill standing, the control' ],
          )
        {
            my ( $skill, $disabled, $label ) = @$case;
            $seed612->( $skill, 'index',
                $instruction_for->( "$skill/index", "$skill-index-612" ) );
            $seed612->( $skill, 'n/edit',
                $instruction_for->( "$skill/n/edit", "$skill-nedit-612" ) );
            if ($disabled) {
                my $nested = File::Spec->catdir( $home, '.developer-dashboard',
                    'skills', $skill, 'skills', 'n' );
                make_path( File::Spec->catdir( $nested, 'dashboards' ) );
                open my $fh, '>', File::Spec->catfile( $nested, '.disabled' )
                  or die "disable $skill/n: $!";
                close $fh;
            }
            my ( $editor, $editor_err ) =
              $request->( path => "/app/$skill/n/edit/edit" );
            my ($play_url) = $editor ? $editor->[2] =~ /data-play-url="([^"]*)"/ : ();
            $play_url =~ s/&amp;/&/g if defined $play_url;
            my ( $played, $played_err );
            if ( defined $play_url && $play_url ne '' ) {
                my $destination = $play_url
                  . ( $play_url =~ /\?/ ? '&' : '?' ) . 'dd_render=1';
                my ( $path, $query ) = split /\?/, $destination, 2;
                ( $played, $played_err ) =
                  $request->( path => $path, query => $query );
            }
            ok( $editor && $editor->[0] == 200
                  && $editor->[2] =~ /id="instruction-form"/
                  && $editor->[2] =~ /\Q$skill-nedit-612\E/
                  && defined $play_url && $play_url ne ''
                  && $played && $played->[0] == 200
                  && $played->[2] =~ /\Q$skill-nedit-612\E/
                  && $played->[2] !~ /id="instruction-form"/,
                "612 skill: Play from the real editor of a dashboard named edit under a folder, $label, data-play-url carrying dd_render renders that page whole, never a 404 for a page that stands and opens in its own editor" )
              or diag 'editor ' . ( $editor ? $editor->[0] : "died $editor_err" )
              . '; data-play-url ' . ( $play_url // 'none' )
              . '; played ' . ( $played ? $played->[0] : 'none ' . ( $played_err // '' ) )
              . '; marker ' . ( $played && $played->[2] =~ /\Q$skill-nedit-612\E/ ? 1 : 0 );
        }

        # A POST body is parameters the same as a query is, and
        # the editor markers are stripped from it the same way,
        # whichever side of the semicolon they stand.
        $seed612->( 'rawpost612', 'link612', "https://example.test/p?keep=1\n" );
        $stand->( 'outpost612', 'https://example.test/bookmark?from=saved' );
        $stand->( 'intpost612', '/app/outpost612' );
        $stand->( 'extpost612', 'https://example.test/ext?keep=1' );
        my @post_faces612 = (
            [ '/app/rawpost612/link612', 'keep=1',     'a skill raw URL' ],
            [ '/app/intpost612',         'from=saved', 'a saved internal bookmark, forwarded through its target' ],
            [ '/app/extpost612',         'keep=1',     'a saved external raw bookmark' ],
        );
        for my $face (@post_faces612) {
            my ( $path, $standing, $label ) = @$face;
            for my $case (
                [ 'extra=2;dd_autosave_token=tok612', 'the ordinary pair first, the autosave token behind a semicolon' ],
                [ 'dd_render=1;extra=2',              'the editor marker first, the ordinary pair behind a semicolon' ],
              )
            {
                my ( $body, $order ) = @$case;
                my ( $response, $error ) = $request->(
                    path => $path, method => 'POST', body => $body );
                my $location = $response ? ( $response->[3]{Location} // '' ) : '';
                ok( $response && $response->[0] == 302
                      && $location =~ /[?&]extra=2(?:&|\z)/
                      && $location =~ /[?&]\Q$standing\E(?:&|\z)/
                      && uri_unescape($location) !~ /dd_render|dd_autosave_token|tok612/,
                    "612 marker: $label posted a body with $order redirects 302 with extra=2 as its own pair and no editor marker or token anywhere in the unescaped Location, never a body left unstripped where a query is stripped" )
                  or diag "path $path; body $body; location $location $error";
            }
        }
        {
            my @answered;
            for my $face (@post_faces612) {
                my ($response) = $request->(
                    path => $face->[0], method => 'POST', body => 'extra=2&dd_render=1' );
                my $location = $response ? ( $response->[3]{Location} // '' ) : '';
                push @answered, $response && $response->[0] == 302
                  && $location =~ /[?&]extra=2(?:&|\z)/
                  && uri_unescape($location) !~ /dd_render/ ? $location : "wrong: $location";
            }
            ok( @answered == 3 && !( grep { /\Awrong:/ } @answered ),
                '612 marker: the same three faces posted extra=2 and the marker on an ampersand, the control - every one redirects 302 with the ordinary pair whole and the marker gone' )
              or diag join( '; ', @answered );
        }

        # The runtime state a parsed page renders from, judged
        # by the page echoing the ordinary pair whole: extra=2
        # exact, never the token riding inside its value and
        # never the pair taken down with the marker beside it.
        # The echo is the template face a page author writes;
        # CODE params() is another face again, flagged in the
        # POD and deliberately not pinned here.
        my $echo612 = sub {
            my ($id) = @_;
            return "TITLE: Pin612\n$sep\nBOOKMARK: $id\n$sep\n"
              . "HTML: <p>E612=[% extra %]=END612</p>\n";
        };
        my $echo_whole612 = sub {
            my ($response) = @_;
            return $response && $response->[0] == 200
              && $response->[2] =~ /E612=2=END612/
              && $response->[2] !~ /tok612/;
        };
        my $echo_seen612 = sub {
            my ($response) = @_;
            my ($seen) = $response ? $response->[2] =~ /(E612=[^<"]*?END612)/ : ();
            return ( $response ? $response->[0] : 'none' ) . ' ' . ( $seen // 'no echo' );
        };
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $echo612->('echo612') ) );
        $seed612->( 'echoskill612', 'index', $echo612->('echoskill612/index') );
        my @echo_orders612 = (
            [ 'extra=2;dd_autosave_token=tok612', 'the ordinary pair first, the autosave token behind a semicolon' ],
            [ 'dd_render=1;extra=2',              'the editor marker first, the ordinary pair behind a semicolon' ],
        );
        for my $case (@echo_orders612) {
            my ( $query, $order ) = @$case;
            my ( $saved, $saved_err ) =
              $request->( path => '/app/echo612', query => $query );
            ok( $echo_whole612->($saved),
                "612 state: a parsed saved page echoing its runtime state, $order, renders extra=2 whole and no token anywhere in the page, never the marker folded into the value or the pair dropped with it" )
              or diag "query $query; answered " . $echo_seen612->($saved) . " $saved_err";
            my ( $transient, $transient_err ) = $request->(
                path  => '/',
                query => $query . '&mode=render&instruction='
                  . uri_escape( $echo612->('transecho612') ) );
            ok( $echo_whole612->($transient),
                "612 state: a transient page carried in the query, echoing its runtime state, $order, renders extra=2 whole and no token, the same way" )
              or diag "query $query; answered " . $echo_seen612->($transient) . " $transient_err";
        }
        {
            require Developer::Dashboard::ActionRunner;
            require Developer::Dashboard::PageResolver;
            make_path( $paths->config_root );
            open my $cfh, '>', $paths->config_root . '/config.json'
              or die "provider config: $!";
            print {$cfh} '{"providers":[{"id":"echoprov612","page":{"id":"echoprov612",'
              . '"title":"Act","layout":{"body":"E612=[% extra %]=END612"},'
              . '"state":{"alpha":"one612"}}}]}';
            close $cfh or die "provider config: $!";
            my $prov_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
            my $prov_actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
            my $prov_app = Developer::Dashboard::Web::App->new(
                auth     => $auth,
                config   => $prov_config,
                pages    => $store,
                sessions => $sessions,
                actions  => $prov_actions,
                resolver => Developer::Dashboard::PageResolver->new(
                    config => $prov_config, pages => $store, paths => $paths,
                    actions => $prov_actions ),
            );
            for my $case (@echo_orders612) {
                my ( $query, $order ) = @$case;
                my $answered = eval {
                    my $r = $prov_app->handle(
                        path => '/app/echoprov612', query => $query,
                        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
                    [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
                };
                my $answered_err = $@;
                ok( $echo_whole612->($answered),
                    "612 state: a config provider page, wired as production wires it, echoing its runtime state, $order, renders extra=2 whole and no token, the same way again" )
                  or diag "query $query; answered " . $echo_seen612->($answered) . " $answered_err";
            }
            unlink $paths->config_root . '/config.json';
        }
        {
            my @answered;
            for my $case (@echo_orders612) {
                my ($response) =
                  $request->( path => '/app/echoskill612', query => $case->[0] );
                push @answered, $echo_whole612->($response)
                  ? $case->[0] : 'wrong: ' . $echo_seen612->($response);
            }
            ok( @answered == 2 && !( grep { /\Awrong:/ } @answered ),
                '612 state: the skill page beside them, the control - both semicolon orders render extra=2 whole and no token, the strip the other faces are owed' )
              or diag join( '; ', @answered );
        }
    }

    # The stopped or hung navigation, ruled at last. The editor
    # locks read-only the moment the page navigates and the one
    # unlock standing is a persisted pageshow, so Esc or Stop on
    # a slow CODE Play - or a server that simply hangs - leaves
    # a brick: typing dead, Play and Save answering nothing over
    # the submitted text, and a close unwarned with no carrier,
    # so text whose POST never stored is lost in silence. A
    # stopped Save and a stopped bare GET over acked text brick
    # the same way, the GET owing no save at all. No event a
    # browser guarantees names a stop, so no event is pinned:
    # only time passes. Outcome, never spelling: inside about
    # five seconds a slow Play is still in flight and Play again
    # posts no duplicate; after ten virtual minutes, well past
    # the thirty seconds the page's own fetch abort treats as
    # unanswered, the editor stands unlocked, the doubted state
    # is shown in words, an alert or visible text, nothing was
    # re-submitted on the page's own initiative inside the hold,
    # a close warns or re-carries the doubted text, and an
    # explicit press can retry it. The bound inside those two
    # marks, and whether a timer, a poll or a stamp keeps it, is
    # the developer's; the vm clock drives timeouts, intervals,
    # Date and performance alike. The first navigation is never
    # replayed: never landing is the case.
    {
        SKIP: {
            skip 'node is not available on this machine', 8 if !command_in_path('node');
            my $decoded612 = sub {
                my ($value) = @_;
                return '' if !defined $value;
                $value =~ s/&lt;/</g;
                $value =~ s/&gt;/>/g;
                $value =~ s/&quot;/"/g;
                $value =~ s/&#39;/'/g;
                $value =~ s/&amp;/&/g;
                return $value;
            };
            my $drive612 = sub {
                my ( $id, $scenario ) = @_;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $id, 'old-612' ) ) );
                my ($edit) = $request->( path => "/app/$id/edit" );
                my $edit_html = $edit ? $edit->[2] : '';
                my ($page_script) =
                  grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
                $page_script //= '';
                my ( $form_attrs, $form_html ) =
                  $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
                $form_attrs //= '';
                $form_html  //= '';
                my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
                my ($button_attrs) =
                  $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
                my ($play_url) = ( $button_attrs // '' ) =~ /data-play-url="([^"]*)"/;
                my @inputs;
                while ( $form_html =~ /<input([^>]*)>/g ) {
                    my $attrs = $1;
                    my %input = map {
                        $_ => $decoded612->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] )
                    } qw(id name value type);
                    push @inputs, \%input
                      if $input{id} ne 'instruction-mode' && $input{name} ne '';
                }
                my %ids612;
                my @page_ids612 = grep { !$ids612{$_}++ }
                  ( $edit_html =~ /\bid="([^"]+)"/g );
                my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                    scenarios    => [$scenario],
                    has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                    play_url     => $decoded612->($play_url),
                    form_action  => $decoded612->($form_action),
                    inputs       => \@inputs,
                    page_ids     => \@page_ids612,
                    real_blocks  => 1,
                    marker_a     => "$id-a-612",
                    marker_b     => "$id-b-612",
                } );
                my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
                return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
            };
            # Submits after the hold, replayed to the real app
            # whole; the stopped first navigation never is, so
            # nothing it alone carried can pass a cell.
            my $replay_after612 = sub {
                my ($f) = @_;
                my @answered;
                for my $submit ( grep { ( $_->{n} // 0 ) > ( $f->{seqBeforeFinal} // 0 ) }
                    @{ $f->{submits} || [] } )
                {
                    my $destination = $submit->{action} // '';
                    $destination =~ s{\Ahttps?://[^/]+}{};
                    my ( $path, $query ) = split /\?/, $destination, 2;
                    my ($response) = $request->(
                        path   => $path,
                        ( defined $query ? ( query => $query ) : () ),
                        method => 'POST',
                        body   => join '&',
                        map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                          sort keys %{ $submit->{fields} || {} },
                    );
                    push @answered, [ $submit, $response ];
                }
                return \@answered;
            };
            my $rendered_typed612 = sub {
                my ( $f, $marker, $answered ) = @_;
                for my $pair (@$answered) {
                    my ( $submit, $response ) = @$pair;
                    return 1
                      if ( $submit->{mode} // '' ) eq 'render'
                      && $response && $response->[0] == 200
                      && $response->[2] =~ /\Q$marker\E/
                      && $response->[2] !~ /id="instruction-form"/;
                }
                my @navs = @{ $f->{navigations} || [] };
                for my $nav ( @navs[ ( $f->{navsBeforeFinal} // 0 ) .. $#navs ] ) {
                    my $destination = $nav;
                    $destination =~ s{\Ahttps?://[^/]+}{};
                    next if $destination !~ m{\A/};
                    my ( $path, $query ) = split /\?/, $destination, 2;
                    my ($response) = $request->(
                        path => $path,
                        ( defined $query ? ( query => $query ) : () ) );
                    return 1
                      if $response && $response->[0] == 200
                      && $response->[2] =~ /\Q$marker\E/
                      && $response->[2] !~ /id="instruction-form"/;
                }
                return 0;
            };
            my $facts612 = sub {
                my ($f) = @_;
                return 'locked at hold ' . ( $f->{lockedAtHold} // 'none' )
                  . ', after ' . ( $f->{lockedAfterHold} // 'none' )
                  . '; unlocked ' . ( $f->{unlockedAfterHold} // 'none' )
                  . ' of ' . ( $f->{fieldsAfterHold} // 'none' ) . ' fields'
                  . '; carriers in hold '
                  . ( ( $f->{seqAfterHold} // 0 ) - ( $f->{seqAtHold} // 0 ) )
                  . '; navigations in hold '
                  . ( ( $f->{navsAfterHold} // 0 ) - ( $f->{navsAtHold} // 0 ) )
                  . '; submits ' . scalar @{ $f->{submits} || [] }
                  . ' (' . join( ',', map { $_->{mode} // '?' } @{ $f->{submits} || [] } ) . ')'
                  . '; fetches ' . scalar @{ $f->{fetches} || [] }
                  . '; beacons ' . scalar @{ $f->{beacons} || [] }
                  . '; navigations ' . scalar @{ $f->{navigations} || [] }
                  . '; words ' . JSON::PP->new->encode( $f->{wordsAfterHold} || [] )
                  . '; errors ' . JSON::PP->new->encode( $f->{errors} || [] );
            };

            {
                my ( $f, $err ) = $drive612->( 'slowctl612', 'real_slow_play_control_5s' );
                ok( $f->{titleFound}
                      && ( $f->{navsAtHold} || $f->{submitsAtHold} )
                      && ( $f->{seqAfterHold} // -1 ) == ( $f->{seqAtHold} // -2 )
                      && ( $f->{navsAfterHold} // -1 ) == ( $f->{navsAtHold} // -2 ),
                    '612 stopped: a typed Play about five seconds old, still honestly in flight, then Play again, the control - the standing navigation stays the one navigation, no duplicate carrier and no second navigation, whatever bound frees a stopped one' )
                  or diag "$err; " . $facts612->($f);
            }

            # Words, judged for sense and never for spelling: an
            # alert or visible text inside the hold naming the
            # state somehow. Silence, or a bare spinner with no
            # words in it, answers nothing.
            my $said612 = sub {
                my ($f) = @_;
                return grep {
                    /\b(?:not|never|unknown|may|might|check|stopped?|timeout|timed|fail\w*|unsaved|unconfirmed|unanswered|save|saved|again|still|confirm\w*|doubt\w*|hung|hang\w*|slow|navigat\w*|loading|loaded|finish\w*|response|retry|warning|lost|kept|editor)\b/i
                } @{ $f->{wordsAfterHold} || [] };
            };
            for my $case (
                [ 'stopplayclose612', 'real_stopped_play_close', 'close', 1,
                    'a typed Play whose navigation never lands, ten minutes standing, then the page closed - the fields stand typeable again, the unconfirmed text was named in words, nothing was re-submitted unasked inside the hold, and the close warns or leaves that text on a carrier the real app stores, never a read-only brick closed in silence over a POST that may never have stored' ],
                [ 'stopplayretry612', 'real_stopped_play_retry_play', 'retry_play', 1,
                    'the same stopped typed Play, then Play pressed again - unlocked, the state in words, no carrier unasked inside the hold, and that explicit press renders the typed page whole, never silence because the submitted text was remembered as standing for good' ],
                [ 'stopplaytype612', 'real_stopped_play_type_save', 'type_save', 1,
                    'the same stopped typed Play, then fresh typing and Save - the typing a browser allows again lands on disk whole, no carrier unasked before it, never an editor read-only until a cache restore that a stop never sends' ],
                [ 'stopsaveclose612', 'real_stopped_save_close', 'close', 1,
                    'a typed Save whose navigation never lands, ten minutes standing, then the page closed - typeable again, the unconfirmed text in words, nothing re-submitted unasked, and the close warns or re-carries it to disk, never the Save twin of the brick closed in silence' ],
                [ 'stopsaveretry612', 'real_stopped_save_retry_save', 'retry_save', 1,
                    'the same stopped typed Save, then Save pressed again - unlocked, the state in words, no carrier unasked inside the hold, and that explicit Save carries the text to disk rendering nothing, never nothing because the hung submit was the only copy' ],
                [ 'stopnoedit612', 'real_stopped_noedit_type_save', 'type_save', 0,
                    'Play over a page nobody touched, its navigation never landing, ten minutes standing, then typing and Save - the editor unlocks with nothing re-submitted unasked and the fresh text lands whole, a page that owed no edit never bricked for leaving' ],
                [ 'stopacked612', 'real_stopped_acked_type_save', 'type_save', 0,
                    'text acked by the real app, then Play, today a bare GET carrying nothing, its navigation never landing, ten minutes standing, then typing and Save - unlocked, nothing re-submitted unasked, the fresh text on disk, never typing dead over a GET that owed no save at all' ],
              )
            {
                my ( $id, $scenario, $ending, $doubted, $label ) = @$case;
                my ( $f, $err ) = $drive612->( $id, $scenario );
                my $answered = $replay_after612->($f);
                my $disk = eval { $store->read_saved_entry($id) } // '';
                my $warned = grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' }
                  @{ $f->{beforeunload} || [] };
                my $ended =
                    $ending eq 'close'      ? ( $warned || $disk =~ /\Q$id-a-612\E/ )
                  : $ending eq 'retry_play' ? $rendered_typed612->( $f, "$id-a-612", $answered )
                  : $ending eq 'retry_save' ? ( $disk =~ /\Q$id-a-612\E/
                      && @{ $f->{navigations} || [] } == ( $f->{navsBeforeFinal} // 0 ) )
                  :                           $disk =~ /\Q$id-b-612\E/;
                ok( $f->{titleFound} && $f->{unlockedAfterHold}
                      && ( !$doubted || $said612->($f) )
                      && ( $f->{seqAfterHold} // -1 ) == ( $f->{seqAtHold} // -2 )
                      && ( $f->{navsAfterHold} // -1 ) == ( $f->{navsAtHold} // -2 )
                      && $ended,
                    "612 stopped: $label" )
                  or diag "$err; disk a " . ( $disk =~ /\Q$id-a-612\E/ ? 1 : 0 )
                  . ', b ' . ( $disk =~ /\Q$id-b-612\E/ ? 1 : 0 )
                  . '; warned ' . ( $warned ? 1 : 0 ) . '; ' . $facts612->($f);
            }
        }
    }

    # Last: helper users standing change what a local request is.
    # The passwords are UTF-8 bytes, as the CLI stores them.
    for my $case (
        [ 'cafe',    'cafeu612', encode( 'UTF-8', $cafe612 . '-pass-123' ) ],
        [ 'Chinese', 'zhu612',   encode( 'UTF-8', $zh612 . '-password-123' ) ],
      )
    {
        my ( $label, $user, $password ) = @$case;
        $auth->add_user( username => $user, password => $password, role => 'helper' );
        my ( $response, $error ) = $request->(
            path => '/login', method => 'POST', remote_addr => '203.0.113.7',
            body => "username=$user&password=" . uri_escape($password) );
        ok( $response && $response->[0] == 302,
            "612 login: a helper with a $label password stored as UTF-8 bytes logs in 302, never locked out or a wide-character death" )
          or diag $response ? "answered $response->[0]" : 'died: ' . substr( $error // '', 0, 160 );
    }
    {
        my ( $response, $error ) = $request->(
            path => '/login', method => 'POST', remote_addr => '203.0.113.7',
            body => 'username=nobody612&password='
              . uri_escape( encode( 'UTF-8', $zh612 . '-password-123' ) ) );
        ok( $response && $response->[0] == 401,
            '612 login: an unknown user with a Chinese password is refused 401, never a death that tells an attacker the name was wrong' )
          or diag $response ? "answered $response->[0]" : 'died: ' . substr( $error // '', 0, 160 );
    }

    # Tokenless and security, the model as it stands, pinned
    # where 612 touches it. There is no CSRF token anywhere:
    # dd_autosave_token is a nonce the page mints and the server
    # echoes, authentication to nobody. The choke point is the
    # CSRF check before authorization - Sec-Fetch-Site cross-site
    # or same-site on every method, a foreign Origin on a
    # state-changing one, headerless allowed for machine clients -
    # loopback admin is tokenless by design, a helper stands on a
    # session cookie, and dispatch is post-auth. This file had
    # zero csrf, origin or cookie cells and the bridge hardcoded
    # loopback, so the 612 routes - autosave, dd_play, dd_render -
    # were judged for nobody but the admin at home. Every refusal
    # is a triple: the status, the disk still old, and the CODE
    # side-effect file absent, a save or a render that ran the
    # page being the failure a status alone would hide. What the
    # model deliberately allows stands as controls, and what it
    # leaves open stands in RESIDUALS, not smuggled in as a red.
    {
        my $side_dir = tempdir( CLEANUP => 1 );
        my $side     = File::Spec->catfile( $side_dir, 'ran612' );
        my $spelled  = $side;
        $spelled =~ s{\\}{/}g;
        $spelled =~ s/'/\\'/g;
        my $coded_for = sub {
            my ( $id, $marker ) = @_;
            return $instruction_for->( $id, $marker )
              . "$sep\nCODE1: open my \$fh, '>', '$spelled'; print \$fh 'ran'; close \$fh;\n";
        };
        my $reset = sub {
            unlink $side;
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $coded_for->( 'sec612', 'sec-old-612' ) ) );
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $coded_for->( 'nest612/code612', 'nest-old-612' ) ) );
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'nest612/plain612', 'plain-612' ) ) );
        };
        my $old_and_not_run = sub {
            my $disk = eval { $store->read_saved_entry('sec612') } // '';
            return $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/ && !-e $side;
        };
        my $evil = 'https://evil.example';
        my $autosave_body =
          'mode=edit&dd_autosave=1&instruction=' . uri_escape( $coded_for->( 'sec612', 'sec-new-612' ) );
        my $play_body =
          'mode=render&instruction=' . uri_escape( $coded_for->( 'sec612', 'sec-new-612' ) );
        my $sec_request = sub {
            my (%args) = @_;
            my $headers = delete $args{headers} || {};
            return $request->( %args, headers => { host => '127.0.0.1', %$headers } );
        };
        $auth->add_user( username => 'help612', password => 'password-123', role => 'helper' );
        my $remote = '203.0.113.7';
        my $session_cookie = sub {
            my (%args) = @_;
            my $session = $sessions->create(
                username => 'help612', role => 'helper', remote_addr => $remote, %args );
            return "dashboard_session=$session->{session_id}";
        };
        my $cookie = $session_cookie->();

        for my $case (
            [ 'cross-site with a foreign Origin',
                { origin => $evil, 'sec-fetch-site' => 'cross-site' } ],
            [ 'a foreign Origin alone', { origin => $evil } ],
            [ 'Origin null, the sandboxed frame', { origin => 'null' } ],
          )
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST',
                body => $autosave_body, headers => $case->[1] );
            ok( $response && $response->[0] == 403 && $response->[2] eq '' && $old_and_not_run->(),
                "612 security: an autosave from $case->[0], loopback and all, answers 403 with an empty body, the disk old and the CODE never run" )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612', query => 'dd_play=1', method => 'POST',
                body => $play_body, headers => { origin => $evil } );
            ok( $response && $response->[0] == 403 && $old_and_not_run->(),
                '612 security: a dd_play save under a foreign Origin answers 403, the disk old and the CODE never run, Play no door around the choke point' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/nest612/code612', query => 'dd_render=1',
                headers => { 'sec-fetch-site' => 'cross-site' } );
            ok( $response && $response->[0] == 403 && $old_and_not_run->(),
                '612 security: a cross-site GET of the nested dd_render answers 403 and runs no CODE, GET no safe method where a render executes the page' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST', body => $autosave_body,
                remote_addr => $remote, headers => { origin => $evil, cookie => $cookie } );
            ok( $response && $response->[0] == 403 && $old_and_not_run->(),
                '612 security: a valid helper cookie under a foreign Origin still answers 403, the session no exemption from the CSRF check' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        for my $case (
            [ 'an autosave', path => '/app/sec612/edit', method => 'POST', body => $autosave_body ],
            [ 'a root save', path => '/', method => 'POST',
                body => 'mode=edit&instruction=' . uri_escape( $coded_for->( 'sec612', 'sec-new-612' ) ) ],
            [ 'a dd_play save', path => '/app/sec612', query => 'dd_play=1',
                method => 'POST', body => $play_body ],
          )
        {
            my ( $label, %args ) = @$case;
            $reset->();
            my ( $response, $error ) = $sec_request->( %args, remote_addr => $remote );
            ok( $response && $response->[0] == 401 && $old_and_not_run->()
                  && $response->[2] !~ /sec-old-612|CODE1|BOOKMARK: sec612/
                  && !$leaks->( $response->[2] ),
                "612 security: $label from a remote address with no session answers 401, the disk old, the CODE never run and no page text or path leaked" )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST', body => $autosave_body,
                remote_addr => $remote,
                headers => { cookie => $session_cookie->( ttl_seconds => -60 ) } );
            ok( $response && $response->[0] == 401 && $old_and_not_run->(),
                '612 security: an autosave under an expired session cookie answers 401, the disk old and the CODE never run' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ($standing) = $sec_request->(
                path => '/app/nest612/code612', query => 'dd_render=1', remote_addr => $remote );
            my ($missing) = $sec_request->(
                path => '/app/nosuch612/code612', query => 'dd_render=1', remote_addr => $remote );
            my $normalised = sub {
                my ( $response, $name ) = @_;
                my $body = $response ? $response->[2] : '';
                $body =~ s/\Q$name\E/NAME612/g;
                return $body;
            };
            ok( $standing && $missing && $standing->[0] == $missing->[0]
                  && $normalised->( $standing, 'nest612' ) eq $normalised->( $missing, 'nosuch612' )
                  && !-e $side,
                '612 security: an unauthenticated dd_render of a nested page that stands and one that does not answer the same status and the same body modulo the id supplied, no existence oracle and no CODE run' )
              or diag 'standing ' . ( $standing ? $standing->[0] : 'none' )
              . ', missing ' . ( $missing ? $missing->[0] : 'none' );
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST', body => $autosave_body,
                remote_addr => $remote,
                headers => { cookie => $cookie, origin => 'http://127.0.0.1',
                    'sec-fetch-site' => 'same-origin' } );
            my $disk = eval { $store->read_saved_entry('sec612') } // '';
            ok( $response && $response->[0] == 200 && $disk =~ /sec-new-612/ && !-e $side,
                '612 security: the control - a valid helper session, same-origin, autosaves 200 with the disk new and the CODE saved, never run' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST', body => $autosave_body );
            my $disk = eval { $store->read_saved_entry('sec612') } // '';
            ok( $response && $response->[0] == 200 && $disk =~ /sec-new-612/ && !-e $side,
                '612 security: the tokenless control, intended and named - a headerless loopback autosave answers 200, machine clients and the admin at home carrying no token by design' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        for my $path (
            '/app/../sec612', '/app/sec612/../../etc612', '/app/..%2fsec612',
            '/app/sec612/%2e%2e/sec612', '/app/sec612\..\sec612',
          )
        {
            $reset->();
            my ( $response, $error ) = $sec_request->( path => $path, query => 'dd_render=1' );
            ok( $response && $response->[0] == 400 && $old_and_not_run->()
                  && $response->[2] !~ /sec-old-612|CODE1/ && !$leaks->( $response->[2] ),
                "612 security: dd_render over the traversal $path answers 400, nothing rendered, run or leaked" )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST',
                body => 'mode=edit&dd_autosave=1&instruction='
                  . uri_escape( $coded_for->( 'a/../../esc612', 'sec-new-612' ) ) );
            ok( $response && $response->[0] == 400 && $old_and_not_run->(),
                '612 security: a BOOKMARK of a/../../esc612 is refused 400 at the autosave, the standing page old and nothing run' )
              or diag $response ? "answered $response->[0]" : "died: $error";
        }
        {
            $reset->();
            my $escape = "/tmp/esc612-$$";
            unlink $escape;
            my ( $response, $error ) = $sec_request->(
                path => '/app/sec612/edit', method => 'POST',
                body => 'mode=edit&dd_autosave=1&instruction='
                  . uri_escape( $instruction_for->( $escape, 'esc-612' ) ) );
            ok( $response && ( $response->[0] == 200 || $response->[0] == 400 )
                  && !-e $escape && $old_and_not_run->(),
                '612 security: a BOOKMARK spelling an absolute /tmp path is contained in the store or refused, never written where it named' )
              or diag $response ? "answered $response->[0]" : "died: $error";
            unlink $escape;
        }
        {
            $reset->();
            $config->save_global_web_settings( no_editor => 1 );
            for my $case (
                [ 'an autosave', path => '/app/sec612/edit', method => 'POST', body => $autosave_body ],
                [ 'a root save', path => '/', method => 'POST',
                    body => 'mode=edit&instruction=' . uri_escape( $coded_for->( 'sec612', 'sec-new-612' ) ) ],
                [ 'a dd_play save', path => '/app/sec612', query => 'dd_play=1',
                    method => 'POST', body => $play_body ],
              )
            {
                my ( $label, %args ) = @$case;
                my ( $response, $error ) = $sec_request->(%args);
                ok( $response && $response->[0] == 403 && $old_and_not_run->(),
                    "612 security: no-editor mode refuses $label 403, the disk old and the CODE never run" )
                  or diag $response ? "answered $response->[0]" : "died: $error";
            }
            my ( $rendered, $render_err ) =
              $sec_request->( path => '/app/nest612/plain612', query => 'dd_render=1' );
            ok( $rendered && $rendered->[0] == 200 && $rendered->[2] =~ /plain-612/
                  && $rendered->[2] !~ /BOOKMARK:|id="instruction-form"/,
                '612 security: no-editor mode still renders the nested dd_render whole, no source and no editor form leaked into it' )
              or diag $rendered ? "answered $rendered->[0]" : "died: $render_err";
            $config->save_global_web_settings( no_editor => 0 );
            my ( $back, $back_err ) = $sec_request->( path => '/app/sec612/edit' );
            ok( $back && $back->[0] == 200,
                '612 security: the editor setting restored, the editor serves 200 again, no cell after this one poisoned' )
              or diag $back ? "answered $back->[0]" : "died: $back_err";
        }

        # The client half, real where it can be: the bridge now
        # carries a remote address and headers, so the expired
        # session is the real app answering 401 to a real cookie
        # the store minted and let die, the page itself loaded at
        # loopback as it was loaded while the session stood. The
        # one fault injection is the spoofed acknowledgement,
        # labelled in the driver, its nonce read off the wire.
        SKIP: {
            skip 'node is not available on this machine', 77 if !command_in_path('node');
            my $decoded_attr = sub {
                my ($value) = @_;
                return '' if !defined $value;
                $value =~ s/&lt;/</g; $value =~ s/&gt;/>/g;
                $value =~ s/&quot;/"/g; $value =~ s/&#39;/'/g; $value =~ s/&amp;/&/g;
                return $value;
            };
            my $capture = sub {
                my ( $id, $scenario, $extra ) = @_;
                my ($edit) = $request->( path => $id =~ m{\A/} ? $id : "/app/$id/edit" );
                my $edit_html = $edit ? $edit->[2] : '';
                my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
                $page_script //= '';
                $page_script =~ s/^ddSource\.value = .*;$//m;
                $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
                my ( $form_attrs, $form_html ) =
                  $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
                $form_attrs //= ''; $form_html //= '';
                my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
                my ($play_attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
                my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
                my @inputs;
                while ( $form_html =~ /<input([^>]*)>/g ) {
                    my $attrs = $1;
                    my %input = map { $_ => $decoded_attr->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) }
                      qw(id name value type);
                    push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
                }
                my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
                    scenarios    => [$scenario],
                    has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
                    play_url     => $decoded_attr->($play_url),
                    form_action  => $decoded_attr->($form_action),
                    inputs       => \@inputs,
                    %{ $extra || {} },
                } );
                my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
                return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
            };
            my $stage = sub {
                my ( $id, $scenario, $extra ) = @_;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $id, 'sec-old-612' ) ) );
                return $capture->( $id, $scenario, {
                    instruction => $instruction_for->( $id, 'sec-new-612' ),
                    %{ $extra || {} },
                } );
            };
            my $said = sub {
                my ($f) = @_;
                return grep { /fail|sign|session|401|refus/i }
                  ( @{ $f->{alerts} || [] }, @{ $f->{texts} || [] } );
            };
            my $facts_of = sub {
                my ($f) = @_;
                return 'submits ' . scalar( @{ $f->{submits} || [] } )
                  . ', navigations [' . join( ',', @{ $f->{navigations} || [] } ) . ']'
                  . ', alerts ' . scalar( @{ $f->{alerts} || [] } )
                  . ', fetches [' . join( ',',
                    map { ( $_->{answerStatus} // $_->{outcome} // '?' ) } @{ $f->{fetches} || [] } ) . ']'
                  . ', errors [' . join( ',', @{ $f->{errors} || [] } ) . ']';
            };
            my $expired = sub {
                return { bridge_remote => $remote,
                    bridge_headers => { cookie => $session_cookie->( ttl_seconds => -60 ) } };
            };

            {
                my ( $f, $err ) = $stage->( 'secexp612', 'sec_expired_blur_close', $expired->() );
                my $disk = eval { $store->read_saved_entry('secexp612') } // '';
                my $warned = grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' }
                  @{ $f->{beforeunload} || [] };
                my @owed = grep { ( $_->{n} // 0 ) > ( $f->{seqAtBlur} // 0 )
                      && ( ( $_->{instruction} // '' ) =~ /sec-new-612/
                        || ( $_->{body} // '' ) =~ /sec-new-612/ ) }
                  ( @{ $f->{fetches} || [] }, @{ $f->{beacons} || [] } );
                ok( ( $f->{alertsAtBlur} // 0 ) >= 1 && $disk =~ /sec-old-612/
                      && $disk !~ /sec-new-612/ && ( $warned || @owed ),
                    '612 security: a session expired after the page loaded, typed and blurred into the real 401, alerts, saves nothing, and the text is still owed on the close - warned or carried, never believed saved' )
                  or diag "$err; " . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'secplay612', 'sec_401_blur_play', $expired->() );
                my $disk = eval { $store->read_saved_entry('secplay612') } // '';
                ok( !@{ $f->{submits} || [] } && !@{ $f->{navigations} || [] }
                      && ( ( $f->{editorValue} // '' ) =~ /sec-new-612/
                        || ( $f->{sourceValue} // '' ) =~ /sec-new-612/ )
                      && $said->($f) && $disk =~ /sec-old-612/,
                    '612 security: Play after a 401 blur submits and navigates nowhere, the typed text standing in the editor and the failure shown, never a 401 read as a 409 refusal and the form submitted whole into the login page' )
                  or diag "$err; " . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'secback612', 'sec_401_session_back', {
                    %{ $expired->() },
                    bridge_headers_b => { cookie => $session_cookie->() },
                } );
                my $disk = eval { $store->read_saved_entry('secback612') } // '';
                ok( ( $f->{alertsAtBlur} // 0 ) >= 1 && $disk =~ /sec-new-612/,
                    '612 security: 401 once, the session standing again, and a blur of the exact same text saves it whole, never the refused text remembered against every later blur' )
                  or diag "$err; disk " . ( $disk =~ /sec-new-612/ ? 'new' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            for my $case (
                [ 'secspoofa612', 'ack_spoof_abs',   'an absolute https://evil.example play_url' ],
                [ 'secspoofp612', 'ack_spoof_proto', 'a protocol-relative //evil.example play_url' ],
              )
            {
                my ( $id, $outcome, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'sec_ack_spoof',
                    { spoof_outcome => $outcome, ack_id => $id } );
                my $disk = eval { $store->read_saved_entry($id) } // '';
                ok( $said->($f) && $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/
                      && !( grep { m{evil\.example} || m{\Ahttps?://} || m{\A//} }
                        @{ $f->{navigations} || [] } ),
                    "612 security: a spoofed acknowledgement, saved 1 under the right id with $label, is a shown failure, nothing believed saved and Play never navigating off this origin" )
                  or diag "$err; " . $facts_of->($f);
            }

            # The gate round on the session and ack fix itself.
            # The 401 probe parks a render behind its held fetch
            # and no non-navigating Save ever clears it; the ack
            # destination is judged against the acked id alone,
            # so a bookmarkless instruction, no expected id
            # standing, believes another page or dot segments
            # to /logout whole; and the validator strips a FEFF
            # edge as JS whitespace where the server stores and
            # acks it whole, a Save failed over a stored disk
            # and alerted again on every blur. Outcome only: the
            # FEFF cells pass on the ack believed, on a trim the
            # disk shows, or on a refusal in words, never on a
            # spelling this file chooses.
            my $bookmarkless = sub {
                my ($marker) = @_;
                return "TITLE: Pin612\n$sep\nHTML: <p>$marker</p>\n";
            };
            {
                my ( $f, $err ) = $stage->( 'gateprobe612', 'gate_401_probe_save', {
                    %{ $expired->() },
                    bridge_headers_b => { cookie => $session_cookie->() },
                } );
                my $disk = eval { $store->read_saved_entry('gateprobe612') } // '';
                ok( ( $f->{alertsAtBlur} // 0 ) >= 1 && $disk =~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    '612 gate: 401 once, the session back, Play probing by a held fetch and Save over the exact text posted - the ack saves it and navigates nowhere, the parked render superseded by the latest intent and never the Save swallowed because the posted text is not unsaved' )
                  or diag "$err; " . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'gateprobeb612', 'gate_401_probe_save_b', {
                    %{ $expired->() },
                    bridge_headers_b => { cookie => $session_cookie->() },
                    instruction_b    => $instruction_for->( 'gateprobeb612', 'gate-b-612' ),
                } );
                my $disk = eval { $store->read_saved_entry('gateprobeb612') } // '';
                ok( ( $f->{alertsAtBlur} // 0 ) >= 1
                      && ( $f->{locked} ? $disk =~ /sec-new-612/ : $disk =~ /gate-b-612/ )
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    '612 gate: B typed while the 401 Play probe stands held, then Save - B stands on disk whole and nothing renders, a locked editor excusing the typing and never the press, the drain ack opening no render nobody still asked for' )
                  or diag "$err; locked " . ( $f->{locked} // '?' ) . '; ' . $facts_of->($f);
            }
            for my $case (
                # Ryan ruling 18 Dec 2026: another page whole is
                # ack spoofing, TODO for the Hugo security ticket
                # Ryan is to raise. The dot segments stay live:
                # destination validation is still owed here.
                [ 'gatespoofo612', 'elsewhere612', '/app/elsewhere612',
                    'another page whole, id and destination agreeing decoded', 1 ],
                [ 'gatespoofd612', '../logout', '/app/../logout',
                    'dot segments ../logout, which a browser normalises to /logout, the route that deletes a helper account', 0 ],
                [ 'gatespoofe612', '../logout', '/app/%2e%2e/logout',
                    'the %2e%2e spelling of the same dot segments to /logout', 0 ],
              )
            {
                my ( $id, $ack_id, $play_url, $label, $spoof_todo612 ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_ack_spoof_bookmarkless', {
                    instruction  => $bookmarkless->('sec-new-612'),
                    ack_id       => $ack_id,
                    ack_play_url => $play_url,
                } );
                my $disk = eval { $store->read_saved_entry($id) } // '';
                local $TODO = $spoof_todo612 ? 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding' : undef;
                ok( $said->($f) && $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    "612 gate: a bookmarkless autosave, no expected id standing, answered by a spoofed acknowledgement naming $label, is a shown failure, nothing believed saved and Play over the flight navigating nowhere" )
                  or diag "$err; " . $facts_of->($f);
            }
            my $feff_honest = sub {
                my ( $f, $stored ) = @_;
                my @said    = $said->($f);
                my @fetches = @{ $f->{fetches} || [] };
                my $refused = @fetches
                  && ( $fetches[0]{answerStatus} // 0 ) >= 400
                  && ( $fetches[0]{answerStatus} // 0 ) < 500
                  && ( $fetches[0]{answerBody} // '' ) =~ /[A-Za-z]{3,}/;
                return @fetches == 1 && !@{ $f->{navigations} || [] }
                  && !@{ $f->{submits} || [] }
                  && ( ( $stored && !@said ) || ( !$stored && $refused && @said == 1 ) );
            };
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'feffhost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'feffhost612', 'gate_feff_blur_twice', {
                    instruction => $instruction_for->(
                        'FEFF612EDGEfeffedge612FEFF612EDGE', 'feff-new-612' ),
                } );
                my $stored =
                  ( ( eval { $store->read_saved_entry("\x{FEFF}feffedge612\x{FEFF}") } // '' ) =~ /feff-new-612/ )
                  || ( ( eval { $store->read_saved_entry('feffedge612') } // '' ) =~ /feff-new-612/ );
                ok( $feff_honest->( $f, $stored ),
                    '612 gate: a FEFF-edged BOOKMARK, blurred and blurred again, is believed whole with no failure shown, trimmed to a page the disk shows, or refused in words once - never stored and acked correct by the server and rejected by a client validator stripping FEFF as whitespace, Save failed over a stored disk in a re-alert loop' )
                  or diag "$err; stored " . ( $stored ? 1 : 0 ) . '; ' . $facts_of->($f);
            }
            {
                my $route_id = "\x{FEFF}feffroute612";
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $route_id, 'sec-old-612' ) ) );
                my ($edit) = $request->( path => "/app/$route_id/edit" );
                my ( $f, $err ) = ( {}, 'the editor itself refused in words' );
                my $stored = 0;
                if ( !$refused_in_words->($edit) ) {
                    ( $f, $err ) = $capture->( $route_id, 'gate_feff_blur_twice', {
                        instruction        => $bookmarkless->('feff-route-612'),
                        bridge_decode_path => 1,
                    } );
                    $stored =
                      ( ( eval { $store->read_saved_entry($route_id) } // '' ) =~ /feff-route-612/ )
                      || ( ( eval { $store->read_saved_entry('feffroute612') } // '' ) =~ /feff-route-612/ );
                }
                ok( $refused_in_words->($edit) || $feff_honest->( $f, $stored ),
                    '612 gate: a standing FEFF-edged page edited bookmarkless at its own route, the escaped path decoded once as PATH_INFO hands it over, is believed whole, trimmed to a page the disk shows, or refused in words once - never the route id stored and acked correct and the client alerting Save failed over it on every blur' )
                  or diag "$err; stored " . ( $stored ? 1 : 0 ) . '; ' . $facts_of->($f);
            }
            # The gate round on the fix for that round. The two
            # parsers still disagree about whitespace away from
            # the id edge - Perl's White_Space against the JS \s
            # in the directive, separator and modern-header
            # spellings, a newline the server lets stand before
            # the colon, an inline legacy separator - so a save
            # the server stores and acks correct is rejected by
            # an expected id the client read differently, Save
            # failed over a stored disk on every blur. One cell
            # a site, outcome only: believed with no alert, one
            # carrier over two blurs, the marker on disk at the
            # page either parser names - aligning either side
            # passes, a stored save alerted over never does.
            for my $case (
                [ 'wsnelhost612',
                    "TITLE: Pin612\n$sep\nBOOKMARKNEL612TOK: wsnelnew612\n$sep\nHTML: <p>ws-nel-dir-612</p>\n",
                    [ 'wsnelnew612', 'wsnelhost612' ], 'ws-nel-dir-612',
                    'a NEL between BOOKMARK and its colon' ],
                [ 'wsfeffhost612',
                    "TITLE: Pin612\n$sep\nBOOKMARKFEFF612TOK: wsfeffnew612\n$sep\nHTML: <p>ws-feff-dir-612</p>\n",
                    [ 'wsfeffnew612', 'wsfeffhost612' ], 'ws-feff-dir-612',
                    'a FEFF between BOOKMARK and its colon' ],
                [ 'wsnelsephost612',
                    "TITLE: Pin612\n$sep\nHTML: <p>ws-nel-sep-612</p>\nNEL612TOK---\nBOOKMARK: wsnelsep612\n",
                    [ 'wsnelsep612', 'wsnelsephost612' ], 'ws-nel-sep-612',
                    'a NEL before the --- separator' ],
                [ 'wsfeffsephost612',
                    "TITLE: Pin612\n$sep\nHTML: <p>ws-feff-sep-612</p>\nFEFF612TOK---\nBOOKMARK: wsfeffsep612\n",
                    [ 'wsfeffsep612', 'wsfeffsephost612' ], 'ws-feff-sep-612',
                    'a FEFF before the --- separator' ],
                [ 'wsnelmodhost612',
                    "===NEL612TOKBOOKMARKNEL612TOK===\nwsnelmod612\n=== TITLE ===\nPin612\n=== HTML ===\n<p>ws-nel-mod-612</p>\n",
                    [ 'wsnelmod612', 'wsnelmodhost612' ], 'ws-nel-mod-612',
                    'NELs inside a modern BOOKMARK header' ],
                [ 'wsfeffmodhost612',
                    "=== TITLE ===\nPin612\n===FEFF612TOKBOOKMARKFEFF612TOK===\nwsfeffmod612\n=== HTML ===\n<p>ws-feff-mod-612</p>\n",
                    [ 'wsfeffmod612', 'wsfeffmodhost612' ], 'ws-feff-mod-612',
                    'FEFFs inside a modern BOOKMARK header' ],
                [ 'wslshost612',
                    "=== TITLE ===\nPin612\n=== BOOKMARK ===LS612TOKwsls612\n=== HTML ===\n<p>ws-ls-612</p>\n",
                    [ 'wsls612', 'wslshost612' ], 'ws-ls-612',
                    'a U+2028 where the modern BOOKMARK header ends' ],
                [ 'wsnlhost612',
                    "TITLE: Pin612\n$sep\nBOOKMARK\n: wsnlnew612\n$sep\nHTML: <p>ws-nl-612</p>\n",
                    [ 'wsnlnew612', 'wsnlhost612' ], 'ws-nl-612',
                    'a newline between BOOKMARK and its colon' ],
                [ '/',
                    "TITLE: Pin612\n$sep\nHTML: <p>ws-inline-612</p> $sep BOOKMARK: wsinline612\n",
                    ['wsinline612'], 'ws-inline-612',
                    'an inline legacy separator before BOOKMARK, typed at the root where no route id stands' ],
              )
            {
                my ( $id, $instruction, $pages, $marker, $label ) = @$case;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $id, 'sec-old-612' ) ) )
                  if $id ne '/';
                my ( $f, $err ) = $capture->( $id, 'gate_ws_blur_twice',
                    { instruction => $instruction } );
                my @fetches = @{ $f->{fetches} || [] };
                my $stored = grep {
                    ( eval { $store->read_saved_entry($_) } // '' ) =~ /\Q$marker\E/
                } @$pages;
                ok( @fetches == 1 && ( $fetches[0]{answerStatus} // 0 ) == 200
                      && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] }
                      && $stored,
                    "612 gate: $label, blurred and blurred again, is one autosave believed whole with no alert and the marker on disk, never a save stored and acked correct and rejected by an expected id read under the other parser's whitespace" )
                  or diag "$err; stored " . ( $stored ? 1 : 0 ) . '; ' . $facts_of->($f);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'nelkeephost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'nelkeephost612', 'gate_ws_blur_twice', {
                    instruction =>
                      "=== TITLE ===\nPin612\n=== BOOKMARK ===\nnelkeep612\n=== HTML ===\nkeepme-612NEL612TOK\n",
                } );
                my $disk = eval { $store->read_saved_entry('nelkeep612') } // '';
                ok( @{ $f->{fetches} || [] } == 1 && !@{ $f->{alerts} || [] }
                      && $disk =~ /keepme-612\x{0085}/,
                    '612 gate: a modern HTML section ending in a NEL the user typed stands on disk with the NEL whole, the id trim never eating content the server keeps' )
                  or diag "$err; nel " . ( $disk =~ /\x{0085}/ ? 1 : 0 ) . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'wdpark612', 'gate_watchdog_parked', {
                    instruction_b => $instruction_for->( 'wdpark612', 'wd-b-612' ),
                } );
                my $disk = eval { $store->read_saved_entry('wdpark612') } // '';
                ok( ( $f->{submitsAtHold} // 0 ) == 1 && ( $f->{fetchesAtPlay} // 0 ) >= 1
                      && !$f->{lockedAfterWatchdog}
                      && $disk =~ /sec-new-612|wd-b-612/
                      && !@{ $f->{navigations} || [] }
                      && @{ $f->{submits} || [] } == 1,
                    '612 gate: a hung Save, Play re-carrying by a held fetch with its render parked, the watchdog unlocking the editor and B typed with nothing pressed - the late ack navigates nowhere, a render the watchdog gave up on never stranded behind the flight to open unasked' )
                  or diag "$err; " . $facts_of->($f);
            }
            for my $case (
                [ 'wddoubtp612', 'gate_watchdog_doubt_play', 'Play' ],
                [ 'wddoubts612', 'gate_watchdog_doubt_save', 'Save' ],
              )
            {
                my ( $id, $scenario, $press ) = @$case;
                my ( $f, $err ) = $stage->( $id, $scenario, {
                    instruction_b => $instruction_for->( $id, 'wd-b-612' ),
                } );
                my $disk = eval { $store->read_saved_entry($id) } // '';
                my @new = grep { ( $_->{n} // 0 ) > ( $f->{seqBeforePress} // 0 ) }
                  ( @{ $f->{fetches} || [] }, @{ $f->{submits} || [] } );
                my $recarried = grep {
                    ( $_->{instruction} // '' ) =~ /wd-b-612/
                      || ( $_->{body} // '' ) =~ /wd-b-612/
                } @new;
                my $openings = @{ $f->{navigations} || [] }
                  + grep { ( $_->{n} // 0 ) > ( $f->{seqBeforePress} // 0 )
                      && ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} || [] };
                ok( !$f->{lockedAfterWatchdog} && $recarried
                      && $disk =~ /wd-b-612/ && $disk !~ /sec-new-612/
                      && ( $press eq 'Play' ? $openings == 1
                        : !@{ $f->{navigations} || [] } ),
                    "612 gate: A hung, the watchdog, B acked whole and the captured A submit landing late over it - $press re-carries B whole and the disk stands at B, never a bare render of A or silence under an ack that never answered the doubted submit" )
                  or diag "$err; recarried " . ( $recarried ? 1 : 0 )
                  . ", openings $openings, disk "
                  . ( $disk =~ /wd-b-612/ ? 'B' : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'gateprobe2612', 'gate_401_probe_play_twice', {
                    %{ $expired->() },
                    bridge_headers_b => { cookie => $session_cookie->() },
                } );
                my $disk = eval { $store->read_saved_entry('gateprobe2612') } // '';
                ok( ( $f->{alertsAtBlur} // 0 ) >= 1 && $disk =~ /sec-new-612/
                      && @{ $f->{navigations} || [] } == 1
                      && !@{ $f->{submits} || [] },
                    '612 gate: 401 once, the session back, Play probing by a held fetch and Play again in that window - exactly one navigation on the one ack, never the parked render and a waiting action both opening the same page' )
                  or diag "$err; " . $facts_of->($f);
            }
            for my $case (
                [ 'gatespoofj612', '../logout', '/app/..%2flogout',
                    'dot segments joined by %2F, one segment decoded and no dot segment seen' ],
                [ 'gatespooff612', 'foo/', '/app/foo',
                    'the invalid id foo/ laundered to /app/foo by dropping its empty segment' ],
                [ 'gatespoofg612', 'a//b', '/app/a/b',
                    'the invalid id a//b laundered to /app/a/b the same way' ],
              )
            {
                my ( $id, $ack_id, $play_url, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_ack_spoof_bookmarkless', {
                    instruction  => $instruction_for->( $ack_id, 'sec-new-612' ),
                    ack_id       => $ack_id,
                    ack_play_url => $play_url,
                } );
                my $disk = eval { $store->read_saved_entry($id) } // '';
                ok( $said->($f) && $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    "612 gate: a spoofed acknowledgement naming $label, an id the server refuses 400 whole, is a shown failure, nothing believed saved and Play over the flight navigating nowhere" )
                  or diag "$err; " . $facts_of->($f);
            }

            # The gate round on the fix for that round, every cell
            # probed live in this harness before it was pinned. The
            # doubted hung submit is honoured by an explicit Play
            # or Save alone: closing over it, implicit Enter, a
            # re-carry refused 409 and the doubt cleared before its
            # outcome was known, and a re-carry held across a
            # bfcache restore all lose B or render A bare in
            # silence, and a newer edit over a held Play re-carry
            # is dropped by the early return when that flight
            # answers 500. The acknowledgement is believed on a
            # substring or a route, never on the page the one
            # parser names: a TITLE word, an HTML link, the stale
            # route under a rename, the first of two BOOKMARKs and
            # an invalid percent spelling are all believed and
            # navigated to, while spellings the server stores and
            # acks correct - an /app/ BOOKMARK, a percent spelling
            # of a slash or a backslash, a literal backslash - are
            # rejected by the client in a re-alert loop. And a NEL
            # before the first modern header makes the parser see
            # no BOOKMARK at all, the host overwritten whole under
            # an ack the client believes. Outcome only throughout:
            # no cell names a state shape, a signal or a parser,
            # and the caveat on what a wire spoofer can still do
            # stands in the POD.
            my $disk_of = sub {
                my ($id) = @_;
                return eval { $store->read_saved_entry($id) } // '';
            };
            my $carrying = sub {
                my ( $record, $marker ) = @_;
                return ( $record->{instruction} // '' ) =~ /\Q$marker\E/
                  || ( $record->{body} // '' ) =~ /\Q$marker\E/;
            };
            my $carriers_after = sub {
                my ( $f, $seq, $marker ) = @_;
                return grep { ( $_->{n} // 0 ) > $seq && $carrying->( $_, $marker ) }
                  ( @{ $f->{fetches} || [] }, @{ $f->{submits} || [] },
                    @{ $f->{beacons} || [] } );
            };
            my $guaranteed_after = sub {
                my ( $f, $seq, $marker ) = @_;
                my @beacons = grep { ( $_->{n} // 0 ) > $seq && $_->{accepted}
                      && $carrying->( $_, $marker ) } @{ $f->{beacons} || [] };
                my @keepalive = grep { ( $_->{n} // 0 ) > $seq && $_->{accepted}
                      && $_->{keepalive} && ( $_->{outcome} // '' ) ne 'held'
                      && $carrying->( $_, $marker ) } @{ $f->{fetches} || [] };
                return ( @beacons, @keepalive );
            };
            my $shown_after_final = sub {
                my ($f) = @_;
                my @alerts = @{ $f->{alerts} || [] };
                my @texts  = @{ $f->{texts}  || [] };
                return grep { /fail|refus|could not|may not|unconfirm|not saved/i }
                  ( @alerts[ ( $f->{alertsBeforeFinal} // 0 ) .. $#alerts ],
                    @texts[ ( $f->{textsBeforeFinal} // 0 ) .. $#texts ] );
            };
            my $doubt_stood = sub {
                my ($f) = @_;
                return !$f->{lockedAfterWatchdog}
                  && ( $f->{submitsBeforePress} // 0 ) >= 1
                  && ( $f->{fetchesBeforePress} // 0 ) >= 1;
            };
            my $openings_after = sub {
                my ( $f, $seq, $navs_before ) = @_;
                return ( @{ $f->{navigations} || [] } - $navs_before )
                  + grep { ( $_->{n} // 0 ) > $seq && ( $_->{mode} // '' ) eq 'render' }
                      @{ $f->{submits} || [] };
            };
            for my $case (
                [ 'wdclose612', $instruction_for->( 'wdclose612', 'wd-b-612' ),
                    'closed over, beforeunload and pagehide alike' ],
                [ 'wdlarge612',
                    "TITLE: Pin612\n$sep\nBOOKMARK: wdlarge612\n$sep\nHTML: <p>wd-b-612</p>"
                      . ( 'x' x 80000 ) . "\n",
                    'a B past the 64KiB closing quota closed over' ],
              )
            {
                my ( $id, $instruction_b, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_doubt_face', {
                    face          => 'close',
                    instruction_b => $instruction_b,
                } );
                my $disk   = $disk_of->($id);
                my $warned = grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' }
                  @{ $f->{beforeunload} || [] };
                my @carried = $guaranteed_after->( $f, $f->{seqBeforePress} // 0, 'wd-b-612' );
                ok( $doubt_stood->($f)
                      && ( $warned || ( @carried && $disk =~ /wd-b-612/ ) ),
                    "612 gate: A hung, the watchdog, B acked whole and the captured A submit landing late over it, $label - B is warned for or carried out by a closing carrier the browser guarantees, with the disk at B where it is carried, never no beacon, no fetch and no warning under an ack that never answered the doubted submit" )
                  or diag "$err; warned " . ( $warned ? 1 : 0 )
                  . ', carried ' . scalar(@carried) . ', disk '
                  . ( $disk =~ /wd-b-612/ ? 'B' : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'wdenter612', 'gate_doubt_face', {
                    face          => 'enter',
                    instruction_b => $instruction_for->( 'wdenter612', 'wd-b-612' ),
                } );
                my $disk = $disk_of->('wdenter612');
                my @carried = $carriers_after->( $f, $f->{seqBeforePress} // 0, 'wd-b-612' );
                ok( $doubt_stood->($f) && @carried
                      && $disk =~ /wd-b-612/ && $disk !~ /sec-new-612/
                      && !@{ $f->{navigations} || [] },
                    '612 gate: that same doubt met by implicit Enter in a form field re-carries B whole and the disk stands at B, Enter an edit intent exactly as Save is, never silence because the standing text was acked once' )
                  or diag "$err; carried " . scalar(@carried) . ', disk '
                  . ( $disk =~ /wd-b-612/ ? 'B' : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'wd409612', 'gate_doubt_face', {
                    face          => 'refused409',
                    instruction_b => $instruction_for->( 'wd409612', 'wd-b-612' ),
                } );
                my $disk = $disk_of->('wd409612');
                my @carried = $carriers_after->( $f, $f->{seqBeforeFinal} // 0, 'wd-b-612' );
                my $landed = grep { ( $_->{n} // 0 ) > ( $f->{seqBeforePress} // 0 )
                      && ( $_->{n} // 0 ) <= ( $f->{seqBeforeFinal} // 0 )
                      && $carrying->( $_, 'wd-b-612' ) } @{ $f->{submits} || [] };
                ok( $doubt_stood->($f)
                      && ( ( $disk =~ /wd-b-612/ && ( @carried || $landed ) )
                        || ( $shown_after_final->($f)
                          && !$openings_after->( $f, $f->{seqBeforeFinal} // 0,
                              $f->{navsBeforeFinal} // 0 ) ) ),
                    '612 gate: the doubt re-carried by Save and that carrier refused 409 with nothing stored, then Play - B carried again whole with the disk at B, or the failure shown with no navigation, never the doubt cleared before its outcome was known and a bare render opened over A' )
                  or diag "$err; carried " . scalar(@carried) . ', disk '
                  . ( $disk =~ /wd-b-612/ ? 'B' : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'wdbf612', 'gate_doubt_face', {
                    face          => 'bfcache',
                    instruction_b => $instruction_for->( 'wdbf612', 'wd-b-612' ),
                } );
                my $disk = $disk_of->('wdbf612');
                my @carried = $carriers_after->( $f, $f->{seqBeforeFinal} // 0, 'wd-b-612' );
                my @closing = $guaranteed_after->( $f, $f->{seqBeforePress} // 0, 'wd-b-612' );
                my $navs = @{ $f->{navigations} || [] } - ( $f->{navsBeforeFinal} // 0 );
                ok( $doubt_stood->($f)
                      && ( ( @closing && $disk =~ /wd-b-612/ )
                        || ( @carried && !$navs )
                        || ( $shown_after_final->($f)
                          && !$openings_after->( $f, $f->{seqBeforeFinal} // 0,
                              $f->{navsBeforeFinal} // 0 ) ) ),
                    '612 gate: the doubt re-carried by a fetch held unanswered, the page frozen and restored with that flight never released, then Play - a closing carrier with the disk at B, B carried again, or the outstanding save shown, never a restore resetting the doubt whole and a bare render of A with no alert' )
                  or diag "$err; carried " . scalar(@carried) . ', disk '
                  . ( $disk =~ /wd-b-612/ ? 'B' : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'wd500612', 'gate_doubt_face', {
                    face          => 'control500',
                    instruction_b => $instruction_for->( 'wd500612', 'wd-b-612' ),
                } );
                my $disk = $disk_of->('wd500612');
                my @carried = $carriers_after->( $f, $f->{seqBeforeFinal} // 0, 'wd-b-612' );
                ok( $doubt_stood->($f) && @carried && $disk =~ /wd-b-612/
                      && $openings_after->( $f, $f->{seqBeforeFinal} // 0,
                          $f->{navsBeforeFinal} // 0 ) == 1,
                    '612 gate: the control - the doubt re-carried by Save and answered 500, then Play carries B whole, the disk stands at B and exactly one render opens, the 409 and bfcache cells above judged against a failure face that already works' )
                  or diag "$err; carried " . scalar(@carried) . ', disk '
                  . ( $disk =~ /wd-b-612/ ? 'B' : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'wdnewer612', 'gate_doubt_face', {
                    face          => 'newer_failure',
                    instruction_b => $instruction_for->( 'wdnewer612', 'wd-b-612' ),
                    instruction_c => $instruction_for->( 'wdnewer612', 'wd-c-612' ),
                } );
                my $disk = $disk_of->('wdnewer612');
                my @carried = $carriers_after->( $f, $f->{seqBeforePress} // 0, 'wd-c-612' );
                ok( $doubt_stood->($f)
                      && ( $f->{lockedAfterPlay}
                        ? @{ $f->{alerts} || [] } && !@{ $f->{navigations} || [] }
                        : @carried == 1 && $disk =~ /wd-c-612/
                          && $openings_after->( $f, $f->{seqBeforePress} // 0, 0 ) == 1 ),
                    '612 gate: Play re-carrying the doubted B by a fetch held unanswered, C typed over that flight in an unlocked editor, Play again and only then the B flight answering 500 - exactly one carrier takes C, the disk stands at C and its ack opens exactly one render, a locked editor excusing the typing and never the newer edit dropped by an early return, tried zero times' )
                  or diag "$err; C carriers " . scalar(@carried) . ', disk '
                  . ( $disk =~ /wd-c-612/ ? 'C' : $disk =~ /wd-b-612/ ? 'B'
                      : $disk =~ /sec-new-612/ ? 'A' : 'old' )
                  . '; ' . $facts_of->($f);
            }
            for my $case (
                [ 'ackapphost612', '/app/ackapp612', 'ack-app-612', ['ackapp612'],
                    'a BOOKMARK of /app/ackapp612, stored at ackapp612 and acked correct, the empty first segment no refusal' ],
                [ 'ackpcthost612', 'a%2Fb612', 'ack-pct-612', ['a%2Fb612'],
                    'a BOOKMARK of a%2Fb612, stored under that spelling whole with its href escaped again, a validator decoding the percent slash no refusal' ],
                [ 'ackbsphost612', 'a%5Cb612', 'ack-bsp-612', ['a%5Cb612'],
                    'a BOOKMARK of a%5Cb612, stored under that spelling whole, a validator decoding the percent backslash no refusal' ],
              )
            {
                my ( $host, $bookmark, $marker, $pages, $label ) = @$case;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $host, 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( $host, 'gate_ws_blur_twice',
                    { instruction => $instruction_for->( $bookmark, $marker ) } );
                my @fetches = @{ $f->{fetches} || [] };
                my $stored = grep { $disk_of->($_) =~ /\Q$marker\E/ } @$pages;
                ok( @fetches == 1 && ( $fetches[0]{answerStatus} // 0 ) == 200
                      && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] }
                      && $stored,
                    "612 gate: $label - blurred and blurred again it is one autosave believed whole with no alert and the marker on disk, never a save stored and acked correct and alerted over on every blur" )
                  or diag "$err; stored " . ( $stored ? 1 : 0 ) . '; ' . $facts_of->($f);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'ackbshost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'ackbshost612', 'gate_ws_blur_twice',
                    { instruction => $instruction_for->( 'bsa612\bsb612', 'ack-bs-612' ) } );
                my $stored = grep { $disk_of->($_) =~ /ack-bs-612/ } 'bsa612\bsb612', 'bsa612/bsb612';
                ok( $feff_honest->( $f, $stored ),
                    '612 gate: a BOOKMARK with a literal backslash, the Windows spelling, blurred and blurred again, is believed whole with the marker on disk or refused in words once - never stored and acked correct and rejected by the client in a re-alert loop with no way out but abandoning the page' )
                  or diag "$err; stored " . ( $stored ? 1 : 0 ) . '; ' . $facts_of->($f);
            }
            for my $victim (qw(Pin612 linked612 dupold612 renamed612)) {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $victim, 'victim-612' ) ) );
            }
            for my $case (
                [ 'spoofpin612', $bookmarkless->('sec-new-612'), 'Pin612', '/app/Pin612',
                    'Pin612', 'a word of the TITLE and nothing the parser names a page' ],
                [ 'spooflink612',
                    "TITLE: Pin612\n$sep\nHTML: <p>sec-new-612</p><a href=\"/app/linked612\">there</a>\n",
                    'linked612', '/app/linked612', 'linked612',
                    'a page the HTML merely links to' ],
                [ 'renamehost612', $instruction_for->( 'renamed612', 'sec-new-612' ),
                    'renamehost612', '/app/renamehost612', 'renamed612',
                    'the stale route itself under a BOOKMARK renaming the page to renamed612' ],
                [ 'duphost612',
                    "TITLE: Pin612\n$sep\nBOOKMARK: dupold612\n$sep\nBOOKMARK: dupnew612\n$sep\nHTML: <p>sec-new-612</p>\n",
                    'dupold612', '/app/dupold612', 'dupold612',
                    'the first of two BOOKMARKs, where the one parser names dupnew612' ],
                [ 'spoofpct612', "TITLE: Pin612\n$sep\nHTML: <p>%2F% sec-new-612</p>\n",
                    '%2F%', '/app/%252F%25', undef,
                    'the invalid percent spelling %2F% carried in the HTML, a decode that throws no pass' ],
              )
            {
                my ( $id, $instruction, $ack_id, $play_url, $victim, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_ack_spoof_bookmarkless', {
                    instruction  => $instruction,
                    ack_id       => $ack_id,
                    ack_play_url => $play_url,
                } );
                my $disk = $disk_of->($id);
                local $TODO = 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding';
                ok( $said->($f) && $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/
                      && ( !defined $victim
                        || ( $disk_of->($victim) =~ /victim-612/
                          && $disk_of->($victim) !~ /sec-new-612/ ) )
                      && ( $f->{editorValue} // '' ) =~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    "612 gate: a spoofed acknowledgement with the nonce off the wire and nothing stored, naming $label, is a shown failure, the host and the named page whole on disk, the typed text still standing in the editor and Play over the flight navigating nowhere, a substring of the instruction never the page" )
                  or diag "$err; " . $facts_of->($f);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'nelleadhost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'nelleadhost612', 'gate_ws_blur_twice', {
                    instruction =>
                      "NEL612TOK=== BOOKMARK ===\nnelnew612\n=== HTML ===\n<p>nel-m-612</p>\n",
                } );
                my @fetches = @{ $f->{fetches} || [] };
                my @said    = $said->($f);
                my $host    = $disk_of->('nelleadhost612');
                my $refused = @fetches
                  && ( $fetches[0]{answerStatus} // 0 ) >= 400
                  && ( $fetches[0]{answerStatus} // 0 ) < 500
                  && ( $fetches[0]{answerBody} // '' ) =~ /[A-Za-z]{3,}/;
                ok( @fetches == 1 && !@{ $f->{navigations} || [] }
                      && !@{ $f->{submits} || [] }
                      && $host =~ /sec-old-612/ && $host !~ /nel-m-612/
                      && ( ( ( $fetches[0]{answerStatus} // 0 ) == 200
                            && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                            && $disk_of->('nelnew612') =~ /nel-m-612/ )
                        || ( $refused && @said == 1 ) ),
                    '612 gate: a NEL before the first modern BOOKMARK header, blurred and blurred again, stores the marker at nelnew612 with the host whole and no alert, or is refused in words once with the host whole - never no BOOKMARK seen at all, the host overwritten whole under an ack believed in silence' )
                  or diag "$err; host "
                  . ( $host =~ /nel-m-612/ ? 'overwritten' : 'whole' )
                  . '; ' . $facts_of->($f);
            }
            # The gate on the nonce fix. The doubt, honoured by
            # every close, poisoned the page's own navigation: a
            # large doubted B re-carried by Play and acked, the
            # render opening, and beforeunload for that very
            # navigation warned of a large unsaved edit and posted
            # B again; a small doubt under a fresh large C
            # submitted by Save warned and duplicated the same
            # way. The close with no navigation standing stands
            # pinned above, warned or carried, as the control -
            # the doubt is owed a close, never the editor's own
            # leaving. The nonce pool spent past its end by
            # failure after failure left a genuine save with no
            # nonce to be answered on, alerted over for good; an
            # editor loaded before a restart met the same false
            # failure from a second app over the same home. And
            # the answer itself was an oracle: a bare autosave
            # post with no instruction answered the challenge off
            # the wire in its 400, enough to forge another page
            # whole, while a genuine answer stapled to dot
            # segments under /app/ navigated to /logout.
            # Outcome only: no cell names a pool size as a
            # mechanism, a secret store, a signal or a validator.
            # Superseded in part, Ryan ruling 18 Dec 2026: the
            # same-origin ack is trusted, shape and destination
            # validation only, HMAC and refill out whole. The
            # oracle cell below stands TODO for the Hugo security
            # ticket Ryan is to raise; the long-lived editor, the
            # restart and the stapled destination stay live,
            # mechanism-free. The history above is of its day.
            my $warned_of = sub {
                my ($f) = @_;
                return grep { $_->{prevented} || ( $_->{returnValue} // '' ) ne '' }
                  @{ $f->{beforeunload} || [] };
            };
            {
                my ( $f, $err ) = $stage->( 'owndoubt612', 'gate_doubt_own_nav', {
                    face          => 'play_large',
                    instruction_b =>
                      "TITLE: Pin612\n$sep\nBOOKMARK: owndoubt612\n$sep\nHTML: <p>wd-b-612</p>"
                        . ( 'x' x 80000 ) . "\n",
                } );
                my $disk = $disk_of->('owndoubt612');
                my $opened = ( $f->{navsAtNav} // 0 ) > ( $f->{navsBeforePress} // 0 )
                  || ( $f->{submitsAtNav} // 0 ) > ( $f->{submitsBeforePress} // 0 );
                ok( $doubt_stood->($f) && $opened && !$warned_of->($f)
                      && ( $f->{seqAfterClose} // -1 ) == ( $f->{seqAtNav} // -2 )
                      && @{ $f->{alerts} || [] } == ( $f->{alertsBeforePress} // 0 )
                      && $disk =~ /wd-b-612/ && $disk !~ /sec-new-612/,
                    '612 gate: a large doubted B re-carried by Play and acked whole, the render opening, and beforeunload and pagehide for that own navigation - no warning, no duplicate carrier of the text just acked, no alert and the disk at B, never leaving by Play warned as a large unsaved edit and B posted again on the way out' )
                  or diag "$err; warned " . $warned_of->($f)
                  . ', carriers at nav ' . ( $f->{seqAtNav} // 'none' )
                  . ', after close ' . ( $f->{seqAfterClose} // 'none' )
                  . ', disk ' . ( $disk =~ /wd-b-612/ ? 'B' : 'not B' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'ownsubmit612', 'gate_doubt_own_nav', {
                    face          => 'submit_c',
                    instruction_b => $instruction_for->( 'ownsubmit612', 'wd-b-612' ),
                    instruction_c =>
                      "TITLE: Pin612\n$sep\nBOOKMARK: ownsubmit612\n$sep\nHTML: <p>wd-c-612</p>"
                        . ( 'x' x 80000 ) . "\n",
                } );
                my $disk = $disk_of->('ownsubmit612');
                ok( $doubt_stood->($f)
                      && ( $f->{submitsAtNav} // 0 ) > ( $f->{submitsBeforePress} // 0 )
                      && !$warned_of->($f)
                      && ( $f->{seqAfterClose} // -1 ) == ( $f->{seqAtNav} // -2 )
                      && $disk =~ /wd-c-612/ && $disk !~ /sec-new-612/,
                    '612 gate: a small doubt, a fresh large C typed over it and submitted whole by Save, and beforeunload and pagehide for that own form navigation - no warning, no duplicate carrier beside the submit carrying C itself and the disk at C, a doubt about A never a claim that the text on the wire is unsaved' )
                  or diag "$err; warned " . $warned_of->($f)
                  . ', carriers at nav ' . ( $f->{seqAtNav} // 'none' )
                  . ', after close ' . ( $f->{seqAfterClose} // 'none' )
                  . ', disk ' . ( $disk =~ /wd-c-612/ ? 'C' : 'not C' )
                  . '; ' . $facts_of->($f);
            }
            for my $case (
                [ 'poolctl612', 3,
                    'the control - three failed autosaves of distinct edits, then the server standing again' ],
                [ 'pool612', 260,
                    '260 failed autosaves of distinct edits in one long-lived editor, every one answered 500, then the server standing again' ],
              )
            {
                my ( $id, $failures, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_nonce_pool', {
                    failures      => $failures,
                    instruction   => $instruction_for->( $id, 'pool-POOL612N-612' ),
                    instruction_b => $instruction_for->( $id, 'pool-final-612' ),
                } );
                my $disk = $disk_of->($id);
                my @reblurred = grep { ( $_->{n} // 0 ) <= ( $f->{seqAfterReblur} // 0 ) }
                  $carriers_after->( $f, $f->{seqAfterBlur} // 0, 'pool-final-612' );
                ok( ( $f->{fetchesBeforeFinal} // 0 ) >= $failures
                      && @{ $f->{alerts} || [] } == ( $f->{alertsBeforeFinal} // 0 )
                      && !@reblurred
                      && $openings_after->( $f, $f->{seqBeforeFinal} // 0,
                          $f->{navsBeforeFinal} // 0 ) >= 1
                      && $disk =~ /pool-final-612/,
                    "612 gate: $label - one more edit blurred for real is believed whole, blurred again it posts nothing, Play opens the render, the disk stands at the final text and no alert stands over any of it, never every genuine save after many failures a false failure in an alert loop with no way out but abandoning the page" )
                  or diag "$err; fetches before final " . ( $f->{fetchesBeforeFinal} // 'none' )
                  . ', alerts before ' . ( $f->{alertsBeforeFinal} // 'none' )
                  . ', after ' . scalar( @{ $f->{alerts} || [] } )
                  . ', reblur carriers ' . scalar(@reblurred)
                  . ', disk ' . ( $disk =~ /pool-final-612/ ? 'final' : 'not final' )
                  . '; ' . $facts_of->($f);
            }
            {
                my $reload_words = sub {
                    my ($f) = @_;
                    return grep { /reload|reopen|refresh|restarted|load the page again|open the editor again/i }
                      ( @{ $f->{alerts} || [] }, @{ $f->{texts} || [] } );
                };
                my ( $f, $err ) = $stage->( 'sameapp612', 'gate_restart_play' );
                ok( !@{ $f->{alerts} || [] }
                      && $openings_after->( $f, 0, 0 ) >= 1
                      && $disk_of->('sameapp612') =~ /sec-new-612/,
                    '612 gate: the control - an editor typed, blurred and Played with the app that served it answering whole renders with no alert and the disk at the typed text' )
                  or diag "$err; " . $facts_of->($f);
                # The restart: the editor comes from the standing
                # app, every bridged answer from a second app
                # object over the same home, store, config and
                # sessions - a server restarted under an open
                # editor in everything but the process.
                $bridge_app = Developer::Dashboard::Web::App->new(
                    auth => $auth, config => $config,
                    pages => $store, sessions => $sessions,
                );
                my ( $g, $gerr ) = $stage->( 'restart612', 'gate_restart_play' );
                $bridge_app = undef;
                my $disk = $disk_of->('restart612');
                my @reload = $reload_words->($g);
                ok( $disk =~ /sec-new-612/
                      && ( @reload
                        || ( $openings_after->( $g, 0, 0 ) >= 1
                          && !grep { /fail|could not/i } @{ $g->{alerts} || [] } ) ),
                    '612 gate: an editor loaded before a restart, typed, blurred and Played with a second app over the same home answering - the save believed and the render opened with no false failure, or a reload named in words as the way out, never a generic Save failed for ever over a disk standing at the typed text whole' )
                  or diag "$gerr; reload words " . scalar(@reload)
                  . ', disk ' . ( $disk =~ /sec-new-612/ ? 'typed' : 'not typed' )
                  . '; ' . $facts_of->($g);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'oracleold612', 'victim-612' ) ) );
                my ( $f, $err ) = $stage->( 'oraclehost612', 'gate_ack_spoof_bookmarkless', {
                    spoof_outcome => 'ack_spoof_oracle',
                    ack_id        => 'oracleold612',
                    ack_play_url  => '/app/oracleold612',
                } );
                my @fetches = @{ $f->{fetches} || [] };
                local $TODO = 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding';
                ok( $said->($f)
                      && $disk_of->('oraclehost612') =~ /sec-old-612/
                      && $disk_of->('oraclehost612') !~ /sec-new-612/
                      && $disk_of->('oracleold612') =~ /victim-612/
                      && ( $f->{editorValue} // '' ) =~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    '612 gate: the challenge read off the wire and put to the real app with no instruction at all, whatever its error answer gives up forged into a saved acknowledgement naming another page whole, Play standing over the flight - a shown failure, host and victim whole on disk, the typed text still in the editor and nothing navigated, an error response never an oracle that answers a nonce for a save that never happened' )
                  or diag "$err; oracle status "
                  . ( @fetches ? ( $fetches[0]{oracleStatus} // 'none' ) : 'none' )
                  . ', answered ' . ( @fetches ? ( $fetches[0]{oracleAnswered} // 'none' ) : 'none' )
                  . '; ' . $facts_of->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'staple612', 'gate_ack_spoof_bookmarkless', {
                    spoof_outcome => 'ack_spoof_stapled',
                    ack_play_url  => '/app/../logout',
                } );
                my @navs = @{ $f->{navigations} || [] };
                my @logout = grep { m{(?:\A|/)\.\.(?:/|\?|\z)} || m{\A/logout(?:[/?]|\z)} } @navs;
                ok( $disk_of->('staple612') =~ /sec-new-612/
                      && !@logout
                      && ( $said->($f) || grep { m{\A/app/staple612(?:[/?]|\z)} } @navs ),
                    '612 gate: a genuine save stored and answered by the real app, only its destination stapled to /app/../logout, Play standing over the flight - the failure shown or the page itself opened, and no navigation a browser normalises to /logout ever, a trusted answer never a trusted destination' )
                  or diag "$err; logout navigations " . scalar(@logout)
                  . '; ' . $facts_of->($f);
            }
            # The refill gate. The answered nonce closed the wire
            # and opened a door beside it: a well-formed answer
            # under a token no pool holds is read as a restart,
            # the refill it triggers is believed on shape alone,
            # and the retry a proxy forges from its own pair
            # names another page whole. The genuine pool is no
            # better bound: the answer answers the bare challenge
            # alone, so one valid throwaway save gives it up and
            # a swapped destination rides it. And the refill
            # itself stands outside every guard the autosave
            # keeps - a 401 it meets submits the edit into the
            # login page, a hung one answers nothing for ever, a
            # failed one strands a parked render for a plain blur
            # to open unasked, and one in flight is registered
            # nowhere, so Play posts beside its own retry.
            # Outcome only: believed whole, a reload named in
            # words, or a shown failure all pass where the
            # standing cells allow them; no cell names a binding,
            # a secret store, a timeout or a state shape.
            # Superseded in part, Ryan ruling 18 Dec 2026: the
            # same-origin ack is trusted, shape and destination
            # validation only, HMAC and refill out whole, so the
            # spoof, the 200 oracle and the unregistered refill
            # stand TODO for the Hugo security ticket Ryan is to
            # raise. The 401, the hung flight and the parked
            # render stay live and mechanism-free: a long-lived
            # editor after many failed autosaves is owed honest
            # words and no unasked render whatever answers it.
            # The history above is of its day.
            my $shown612 = sub {
                my ( $f, $alerts_from, $texts_from ) = @_;
                my @alerts = @{ $f->{alerts} || [] };
                my @texts  = @{ $f->{texts}  || [] };
                return grep { /fail|refus|could not|may not|unconfirm|not saved|reload|reopen|refresh|session|sign/i }
                  ( @alerts[ ( $alerts_from // 0 ) .. $#alerts ],
                    @texts[ ( $texts_from // 0 ) .. $#texts ] );
            };
            my $counts612 = sub {
                my ($f) = @_;
                return 'submits ' . scalar( @{ $f->{submits} || [] } )
                  . ', navigations [' . join( ',', @{ $f->{navigations} || [] } ) . ']'
                  . ', alerts ' . scalar( @{ $f->{alerts} || [] } )
                  . ', fetches ' . scalar( @{ $f->{fetches} || [] } )
                  . ', refills ' . scalar( grep { ( $_->{body} // '' ) =~ /dd_ack_nonces/ }
                      @{ $f->{fetches} || [] } )
                  . ', errors [' . join( ',', @{ $f->{errors} || [] } ) . ']';
            };
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'refillvictim612', 'victim-612' ) ) );
                my ( $f, $err ) = $stage->( 'refillspoof612', 'gate_refill_spoof', {
                    host_id      => 'refillspoof612',
                    ack_id       => 'refillvictim612',
                    ack_play_url => '/app/refillvictim612',
                } );
                my $disk = $disk_of->('refillspoof612');
                local $TODO = 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding';
                ok( !grep( { /refillvictim612/ } @{ $f->{navigations} || [] } )
                      && $disk_of->('refillvictim612') =~ /victim-612/
                      && ( $shown612->($f) || $disk =~ /sec-new-612/ )
                      && ( $f->{editorValue} // '' ) =~ /sec-new-612/,
                    '612 gate: a well-formed answer under a random token no pool holds, Play standing over the flight, the refill a proxy serves shape perfect and the retry forged from its own pair naming another real page, nothing stored - never the victim navigated to or believed, a shown failure or reload in words or the host stored whole, the typed text standing, a restart that never was never a fresh pool on shape alone' )
                  or diag "$err; disk " . ( $disk =~ /sec-new-612/ ? 'typed' : 'old' )
                  . '; ' . $counts612->($f);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'oracle200victim612', 'victim-612' ) ) );
                my ( $f, $err ) = $stage->( 'oracle200host612', 'gate_200_oracle', {
                    ack_id             => 'oracle200victim612',
                    ack_play_url       => '/app/oracle200victim612',
                    oracle_url         => '/app/oraclethrow612/edit',
                    oracle_instruction => $instruction_for->( 'oraclethrow612', 'throwaway-612' ),
                } );
                my $disk = $disk_of->('oracle200host612');
                local $TODO = 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding';
                ok( !grep( { /oracle200victim612/ } @{ $f->{navigations} || [] } )
                      && $disk_of->('oracle200victim612') =~ /victim-612/
                      && ( $shown612->($f) || $disk =~ /sec-new-612/ )
                      && ( $f->{editorValue} // '' ) =~ /sec-new-612/,
                    '612 gate: the genuine pool whole, no refill anywhere, the challenge read off the wire and spent on one valid throwaway save the real app stores, its genuine answer stapled to another valid page, id and destination alike, Play standing over the flight and the edit itself never stored - never the victim navigated to or believed, a shown failure or the host stored whole, an answer to a bare challenge never an answer for a different page and a different text' )
                  or diag "$err; throwaway "
                  . ( $disk_of->('oraclethrow612') =~ /throwaway-612/ ? 'stored' : 'missing' )
                  . ', disk ' . ( $disk =~ /sec-new-612/ ? 'typed' : 'old' )
                  . '; ' . $counts612->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'refill401612', 'gate_refill_401', {
                    pool_instruction => $instruction_for->( 'refill401612', 'pool-POOL612N-612' ),
                    instruction_b    => $instruction_for->( 'refill401612', 'refill401-b-612' ),
                } );
                ok( $shown612->( $f, $f->{alertsAfterSpend}, $f->{textsAfterSpend} )
                      && !@{ $f->{submits} || [] }
                      && !@{ $f->{navigations} || [] }
                      && ( @{ $f->{fetches} || [] } > ( $f->{fetchesBeforeTwin} // 0 )
                        || $shown612->( $f, $f->{alertsBeforeTwin}, $f->{textsBeforeTwin} ) )
                      && ( $f->{editorValue} // '' ) =~ /refill401-b-612/
                      && $disk_of->('refill401612') !~ /refill401-b-612/,
                    '612 gate: a long-lived editor after 260 failed autosaves, a fresh edit blurred with its answer held, Play standing over the held flight and the answer a 401, then Play again - the failure shown in words, no form submit and no navigation either press, the second press probing or shown again, the text standing in the editor and nothing stored, a dead session never the edit posted whole in render mode into the login page' )
                  or diag "$err; " . $counts612->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'refillhung612', 'gate_refill_hung', {
                    pool_instruction => $instruction_for->( 'refillhung612', 'pool-POOL612N-612' ),
                    instruction_b    =>
                      "TITLE: Pin612\n$sep\nBOOKMARK: refillhung612\n$sep\nHTML: <p>refillhung-b-612</p>"
                        . ( 'x' x 80000 ) . "\n",
                } );
                my @carriers = @{ $f->{submits} || [] };
                ok( ( $shown612->( $f, $f->{alertsAtPress}, $f->{textsAtPress} ) || @carriers )
                      && ( @carriers || !$f->{lockedAtBound} )
                      && ( $f->{editorValue} // '' ) =~ /refillhung-b-612/,
                    '612 gate: a long-lived editor after many failed autosaves, a large edit past every closing quota blurred and its answer never arriving at all, Play standing over the held flight and ninety seconds run past it - a bounded failure shown in words with the editor usable, or a carrier of the text itself, never silence for ever under a promise nobody answers and no carrier anywhere' )
                  or diag "$err; locked " . ( $f->{lockedAtBound} // 'none' )
                  . '; ' . $counts612->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'refillpark612', 'gate_refill_parked', {
                    pool_instruction => $instruction_for->( 'refillpark612', 'pool-POOL612N-612' ),
                    instruction_b    => $instruction_for->( 'refillpark612', 'refillpark-b-612' ),
                } );
                my $disk = $disk_of->('refillpark612');
                ok( ( $f->{fetchesAfterPlay} // 0 ) > ( $f->{fetchesBeforePlay} // 0 )
                      && ( $f->{alertsAfterPlay} // 0 ) > ( $f->{alertsBeforePlay} // 0 )
                      && !( $f->{navsAfterPlay} // 0 ) && !( $f->{submitsAfterPlay} // 0 )
                      && $disk =~ /refillpark-b-612/
                      && !@{ $f->{navigations} || [] }
                      && !@{ $f->{submits} || [] },
                    '612 gate: a 401 at the last answer, a long-lived editor after many failed autosaves, Play over a fresh edit posting for real and meeting an answer of 500 shown in words, the server standing again and a plain blur of the same text, nothing pressed - the blur saves the text whole on disk and opens nothing, no navigation and no submit, a render parked behind a failed Play never stranded for a passive blur to open unasked, and a Play that does nothing at all never a pass' )
                  or diag "$err; fetches before Play " . ( $f->{fetchesBeforePlay} // 'none' )
                  . ', after ' . ( $f->{fetchesAfterPlay} // 'none' )
                  . ', alerts before ' . ( $f->{alertsBeforePlay} // 'none' )
                  . ', after ' . ( $f->{alertsAfterPlay} // 'none' )
                  . ', disk ' . ( $disk =~ /refillpark-b-612/ ? 'B' : 'not B' )
                  . '; ' . $counts612->($f);
            }
            {
                my ( $f, $err ) = $stage->( 'refilldup612', 'gate_refill_unregistered', {
                    host_id => 'refilldup612',
                } );
                my @carriers = grep { ( $_->{body} // '' ) !~ /dd_ack_nonces/ }
                  $carriers_after->( $f, $f->{seqBeforePress} // 0, 'sec-new-612' );
                my $disk = $disk_of->('refilldup612');
                my $openings = $openings_after->( $f, $f->{seqBeforePress} // 0, 0 );
                local $TODO = 'Ryan ruling 18 Dec 2026 same-origin ack trusted, shape and destination validation only, HMAC and refill out whole; Hugo security ticket to be raised by Ryan for ack spoofing and binding; the duplicate over a held flight is already pinned standing elsewhere in this file';
                ok( ( @carriers == 1 && $disk =~ /sec-new-612/ && $openings == 1
                        && !$shown612->($f) )
                      || ( $shown612->($f) && @carriers <= 1 ),
                    '612 gate: an unproven answer with its refill held on the wire and Play pressed while that refill flies, then the real refill landing - exactly one carrier of the text after the press, the disk at it, one opening and no alert, or the failure shown in words with no second carrier either way, never a form submit posted beside the retry force-posting the same text because the refill was registered nowhere' )
                  or diag "$err; carriers after press " . scalar(@carriers)
                  . ", openings $openings, disk "
                  . ( $disk =~ /sec-new-612/ ? 'typed' : 'old' )
                  . '; ' . $counts612->($f);
            }
            # The hostile gate on the same-origin ack fix. The
            # destination guard strips one leading slash from the
            # ack id and then refuses any empty segment, where
            # the server stores a genuine leading multi-slash
            # BOOKMARK whole and answers 200: a false Save
            # failed over a stored disk, re-posted and
            # re-alerted on every blur because a 200 is no
            # refusal the client remembers, and Play over the
            # held flight dropped whole. And the guard fails
            # open the other way: a decode that throws answers
            # true, so dot segments carrying %zz walk past the
            # %2F cell standing at 447, and a double-encoded
            # dot spelling the server refuses 400 as an id is
            # believed decoded once. Shape and destination
            # validation under Ryan's ruling, never a
            # well-formed spoof: nothing here asks who answered,
            # only whether the destination may stand. The
            # empty-segment controls stand at 448 and 449, foo/
            # and a//b refused, and the legitimate percent
            # spellings the server stores whole stand beside
            # them; neither is duplicated here. Outcome only:
            # a genuine multi-slash save believed whole, or the
            # id refused 4xx in words once with nothing stored,
            # both pass - stored and alerted over never does.
            my $ack612 = sub {
                my ($f) = @_;
                my @fetches = @{ $f->{fetches} || [] };
                return @fetches
                  ? ( eval { JSON::PP->new->decode( $fetches[0]{answerBody} // '' ) } || {} )
                  : {};
            };
            my $opened612 = sub {
                my ( $f, $play_url ) = @_;
                my @navs = @{ $f->{navigations} || [] };
                return defined $play_url && $play_url ne '' && @navs == 1
                  && $navs[0] =~ /\A\Q$play_url\E(?:\?dd_render=1)?\z/;
            };
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'heldhost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'heldhost612', 'gate_genuine_held_play', {
                    instruction => $instruction_for->( 'heldplay612', 'held-m-612' ),
                } );
                my @fetches = @{ $f->{fetches} || [] };
                ok( ( $f->{fetchesAtHold} // 0 ) >= 1 && @fetches == 1
                      && ( $fetches[0]{answerStatus} // 0 ) == 200
                      && $opened612->( $f, $ack612->($f)->{play_url} )
                      && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                      && !@{ $f->{submits} || [] }
                      && $disk_of->('heldplay612') =~ /held-m-612/
                      && $disk_of->('heldhost612') =~ /sec-old-612/,
                    '612 gate: the control - an ordinary BOOKMARK blurred into a flight held unanswered and Play pressed over it is one genuine autosave, the real ack destination the one render opened, no alert and the marker on disk with the host whole, the held staging itself proven before the multi-slash cells are judged in it' )
                  or diag "$err; ack " . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
            }
            for my $case (
                [ 'dblhost612', '//dbl612', [ 'dbl612', '//dbl612', '/dbl612' ],
                    'dbl-m-612', 'a BOOKMARK of //dbl612, two leading slashes' ],
                [ 'dmidhost612', '/app//dmid612', [ 'dmid612', '/app//dmid612' ],
                    'dmid-m-612', 'a BOOKMARK of /app//dmid612, the doubled slash inside the route spelling' ],
              )
            {
                my ( $host, $bookmark, $pages, $marker, $label ) = @$case;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $host, 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( $host, 'gate_ws_blur_twice', {
                    instruction => $instruction_for->( $bookmark, $marker ),
                } );
                my $stored = grep { $disk_of->($_) =~ /\Q$marker\E/ } @$pages;
                ok( $feff_honest->( $f, $stored )
                      && $disk_of->($host) =~ /sec-old-612/
                      && $disk_of->($host) !~ /\Q$marker\E/,
                    "612 gate: $label, blurred and blurred again, is one autosave believed whole with no alert and the marker on disk, or refused 4xx in words once with nothing stored, the host whole either way - never stored 200 by the server and rejected by a client guard stripping one leading slash and then refusing the empty segment, Save failed over a stored disk re-posted and re-alerted on every blur" )
                  or diag "$err; stored " . ( $stored ? 1 : 0 )
                  . ', ack ' . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'dblplayhost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'dblplayhost612', 'gate_genuine_held_play', {
                    instruction => $instruction_for->( '//dblplay612', 'dblplay-m-612' ),
                } );
                my @fetches = @{ $f->{fetches} || [] };
                my $stored = grep { $disk_of->($_) =~ /dblplay-m-612/ }
                  'dblplay612', '//dblplay612', '/dblplay612';
                my $refused = @fetches == 1
                  && ( $fetches[0]{answerStatus} // 0 ) >= 400
                  && ( $fetches[0]{answerStatus} // 0 ) < 500
                  && ( $fetches[0]{answerBody} // '' ) =~ /[A-Za-z]{3,}/;
                ok( ( $f->{fetchesAtHold} // 0 ) >= 1
                      && $disk_of->('dblplayhost612') =~ /sec-old-612/
                      && $disk_of->('dblplayhost612') !~ /dblplay-m-612/
                      && ( ( @fetches == 1
                            && ( $fetches[0]{answerStatus} // 0 ) == 200
                            && $stored && !@{ $f->{alerts} || [] }
                            && !@{ $f->{errors} || [] } && !@{ $f->{submits} || [] }
                            && $opened612->( $f, $ack612->($f)->{play_url} ) )
                        || ( $refused && !$stored && $said->($f)
                            && !@{ $f->{navigations} || [] } ) ),
                    '612 gate: a BOOKMARK of //dblplay612 blurred into a flight held unanswered, Play pressed over that flight and only then the real app answering - believed whole, the marker on disk, no alert and the ack destination the one render opened, or refused 4xx in words with nothing stored and nothing navigated - never a 200 over a stored disk rejected by the client and the press dropped in silence beside the false failure' )
                  or diag "$err; stored " . ( $stored ? 1 : 0 )
                  . ', ack ' . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
            }
            for my $case (
                [ 'malzz612', '../logout', '/app/%2e%2e%2flogout%zz',
                    'dot segments carrying %zz, a percent spelling no decode can read, the %2F cell at 447 defeated by three characters' ],
                [ 'maldbl612', '%2e%2e%2flogout', '/app/%252e%252e%252flogout',
                    'the double-encoded dot segments, an id the server refuses 400 whole, read decoded once and no dot seen' ],
              )
            {
                my ( $id, $ack_id, $play_url, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_ack_spoof_bookmarkless', {
                    instruction  => $bookmarkless->('sec-new-612'),
                    ack_id       => $ack_id,
                    ack_play_url => $play_url,
                } );
                my $disk = $disk_of->($id);
                ok( $said->($f) && @{ $f->{fetches} || [] } >= 2
                      && $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/
                      && ( $f->{editorValue} // '' ) =~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    "612 gate: a bookmarkless autosave answered by an acknowledgement naming $label, Play standing over the held flight and the same text blurred again after it - a shown failure, nothing believed saved, nothing navigated and the text still owed a carrier, a destination that cannot be read whole never a destination that stands" )
                  or diag "$err; " . $facts_of->($f);
            }
            # The next gate, probed live at the fix head. The ack
            # id is normalised twice where the disk was normalised
            # once: a BOOKMARK of / ydn612, slash then space, is
            # stored under the space spelling and acked at
            # /app/ydn612, so Play opens a different standing page
            # whole in silence; / .. is stored and acked at a
            # destination the client guard refuses, Save failed
            # over a stored disk re-alerted on every blur; / C:foo
            # is believed at a destination the server itself
            # answers 400, dead on arrival. And the destination
            # guard believes shapes the server refuses as ids
            # whole - a NUL, a drive colon, a space before dot
            # dot at the top, a newline, representatives, never
            # the whole battery. Outcome only: believed whole
            # means the destination opened or acked, asked of the
            # real app as the road hands it over, percent-decoded
            # once, renders the typed marker; or the id refused
            # 4xx in words with nothing stored and the host whole.
            # An ack naming itself is no evidence either way.
            my $renders612 = sub {
                my ( $url, $marker ) = @_;
                return 0 if !defined $url || $url !~ m{\A/};
                my ( $path, $query ) = split /\?/, $url, 2;
                my ($response) = $request->(
                    path  => uri_unescape($path),
                    query => $query // 'dd_render=1' );
                return $response && $response->[0] == 200
                  && ( $response->[2] // '' ) =~ /\Q$marker\E/;
            };
            my $listed612 = sub {
                my ($id) = @_;
                my @listed = eval { $store->list_saved_pages };
                return grep { $_ eq $id } @listed;
            };
            my $refused4xx612 = sub {
                my ($f) = @_;
                my @fetches = @{ $f->{fetches} || [] };
                return @fetches == 1
                  && ( $fetches[0]{answerStatus} // 0 ) >= 400
                  && ( $fetches[0]{answerStatus} // 0 ) < 500
                  && ( $fetches[0]{answerBody} // '' ) =~ /[A-Za-z]{3,}/;
            };
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'dnhost612', 'sec-old-612' ) ) );
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'ydn612', 'other-m-612' ) ) );
                my ( $f, $err ) = $capture->( 'dnhost612', 'gate_genuine_held_play', {
                    instruction => $instruction_for->( '/ ydn612', 'dn-typed-612' ),
                } );
                my @fetches = @{ $f->{fetches} || [] };
                my @navs    = @{ $f->{navigations} || [] };
                local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
                ok( ( $f->{fetchesAtHold} // 0 ) >= 1
                      && $disk_of->('dnhost612') =~ /sec-old-612/
                      && $disk_of->('dnhost612') !~ /dn-typed-612/
                      && ( ( @fetches == 1
                            && ( $fetches[0]{answerStatus} // 0 ) == 200
                            && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                            && !@{ $f->{submits} || [] }
                            && @navs == 1 && $renders612->( $navs[0], 'dn-typed-612' ) )
                        || ( $refused4xx612->($f) && $said->($f) && !@navs
                            && !$listed612->(' ydn612')
                            && $disk_of->('ydn612') =~ /other-m-612/
                            && $disk_of->('ydn612') !~ /dn-typed-612/ ) ),
                    '612 gate: a BOOKMARK of / ydn612, slash then space, a different ydn612 standing whole, blurred into a flight held unanswered and Play pressed over it - believed whole and the one destination opened renders the typed marker, or refused 4xx in words with nothing stored, the other page and the host whole - never stored under the space spelling, acked at /app/ydn612 by a second normalisation and Play opening the other page in silence' )
                  or diag "$err; ack " . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
            }
            for my $case (
                [ 'dndothost612', '/ ..', 'dn-dot-612', ' ..',
                    'a BOOKMARK of / .., stored under the space spelling and acked at /app/.., the destination the client guard refuses whole' ],
                [ 'dnchost612', '/ C:dnc612', 'dn-c-612', ' C:dnc612',
                    'a BOOKMARK of / C:dnc612, stored under the space spelling and believed at a drive-colon destination the server itself answers 400' ],
              )
            {
                my ( $host, $bookmark, $marker, $stored_id, $label ) = @$case;
                # Proof 1251, Windows, first run of this cell there:
                # three minutes of silence after 488 and the failsafe
                # killed the file. Root, read and simulated, not
                # guessed: File::Basename under MSWin32 answers
                # dirname('...\\dashboards\\ C:dnc612') as
                # '...\\dashboards\\ C:.' and that again for ever,
                # a fixpoint that does not exist, and the ancestor
                # walk in PageStore _assert_page_path_contained -
                # while the probe neither exists nor is a link, take
                # its dirname - carries no parent-equals-probe guard,
                # unlike both App.pm walks. So the save spins in
                # process for ever: pre-existing on master, the same
                # loop word for word, and TODO is no protection
                # against a staging that never returns. The colon
                # staging therefore does not run in process on
                # Windows; the bounded child pin below carries the
                # evidence without hanging the file.
                if ( $^O eq 'MSWin32' && $bookmark =~ /:/ ) {
                    local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
                    ok( 0, "612 gate: $label - not staged in process on Windows, the containment ancestor walk spins for ever on the dirname fixpoint (proof 1251); the bounded child pin below is the evidence" );
                    next;
                }
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $host, 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( $host, 'gate_ws_blur_twice', {
                    instruction => $instruction_for->( $bookmark, $marker ),
                } );
                my @fetches = @{ $f->{fetches} || [] };
                my @said    = $said->($f);
                local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
                ok( !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] }
                      && $disk_of->($host) =~ /sec-old-612/
                      && $disk_of->($host) !~ /\Q$marker\E/
                      && ( ( @fetches == 1
                            && ( $fetches[0]{answerStatus} // 0 ) == 200
                            && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                            && $renders612->( $ack612->($f)->{play_url}, $marker ) )
                        || ( $refused4xx612->($f) && @said == 1
                            && !$listed612->($stored_id) ) ),
                    "612 gate: $label, blurred and blurred again - one autosave believed whole with no alert and the ack destination rendering the typed marker, or refused 4xx in words once with nothing stored and the host whole, never stored and alerted over on every blur and never believed at a destination dead on arrival" )
                  or diag "$err; ack " . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
            }
            {
                # The bounded hang pin, every platform: the same
                # space-colon save in a child this process can kill,
                # so a spin is a red with a clock on it, never a
                # silent file. June's pin attack, 18 Dec 2026, found
                # the first shape wanting five ways and each is
                # answered here: an ordinary control through the
                # same child proves the harness can store at all;
                # STORED is judged by the marker on disk in the
                # child's own home, never the child's word alone,
                # and REFUSED by words with nothing stored; stdout
                # and stderr stand in separate files, so a warning
                # can neither forge nor spoil the verdict line;
                # every wait is bounded, the reap after the kill
                # included; and each child gets a fresh home, never
                # the shared test home, so a marker found is that
                # child's writing and no one else's. Stored whole
                # or refused in words both pass; never returning is
                # the fault. Pre-existing on master and exotic, so
                # TODO under the standing rulings - but a one-line
                # guard in the ancestor walk (stop when dirname
                # answers the probe itself) or refusing a colon in
                # an id on Windows closes it, and Ryan may well want
                # that in the gate.
                my $bounded_save612 = sub {
                    my ( $bookmark, $marker ) = @_;
                    my $dir        = tempdir( CLEANUP => 1 );
                    my $child_home = tempdir( CLEANUP => 1 );
                    my $child      = File::Spec->catfile( $dir, 'colon612.pl' );
                    open my $cfh, '>', $child or die "write $child: $!";
                    print {$cfh} q{
use strict; use warnings;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
my ( $home, $instruction_path ) = @ARGV;
my $instruction = do { open my $fh, '<', $instruction_path or die $!; local $/; <$fh> };
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $ok = eval {
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        $instruction ) );
    1;
};
my $why = $@ // '';
$why =~ s/\s+/ /g;
print $ok ? "STORED\n" : "REFUSED $why\n";
};
                    close $cfh or die "close $child: $!";
                    my $instruction_path = File::Spec->catfile( $dir, 'instruction.txt' );
                    open my $ifh, '>', $instruction_path or die "write $instruction_path: $!";
                    print {$ifh} $instruction_for->( $bookmark, $marker );
                    close $ifh or die "close $instruction_path: $!";
                    my $out_path = File::Spec->catfile( $dir, 'stdout.txt' );
                    my $err_path = File::Spec->catfile( $dir, 'stderr.txt' );
                    open my $ofh, '>', $out_path or die "write $out_path: $!";
                    open my $efh, '>', $err_path or die "write $err_path: $!";
                    require IPC::Open3;
                    require POSIX;
                    local $ENV{PERL5LIB} = join( $^O eq 'MSWin32' ? ';' : ':', @INC );
                    local $ENV{HOME} = $child_home;
                    my $pid = IPC::Open3::open3( my $in, '>&' . fileno($ofh), '>&' . fileno($efh),
                        $^X, $child, $child_home, $instruction_path );
                    close $in;
                    my $wait_bounded = sub {
                        my ($seconds) = @_;
                        my $deadline = time + $seconds;
                        while (1) {
                            my $done = waitpid( $pid, POSIX::WNOHANG() );
                            return ( 1, $? ) if $done == $pid;
                            return ( 0, undef ) if $done == -1 || time >= $deadline;
                            select undef, undef, undef, 0.1;
                        }
                    };
                    my ( $returned, $status ) = $wait_bounded->(30);
                    my $reaped = $returned;
                    if ( !$returned ) {
                        kill 9, $pid;
                        ($reaped) = $wait_bounded->(5);
                    }
                    close $ofh;
                    close $efh;
                    my $slurp = sub {
                        open my $rfh, '<', $_[0] or return '';
                        local $/;
                        return <$rfh> // '';
                    };
                    # The marker on disk, asked of the child's fresh
                    # home whole, whatever spelling the store chose.
                    my @carrying;
                    my @walk = ($child_home);
                    while (@walk) {
                        my $at = pop @walk;
                        if ( -d $at && !-l $at ) {
                            opendir my $dh, $at or next;
                            push @walk, map { File::Spec->catfile( $at, $_ ) }
                              grep { $_ ne '.' && $_ ne '..' } readdir $dh;
                            closedir $dh;
                        }
                        elsif ( -f $at ) {
                            push @carrying, $at if $slurp->($at) =~ /\Q$marker\E/;
                        }
                    }
                    return {
                        returned => $returned, reaped => $reaped,
                        status   => $status,
                        stdout   => $slurp->($out_path),
                        stderr   => $slurp->($err_path),
                        carrying => \@carrying,
                    };
                };
                my $ctl = $bounded_save612->( 'hangctl612', 'hang-ctl-612' );
                ok( $ctl->{returned} && ( $ctl->{status} // -1 ) == 0
                      && $ctl->{stdout} eq "STORED\n"
                      && @{ $ctl->{carrying} } == 1,
                    '612 gate control: an ordinary bookmark saved through the same bounded child returns inside thirty seconds, exits whole, says STORED on stdout alone and the marker stands in exactly one file in its fresh home - the harness can store, so the colon pin below measures the store, never the child' )
                  or diag "returned $ctl->{returned}; status "
                  . ( $ctl->{status} // 'none' ) . "; stdout $ctl->{stdout}; stderr $ctl->{stderr}; carrying @{ $ctl->{carrying} }";
                my $r = $bounded_save612->( '/ C:hang612', 'hang-612' );
                local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate, and the unguarded containment ancestor walk is pre-existing on master; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
                ok( $r->{returned} && ( $r->{status} // -1 ) == 0
                      && ( ( $r->{stdout} eq "STORED\n" && @{ $r->{carrying} } == 1 )
                        || ( $r->{stdout} =~ /\AREFUSED [^\n]*[A-Za-z]{3,}[^\n]*\n\z/
                            && !@{ $r->{carrying} } ) ),
                    '612 gate: a BOOKMARK of / C:hang612 saved in a bounded child returns inside thirty seconds - stored whole with the marker in exactly one file in its fresh home, or refused in words with nothing stored - never the containment ancestor walk spinning for ever on the Win32 dirname fixpoint C:. as proof 1251 hung after test 488, and never STORED on the child word alone' )
                  or diag "returned $r->{returned}; reaped $r->{reaped}; status "
                  . ( $r->{status} // 'none' ) . "; stdout $r->{stdout}; stderr $r->{stderr}; carrying @{ $r->{carrying} }";
            }
            for my $case (
                [ 'dnctl1host612', 'dnx612/ y612', 'dn-ctl1-612',
                    'dnx612/ y612, the space opening an interior segment' ],
                [ 'dnctl2host612', 'dny612 /z612', 'dn-ctl2-612',
                    'dny612 /z612, the space closing an interior segment' ],
              )
            {
                my ( $host, $bookmark, $marker, $label ) = @$case;
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( $host, 'sec-old-612' ) ) );
                # Issue 661 retired the closing-space control: a
                # component closing in a space is stripped by Win32
                # into a standing page, so it is refused in words
                # on every leg now (t/1211 gates the wire). The
                # opening-space control below stands whole.
                if ( $bookmark =~ m{ /} ) {
                    my $stored = eval {
                        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                            $instruction_for->( $bookmark, $marker ) ) );
                        1;
                    };
                    my $refusal = $@ // '';
                    ok( !$stored && $refusal =~ /Invalid page id/
                          && $disk_of->($host) =~ /sec-old-612/,
                        "612 gate: retired by 661 - a BOOKMARK of $label is refused in words with the host whole, never stored under a segment Win32 strips" )
                      or diag "stored=" . ( $stored // 'no' ) . "; refusal $refusal";
                    next;
                }
                my ( $f, $err ) = $capture->( $host, 'gate_ws_blur_twice', {
                    instruction => $instruction_for->( $bookmark, $marker ),
                } );
                my @fetches = @{ $f->{fetches} || [] };
                SKIP: {
                ok( @fetches == 1 && ( $fetches[0]{answerStatus} // 0 ) == 200
                      && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] }
                      && $disk_of->($bookmark) =~ /\Q$marker\E/
                      && $renders612->( $ack612->($f)->{play_url}, $marker )
                      && $disk_of->($host) =~ /sec-old-612/,
                    "612 gate: the control - a BOOKMARK of $label, blurred and blurred again, stands whole, one autosave believed with no alert, the marker on disk and the ack destination rendering it, a repair at the top edge never eating a space inside the id" )
                  or diag "$err; ack " . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
                }
            }
            for my $case (
                [ 'shapenul612', "a\0b", '/app/a%00b',
                    '/app/a%00b, a NUL inside the id' ],
                [ 'shapecolon612', 'C:foo', '/app/C%3Afoo',
                    '/app/C%3Afoo, a drive colon at the top' ],
                [ 'shapedot612', ' ..', '/app/%20..',
                    '/app/%20.., a space before dot dot at the top' ],
                [ 'shapenl612', "a\nb", '/app/a%0Ab',
                    '/app/a%0Ab, a newline inside the id' ],
              )
            {
                my ( $id, $ack_id, $play_url, $label ) = @$case;
                my ( $f, $err ) = $stage->( $id, 'gate_ack_spoof_bookmarkless', {
                    instruction  => $bookmarkless->('sec-new-612'),
                    ack_id       => $ack_id,
                    ack_play_url => $play_url,
                } );
                my $disk = $disk_of->($id);
                local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
                ok( $said->($f) && @{ $f->{fetches} || [] } >= 2
                      && $disk =~ /sec-old-612/ && $disk !~ /sec-new-612/
                      && ( $f->{editorValue} // '' ) =~ /sec-new-612/
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] },
                    "612 gate: a bookmarkless autosave answered by an acknowledgement naming $label, an id shape the server refuses 400 whole, Play standing over the held flight and the same text blurred again after it - a shown failure, nothing believed saved, nothing navigated and the edit still owed a carrier, a destination no save could ever have stored never a destination that stands" )
                  or diag "$err; " . $facts_of->($f);
            }
            {
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'pcthost612', 'sec-old-612' ) ) );
                my ( $f, $err ) = $capture->( 'pcthost612', 'gate_ws_blur_twice', {
                    instruction => $instruction_for->( 'a%0Ab612', 'pct-m-612' ),
                } );
                my @fetches = @{ $f->{fetches} || [] };
                ok( @fetches == 1 && ( $fetches[0]{answerStatus} // 0 ) == 200
                      && !@{ $f->{alerts} || [] } && !@{ $f->{errors} || [] }
                      && !@{ $f->{navigations} || [] } && !@{ $f->{submits} || [] }
                      && $disk_of->('a%0Ab612') =~ /pct-m-612/
                      && $renders612->( $ack612->($f)->{play_url}, 'pct-m-612' )
                      && $disk_of->('pcthost612') =~ /sec-old-612/,
                    '612 gate: the control - a genuine BOOKMARK of a%0Ab612, the percent spelling literal in the id and its destination escaped again, blurred and blurred again, stands whole believed with no alert, the marker on disk and the ack rendering it, a shape guard on a real newline never refusing the letters that spell one' )
                  or diag "$err; ack " . ( $ack612->($f)->{play_url} // 'none' )
                  . '; ' . $facts_of->($f);
            }
            {
                # Issue 661 retired this control too: a component
                # closing in dots is stripped by Win32, so x612/ ..
                # is refused in words on every leg (t/1211).
                $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                    $instruction_for->( 'xspacehost612', 'sec-old-612' ) ) );
                my $stored = eval {
                    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                        $instruction_for->( 'x612/ ..', 'xspace-m-612' ) ) );
                    1;
                };
                my $refusal = $@ // '';
                ok( !$stored && $refusal =~ /Invalid page id/
                      && $disk_of->('xspacehost612') =~ /sec-old-612/,
                    '612 gate: retired by 661 - a genuine BOOKMARK of x612/ .., a segment closing in dots, is refused in words with the host whole, never stored under a spelling Win32 strips' )
                  or diag "stored=" . ( $stored // 'no' ) . "; refusal $refusal";
            }
        }
    }

    # The parser and the page text, server side, the same gate.
    # Whitespace before the first modern header was repaired
    # alone: a NEL, a FEFF, plain spaces or a zero-width space
    # before the second header, TITLE first, still hid the
    # BOOKMARK whole, and the host was overwritten under a save
    # believed in silence. And the nonce placeholder was
    # substituted over the served page whole, so the literal
    # words in a page of its own came back as a pool of nonces.
    {
        my $disk612 = sub {
            my ($id) = @_;
            return eval { $store->read_saved_entry($id) } // '';
        };
        my $autosave612 = sub {
            my ( $id, $instruction ) = @_;
            return $request->(
                path => "/app/$id/edit", method => 'POST',
                body => 'mode=edit&dd_autosave=1&instruction='
                  . uri_escape_utf8($instruction) );
        };
        for my $case (
            [ 'nel2host612', 'nel2new612', 'nel2-m-612', "\x{85}", 'a NEL' ],
            [ 'feff2host612', 'feff2new612', 'feff2-m-612', "\x{FEFF}", 'a FEFF' ],
            [ 'space2host612', 'space2new612', 'space2-m-612', '   ', 'plain spaces' ],
            [ 'zwsp2host612', 'zwsp2new612', 'zwsp2-m-612', "\x{200B}", 'a zero-width space' ],
          )
        {
            my ( $host, $new, $marker, $prefix, $label ) = @$case;
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( $host, 'sec-old-612' ) ) );
            my ( $response, $error ) = $autosave612->( $host,
                "=== TITLE ===\nPin612\n${prefix}=== BOOKMARK ===\n$new\n"
                  . "=== HTML ===\n<p>$marker</p>\n" );
            ok( $response && $response->[0] == 200
                  && $disk612->($new) =~ /\Q$marker\E/
                  && $disk612->($host) =~ /sec-old-612/
                  && $disk612->($host) !~ /\Q$marker\E/,
                "612 gate: $label before the second modern header, TITLE first and the BOOKMARK behind it, stores the marker at $new with the host untouched whole - never no BOOKMARK seen because only the first header was repaired, the host overwritten in silence" )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', new ' . ( $disk612->($new) =~ /\Q$marker\E/ ? 'stored' : 'missing' )
                  . ', host ' . ( $disk612->($host) =~ /\Q$marker\E/ ? 'overwritten' : 'whole' ) );
        }
        {
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'zwsp1host612', 'sec-old-612' ) ) );
            my ( $response, $error ) = $autosave612->( 'zwsp1host612',
                "\x{200B}=== TITLE ===\nPin612\n=== BOOKMARK ===\nzwsp1new612\n"
                  . "=== HTML ===\n<p>zwsp1-m-612</p>\n" );
            my $zwsp1 = eval { $store->load_saved_page('zwsp1new612') };
            ok( $response && $response->[0] == 200
                  && $zwsp1 && ( $zwsp1->{title} // '' ) eq 'Pin612'
                  && $disk612->('zwsp1new612') =~ /zwsp1-m-612/
                  && $disk612->('zwsp1host612') =~ /sec-old-612/
                  && $disk612->('zwsp1host612') !~ /zwsp1-m-612/,
                '612 gate: a zero-width space before the first modern header, no whitespace any parser names, stores the marker at zwsp1new612 under its own title with the host untouched - an invisible character pasted at the top never a silent overwrite and never a title eaten in silence either' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', host ' . ( $disk612->('zwsp1host612') =~ /zwsp1-m-612/ ? 'overwritten' : 'whole' ) );
        }
        {
            # The counter: equals signs that are content stay
            # content. Judged on the parsed page, not the raw
            # bytes a store may keep whole whatever the parser
            # ate - the HTML body and the CODE body themselves.
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'counter612', 'sec-old-612' ) ) );
            my ( $response, $error ) = $autosave612->( 'counter612',
                "=== TITLE ===\nPin612\n=== BOOKMARK ===\ncounter612\n"
                  . "=== HTML ===\n<p>counter-m-612 === still html ===</p>\n"
                  . "  === not a section, still html 612\n"
                  . "=== CODE1 ===\nmy \$x612 = '=== CODE ===';\n"
                  . "  print \$x612; # === tail 612\n" );
            my $page  = eval { $store->load_saved_page('counter612') };
            my $body  = $page ? ( $page->{layout}{body} // '' ) : '';
            my $codes = $page
              ? join( "\n", map { $_->{body} // '' } @{ $page->{meta}{codes} || [] } ) : '';
            ok( $response && $response->[0] == 200
                  && $body =~ /counter-m-612 === still html ===/
                  && $body =~ /=== not a section, still html 612/
                  && $codes =~ /'=== CODE ==='/
                  && $codes =~ /# === tail 612/,
                '612 gate: the counter - equals signs inside HTML and CODE, mid-line, indented and quoted alike, stand whole in the parsed bodies, a header repair never eating the content it walks past' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . "; body [$body]; codes [$codes]" );
        }
        {
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'noncewords612', 'sec-old-612' ) ) );
            my ( $saved, $save_err ) = $autosave612->( 'noncewords612',
                $instruction_for->( 'noncewords612',
                    'nonce-words-612 __ACK_NONCES_JSON__ standing' ) );
            my ( $edit, $edit_err ) =
              $request->( path => '/app/noncewords612/edit' );
            my $html = $edit ? $edit->[2] : '';
            ok( $saved && $saved->[0] == 200 && $edit && $edit->[0] == 200
                  && $html =~ /nonce-words-612 __ACK_NONCES_JSON__ standing/
                  && $html =~ /ddPlayButton/,
                '612 gate: the literal placeholder words typed into a page of their own stand whole in the editor on reload, the editor script beside them - a substitution over the served page never turning the user text into a pool of nonces' )
              or diag( ( $saved ? "saved $saved->[0]" : "save died: $save_err" )
                  . ', ' . ( $edit ? "edit $edit->[0]" : "edit died: $edit_err" )
                  . ', literal ' . ( $html =~ /__ACK_NONCES_JSON__/ ? 'standing' : 'eaten' ) );
        }
        {
            # The one face of the indented header no standing cell
            # contradicts. Spaces before a valid BOOKMARK are
            # pinned recognised above, so an indented valid header
            # in an example splitting the page is the format
            # trade-off named in RESIDUALS, never pinned against
            # them. A second HTML header, indented or not, wiping
            # the first half in silence is no trade-off at all:
            # both halves stand, or the save is refused in words
            # with the disk old.
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'duphead612', 'sec-old-612' ) ) );
            my ( $response, $error ) = $autosave612->( 'duphead612',
                "=== TITLE ===\nPin612\n=== BOOKMARK ===\nduphead612\n"
                  . "=== HTML ===\n<p>dup-a-612</p>\n"
                  . "  === HTML ===\n<p>dup-b-612</p>\n" );
            my $page = eval { $store->load_saved_page('duphead612') };
            my $body = $page ? ( $page->{layout}{body} // '' ) : '';
            ok( ( $response && $response->[0] == 200
                    && $body =~ /dup-a-612/ && $body =~ /dup-b-612/ )
                  || ( $response && $response->[0] >= 400 && $response->[0] < 500
                    && $response->[2] =~ /[A-Za-z]{3,}/
                    && $disk612->('duphead612') =~ /sec-old-612/
                    && $disk612->('duphead612') !~ /dup-b-612/ ),
                '612 gate: an indented second HTML header under the first, both halves typed - both stand whole in the parsed body, or the save is refused in words with the disk old, never a 200 with the first half wiped in silence because a duplicate section started its list again' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . "; body [$body]" );
        }
        {
            # Every placeholder the editor template carries, typed
            # into a page of their own: the nonce words were
            # repaired alone and the form action substitution
            # still runs over the loaded source whole, so the
            # literal comes back as a route and the next save
            # stores the corruption. Judged where a user lives
            # it - the text the editor loads, saved back whole.
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( 'formwords612', 'sec-old-612' ) ) );
            my @words = qw(__FORM_ACTION__ __SOURCE_JSON__ __SOURCE__
              __TITLE__ __ACK_NONCES_JSON__ __BAR_HTML__);
            my $typed = join ' ', map { "word-612 $_ standing" } @words;
            my ( $saved, $save_err ) = $autosave612->( 'formwords612',
                $instruction_for->( 'formwords612', $typed ) );
            my ( $edit, $edit_err ) =
              $request->( path => '/app/formwords612/edit' );
            my $html = $edit ? $edit->[2] : '';
            my ($loaded_json) = $html =~ /^ddSource\.value = (".*");?$/m;
            my $loaded = defined $loaded_json
              ? eval { JSON::PP->new->decode($loaded_json) } : undef;
            my ( $again, $again_err ) = defined $loaded
              ? $autosave612->( 'formwords612', $loaded ) : ( undef, 'no loaded text' );
            my $disk = $disk612->('formwords612');
            ok( $saved && $saved->[0] == 200 && $edit && $edit->[0] == 200
                  && defined $loaded
                  && !grep( { $loaded !~ /word-612 \Q$_\E standing/ } @words )
                  && $again && $again->[0] == 200
                  && !grep( { $disk !~ /word-612 \Q$_\E standing/ } @words ),
                '612 gate: the literal placeholder words of the editor template itself, form action, source, title, nonces and bar alike, typed into a page - every one stands whole in the text the editor loads and whole on disk when that text is saved back, never a substitution over the loaded source rewriting the user text into a route and the next save storing the corruption' )
              or diag( ( $saved ? "saved $saved->[0]" : "save died: $save_err" )
                  . ', ' . ( $edit ? "edit $edit->[0]" : "edit died: $edit_err" )
                  . ', loaded ' . ( defined $loaded ? 'read' : 'missing' )
                  . ', eaten [' . join( ',', defined $loaded
                      ? grep { $loaded !~ /word-612 \Q$_\E standing/ } @words : @words ) . ']' );
        }
        # The duplicate section, the faces the HTML repair left.
        # The continue list names HTML, HEAD, NOTE, DESCRIPTION
        # and CODE alone, in the modern parser and the legacy one
        # alike, so a second STASH starts its list again and the
        # first half is wiped in silence under a 200, and an
        # empty indented duplicate - a header master read as
        # content and this branch recognises - wipes STASH, TITLE
        # or ICON whole, Untitled, none and an empty state where
        # the user typed values. An empty second BOOKMARK is
        # worse: no bookmark seen at all, the host overwritten
        # under an ack naming the host, the page named missing.
        # Every cell a triple either side of its disjunction:
        # the status, the disk and the parsed state, so a 200
        # keeping the raw bytes while the parser ate the value
        # is no pass, and a refusal that stored half of it is
        # no pass either. Outcome only: both halves standing,
        # the standing value kept, or the save refused 4xx in
        # words with the disk old.
        my $page612 = sub {
            my ($id) = @_;
            return eval { $store->load_saved_page($id) } || {};
        };
        my $state612 = sub {
            my ( $id, $key ) = @_;
            my $state = $page612->($id)->{state};
            return ref $state eq 'HASH' && defined $state->{$key} ? $state->{$key} : '';
        };
        my $refused_old612 = sub {
            my ( $response, $id, $marker ) = @_;
            return $response && $response->[0] >= 400 && $response->[0] < 500
              && ( $response->[2] // '' ) =~ /[A-Za-z]{3,}/
              && $disk612->($id) =~ /sec-old-612/
              && $disk612->($id) !~ /\Q$marker\E/;
        };
        my $seed612 = sub {
            my ($id) = @_;
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction_for->( $id, 'sec-old-612' ) ) );
        };
        {
            $seed612->('stashctl612');
            my ( $response, $error ) = $autosave612->( 'stashctl612',
                "=== TITLE ===\nKeep612\n=== ICON ===\nstar612\n"
                  . "=== BOOKMARK ===\nstashctl612\n"
                  . "=== STASH ===\na612 => 1,\nb612 => 2\n"
                  . "=== HTML ===\n<p>stashctl-m-612</p>\n" );
            my $page = $page612->('stashctl612');
            ok( $response && $response->[0] == 200
                  && $state612->( 'stashctl612', 'a612' ) eq '1'
                  && $state612->( 'stashctl612', 'b612' ) eq '2'
                  && ( $page->{title} // '' ) eq 'Keep612'
                  && ( $page->{meta}{icon} // '' ) eq 'star612'
                  && ( $page->{layout}{body} // '' ) =~ /stashctl-m-612/,
                '612 gate: the control - one modern STASH carrying both pairs, a TITLE and an ICON beside it, stands whole in the parsed state, title and icon under a 200, the spellings themselves proven before any duplicate is judged in them' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', a [' . $state612->( 'stashctl612', 'a612' ) . '] b ['
                  . $state612->( 'stashctl612', 'b612' ) . '] title ['
                  . ( $page->{title} // '' ) . '] icon [' . ( $page->{meta}{icon} // '' ) . ']' );
        }
        for my $case (
            [ 'stashdup612', 'stashdup-m-612',
                "=== BOOKMARK ===\nstashdup612\n=== STASH ===\na612 => 1\n"
                  . "  === STASH ===\nb612 => 2\n=== HTML ===\n<p>stashdup-m-612</p>\n",
                'a modern STASH and an indented second STASH, one pair typed in each' ],
            [ 'stashlegdup612', 'stashlegdup-m-612',
                "TITLE: Pin612\n$sep\nBOOKMARK: stashlegdup612\n$sep\nSTASH: a612 => 1\n"
                  . "$sep\nSTASH: b612 => 2\n$sep\nHTML: <p>stashlegdup-m-612</p>\n",
                'the legacy spelling of the same, two STASH sections one pair each' ],
          )
        {
            my ( $id, $marker, $instruction, $label ) = @$case;
            $seed612->($id);
            my ( $response, $error ) = $autosave612->( $id, $instruction );
            ok( ( $response && $response->[0] == 200
                    && $state612->( $id, 'a612' ) eq '1'
                    && $state612->( $id, 'b612' ) eq '2'
                    && ( $page612->($id)->{layout}{body} // '' ) =~ /\Q$marker\E/
                    && $disk612->($id) =~ /\Q$marker\E/ )
                  || ( $refused_old612->( $response, $id, $marker )
                    && $state612->( $id, 'a612' ) eq ''
                    && $state612->( $id, 'b612' ) eq '' ),
                "612 gate: $label - both halves stand whole in the parsed state under a 200 with the marker on disk, or the save is refused 4xx in words with the disk old and neither pair stored, never a 200 with the first half wiped in silence because the continue list named every content section but STASH" )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', a [' . $state612->( $id, 'a612' ) . '] b ['
                  . $state612->( $id, 'b612' ) . ']' );
        }
        for my $case (
            [ 'stashmt612', 'stashmt-m-612',
                "=== BOOKMARK ===\nstashmt612\n=== STASH ===\na612 => 1\n"
                  . "=== HTML ===\n<p>stashmt-m-612</p>\n  === STASH ===\n",
                sub { $state612->( 'stashmt612', 'a612' ) eq '1' },
                'an empty indented second STASH under a STASH carrying a pair' ],
            [ 'titlemt612', 'titlemt-m-612',
                "=== TITLE ===\nKeep612\n=== BOOKMARK ===\ntitlemt612\n"
                  . "=== HTML ===\n<p>titlemt-m-612</p>\n  === TITLE ===\n",
                sub { ( $page612->('titlemt612')->{title} // '' ) eq 'Keep612' },
                'an empty indented second TITLE under the title typed' ],
            [ 'iconmt612', 'iconmt-m-612',
                "=== ICON ===\nstar612\n=== BOOKMARK ===\niconmt612\n"
                  . "=== HTML ===\n<p>iconmt-m-612</p>\n  === ICON ===\n",
                sub { ( $page612->('iconmt612')->{meta}{icon} // '' ) eq 'star612' },
                'an empty indented second ICON under the icon typed' ],
            [ 'stashlegmt612', 'stashlegmt-m-612',
                "TITLE: Pin612\n$sep\nBOOKMARK: stashlegmt612\n$sep\nSTASH: a612 => 1\n"
                  . "$sep\nSTASH:\n$sep\nHTML: <p>stashlegmt-m-612</p>\n",
                sub { $state612->( 'stashlegmt612', 'a612' ) eq '1' },
                'the legacy spelling, an empty second STASH under a STASH carrying a pair' ],
          )
        {
            my ( $id, $marker, $instruction, $kept, $label ) = @$case;
            $seed612->($id);
            my ( $response, $error ) = $autosave612->( $id, $instruction );
            ok( ( $response && $response->[0] == 200 && $kept->()
                    && ( $page612->($id)->{layout}{body} // '' ) =~ /\Q$marker\E/
                    && $disk612->($id) =~ /\Q$marker\E/ )
                  || $refused_old612->( $response, $id, $marker ),
                "612 gate: $label - the standing value kept whole in the parsed page under a 200 with the marker on disk, or the save refused 4xx in words with the disk old, never a 200 with the value gone whole, an empty header this branch learned to recognise wiping what master read past as content" )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', kept ' . ( $kept->() ? 1 : 0 )
                  . ', disk ' . ( $disk612->($id) =~ /\Q$marker\E/ ? 'new' : 'old' ) );
        }
        {
            $seed612->('bmmt612');
            my ( $response, $error ) = $autosave612->( 'bmmt612',
                "=== BOOKMARK ===\nnewb612\n=== HTML ===\n<p>newb-m-612</p>\n"
                  . "  === BOOKMARK ===\n" );
            my $ack = $response
              ? ( eval { JSON::PP->new->decode( $response->[2] // '' ) } || {} ) : {};
            ok( ( $response && $response->[0] == 200
                    && ( $ack->{id} // '' ) eq 'newb612'
                    && $disk612->('newb612') =~ /newb-m-612/
                    && ( $page612->('newb612')->{layout}{body} // '' ) =~ /newb-m-612/
                    && $disk612->('bmmt612') =~ /sec-old-612/
                    && $disk612->('bmmt612') !~ /newb-m-612/ )
                  || ( $refused_old612->( $response, 'bmmt612', 'newb-m-612' )
                    && $disk612->('newb612') eq '' ),
                '612 gate: a BOOKMARK naming newb612, the HTML typed and an empty indented second BOOKMARK under it - newb612 stored whole under a 200 acking newb612 with the host untouched, or the save refused 4xx in words with the host old and newb612 absent whole, never no bookmark seen at all, the host overwritten in silence under an ack naming the host and the page named missing' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', ack id [' . ( $ack->{id} // '' ) . ']'
                  . ', newb ' . ( $disk612->('newb612') =~ /newb-m-612/ ? 'stored' : 'missing' )
                  . ', host ' . ( $disk612->('bmmt612') =~ /newb-m-612/ ? 'overwritten' : 'whole' ) );
        }
        # The next gate on the duplicate repair, probed live at
        # the fix head. NOTE and DESCRIPTION are one field under
        # two names, and an empty NOTE - indented under the
        # description typed, or standing first - takes the field
        # whole and the description is gone from disk and loaded
        # page alike under a 200. A duplicate saying nothing but
        # a format character is no empty duplicate to the repair:
        # a second TITLE of one FEFF leaves an invisible title,
        # a second BOOKMARK of one zero-width space stores an
        # invisible page and the page named is missing; a NEL
        # alone already stands as empty, and a FEFF-edged real
        # value stands pinned above, so saying nothing is the
        # line, never the character. And the STASH merge poisons
        # the ordinary half on disk: a JSON half the serializer
        # has always written in a spelling the loader refuses -
        # a negative, a hyphenated key, that core pre-existing -
        # merged beside an ordinary pair, and the loaded state
        # is empty whole, the ordinary half the merge itself
        # lost. Outcome only, a status, disk and loaded triple
        # either side: kept whole, or refused 4xx in words with
        # the disk old; a silent empty state never passes.
        for my $case (
            [ 'note1x612', 'note1-m-612',
                "=== BOOKMARK ===\nnote1x612\n=== DESCRIPTION ===\nDESCKEEP612\n"
                  . "=== HTML ===\n<p>note1-m-612</p>\n  === NOTE ===\n",
                'a DESCRIPTION typed and an empty indented NOTE under it' ],
            [ 'note2x612', 'note2-m-612',
                "=== NOTE ===\n=== BOOKMARK ===\nnote2x612\n"
                  . "=== DESCRIPTION ===\nDESCKEEP612\n=== HTML ===\n<p>note2-m-612</p>\n",
                'an empty NOTE standing first and the DESCRIPTION typed after it' ],
          )
        {
            my ( $id, $marker, $instruction, $label ) = @$case;
            $seed612->($id);
            my ( $response, $error ) = $autosave612->( $id, $instruction );
            local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
            ok( ( $response && $response->[0] == 200
                    && ( $page612->($id)->{description} // '' ) =~ /DESCKEEP612/
                    && $disk612->($id) =~ /DESCKEEP612/
                    && ( $page612->($id)->{layout}{body} // '' ) =~ /\Q$marker\E/ )
                  || $refused_old612->( $response, $id, $marker ),
                "612 gate: $label, one field under two names - the description kept whole on disk and in the loaded page under a 200, or the save refused 4xx in words with the disk old, never a 200 with the description wiped whole because an empty alias took the field" )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', desc [' . ( $page612->($id)->{description} // '' ) . ']' );
        }
        {
            $seed612->('note0x612');
            my ( $response, $error ) = $autosave612->( 'note0x612',
                "=== BOOKMARK ===\nnote0x612\n=== NOTE ===\n0\n"
                  . "=== HTML ===\n<p>note0-m-612</p>\n" );
            ok( $response && $response->[0] == 200
                  && ( $page612->('note0x612')->{description} // '' ) eq '0'
                  && ( $page612->('note0x612')->{layout}{body} // '' ) =~ /note0-m-612/,
                '612 gate: the control - a NOTE of 0 alone stands whole in the loaded page under a 200, a value that says something never read as empty for being false' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', desc [' . ( $page612->('note0x612')->{description} // '' ) . ']' );
        }
        for my $case (
            [ 'cftitle612', 'cf-m-612', "\x{FEFF}", 0,
                'a second TITLE saying one FEFF and nothing else' ],
            [ 'cfnel612', 'cfnel-m-612', "\x{85}", 1,
                'the control - a second TITLE saying one NEL and nothing else, empty already' ],
          )
        {
            my ( $id, $marker, $only, $control, $label ) = @$case;
            $seed612->($id);
            my ( $response, $error ) = $autosave612->( $id,
                "=== TITLE ===\nKeep612\n=== BOOKMARK ===\n$id\n"
                  . "=== HTML ===\n<p>$marker</p>\n  === TITLE ===\n$only\n" );
            my $kept = $response && $response->[0] == 200
              && ( $page612->($id)->{title} // '' ) eq 'Keep612'
              && ( $page612->($id)->{layout}{body} // '' ) =~ /\Q$marker\E/
              && $disk612->($id) =~ /\Q$marker\E/;
            local $TODO = $control ? undef : 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
            ok( $control ? $kept
                  : ( $kept || $refused_old612->( $response, $id, $marker ) ),
                "612 gate: $label, indented under the title typed - the standing title kept whole in the loaded page under a 200 with the marker on disk"
                  . ( $control ? ', the empty line itself proven before a format character is judged on it'
                      : ', or the save refused 4xx in words with the disk old, never a 200 under an invisible title, and a FEFF-edged real value pinned above still standing either way' ) )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', title kept ' . ( ( $page612->($id)->{title} // '' ) eq 'Keep612' ? 1 : 0 ) );
        }
        {
            $seed612->('cfbmhost612');
            my ( $response, $error ) = $autosave612->( 'cfbmhost612',
                "=== BOOKMARK ===\ncfnamed612\n=== HTML ===\n<p>cfbm-m-612</p>\n"
                  . "  === BOOKMARK ===\n\x{200B}\n" );
            my $ack = $response
              ? ( eval { JSON::PP->new->decode( $response->[2] // '' ) } || {} ) : {};
            local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
            ok( $disk612->("\x{200B}") eq ''
                  && ( ( $response && $response->[0] == 200
                        && ( $ack->{id} // '' ) eq 'cfnamed612'
                        && $disk612->('cfnamed612') =~ /cfbm-m-612/
                        && ( $page612->('cfnamed612')->{layout}{body} // '' ) =~ /cfbm-m-612/
                        && $disk612->('cfbmhost612') =~ /sec-old-612/
                        && $disk612->('cfbmhost612') !~ /cfbm-m-612/ )
                    || ( $refused_old612->( $response, 'cfbmhost612', 'cfbm-m-612' )
                        && $disk612->('cfnamed612') eq '' ) ),
                '612 gate: a BOOKMARK naming cfnamed612, the HTML typed and a second BOOKMARK saying one zero-width space and nothing else - cfnamed612 stored whole under a 200 acking cfnamed612 with the host untouched and no invisible page, or the save refused 4xx in words with the host old and neither page stored, never a 200 storing an invisible page whole and the page named missing' )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ', named ' . ( $disk612->('cfnamed612') =~ /cfbm-m-612/ ? 'stored' : 'missing' )
                  . ', invisible ' . ( $disk612->("\x{200B}") eq '' ? 'absent' : 'stored' ) );
        }
        for my $case (
            [ 'stashneg612', 'stashneg-m-612', '{"a612":-5}', 'a612', '-5',
                'a JSON STASH half carrying a negative' ],
            [ 'stashkey612', 'stashkey-m-612', '{"my-key612":1}', 'my-key612', '1',
                'a JSON STASH half carrying a hyphenated key' ],
          )
        {
            my ( $id, $marker, $half, $key, $value, $label ) = @$case;
            $seed612->($id);
            my ( $response, $error ) = $autosave612->( $id,
                "=== BOOKMARK ===\n$id\n=== STASH ===\n$half\n"
                  . "  === STASH ===\nc612 => 2\n=== HTML ===\n<p>$marker</p>\n" );
            local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
            ok( ( $response && $response->[0] == 200
                    && $state612->( $id, $key ) eq $value
                    && $state612->( $id, 'c612' ) eq '2'
                    && ( $page612->($id)->{layout}{body} // '' ) =~ /\Q$marker\E/
                    && $disk612->($id) =~ /\Q$marker\E/ )
                  || ( $refused_old612->( $response, $id, $marker )
                    && $state612->( $id, 'c612' ) eq '' ),
                "612 gate: $label merged beside an ordinary c612 pair, judged loaded from disk - both halves standing whole in the loaded state under a 200 with the marker on disk, or the save refused 4xx in words with the host old, never a 200 whose loaded state is empty whole, the ordinary half poisoned on disk by the half beside it" )
              or diag( ( $response ? "answered $response->[0]" : "died: $error" )
                  . ", $key [" . $state612->( $id, $key ) . '] c ['
                  . $state612->( $id, 'c612' ) . ']' );
        }
    }

}

# PR 613 reviewer round, 18 Dec 2026. Each comment adjudicated on
# code and probe evidence; the whole list stands in the POD. Two
# ordinary gate faults here, two follow-ups TODO, and the double
# render GET pinned with its own scenario above.
{
    my $sep613 = ':' . ( '-' x 80 ) . ':';
    my $zh613  = "\x{4e2d}\x{6587}";
    my $request613 = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle( remote_addr => '127.0.0.1',
                headers => { host => '127.0.0.1' }, %args );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $wire_bytes613 = sub {
        my ($text) = @_;
        $text //= '';
        return utf8::is_utf8($text) ? encode( 'UTF-8', $text ) : $text;
    };

    # CodeRabbit PageRuntime 636, probed: a skill instruction is
    # read as bytes, the captured CODE output now decodes to
    # flagged text even for plain ASCII, and the join promotes
    # the static UTF-8 bytes byte by byte. The plain skill page
    # beside it, no CODE, renders exact - the control in the
    # same cell. A branch regression on an ordinary skill page,
    # never the non-ASCII CODE capture follow-up: the CODE here
    # prints ASCII alone.
    {
        my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
            'zhskill613', 'dashboards' );
        make_path($dir);
        for my $case (
            [ 'page613',  "CODE0: print 'ok613';\n$sep613\n" ],
            [ 'plain613', '' ],
          )
        {
            my ( $name, $code ) = @$case;
            open my $fh, '>', File::Spec->catfile( $dir, $name ) or die "seed $name: $!";
            binmode $fh;
            print {$fh} encode( 'UTF-8',
                "TITLE: T613\n$sep613\nBOOKMARK: zhskill613/$name\n$sep613\n"
                  . $code . "HTML: <p>$zh613 zh-m-613</p>\n" );
            close $fh;
        }
        my ($coded) = $request613->( path => '/app/zhskill613/page613', method => 'GET' );
        my ($plain) = $request613->( path => '/app/zhskill613/plain613', method => 'GET' );
        my $coded_bytes = $wire_bytes613->( $coded ? $coded->[2] : '' );
        my $plain_bytes = $wire_bytes613->( $plain ? $plain->[2] : '' );
        ok( $plain && $plain->[0] == 200
              && index( $plain_bytes, encode( 'UTF-8', $zh613 ) ) >= 0
              && $coded && $coded->[0] == 200
              && index( $coded_bytes, 'ok613' ) >= 0
              && index( $coded_bytes, encode( 'UTF-8', $zh613 ) ) >= 0
              && index( $coded_bytes, encode( 'UTF-8', "\x{e4}\x{b8}\x{ad}" ) ) < 0,
            '612 skill: a skill page with Chinese static HTML and CODE printing plain ASCII renders the Chinese exact, encoded once, the CODE-less twin exact beside it, never the static bytes promoted byte by byte beside decoded capture' )
          or diag 'coded ' . ( $coded ? $coded->[0] : 'none' )
          . ' zh ' . ( index( $coded_bytes, encode( 'UTF-8', $zh613 ) ) >= 0 ? 1 : 0 )
          . ' mojibake ' . ( index( $coded_bytes, encode( 'UTF-8', "\x{e4}\x{b8}\x{ad}" ) ) >= 0 ? 1 : 0 )
          . '; plain zh ' . ( index( $plain_bytes, encode( 'UTF-8', $zh613 ) ) >= 0 ? 1 : 0 );
    }

    # CodeRabbit App 757, probed: the cafe action pinned above
    # through handle() answers 404 through the real Dancer2 app,
    # which calls dispatch_request direct and never meets the
    # path decode handle() alone carries. The same provider, the
    # same href, the server a browser actually talks to.
    {
        require Developer::Dashboard::ActionRunner;
        require Developer::Dashboard::PageResolver;
        require Developer::Dashboard::Web::DancerApp;
        require HTTP::Request;
        make_path( $paths->config_root );
        open my $cfh, '>', $paths->config_root . '/config.json' or die "provider config: $!";
        print {$cfh} '{"providers":[{"id":"actcafe613","page":{"id":"actcafe613",'
          . '"title":"Act","layout":{"body":"act body"},"state":{"alpha":"one613"},'
          . '"actions":[{"id":"caf\u00e9act613","label":"Cafe","kind":"builtin",'
          . '"builtin":"page.state","safe":1}]}}]}';
        close $cfh;
        my $act_config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
        my $act_actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
        my $act_app     = Developer::Dashboard::Web::App->new(
            auth     => $auth,
            config   => $act_config,
            pages    => $store,
            sessions => $sessions,
            actions  => $act_actions,
            resolver => Developer::Dashboard::PageResolver->new(
                config => $act_config, pages => $store, paths => $paths, actions => $act_actions ),
        );
        local @INC = ( "$Bin/lib", @INC );
        require Local::PSGITest;
        my $psgi = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $act_app );
        my $href = '/app/actcafe613/action/'
          . uri_escape( encode( 'UTF-8', "caf\x{e9}act613" ) );
        my $wire = eval {
            Local::PSGITest::request( $psgi,
                HTTP::Request->new( POST => "http://127.0.0.1$href",
                    [ 'Content-Type' => 'application/x-www-form-urlencoded' ], '' ) );
        };
        ok( $wire && $wire->code == 200 && $wire->content =~ /one613/,
            '612 dancer: a cafe action id href through the real Dancer2 dispatch, PATH_INFO percent-decoded once as bytes, runs the action whole, never 404 because only handle() decodes the path' )
          or diag $wire ? 'answered ' . $wire->code . ': ' . substr( $wire->content, 0, 160 )
          : "died: $@";
        unlink $paths->config_root . '/config.json';
    }

    # CodeRabbit PageStore 190, probed true and exotic: BOOKMARK
    # naming slash-space-demo stores a leading-space file
    # discovery never lists and load never finds. The exotic
    # parser and id follow-up, by the standing ruling.
    {
        my $saved = eval {
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: T613\n$sep613\nBOOKMARK: / demo613\n$sep613\nHTML: <p>slashspace613</p>\n" ) );
            1;
        };
        my @listed = grep { /demo613/ } $store->list_saved_pages;
        my $loaded = @listed ? eval { $store->load_saved_page( $listed[0] ) } : undef;
        local $TODO = 'Ryan ruling 18 Dec 2026 exotic parser/id shapes out of the 612 ordinary gate; follow-up ticket for exotic parser and id spellings, to be raised by Ryan';
        ok( !$saved
              || ( @listed == 1 && $loaded
                    && ( $loaded->{layout}{body} // '' ) =~ /slashspace613/ ),
            '612 id: a BOOKMARK naming slash-space-demo613 is refused, or stored under one canonical id discovery lists and load reads back whole, never a leading-space file no inventory can see' )
          or diag 'saved ' . ( $saved ? 1 : 0 ) . '; listed [' . join( ',', @listed ) . ']';
    }

    # CodeRabbit Auth 559, true in the public API alone: no
    # product caller hands add_user flagged text - the CLI argv
    # is bytes, the web only verifies - and a flagged Latin-1
    # record could never log in over the web on master either.
    # The in-process round trip is still a record that verified
    # and now does not, so it stands TODO for a credential
    # encoding follow-up, never the ordinary gate. The legacy
    # record is spelled exactly as master hashed it: Latin-1
    # bytes in the single-round SHA-256.
    {
        require Digest::SHA;
        $auth->add_user( username => 'latin613', password => 'password-123', role => 'helper' );
        my ($file) = grep { -f $_ }
          map { File::Spec->catfile( $_, 'latin613.json' ) } $paths->users_roots;
        my $stood = 0;
        if ($file) {
            my $latin = "caf" . pack( 'C', 0xE9 ) . '-pass-123';
            open my $fh, '>', $file or die "rewrite $file: $!";
            print {$fh} JSON::PP->new->encode( {
                username      => 'latin613',
                role          => 'helper',
                salt          => 'salt613',
                password_hash => Digest::SHA::sha256_hex( join ':', 'salt613', 'latin613', $latin ),
            } );
            close $fh;
            $stood = 1;
        }
        my $flagged = "caf\x{e9}-pass-123";
        utf8::upgrade($flagged);
        my $user = eval { $auth->verify_user( username => 'latin613', password => $flagged ) };
        local $TODO = 'follow-up ticket for credential encoding compatibility, to be raised by Ryan: no product caller creates a flagged Latin-1 record and one never logged in over the web on master, so it stands out of the 612 ordinary gate';
        ok( $stood && $user && ( $user->{username} // '' ) eq 'latin613',
            '612 login: a standing record hashed from a flagged Latin-1 cafe password as master hashed it still verifies that password and migrates, never locked out by the UTF-8 credential bytes' )
          or diag 'record stood ' . $stood . '; verified ' . ( $user ? 1 : 0 );
    }
    # The two gaps named on PR 613 at 450bdb32, pinned by name.
    # Legacy single-round SHA-256: a record master wrote from
    # UTF-8 password bytes (CLI shape), met over the web where
    # the shared parser now hands over flagged text. Wrong
    # password first, so a 302 cannot be vacuous; then the real
    # one, the record upgraded to PBKDF2 on disk, and a second
    # login proving the upgraded record verifies the same text.
    for my $case (
        [ 'cafe',    'legcafe613', encode( 'UTF-8', "caf\x{e9}-pass-123" ) ],
        [ 'Chinese', 'legzh613',   encode( 'UTF-8', $zh613 . '-password-123' ) ],
      )
    {
        my ( $label, $user, $password ) = @$case;
        require Digest::SHA;
        $auth->add_user( username => $user, password => 'password-123', role => 'helper' );
        my ($file) = grep { -f $_ }
          map { File::Spec->catfile( $_, "$user.json" ) } $paths->users_roots;
        my $stood = 0;
        if ($file) {
            open my $fh, '>', $file or die "rewrite $file: $!";
            print {$fh} JSON::PP->new->encode( {
                username      => $user,
                role          => 'helper',
                salt          => 'salt613',
                password_hash => Digest::SHA::sha256_hex( join ':', 'salt613', $user, $password ),
            } );
            close $fh;
            $stood = 1;
        }
        my $login = sub {
            my ($candidate) = @_;
            my ($response) = $request613->(
                path => '/login', method => 'POST', remote_addr => '203.0.113.7',
                body => "username=$user&password=" . uri_escape($candidate) );
            return $response ? $response->[0] : 0;
        };
        my $wrong = $login->( $password . 'x' );
        my $first = $login->($password);
        my $record = $file && -f $file ? do {
            open my $rfh, '<', $file; local $/; my $t = <$rfh>; close $rfh;
            eval { JSON::PP->new->decode($t) } || {};
        } : {};
        my $second = $login->($password);
        ok( $stood && $wrong == 401 && $first == 302
              && ( $record->{password_scheme} // '' ) eq 'pbkdf2-hmac-sha256'
              && $second == 302,
            "612 login: a legacy single-round SHA-256 record with a $label UTF-8 password refuses a wrong password 401, logs the real one in 302 over the web, upgrades to PBKDF2 on disk and logs in again, never locked out by the decoded parser" )
          or diag "stood $stood wrong $wrong first $first scheme "
          . ( $record->{password_scheme} // 'none' ) . " second $second";
    }

    # Skill 409 by name: the status spelling itself, both doors
    # (autosave and edit-mode Save), disk untouched, with the
    # render door beside them proving Play still renders typed.
    {
        my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
            'stat613', 'dashboards' );
        make_path($dir);
        my $file = File::Spec->catfile( $dir, 'page613' );
        open my $fh, '>', $file or die "seed stat613: $!";
        print {$fh} "TITLE: T613\n$sep613\nBOOKMARK: stat613/page613\n$sep613\nHTML: <p>stat-old-613</p>\n";
        close $fh;
        my $typed = "TITLE: T613\n$sep613\nBOOKMARK: stat613/page613\n$sep613\nHTML: <p>stat-new-613</p>\n";
        my $disk = sub { open my $d, '<', $file; local $/; my $t = <$d>; close $d; $t };
        for my $case (
            [ 'autosave', 'mode=edit&dd_autosave=1&instruction=' ],
            [ 'edit-mode Save', 'mode=edit&instruction=' ],
          )
        {
            my ( $response, $error ) = $request613->(
                path => '/app/stat613/page613/edit', method => 'POST',
                body => $case->[1] . uri_escape($typed) );
            ok( $response && $response->[0] == 409
                  && $response->[2] =~ /read only, not saved/
                  && $disk->() =~ /stat-old-613/ && $disk->() !~ /stat-new-613/,
                "612 skill: a skill page $case->[0] answers exactly 409 in words with the skill file untouched, never a 200 ack for nothing stored" )
              or diag $response ? "answered $response->[0]: " . substr( $response->[2], 0, 120 ) : "died: $error";
        }
        my ( $render, $rerr ) = $request613->(
            path => '/app/stat613/page613/edit', method => 'POST',
            body => 'mode=render&instruction=' . uri_escape($typed) );
        ok( $render && $render->[0] == 200 && $render->[2] =~ /stat-new-613/
              && $disk->() =~ /stat-old-613/,
            '612 skill: the render door beside the 409s renders the typed page 200 with the skill file still old, Play never refused with the save' )
          or diag $render ? "answered $render->[0]" : "died: $rerr";
    }
}

# Issue 627: autosave ordering whole, the 612 residuals' sequence
# ruling taken up as its own ticket. On master 3cfe43537 the ack
# is saved, id and play_url alone (App.pm _autosave_ack_response),
# page_edit_post_response saves whatever instruction arrives with
# no revision, sequence, hash or lock between carriers, and the
# guide says it plainly: last to land wins, no conflict shown.
# These cells pin the outcome the ticket names and no mechanism:
# an older carrier delivered after a newer save never takes the
# disk back, a tab loaded before the disk moved on never wins in
# silence, and a refusal a standing page can be shown is shown.
# Every carrier is the real page's own wire bytes answered by the
# real app, so whatever ordering the page and the server agree
# rides whole; the cells choose only the delivery order, which
# is the network's, never the client's. The served ddSource line
# stands in these cells (only block loading is removed, the
# editor stub loaded with the seed byte for byte), so a base the
# page reads off its own loaded text is the real one, never an
# empty harness artefact. Ryan's later rulings of 19 Dec 2026
# stand below the controls: ordering scoped to the served
# editor carrier only, direct posts the legacy road named
# residual, a standing rename target, and a restart.
{
    my $sep627 = ':' . ( '-' x 80 ) . ':';
    my $instruction627 = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin627\n$sep627\nBOOKMARK: $id\n$sep627\nHTML: <p>$marker</p>\n";
    };
    my $request627 = sub {
        my (%args) = @_;
        my $which = delete $args{_app627} || $app;
        my $response = eval {
            my $r = $which->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $disk627 = sub { my ($id) = @_; return eval { $store->read_saved_entry($id) } // '' };
    my $holds627 = sub {
        my ( $id, $want, $not ) = @_;
        my $disk = $disk627->($id);
        return $disk =~ /\Q$want\E/ && $disk !~ /\Q$not\E/;
    };

    # Ryan, 19 Dec 2026: conflict words plain, words a user
    # understands, never a code alone and never the standing
    # generic "the edit could not be saved" either, which says
    # nothing about why. Narrowing ruling, Ryan 19 Dec 2026: no
    # exact sentence, at least three words, at least one naming
    # changed, version or reload (their plain synonyms count:
    # updated or modified, revision, reopen or refresh).
    # Conflict, stale or sequence alone name no way out and no
    # longer pass.
    my $plain627 = sub {
        my ($text) = @_;
        $text //= '';
        $text =~ s/<[^>]*>/ /g;
        my @words = $text =~ /[A-Za-z]{2,}/g;
        return @words >= 3
          && $text =~ /\b(?:chang\w*|updated|modified|version|revision|reload\w*|reopen\w*|refresh\w*)\b/i;
    };

    SKIP: {
        skip 'node is not available on this machine', 35 if !command_in_path('node');

        my $decoded627 = sub {
            my ($value) = @_;
            return '' if !defined $value;
            $value =~ s/&lt;/</g;  $value =~ s/&gt;/>/g;
            $value =~ s/&quot;/"/g; $value =~ s/&#39;/'/g;
            $value =~ s/&amp;/&/g;
            return $value;
        };
        # Loading and running are two steps, so two tabs can both
        # be served before either saves: a stale tab is stale in
        # its script, its inputs and its loaded text alike.
        # One editor page as the server answered it, however it
        # was answered - a plain load, or a refusal landing the
        # user back in the editor - so a refused editor runs its
        # own served script over its own served inputs exactly as
        # a loaded one does, nothing re-spelled by the cell. The
        # standing text is what its blocks hold, the one thing
        # the removed block loading would have put there.
        my $tab627 = sub {
            my ( $html, $standing ) = @_;
            $html //= '';
            my ($page_script) = grep { /ddPlayButton/ } ( $html =~ /<script>(.*?)<\/script>/gs );
            $page_script //= '';
            $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
            my ( $form_attrs, $form_html ) =
              $html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            $form_attrs //= ''; $form_html //= '';
            my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
            my ($play_attrs) = $html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
            my ($play_url) = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
            my @inputs;
            while ( $form_html =~ /<input([^>]*)>/g ) {
                my $attrs = $1;
                my %input = map { $_ => $decoded627->( ( $attrs =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
                push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
            }
            my @ids = $html =~ /\bid="([^"]+)"/g;
            return { script => $page_script, form_action => $decoded627->($form_action),
                play_url => $decoded627->($play_url), inputs => \@inputs, page_ids => \@ids,
                html => $html, loaded => $standing // '' };
        };
        my $load627 = sub {
            my ( $id, $path627, $which ) = @_;
            my ($edit) = $request627->( path => $path627 // "/app/$id/edit",
                ( $which ? ( _app627 => $which ) : () ) );
            return $tab627->( $edit ? $edit->[2] : '',
                $path627 ? '' : $disk627->($id) );
        };
        my $run627 = sub {
            my ( $tab, $scenario, $extra ) = @_;
            my ( $out, $err, $exit ) = _run_driver( $driver, $tab->{script}, {
                scenarios          => [$scenario],
                has_play_url       => $tab->{play_url} ne '' ? 1 : 0,
                play_url           => $tab->{play_url},
                form_action        => $tab->{form_action},
                inputs             => $tab->{inputs},
                page_ids           => $tab->{page_ids},
                loaded_instruction => $tab->{loaded},
                %{ $extra || {} },
            } );
            my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
        };
        my $seed627 = sub {
            my ($id) = @_;
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction627->( $id, 'seed-627' ) ) );
            return $load627->($id);
        };
        my $carriers627 = sub {
            my ($f) = @_;
            return sort { ( $a->{n} // 0 ) <=> ( $b->{n} // 0 ) }
              ( @{ $f->{fetches} || [] }, @{ $f->{beacons} || [] } );
        };
        my $carries627 = sub {
            my ( $record, $marker ) = @_;
            # Wire bytes only, never the DOM copy recorded beside
            # them: a fetch whose body never carried the text is
            # no carrier of it, whatever stood in the editor.
            return ( $record->{body} // '' ) =~ /\Q$marker\E/;
        };
        # Shown, and shown plain: an alert or a line on the page
        # that passes $plain627. Any alert at all no longer
        # counts, because the generic save-failed alert would
        # satisfy it while telling the user nothing.
        # Delivery is a premise, never a claim: a carrier the
        # harness held, refused at quota or lost on the bridge
        # carries no answer status, and a disk judged after one
        # would green an ordering that was never asked. Both
        # fetch and beacon records take the real app's status
        # when, and only when, their bytes were bridged.
        my $delivered627 = sub { my ($r) = @_; return $r && ( $r->{answerStatus} // 0 ) > 0 };
        # A refusal, whole (Ryan narrowing, 19 Dec 2026): every
        # conflict here - stale, create-create, rename onto a
        # standing page - is delivered to the real app and
        # answered exactly 409, never 2xx quietly discarding,
        # never a 5xx crash, never another 4xx, with plain
        # words as above in the answer body and no saved
        # acknowledgement. Judged in every race cell through
        # this helper, closed-page carriers included, never
        # the disk alone.
        my $refused627 = sub {
            my ($r) = @_;
            my $status = $r ? ( $r->{answerStatus} // 0 ) : 0;
            return $r && $status == 409 && $plain627->( $r->{answerBody} )
              && ( $r->{answerBody} // '' ) !~ /"saved"\s*:\s*"?1\b/;
        };
        my $acked627 = sub {
            my ($r) = @_;
            my $status = $r ? ( $r->{answerStatus} // 0 ) : 0;
            return $r && $status >= 200 && $status < 300;
        };
        # Save carriers only: a POST whose wire bytes carry the
        # text, never a refill or a GET that happened to answer.
        my $saves627 = sub {
            my ( $f, $marker ) = @_;
            return grep { ( $_->{method} // '' ) eq 'POST' && $carries627->( $_, $marker ) }
              $carriers627->($f);
        };
        # The refused carrier, or nothing: at least one delivered
        # save carrier of the text, and every delivered one
        # refused as above, so a retry that lands or crashes reds.
        my $refused_carrier627 = sub {
            my ( $f, $marker ) = @_;
            my @delivered = grep { $delivered627->($_) } $saves627->( $f, $marker );
            # Parentheses load bearing: without them grep's list
            # swallows the ternary, so a refused carrier came
            # back as plain 1 and $visible627 died on it as a
            # hash ref - invisible on master, where nothing was
            # ever refused, fatal the moment the fix greens.
            return ( @delivered && !( grep { !$refused627->($_) } @delivered ) )
              ? $delivered[0] : undef;
        };
        # Shown after that carrier was answered, in plain words,
        # an alert or a line on the page; a confirm, or words
        # standing from earlier in the scenario, count for nothing.
        my $visible627 = sub {
            my ( $f, $carrier ) = @_;
            return $carrier && grep { ( $_->{kind} // '' ) ne 'confirm'
                  && ( $_->{after} // 0 ) >= ( $carrier->{n} // 0 )
                  && $plain627->( $_->{text} ) } @{ $f->{signals} || [] };
        };
        # A captured submit delivered as captured: its own wire
        # body, duplicates and all, under its own content type.
        my $deliver_submit627 = sub {
            my ($submit) = @_;
            my $destination = $submit->{action} // '';
            $destination =~ s{\Ahttps?://[^/]+}{};
            my ( $path, $query ) = split /\?/, $destination, 2;
            my ($response) = $request627->(
                path => $path, ( defined $query ? ( query => $query ) : () ),
                method => 'POST', body => $submit->{body} // '',
                headers => { host => '127.0.0.1',
                    'content-type' => $submit->{contentType} // 'application/x-www-form-urlencoded',
                    'Content-Type' => $submit->{contentType} // 'application/x-www-form-urlencoded' },
            );
            return $response;
        };
        my $next_load627 = sub {
            my ( $id, $want, $not ) = @_;
            my $tab = $load627->($id);
            return ( $tab->{html} // '' ) =~ /\Q$want\E/
              && ( $tab->{html} // '' ) !~ /\Q$not\E/;
        };
        my $summary627 = sub {
            my ( $f, $id ) = @_;
            return 'carriers ['
              . join( ' ', map { ( $_->{n} // '?' ) . ':'
                    . ( ( $_->{body} // '' ) =~ /([a-z]+-[a-z0-9-]*627)/ ? $1 : '?' )
                    . ':' . ( $_->{answerStatus} // $_->{outcome} // '?' )
                    . ':' . ( $_->{accepted} // '?' ) } $carriers627->($f) )
              . '] submits ' . scalar( @{ $f->{submits} || [] } )
              . ' alerts ' . scalar( @{ $f->{alerts} || [] } )
              . ' errors [' . join( '; ', @{ $f->{errors} || [] } ) . '] disk '
              . ( $disk627->($id) =~ /([a-z]+-[a-z0-9-]*627)/ ? $1 : 'neither' );
        };

        # The concrete cell off the ticket: A pending, B closed
        # over it, A delivered last. The premises are load
        # bearing - A really left, a B carrier really left after
        # it and was accepted - so the disk is judged only where
        # the race was really staged.
        for my $case (
            [ 'ordclose627', 'ord627_close_late_fetch', 'ordclose627',
              '627 ordering: an autosave pending while a newer edit closes over it, delivered after the closing carrier, never takes the disk back, the next load shows the newer edit' ],
            [ 'ordren627', 'ord627_rename_late_fetch', 'ordrennew627',
              '627 rename: the same race typed under a BOOKMARK that is not the route ends with the renamed page at the newer edit, the older carrier never renaming over it' ],
          )
        {
            my ( $id, $scenario, $target, $label ) = @$case;
            my $tab = $seed627->($id);
            my ( $f, $err ) = $run627->( $tab, $scenario, {
                instruction_a => $instruction627->( $target, 'older-627' ),
                instruction_b => $instruction627->( $target, 'newer-627' ),
            } );
            my ($a) = grep { ( $_->{kind} // '' ) eq 'fetch' } $saves627->( $f, 'older-627' );
            my @b = grep { $a && ( $_->{n} // 0 ) > ( $a->{n} // 0 ) && $acked627->($_) }
              $saves627->( $f, 'newer-627' );
            ok( $refused627->($a) && @b && !@{ $f->{errors} || [] }
                  && $holds627->( $target, 'newer-627', 'older-627' )
                  && $next_load627->( $target, 'newer-627', 'older-627' ), $label )
              or diag "$err; " . $summary627->( $f, $target );
        }

        {
            my $tab = $seed627->('ordbeacon627');
            my ( $f, $err ) = $run627->( $tab, 'ord627_late_beacon', {
                instruction_a => $instruction627->( 'ordbeacon627', 'older-627' ),
                instruction_b => $instruction627->( 'ordbeacon627', 'newer-627' ),
            } );
            my ($beacon) = grep { ( $_->{kind} // '' ) eq 'beacon' } $saves627->( $f, 'older-627' );
            my @b = grep { $acked627->($_) } $saves627->( $f, 'newer-627' );
            ok( $refused627->($beacon) && @b && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordbeacon627', 'newer-627', 'older-627' ),
                '627 beacon: a closing beacon delayed past a newer acked save, delivered with no input after it, never takes the disk back' )
              or diag "$err; " . $summary627->( $f, 'ordbeacon627' );
        }

        {
            # The slow submit across tabs: this page locks under
            # its own navigation on master, and that lock is no
            # ordering, because the other tab stands free. Both
            # served at the seed, one Plays into a submit the
            # network holds, the other saves and is acked over a
            # disk still at the seed, and only then the captured
            # submit is delivered whole, every field as captured.
            my $play_tab  = $seed627->('ordsubmit627');
            my $other_tab = $load627->('ordsubmit627');
            my ( $played, $perr ) = $run627->( $play_tab, 'ord627_tab_play',
                { instruction_a => $instruction627->( 'ordsubmit627', 'older-627' ) } );
            my ($submit) = @{ $played->{submits} || [] };
            my $at_seed = $holds627->( 'ordsubmit627', 'seed-627', 'older-627' );
            my ( $f, $err ) = $run627->( $other_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordsubmit627', 'newer-627' ) } );
            my $stood = $holds627->( 'ordsubmit627', 'newer-627', 'seed-627' );
            my $late = $submit ? $deliver_submit627->($submit) : undef;
            my $late_status = $late ? $late->[0] : 0;
            ok( $submit && ( $submit->{kind} // '' ) eq 'submit'
                  && $carries627->( $submit, 'older-627' ) && $at_seed && $stood
                  && $late_status == 409
                  && $plain627->( $late->[2] ) && ( $late->[2] // '' ) !~ /"saved"\s*:\s*"?1\b/
                  && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordsubmit627', 'newer-627', 'older-627' ),
                '627 submit: a slow Play form submit delivered whole after another tab saved and was acked is refused 409 in plain words with no saved acknowledgement, never taking the disk back, the navigation lock on its own page no ordering at all' )
              or diag "$perr $err; at seed $at_seed newer stood $stood late $late_status: "
              . substr( $late ? $late->[2] // '' : '', 0, 160 ) . '; '
              . $summary627->( $f, 'ordsubmit627' );
        }

        # Two tabs, both served before either saves. The first
        # save is acked for real; the stale tab then tries its
        # own text over a disk it never saw. No silent loss either
        # way it is read: the acked text stands, and the page
        # still standing is told, in an alert or in words on it.
        {
            my $first_tab = $seed627->('ordtabs627');
            my $stale_tab = $load627->('ordtabs627');
            my ( $first, $ferr ) = $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordtabs627', 'first-627' ) } );
            my $stood = $holds627->( 'ordtabs627', 'first-627', 'seed-627' );
            my ( $f, $err ) = $run627->( $stale_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordtabs627', 'stale-627' ) } );
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            ok( $stood && $tried && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordtabs627', 'first-627', 'stale-627' )
                  && $visible627->( $f, $tried ),
                '627 two tabs: a tab loaded before another tab saved, blurring its own text over the moved disk, is refused with the acked text standing and the refusal shown on the page, never last to land in silence' )
              or diag "$ferr $err; first stood $stood; " . $summary627->( $f, 'ordtabs627' )
              . '; texts [' . join( '; ', @{ $f->{texts} || [] } ) . ']';
        }

        # The stale tab closing instead: nobody stands to be
        # shown anything, so the disk alone is judged.
        {
            my $first_tab = $seed627->('ordtabclose627');
            my $stale_tab = $load627->('ordtabclose627');
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordtabclose627', 'first-627' ) } );
            my $stood = $holds627->( 'ordtabclose627', 'first-627', 'seed-627' );
            my ( $f, $err ) = $run627->( $stale_tab, 'ord627_tab_close',
                { instruction_a => $instruction627->( 'ordtabclose627', 'stale-627' ) } );
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            ok( $stood && $tried && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordtabclose627', 'first-627', 'stale-627' ),
                '627 two tabs: a stale tab closing over a moved disk leaves the acked text standing, its beacon or keepalive never the silent winner' )
              or diag "$err; first stood $stood; " . $summary627->( $f, 'ordtabclose627' );
        }

        # Stale after restore, named on the ticket: loaded before
        # the disk moved on, owed text frozen, restored, tried
        # again by the standing page and by its delayed beacon.
        {
            my $restored_tab = $seed627->('ordrestore627');
            my $other_tab    = $load627->('ordrestore627');
            $run627->( $other_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordrestore627', 'moved-627' ) } );
            my $stood = $holds627->( 'ordrestore627', 'moved-627', 'seed-627' );
            my ( $f, $err ) = $run627->( $restored_tab, 'ord627_stale_restore',
                { instruction_a => $instruction627->( 'ordrestore627', 'owed-627' ) } );
            my $tried = $refused_carrier627->( $f, 'owed-627' );
            my @roads = grep { $refused627->($_) } $saves627->( $f, 'owed-627' );
            my $both = ( grep { ( $_->{kind} // '' ) eq 'fetch' } @roads )
              && ( grep { ( $_->{kind} // '' ) eq 'beacon' } @roads );
            ok( $stood && $tried && $both && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordrestore627', 'moved-627', 'owed-627' )
                  && $visible627->( $f, $tried ),
                '627 restore: owed text restored from the back-forward cache after the disk moved on never takes the disk back by re-carry or by its delayed beacon, and the standing page is told' )
              or diag "$err; moved stood $stood; " . $summary627->( $f, 'ordrestore627' )
              . '; texts [' . join( '; ', @{ $f->{texts} || [] } ) . ']';
        }


        # Create-create, ruled by Ryan 19 Dec 2026: two blank
        # editors served before either saves, the same BOOKMARK
        # typed in both. The first creates whole; the second is a
        # conflict, refused loud with the created text standing,
        # never a silent overwrite of a page it never saw.
        {
            my $first_tab  = $load627->( 'ordcreate627', '/' );
            my $second_tab = $load627->( 'ordcreate627', '/' );
            my $absent = $disk627->('ordcreate627') eq '';
            my ( $first, $ferr ) = $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordcreate627', 'first-627' ) } );
            my $stood = $holds627->( 'ordcreate627', 'first-627', 'stale-627' );
            my ( $f, $err ) = $run627->( $second_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordcreate627', 'stale-627' ) } );
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            ok( $absent && $stood && $tried && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordcreate627', 'first-627', 'stale-627' )
                  && $visible627->( $f, $tried ),
                '627 create-create: two blank editors naming the same new BOOKMARK, the second save refused loud with the created page standing, never a silent overwrite' )
              or diag "$ferr $err; absent $absent first stood $stood; " . $summary627->( $f, 'ordcreate627' )
              . '; texts [' . join( '; ', @{ $f->{texts} || [] } ) . ']';
        }
        {
            my $tab = $load627->( 'ordnew627', '/' );
            my $absent = $disk627->('ordnew627') eq '';
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordnew627', 'fresh-627' ) } );
            ok( $absent && ( grep { $acked627->($_) } $saves627->( $f, 'fresh-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordnew627', 'fresh-627', 'seed-627' ),
                '627 control: one blank editor creating a new BOOKMARK saves whole with no alert, no false conflict on a true create' )
              or diag "$err; absent $absent; " . $summary627->( $f, 'ordnew627' );
        }

        # Controls, so an ordering that refuses everything reds
        # here: the same close in the order the page meant, a tab
        # served after the save it follows, and one tab saving
        # twice in sequence all land whole.
        {
            my $tab = $seed627->('ordinorder627');
            my ( $f, $err ) = $run627->( $tab, 'ord627_in_order_close', {
                instruction_a => $instruction627->( 'ordinorder627', 'older-627' ),
                instruction_b => $instruction627->( 'ordinorder627', 'newer-627' ),
            } );
            my ($first_carrier) = grep { $acked627->($_) } $saves627->( $f, 'older-627' );
            ok( $first_carrier
                  && ( grep { $acked627->($_) && ( $_->{n} // 0 ) > ( $first_carrier->{n} // 0 ) }
                      $saves627->( $f, 'newer-627' ) )
                  && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordinorder627', 'newer-627', 'older-627' ),
                '627 control: the pending autosave delivered before the close, the order the page meant, ends at the newer edit whole' )
              or diag "$err; " . $summary627->( $f, 'ordinorder627' );
        }
        {
            my $first_tab = $seed627->('ordfresh627');
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordfresh627', 'first-627' ) } );
            my $stood = $holds627->( 'ordfresh627', 'first-627', 'seed-627' );
            my $fresh_tab = $load627->('ordfresh627');
            my ( $f, $err ) = $run627->( $fresh_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordfresh627', 'fresh-627' ) } );
            ok( $stood && ( grep { $acked627->($_) } $saves627->( $f, 'fresh-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordfresh627', 'fresh-627', 'first-627' ),
                '627 control: a tab served after the save it follows saves over it whole with no alert, no false conflict on the ordinary road' )
              or diag "$err; first stood $stood; " . $summary627->( $f, 'ordfresh627' );
        }
        {
            my $tab = $seed627->('ordseq627');
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_sequential', {
                # Not the canonical bytes: trailing blank lines the
                # server normalises away, so an ordering judged
                # against the raw typed snapshot alone meets a disk
                # that never held those bytes on the second save.
                instruction_a => $instruction627->( 'ordseq627', 'older-627' ) . "\n\n\n",
                instruction_b => $instruction627->( 'ordseq627', 'newer-627' ),
            } );
            my ($one) = grep { $acked627->($_) } $saves627->( $f, 'older-627' );
            ok( $one && ( grep { $acked627->($_) && ( $_->{n} // 0 ) > ( $one->{n} // 0 ) }
                      $saves627->( $f, 'newer-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordseq627', 'newer-627', 'older-627' ),
                '627 control: one tab saving twice in sequence, the first in bytes the server normalises, is acked twice and ends at the newer edit, whatever ordering it carries advancing with it' )
              or diag "$err; " . $summary627->( $f, 'ordseq627' );
        }
        {
            my $tab = $seed627->('ordrevert627');
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_revert', {
                instruction_a => $instruction627->( 'ordrevert627', 'older-627' ),
                instruction_b => $instruction627->( 'ordrevert627', 'newer-627' ),
            } );
            my ($one) = grep { $acked627->($_) } $saves627->( $f, 'older-627' );
            my ($two) = $one ? grep { $acked627->($_) && ( $_->{n} // 0 ) > ( $one->{n} // 0 ) }
              $saves627->( $f, 'newer-627' ) : ();
            ok( $two && ( grep { $acked627->($_) && ( $_->{n} // 0 ) > ( $two->{n} // 0 ) }
                      $saves627->( $f, 'older-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordrevert627', 'older-627', 'newer-627' ),
                '627 control: text typed back byte for byte over a current base saves whole, ordering judged by what a save follows, never by whether its content was seen before' )
              or diag "$err; " . $summary627->( $f, 'ordrevert627' );
        }

        # Rename where the target already stands, ruled by Ryan
        # 19 Dec 2026: a conflict refused loud, both pages
        # standing. The guide today says an instruction whose
        # BOOKMARK differs saves that other id, which over a
        # standing target is exactly the silent overwrite this
        # ticket ends; a rename to an absent name is the race
        # cell above and the standing rename cells, untouched.
        {
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction627->( 'ordtarget627', 'target-627' ) ) );
            my $tab = $seed627->('ordroute627');
            my $stood = $holds627->( 'ordtarget627', 'target-627', 'typed-627' );
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordtarget627', 'typed-627' ) } );
            my $tried = $refused_carrier627->( $f, 'typed-627' );
            ok( $stood && $tried && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordtarget627', 'target-627', 'typed-627' )
                  && $holds627->( 'ordroute627', 'seed-627', 'typed-627' )
                  && $visible627->( $f, $tried ),
                '627 rename target: a BOOKMARK typed over a page already standing is refused loud in plain words with both pages standing whole, never the other id saved over in silence' )
              or diag "$err; target stood $stood; " . $summary627->( $f, 'ordtarget627' )
              . '; alerts [' . join( '; ', @{ $f->{alerts} || [] } ) . ']';
        }

        # Restart, ruled by Ryan 19 Dec 2026: no silent loss
        # across one. The stale tab and the save that moved the
        # disk belong to the app that served them; the stale
        # carrier is then answered by fresh objects whole over
        # the same home - paths, files, store, config, auth and
        # sessions all new, so ordering held only in any one
        # object's memory is gone exactly as a restart leaves
        # it. A refusal naming a reload passes the plain words
        # as honestly as one naming the conflict.
        my $restarted627;
        {
            my $first_tab = $seed627->('ordrestart627');
            my $stale_tab = $load627->('ordrestart627');
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordrestart627', 'first-627' ) } );
            my $stood = $holds627->( 'ordrestart627', 'first-627', 'seed-627' );
            my $paths2 = Developer::Dashboard::PathRegistry->new( home => $home );
            my $files2 = Developer::Dashboard::FileRegistry->new( paths => $paths2 );
            $restarted627 = Developer::Dashboard::Web::App->new(
                auth     => Developer::Dashboard::Auth->new( files => $files2, paths => $paths2 ),
                config   => Developer::Dashboard::Config->new( files => $files2, paths => $paths2 ),
                pages    => Developer::Dashboard::PageStore->new( paths => $paths2 ),
                sessions => Developer::Dashboard::SessionStore->new( paths => $paths2 ),
            );
            $bridge_app = $restarted627;
            my ( $f, $err ) = $run627->( $stale_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordrestart627', 'stale-627' ) } );
            $bridge_app = undef;
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            ok( $stood && $tried && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordrestart627', 'first-627', 'stale-627' )
                  && $visible627->( $f, $tried ),
                '627 restart: a tab stale before the restart, saving to fresh objects whole over the same home, is refused in plain words with the acked text standing, ordering never held in memory alone' )
              or diag "$err; first stood $stood; " . $summary627->( $f, 'ordrestart627' )
              . '; alerts [' . join( '; ', @{ $f->{alerts} || [] } ) . ']';
        }
        {
            my $tab = $load627->( 'ordrestart627', undef, $restarted627 );
            $bridge_app = $restarted627;
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordrestart627', 'after-627' ) } );
            $bridge_app = undef;
            ok( ( grep { $acked627->($_) } $saves627->( $f, 'after-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordrestart627', 'after-627', 'stale-627' ),
                '627 control: a tab served by the restarted app itself saves over the standing text whole with no alert, the restart refusal never a brick on the ordinary road' )
              or diag "$err; " . $summary627->( $f, 'ordrestart627' );
        }

        # Cross-process, ruled by Ryan 19 Dec 2026: the sequence
        # stands in a file on disk, not in memory only. Judged by
        # outcome, no file spelling pinned: the stale carrier is
        # the real page's captured Play submit, every field whole,
        # delivered to a second perl process building its own app
        # over the same home after this process acked the newer
        # save. Memory in this process can tell it nothing, so
        # only what stands on disk can refuse it. Simultaneous
        # writers and the lock between them are not staged here,
        # named in the POD.
        my $in_child627 = sub {
            my ($submit) = @_;
            my $dir = tempdir( CLEANUP => 1 );
            my $child = File::Spec->catfile( $dir, 'second627.pl' );
            open my $cfh, '>', $child or die "write $child: $!";
            print {$cfh} <<'CHILD627';
use strict;
use warnings;
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
my ( $home, $request_path ) = @ARGV;
$ENV{HOME} = $home;
delete @ENV{qw(DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS DEVELOPER_DASHBOARD_SSL_PROXIED
  DEVELOPER_DASHBOARD_BOOKMARKS DEVELOPER_DASHBOARD_RUNTIME_LAYERS)};
chdir $home or die "chdir $home: $!";
open my $rfh, '<', $request_path or die "read $request_path: $!";
local $/;
my $ask = JSON::PP->new->decode( <$rfh> );
close $rfh;
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $r = $app->handle(
    path => $ask->{path},
    ( defined $ask->{query} ? ( query => $ask->{query} ) : () ),
    method => 'POST', body => decode_base64( $ask->{body_b64} ),
    remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1', 'content-type' => $ask->{contentType} // '',
        'Content-Type' => $ask->{contentType} // '' },
);
my $body = $r->[2];
if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    $body = $out;
}
print JSON::PP->new->encode(
    { status => $r->[0] + 0, body_b64 => encode_base64( $body // '', '' ) } );
CHILD627
            close $cfh or die "close $child: $!";
            my $destination = $submit->{action} // '';
            $destination =~ s{\Ahttps?://[^/]+}{};
            my ( $path, $query ) = split /\?/, $destination, 2;
            my $request_path = File::Spec->catfile( $dir, 'request627.json' );
            open my $jfh, '>', $request_path or die "write $request_path: $!";
            print {$jfh} JSON::PP->new->encode( {
                path => $path, ( defined $query ? ( query => $query ) : () ),
                contentType => $submit->{contentType} // 'application/x-www-form-urlencoded',
                body_b64 => encode_base64( $submit->{body} // '', '' ),
            } );
            close $jfh or die "close $request_path: $!";
            my ( $out, $err, $exit ) = capture {
                system( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
                    $child, $home, $request_path );
            };
            my $answer = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
            return $answer
              ? ( $answer->{status}, decode_base64( $answer->{body_b64} // '' ), '' )
              : ( 0, '', "child exit $exit: $err" );
        };
        {
            my $play_tab  = $seed627->('ordprocess627');
            my $other_tab = $load627->('ordprocess627');
            my ( $played, $perr ) = $run627->( $play_tab, 'ord627_tab_play',
                { instruction_a => $instruction627->( 'ordprocess627', 'stale-627' ) } );
            my ($submit) = @{ $played->{submits} || [] };
            my $at_seed = $holds627->( 'ordprocess627', 'seed-627', 'stale-627' );
            $run627->( $other_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordprocess627', 'newer-627' ) } );
            my $stood = $holds627->( 'ordprocess627', 'newer-627', 'seed-627' );
            my ( $status, $body, $cerr ) = $submit ? $in_child627->($submit) : ( 0, '', 'no submit' );
            ok( $submit && $carries627->( $submit, 'stale-627' ) && $at_seed && $stood
                  && $status == 409 && $plain627->($body)
                  && $body !~ /"saved"\s*:\s*"?1\b/
                  && $holds627->( 'ordprocess627', 'newer-627', 'stale-627' ),
                '627 cross-process: a stale submit delivered whole to a second process over the same home is refused 409 in plain words with the acked text standing, the sequence on disk and never in one memory' )
              or diag "$perr $cerr; newer stood $stood child answered $status: "
              . substr( $body, 0, 160 )
              . '; disk ' . ( $disk627->('ordprocess627') =~ /stale-627/ ? 'stale' : 'newer' );
        }
        {
            my $tab = $load627->('ordprocess627');
            my ( $played, $perr ) = $run627->( $tab, 'ord627_tab_play',
                { instruction_a => $instruction627->( 'ordprocess627', 'fresh-627' ) } );
            my ($submit) = @{ $played->{submits} || [] };
            my ( $status, $body, $cerr ) = $submit ? $in_child627->($submit) : ( 0, '', 'no submit' );
            ok( $submit && $status && $status < 400
                  && $holds627->( 'ordprocess627', 'fresh-627', 'stale-627' ),
                '627 control: a tab served after the standing save, its submit delivered to the second process, saves whole there, the disk sequence read across processes and never a brick' )
              or diag "$perr $cerr; child answered $status: " . substr( $body, 0, 160 );
        }

        # The legacy road moves the disk too, so it must move
        # what the editor is judged against. Ryan scoped 627 to
        # the served editor carrier on 19 Dec 2026 and direct
        # posts stay legacy below, but a tab served before a
        # direct post is stale in fact: if a legacy save left
        # the sequence where it stood, that tab would overwrite
        # the direct edit in silence and the editor contract
        # would be a lie on the one road it claims.
        {
            my $tab = $seed627->('ordlegacymove627');
            my ($direct) = $request627->(
                path => '/app/ordlegacymove627/edit', method => 'POST',
                body => 'mode=edit&instruction='
                  . uri_escape( $instruction627->( 'ordlegacymove627', 'direct-627' ) ) );
            my $stood = $direct && $direct->[0] < 400
              && $holds627->( 'ordlegacymove627', 'direct-627', 'seed-627' );
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordlegacymove627', 'stale-627' ) } );
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            ok( $stood && $tried && !@{ $f->{errors} || [] }
                  && $holds627->( 'ordlegacymove627', 'direct-627', 'stale-627' )
                  && $visible627->( $f, $tried ),
                '627 legacy move: a tab served before a direct legacy post moved the disk is refused in plain words with the direct text standing, a legacy save advancing what the editor is judged against' )
              or diag "$err; direct stood $stood; " . $summary627->( $f, 'ordlegacymove627' );
        }

        # Scope, wedge and the roads past a refusal (Maya, second
        # tester). Ordering is per page, a create or rename can be
        # kept editing, a refusal wedges nothing once the page is
        # loaded again, and no road past a refusal - Play, retype,
        # close - quietly adopts what the refusal told it.
        my $stage_stale627 = sub {
            my ($id) = @_;
            my $first_tab = $seed627->($id);
            my $stale_tab = $load627->($id);
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( $id, 'first-627' ) } );
            return ( $stale_tab, $holds627->( $id, 'first-627', 'seed-627' ) );
        };
        {
            my $tab_x = $seed627->('ordpagex627');
            my $tab_y = $seed627->('ordpagey627');
            $run627->( $tab_y, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordpagey627', 'moved-627' ) } );
            my $stood = $holds627->( 'ordpagey627', 'moved-627', 'seed-627' );
            my ( $f, $err ) = $run627->( $tab_x, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordpagex627', 'fresh-627' ) } );
            ok( $stood && ( grep { $acked627->($_) } $saves627->( $f, 'fresh-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordpagex627', 'fresh-627', 'seed-627' ),
                '627 per page: a tab held open while another page saves still saves its own page whole with no alert, ordering never one sequence for the whole home' )
              or diag "$err; other page stood $stood; " . $summary627->( $f, 'ordpagex627' );
        }
        for my $case (
            [ 'ordkeepnew627', undef, 'ordkeepnew627',
              '627 create then keep editing: a blank editor creating a page and saving it again is acked twice with no alert, never a false conflict on its own page' ],
            [ 'ordkeeproute627', 'ordkeeproute627', 'ordkeepname627',
              '627 rename then keep editing: an editor renaming to an absent name and saving again is acked twice with no alert and the route page standing, never a false conflict on its own page' ],
          )
        {
            my ( $id, $seed_id, $target, $label ) = @$case;
            my $tab = $seed_id ? $seed627->($seed_id) : $load627->( $id, '/' );
            my $absent = $disk627->($target) eq '';
            my ( $f, $err ) = $run627->( $tab, 'ord627_tab_sequential', {
                instruction_a => $instruction627->( $target, 'older-627' ),
                instruction_b => $instruction627->( $target, 'newer-627' ),
            } );
            my ($one) = grep { $acked627->($_) } $saves627->( $f, 'older-627' );
            ok( $absent && $one
                  && ( grep { $acked627->($_) && ( $_->{n} // 0 ) > ( $one->{n} // 0 ) }
                      $saves627->( $f, 'newer-627' ) )
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( $target, 'newer-627', 'older-627' )
                  && ( !$seed_id || $holds627->( $seed_id, 'seed-627', 'newer-627' ) ), $label )
              or diag "$err; absent $absent; " . $summary627->( $f, $target );
        }
        {
            my ( $stale_tab, $stood ) = $stage_stale627->('ordreload627');
            my ( $f, $err ) = $run627->( $stale_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordreload627', 'stale-627' ) } );
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            my $shown = $next_load627->( 'ordreload627', 'first-627', 'stale-627' );
            my $fresh_tab = $load627->('ordreload627');
            my ( $g, $gerr ) = $run627->( $fresh_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( 'ordreload627', 'after-627' ) } );
            ok( $stood && $tried && $visible627->( $f, $tried ) && $shown
                  && ( grep { $acked627->($_) } $saves627->( $g, 'after-627' ) )
                  && !@{ $g->{alerts} || [] }
                  && $holds627->( 'ordreload627', 'after-627', 'stale-627' ),
                '627 reload after refusal: the next load through the app shows the standing text, and saving from it lands whole, a refusal never a wedge' )
              or diag "$err $gerr; stood $stood shown $shown; " . $summary627->( $g, 'ordreload627' );
        }
        for my $case (
            [ 'ordrefplay627', 'ord627_refused_then_play',
              '627 Play past a refusal: Play over a refused edit opens nothing as saved, the refusal shown after that carrier and the refused edit still in the editor, any submit it makes refused 409 in plain words when delivered, the acked text standing' ],
            [ 'ordrefretype627', 'ord627_refused_then_retype',
              '627 retype past a refusal: text typed again in the stale tab never lands and is never acked, the refusal answer adopting no ordering for it, the acked text standing' ],
            [ 'ordrefclose627', 'ord627_refused_then_close',
              '627 close past a refusal: closing the stale tab lands nothing, every delivered carrier of its text refused, the acked text standing' ],
          )
        {
            my ( $id, $scenario, $label ) = @$case;
            my ( $stale_tab, $stood ) = $stage_stale627->($id);
            my ( $f, $err ) = $run627->( $stale_tab, $scenario, {
                instruction_a => $instruction627->( $id, 'stale-627' ),
                instruction_b => $instruction627->( $id, 'retyped-627' ),
            } );
            my $tried = $refused_carrier627->( $f, 'stale-627' );
            my $road = 1;
            if ( $scenario eq 'ord627_refused_then_play' ) {
                # Opens nothing as saved, and the refused edit
                # stays in the editor for the user to keep; the
                # refusal shown after the stale carrier is the
                # visible check below, and any Play submit's
                # 409 plain body is what that navigation shows.
                $road = @{ $f->{navigations} || [] } == ( $f->{navsAtRefusal} // 0 )
                  && ( $f->{editorValue} // '' ) =~ /stale-627/;
                for my $submit ( @{ $f->{submits} || [] } ) {
                    next if ( $submit->{n} // 0 ) <= ( $f->{seqAtRefusal} // 0 );
                    my $answer = $deliver_submit627->($submit);
                    $road = 0 if !$answer || $answer->[0] != 409
                      || !$plain627->( $answer->[2] )
                      || ( $answer->[2] // '' ) =~ /"saved"\s*:\s*"?1\b/;
                }
            }
            elsif ( $scenario eq 'ord627_refused_then_retype' ) {
                $road = !grep { $delivered627->($_) && !$refused627->($_) }
                  $saves627->( $f, 'retyped-627' );
            }
            ok( $stood && $tried && $visible627->( $f, $tried ) && $road
                  && !@{ $f->{errors} || [] }
                  && $holds627->( $id, 'first-627', 'stale-627' )
                  && $disk627->($id) !~ /retyped-627/, $label )
              or diag "$err; stood $stood road $road; " . $summary627->( $f, $id )
              . '; navs [' . join( ',', @{ $f->{navigations} || [] } ) . ']';
        }
        {
            my $tab = $seed627->('ordecho627');
            my $typed = $instruction627->( 'ordecho627', 'echo-627' ) . "\n\n\n";
            my ( $f, $err ) = $run627->( $tab, 'ord627_normalisation_echo',
                { instruction_a => $typed } );
            my @delivered = grep { $delivered627->($_) } $saves627->( $f, 'echo-627' );
            my $clean = @delivered && !grep { !$acked627->($_) } @delivered;
            ok( $clean
                  && $disk627->('ordecho627') ne $typed
                  && !@{ $f->{errors} || [] } && !@{ $f->{alerts} || [] }
                  && $holds627->( 'ordecho627', 'echo-627', 'seed-627' ),
                '627 normalisation echo: bytes the server normalises, the page blurred again with nothing typed, meet no refusal and no alert, never dirty against its own snapshot' )
              or diag "$err; " . $summary627->( $f, 'ordecho627' );
        }

        # The refused editor itself, pressed again (hostile read
        # of f602940e, 19 Dec 2026, both faults). The cells above
        # post a refused form back with no script, and move the
        # disk by a direct post, so neither can see what the
        # editor a refusal lands the user in does when its own
        # served script runs and the user presses a button in it.
        # That is the whole of both faults: a refusal must never
        # hand the text it refused a road over the disk that
        # refused it, whatever the refusal was for and whoever
        # moved the disk. Every editor below is the real answer
        # whole, its script run over its inputs exactly as served,
        # and no field, stamp or counter is named: the answers to
        # the press and the disk after them are the outcome.
        my $conflict_words627 = sub {
            my ($body) = @_;
            $body //= '';
            # The words where the user stands: an editor's own
            # alert when it carries one, never its script, which
            # spells changed and version for its own reasons.
            return $plain627->($1) if $body =~ /role="alert">\s*([^<]*)/;
            $body =~ s/<script\b.*?<\/script>//gsi;
            $body =~ s/<style\b.*?<\/style>//gsi;
            return $plain627->($body);
        };
        # Every answer one press met: a fetch or beacon the real
        # app answered while the page stood, and a form navigation
        # the press made, delivered in its captured wire bytes.
        # At least one must stand, or a press that sent nothing
        # would green an ordering nobody asked.
        my $press_answers627 = sub {
            my ( $f, $marker ) = @_;
            my @answers = map { [ $_->{answerStatus}, $_->{answerBody} // '' ] }
              grep { $delivered627->($_) } $saves627->( $f, $marker );
            for my $submit ( grep { $carries627->( $_, $marker ) }
                @{ $f->{submits} || [] } )
            {
                my $answer = $deliver_submit627->($submit);
                push @answers, $answer ? [ $answer->[0], $answer->[2] // '' ] : [ 0, '' ];
            }
            return \@answers;
        };
        my $all_conflict627 = sub {
            my ($answers) = @_;
            return @$answers && !grep { $_->[0] != 409
                  || !$conflict_words627->( $_->[1] )
                  || $_->[1] =~ /"saved"\s*:\s*"?1\b/ } @$answers;
        };
        my $answers_line627 = sub {
            my ($answers) = @_;
            return 'answers [' . join( ' ', map { $_->[0] } @$answers ) . ']';
        };

        # Fault one: the editor's own newer save standing. The
        # older text hangs on its Save submit, the watchdog
        # unlocks the page, a newer edit in that same editor is
        # acked whole, and only then the hung submit lands and is
        # refused into the editor, conflict words and older text
        # standing. The user, told the page changed, presses Save
        # or Play in that refused editor anyway: the older text
        # is refused 409 in plain words on every carrier the
        # press makes and the newer text stands, never the
        # refusal re-serving that editor in a shape its own
        # script can win with.
        my $stage_own_refused627 = sub {
            my ($id) = @_;
            my $tab = $seed627->($id);
            my ( $f, $err ) = $run627->( $tab, 'ord627_hung_own_save', {
                instruction_a => $instruction627->( $id, 'older-627' ),
                instruction_b => $instruction627->( $id, 'newer-627' ),
            } );
            my ($hung) = grep { $carries627->( $_, 'older-627' ) }
              @{ $f->{submits} || [] };
            my $stood = $hung
              && ( grep { $acked627->($_) } $saves627->( $f, 'newer-627' ) )
              && !( $f->{lockedAfterWatchdog} // 1 )
              && $holds627->( $id, 'newer-627', 'older-627' );
            my $late = $hung ? $deliver_submit627->($hung) : undef;
            my $refused = $late && $late->[0] == 409
              && $late->[2] =~ /id="instruction-form"/
              && $conflict_words627->( $late->[2] )
              && $late->[2] =~ /older-627/
              && $holds627->( $id, 'newer-627', 'older-627' );
            return ( $stood, $refused, $late, $f, $err );
        };
        for my $case (
            [ 'ordownsave627', 'ord627_press_save',
              '627 own refused editor: a hung older Save landing after the same editor acked a newer edit is refused into the editor, and Save pressed again in that refused editor, its real served script whole, is refused 409 in plain words with the newer text standing, never the older text winning back over its own newer save' ],
            [ 'ordownplay627', 'ord627_press_play',
              '627 own refused editor: Play pressed in that same refused editor is refused 409 in plain words on every carrier it makes with the newer text standing, never the older text rendered as saved over its own newer save' ],
          )
        {
            my ( $id, $scenario, $label ) = @$case;
            my ( $stood, $refused, $late, $staged, $serr ) =
              $stage_own_refused627->($id);
            my $editor = $tab627->( $late ? $late->[2] : '',
                $instruction627->( $id, 'older-627' ) );
            my ( $f, $err ) = $run627->( $editor, $scenario, {} );
            my $answers = $press_answers627->( $f, 'older-627' );
            ok( $stood && $refused && $all_conflict627->($answers)
                  && !@{ $f->{errors} || [] }
                  && $holds627->( $id, 'newer-627', 'older-627' ), $label )
              or diag "$serr $err; newer stood $stood late refused $refused "
              . ( $late ? "late $late->[0] " : 'no late submit ' )
              . $answers_line627->($answers) . '; staged '
              . $summary627->( $staged, $id ) . '; pressed '
              . $summary627->( $f, $id );
        }
        {
            # The other-editor control beside it: the disk moved
            # by another tab, the stale Play refused into the
            # editor, Save pressed there refused the same way, so
            # the own-editor cells above judge whose save stands
            # and never a refused editor nobody can press at all.
            my $id        = 'ordothref627';
            my $first_tab = $seed627->($id);
            my $stale_tab = $load627->($id);
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( $id, 'newer-627' ) } );
            my $stood = $holds627->( $id, 'newer-627', 'seed-627' );
            my ( $played, $perr ) = $run627->( $stale_tab, 'ord627_tab_play',
                { instruction_a => $instruction627->( $id, 'stale-627' ) } );
            my ($submit) = grep { $carries627->( $_, 'stale-627' ) }
              @{ $played->{submits} || [] };
            my $late = $submit ? $deliver_submit627->($submit) : undef;
            my $refused = $late && $late->[0] == 409
              && $late->[2] =~ /id="instruction-form"/
              && $conflict_words627->( $late->[2] )
              && $holds627->( $id, 'newer-627', 'stale-627' );
            my $editor = $tab627->( $late ? $late->[2] : '',
                $instruction627->( $id, 'stale-627' ) );
            my ( $f, $err ) = $run627->( $editor, 'ord627_press_save', {} );
            my $answers = $press_answers627->( $f, 'stale-627' );
            ok( $stood && $refused && $all_conflict627->($answers)
                  && !@{ $f->{errors} || [] }
                  && $holds627->( $id, 'newer-627', 'stale-627' ),
                '627 control: a stale tab refused into the editor over another tab acked save, Save pressed again there with its real served script whole, is refused 409 in plain words with the acked text standing' )
              or diag "$perr $err; newer stood $stood late refused $refused "
              . ( $late ? "late $late->[0] " : 'no late submit ' )
              . $answers_line627->($answers) . '; '
              . $summary627->( $f, $id );
        }

        # Fault two: a refusal that is not about ordering at all.
        # A stale tab Plays a BOOKMARK no page can stand under, or
        # text with no sections, over a disk another tab already
        # moved: the 651 refusal lands the user back in the
        # editor with their text, as it must, and the user fixes
        # the one thing named and saves. The stale text under the
        # correction is still stale, so that save is refused 409
        # in conflict words with the newer text standing, never a
        # refusal for one reason quietly handing the stale tab a
        # fresh standing for every other. Which refusal is
        # answered first is no outcome here - the invalid text
        # refused, or the stale text refused before it is read -
        # only that the editor landed in cannot save over the
        # move. The unmoved twins keep the refusal honest: the
        # same correction over a disk nobody moved saves whole.
        my $stage_invalid_refused627 = sub {
            my ( $id, $bad, $moved ) = @_;
            my $first_tab = $seed627->($id);
            my $tab       = $load627->($id);
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( $id, 'newer-627' ) } )
              if $moved;
            my $stood = $moved
              ? $holds627->( $id, 'newer-627', 'seed-627' )
              : $holds627->( $id, 'seed-627', 'stale-627' );
            my ( $played, $perr ) =
              $run627->( $tab, 'ord627_tab_play', { instruction_a => $bad } );
            my ($submit) = grep { $carries627->( $_, 'stale-627' ) }
              @{ $played->{submits} || [] };
            my $late = $submit ? $deliver_submit627->($submit) : undef;
            my $refused = $late
              && ( $moved ? ( $late->[0] == 400 || $late->[0] == 409 )
                          : $late->[0] == 400 )
              && $late->[2] =~ /id="instruction-form"/
              && $late->[2] =~ /role="alert">\s*\S[^<]*</
              && $late->[2] =~ /stale-627/
              && ( $moved ? $holds627->( $id, 'newer-627', 'stale-627' )
                          : $holds627->( $id, 'seed-627', 'stale-627' ) );
            return ( $stood, $refused, $late, $played, $perr );
        };
        for my $case (
            [ 'ordbadbm627', $instruction627->( '../escaped', 'stale-627' ),
              'a BOOKMARK no page can stand under', 'the BOOKMARK fixed' ],
            [ 'ordnosec627', "stale-627 with no sections at all\n",
              'text with no sections', 'the sections typed whole' ],
          )
        {
            my ( $stem, $bad, $what, $fixed ) = @$case;
            for my $moved ( 1, 0 ) {
                my $id = $moved ? $stem : $stem . 'u';
                my ( $stood, $refused, $late, $played, $perr ) =
                  $stage_invalid_refused627->( $id, $bad, $moved );
                my $editor = $tab627->( $late ? $late->[2] : '', $bad );
                my ( $f, $err ) = $run627->( $editor, 'ord627_press_save',
                    { instruction_a => $instruction627->( $id, 'stale-627' ) } );
                my $answers = $press_answers627->( $f, 'stale-627' );
                my $outcome = $moved
                  ? ( $all_conflict627->($answers)
                      && $holds627->( $id, 'newer-627', 'stale-627' ) )
                  : ( @$answers && !( grep { $_->[0] >= 400 } @$answers )
                      && $holds627->( $id, 'stale-627', 'seed-627' ) );
                ok( $stood && $refused && $outcome
                      && !@{ $f->{errors} || [] },
                    $moved
                    ? "627 invalid refusal over a moved disk: a stale tab refused into the editor for $what, $fixed and Save pressed with its real served script whole, is refused 409 in conflict words with the newer text standing, never the refusal handing the stale tab the key"
                    : "627 control: the same refusal for $what over a disk nobody moved, $fixed and Save pressed, saves whole with the corrected text standing, the refusal correctable and never a brick" )
                  or diag "$perr $err; stood $stood refused $refused "
                  . ( $late ? "late $late->[0] " : 'no late submit ' )
                  . $answers_line627->($answers) . '; played '
                  . $summary627->( $played, $id ) . '; pressed '
                  . $summary627->( $f, $id );
            }
        }
        {
            my $id        = 'ordfreshref627';
            my $first_tab = $seed627->($id);
            $run627->( $first_tab, 'ord627_tab_save',
                { instruction_a => $instruction627->( $id, 'newer-627' ) } );
            my $stood = $holds627->( $id, 'newer-627', 'seed-627' );
            my ( $f, $err ) = $run627->( $load627->($id), 'ord627_press_save',
                { instruction_a => $instruction627->( $id, 'fresh-627' ) } );
            my $answers = $press_answers627->( $f, 'fresh-627' );
            ok( $stood && @$answers && !( grep { $_->[0] >= 400 } @$answers )
                  && !@{ $f->{errors} || [] }
                  && $holds627->( $id, 'fresh-627', 'newer-627' ),
                '627 control: an editor served fresh after the disk moved, Save pressed in it, saves whole over the standing text, the refused editors above refused for what they follow and never for pressing Save' )
              or diag "$err; newer stood $stood "
              . $answers_line627->($answers) . '; '
              . $summary627->( $f, $id );
        }
    }

    # No ordering at all, scoped by Ryan 19 Dec 2026: 627
    # binds the served editor carrier only - the script and
    # the form the server itself served, carrying whatever
    # ordering they were given - and a direct post with no
    # ordering is the legacy road, named residual in the POD,
    # never refused here. The direct post is a standing road
    # in the suites (t/03, t/08, t/101, t/105, t/1106, t/126,
    # t/16, t/20 and this file's own 612 direct autosave
    # cells) and in any script a user already posts with, so
    # these are live controls, not TODOs: all three doors
    # still save whole, and an implementation that refuses
    # them, or bricks them by demanding a field only a served
    # editor can know, reds here by name instead of in eight
    # suites at once. What legacy costs stands in the POD: a
    # direct carrier can still land last over an editor save,
    # and an editor carrier stripped of its ordering is
    # indistinguishable from one. There is no CLI page-save
    # command to stage: the only CLI save_page caller is
    # seeded-page sync, which preserves a user edit by
    # manifest hash and is no carrier.
    for my $case (
        [ 'orddirectauto627', '/app/orddirectauto627/edit', 'mode=edit&dd_autosave=1&',
          'an autosave-shaped post' ],
        [ 'orddirectedit627', '/app/orddirectedit627/edit', 'mode=edit&',
          'an ordinary edit post' ],
        [ 'orddirectroot627', '/', 'mode=edit&dd_autosave=1&',
          'a root post naming the standing page' ],
      )
    {
        my ( $id, $path, $prefix, $label ) = @$case;
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction627->( $id, 'standing-627' ) ) );
        my ( $response, $error ) = $request627->(
            path => $path, method => 'POST',
            body => $prefix . 'instruction='
              . uri_escape( $instruction627->( $id, 'direct-627' ) ) );
        ok( $response && $response->[0] < 400
              && $holds627->( $id, 'direct-627', 'standing-627' ),
            "627 legacy control: $label carrying no ordering at all still saves whole over standing text, the direct road legacy by ruling and never bricked by the editor sequence" )
          or diag $response
          ? "answered $response->[0]: " . substr( $response->[2] // '', 0, 160 )
            . '; disk ' . ( $disk627->($id) =~ /direct-627/ ? 'direct' : 'standing' )
          : "died: $error";
    }
    # The ordered road beside the refusals, no script at all:
    # the editor as served, every field its form carries, in
    # order and duplicates kept, posted back under the form
    # content type. Fresh it saves; served before the disk moved
    # it is refused, which is the twin that tells an ordered form
    # from the legacy road - a fresh save alone cannot.
    my $served_form627 = sub {
        my ($id) = @_;
        my ($edit) = $request627->( path => "/app/$id/edit" );
        my $html = $edit ? $edit->[2] : '';
        my ( $attrs, $form_html ) =
          $html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
        my ($action) = ( $attrs // '' ) =~ /\baction="([^"]*)"/;
        $action //= '';
        $action =~ s/&amp;/&/g;
        my @fields;
        while ( ( $form_html // '' ) =~ /<input([^>]*)>/g ) {
            my $input = $1;
            my ($name)  = $input =~ /\bname="([^"]*)"/;
            my ($value) = $input =~ /\bvalue="([^"]*)"/;
            next if !defined $name || $name eq '' || $name eq 'instruction';
            $value //= '';
            $value =~ s/&quot;/"/g; $value =~ s/&#39;/'/g;
            $value =~ s/&lt;/</g;   $value =~ s/&gt;/>/g; $value =~ s/&amp;/&/g;
            push @fields, [ $name, $name eq 'mode' ? 'edit' : $value ];
        }
        return ( $action, \@fields );
    };
    my $post_form627 = sub {
        my ( $action, $fields, $instruction ) = @_;
        return ( undef, 'no form served' ) if $action eq '';
        my @all = ( @$fields, [ instruction => $instruction ] );
        my ( $path, $query ) = split /\?/, $action, 2;
        return $request627->(
            path => $path, ( defined $query ? ( query => $query ) : () ),
            method => 'POST',
            headers => { host => '127.0.0.1',
                'content-type' => 'application/x-www-form-urlencoded',
                'Content-Type' => 'application/x-www-form-urlencoded' },
            body => join '&', map { uri_escape( $_->[0] ) . '=' . uri_escape( $_->[1] ) } @all,
        );
    };
    {
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction627->( 'ordform627', 'standing-627' ) ) );
        my ( $action, $fields ) = $served_form627->('ordform627');
        my ( $response, $error ) =
          $post_form627->( $action, $fields, $instruction627->( 'ordform627', 'form-627' ) );
        ok( $response && $response->[0] < 400
              && $holds627->( 'ordform627', 'form-627', 'standing-627' ),
            '627 control: the served editor form posted back whole, every field it carried, saves over the standing text with no script, the ordered road working beside the legacy road' )
          or diag $response ? "answered $response->[0] fields ["
            . join( ',', map { $_->[0] } @$fields ) . ']' : "died: $error";
    }
    {
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction627->( 'ordformstale627', 'standing-627' ) ) );
        my ( $action, $fields ) = $served_form627->('ordformstale627');
        my ($moved) = $request627->(
            path => '/app/ordformstale627/edit', method => 'POST',
            body => 'mode=edit&instruction='
              . uri_escape( $instruction627->( 'ordformstale627', 'moved-627' ) ) );
        my $stood = $moved && $moved->[0] < 400
          && $holds627->( 'ordformstale627', 'moved-627', 'standing-627' );
        my ( $response, $error ) =
          $post_form627->( $action, $fields, $instruction627->( 'ordformstale627', 'stale-627' ) );
        ok( $stood && $response && $response->[0] == 409
              && $plain627->( $response->[2] )
              && ( $response->[2] // '' ) !~ /"saved"\s*:\s*"?1\b/
              && $holds627->( 'ordformstale627', 'moved-627', 'stale-627' ),
            '627 no-script stale form: a form served before the disk moved, posted back whole with no script, is refused 409 in plain words with the moved text standing, the form ordered and never legacy in silence' )
          or diag $response ? "stood $stood answered $response->[0]: "
            . substr( $response->[2] // '', 0, 160 ) : "died: $error";
    }

    # The 651 seam, judged at composition: a form ordering
    # refusal is a refusal like every other, so it answers the
    # refused editor standing - 409, words announced, the stale
    # typed text whole and marked unsaved - never a plain page
    # over the only copy. And the editor it re-serves must not
    # quietly adopt the moved disk's ordering: posting that
    # refused form back whole is refused again, or the refusal
    # itself hands the stale tab the key to win with, which the
    # past-a-refusal cells above forbid on the script road.
    {
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction627->( 'ordrefused627', 'standing-627' ) ) );
        my ( $action, $fields ) = $served_form627->('ordrefused627');
        my ($moved) = $request627->(
            path => '/app/ordrefused627/edit', method => 'POST',
            body => 'mode=edit&instruction='
              . uri_escape( $instruction627->( 'ordrefused627', 'moved-627' ) ) );
        my $stood = $moved && $moved->[0] < 400
          && $holds627->( 'ordrefused627', 'moved-627', 'standing-627' );
        my ( $response, $error ) =
          $post_form627->( $action, $fields, $instruction627->( 'ordrefused627', 'stale-627' ) );
        ok( $stood && $response && $response->[0] == 409
              && ( $response->[1] // '' ) =~ m{text/html}
              && $response->[2] =~ /id="instruction-form"/
              && $response->[2] =~ /role="alert">\s*\S[^<]*</
              && $plain627->( $response->[2] )
              && $response->[2] =~ /stale-627/
              && $response->[2] =~ /ddLoadedInstruction = null;\s*<\/script>/
              && $response->[2] !~ /[?&]token=/
              && $holds627->( 'ordrefused627', 'moved-627', 'stale-627' ),
            '627 refused editor: a stale form save is refused 409 into the editor standing, the conflict announced in plain words, the stale text whole and marked unsaved and no token served, never a plain page over the only copy' )
          or diag $response ? "stood $stood answered $response->[0] $response->[1]: "
            . substr( $response->[2] // '', 0, 200 ) : "died: $error";
        my $html = $response ? $response->[2] : '';
        my ( $attrs, $form_html ) =
          $html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
        my ($again) = ( $attrs // '' ) =~ /\baction="([^"]*)"/;
        $again //= ''; $again =~ s/&amp;/&/g;
        my @again_fields;
        while ( ( $form_html // '' ) =~ /<input([^>]*)>/g ) {
            my $input = $1;
            my ($name)  = $input =~ /\bname="([^"]*)"/;
            my ($value) = $input =~ /\bvalue="([^"]*)"/;
            next if !defined $name || $name eq '' || $name eq 'instruction';
            $value //= '';
            $value =~ s/&quot;/"/g; $value =~ s/&#39;/'/g;
            $value =~ s/&lt;/</g;   $value =~ s/&gt;/>/g; $value =~ s/&amp;/&/g;
            push @again_fields, [ $name, $name eq 'mode' ? 'edit' : $value ];
        }
        my ( $second, $serr ) = $again eq '' ? ( undef, 'no refused form' )
          : $post_form627->( $again, \@again_fields,
                $instruction627->( 'ordrefused627', 'stale-627' ) );
        ok( $second && $second->[0] == 409
              && $holds627->( 'ordrefused627', 'moved-627', 'stale-627' ),
            '627 refused editor: posting the refused form back whole is refused 409 again with the moved text standing, the refusal never adopting the moved ordering and handing the stale tab the key to win with' )
          or diag $second ? "answered $second->[0]: "
            . substr( $second->[2] // '', 0, 160 ) : "died: $serr";
    }

    # Duplicate delivery and simultaneous writers, ruled by
    # Ryan 19 Dec 2026: a duplicate of an accepted carrier is
    # idempotent and answered ok, and under simultaneous
    # writers the last sequenced wins. Read with the conflict
    # ruling, never against it: idempotent is the same carrier
    # over the text it itself left standing, so the same bytes
    # after the disk moved on are stale and refused, never a
    # road back; and two carriers off one base at the same
    # moment cannot both be sequenced whole, so exactly one is
    # sequenced and acked with its text standing and the other
    # refused in plain words, while a carrier sequenced after
    # another wins however the two arrive. No mechanism is
    # pinned - lock, atomic compare or sequence file shape are
    # Victor's - only outcomes a check-then-write without
    # serialisation can break: both acked, a torn page, a 500,
    # or the older text standing last.
    my $form_request627 = sub {
        my ( $action, $fields, $instruction ) = @_;
        my @all = ( @$fields, [ instruction => $instruction ] );
        my ( $path, $query ) = split /\?/, $action, 2;
        return {
            path => $path, ( defined $query ? ( query => $query ) : () ),
            contentType => 'application/x-www-form-urlencoded',
            body => join '&',
            map { uri_escape( $_->[0] ) . '=' . uri_escape( $_->[1] ) } @all,
        };
    };
    my $deliver627 = sub {
        my ($ask) = @_;
        return $request627->(
            path => $ask->{path},
            ( defined $ask->{query} ? ( query => $ask->{query} ) : () ),
            method => 'POST', body => $ask->{body},
            headers => { host => '127.0.0.1',
                'content-type' => $ask->{contentType},
                'Content-Type' => $ask->{contentType} },
        );
    };
    {
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction627->( 'orddup627', 'standing-627' ) ) );
        my ( $action, $fields ) = $served_form627->('orddup627');
        my $carrier = $form_request627->( $action, $fields,
            $instruction627->( 'orddup627', 'dup-627' ) );
        my ($first)  = $deliver627->($carrier);
        my $stood    = $first && $first->[0] < 400 && $holds627->( 'orddup627', 'dup-627', 'standing-627' );
        my $before   = $disk627->('orddup627');
        my ($again)  = $deliver627->($carrier);
        my ($third)  = $deliver627->($carrier);
        ok( $stood && $again && $again->[0] < 400 && $third && $third->[0] < 400
              && $disk627->('orddup627') eq $before,
            '627 duplicate delivery: an accepted editor carrier delivered again byte for byte, and a third time, is answered ok with the disk byte for byte what it left, idempotent and never a false conflict against your own text' )
          or diag 'first ' . ( $first ? $first->[0] : 'none' ) . ' again '
          . ( $again ? $again->[0] . ': ' . substr( $again->[2] // '', 0, 160 ) : 'none' )
          . ' third ' . ( $third ? $third->[0] : 'none' );
        # The same bytes once the disk has moved on are no longer
        # a duplicate of what stands: stale, refused loud.
        my ( $a2, $f2 ) = $served_form627->('orddup627');
        my ($moved) = $deliver627->( $form_request627->( $a2, $f2,
            $instruction627->( 'orddup627', 'moved-627' ) ) );
        my $moved_stood = $moved && $moved->[0] < 400
          && $holds627->( 'orddup627', 'moved-627', 'dup-627' );
        my ($late) = $deliver627->($carrier);
        ok( $moved_stood && $late && $late->[0] == 409
              && $plain627->( $late->[2] )
              && ( $late->[2] // '' ) !~ /"saved"\s*:\s*"?1\b/
              && $holds627->( 'orddup627', 'moved-627', 'dup-627' ),
            '627 duplicate after a move: the same accepted carrier delivered again after a newer save is refused 409 in plain words with the newer text standing, idempotency never a road back over moved disk' )
          or diag "moved stood $moved_stood late " . ( $late ? $late->[0] . ': ' . substr( $late->[2] // '', 0, 160 ) : 'none' );
    }

    # Two real processes, each its own app over the same home,
    # both built whole and held at a barrier file so neither
    # pays its startup inside the race, then released together.
    # Bounded every wait; a child that never answers is killed
    # and judged, never a hang in the suite.
    my $race627 = sub {
        my (@asks) = @_;
        my $dir = tempdir( CLEANUP => 1 );
        my $child = File::Spec->catfile( $dir, 'race627.pl' );
        open my $cfh, '>', $child or die "write $child: $!";
        print {$cfh} <<'RACE627';
use strict;
use warnings;
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
my ( $home, $request_path, $ready, $go ) = @ARGV;
$ENV{HOME} = $home;
delete @ENV{qw(DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS DEVELOPER_DASHBOARD_SSL_PROXIED
  DEVELOPER_DASHBOARD_BOOKMARKS DEVELOPER_DASHBOARD_RUNTIME_LAYERS)};
chdir $home or die "chdir $home: $!";
my $ask = do { open my $fh, '<', $request_path or die $!; local $/; JSON::PP->new->decode( <$fh> ) };
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
open my $rfh, '>', $ready or die $!; print {$rfh} "ready\n"; close $rfh;
my $deadline = time + 60;
select undef, undef, undef, 0.005 while !-e $go && time < $deadline;
die "barrier never opened\n" if !-e $go;
my $r = $app->handle(
    path => $ask->{path},
    ( defined $ask->{query} ? ( query => $ask->{query} ) : () ),
    method => 'POST', body => decode_base64( $ask->{body_b64} ),
    remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1', 'content-type' => $ask->{contentType} // '',
        'Content-Type' => $ask->{contentType} // '' },
);
my $body = $r->[2];
if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    $body = $out;
}
print JSON::PP->new->encode(
    { status => $r->[0] + 0, body_b64 => encode_base64( $body // '', '' ) } );
RACE627
        close $cfh or die "close $child: $!";
        require IPC::Open3;
        require POSIX;
        my $go = File::Spec->catfile( $dir, 'go' );
        my @kids;
        for my $i ( 0 .. $#asks ) {
            my $request_path = File::Spec->catfile( $dir, "request$i.json" );
            open my $jfh, '>', $request_path or die $!;
            print {$jfh} JSON::PP->new->encode( { %{ $asks[$i] },
                body_b64 => encode_base64( $asks[$i]{body}, '' ) } );
            close $jfh;
            my $ready = File::Spec->catfile( $dir, "ready$i" );
            my $out_path = File::Spec->catfile( $dir, "out$i.txt" );
            my $err_path = File::Spec->catfile( $dir, "err$i.txt" );
            open my $ofh, '>', $out_path or die $!;
            open my $efh, '>', $err_path or die $!;
            local $ENV{PERL5LIB} = join( $^O eq 'MSWin32' ? ';' : ':', @INC );
            my $pid = IPC::Open3::open3( my $in, '>&' . fileno($ofh), '>&' . fileno($efh),
                $^X, $child, $home, $request_path, $ready, $go );
            close $in;
            push @kids, { pid => $pid, ready => $ready, out => $out_path,
                err => $err_path, ofh => $ofh, efh => $efh };
        }
        my $deadline = time + 90;
        select undef, undef, undef, 0.05
          while time < $deadline && grep { !-e $_->{ready} } @kids;
        open my $gfh, '>', $go or die $!; print {$gfh} "go\n"; close $gfh;
        my @answers;
        for my $kid (@kids) {
            my $until = time + 90;
            my $done;
            while ( time < $until ) {
                $done = waitpid( $kid->{pid}, POSIX::WNOHANG() );
                last if $done == $kid->{pid} || $done == -1;
                select undef, undef, undef, 0.05;
            }
            if ( ( $done // 0 ) != $kid->{pid} ) {
                kill 9, $kid->{pid};
                waitpid( $kid->{pid}, 0 );
            }
            close $kid->{ofh}; close $kid->{efh};
            my $slurp = sub { open my $fh, '<', $_[0] or return ''; local $/; return <$fh> // '' };
            my $answer = eval { JSON::PP->new->decode( $slurp->( $kid->{out} ) ) };
            push @answers, $answer && $answer->{status}
              ? [ $answer->{status}, decode_base64( $answer->{body_b64} // '' ) ]
              : [ 0, $slurp->( $kid->{err} ) ];
        }
        return @answers;
    };
    {
        # Same base, same moment, three pages so one lucky
        # serialisation is not the evidence.
        my @rounds;
        for my $n ( 1 .. 3 ) {
            my $id = "ordrace${n}627";
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction627->( $id, 'standing-627' ) ) );
            my ( $a1, $f1 ) = $served_form627->($id);
            my ( $a2, $f2 ) = $served_form627->($id);
            my @answers = $race627->(
                $form_request627->( $a1, $f1, $instruction627->( $id, 'one-627' ) ),
                $form_request627->( $a2, $f2, $instruction627->( $id, 'two-627' ) ),
            );
            my @acked   = grep { $answers[$_][0] && $answers[$_][0] < 400 } 0, 1;
            my @refused = grep { $answers[$_][0] == 409
                  && $plain627->( $answers[$_][1] )
                  && $answers[$_][1] !~ /"saved"\s*:\s*"?1\b/ } 0, 1;
            my $winner = @acked == 1 ? ( $acked[0] ? 'two-627' : 'one-627' ) : '';
            my $loser  = $winner eq 'one-627' ? 'two-627' : 'one-627';
            push @rounds, [ @acked == 1 && @refused == 1
                  && $holds627->( $id, $winner, $loser )
                  && $disk627->($id) !~ /standing-627/,
                "$id answered $answers[0][0]/$answers[1][0] disk "
                  . ( $disk627->($id) =~ /(one|two|standing)-627/ ? $1 : 'torn' ) ];
        }
        ok( (!grep { !$_->[0] } @rounds),
            '627 simultaneous writers: two processes off one base released together, three pages, exactly one sequenced and acked with its whole text standing and the other refused 409 in plain words every time, never both acked, never a torn page or a 500' )
          or diag join '; ', map { $_->[1] } @rounds;
    }
    {
        # Last sequenced wins however they arrive: the older
        # carrier is a duplicate of what stands when the race
        # opens, the newer was served after it, and both are
        # released at the same moment in two processes.
        my @rounds;
        for my $n ( 1 .. 3 ) {
            my $id = "ordlast${n}627";
            $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction627->( $id, 'standing-627' ) ) );
            my ( $a1, $f1 ) = $served_form627->($id);
            my $older = $form_request627->( $a1, $f1, $instruction627->( $id, 'older-627' ) );
            my ($stood_answer) = $deliver627->($older);
            my $stood = $stood_answer && $stood_answer->[0] < 400
              && $holds627->( $id, 'older-627', 'standing-627' );
            my ( $a2, $f2 ) = $served_form627->($id);
            my $newer = $form_request627->( $a2, $f2, $instruction627->( $id, 'newer-627' ) );
            # Spawn order alternates, so a scheduler that always
            # runs the first child first cannot green this by
            # arrival alone on a server with no ordering.
            my @answers = $n % 2 ? $race627->( $older, $newer ) : reverse $race627->( $newer, $older );
            push @rounds, [ $stood && $answers[1][0] && $answers[1][0] < 400
                  && $answers[0][0]
                  && ( $answers[0][0] < 400
                    || ( $answers[0][0] == 409 && $plain627->( $answers[0][1] )
                      && $answers[0][1] !~ /"saved"\s*:\s*"?1\b/ ) )
                  && $holds627->( $id, 'newer-627', 'older-627' ),
                "$id stood $stood older $answers[0][0] newer $answers[1][0] disk "
                  . ( $disk627->($id) =~ /(older|newer|standing)-627/ ? $1 : 'torn' ) ];
        }
        ok( (!grep { !$_->[0] } @rounds),
            '627 last sequenced wins: an older carrier and the carrier sequenced after it released together in two processes, three pages, the newer acked and standing whole every time however they arrive, the older ok as a duplicate or refused 409 stale in plain words but never a 500 and never standing last' )
          or diag join '; ', map { $_->[1] } @rounds;
    }

    # Q, PR706: where the ordering home cannot be made or its
    # state file cannot be opened, an ordered carrier was checked
    # and acked with no lock at all - two same-base processes can
    # both pass, the exact guarantee 627 claims, in silence. The
    # home is staged genuinely unmakeable (a regular file where
    # the directory must stand, so root and Windows stage it the
    # same, no chmod vacuity), the premise asserted by a failed
    # open under it, never assumed. An ordered save there must
    # fail loud and leave the disk standing; the writable control
    # beside it saves whole.
    {
        my $stage627 = sub {
            my ($blocked) = @_;
            my $h = tempdir( CLEANUP => 1 );
            my $p = Developer::Dashboard::PathRegistry->new( home => $h );
            my $f = Developer::Dashboard::FileRegistry->new( paths => $p );
            my $st = Developer::Dashboard::PageStore->new( paths => $p );
            my $a = Developer::Dashboard::Web::App->new(
                auth => Developer::Dashboard::Auth->new( files => $f, paths => $p ),
                config => Developer::Dashboard::Config->new( files => $f, paths => $p ),
                pages => $st,
                sessions => Developer::Dashboard::SessionStore->new( paths => $p ) );
            $st->save_page( Developer::Dashboard::PageDocument->from_instruction(
                $instruction627->( 'ordlock627', 'standing-627' ) ) );
            my ($edit) = $request627->( _app627 => $a, path => '/app/ordlock627/edit' );
            my $html = $edit ? $edit->[2] : '';
            my ( $attrs, $form_html ) =
              $html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
            my ($action) = ( $attrs // '' ) =~ /\baction="([^"]*)"/;
            $action //= ''; $action =~ s/&amp;/&/g;
            my @fields;
            while ( ( $form_html // '' ) =~ /<input([^>]*)>/g ) {
                my $input = $1;
                my ($name)  = $input =~ /\bname="([^"]*)"/;
                my ($value) = $input =~ /\bvalue="([^"]*)"/;
                next if !defined $name || $name eq '' || $name eq 'instruction';
                $value //= '';
                $value =~ s/&quot;/"/g; $value =~ s/&#39;/'/g;
                $value =~ s/&lt;/</g;   $value =~ s/&gt;/>/g; $value =~ s/&amp;/&/g;
                push @fields, [ $name, $name eq 'mode' ? 'edit' : $value ];
            }
            my $premise = 1;
            if ($blocked) {
                my $dir = File::Spec->catdir( dirname( $p->dashboards_root ), 'page-ordering' );
                open my $bf, '>', $dir or die "block ordering home: $!";
                print {$bf} "not a directory\n"; close $bf;
                $premise = -f $dir
                  && !open( my $probe, '+>>', File::Spec->catfile( $dir, 'probe.state' ) );
            }
            my @all = ( @fields,
                [ instruction => $instruction627->( 'ordlock627', 'ordered-627' ) ] );
            my ( $path, $query ) = split /\?/, $action, 2;
            my ( $response, $error ) = $action eq '' ? ( undef, 'no form' )
              : $request627->( _app627 => $a,
                    path => $path, ( defined $query ? ( query => $query ) : () ),
                    method => 'POST',
                    headers => { host => '127.0.0.1',
                        'content-type' => 'application/x-www-form-urlencoded',
                        'Content-Type' => 'application/x-www-form-urlencoded' },
                    body => join '&',
                      map { uri_escape( $_->[0] ) . '=' . uri_escape( $_->[1] ) } @all );
            my $disk = eval { $st->read_saved_entry('ordlock627') } // '';
            return ( $premise, \@fields, $response, $error // '', $disk );
        };
        my ( $premise, $fields, $response, $error, $disk ) = $stage627->(1);
        ok( $premise && @$fields > 1
              && ( $error ne '' || ( $response && $response->[0] >= 400 ) )
              && ( !$response || ( $response->[2] // '' ) !~ /"saved"\s*:\s*"?1\b/ )
              && $disk =~ /standing-627/ && $disk !~ /ordered-627/,
            '627 unwritable ordering: an ordered carrier where the ordering home cannot be made is never acked unlocked - it fails loud and the standing disk is unchanged, never a silent save with no lock' )
          or diag "premise $premise fields " . scalar(@$fields)
            . ' answered ' . ( $response ? $response->[0] : 'none' )
            . " error [$error] disk " . ( $disk =~ /(standing|ordered)-627/ ? $1 : 'other' );
        my ( $ok_premise, $ok_fields, $ok_response, $ok_error, $ok_disk ) = $stage627->(0);
        ok( $ok_premise && @$ok_fields > 1 && $ok_response && $ok_response->[0] < 400
              && $ok_disk =~ /ordered-627/ && $ok_disk !~ /standing-627/,
            '627 control: the same ordered carrier in a writable home saves whole, so the unwritable refusal is the lock and not the staging' )
          or diag 'answered ' . ( $ok_response ? $ok_response->[0] : 'none' ) . " error [$ok_error]";
    }

    # The ack contract documented, judged where the guide stands
    # today: it may not go on claiming last to land wins with no
    # conflict shown once the cells above hold, and the stale
    # refusal must be in words somewhere in the same page. No
    # field spelling is pinned. TODO by Ryan's ruling of 19 Dec
    # 2026: the guide is Tim's after the implementation lands,
    # so this cell never gates Victor, and nothing is deleted -
    # it fails as TODO until Tim's words stand.
    {
        local $TODO = 'Tim docs after implementation, Ryan ruling 19 Dec 2026: the 627 guide words are Tim to write once the ordering lands, and this cell does not gate Victor';
        my $guide = File::Spec->catfile( $Bin, '..', 'lib', 'Developer',
            'Dashboard', 'Guide', 'Pages.pod' );
        my $text = '';
        if ( open my $fh, '<', $guide ) { local $/; $text = <$fh> // ''; close $fh }
        $text =~ s/\s+/ /g;
        ok( $text ne ''
              && $text !~ /last-to-land wins with no conflict shown/
              && $text =~ /(?:stale|older|out.of.order|conflict)[^.]{0,200}(?:refus|not saved|shown|told)/i,
            '627 docs: the guide no longer claims last to land wins in silence, and the stale or out-of-order refusal stands in words beside the save contract' )
          or diag 'guide bytes ' . length($text);
    }
}

# Issue 651, the 612 follow-up from the PR 613 CodeRabbit round:
# direct Play recovery. Three faults, all on the road where Play is
# pressed straight after typing, no blur first. One: a refused
# direct save - a BOOKMARK naming an existing directory - replaces
# the editor with a plain 400, the typed text no longer editable in
# place, where the blur road already keeps the edit pinned above.
# Two: a direct Play rename saves the new bookmark whole and then
# renders the new content at the old URL, where the blur road opens
# the ack destination pinned above. Three: ddTrimSectionText scans
# trailing whitespace with an unbounded end-anchored regex, which
# is quadratic over a long interior space run (8000 spaces about
# 133ms, 16000 about 574ms on the reviewer's measure), and direct
# Play composes more times than the blur road.
#
# Outcome only, the standing shape of this file: the real served
# editor, its real script in the vm, typed and Played with no blur,
# fetches bridged to the real app live, and whatever navigation or
# form submit leaves replayed to the real app and followed through
# its redirects to where the user actually lands. Checking the save
# before leaving, answering the refusal with the editor standing,
# navigating the marked render for the id written, a redirect to
# it - every honest mechanism passes if the outcome holds. The
# marked render query is no fault: dd_render and dd_play are the
# page's own markers, their stripping out of forwarded parameters
# pinned in the 612 cells above, so the landed path is judged and
# the query is not.
{
    # The trim cost, judged by shape and never by wall clock, as the
    # ticket rules: a timing pin on a loaded proof machine is a
    # flake with a number on it. The one known quadratic shape is
    # forbidden over the whole served script, wherever a fix might
    # move it - a regex literal opening on a character class, a
    # group or \s, quantified without bound and anchored at the
    # end alone, which the engine retries at every position of a
    # long interior run that cannot match. A single pass scan from
    # the end, a bounded slice, an anchored-whole match, composing
    # once - none of those is spelled here and all pass. A pattern
    # built at run time through RegExp is outside this shape cell;
    # the behaviour cells below still judge what it answers.
    ok( defined $script
          && $script !~ m{/(?:\([^)]*\)|\[[^\]]*\]|\\s)(?:\+|\*|\{1,\})\??\$/[a-z]*},
        '651 trim: the served editor script carries no unbounded end-anchored whitespace regex, the quadratic trailing scan over a long interior space run, judged by shape and never by a load-flaky clock' )
      or diag 'the served script still spells the quadratic trailing scan';

    my $sep651 = ':' . ( '-' x 80 ) . ':';
    my $instruction651 = sub {
        my ( $id, $marker ) = @_;
        return "TITLE: Pin651\n$sep651\nBOOKMARK: $id\n$sep651\nHTML: <p>$marker</p>\n";
    };
    my $request651 = sub {
        my (%args) = @_;
        my $response = eval {
            my $r = $app->handle(
                remote_addr => '127.0.0.1',
                headers     => { host => '127.0.0.1' },
                %args,
            );
            [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
        };
        return ( $response, $@ );
    };
    my $decoded651 = sub {
        my ($value) = @_;
        return '' if !defined $value;
        $value =~ s/&lt;/</g; $value =~ s/&gt;/>/g;
        $value =~ s/&quot;/"/g; $value =~ s/&#39;/'/g; $value =~ s/&amp;/&/g;
        return $value;
    };
    # The capture helper of the 612 main-path cells, spelled again
    # in this scope as those cells spell it in theirs: the served
    # script, form action, data-play-url and inputs whole, the
    # block-loading lines left out so the typed instruction stands
    # in the one stub block exactly as capture_play stages it.
    my $capture651 = sub {
        my ( $edit_html, $scenario, $instruction ) = @_;
        my ($page_script) = grep { /ddPlayButton/ } ( $edit_html =~ /<script>(.*?)<\/script>/gs );
        $page_script //= '';
        $page_script =~ s/^ddSource\.value = .*;$//m;
        $page_script =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
        my ( $form_attrs, $form_html ) =
          $edit_html =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
        $form_attrs //= ''; $form_html //= '';
        my ($form_action) = $form_attrs =~ /\baction="([^"]*)"/;
        my ($attrs) = $edit_html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
        my ($play_url) = ( $attrs // '' ) =~ /data-play-url="([^"]*)"/;
        my @inputs;
        while ( $form_html =~ /<input([^>]*)>/g ) {
            my $one = $1;
            my %input = map { $_ => $decoded651->( ( $one =~ /\b$_="([^"]*)"/ )[0] ) } qw(id name value type);
            push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
        }
        my ( $out, $err, $exit ) = _run_driver( $driver, $page_script, {
            scenarios    => [$scenario],
            has_play_url => defined $play_url && $play_url ne '' ? 1 : 0,
            play_url     => $decoded651->($play_url),
            form_action  => $decoded651->($form_action),
            inputs       => \@inputs,
            instruction  => $instruction,
        } );
        my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
        return ( $facts ? $facts->{$scenario} : {}, "node exit $exit: $err" );
    };
    my $destination651 = sub {
        my ($played) = @_;
        if ( @{ $played->{submits} || [] } ) {
            my $record = $played->{submits}[-1];
            return {
                destination => $record->{url} // $record->{action} // '',
                method      => $record->{method} || 'POST',
                contentType => $record->{contentType} // 'application/x-www-form-urlencoded',
                body        => defined $record->{body} && $record->{body} ne '' ? $record->{body}
                : join '&',
                map { uri_escape($_) . '=' . uri_escape( $record->{fields}{$_} // '' ) }
                  sort keys %{ $record->{fields} || {} },
            };
        }
        return { destination => $played->{navigations}[-1] } if @{ $played->{navigations} || [] };
        return undef;
    };
    # Followed as a browser follows it, redirects included, so the
    # URL judged is the one standing in the address bar at the end,
    # never the first hop a mechanism happened to choose.
    my $land651 = sub {
        my ($post) = @_;
        return ( undef, '', 'Play went nowhere' ) if !$post;
        my $current = $post;
        for my $hop ( 1 .. 6 ) {
            my $destination = $current->{destination} // '';
            $destination =~ s{\Ahttps?://[^/]+}{};
            # As a browser: a fragment is never sent, a raw space in
            # the path is percent-encoded. A destination built by
            # concatenating an unencoded id loses everything after
            # its hash here, exactly as the user would lose it.
            $destination =~ s/#.*\z//s;
            $destination =~ s/ /%20/g;
            my ( $path, $query ) = split /\?/, $destination, 2;
            # The address bar keeps the percent spelling above, and
            # that is what the cells judge; the app is handed what
            # a production stack hands it, PATH_INFO percent-decoded
            # once as bytes, the query raw beside it. Handing the
            # encoded path over whole made the encoded rename red
            # on the harness, not the product: no server ever asks
            # the app for my%20page%231. Every hop alike, the first
            # captured POST included, so an encoded form action is
            # read the same way a redirect is.
            my ( $response, $error ) = $request651->(
                path => uri_unescape( utf8::is_utf8($path) ? encode( 'UTF-8', $path ) : $path ),
                ( defined $query ? ( query => $query ) : () ),
                ( $current->{method} ? ( method => $current->{method} ) : () ),
                ( defined $current->{body} ? ( body => $current->{body} ) : () ),
                headers => {
                    host           => '127.0.0.1',
                    'content-type' => $current->{contentType} // '',
                    'Content-Type' => $current->{contentType} // '',
                },
            );
            return ( undef, $destination, $error ) if !$response;
            my $location = $response->[3]{Location};
            return ( $response, $destination, '' )
              if $response->[0] !~ /\A30[12378]\z/ || !$location;
            $current = { destination => $location };
        }
        return ( undef, $current->{destination}, 'redirects never settled' );
    };
    my $path651 = sub { my ($url) = @_; $url //= ''; $url =~ s{\Ahttps?://[^/]+}{}; $url =~ s/\?.*\z//s; return $url };
    my $rendered651 = sub {
        my ( $response, $marker ) = @_;
        return $response && $response->[0] == 200
          && ( $response->[1] // '' ) =~ m{text/html}
          && $response->[2] =~ /\Q$marker\E/
          && $response->[2] !~ /id="instruction-form"/;
    };
    my @errors651;

    SKIP: {
        skip 'node is not available on this machine', 21 if !command_in_path('node');

        # One: the refused direct save. dir651 stands as a directory
        # holding a real child page, so the BOOKMARK typed over it
        # cannot be stored by any honest fix; only what the user is
        # left holding is in question.
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction651->( 'dir651/child651', 'child-old-651' ) ) );
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction651->( 'refuse651', 'refuse-old-651' ) ) );
        ok( -d File::Spec->catdir( $home, '.developer-dashboard', 'dashboards', 'dir651' )
              && ( eval { $store->read_saved_entry('dir651/child651') } // '' ) =~ /child-old-651/,
            '651 setup: dir651 stands as an existing directory holding its child page, so a BOOKMARK naming it is a save the server must refuse' );
        my ( $refuse_edit, $refuse_err ) = $request651->( path => '/app/refuse651/edit' );
        is( $refuse_edit && $refuse_edit->[0], 200, '651 setup: the page to refuse serves its editor whole' )
          or diag $refuse_err;
        my ( $refused, $refused_err ) = $capture651->(
            $refuse_edit ? $refuse_edit->[2] : '', 'capture_play_651',
            $instruction651->( 'dir651', 'refused-typed-651' ) );
        push @errors651, @{ $refused->{errors} || [] };
        my $refuse_destination = $destination651->($refused);
        my ( $refuse_response, $refuse_url, $refuse_land_err ) =
          $refuse_destination ? $land651->($refuse_destination) : ( undef, '', '' );
        # Editable either way a fix can honestly leave it: the page
        # never left, its editor unlocked with the typed text whole,
        # or the answer landed on an editor carrying that text.
        my $editable = $refuse_destination
          ? ( $refuse_response && $refuse_response->[2] =~ /id="instruction-form"/
              && $refuse_response->[2] =~ /refused-typed-651/
              && $refuse_response->[2] =~ /dir651/ )
          : ( ( $refused->{finalEditorValue} // '' ) =~ /refused-typed-651/
              && ( $refused->{finalEditorValue} // '' ) =~ /BOOKMARK: dir651/
              && !$refused->{finalEditorLocked} );
        ok( $editable,
            '651 refusal: direct Play on a BOOKMARK naming an existing directory leaves the typed text editable in place, the editor never replaced by a plain 400 and no edit stranded' )
          or diag "$refused_err; landed "
          . ( $refuse_destination
              ? "$refuse_url answered " . ( $refuse_response ? "$refuse_response->[0] $refuse_response->[1]: " . substr( $refuse_response->[2], 0, 160 ) : "died: $refuse_land_err" )
              : 'nowhere, editor locked=' . ( $refused->{finalEditorLocked} // '?' ) . ' holding ' . substr( $refused->{finalEditorValue} // '', 0, 160 ) );
        # Words where the user stands, never the page's own script:
        # every editor script carries "Save failed: your session
        # has expired", so judging the whole body greens an editor
        # landed with no refusal shown at all. Script and style
        # blocks go, and so do this cell's own markers - the typed
        # text spells refused itself and must not answer for the
        # product.
        my $words = $refuse_destination
          ? ( $refuse_response ? $refuse_response->[2] : '' )
          : join ' ', @{ $refused->{alerts} || [] }, @{ $refused->{texts} || [] };
        $words =~ s{<script\b.*?</script>}{}gsi;
        $words =~ s{<style\b.*?</style>}{}gsi;
        $words =~ s/refused-typed-651|refuse-old-651|refuse651//g;
        ok( $words =~ /invalid|refus|not saved|could not|directory|failed/i,
            '651 refusal: the refusal is shown in words where the user stands, never swallowed into silence or a render of nothing stored' )
          or diag 'words standing: ' . substr( $words, 0, 300 );
        ok( ( eval { $store->read_saved_entry('refuse651') } // '' ) =~ /refuse-old-651/
              && ( eval { $store->read_saved_entry('dir651/child651') } // '' ) =~ /child-old-651/
              && ( eval { $store->read_saved_entry('dir651') } // '' ) !~ /refused-typed-651/,
            '651 refusal: the disk stands untouched whole, the old page, the child page and no page over the directory' );

        # The ordinary control beside it: the same direct road, a
        # save nothing refuses, so a recovery that holds every Play
        # back is red here however kindly it refuses.
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction651->( 'plain651', 'plain-old-651' ) ) );
        my ( $plain_edit, $plain_err ) = $request651->( path => '/app/plain651/edit' );
        is( $plain_edit && $plain_edit->[0], 200, '651 setup: the ordinary page serves its editor whole' )
          or diag $plain_err;
        my ( $plain, $plain_node_err ) = $capture651->(
            $plain_edit ? $plain_edit->[2] : '', 'capture_play_651',
            $instruction651->( 'plain651', 'plain-new-651' ) );
        push @errors651, @{ $plain->{errors} || [] };
        my ( $plain_response, $plain_url, $plain_land_err ) = $land651->( $destination651->($plain) );
        ok( $rendered651->( $plain_response, 'plain-new-651' ) && $path651->($plain_url) eq '/app/plain651',
            '651 control: an ordinary direct Play still renders the typed page at its own URL' )
          or diag "$plain_node_err; landed $plain_url answered "
          . ( $plain_response ? $plain_response->[0] : "died: $plain_land_err" );
        like( eval { $store->read_saved_entry('plain651') } // '', qr/plain-new-651/,
            '651 control: the ordinary direct Play stands saved with the typed content' );

        # Two: the direct rename. The old bookmark is judged by
        # nobody here - whether a rename keeps or clears it is the
        # standing rename contract above, not this ticket - only
        # where the user lands and what stands at the new id.
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction651->( 'old651', 'old-page-651' ) ) );
        my ( $old_edit, $old_err ) = $request651->( path => '/app/old651/edit' );
        is( $old_edit && $old_edit->[0], 200, '651 setup: the page to rename serves its editor whole' )
          or diag $old_err;
        my ( $renamed651, $renamed_err ) = $capture651->(
            $old_edit ? $old_edit->[2] : '', 'capture_play_651',
            $instruction651->( 'team/new', 'renamed-new-651' ) );
        push @errors651, @{ $renamed651->{errors} || [] };
        my ( $rename_response, $rename_url, $rename_land_err ) = $land651->( $destination651->($renamed651) );
        ok( $path651->($rename_url) eq '/app/team/new'
              && $rendered651->( $rename_response, 'renamed-new-651' )
              && $rename_response->[2] !~ /old-page-651/,
            '651 rename: a direct Play rename lands /app/team/new rendering the new content, never the new page standing at the old URL' )
          or diag "$renamed_err; landed $rename_url answered "
          . ( $rename_response ? "$rename_response->[0] $rename_response->[1]" : "died: $rename_land_err" );
        like( eval { $store->read_saved_entry('team/new') } // '', qr/renamed-new-651/,
            '651 rename: the new bookmark stands on disk whole with the typed content' );

        # The same rename to an id a URL cannot spell raw: a space
        # and a hash. The ack play_url is already percent-encoded
        # segment by segment, so an honest fix lands whole; a fix
        # concatenating '/app/' and the typed id loses the fragment
        # and everything after it, which the browser-shaped landing
        # above makes visible instead of forgiving.
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            $instruction651->( 'oldenc651', 'old-enc-651' ) ) );
        my ( $oldenc_edit, $oldenc_err ) = $request651->( path => '/app/oldenc651/edit' );
        is( $oldenc_edit && $oldenc_edit->[0], 200, '651 setup: the page to rename to an encoded id serves its editor whole' )
          or diag $oldenc_err;
        my ( $enc651, $enc_err ) = $capture651->(
            $oldenc_edit ? $oldenc_edit->[2] : '', 'capture_play_651',
            $instruction651->( 'team/my page#1', 'renamed-enc-651' ) );
        push @errors651, @{ $enc651->{errors} || [] };
        my ( $enc_response, $enc_url, $enc_land_err ) = $land651->( $destination651->($enc651) );
        ok( $path651->($enc_url) eq '/app/team/my%20page%231'
              && $rendered651->( $enc_response, 'renamed-enc-651' )
              && $enc_response->[2] !~ /old-enc-651/,
            '651 rename: a direct Play rename to a space and hash id lands its percent-encoded URL rendering the new content, never a fragment-truncated or concatenated address' )
          or diag "$enc_err; landed $enc_url answered "
          . ( $enc_response ? "$enc_response->[0] $enc_response->[1]" : "died: $enc_land_err" );
        like( eval { $store->read_saved_entry('team/my page#1') } // '', qr/renamed-enc-651/,
            '651 rename: the encoded bookmark stands on disk whole with the typed content' );

        # The skill control the ticket names: an unpersisted skill
        # edit renders in memory today, and a fix that checks the
        # save before leaving meets the skill 409 on this road - it
        # must still render the typed page, never refuse Play with
        # the save or open the stale file.
        my $skill_dir651 = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skill651', 'dashboards' );
        make_path($skill_dir651);
        my $skill_file651 = File::Spec->catfile( $skill_dir651, 'page651' );
        open my $sfh651, '>', $skill_file651 or die "write $skill_file651: $!";
        print {$sfh651} $instruction651->( 'skill651/page651', 'skill-old-651' );
        close $sfh651;
        my ( $skill_edit, $skill_err ) = $request651->( path => '/app/skill651/page651/edit' );
        is( $skill_edit && $skill_edit->[0], 200, '651 setup: the skill page serves its editor whole' )
          or diag $skill_err;
        my ( $skill651, $skill_node_err ) = $capture651->(
            $skill_edit ? $skill_edit->[2] : '', 'capture_play_651',
            $instruction651->( 'skill651/page651', 'skill-new-651' ) );
        push @errors651, @{ $skill651->{errors} || [] };
        my ( $skill_response, $skill_url, $skill_land_err ) = $land651->( $destination651->($skill651) );
        ok( $rendered651->( $skill_response, 'skill-new-651' ),
            '651 skill: a direct Play on a typed skill page still renders the typed page in memory, the unpersisted edit never refused with its save and never the stale file' )
          or diag "$skill_node_err; landed $skill_url answered "
          . ( $skill_response ? "$skill_response->[0] $skill_response->[1]: " . substr( $skill_response->[2], 0, 160 ) : "died: $skill_land_err" );
        my $skill_disk = do { open my $dfh, '<', $skill_file651 or die "read $skill_file651: $!"; local $/; <$dfh> // '' };
        ok( $skill_disk =~ /skill-old-651/ && $skill_disk !~ /skill-new-651/,
            '651 skill: the skill file stands old whole under the in-memory render, nothing persisted behind it' );

        # Three, the behaviour beside the shape: the real served
        # trim on the quadratic input itself and on the edges the
        # standing cells fight over. FEFF is the documented edge -
        # JavaScript whitespace eats it, the server keeps it whole -
        # so a trimEnd fix is red here however linear it runs.
        my ( $trim651, $trim_err ) = $capture651->( $html, 'trim_651', '' );
        push @errors651, @{ $trim651->{errors} || [] };
        ok( $trim651->{trimFound} && $trim651->{trimInterior},
            '651 trim: a 16000-space interior run stands preserved exact with the edges trimmed, the long run answered whole and not one space eaten inside' )
          or diag $trim_err;
        ok( $trim651->{trimFeff},
            '651 trim: a FEFF edge stands kept whole with the plain spaces outside it trimmed, the server whitespace and never JavaScript whitespace' );
        ok( $trim651->{trimEdges} && $trim651->{trimAllSpace} && $trim651->{trimEmpty},
            '651 trim: tab, carriage return and newline edges trim, an interior tab stands, and all-whitespace, empty and single character answer exact' );

        is( scalar @errors651, 0, '651: no direct Play capture throws in the page script' )
          or diag join '; ', @errors651;
    }

    # Recovery everywhere, the hostile read's server half: the
    # editor cells above drive one refused road through the page
    # script, and the same refusal stands at routes no script
    # cell visits. Small direct posts to the real app, no node, so
    # these stand on every machine. Own pages throughout, nothing
    # borrowed from the skipped block above.
    my $post651 = sub {
        my ( $path, $instruction, %extra ) = @_;
        return $request651->(
            path   => $path,
            method => 'POST',
            body   => join( '&',
                ( map { "$_=" . uri_escape( $extra{$_} ) } sort keys %extra ),
                'instruction=' . uri_escape($instruction) ),
            headers => { host => '127.0.0.1', 'content-type' => 'application/x-www-form-urlencoded' },
        );
    };
    my $editor651 = sub {
        my ( $response, $typed ) = @_;
        return $response && $response->[0] == 400
          && ( $response->[1] // '' ) =~ m{text/html}
          && $response->[2] =~ /id="instruction-form"/
          && $response->[2] =~ /role="alert"/
          && $response->[2] =~ /\Q$typed\E/;
    };
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        $instruction651->( 'recdir651/child651', 'rec-child-651' ) ) );
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        $instruction651->( 'rec651', 'rec-old-651' ) ) );

    my ($sectionless651) = $post651->( '/app/rec651/edit', "just typed words 651, no sections at all\n", mode => 'render' );
    my ($sectionless_root651) = $post651->( '/', "root typed words 651, no sections either\n", mode => 'render' );
    ok( $editor651->( $sectionless651, 'just typed words 651' )
          && $editor651->( $sectionless_root651, 'root typed words 651' ),
        '651 recovery: a sectionless form save answers the editor standing at the page and at the root alike, 400 with the refusal announced and the typed text whole, never a plain line over the only copy' )
      or diag 'answered ' . join '; ', map { $_ ? "$_->[0] $_->[1]" : 'nothing' } $sectionless651, $sectionless_root651;

    my ($root_refused651) = $post651->( '/', $instruction651->( 'recdir651', 'root-refused-651' ), mode => 'render' );
    ok( $editor651->( $root_refused651, 'root-refused-651' )
          && ( eval { $store->read_saved_entry('recdir651/child651') } // '' ) =~ /rec-child-651/,
        '651 recovery: a root save naming an existing directory is refused into the editor whole, the child page untouched under it' )
      or diag 'answered ' . ( $root_refused651 ? "$root_refused651->[0] $root_refused651->[1]" : 'nothing' );

    # The autosave beside it stays a machine answer: the script
    # reads a plain refusal and keeps the edit itself, and an
    # editor page fed to that reader would be a second fault.
    my @autosave651 = (
        ( $post651->( '/app/rec651/edit', $instruction651->( 'recdir651', 'auto-651' ), dd_autosave => 1 ) )[0],
        ( $post651->( '/app/rec651/edit', "no sections here 651\n", dd_autosave => 1 ) )[0],
        ( $post651->( '/', $instruction651->( 'recdir651', 'auto-root-651' ), dd_autosave => 1 ) )[0],
    );
    ok( 3 == ( grep { $_ && $_->[0] == 400 && ( $_->[1] // '' ) =~ m{text/plain} && $_->[2] !~ /id="instruction-form"/ } @autosave651 ),
        '651 recovery: autosave refusals stay plain 400 at every route, invalid id and sectionless alike, the editor answer for form saves alone' )
      or diag 'answered ' . join '; ', map { $_ ? "$_->[0] $_->[1]" : 'nothing' } @autosave651;

    # Nothing refused is prepared: a page the server would not
    # store runs no CODE on its way back. The control beside it
    # runs the same spelling on a save nothing refuses, so the
    # silence is the refusal and never a CODE block nobody reads.
    my $side651 = sub {
        my ($name) = @_;
        my $file = File::Spec->catfile( $home, $name );
        my $spelled = $file;
        $spelled =~ s{\\}{/}g;
        $spelled =~ s/'/\\'/g;
        return ( $file, "$sep651\nCODE1: open my \$fh, '>', '$spelled'; print \$fh 'ran'; close \$fh;\n" );
    };
    my ( $refused_side651, $refused_code651 ) = $side651->('ran-refused-651');
    my ($code_refused651) = $post651->( '/app/rec651/edit',
        $instruction651->( 'recdir651', 'code-refused-651' ) . $refused_code651, mode => 'render' );
    ok( $editor651->( $code_refused651, 'code-refused-651' ) && !-e $refused_side651,
        '651 recovery: a refused save carrying CODE comes back in the editor with none of it run, no side effect from a page never stored' );
    my ( $kept_side651, $kept_code651 ) = $side651->('ran-kept-651');
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        $instruction651->( 'code651', 'code-old-651' ) ) );
    my ($code_kept651) = $post651->( '/app/code651/edit',
        $instruction651->( 'code651', 'code-new-651' ) . $kept_code651, mode => 'render' );
    ok( $code_kept651 && $code_kept651->[0] == 200 && -e $kept_side651,
        '651 control: the same CODE on a save nothing refuses runs on the render, so the refused silence above is load-bearing' );

    # The typed text comes back as text: a closing textarea and a
    # script typed into a refused page stand escaped in the
    # editor, never live markup the refusal itself served.
    my ($xss651) = $post651->( '/app/rec651/edit',
        "TITLE: Pin651\n$sep651\nBOOKMARK: recdir651\n$sep651\nHTML: </textarea><script>alert(651651)</script>\n",
        mode => 'render' );
    ok( $editor651->( $xss651, 'alert(651651)' )
          && $xss651->[2] !~ m{</textarea><script>alert\(651651\)}
          && $xss651->[2] =~ /&lt;script&gt;alert\(651651\)/,
        '651 recovery: markup typed into a refused page stands escaped in the editor that comes back, the typed text readable and never executed' );

    # The blank editor's direct Play, the rename fault at the
    # root: a BOOKMARK typed into a page that had no id at all
    # saves whole and must land where it was written, encoded
    # segment by segment, never rendering the new page at the
    # root address it was typed into. Red on the hostile head,
    # which answers 200 at the root - the same fault class as the
    # rename above, one route earlier.
    my ( $root_play651, $root_url651, $root_land_err651 ) = $land651->( {
        destination => '/',
        method      => 'POST',
        contentType => 'application/x-www-form-urlencoded',
        body        => 'mode=render&instruction='
          . uri_escape( $instruction651->( 'root651/my page#1', 'root-new-651' ) ),
    } );
    ok( $path651->($root_url651) eq '/app/root651/my%20page%231'
          && $rendered651->( $root_play651, 'root-new-651' ),
        '651 rename: a blank editor direct Play naming a space and hash bookmark lands its percent-encoded URL rendering the typed page, never the new page standing at the root' )
      or diag "landed $root_url651 answered "
      . ( $root_play651 ? "$root_play651->[0] $root_play651->[1]" : "died: $root_land_err651" );
    like( eval { $store->read_saved_entry('root651/my page#1') } // '', qr/root-new-651/,
        '651 rename: the blank editor bookmark stands on disk whole with the typed content, only the landing in question' );

    # The refusals the recovery above left plain, found on the
    # hostile read of the landing fix. One: the default config,
    # transient token URLs off, a page typed into the blank editor
    # with no BOOKMARK yet - the first thing a new user types -
    # answered Play and Save alike with a plain 403, no form, no
    # alert, not one typed word in the answer, the only copy gone
    # with the editor it replaced. Two: an explicit Save on a
    # typed skill page answered a plain 409 the same way, where
    # its Play already renders in memory in the cells above. A
    # refusal is a refusal at every route: the editor standing,
    # the words announced, the typed text whole and marked
    # unsaved, so a second Play never believes what loaded and
    # bare-GETs over it. The status is the refusal's own or the
    # 400 the standing recovery answers, never a 200 over nothing
    # stored; the autosave beside each stays the plain machine
    # answer the script reads. Outcome only, small server posts,
    # no node, own fixtures throughout.
    my $refused_editor651 = sub {
        my ( $response, $typed, @statuses ) = @_;
        return $response
          && ( grep { $response->[0] == $_ } @statuses )
          && ( $response->[1] // '' ) =~ m{text/html}
          && $response->[2] =~ /id="instruction-form"/
          && $response->[2] =~ /role="alert">\s*\S[^<]*</
          && $response->[2] =~ /\Q$typed\E/
          && $response->[2] =~ /ddLoadedInstruction = null;\s*<\/script>/;
    };
    my $dashboards651 = sub {
        my $root = File::Spec->catdir( $home, '.developer-dashboard', 'dashboards' );
        my @found;
        my $walk;
        $walk = sub {
            my ($dir) = @_;
            opendir my $dh, $dir or return;
            for my $name ( sort grep { $_ ne '.' && $_ ne '..' } readdir $dh ) {
                my $path = File::Spec->catfile( $dir, $name );
                if    ( -d $path ) { $walk->($path) }
                else {
                    open my $fh, '<', $path or next;
                    local $/;
                    push @found, substr( $path, length $root ) . "\0" . ( <$fh> // '' );
                    close $fh;
                }
            }
            closedir $dh;
        };
        $walk->($root) if -d $root;
        return join "\0\0", @found;
    };
    {
        # The default config said out loud, never inherited from
        # whatever an earlier cell or the machine left standing.
        delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
        my $unnamed651 = sub {
            my ($marker) = @_;
            return "TITLE: Pin651 unnamed\n$sep651\nHTML: <p>$marker</p>\n";
        };
        my $disk_before651 = $dashboards651->();
        my ($transient_play651) = $post651->( '/', $unnamed651->('transient-play-651'), mode => 'render' );
        ok( $refused_editor651->( $transient_play651, 'transient-play-651', 403, 400 ),
            '651 transient: direct Play on an unnamed page in the default config is refused into the editor standing, the refusal announced in words, the typed text whole and marked unsaved, never a plain 403 over the only copy' )
          or diag 'answered ' . ( $transient_play651 ? "$transient_play651->[0] $transient_play651->[1]" : 'nothing' );
        my ($transient_save651) = $post651->( '/', $unnamed651->('transient-save-651'), mode => 'edit' );
        ok( $refused_editor651->( $transient_save651, 'transient-save-651', 403, 400 ),
            '651 transient: an explicit Save on an unnamed page in the default config meets the same editor standing, words, typed text and unsaved mark, never the plain line Play earned' )
          or diag 'answered ' . ( $transient_save651 ? "$transient_save651->[0] $transient_save651->[1]" : 'nothing' );
        my ($transient_auto651) = $post651->( '/', $unnamed651->('transient-auto-651'), dd_autosave => 1 );
        my $transient_ack651 = $transient_auto651
          ? eval { JSON::PP->new->decode( $transient_auto651->[2] ) } : undef;
        ok( $transient_auto651 && $transient_auto651->[0] == 403
              && ( $transient_auto651->[1] // '' ) =~ m{application/json}
              && ref($transient_ack651) eq 'HASH'
              && !$transient_ack651->{saved}
              && ( $transient_ack651->{error} // '' ) eq 'no BOOKMARK to save'
              && $transient_auto651->[2] !~ /id="instruction-form"/,
            '651 transient: the unnamed autosave beside them stays a 403 machine answer, 672 structured JSON error exactly no BOOKMARK to save, the editor for form saves alone' )
          or diag 'answered ' . ( $transient_auto651 ? "$transient_auto651->[0] $transient_auto651->[1]" : 'nothing' );
        is( $dashboards651->(), $disk_before651,
            '651 transient: nothing reached the dashboards folder under any of the three refusals, no page invented for a page with no name' );

        # The control: tokens allowed, the same unnamed page is
        # no refusal at all, so the cells above judge the default
        # deny and never a page nobody could render.
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my ($transient_ok651) = $post651->( '/', $unnamed651->('transient-ok-651'), mode => 'render' );
        ok( $rendered651->( $transient_ok651, 'transient-ok-651' ),
            '651 control: with transient token URLs allowed the same unnamed direct Play renders the typed page whole' )
          or diag 'answered ' . ( $transient_ok651 ? "$transient_ok651->[0] $transient_ok651->[1]" : 'nothing' );
    }

    # The skill Save, staged as the standing cells stage a skill:
    # an installed skill shipping its own dashboards folder. Own
    # fixture, since the script cells' skill stands inside the
    # node skip and these posts run on every machine.
    my $skill_dir_rec651 = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skillrec651', 'dashboards' );
    make_path($skill_dir_rec651);
    my $skill_file_rec651 = File::Spec->catfile( $skill_dir_rec651, 'page651' );
    open my $sfh_rec651, '>', $skill_file_rec651 or die "write $skill_file_rec651: $!";
    print {$sfh_rec651} $instruction651->( 'skillrec651/page651', 'skill-rec-old-651' );
    close $sfh_rec651;
    my ( $skill_rec_edit651, $skill_rec_err651 ) = $request651->( path => '/app/skillrec651/page651/edit' );
    is( $skill_rec_edit651 && $skill_rec_edit651->[0], 200,
        '651 setup: the skill page to Save serves its editor whole' )
      or diag $skill_rec_err651;
    my ($skill_save651) = $post651->( '/app/skillrec651/page651/edit',
        $instruction651->( 'skillrec651/page651', 'skill-rec-typed-651' ), mode => 'edit' );
    ok( $refused_editor651->( $skill_save651, 'skill-rec-typed-651', 409, 400 ),
        '651 skill: an explicit Save on a typed skill page is refused into the editor standing, read only announced in words, the typed text whole and marked unsaved, never a plain 409 over the only copy' )
      or diag 'answered ' . ( $skill_save651 ? "$skill_save651->[0] $skill_save651->[1]" : 'nothing' );
    my $skill_rec_disk651 = do {
        open my $dfh, '<', $skill_file_rec651 or die "read $skill_file_rec651: $!";
        local $/; <$dfh> // '';
    };
    ok( $skill_rec_disk651 =~ /skill-rec-old-651/ && $skill_rec_disk651 !~ /skill-rec-typed-651/,
        '651 skill: the skill file stands old whole under the refused Save, nothing persisted behind the editor' );
    my ($skill_auto651) = $post651->( '/app/skillrec651/page651/edit',
        $instruction651->( 'skillrec651/page651', 'skill-rec-auto-651' ), dd_autosave => 1 );
    ok( $skill_auto651 && $skill_auto651->[0] == 409
          && ( $skill_auto651->[1] // '' ) =~ m{text/plain}
          && $skill_auto651->[2] !~ /id="instruction-form"/,
        '651 skill: the skill autosave beside it stays a plain 409 machine answer, so the script still shows the failure itself' )
      or diag 'answered ' . ( $skill_auto651 ? "$skill_auto651->[0] $skill_auto651->[1]" : 'nothing' );

    # The redirect status exact, unpinned until now: the landing
    # helper follows 301, 302, 303, 307 and 308 alike and always
    # as a GET, so a 307 or 308 would stand green here while a
    # real browser re-posted the whole instruction at the new
    # address, CODE and all, and a 301 or 308 could be cached
    # past the next rename. 303 is the one status that says the
    # landing is a GET whatever posted, judged at the first hop
    # of the rename and the root alike.
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        $instruction651->( 'redir651', 'redir-old-651' ) ) );
    my ($redir_rename651) = $post651->( '/app/redir651/edit',
        $instruction651->( 'redirnew651', 'redir-new-651' ), mode => 'render' );
    ok( $redir_rename651 && $redir_rename651->[0] == 303
          && $path651->( $redir_rename651->[3]{Location} // '' ) eq '/app/redirnew651',
        '651 rename: the direct Play rename redirects 303 exact to the new address, the landing a GET whatever posted, never a 307 or 308 re-posting the instruction there' )
      or diag 'answered ' . ( $redir_rename651
          ? "$redir_rename651->[0] " . ( $redir_rename651->[3]{Location} // 'no Location' ) : 'nothing' );
    my ($redir_root651) = $post651->( '/',
        $instruction651->( 'rootredir651', 'root-redir-651' ), mode => 'render' );
    ok( $redir_root651 && $redir_root651->[0] == 303
          && $path651->( $redir_root651->[3]{Location} // '' ) eq '/app/rootredir651',
        '651 rename: the blank editor direct Play redirects 303 exact to where the page was written, the same GET landing at the root as at the rename' )
      or diag 'answered ' . ( $redir_root651
          ? "$redir_root651->[0] " . ( $redir_root651->[3]{Location} // 'no Location' ) : 'nothing' );

    # Hugo's scan of PR 679 at 85f438b0f83d, Medium and gating:
    # a refused root editor has no route id, so it stands
    # transient, and its Play button was served a transient token
    # URL spelling the whole typed text reversibly encoded, CODE
    # and STASH included. The second Play then posts the body to
    # that URL, and the typed page leaves the body for browser
    # history, server and proxy logs and any later Referer, in
    # the default tokens-off config above all, where the route
    # itself refuses such a token; a large page mints a URL a
    # server may refuse outright. Outcome only: no token anywhere
    # in a refused editor, no URL in it carrying the typed text,
    # a Play button standing with a bare destination, and that
    # destination actually recovering the fixed edit. An empty
    # destination is no fix, since the topbar drops the button
    # with it. A normal transient page with tokens allowed keeps
    # its share token, so a fix that kills tokens whole is red.
    {
        my $bare_play651 = sub {
            my ( $response, $typed ) = @_;
            return undef if !$response;
            my $html = $response->[2] // '';
            my ($play) = $html =~ /data-play-url="([^"]*)"/;
            $play = $decoded651->($play);
            my @urls = $html =~ /(?:href|action|data-play-url)="([^"]*)"/g;
            return $html !~ /token=/
              && $play =~ m{\A/(?:\?mode=render)?\z}
              && !( grep { /\Q$typed\E/ || length($_) > 200 } @urls )
              ? $play : undef;
        };
        my $secret651 = 'stash-secret-651-'
          . join '', map { sprintf '%08x', ( $_ * 2654435761 ) % 4294967296 } 1 .. 500;
        {
            delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
            my @refusals651 = (
                [ 'sectionless 400', "typed $secret651, no sections at all\n", 400 ],
                [ 'unnamed 403', "TITLE: Pin651 hugo\n$sep651\nHTML: <p>$secret651</p>\n", 403 ],
                [ 'invalid BOOKMARK 400', $instruction651->( 'recdir651', $secret651 ), 400 ],
            );
            for my $case (@refusals651) {
                my ($refused) = $post651->( '/', $case->[1], mode => 'render' );
                my $play = $bare_play651->( $refused, $secret651 );
                ok( $refused_editor651->( $refused, $secret651, $case->[2], 400 ) && defined $play,
                    "651 hugo: the default-config $case->[0] refused editor serves no token anywhere and no URL carrying the typed text, its Play button standing on a bare destination, the page never leaving the body for history, logs or a Referer" )
                  or diag 'answered ' . ( $refused
                      ? "$refused->[0] tokens=" . scalar( () = $refused->[2] =~ /token=/g )
                        . ' play=' . substr( ( $refused->[2] =~ /data-play-url="([^"]*)"/ )[0] // 'none', 0, 120 )
                      : 'nothing' );
            }

            # Recovery through the destination actually served,
            # marked as the page script marks it: the fixed edit
            # posts its body there and lands where it was written.
            my ($refused) = $post651->( '/',
                "TITLE: Pin651 hugo\n$sep651\nHTML: <p>hugo-rec-typed-651</p>\n", mode => 'render' );
            my ($served) = ( $refused ? $refused->[2] : '' ) =~ /data-play-url="([^"]*)"/;
            $served = $decoded651->($served);
            my ( $landed, $landed_url, $land_err ) = $land651->( $served eq '' ? undef : {
                destination => $served . ( $served =~ /\?/ ? '&' : '?' ) . 'dd_play=1',
                method      => 'POST',
                contentType => 'application/x-www-form-urlencoded',
                body        => 'mode=render&instruction='
                  . uri_escape( $instruction651->( 'hugorec651', 'hugo-recovered-651' ) ),
            } );
            ok( $path651->($landed_url) eq '/app/hugorec651'
                  && $rendered651->( $landed, 'hugo-recovered-651' )
                  && $landed_url !~ /token=/,
                '651 hugo: Play from the refused editor still recovers whole through the destination served, landing the fixed page at its bookmark with no token in the address bar' )
              or diag "landed $landed_url answered " . ( $landed ? $landed->[0] : "died: $land_err" );
        }
        {
            # Tokens allowed changes nothing for a refusal: the
            # typed text is the user's unsaved copy, not a page
            # they chose to share.
            local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
            my ($refused) = $post651->( '/', "typed $secret651, no sections either\n", mode => 'render' );
            ok( $refused_editor651->( $refused, $secret651, 400 )
                  && defined $bare_play651->( $refused, $secret651 ),
                '651 hugo: with transient tokens allowed a refused editor still serves no token and a bare Play, an unsaved refusal never minted into a share URL' )
              or diag 'answered ' . ( $refused
                  ? "$refused->[0] tokens=" . scalar( () = $refused->[2] =~ /token=/g ) : 'nothing' );
            my ($normal) = $post651->( '/',
                "TITLE: Pin651 hugo\n$sep651\nHTML: <p>hugo-share-651</p>\n", mode => 'render' );
            ok( $rendered651->( $normal, 'hugo-share-651' ) && $normal->[2] =~ /token=/,
                '651 control: a normal transient page with tokens allowed renders whole and keeps its share token, only the refused editor losing one' )
              or diag 'answered ' . ( $normal ? "$normal->[0] $normal->[1]" : 'nothing' );
        }
    }
}

# Issue 630, the acknowledgement content type, Hugo's ruling
# relayed by Ryan: the gap RESIDUALS named - ddFetchAutosave
# parses the answer as JSON whatever the answer calls itself -
# is fixed, not accepted. The contract, outcome only: a 2xx
# autosave acknowledgement with a perfectly well-formed saved 1
# body naming this page is believed only when the Content-Type
# media type is application/json, case-insensitive, parameters
# and whitespace allowed. Any other name - text/html, text/plain,
# no header at all, application/jsonx wearing the right prefix,
# text/json - is an invalid acknowledgement exactly as a bare
# flag or a numeric play_url is: the failure is shown, nothing
# is marked saved, no navigation to its play_url stands, and the
# edit stays owed for Play or a close to carry. It is never a
# 4xx refusal either: a refusal stored nothing in words and
# suppresses the same text blurred again, while a 2xx under the
# wrong name may have stored the edit whole, so that blur must
# ask again. No acknowledgement is spelled in the driver: the
# real app stores the bridged bytes and answers its own genuine
# body, and only the header is relabelled, so a cell can red on
# the name alone and nothing else. The genuine header and its
# case and whitespace spelling stand beside them as controls,
# believed whole with no second carrier. This block stands last
# so every cell number the POD above cites stands where it stood.
{
    SKIP: {
        skip 'node is not available on this machine', 39 if !command_in_path('node');

        my $sep630 = ':' . ( '-' x 80 ) . ':';
        $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Pin612\n$sep630\nBOOKMARK: acktype630\n$sep630\nHTML: <p>old-630</p>\n" ) );
        my $edit630 = $app->handle(
            path => '/app/acktype630/edit', remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1' } );
        my $html630 = _drain( $edit630->[2] );
        my ($script630) = grep { /ddPlayButton/ } ( $html630 =~ /<script>(.*?)<\/script>/gs );
        $script630 //= $script // '';
        # The standing main-batch shape: the two block loading
        # lines out, every handler the page ships kept.
        $script630 =~ s/^ddSource\.value = .*;$//m;
        $script630 =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;
        my ( $form_attrs630, $form_html630 ) =
          $html630 =~ /<form([^>]*\bid="instruction-form"[^>]*)>(.*?)<\/form>/s;
        my ($form_action630) = ( $form_attrs630 // '' ) =~ /\baction="([^"]*)"/;
        my ($play_attrs630)  = $html630 =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
        my ($play_url630)    = ( $play_attrs630 // '' ) =~ /data-play-url="([^"]*)"/;
        $play_url630    //= '';
        $form_action630 //= '';
        my @inputs630;
        while ( ( $form_html630 // '' ) =~ /<input([^>]*)>/g ) {
            my $attrs = $1;
            my %input = map { $_ => ( ( $attrs =~ /\b$_="([^"]*)"/ )[0] // '' ) } qw(id name value type);
            push @inputs630, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
        }
        my ( $out630, $err630, $exit630 ) = _run_driver( $driver, $script630, {
            scenarios    => [ qw(
                ack_type_html_then_play ack_type_plain_then_play
                ack_type_missing_then_play ack_type_jsonx_then_play
                ack_type_textjson_then_play ack_type_jsonfoo_then_play
                ack_type_commajson_then_play ack_type_commahtml_then_play
                ack_type_missing_then_close
                ack_type_html_blur_again ack_type_genuine_then_play
                ack_type_case_then_play ack_type_bare_then_play
                ack_type_nbsp_trail_then_play ack_type_nbsp_semi_then_play
                ack_type_nbsp_value_then_play ack_type_vtab_then_play
                ack_type_ctrl_quoted_then_play ack_type_del_quoted_then_play
                ack_type_ctrl_escaped_then_play ack_type_tab_ows_then_play
                ack_type_quoted_escapes_then_play
                ack_type_quoted_delims_then_play ) ],
            has_play_url => $play_url630 ne '' ? 1 : 0,
            play_url     => $play_url630,
            form_action  => $form_action630,
            inputs       => \@inputs630,
        } );
        # Node writes UTF-8; decoded as such, or the no-break
        # space premise below reads back as its two bytes and
        # every such cell reds on the harness, never the product.
        my $facts630 = $exit630 == 0 ? eval { JSON::PP->new->utf8(1)->decode($out630) } : undef;
        ok( $facts630 && $facts630->{ack_type_genuine_then_play},
            '630 ack type: the real served editor script ran the content-type scenarios in the vm' )
          or diag "node exit $exit630: $err630";
        $facts630 //= {};

        my $shown630 = sub {
            my ($f) = @_;
            return grep { /fail|error|could not/i } @{ $f->{wordsAfterAck} || [] };
        };
        # Accepted carriers after the acknowledgement alone: the
        # bridged autosave itself stored the bytes, so what is
        # judged is never that first flight, only whether the
        # page still owes the edit once the answer has landed.
        my $carried_after630 = sub {
            my ($f) = @_;
            return () if !defined $f->{seqAfterAck};
            return grep {
                ( $_->{n} // 0 ) > $f->{seqAfterAck}
                  && ( ( $_->{instruction} // '' ) =~ /typed-marker-612/
                    || ( $_->{body} // '' ) =~ /typed-marker-612/ )
            } ( @{ $f->{submits} || [] },
                grep { $_->{accepted} } @{ $f->{fetches} || [] },
                grep { $_->{accepted} } @{ $f->{beacons} || [] } );
        };
        # Play judged where the user lands, the headline shape
        # above, never a mode string beside a location: an edit
        # submit carrying the marker with a separate navigation
        # to the play url passed the old pair of greps whole
        # while the submit itself landed back in the editor.
        # Here the one submit after the acknowledgement is
        # replayed to the real app exactly as captured and its
        # redirects followed, or, with no submit standing, the
        # accepted carrier already bridged for real is followed
        # by exactly one navigation, fetched and followed the
        # same way. Either road must land on the rendered page:
        # 200 text/html, the typed marker standing, no editor
        # form in it. The mechanism stays the developer's; the
        # edit submit plus stray location is neither road.
        my $request630 = sub {
            my (%args) = @_;
            my $r = eval {
                $app->handle( %args, remote_addr => '127.0.0.1',
                    headers => { host => '127.0.0.1' } );
            };
            return $r ? [ $r->[0], $r->[1], _drain( $r->[2] ) // '', $r->[3] || {} ] : undef;
        };
        my $get630 = sub {
            my ($url) = @_;
            $url //= '';
            $url =~ s{\Ahttps?://[^/]+}{};
            return undef if $url !~ m{\A/};
            my ( $path, $query ) = split /\?/, $url, 2;
            return $request630->(
                path => $path, ( defined $query ? ( query => $query ) : () ) );
        };
        my $follow630 = sub {
            my ($response) = @_;
            for my $hop ( 1 .. 6 ) {
                last if !$response || $response->[0] !~ /\A30[12378]\z/;
                my $location = $response->[3]{Location} // '';
                last if $location eq '' || $location =~ m{\Ahttps?://};
                $response = $get630->($location);
            }
            return $response;
        };
        my $landed630 = sub {
            my ($response) = @_;
            return $response && $response->[0] == 200
              && ( $response->[1] // '' ) =~ m{text/html}
              && $response->[2] =~ /typed-marker-612/
              && $response->[2] !~ /id="instruction-form"/;
        };
        my $navs_after630 = sub {
            my ($f) = @_;
            my @navs = @{ $f->{navigations} || [] };
            my $stood = $f->{navsAfterAck} // 0;
            return $stood <= @navs ? @navs[ $stood .. $#navs ] : ();
        };
        my $play_carried630 = sub {
            my ($f) = @_;
            return 0 if !defined $f->{seqAfterAck};
            my @submits = grep { ( $_->{n} // 0 ) > $f->{seqAfterAck} }
              @{ $f->{submits} || [] };
            my @navs = $navs_after630->($f);
            if (@submits) {
                return 0 if @submits != 1 || @navs;
                my ($submit) = @submits;
                return 0
                  if ( $submit->{instruction} // '' ) !~ /typed-marker-612/;
                my $destination = $submit->{action} // '';
                $destination =~ s{\Ahttps?://[^/]+}{};
                return 0 if $destination !~ m{\A/};
                my ( $path, $query ) = split /\?/, $destination, 2;
                return $landed630->( $follow630->( $request630->(
                    path   => $path,
                    ( defined $query ? ( query => $query ) : () ),
                    method => 'POST',
                    body   => join '&',
                    map { uri_escape($_) . '=' . uri_escape( $submit->{fields}{$_} // '' ) }
                      sort keys %{ $submit->{fields} || {} },
                ) ) ) ? 1 : 0;
            }
            my @flights = grep {
                ( $_->{n} // 0 ) > $f->{seqAfterAck} && $_->{accepted}
                  && ( ( $_->{instruction} // '' ) =~ /typed-marker-612/
                    || ( $_->{body} // '' ) =~ /typed-marker-612/ )
            } ( @{ $f->{fetches} || [] }, @{ $f->{beacons} || [] } );
            return @flights && @navs == 1
              && $landed630->( $follow630->( $get630->( $navs[0] ) ) ) ? 1 : 0;
        };
        # A close counts only what survives one: an accepted
        # beacon, or an accepted keepalive fetch. An ordinary
        # fetch the closing page may abandon and a form submit
        # nobody navigates are no closing carrier, however
        # whole the marker stands in them; Play above keeps the
        # broader set, the page standing while it acts.
        my $closing_carrier630 = sub {
            my ($f) = @_;
            return () if !defined $f->{seqAfterAck};
            return grep {
                ( $_->{n} // 0 ) > $f->{seqAfterAck} && $_->{accepted}
                  && ( ( $_->{instruction} // '' ) =~ /typed-marker-612/
                    || ( $_->{body} // '' ) =~ /typed-marker-612/ )
            } ( @{ $f->{beacons} || [] },
                grep { $_->{keepalive} } @{ $f->{fetches} || [] } );
        };
        # The staging every wrong name shares, judged so no cell
        # can pass or red on a damaged answer: the server's own
        # 200, its own application/json body naming this page
        # whole, the one header relabelled and nothing thrown.
        my $genuine630 = sub {
            my ( $f, $outcome, $type ) = @_;
            my $flight = ( $f->{fetches} || [] )->[0] || {};
            my $ack = eval { JSON::PP->new->decode( $flight->{answerBody} // '' ) } || {};
            return ( $flight->{outcome} // '' ) eq $outcome
              && ( $flight->{answerStatus} // 0 ) == 200
              && ( $flight->{genuineContentType} // '' ) eq 'application/json; charset=utf-8'
              && ( defined $type
                    ? ( $flight->{answerContentType} // '' ) eq $type
                      && join( ',', @{ $flight->{answerContentTypeCodes} || [] } )
                        eq join( ',', map { ord } split //, $type )
                    : !defined $flight->{answerContentType} )
              && ( $ack->{saved} // 0 ) == 1
              && ( $ack->{id} // '' ) eq 'acktype630'
              && ( $ack->{play_url} // '' ) =~ m{\A/app/acktype630(?:\?|\z)}
              && !@{ $f->{errors} || [] };
        };

        for my $case (
            [ 'ack_type_html_then_play', 'ack_type_html',
                'text/html; charset=utf-8', 'relabelled text/html, a login or editor layer wearing the body' ],
            [ 'ack_type_plain_then_play', 'ack_type_plain',
                'text/plain; charset=utf-8', 'relabelled text/plain' ],
            [ 'ack_type_missing_then_play', 'ack_type_missing',
                undef, 'with no Content-Type header at all' ],
            [ 'ack_type_jsonx_then_play', 'ack_type_jsonx',
                'application/jsonx; charset=utf-8',
                'relabelled application/jsonx, the right prefix and the wrong type whole' ],
            [ 'ack_type_textjson_then_play', 'ack_type_textjson',
                'text/json; charset=utf-8', 'relabelled text/json' ],
            [ 'ack_type_jsonfoo_then_play', 'ack_type_jsonfoo',
                'application/json-foo; charset=utf-8',
                'relabelled application/json-foo, a word-boundary prefix match no media type' ],
            [ 'ack_type_commajson_then_play', 'ack_type_commajson',
                'application/json, text/html',
                'comma-joined application/json first, a duplicated header no single type' ],
            [ 'ack_type_commahtml_then_play', 'ack_type_commahtml',
                'text/html, application/json', 'comma-joined application/json second, containment no media type' ],
            [ 'ack_type_nbsp_trail_then_play', 'ack_type_nbsp_trail',
                "application/json\x{00A0}",
                'trailing a no-break space, which the JS space class waves through and HTTP optional whitespace, space and tab alone, never carries' ],
            [ 'ack_type_nbsp_semi_then_play', 'ack_type_nbsp_semi',
                "application/json\x{00A0}; charset=utf-8",
                'with a no-break space before its parameter semicolon, no optional whitespace in that seat either' ],
            [ 'ack_type_nbsp_value_then_play', 'ack_type_nbsp_value',
                "application/json; charset=\x{00A0}utf-8",
                'with a no-break space between the equals and the parameter value' ],
            [ 'ack_type_vtab_then_play', 'ack_type_vtab',
                "application/json\x0b",
                'trailing a vertical tab, the same JS space class and no HTTP whitespace at all' ],
            [ 'ack_type_ctrl_quoted_then_play', 'ack_type_ctrl_quoted',
                "application/json; x=\"\x01\"",
                'carrying a bare control inside a quoted parameter, which RFC 9110 qdtext never carries' ],
            [ 'ack_type_del_quoted_then_play', 'ack_type_del_quoted',
                "application/json; x=\"\x7f\"",
                'carrying DEL inside a quoted parameter, outside qdtext with the controls' ],
            [ 'ack_type_ctrl_escaped_then_play', 'ack_type_ctrl_escaped',
                "application/json; x=\"\\\x01\"",
                'carrying an escaped control in a quoted parameter, a quoted-pair being tab, space or visible text and never a control laundered by its backslash' ],
          )
        {
            my ( $name, $outcome, $type, $label ) = @$case;
            my $f = $facts630->{$name} || {};
            ok( $genuine630->( $f, $outcome, $type )
                  && $shown630->($f)
                  && !( $f->{navsAfterAck} // 1 )
                  && !( $f->{submitsAfterAck} // 1 ),
                "630 ack type: the server's own well-formed saved 1 acknowledgement for this page, $label, is a shown failure with no navigation to its play_url and no submit, never JSON parsed whatever the answer calls itself" )
              or diag( JSON::PP->new->ascii(1)->encode($f) );
            ok( $play_carried630->($f),
                "630 ack type: after that acknowledgement $label the edit stands unsaved and owed, so Play carries it whole again and the road it took, its one submit replayed or its one navigation followed to the real app, lands on the rendered page carrying the typed marker with no editor form, never a bare navigation, and never an edit submit beside a stray location" )
              or diag( JSON::PP->new->ascii(1)->encode($f) );
        }

        my $closed630 = $facts630->{ack_type_missing_then_close} || {};
        ok( $genuine630->( $closed630, 'ack_type_missing', undef )
              && $shown630->($closed630)
              && !( $closed630->{navsAfterAck} // 1 )
              && $closing_carrier630->($closed630),
            '630 ack type: closing over the edit whose genuine acknowledgement carried no Content-Type still carries it out on a carrier that survives a close, an accepted beacon or an accepted keepalive fetch and nothing else counted, the shown failure never the last word' )
          or diag( JSON::PP->new->ascii(1)->encode($closed630) );

        my $again630 = $facts630->{ack_type_html_blur_again} || {};
        ok( $genuine630->( $again630, 'ack_type_html', 'text/html; charset=utf-8' )
              && $shown630->($again630)
              && ( grep { ( $_->{outcome} // '' ) eq 'ok' } $carried_after630->($again630) )
              && !@{ $again630->{submits} || [] },
            '630 ack type: a wrong name is no 4xx refusal, so the same text blurred again with nothing typed autosaves by fetch again and is answered for real, never suppressed as a text the server refused in words' )
          or diag( JSON::PP->new->ascii(1)->encode($again630) );

        # The controls: believed means believed. No failure shown,
        # no carrier after the acknowledgement at all - Play over
        # the acked text is the bare render, never a second save
        # of an edit the server just confirmed.
        my $believed630 = sub {
            my ($f) = @_;
            my @navs630 = $navs_after630->($f);
            return !$shown630->($f)
              && !@{ $f->{alerts} || [] }
              && !( $f->{navsAfterAck} // 1 )
              && defined $f->{seqAfterAck}
              && !( grep { ( $_->{n} // 0 ) > $f->{seqAfterAck} }
                    @{ $f->{submits} || [] }, @{ $f->{fetches} || [] },
                    @{ $f->{beacons} || [] } )
              && @navs630 == 1
              && $landed630->( $follow630->( $get630->( $navs630[0] ) ) )
              && !@{ $f->{errors} || [] };
        };
        my $genuine_f630 = $facts630->{ack_type_genuine_then_play} || {};
        my $genuine_flight630 = ( $genuine_f630->{fetches} || [] )->[0] || {};
        ok( ( $genuine_flight630->{outcome} // '' ) eq 'ok'
              && ( $genuine_flight630->{answerStatus} // 0 ) == 200
              && ( $genuine_flight630->{answerContentType} // '' )
                    eq 'application/json; charset=utf-8'
              && $believed630->($genuine_f630),
            '630 ack type control: the genuine application/json; charset=utf-8 acknowledgement is believed whole, no failure shown and no second carrier, Play opening the render bare' )
          or diag( JSON::PP->new->ascii(1)->encode($genuine_f630) );
        my $case630 = $facts630->{ack_type_case_then_play} || {};
        ok( $genuine630->( $case630, 'ack_type_case', 'Application/JSON ; charset=utf-8' )
              && $believed630->($case630),
            '630 ack type control: the same genuine acknowledgement spelled Application/JSON with whitespace before its parameters is the same media type and believed whole, case and spacing no refusal' )
          or diag( JSON::PP->new->ascii(1)->encode($case630) );
        my $bare630 = $facts630->{ack_type_bare_then_play} || {};
        ok( $genuine630->( $bare630, 'ack_type_bare', 'application/json' )
              && $believed630->($bare630),
            '630 ack type control: the same genuine acknowledgement as bare application/json, no parameters at all, is believed whole, parameters allowed and never required' )
          or diag( JSON::PP->new->ascii(1)->encode($bare630) );
        for my $case (
            [ 'ack_type_tab_ows_then_play', 'ack_type_tab_ows',
                "\tapplication/json\t;\tcharset\t=\tutf-8\t",
                'with tab optional whitespace in every seat a space may stand, leading, trailing and around the semicolon and equals, the tightening to space and tab refusing neither' ],
            [ 'ack_type_quoted_escapes_then_play', 'ack_type_quoted_escapes',
                'application/json; x="a\\"b\\\\c"; charset=utf-8',
                'carrying a quoted parameter with an escaped quote and an escaped backslash beside its charset, quoted-pair whole and never collateral of the control refusal' ],
            [ 'ack_type_quoted_delims_then_play', 'ack_type_quoted_delims',
                "application/json; x=\"a;b,c d\te\"",
                'carrying semicolon, comma, space and tab inside one quoted parameter, qdtext whole, the delimiters inside the quotes no second parameter and no duplicated header' ],
          )
        {
            my ( $name, $outcome, $type, $label ) = @$case;
            my $f = $facts630->{$name} || {};
            ok( $genuine630->( $f, $outcome, $type ) && $believed630->($f),
                "630 ack type control: the same genuine acknowledgement $label, is believed whole, no failure shown and no second carrier, Play landing on the render bare" )
              or diag( JSON::PP->new->ascii(1)->encode($f) );
        }
    }
}

# Issue 627 at the 658 and 659 composition seam. The mode is
# judged before the save, ordering gates every accepted mode
# alike, and no ordering value leaves in a redirect or reaches
# CODE params. Composite cells: status, disk and a CODE counter
# together, so a refusal that saves or runs first reds by name.
{
    local $ENV{HOME} = tempdir( CLEANUP => 1 );
    my $home627x = $ENV{HOME};
    my $paths627x = Developer::Dashboard::PathRegistry->new( home => $home627x );
    my $files627x = Developer::Dashboard::FileRegistry->new( paths => $paths627x );
    my $app627x = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files627x, paths => $paths627x ),
        config   => Developer::Dashboard::Config->new( files => $files627x, paths => $paths627x ),
        pages    => Developer::Dashboard::PageStore->new( paths => $paths627x ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths627x ),
    );
    my $root627x = $paths627x->dashboards_root;
    make_path($root627x);
    my $sep627x = ':' . ( '-' x 80 ) . ':';
    my $counter627x = "$home627x/c627x.txt";
    my $instr627x = sub {
        my ( $id, $v ) = @_;
        join( "\n$sep627x\n",
            "TITLE: T $id", "BOOKMARK: $id", "HTML: <p>VER627-$v</p>",
            "CODE1: open my \$a,'>>','$counter627x';print \$a 'A';close \$a;"
              . "print 'PO=['.(params()->{dd_ordering}//'-').'] ran627-'.(6*7);" )
          . "\n";
    };
    my $req627x = sub {
        my %a = @_;
        my $r = $app627x->handle(
            remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1', 'content-type' => 'application/x-www-form-urlencoded' },
            %a );
        my $b = $r->[2];
        if ( ref $b eq 'HASH' && ref $b->{stream} eq 'CODE' ) {
            my $o = ''; $b->{stream}->( sub { $o .= $_[0] if defined $_[0] } ); $b = $o;
        }
        [ $r->[0], $r->[1], $b // '', $r->[3] || {} ];
    };
    my $pairs627x = sub { join '&', map { uri_escape( $_->[0] ) . '=' . uri_escape( $_->[1] ) } @_ };
    my $slurp627x = sub { open my $f, '<', $_[0] or return ''; local $/; <$f> // '' };
    my $write627x = sub { open my $f, '>', $_[0] or die $!; print $f $_[1]; close $f };
    my $ordering627x = sub {
        my $r = $req627x->( path => "/app/$_[0]/edit" );
        my ($o) = $r->[2] =~ /name="dd_ordering"[^>]*value="([^"]+)"/;
        $o;
    };
    $write627x->( "$root627x/p627x", $instr627x->( 'p627x', 'one' ) );
    $write627x->( "$root627x/ext627x", "https://example.com/page?a=1#section\n" );
    my $r627x = $req627x->( path => '/app/p627x' );
    my $ran627x = $slurp627x->($counter627x);
    ok( $r627x->[0] == 200 && $r627x->[2] =~ /ran627-42/ && length $ran627x,
        '627 seam premise: render runs CODE once, counter stands' );
    my $ord627x = $ordering627x->('p627x');
    $r627x = $req627x->( path => '/app/p627x/edit', method => 'POST',
        body => $pairs627x->( [ mode => 'edit' ], [ dd_ordering => $ord627x ],
            [ instruction => $instr627x->( 'p627x', 'two' ) ], [ dd_autosave => '1' ] ) );
    ok( $r627x->[0] == 200 && $r627x->[2] =~ /"revision"\s*:\s*"[0-9a-f]{64}"/
          && $slurp627x->("$root627x/p627x") =~ /VER627-two/
          && $slurp627x->($counter627x) eq $ran627x,
        '627 seam: fresh ordered autosave acked with revision, inert' );
    my $stale627x = $ord627x;
    $stale627x =~ s/(:[0-9a-f]{64}:)[0-9a-f]+:/$1 . ( 'a' x 32 ) . ':'/e;
    for my $case627x (
        [ 'autosave', [ [ mode => 'edit' ], [ dd_autosave => '1' ] ] ],
        [ 'edit',     [ [ mode => 'edit' ] ] ],
        [ 'source',   [ [ mode => 'source' ] ] ],
        [ 'render',   [ [ mode => 'render' ] ] ],
        [ 'identical duplicates', [ [ mode => 'edit' ], [ mode => 'edit' ] ] ],
      )
    {
        my ( $name, $extra ) = @{$case627x};
        my $x = $req627x->( path => '/app/p627x/edit', method => 'POST',
            body => $pairs627x->( @{$extra}, [ dd_ordering => $stale627x ],
                [ instruction => $instr627x->( 'p627x', 'STALE' ) ] ) );
        ok( $x->[0] == 409 && $x->[2] !~ /"saved"\s*:\s*1/
              && $slurp627x->("$root627x/p627x") =~ /VER627-two/
              && $slurp627x->($counter627x) eq $ran627x,
            "627 seam: stale carrier in $name refused 409, newer disk stands, CODE never runs" );
    }
    my $fresh627x = $ordering627x->('p627x');
    for my $case627x (
        [ 'unknown mode', [ [ mode => 'bogus627' ] ], '' ],
        [ 'differing duplicates', [ [ mode => 'edit' ], [ mode => 'render' ] ], '' ],
        [ 'query over body', [ [ mode => 'edit' ] ], 'mode=render' ],
      )
    {
        my ( $name, $extra, $query ) = @{$case627x};
        my $x = $req627x->( path => '/app/p627x/edit', method => 'POST', query => $query,
            body => $pairs627x->( @{$extra}, [ dd_ordering => $fresh627x ],
                [ instruction => $instr627x->( 'p627x', 'BADMODE' ) ] ) );
        ok( $x->[0] == 400 && $x->[2] =~ /Invalid mode/
              && $slurp627x->("$root627x/p627x") =~ /VER627-two/
              && $slurp627x->($counter627x) eq $ran627x,
            "627 seam: $name is 400 before the ordered save, disk and counter unchanged" );
    }
    $r627x = $req627x->( path => '/app/p627x/edit', method => 'POST',
        body => $pairs627x->( [ mode => 'source' ], [ dd_ordering => $fresh627x ],
            [ instruction => $instr627x->( 'p627x', 'three' ) ] ) );
    ok( $r627x->[0] == 200 && $slurp627x->("$root627x/p627x") =~ /VER627-three/
          && $slurp627x->($counter627x) eq $ran627x,
        '627 seam: fresh source save stored whole and inert' );
    $r627x = $req627x->( path => '/app/p627x',
        query => 'dd_ordering=v1:secret627&mode=edit&mode=render' );
    ok( $r627x->[0] == 200 && $r627x->[2] =~ /PO=\[-\]/ && $r627x->[2] !~ /secret627/,
        '627 seam: CODE params never see dd_ordering beside duplicate modes' );
    $r627x = $req627x->( path => '/app/ext627x', method => 'POST',
        body => 'mode=edit&mode=render&extra=11&dd_ordering=v1:secret627' );
    my $loc627x = $r627x->[3]{Location} // '';
    # Issue 657 supersedes this 627 seam cell on external mode
    # retention only (Ryan ruling, 20 Dec 2026): one shared strip
    # list on every face, so mode never leaves the machine to an
    # external site, duplicates or not. Internal mode travel and
    # the nav stash stand elsewhere. The ordinary pairs and the
    # fragment are the over-strip guard, asserted explicitly.
    ok( $r627x->[0] == 302 && $loc627x =~ /#section\z/
          && $loc627x =~ m{\Ahttps://example\.com/page\?}
          && $loc627x =~ /(?:^|[?&;])a=1(?:[&#;]|\z)/
          && $loc627x =~ /(?:^|[?&;])extra=11(?:[&#;]|\z)/
          && $loc627x !~ /(?:^|[?&;])mode=/
          && $loc627x !~ /dd_ordering|secret627/,
        '657 over 627 seam: external fragment redirect keeps a=1 and extra=11 whole, mode absent entirely, ordering stripped' )
      or diag "Location: $loc627x status $r627x->[0]";
}

# Issue 627 at the 661 and 628 composition seam (20 Dec 2026).
# 661 settles a saved id to NFC inside the save, so the revision
# an ordered carrier is acked with, the sequence left on disk and
# the duplicate judgement must all be about the bytes that
# actually stand - never the NFD spelling typed. Staged on the
# real new-page road t/1211 proves: the root editor served whole,
# its own form action, an NFD BOOKMARK typed into it, and the
# client sequence the script makes (carrier advanced per carrier,
# base adopted from the ack). A named-route text path is not used:
# it mojibakes the id before the save, NFC of mojibake is itself,
# and the seam would green vacuously. NFD gates on POSIX legs as
# in t/1211; Windows Unicode is evidence there, a named skip here
# and never a pass. The orphan sweep is not re-pinned: t/1215
# already gates an unmarked directory beside the root standing
# whole, which is the page-ordering class.
{
    require Unicode::Normalize;
    local $ENV{HOME} = tempdir( CLEANUP => 1 );
    my $home627n = $ENV{HOME};
    my $paths627n = Developer::Dashboard::PathRegistry->new( home => $home627n );
    my $files627n = Developer::Dashboard::FileRegistry->new( paths => $paths627n );
    my $app627n = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files627n, paths => $paths627n ),
        config   => Developer::Dashboard::Config->new( files => $files627n, paths => $paths627n ),
        pages    => Developer::Dashboard::PageStore->new( paths => $paths627n ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths627n ),
    );
    my $root627n = $paths627n->dashboards_root;
    make_path($root627n);
    my $sep627n = ':' . ( '-' x 80 ) . ':';
    my $instr627n = sub {
        my ( $id, $v ) = @_;
        "TITLE: T627\n$sep627n\nBOOKMARK: $id\n$sep627n\nHTML: <p>NFD627-$v</p>\n";
    };
    my $req627n = sub {
        my %a = @_;
        my $r = $app627n->handle(
            remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1', 'content-type' => 'application/x-www-form-urlencoded' },
            %a );
        my $b = $r->[2];
        if ( ref $b eq 'HASH' && ref $b->{stream} eq 'CODE' ) {
            my $o = ''; $b->{stream}->( sub { $o .= $_[0] if defined $_[0] } ); $b = $o;
        }
        [ $r->[0], $r->[1], $b // '', $r->[3] || {} ];
    };
    my $ack627n = sub {
        my $b = $_[0][2];
        $b = encode( 'UTF-8', $b ) if utf8::is_utf8($b);
        eval { JSON::PP->new->utf8(1)->decode($b) } || {};
    };
    my $names627n = sub {
        opendir my $d, $_[0] or return ();
        sort grep { $_ ne '.' && $_ ne '..' } readdir $d;
    };
    my $slurp627n = sub { open my $f, '<:raw', $_[0] or return ''; local $/; <$f> // '' };

    # One served root editor: its form action and its one ordering
    # field, exactly as a new page is typed into it.
    my $editor627n = sub {
        my $r = $req627n->( path => '/' );
        my @fields = $r->[2] =~ /name="dd_ordering"[^>]*value="([^"]+)"/g;
        my ($action) = $r->[2] =~ /<form[^>]*action="([^"]*)"[^>]*id="instruction-form"/;
        ( $r, \@fields, $action );
    };
    my $carrier627n = sub {
        my ( $served, $base, $n ) = @_;
        my $o = $served;
        $o =~ s/\Av1:(?:absent|[0-9a-f]{64}):/v1:$base:/ if defined $base;
        $o =~ s/:[0-9]+\z/:$n/;
        $o;
    };
    my $post627n = sub {
        my ( $action, $ordering, $id, $v ) = @_;
        my $body = 'mode=edit&dd_autosave=1'
          . ( defined $ordering ? '&dd_ordering=' . uri_escape($ordering) : '' )
          . '&instruction=' . uri_escape_utf8( $instr627n->( $id, $v ) );
        ( $req627n->( path => $action, method => 'POST', body => $body ), $body );
    };

    my ( $served627n, $fields627n, $action627n ) = $editor627n->();
    ok( $served627n->[0] == 200 && @{$fields627n} == 1
          && $fields627n->[0] =~ /\Av1:absent:[0-9a-f]{16,64}:[0-9]+:0\z/
          && defined $action627n && length $action627n,
        '627 NFD premise: the root editor is served with one ordering field at absent and a form action to post its carriers to' )
      or diag "status $served627n->[0] fields [@{$fields627n}] action [" . ( $action627n // '-' ) . ']';

    # 661 refuses the name before 627 may mint anything for it.
    my ($con627n) = $post627n->( $action627n, $carrier627n->( $fields627n->[0], undef, 1 ), 'CON', 'con' );
    my @state627n = $names627n->( File::Spec->catdir( dirname($root627n), 'page-ordering' ) );
    my @conpages627n = $names627n->($root627n);
    ok( $con627n->[0] == 400 && $con627n->[2] =~ /Invalid page/
          && !@conpages627n && !@state627n,
        '627 seam: an ordered carrier for a reserved name is refused 400 in words, no page and no ordering state minted for a name that may not stand' )
      or diag "status $con627n->[0] state [@state627n]";

  SKIP: {
        skip 'NFD ordering gates on POSIX legs as in t/1211; Windows Unicode is evidence there, never a pass here', 11
          if $^O eq 'MSWin32';
        my $nfc627n = sub { decode( 'UTF-8', "caf\xc3\xa9627$_[0]" ) };
        my $nfd627n = sub { Unicode::Normalize::NFD( $nfc627n->( $_[0] ) ) };
        ok( encode( 'UTF-8', $nfd627n->('n') ) ne encode( 'UTF-8', $nfc627n->('n') )
              && Unicode::Normalize::NFC( $nfd627n->('n') ) eq $nfc627n->('n'),
            '627 NFD premise: the typed spelling differs from NFC in bytes and settles to it' );

        # The editor's own next edit, base adopted from the ack.
        my ( undef, $f627n, $a627n ) = $editor627n->();
        my ($first627n) = $post627n->( $a627n, $carrier627n->( $f627n->[0], undef, 1 ), $nfd627n->('n'), 'one' );
        my $ack1_627n = $ack627n->($first627n);
        my @disk627n = $names627n->($root627n);
        ok( $first627n->[0] == 200 && ( $ack1_627n->{id} // '' ) eq $nfc627n->('n')
              && ( $ack1_627n->{revision} // '' ) =~ /\A[0-9a-f]{64}\z/
              && ( grep { $_ eq encode( 'UTF-8', $nfc627n->('n') ) } @disk627n )
              && !( grep { $_ eq encode( 'UTF-8', $nfd627n->('n') ) } @disk627n ),
            '627 NFD: an NFD BOOKMARK ordered save acks 200 under the NFC id with a revision, NFC alone on disk, so the cells after it judge the seam and not a spelling nobody settled' )
          or diag "status $first627n->[0] body $first627n->[2]";
        my ($next627n) = $post627n->( $a627n,
            $carrier627n->( $f627n->[0], $ack1_627n->{revision} // ( '0' x 64 ), 2 ),
            $nfd627n->('n'), 'two' );
        ok( $next627n->[0] == 200 && ( $ack627n->($next627n)->{saved} // 0 ) == 1
              && $slurp627n->( File::Spec->catfile( $root627n, encode( 'UTF-8', $nfc627n->('n') ) ) ) =~ /NFD627-two/,
            '627 NFD: the same editor next carrier on the revision it was acked with saves whole, never a false 409 against its own text because the acked revision was about the spelling typed' )
          or diag "status $next627n->[0] body $next627n->[2]";

        # Ordering still guards the page: a fix that simply stops
        # judging NFD carriers reds here.
        my ($moved627n) = $post627n->( $a627n, undef, $nfd627n->('n'), 'moved' );
        my ($stale627n) = $post627n->( $a627n,
            $carrier627n->( $f627n->[0], $ack1_627n->{revision} // ( '0' x 64 ), 9 ),
            $nfd627n->('n'), 'stale' );
        ok( $moved627n->[0] == 200 && $stale627n->[0] == 409
              && $stale627n->[2] =~ /changed since you loaded it/
              && $slurp627n->( File::Spec->catfile( $root627n, encode( 'UTF-8', $nfc627n->('n') ) ) ) =~ /NFD627-moved/,
            '627 NFD: a carrier sequenced before a newer save is still refused 409 in plain words with the newer text standing, NFD judged and never waved through' )
          or diag "moved $moved627n->[0] stale $stale627n->[0]";

        # Duplicate delivery, byte for byte.
        my ( undef, $fd627n, $ad627n ) = $editor627n->();
        my ( $dupfirst627n, $dupbody627n ) =
          $post627n->( $ad627n, $carrier627n->( $fd627n->[0], undef, 1 ), $nfd627n->('d'), 'one' );
        my $dupack627n = $ack627n->($dupfirst627n);
        my $dupfile627n = File::Spec->catfile( $root627n, encode( 'UTF-8', $nfc627n->('d') ) );
        my $dupbytes627n = $slurp627n->($dupfile627n);
        ok( $dupfirst627n->[0] == 200 && $dupbytes627n =~ /NFD627-one/,
            '627 NFD duplicate premise: the first carrier stands whole under the NFC name' );
        my $dupagain627n = $req627n->( path => $ad627n, method => 'POST', body => $dupbody627n );
        ok( $dupagain627n->[0] == 200
              && ( $ack627n->($dupagain627n)->{revision} // '' ) eq ( $dupack627n->{revision} // 'none' )
              && $slurp627n->($dupfile627n) eq $dupbytes627n,
            '627 NFD: an accepted NFD carrier delivered again byte for byte is idempotent, acked with the same revision and the disk byte for byte what it left, never a conflict against your own text' )
          or diag "status $dupagain627n->[0] body $dupagain627n->[2]";

        # The ack lost on the wire: base still absent, sequence on.
        my ( undef, $fl627n, $al627n ) = $editor627n->();
        my ($lostfirst627n) =
          $post627n->( $al627n, $carrier627n->( $fl627n->[0], undef, 1 ), $nfd627n->('l'), 'one' );
        my ($lostnext627n) =
          $post627n->( $al627n, $carrier627n->( $fl627n->[0], undef, 2 ), $nfd627n->('l'), 'two' );
        ok( $lostfirst627n->[0] == 200 && $lostnext627n->[0] == 200
              && $slurp627n->( File::Spec->catfile( $root627n, encode( 'UTF-8', $nfc627n->('l') ) ) ) =~ /NFD627-two/,
            '627 NFD: where the ack was lost, the same editor next carrier sequenced after its own save still lands whole, the sequence on disk about the bytes standing' )
          or diag "first $lostfirst627n->[0] next $lostnext627n->[0] $lostnext627n->[2]";


        # Nested, NFD in folder and leaf alike: the settled id is
        # the whole id, never the leaf alone.
        my ( undef, $fx627n, $ax627n ) = $editor627n->();
        my $nested627n = Unicode::Normalize::NFD( $nfc627n->('x') ) . '/' . $nfd627n->('y');
        my ($nxfirst627n) =
          $post627n->( $ax627n, $carrier627n->( $fx627n->[0], undef, 1 ), $nested627n, 'one' );
        my $nxack627n = $ack627n->($nxfirst627n);
        my ($nxnext627n) = $post627n->( $ax627n,
            $carrier627n->( $fx627n->[0], $nxack627n->{revision} // ( '0' x 64 ), 2 ),
            $nested627n, 'two' );
        ok( $nxfirst627n->[0] == 200 && $nxnext627n->[0] == 200
              && $slurp627n->( File::Spec->catfile( $root627n,
                    encode( 'UTF-8', $nfc627n->('x') ), encode( 'UTF-8', $nfc627n->('y') ) ) ) =~ /NFD627-two/,
            '627 NFD: a nested page NFD in folder and leaf advances on its acked revision whole, standing NFC in both' )
          or diag "first $nxfirst627n->[0] next $nxnext627n->[0] $nxnext627n->[2]";

        # NFC typed: the harness and the settled spelling alike.
        my ( undef, $fc627n, $ac627n ) = $editor627n->();
        my ( $nfcfirst627n, $nfcbody627n ) =
          $post627n->( $ac627n, $carrier627n->( $fc627n->[0], undef, 1 ), $nfc627n->('c'), 'one' );
        my $nfcack627n = $ack627n->($nfcfirst627n);
        my $nfcdup627n = $req627n->( path => $ac627n, method => 'POST', body => $nfcbody627n );
        my ($nfcnext627n) = $post627n->( $ac627n,
            $carrier627n->( $fc627n->[0], $nfcack627n->{revision} // ( '0' x 64 ), 2 ),
            $nfc627n->('c'), 'two' );
        ok( $nfcfirst627n->[0] == 200 && $nfcdup627n->[0] == 200 && $nfcnext627n->[0] == 200
              && $slurp627n->( File::Spec->catfile( $root627n, encode( 'UTF-8', $nfc627n->('c') ) ) ) =~ /NFD627-two/,
            '627 NFC control: the same sequence typed NFC duplicates and advances whole, so an NFD red is the spelling seam and not the staging' )
          or diag "first $nfcfirst627n->[0] dup $nfcdup627n->[0] next $nfcnext627n->[0]";

        # 628 refusals beside idempotency: an identical carrier
        # writes nothing, so there is no overwrite to refuse.
        my ( undef, $fr627n, $ar627n ) = $editor627n->();
        my ( $rofirst627n, $robody627n ) =
          $post627n->( $ar627n, $carrier627n->( $fr627n->[0], undef, 1 ), 'ordro627', 'one' );
        my $rofile627n = File::Spec->catfile( $root627n, 'ordro627' );
        chmod 0444, $rofile627n;
        my $robytes627n = $slurp627n->($rofile627n);
        my $rodup627n = $req627n->( path => $ar627n, method => 'POST', body => $robody627n );
        ok( $rofirst627n->[0] == 200 && ( ( stat $rofile627n )[2] & 0777 ) == 0444
              && $rodup627n->[0] == 200 && $slurp627n->($rofile627n) eq $robytes627n,
            '627 seam: an identical carrier over a read-only page is idempotent with the bytes whole, nothing to write and no overwrite refused or made' )
          or diag "first $rofirst627n->[0] dup $rodup627n->[0]";
        chmod 0644, $rofile627n;

        my ( undef, $fh627n, $ah627n ) = $editor627n->();
        my ( $hlfirst627n, $hlbody627n ) =
          $post627n->( $ah627n, $carrier627n->( $fh627n->[0], undef, 1 ), 'ordhl627', 'one' );
        my $hlfile627n = File::Spec->catfile( $root627n, 'ordhl627' );
        my $hllink627n = File::Spec->catfile( $home627n, 'ordhl627-link' );
        my $linked627n = link $hlfile627n, $hllink627n;
        my $hlbytes627n = $slurp627n->($hlfile627n);
        my $hldup627n = $req627n->( path => $ah627n, method => 'POST', body => $hlbody627n );
        ok( $hlfirst627n->[0] == 200 && $linked627n && ( stat $hlfile627n )[3] == 2
              && $hldup627n->[0] == 200 && $slurp627n->($hlfile627n) eq $hlbytes627n
              && $slurp627n->($hllink627n) eq $hlbytes627n,
            '627 seam: an identical carrier over a hardlinked page is idempotent, both names byte for byte whole' )
          or diag "first $hlfirst627n->[0] linked $linked627n dup $hldup627n->[0]";
    }

    my ( undef, $fa627n, $aa627n ) = $editor627n->();
    my ( $ascfirst627n, $ascbody627n ) =
      $post627n->( $aa627n, $carrier627n->( $fa627n->[0], undef, 1 ), 'ordascii627', 'one' );
    my $ascack627n = $ack627n->($ascfirst627n);
    my $ascdup627n = $req627n->( path => $aa627n, method => 'POST', body => $ascbody627n );
    my ($ascnext627n) = $post627n->( $aa627n,
        $carrier627n->( $fa627n->[0], $ascack627n->{revision} // ( '0' x 64 ), 2 ),
        'ordascii627', 'two' );
    ok( $ascfirst627n->[0] == 200 && $ascdup627n->[0] == 200 && $ascnext627n->[0] == 200
          && $slurp627n->( File::Spec->catfile( $root627n, 'ordascii627' ) ) =~ /NFD627-two/,
        '627 ASCII control: the same sequence in ASCII duplicates and advances whole on every leg' )
      or diag "first $ascfirst627n->[0] dup $ascdup627n->[0] next $ascnext627n->[0]";
}


done_testing();

__END__

=head1 NAME

t/1191-issue612-play-after-typing.t - top-bar Play after typing opens the rendered page

=head1 PURPOSE

Pin issue 612: typing in the editor then pressing top-bar Play saves
the typed content exactly once and opens the rendered page, with the
no-edit, blur-first, save-failure, double-Play and keyboard cells
honest, data-play-url read or removed, and the button carrying the
exact title and aria-label "Open the rendered page". The
CodeRabbit Major round adds the route collisions (nested source
and action ids, replaying the submission the real script makes),
ordinary forwarded POSTs staying on the legacy path, and a real
failed write under a file size limit dying with the previous
bookmark intact. The staging round adds a
240-character id saving and migrating, discovery at the rename
moment and after a terminated writer, and the two release timer
paths a second release or fresh keyboard focus must invalidate.
The hostile read round adds the two faults the deferred autosave
left standing: Play pressed while the fired blur autosave stands
unanswered on a slow server posts no second save and still opens
the render, which said plainly may force the autosave onto fetch,
awaited by Play, since a form submit already navigating to the
editor cannot be turned into the render; and a page closing over
an unsaved edit - inside the blur deferral window, over an
abandoned press, or focused again after the focusin cancelled the
timer - leaves the typed edit on disk when the save it sent is
replayed to the real app in its true wire encoding, FormData
multipart included, never in a spelling the server was assumed
to read. The hostile read on that fetch autosave adds: a Save
over an autosaved page bricking the next edit's Play and close,
a blur timer discarded during a held fetch, a duplicate beacon
beside a posted fetch of the same content, an edit typed while
Play waits dropped on close and through a bfcache restore, the
fetch failure paths driven for real (500, rejection, failure
mid-wait, Play again), a blur past the spec's 64KiB keepalive
quota accepted whole, an implicit Enter submit beside no
beacon, and the staging layouts a trailing dot root, a
240-character root basename and an occupied staging name break,
with staging spellings standing as valid ids in discovery.

The hostile read on the one state machine adds the main path
first: blur autosave then Play for team/source and team/edit,
replaying the autosave and the actual destination to the real
app, where the GET met the source and editor matchers and never
the render; and the skill page in two bridged passes, the real
app's own autosave answer handed to the page byte for byte, so
the stale render in silence reds and no honest server or page fix
does. In the vm: a large edit in flight on an ordinary fetch
warned on close, an implicit Enter during a held fetch and while
Play waits saving and navigating exactly once, Save waiting then
Play opening the render as the latest intent, a pre-freeze fetch
settling after a bfcache restore navigating nowhere and nulling
no fresh flight, an edit after a slow Play submit answered for on
close, a 204 and a redirected login page never marked saved, and
Play trying the newer edit when the held save answers 500. The
fetch stub was corrected to answer a genuine save with the real
structured acknowledgement, saved 1 with its id and play_url,
never 200 "ok" and no longer the editor page the route stopped
sending, so a client that requires the ack can pass the old cells. The staging cells add a
writable root under a read-only parent, where every update died,
and a umask open failure leaving no orphan, both POSIX and
skipped as root. A large unposted edit on close is answered by
the implementation's own warning; no cell demands a large
beacon past the quota.

The hostile read on the acknowledged machine adds, in the vm:
Enter during a slow Play navigation posting the same content
again, a newer edit queued behind a flight that answers 500
discarded with the old, and the pagehide fallback without
sendBeacon leaving a small edit on a plain fetch the close
aborts. On the real app, bridged byte for byte like the skill
cell so no acknowledgement spelling is pinned: an autosave whose
instruction never arrived answering the 200 editor, and a
transient no-BOOKMARK edit answered the same with nothing on
disk, neither ever marked saved; a blur autosave saving a CODE
page without executing its side effects; the query marker Play
itself added, derived from its own navigation and never named,
forwarded by no internal bookmark into a missing render and
leaked by no external redirect; and an explicit skill Save that
stores, refuses in words or is not offered, never 200 showing
the new text over an untouched file. The staging cells add the
read-only parent fallback in the scanned tree, at the rename
moment and after a terminated writer, and a crash after the
rename under a stripping umask leaving the page readable and
listed.

The next hostile read adds: the ack never required on the client
(a stale editor 200, the string "0", saved 1 with no id or
play_url after a rename, a numeric play_url bricking Play; a
well-formed wrong id stays unpinned), an unedited or reverted
blur posting nothing, the cumulative keepalive budget across a
held autosave and a closing carrier, empty, garbage and
directory BOOKMARK instructions refused without a 500 or a path,
a cleared editor Played directly answered 4xx in words, the
render marker in an encoded spelling leaking by no external
redirect, a bookmark named as the staging marker (derived from
a terminated writer's orphan, never named here) hiding no tree,
and a 0000 or 0200 page never saved unreadable.

Rulings and flags, deliberately unpinned: preserving a shared
page's mode and group across the staged rename, which wants a
ruling on what a save owes other writers; a root on another
filesystem, where a sibling staging rename answers EXDEV - the
read-only parent already forces the staging home rethink, and no
suite machine hands over two filesystems to stand it on; the
fetch timeout duration, a number for a ruling, not a pin; the
server normalisation echo, where what stands saved differs in
spelling from what was typed and the page judges dirty against
its own snapshot; stale carriers after a rename, a beacon or
fetch for the old name landing after the new, and ordering whole:
carriers can land out of order with no sequence or revision
between them, so an older save can stand over a newer one, which
wants a sequence ruling, not a cell; and a
Windows junction in the staging path, which no POSIX cell can
stand faithfully. Further flags from the same read, each wanting
a ruling or its own ticket rather than a pin here: concurrent
tabs, where no revision stands between two editors and the last
autosave wins over the newer save without a word; a BOOKMARK
rename overwriting the page already standing at the new name; a
directory swapped between the containment check and the rename,
the time-of-check window the path-based writer cannot close
alone; a 0444 bookmark overwritten whole, the rename needing
only its directory; shared modes carried across unbounded, the
old mode and group restored as they stood, setuid, setgid and
world-writable included; a writable file in a read-only
directory, which the direct write saved and no rename can; no
fsync of the staging file or its directory, so a power loss can
strand a rename over unwritten content; EXDEV and long paths
together, the fallback home judged only where a suite can stand
it; and Windows whole, rename over an open or existing target,
mode bits and junctions, which the POSIX cells skip rather than
guess at. Flagged in the latest read, each for a ruling or its
own ticket: a skill page under mode=source and what CODE it may
run there; an instruction standing in the query alone, with no
body behind it; the staging marker created unchecked, so a
failed open leaves discovery nothing to prune by; group widening
where the mode lands and the chown behind it fails unchecked;
staging orphans no sweep ever claims; a hardlinked bookmark,
whose other name the rename leaves stale; and legacy migration
unlinking its own source, which wants its own ticket. Flagged in
the latest round and deliberately not pinned here: the id 0
through the Ajax PageRuntime path, which no ticket owns - unowned,
plainly, no number guessed - and not Play; and the pre-existing CODE shapes standing
behind a fragment, a POST body and an edit GET, none of them a
Play save and each wanting its own ticket rather than a cell
smuggled into this one.
Flagged in the encoding round and deliberately not pinned
here: a provider page with Chinese text dying in the
ActionRunner sha256 on render, pre-existing and no Play save;
CODE stderr coming back mojibake, stdout pinned below;
ajax filenames beyond ASCII, and the path an ajax failure
leaks; the nav data-nav-id mojibake beside the nav body that
stands; the double-encoded static name that answered on the
legacy tolerance and now 404s, wanting a ruling on whether
that tolerance was ever a promise; Save pressed while a Play
waits on the same text, ruled and pinned in the rounds below,
the latest intent winning; a lock-only large flight at the end of a navigation,
where locking alone strands what the flight carried; and
SkillDispatcher line 1353, the same uri_escape over characters
the ajax cells pin, to take the same fix rather than a second
pin spelling the module.

The hostile read after that, red today except its two controls.
Five cells stand TODO by Ryan's ruling of 18 Dec 2026, pre-existing
on master and out of 612 - the non-ASCII editor source, the clean
Play rewrite and the encoded internal bookmarks - for a follow-up
ticket Ryan is to raise; they fail as TODO, never silently green.
Introduced, and pinned red: an ack over a slow form-submit POST
un-believed behind the unconfirmed submitted text, re-blur, revert
exact, queued blur and revert and a large acked text warned over
(223-225, 227-228), the cache twin green beside them, a restore
still forgetting the unconfirmed submit (226); Play again over a
large newer edit consuming the press and stranding it on a blur
away from Play (229, no carrier forbidden at the click, saving
there is honest); Save unable to supersede a waiting Play over the
same text (230, the ruling the flagged list above waited for: the
latest intent wins); a provider page with actions dying wide in
the action digest on a Chinese or emoji query, key or value
(261-263, cafe the green control, and the query face only, not the
pre-existing Chinese provider text above); a saved skill URL and
the request naming the same cafe and Chinese keys in bytes and in
text, both copies standing (265, through the real raw-url
redirect); and acmdx and Ajax in transient CODE, a Chinese
singleton and type dying and a cafe one escaped to a lone %E9
(266-268).

The hostile read on that fix. Cell 268 first stood as a fixture
fault, the tester's own: a BOOKMARK with the transient environment
deleted is a saved page, Ajax rightly demanded a file, and it was
red on master and red in ASCII alike. Transient URLs allowed for
that request alone it stands green, and the saved-file shape it
never tested stands beside it, red: the URL escaped whole, the
singleton cleanup name mojibake under a Wide character runtime
error naming a module line (269). The same undecoded capture:
plain CODE printing Chinese and cafe came back mojibake under that
error, a page master answered clean (270), and a saved handler
whose code carries Chinese took the wide death on the way to disk,
absolute path in the page (271). Client, introduced by the ack
outranking the submit and by the deferred press: the ack cleared
the submitted text whole, so a submit landing after the ack, disk
back at the submitted text, left the cache restore doubting
nothing - Play with no new input a bare GET over it, a blur and a
close carrying nothing (231-232, the late submit bridged in its
own captured fields, so the disk is the real app's doing); and a
large edit deferred by Play again with no timer standing,
unfocused with relatedTarget null so no blur away from Play ever
comes (233), or behind a held flight whose ack drained only what
was queued, never what was deferred (234). Seven reds, all seven
new, everything standing green. Flagged, deliberately not pinned:
the raw ordering race itself - a slow submit and a newer fetch or
beacon landing in either order on the wire, with no sequence,
revision or lock between carriers for the server to judge by.
That wants a server sequence or lock ruling, not a cell; 231-232
pin only what the client owes without one, that a restored page
never believes an ack confirmed a carrier nobody answered.

=head1 REAL ACK, WHAT IS REAL AND WHAT IS STUBBED

Maya's second-tester NOT PASS stood: the driver synthesised the
successful acknowledgement (saved 1, an id regexed out of the
instruction, an invented pin612-render-destination) and invented
the main page's form action beside it. All of that is removed.
Real now: the editor script bytes from the served page, the form
action, data-play-url and inputs off that page, the app, every
successful acknowledgement, and the disk. Each fetch or beacon
the script makes is handed in its exact wire bytes over a loopback
socket to the same fixture served in this process while node
runs as an open3 child beside it (t/246, no direct process
duplication) - same app object,
same home - and the app's own status, content type and body come
back, redirects followed as a browser follows them. A held fetch
is held before the bridge; released, it is answered for real.
Form submits are navigations, not bridged live; capture cells
replay them whole to the same app. Stubbed, plainly: the DOM (one
editor block carrying the instruction text, block loading lines
removed, no layout, focus or rendering), the virtual clock, and
the 64KiB cumulative keepalive quota model. Browser automation
never ships and no jsdom dependency is added, so a real browser's
focus, bfcache and beacon timing remain unproven here. Synthetic
answers survive as fault injection only, never a success path:
500, network rejection, abort, 204, a redirected login, a stale
editor 200, saved "0", a bare saved flag, a numeric play_url, and
the bridge's one mutation, an instruction field lost on the way,
which the real app then answers itself, and the
stored-then-aborted answer, where the exact bytes are bridged and
the real app stores them whole before the fetch rejects, the lost
acknowledgement on the wire, the stored-then-500 beside it, the
same bridged write answered 500 past the rename, a 409
refusal with nothing stored as its control, the same bridged
write answered at a 404 a 302 led to, and a well-formed
acknowledgement naming a different page whole with nothing
stored. The skill 409 is the real
app's. No stub computes a play_url, composes an instruction or
decides saved; accepted on a bridged record reports only that the
server answered 2xx. Converted cells all stayed green, so none
was proven vacuous by the bridge - but the main batch shares one
pin612 page in sequence, as visits would, and its stub block
starts from fixture text, not the disk bytes.

New Play-scope pins this round, red today except where said:
revert during an in-flight autosave resurrected on close, loaded
and saved halves (84-85); a bfcache restore forgetting the held
keepalive quota share (86); implicit Enter unedited and reverted
posting the edit form (87-88); a warned close cancelled never
queueing the newer edit (89); semicolon marker strip in both
orders (153-154); BOOKMARK 0 acked under the old name (180). A
cleared BOOKMARK answering no 500 or leak (179) is green today.
Latest round, red today, every fault proven before it was pinned:
a BOOKMARK under a standing page file and an overlong component
dying instead of refusing (181-182); an ordinary semicolon value
split with no marker present (183) and beside an ampersand marker
(188); a bfcache revert Played bare over the newer text the
discarded answer stored (184); a queued revert dropped when the
flight was stored and its answer lost (185); a pagehide beacon
uncounted against the quota, the next close unwarned and both
carriers refused (186); implicit Enter after a restore from Play
submitting the render mode still standing (187); and the semicolon
marker through an internal bookmark to an external one, both
orders (189-190). The round after, red today except the two
controls, every fault proven before it was pinned: a total path
past the filesystem limit in legal components dying with the
absolute path, autosave and Play (191-192); an ordinary semicolon
value whole through an internal bookmark, the control (193); a
dead ack play_url, a newline BOOKMARK answering 404 at the
destination and %2F and %2e%2e answering 400, followed as
PATH_INFO decoded once (194-196); a NUL id overwriting the
standing page a under a lying ack (197); a revert typed back
while the Play submit navigates slowly, closed in silence (198,
the disk not judged, the submit and a closing carrier race on
the wire); a 5xx read as an explicit refusal, the stored-then-500
revert Played bare and dropped on close (199-200), the 4xx
refusal control green beside it (201); an unedited skill page
Played, restored and blurred alerting Save failed over the real
409 (202); and a semicolon marker between two ordinary parameters
through an internal bookmark swallowing the second (203). The
next round, red today except the two controls, every fault
proven before it was pinned: an edit the page itself makes,
ddAddSection and the Tab insert, no input event anywhere,
closed while focused in silence behind the dirty gate (204-205,
the composed text asserted different from what loaded, so
neither can pass on an edit that never happened); a warned close
cancelled while a slow Play navigation stands, the large newer
edit saving nothing and no closing carrier ever able to take it
(206); Enter over a newer edit during that navigation posting a
second submit in render mode (207); a write stored whole and
answered at a 404 a 302 led to read as an explicit refusal, the
revert dropped and Played bare over the stored text (208); a
well-formed acknowledgement naming a different page, id and
play_url alike, accepted as saved and opened (209, the wrong-id
ack an earlier round left unpinned, pinned now), the real ack
for the page asked green beside it (210); an empty semicolon
segment, filter=a;;b, dropped by the marker strip in either
order (211-212), whole with no marker in it as the control
(219); a Chinese and a U+0100 BOOKMARK acked under mojibake,
their play_urls dying on the wide character when followed as
PATH_INFO percent-decoded once and read as UTF-8 (213-214); a
cafe Latin-1 BOOKMARK acked mojibake (215) whose editor
data-play-url carries a lone Latin-1 byte no UTF-8 path can
spell (216); and the double-encoded %252F612 and a%2500b acked
then answered 400 at the destination (217-218). The DOM stub
gained descendant class lookup and a dynamic block list so a
block the real script creates stands in the page; the Tab cell
calls ddInsertBlockAfter as the editor keydown calls it, the
stub block carrying no keydown wiring of its own.

Deliberately unpinned this round, named so none is lost, each
wanting its own cell or machine rather than a guess here:
Windows reserved device names, trailing dot and space, and
alternate data stream colons in a BOOKMARK, POSIX proving
nothing about any of them and a Windows proof wanted; a total
path at the 1024 byte boundary, bytes and not characters, a
multibyte id inside a character count and past a byte one; an
action intent stuck standing, a pointerdown whose pointerup and
pointercancel never arrive; keepalive quota bytes never released
in the page's lifetime once a beacon has held them, a long-lived
page closing over later edits beside a share long since sent;
and a fetch that throws synchronously instead of rejecting,
where every guard below it was written for a promise. Windows
and storage excess stay out of this file's cells, as ruled.

The slow GET and non-ASCII round, 213-219 and 227-235, every
fault proven before it was pinned: a revert to the submitted
text after a newer edit was acked over a slow Play GET closed
in silence over the newer disk (213); that acked newer text
unsaved for ever, three carriers for Enter again and close
(214); a large newer edit during that navigation, blurred
only or Saved by click, leaving nothing while the page stands
(215-216); duplicate modern BOOKMARK headers, server last and
page first, a stored save alerted and beaconed again (217); a
clean Save posting a canonical rewrite that drops an unknown
section nobody touched (218); the marker in the middle of
filter=a;marker;;b breaking the value and spelling a spurious
parameter (219); Chinese and cafe NFC BOOKMARKs refused 400
(227-228) and the same names standing on disk unlisted and
refused (229-230); STASH double-encoded on the legacy second
save and the JSON first (231-232); Chinese Play content
mojibake through the real Dancer2 response encode (233, the
repository PSGI harness, PATH_INFO percent-decoded once as
unflagged bytes as Starman hands it over); a cafe action id
refused before dispatch (234, latent behind the non-ASCII
refusal - lifting the refusal alone leaves the bytes unmatched
against the action named); and a standing Chinese nav fragment
killing an unrelated ASCII page (235). The non-ASCII cells
tighten the disjunctive ones at 220-223 deliberately: refusal
in words passed there and is a failure here, because non-ASCII
ids must work; the old cells stand for the double-encoded
spellings beside them, and every new path is unflagged UTF-8
PATH_INFO bytes, never the decoded characters the earlier
cells handed over.

The encoding fallout round, every fault proven before it was
pinned and red today, the rest of the file green: a clean Play
posting the canonical rewrite the clean Save was forbidden
(219); a bfcache restore forgetting the ack a bare GET stood
on, blur and close posting the acked text again (220); a large
newer edit during a slow form-submit POST, blurred or Saved,
stranded behind the submitted text (221-222, the POST twins of
215-216); ddSource mojibake, one typed character re-saving the
corruption and a Chinese id forking a mojibake page (240-241);
a transient Chinese and emoji instruction dying in the token
gzip and a cafe token holding a lone Latin-1 byte (242-244); a
saved ajax file dying escaping a Chinese query, GET and POST
(245-246); an internal bookmark to an encoded Chinese or space
id opening a blank editor (247-248); and a helper password
stored as UTF-8 bytes locked out or dying, an unknown user
with one dying too (249-251). The cafe action cell above was
the tester's own fault, a repo config in a home with no project
root and no providers read; it stands in the global config
root now (238) and greens.

Deliberately unpinned this round, flagged so none is lost:
standing Latin-1, CP1252 and %00 files, which want a ruling on
what a name no UTF-8 path can spell is owed before a cell can
judge it; token CODE parameters leaking where a transient
token is echoed; ajax paths carrying Chinese or %252F; the
login redirect over a non-ASCII destination; Windows and
macOS filesystem naming, normalisation included, no POSIX cell
proving either; keepalive quota decay over a long-lived page;
and wire ordering whole, carriers landing out of order with no
sequence between them, which wants the sequence ruling named
above rather than a guess here.

=head1 THE DOUBT OUTSIDE THE CACHE, AND TEXT VERSUS BYTES IN CODE

The round after the cache doubt and the CODE text handles. Client,
each probed before it was pinned: a submit landing after the ack
over it with no cache anywhere, Play again and a close losing the
acked text in silence, the doubt judged only at a restore; a
revert to the submitted text exact beside a held keepalive flight,
and beside a flight stored whole and answered 500, both closed
with no warning and no carrier; a small edit deferred behind a
held flight that its ack never drains, no blur coming; and Play
over a large newer edit during a slow Save submit, the text acked
and nothing rendered. The held-flight disk is not judged, the
flight and a closing carrier racing on the wire; the lost-answer
twin is deterministic and its disk is.

Flagged only, and why. A large non-keepalive flight racing a
closing page: this harness cannot see a browser aborting an
ordinary fetch at unload, so a cell would judge the stub, not the
product. A queued drain suppressed where the standing text is the
failed flight's own, a newer edit queued and then reverted to the
flight text exact before its failure lands: the failure is
alerted, the text stands unsaved for a blur, a closing carrier or
a warning to answer for, and an automatic retry of a save just
shown failed is not owed, so no cell demands one. The grown-large
twin of the small deferred cell, a small edit deferred and then
typed large with focus back in the editor, is not pinned either:
text still being typed, unblurred, is no autosave's to take yet.

Server: a transient streamed Ajax chunk flagged wide, no socket
syswrite able to take it, cafe a lone Latin-1 byte; the saved
child printing decoded parameters to a byte handle, the Wide
character warning in the body; a plain syswrite in CODE fatal on
the encoding handle, later blocks never running; j() JSON bytes
and raw UTF-8 bytes double-encoded; and a subprocess printing
valid Chinese beside one invalid byte, the valid half mojibake on
the join. The tension stands in the cells themselves and is said
plainly: Chinese text printed clean, j() bytes encoded once, raw
bytes whole and syswrite working cannot all be answered by one
text handle or one byte handle. What answers all four is tied or
flag-aware; which shape is the developer's, and no cell names it.

=head1 THE PENDING RENDER, THE DOUBT IN EVERY FACE, THE TIED CONTRACT

The round after the doubt outside the cache. Client, ten cells:
a lost answer (a write stored whole and answered 500, the text
blurred again and acked, the slow submit landing after it)
forgot the submitted text without doubting it, Play and a close
silent over the late submit; the doubt honoured by Play alone,
Save and a close, small and large, losing the acked text with no
carrier and no warning, Save judged rendering nothing; Play over
a slow Save with a small edit and no flight, deferred with no
pending render, a blur away acking and navigating nowhere; a
pending render only for unsaved or doubted text, an acked press
silent over a slow bare GET and again where the doubt named the
standing text itself; a cleared editor falling through the force
fallback, no fetch and no alert, its stranded render fired by a
later ordinary blur; the queued drain's early return bypassing
the failure clear, the queued text rendering after the alert -
pinned on the standing comment that a failure renders nothing
and strands no intent, however arguable a render over the queued
text looks; and Enter never superseding a pending render as Save
does.

Server, eleven cells, captured CODE and the saved Ajax child
only: say's newline and both separators dropped by PRINT, CODE
and the saved twin; Capture::Tiny capture_stdout fatal with no
OPEN (plain capture stood, so capture_stdout is the shape
pinned); an overloaded object stringifying to Chinese dead wide
with a path leaked; binmode UTF-16LE and :crlf swallowed in
silence, judged as a disjunction, the layer's own bytes or a
visible refusal; seek and eof probes dead; printf under no
warnings warning from the handle file itself, path and all; a
daemon closing both standard handles and sleeping, its stream
held by a close that did nothing; a nonblocking syswrite
claiming the whole buffer over a partial pipe write, the claim
judged against the bytes on the wire so a retry loop passes the
same way; and fileno naming a close-on-exec dup no subprocess
inherits. The POSIX faces, background spawn, fcntl and descriptor
inheritance, skip on Windows.

Flagged only, no cell: the transient streamed handle's faces of
the tied contract, pre-existing and not this round's; the minor
handle faces and performance of the tied shape; and reserved
parameter names beside the autosave fields. None is pinned here
and none should be read as standing green.

=head1 THE LOCK THAT LOCKED ONE CLASS, OPEN IN SCALAR CONTEXT

The hostile read on the locked navigation. The harness itself was
half the fault: its stub spelled a TITLE inside an
instruction-block-editor and removed the served load lines, so
locked answered true over a field no served page carries while
the real title input took typing whole, and every locked
disjunction behind it was vacuous exactly where it mattered. The
real-blocks cells (250-258) keep the served ddSource and
ddLoadBlocks lines and no stub block, the script building and
wiring its own title input, title area, bookmark and HTML
editors, and locked is judged over every editable field. A lock
over every field passes each honestly, and so does a machine that
answers the typing right; Tab and the rail are judged only where
a lock stands at all. Red today, all nine: the title input and
the title area unlocked beside locked editors (250-251); Tab in a
locked editor minting a fresh unlocked block, keydown firing on a
read-only field in every browser (252); the rail HEAD link adding
an unlocked section while locked (253); Play over a held Save
flight of the standing text dropped, the posted text not unsaved
(254); the acked arm opening a bare GET over an unacked flight,
disk still holding the older page (255, judged while the flight
stands held, not after); Enter silent over a doubted ack where
Play and Save re-carry (256); a small deferred Play stranded with
no timer and no blur ever coming (257); and the stale pending
render firing on an ordinary blur after the form was refocused
and editing resumed (258, fetches held over the press so a press
that posts at once is judged at the same moment). Cell 65 is
rejudged, not new: it once demanded the one navigation after
Enter while Play waited, and that navigation is the fault - Enter
supersedes a waiting Play exactly as Save does, so no navigation
follows at all.

Flagged for a ruling, deliberately no cell: a navigation the user
stops. The lock stands from the moment the page navigates and
only a cache restore lifts it, so a stopped or aborted navigation
leaves a read-only editor for good, and no event a browser
guarantees names that stop - pinning an invented one would prove
the stub, not the browser. That wants a ruling, a watchdog that
lifts the lock where the page still stands past a bound or the
brick accepted in words, before any cell can be honest.

Server, the tied handle's OPEN and its neighbours (313-325, saved
Ajax children, POSIX faces skipping on Windows, alarms where a
fault hangs so the cell reds instead of the suite, and the child
holding a dup of the stream until its verdict stands so a parent
tidying a finished stream races nothing). OPEN handed its
arguments to open in scalar context, so a three-argument open
opened the count: a file, append, dup, scalar reference and an
encoding layer all broken (313-317, the encoding demanded whole
as a real handle spells it, a refusal for a count being no
honest refusal), and no pipe pid ever answered (318). A pipe
close waited on a child whose write end the standard descriptor
still held (319); a daemon redirecting both handles to /dev/null
held the stream pipes through the old dup (320); a second close
killed a descriptor since reused by a file (321); the read faces
died naming the tied internals (322); syswrite wrote a negative
length and swallowed an offset past the string beside a warning
naming the handle file, its honest offsets the control in the
same cell (323); a wide syswrite claimed six bytes for two
characters, judged as refusal whole or the characters exact
claiming what it consumed (324); and printf joined flagged text
and raw bytes in sprintf first, the bytes mojibake (325).
Flagged low, no cell: the rest of the binmode table - raw, bytes,
utf8, unix, perlio, pop and encoding(UTF-8) alone and stacked,
an invalid layer, and binmode with no layer at all. The two
re-spelling layers stand pinned above; the table is bookkeeping
beside them and none of it should be read as standing green.

The regressions beside them (326-333), red today: a handler
literal concatenated with a decoded parameter upgraded to
mojibake, saved and token alike (326-327); dd_render hijacking an
ordinary edit and source into a 404 for a nested id nobody named,
the marker naming a nested render only where that page stands
(328-329); a skill raw URL forwarding the editor marker outside
(330); an action id of 0 falsy and answered 404 (331); and
standing pages spelled a%0A and a%7F, percent literal in the file
name, vanished under a second decode, unlisted and 400 at both
faces (332-333). Nothing in this round was infeasible to pin
except the stopped navigation above, flagged for its ruling
rather than pinned against an event no browser guarantees.

The capture ruling and the round after it. Ryan ruled on 18 Dec
2026 that CODE capture goes back to master, the tied flag-aware
handle out whole, the captured streams decoded to text and
nothing more. The eleven capture cells that ruling leaves red
stand TODO under it, failing as TODO and never silently green,
for the follow-up on non-ASCII CODE and Ajax capture: the
saved-file Ajax cleanup name and plain CODE Chinese and cafe
(293-294), the transient and saved child streamed parameters
(296-297), the overloaded object (305), seek and eof probes on
STDOUT (308), the scalar-reference and encoding-layer opens
(316-317), and printf over flagged text beside raw bytes with
the handler literal twins (325-327). No cell was deleted and no
assertion weakened; the green handle neighbours beside them
stand judged as they were.

Pinned red in the same round, the faults the marker and lock
fixes introduced (334-340, the login cells after them): a skill
shipping index, edit and source dashboards, where dd_render
named a nested render only where a saved page stands and a skill
page is no saved page, so Play from the real editor of the edit
or source dashboard, its own data-play-url carrying the marker
the script appends, answered the index editor or the index
source (334-335), the twin skill shipping neither opening its
ordinary editor and source under the same marker as the controls
(336-337); a skill raw URL whose whole saved query is the editor
marker, plain and with its first letter percent-encoded as %64,
leaking the marker outside because stripping it left nothing
merged and an empty merge left the saved query untouched
(338-339, 302 to the bare target demanded); and Tab on a locked
editor and a locked title, the mint refused behind a
preventDefault already taken, a focus trap no keyboard leaves
(340, defaultPrevented recorded on both fields, judged only
where a lock stands).

Rulings still owed, deliberately not pinned here: binary and
Latin-1 CODE output under the capture decode now standing, where
bytes that are no UTF-8 come back as the replacement character -
what a page printing binary or Latin-1 is owed, the bytes whole,
a refusal in words or the replacement accepted, wants its ruling
before a cell can judge it, and it travels with the non-ASCII
capture follow-up above; the stopped navigation flagged above,
a lock only a cache restore lifts and no event a browser
guarantees naming the stop; and the standing %00 files flagged
above with the Latin-1 and CP1252 names, what a name no UTF-8
path can spell is owed. None of the three is pinned against a
guess in this file.

The next hostile round, the faults the marker and lock fixes
introduced again (341-352, the login cells after them). Play
over a slow or hung Save of the same text, no new input, the
editor locked over the navigation: the submitted mode stands
nowhere, an edit submit and a render submit look alike, the
standing text is not unsaved, and the press was dropped whole -
no render, no pending render, no feedback (341, red). Implicit
Enter is the same edit submit by another key (342, red). A
render submit or a navigation standing over that text on disk
is demanded, the hung first submit never replayed, so a bare
navigation over the old page passes nothing; the mechanism, a
recorded mode, a re-carry with a pending render or a second
render submit, is the developer's. Play again over a slow Play
is the control: the render already stands and no duplicate
carrier of any kind is posted (343). The skill raw-URL merge
split on the ampersand alone, so a semicolon marker took the
ordinary pair beside it down or leaked inside its value:
saved dd_render=1;a=1 and a=1;dd_render=1, incoming
dd_render=1;extra=2 and extra=2;dd_render=1, and a saved
autosave token beside a=1 the same way (344-348, red, the
ordinary pair whole and no marker or token in the unescaped
Location). And a saved raw or internal bookmark named edit or
source is no editable page for the standing guard to find, so
dd_render answered a blank editor or a 404 where the skill
twin redirects whole: external edit and source and an internal
edit forwarded through its target (349-351, red, 302 whole,
every ordinary pair kept, the marker gone), the plain saved
raw bookmark the control (352) and the ordinary editor and
source under the same marker, no nested page standing, pinned
above. The two daemon cells were hardened in the same round,
nothing weakened: a daemon sleeping 6 judged by an elapsed
bound under 3 seconds, child startup included, could red under
load a stream that ended right, so the daemon sleeps 30, the
worker names its pid, and the answer is judged standing while
the daemon still lives - a pipe it holds can only answer once
it is dead, however slow the box.

Flagged, deliberately not pinned here: the stopped or hung
navigation brick, its ruling still owed - the probe evidence,
plainly, is that no unlock stands except a persisted pageshow,
and pagehide over the brick is silent, so a navigation that
never lands and never restores leaves the editor locked with
nothing said; what a stop is owed, and which event may name it,
wants the ruling before a cell can judge it, and 341-342 judge
the Play press over that navigation, never the brick itself.
Beside it the guard gaps at the other faces of the same marker:
a provider page named edit or source, and a skill page reached
through its bookmarks/ alias, neither found by the standing
guard the way 349-351 are not, flagged for the fix to judge
whole rather than pinned face by face here. A bare ? on a raw
target lost in the merge. A fragment beside incoming
parameters on a raw target, pre-existing on master and no
fault of this branch. And t/41 stands dead on master, named so
no proof reads its silence as a pass.

The round after the submitted mode (353-378, the login cells
after them, Play scope every one). A skill editor typed, Save
standing slow or hung, Play on the same text and Play again
(353, red): the re-carry is an autosave the real app refuses
409 for a skill page, bridged live, the alert stood, the editor
stayed locked and the retry met the same 409, nothing rendered
ever. A render submit the real app answers with the typed
marker and no editor form, or a navigation answering the same,
is demanded; the hung submit is never replayed. The alert
caveat, plainly: the vm records an alert and never blocks on
it as a browser does, so the cell judges the render alone,
neither demanding an alert nor refusing one - a fix that alerts
and then renders passes, an alert standing in place of the
render does not. Play pressed straight away on the same typed
skill editor renders it whole (354, the control). A re-carry
refused 4xx, the labelled 409 injection spent on the Play press
alone and everything after answered for real: Save again must
carry the text to disk and a close must carry it or warn, over
a slow Save and a slow implicit Enter alike (355-358, red,
nothing on disk, no carrier, no warning). Server: the bookmarks
alias stripped in any position, so a dashboard literally named
bookmarks under a team folder, edit and source beside it, lost
its editor and source under dd_render to a 404 (359-360, red),
the true alias with bookmarks leading rendering the nested edit
page and a top-level literal bookmarks editor opening whole as
the controls (361-362); a disabled nested skill sharing a
prefix with a shipping edit dashboard 404ing that dashboard's
own Play, its real data-play-url carrying the marker (363, red),
the twin with no nested skill rendering whole (364) - an enabled
nested skill of that name is a skill in its own right and
shadows the folder honestly, so it is no control here; a POST
body left unstripped where a query is stripped, skill raw,
saved internal and saved external, extra=2 with the autosave
token behind a semicolon and the marker first with extra=2
behind it (365-370, red, 302 with extra=2 its own pair and no
marker or token in the unescaped Location demanded), the
ampersand body on all three faces the control (371); and the
same semicolon orders in the runtime state of a parsed saved
page, a transient page and a config provider page wired as
production wires it, each echoing extra through its template
(372-377, red, the token riding inside the value or the pair
gone, extra=2 whole and no token demanded), the skill page in
both orders the green control (378).

Flagged, deliberately not pinned here: CODE params() under the
same semicolon marker, another face of the runtime state above,
left unpinned under the ruling that keeps CODE capture and its
neighbours out of this file's new cells - 372-378 judge the
template echo a page author writes, and what params() is owed
travels with that follow-up, not guessed at here.

The stopped or hung navigation, the brick flagged for a ruling
above and ruled now (379-386, the login cells after them). The
lock stands from the moment the page navigates and the one unlock
is a persisted pageshow, so Esc or Stop on a slow CODE Play, a
hung Save or a stopped bare GET leaves a read-only editor for
good: Play and Save silent over the submitted text, a close
unwarned with no carrier, text whose POST never stored lost in
silence. No event a browser guarantees names a stop, so none is
pinned and only time passes, the vm clock driving timeouts,
intervals, Date and performance alike, with a benign focus and
visibility change at the end of the hold. A typed Play about five
seconds old and Play again is the green control (379): no
duplicate carrier, no second navigation. After ten virtual
minutes, well past the thirty seconds the fetch abort treats as
unanswered, red today all seven: a typed Play closed, Played
again, and typed fresh and Saved (380-382); a typed Save closed
and Saved again (383-384); Play over an untouched page and Play
over acked text, today a bare GET with no submit standing, each
then typed and Saved (385-386). Judged outcome only: every
editable field typeable again, the doubted state in words where
text stands unconfirmed, an alert or visible text and never a
spelling, no carrier or navigation unasked inside the hold, a
close warning or re-carrying the doubted text to the real disk,
and an explicit press retrying it whole. The bound between five
seconds and ten minutes, and the mechanism keeping it, are the
developer's. The stopped first navigation is never replayed.
Typing after the hold is attempted only where the fields stand
typeable, as a browser allows it.

=head1 PLAY VERSUS STORAGE INVENTORY, NOTHING DELETED

Test numbers after this rebuild, 219 cells, then 235 with the
slow GET and non-ASCII round above (its client cells stand at
213-219, so the unicode cells named 213-219 in the earlier
round now stand at 220-226). Play scope: 1-105
(editor, state machine, ack fault injection, routes, ordinary
POSTs), 120-128 (closing carriers), 137-158 (main path, skill,
answer, code, marker, real rename), 172-175 (save refusals, the
borderline group - server half of the save, kept with Play here),
179-180 (falsy id), 181-190 (latest round: the two refusals
borderline with 172-175, the rest Play and its marker), 191-203
(the round after: the total path, dead ack and NUL refusals
borderline the same way, the rest Play, its marker and the skill
blur), 204-219 (the next round: the programmatic edit,
navigation, redirected 4xx, wrong-id ack and empty segment
cells Play scope, the unicode, cafe and double-encoded ack
refusals borderline the same way). Storage
excess: 106-119 (failed write, 240
character staging and migration, discovery at rename, terminated
writer, staging spellings), 129-136 (trailing dot root, long root
basename, occupied staging name), 159-171 (read-only parent,
staging open failure and orphans, fallback discovery, stripping
umask modes, unreadable pages; POSIX cells skipped as root),
176-178 (staging marker bookmark, 0000 and 0200 modes). Separable
yes: the storage blocks stand their own roots, stores and child
processes and share only the file's tempdir home, the first
fixture app and store (failed write), and small instruction
helpers each block already redefines. No cell is deleted in this
round: the product PageStore changes stand, and deleting pins
before the split is ruled would leave them untested.

Follow-up ticket sketch, storage atomicity: move 106-119, 129-136,
159-171 and 176-178 whole to their own test under a PageStore
ticket, and pin there what this round names only - a staging
marker under umask 0777 left unreadable - a BOOKMARK under a flat
file and overlong components are pinned here now, 181-182, and
travel with the split - beside the existing failed write, staging
home, discovery, marker,
modes, read-only parent and umask cells, with the EXDEV and
Windows flags above carried over unpinned.

=head1 THE DOUBT IN EVERY MEETING, THE ACK NAMES THE PARSED PAGE

The gate round on the fix for the session, ack and watchdog round,
cells 450-466, each probed live in this harness before it was
pinned. The doubted hung submit was honoured by an explicit Play or
Save alone. Closing over it, small and past the 64KiB quota alike,
sent no beacon, no fetch and no warning; implicit Enter was silence;
a re-carry refused 409 cleared the doubt before its outcome was
known, and Play then opened a bare render over A; a re-carry held
unanswered across a bfcache restore was reset whole by the restore,
Play rendering A bare with no alert; and C typed over a held Play
re-carry, Play pressed again, was dropped by the early return when
the B flight answered 500, tried zero times against the standing
invariant that a newer edit is tried once. The 500 twin of the 409
cell stands as the green control: Play carries B whole and one
render opens. A passive blur meeting the doubt is not pinned
separately; the explicit and closing faces are the ones a user
loses text by.

The acknowledgement was believed on a substring of the instruction
or on the route, never on the page the one parser names, so a
spoofed ack with the nonce off the wire and nothing stored was
believed and navigated to naming a word of the TITLE, a page the
HTML merely links to, the stale route itself under a rename, the
first of two BOOKMARKs where the parser names the second, and the
invalid percent spelling %2F% carried in the HTML. The victim
pages stand real on disk first, %2F% alone having no victim to
stand, the server refusing that id whole. Away from the spoof, the
same validator rejected spellings the server stores and acks
correct - a BOOKMARK of /app/ackapp612, a%2Fb612 and a%5Cb612 under
their own spellings, and a literal backslash, the Windows spelling,
judged as the honest disjunction, believed whole or refused in
words once. And a NEL before the first modern BOOKMARK header made
the parser see no BOOKMARK at all, the host overwritten whole under
an ack believed in silence; believed at the named page with the
host whole, or refused in words once, are the only answers pinned.

The caveat, plainly: a wire spoofer acking the correct id, the one
the parser truly names, with the nonce read off the wire and
nothing stored, is undetectable from the client as it stands, and
no cell here pretends otherwise. What the pins demand is narrower
and owed: never another page, and never a stale one. Answering
that wants a server-bound signal or true matching against the
parsed page; which shape is the developer's, and no cell names a
mechanism, a signal spelling or a parser.

Residual, named and not pinned: the ordering twin, a doubt
re-carry acked whole and the doubted submit landing after that
success too. Carriers landing out of order with no revision between
them wants the sequence ruling named in RESIDUALS, not a guess
here; the cells above land the late submit once, before the meeting
under test, where the answer is owed whatever the ruling.


=head1 THE NONCE GATE, THE DOUBT LEAVING BY ITS OWN DOOR

The gate round on the answered-nonce fix, cells 467-481, each
staged live in this harness before it was pinned. The doubt
honoured by every close poisoned the page's own navigation: a
large doubted B re-carried by Play and acked, the render opening,
was warned by beforeunload as a large unsaved edit and posted
again on the way out, and a small doubt under a fresh large C
submitted by Save warned and duplicated beside the submit carrying
C itself (467-468). The close with no navigation standing, warned
or carried above, is the control: the doubt is owed a close, never
the editor's own leaving.

The pool the editor loads with is spent by failure: 260 distinct
edits answered 500, no genuine answer riding a fresh nonce back,
and the first genuine save after it was alerted over, and again on
the reblur, a false failure for good (470, three failures the green
control at 469). A restart is the same false failure by another
door: an editor loaded before it, a second app over the same home
answering, the disk at the typed text and a generic Save failed
the only words (472, the standing app the control at 471).
Believed with no false failure, or a reload named in words, are
the only answers pinned; how the editor comes by a nonce it can be
answered on is the developer's.

The answer was an oracle. The challenge read off the wire, put to
the real app with no instruction at all, came back answered in the
400, and that answer forged a saved acknowledgement naming another
page whole, Play navigating to it with nothing stored (473). And a
genuine answer stapled to /app/../logout was navigated to whole,
a browser normalising it out of /app/ (474): a proved answer is
never a proved destination. The threat note, plainly: the answers
stand in the editor HTML itself, so whoever can read that page -
a cross-site script, a leaked editor, anyone the session already
lets in - holds every answer the pool carries. The nonce proves
the ack against a reader of the wire alone, never against a reader
of the page, and no cell here pretends otherwise; what that wider
threat is owed is Hugo's ruling, named in RESIDUALS.

The parser repair walked one header only: a NEL, a FEFF, plain
spaces or a zero-width space before the second modern header,
TITLE first, hid the BOOKMARK and overwrote the host in silence
(475-478), a zero-width space before the first ate the title (479),
and the counter stands green at 480 - equals signs inside HTML and
CODE, mid-line, indented and quoted, whole in the parsed bodies.
And the placeholder was substituted over the served page whole, so
the literal words in a page of their own came back eaten on reload
(481).

Residuals named here and not pinned: the stale owed text frozen
into the back-forward cache and restored after the disk moved on,
another tab above all, where re-carrying what was owed at the
freeze can overwrite what is newer - that wants the sequence
ruling, not a guess; and implicit Enter while a navigation stands
over a doubt, the one meeting of Enter, doubt and a standing
navigation nobody has staged, the explicit and closing faces being
the ones a user loses text by first.

=head1 THE REFILL GATE, THE UNBOUND ANSWER

The gate round on the refill fix, cells 475-480 and 488-489,
each staged live in this harness before it was pinned, red on
the head that carried the fix and nothing standing moved. A
well-formed answer under a random token no pool holds was read
as a restart, the refill it triggered believed on shape alone,
and the retry a proxy forged from its own pair navigated Play
to another real page with nothing stored and no alert (475).
The genuine pool was no better bound: the answer answers the
bare challenge alone, so one valid throwaway save the real app
stored gave it up, and a swapped id and destination to another
valid page rode it whole (476). The threat note above stands
with both: the answers are in the editor HTML, and these cells
judge a reader of the wire, never a reader of the page.

The refill itself stood outside every guard the autosave
keeps. A 401 met at the refill, Play standing over the flight,
alerted and then machine-submitted the edit in render mode into
the login page, the session never marked expired (477). A hung
refill under a large edit answered nothing at ninety seconds,
no bound, no words, no carrier (478). A render parked behind a
refill answered 500 stayed parked, and a plain blur once the
server stood again opened it unasked (479). And a refill in
flight was registered nowhere, no promise and no posted text
standing, so Play form-submitted beside it and the retry
force-posted the same text, two carriers of one press (480).
Outcome only throughout: believed whole, a reload named in
words or a shown failure pass where the standing cells allow
them, and 480 allows the shown failure too, so refusing an
unproven refill outright is never redded for the duplicate it
also prevents.

The indented header, adjudicated plainly. The standing cells
pin spaces, a NEL, a FEFF and a zero-width space before a valid
second BOOKMARK recognised, the host overwritten otherwise, so
an indented valid header inside an HTML or CODE example
splitting or truncating that example is the same rule seen from
the other side and is not pinned against them. The trade-off
is a ruling wanted, in RESIDUALS: the indentation escape is
gone, existing pages carrying indented valid headers re-parse
under it, and only a format ruling - an escape, a fence, a
header shape content cannot wear by accident - settles which
reading a page is owed. The one face no standing cell
contradicts is pinned: a duplicate HTML header wiping the first
half in silence under a 200 (488), both halves standing or the
save refused in words. And the placeholder repair walked one
word only: the form action substitution still runs over the
loaded source, so the literal in a page came back as a route
and the next save stored the corruption (489, every template
placeholder judged in the text the editor loads and on disk
saved back).

=head1 THE SAME-ORIGIN ACK TRUSTED, RYAN RULING 18 DEC 2026

Ryan ruled on 18 Dec 2026: the same-origin acknowledgement is
trusted, shape and destination validation only, and the HMAC
and the refill are out whole. Ack spoofing and binding go to a
Hugo security ticket Ryan is to raise; no number is guessed
here, and the acknowledgement content-type gap named in
RESIDUALS - JSON parsed whatever the answer calls itself -
belongs to that same ticket, issue 630, whose content-type
cells stand in the last block of this file. This section
is the true gate after the ruling; the nonce and refill rounds above are the
history of their day. No cell is deleted and no skip count
moves: the file stands at 489 cells, 27 of them TODO.

TODO under the ruling, eleven cells exactly, each naming the
Hugo security ticket in its TODO words: 209, the well-formed
acknowledgement naming a different page; 428, another page
whole with no expected id standing, the first case of its loop
only; 461-465, the substring and spoof loop whole, a TITLE
word, an HTML link, the stale route under a rename, the first
of two BOOKMARKs and the invalid percent spelling; 473, the
error answer as an oracle; 475, the refill a proxy serves on
shape alone; 476, the 200 oracle, a throwaway save's genuine
answer stapled to another page; and 480, the unregistered
refill. On 480 plainly: the duplicate over a held flight is
already pinned standing elsewhere in this file, so nothing
honest is lost by the refill cell standing TODO.

TODO-passes are expected until Victor's removal lands, and are
reported as such, never dressed as green: 209, 428, 461-465
and 473 pass on the current HMAC code, so they answer as TODO
passes today and only bite again if the Hugo ticket brings a
binding back. 475, 476 and 480 fail as TODO. Either way no
spoof cell is silently green and none holds this branch.

What stays live is the gate itself. Destination: 424 and 425,
the absolute and protocol-relative evil.example destinations;
429 and 430, the dot segments to /logout in both spellings,
live in the same loop whose first case is TODO; 447, dot
segments joined by %2F; and 474, the genuine save whose
destination is stapled to /app/../logout - a trusted answer
is never a trusted destination. Shape: 71, 72, 77-80, 146 and
147, and 448 and 449 beside them - foo/ and a//b. For Victor,
in words: empty segments in an ack id must be refused, so
shape validation includes refusing an id with an empty
segment, trailing or doubled alike, never laundering it to
/app/foo or /app/a/b by dropping the empty part. Legitimate
saves stay live whole: 210, 431-442, 457-460, 466, 469-472 and
487, the long-lived editor and the restart among them,
reworded mechanism-free where their names named a pool.

The marker-strip cells 354, 371, 373, 375, 378, 379, 382 and
384 stay live and are not TODO. Flagged for Victor: the word
dd_autosave_token must stay in the server strip list as a
legacy marker when the mechanism goes, or those cells red - a
marker a standing page or bookmark can still carry is still
owed stripping, whatever mints nothing any more.

477 and 478 keep their staging byte for byte, the many failed
autosaves included, and only their words changed: a long-lived
editor after many failed autosaves, Play standing over a held
flight, the answer a 401 in one and never arriving in the
other. The fault plans are body-agnostic, so the cells judge
the same honest outcome with no mechanism under them. 479,
the parked render, takes one staging change: Play over the
fresh edit meets an answer of 500 whatever it posts, where
before only a refill body was answered 500. Premise counters
stand either side of that Play, fetches and alerts both, and
the cell requires both to have moved, so a Play that does
nothing at all - no carrier, no words - can never pass it
vacuously; the plain blur after it must still save whole and
open nothing. The post-removal expectation, read and not run:
477, 478 and 479 green once the HMAC and refill are out, and
Victor's head is the proof of that, never this paragraph.

488 and 489 are owed separately and untouched by the ruling:
the duplicate HTML header wiping the first half in silence,
and every editor template placeholder typed into a page, the
word __ACK_NONCES_JSON__ kept among them, since a word the
user typed is owed standing whole whatever the template no
longer carries.

=head1 THE HOSTILE GATE, MULTI-SLASH, MALFORMED DESTINATION, DUPLICATES

Cells 481-486 and 496-503, probed live before pinning; the parser
cells formerly 481-489 stand at 487-495 after the client six, the
older numbers above of their day, and no standing cell weakened.
Controls green: 481, an ordinary BOOKMARK in the new held-Play
staging whole, and 496, one STASH with both pairs, TITLE and ICON
beside it. 448 and 449, foo/ and a//b refused, and the legitimate
percent spellings stored whole stand as the other controls, not
duplicated.

Red, the developer's to fix. A genuine leading multi-slash id the
server stores 200 - //dbl612, /app//dmid612 - is rejected by a
client guard stripping one leading slash and then refusing the
empty segment: Save failed over a stored disk, re-posted and
re-alerted on every blur, a 200 no refusal remembered, and Play
over the held flight dropped (482-484). Believed whole with the
ack destination opened, or the id refused 4xx in words once with
nothing stored, both pass; stored and alerted over never does.
The guard fails open the other way: a decode that throws answers
true, so /app/%2e%2e%2flogout%zz walks past 447, and
/app/%252e%252e%252flogout, an id the server refuses 400 whole,
is believed decoded once (485-486). Shape and destination
validation under Ryan's ruling, never a well-formed spoof: a
destination that cannot be read whole is no destination.

The duplicate section past HTML. The continue list names HTML,
HEAD, NOTE, DESCRIPTION and CODE alone, modern and legacy alike,
so a second STASH wipes the first half in silence under a 200
(497-498), an empty indented duplicate wipes STASH, TITLE or ICON
whole and the legacy empty STASH likewise (499-502), and an empty
second BOOKMARK sees no bookmark at all, the host overwritten
under an ack naming the host and the page named missing (503).
Every cell a status, disk and parsed-state triple either side of
its disjunction. Caveat for Victor, plainly: joining STASH lines
naively without the comma the literal wants may reject the whole
state to an empty hash, which 497 and 498 red exactly as they red
the wipe - both pairs in the parsed state is the outcome, the
join is his.

Named residual, unpinned this round: a dead CODE or HEAD duplicate
resurrected by the continuation itself, the executable side of
494, a ruling wanted before any pin - continuing a section the
user may have meant to replace runs code nobody asked to keep; the
watchdog notice not cleared by a later ack; a 401 with a queued
newer edit draining into the dead session and alerting a second
time; the dead ddExpectedBookmark and ddRouteBookmark, computed
or carried and judged by nobody; the stale _autosave_ack_response
comment at App.pm 1791 standing above _utf8_bytes, naming a
mechanism no longer there; and the refill marker POST now
answering 200 editor and running CODE, a master shape no shipped
client sends, named for the ruling rather than smuggled in as a
red.

=head1 THE NEXT GATE, DOUBLE NORMALISE, DESTINATION SHAPE, ALIASES

Cells 487-497 and 515-522, probed live at ba23188e8 before pinning;
the parser cells between them shifted by the client eleven, the
older numbers above of their day, no standing cell weakened.
Thirteen red, six controls green of their day: interior spaces x/ y
and x /y (490-491), the percent-literal a%0Ab612 and interior
x612/ .. (496-497), NOTE 0 (517) and a NEL-only. Issue 661 later
retired the closing-space and closing-dots controls in place:
those shapes are refused in words on every leg now, t/1211 gating
the ruling, the cells here judging the refusal and the host whole.
duplicate (519).

Ryan ruled 18 Dec 2026: these thirteen exotic parser and id
reds stand TODO for a follow-up ticket for exotic parser and id
spellings, Ryan's to raise, no number guessed; 612 gates on
ordinary shapes. Nothing deleted, each failing as TODO. Standing
exotics classified the same pass: every green exotic stays live,
because the implementation stays and moving greens to TODO would
cost regression cover for TODO-pass noise. That covers the
disjunctive cells (FEFF edges 431-432, 466, multi-slash 482-484,
percent ids 194-196 and 270-271, duplicates 505 and 508-514), the
hard tolerance cells (NEL, FEFF and U+2028 headers 433-441, second
headers 498-502, percent literals 338-339 and 458-459, non-ASCII
273-278), and the plain safety refusals (NUL 197, traversal
409-415, off-origin 424-425, dot segments 429-430, 447-449,
485-486), which are ordinary safety, never exotic tolerance. If a
later strip of exotic handling is ever ruled, only the hard
tolerance list moves. Platform honesty: the closing-space control
491 is POSIX only, Win32 stripping a trailing space in a path
segment, beside 497 already so; a standing FEFF-edged file staged
at 432 is unproven on Windows, TODO being no protection against a
staging death, and the proof leg is its evidence.

Red as TODO, the follow-up's to fix. The ack normalises twice where the
disk normalised once: BOOKMARK / ydn612 stored under the space
spelling, acked /app/ydn612, Play opening the different standing
page in silence (487); / .. stored, acked /app/.., Save failed over
a stored disk re-alerted every blur (488); / C:dnc612 believed at a
destination the server answers 400 (489). Believed whole means the
destination, percent-decoded once as the road hands it over,
renders the typed marker; or refused 4xx in words once, nothing
stored, host whole. The guard believes destination shapes the
server refuses as ids - /app/a%00b, /app/C%3Afoo, /app/%20..,
/app/a%0Ab, representatives, never the battery (492-495): shown
failure, no navigation, the edit still owed.

An empty NOTE wipes DESCRIPTION, indented under it or standing
first (515-516). A duplicate saying one format character is no
empty duplicate: FEFF-only TITLE invisible (518), zero-width-space
BOOKMARK storing an invisible page, the named page missing (520);
FEFF-edged real values pinned above must stay standing, saying
nothing is the line. The STASH merge poisons the ordinary half on
disk (521-522): the serializer core is pre-existing, a negative or
a hyphenated key always written in a spelling the loader refuses;
ba23188e8 introduced the ordinary half loss, the merged state
loading empty whole. Both halves loaded from disk, or refused 4xx
in words with the host old; a silent empty state never passes.

Named residuals, unpinned: unicode-whitespace edges on the route,
NBSP and its kind, past the space spellings pinned; a legacy FEFF
before BOOKMARK, master-identical; a malformed STASH half dropped
beside a good one; an indented header inside legacy HTML; and the
dead CODE resurrection already named above, a ruling still wanted.

=head1 THE PR 613 REVIEWER ROUND, 18 DEC 2026

Fifteen comments, Amazon Q three and CodeRabbit twelve, each
adjudicated on code and probe evidence. The file stands at 529
cells: three red gate faults below, 43 TODO in the run (two of
them TODO passes standing from earlier rounds), 15 root skips.

True gate, pinned red. CodeRabbit App 3701: an acked edit Played
by a slow bare GET, Play again on the same snapshot starts the
render a second time - navigations 2 after 1 in the cell, no
carrier - against the navigating branch's own no-second-
navigation guard, because a bare GET records no submitted
instruction; a newer acked edit and the watchdog retry stand
pinned elsewhere. CodeRabbit PageRuntime 636: a skill page with
Chinese static HTML and CODE printing plain ASCII renders
mojibake, the CODE-less twin exact - the instruction is read as
bytes and the decoded capture, flagged even for ASCII, promotes
them byte by byte on the join. A branch regression on an
ordinary skill page, never the non-ASCII CODE capture follow-up,
the CODE printing ASCII alone. CodeRabbit App 757: the cafe
action pinned through handle() answers 404 Action not found
through the real Dancer2 app, which calls dispatch_request
direct and never meets the path decode handle() alone carries.

True follow-up, TODO. CodeRabbit PageStore 190: slash-space-demo
stores a leading-space file discovery never lists and load never
finds, the exotic id shape already TODO in its autosave face at
488-489, now TODO in its inventory face too. CodeRabbit Auth
559: a flagged Latin-1 password record verified in-process on
master and does not now, but no product caller hands add_user
flagged text - the CLI argv is bytes, the web only verifies -
and such a record never logged in over the web on master either;
a credential encoding follow-up, the legacy record spelled
exactly as master hashed it. Already TODO before the round, no
second cell: CodeRabbit App 3729, the clean Play canonical
rewrite, TODO at 219 under Ryan's pre-existing ruling; and App
4117, the inline JSON bytes joined to a character template, the
non-ASCII editor source TODO at 282-283, its mechanism named by
the reviewer and the outcome already judged.

True, residuals, no cell a suite machine can stand honestly.
CodeRabbit PageStore 170: under umask 0777 the staging marker
is created unreadable and its open, print and close unchecked,
so a fallback staging home inside the root can list pending
where the writer exits before the rename. PageStore 188: the
group chown on a shared page is unchecked before and after the
rename, so a service account that cannot assign the standing
group saves success over a changed group. Both are the storage
atomicity, modes and split ruling already named in RESIDUALS;
mode bits stop nothing as root and no suite machine hands over
a second group or a dying writer, so they stand named there,
never a red smuggled in.

Non-findings, with reasons. Amazon Q Codec 79 says itself the
check is correct: every marker name is ASCII, single-byte
percent decoding judges it whole, and a future non-ASCII marker
is no fault today. CodeRabbit App 3887: a beacon answers
nothing, so its quota share standing across a restore is the
conservative truth the code names - the editor cannot know it
finished, and the cost is a warning or an ordinary fetch, never
a silent loss; retiring the reservation on a guess would
reopen the unwarned close the standing cells pin.

Comment and construct only, the developer's to tidy, no pin
possible. Amazon Q App 1796: the _autosave_ack_response comment
block stands over _utf8_bytes, naming the wrong signature.
Amazon Q App 2013: my @route assigned under a postfix if is the
documented undefined construct, though the $spec guard beside it
means no outcome is wrong today and no warning fires in a probe;
a plain declaration is the tidy, never a gate red.

Test faults, fixed in this file. CodeRabbit t/1191 645: the
fetch stub released its keepalive quota as settling started,
before the bridge answered, so a beacon in the same turn could
pass a budget the unanswered fetch still holds; the share now
stands until the answer lands, one release whichever way the
fetch ends. CodeRabbit t/1191 3574 and 4574: the collision and
explicit skill Save cells replayed fetches the bridge had
already delivered, counting one carrier over two POSTs and
judging the second answer; bridged fetches now carry their own
answer and only form submits are replayed, the navigation
followed where Play opened one. Both cells stand green after
the fix, and no standing cell moved.

=head1 ISSUE 627, ORDERING WHOLE

The sequence ruling RESIDUALS named, taken up as issue 627 with
the concrete cell off CodeRabbit on PR 613: autosave A pending, a
newer B closed over it without waiting, A committing after B and
the next load showing A. Thirty-five cells at the end of this
file, twenty-seven of them node, in this harness because the carriers must be
the real page's own wire bytes: a second copy of a driver this
size would drift, and a server-only file would have to spell the
ordering field it claims not to pin.

Outcome only, no mechanism. The cells choose the order the
network delivers real carriers in and judge the disk with no
input after the last delivery to rescue it: the pending fetch
delivered after the closing carrier, the same race under a
BOOKMARK that is not the route, a beacon delayed past a newer
acked save, a slow Play submit delivered whole after another tab
saved (its own page locks under the navigation on master, and
that lock is no ordering, because the other tab stands free), a
tab served before another saved blurring and closing over the
moved disk, and owed text restored from the back-forward cache
after the disk moved on, tried by re-carry and by its delayed
beacon. A refusal a standing page can be shown is shown, in an
alert or in words on the page; a closed page is judged by the
disk alone. Two tabs are both served before either saves, the
served ddSource line standing and only block loading removed, so
a base read off the loaded text is the real one. Controls beside
them: the same close in the order meant, a tab served after the
save it follows, one tab twice in sequence with the first in
bytes the server normalises, and text typed back byte for byte
over a current base. The guide cell pins the contract in words
and no field spelling.

On master 3cfe43537 every race cell reds with both carriers
answered 200 and the older or stale text on disk, the controls
green. Ryan ruled 19 Dec 2026: sequence, not last to
land; a conflict refused loud, the standing page told; and a
page created in two tabs at once refused the same way, pinned
beside a true-create control.

His later rulings the same day, applied whole, the last of them
scoping the ticket: 627 binds the served editor carrier only,
the script and the form the server itself served carrying
whatever ordering they were given, and a direct post with no
ordering at all is the legacy road, named residual below, never
refused here. All three doors that save a standing page on an
instruction alone today - the autosave shape, the ordinary edit
post and the root post - stand as live legacy controls saving
whole, beside a no-script control posting the served form back
with every field it carried, so whatever ordering a form must
carry must be on the form served or the no-script Save falls
into legacy in silence. One editor cell holds the seam: a tab
served before a direct legacy post moved the disk is refused in
plain words, so a legacy save must advance what the editor is
judged against, or the editor contract is a lie on its own road.
There is no CLI page-save command: the only CLI save_page caller
is seeded-page sync, preserving a user edit by manifest hash,
no carrier, not pinned. A rename typed in the editor whose
target already stands is a conflict refused loud with both
pages standing; the guide's BOOKMARK-differing road stands on
the legacy side, Tim's words to draw that line. Conflict words
are plain wherever a page stands to be told or a post is
answered: at least three words, one naming the change, the
version or the reload, no exact string, and the standing
generic save-failed alert no longer passes; closed-page
carriers stay judged by the disk alone, nobody standing to read
them. Ordering holds across a restart, fresh objects whole
over the same home answering the stale tab, beside a control
served by the restarted app itself. The docs cell stands TODO:
the guide is Tim's after the implementation, never a gate on
Victor, nothing deleted. Cross-process, his sequence-file
ruling the same day: the sequence stands in a file on disk,
judged here by outcome with no file spelling pinned - the real
page's captured stale submit delivered whole to a second perl
process over the same home, refused 409 in plain words, beside
a fresh submit that process saves whole. That subsumes
memory-only ordering; the restart cells stand beside it because
a standing page being told plain is theirs to judge.
Simultaneous writers stand ruled and staged below Maya's cells.

Maya's pin attack, both rounds, applied as far as ruled.
Delivery is a premise judged on wire bytes only, never the DOM
copy beside them: every race carrier is delivered to the real
app, its kind and answer status asserted, an abort on close
recalling nothing already on the wire, and the closed page dead
before the held carrier lands so no timer or client retry can
rescue a last-to-land server. Restore judges both roads, the
re-carry fetch and the delayed beacon, each refused. A refusal
is exactly 409 with plain words and no saved acknowledgement,
never a 500 in plain words
or a 200 discarding, its plain signal shown after that carrier
was answered, a confirm counting for nothing; the slow submit
judges body and status whole, disk at the seed before it. The
no-script form has its stale twin. Scope and wedge: per page,
create and rename kept editing, the next load through the app
and a save from it after a refusal. Past a refusal, Play,
retype and close land nothing. Controls count save carriers
only, in order; captured submits keep duplicate fields, their
content type and dynamically added hidden inputs however named;
blank editors are blank; normalisation echo stands. Ack parsing
beyond no saved flag on a refusal is not pinned, no field
spelling guessed. Duplicate delivery and simultaneous writers,
ruled by Ryan on 19 Dec 2026 and now live cells, no TODO left on
either: a duplicate of an accepted carrier is idempotent and
answered ok byte for byte, the same bytes after the disk moved
refused stale in plain words; two real processes held at a
barrier and released together, three pages each, exactly one of
two same-base carriers sequenced and acked whole with the other
refused 409 plain, and the carrier sequenced last standing whole
however it arrives beside the older. Mechanism unpinned; a
check-then-write without serialisation can break every one of
those outcomes, though a race cell green once is weaker evidence
than a sequential red, which is why three pages stand in each.
Ryan's narrowing ruling of 19 Dec 2026 closes the gate here.
Conflict is exactly 409 - stale, create-create and rename onto
a standing page alike, never 2xx or 5xx - with a non-ack body
and at least three plain words naming changed, version or
reload, their plain synonyms counted, no exact sentence
pinned; the refusal is judged in every race cell, never the
disk alone. The simultaneous same-base cell is the one true
two-process concurrency cell of the gate, three pages inside
that one cell so one lucky serialisation is not the evidence,
check and write atomic per page and multi-worker in scope; the
last-sequenced cell already pinned stays, no elaborate race
suite and no new family. Carriers are the editor's only -
fetch, beacon or keepalive, blur, form, Play submit - direct
posts legacy, advancing the sequence, residual below. Cells
already pinned stay, the per-page and normalisation-echo
controls among them. Follow-up or residual, named and not
this gate: global-sequence shapes beyond the per-page cell,
normalisation echo beyond its control, ack parsing beyond no
saved flag on a refusal, restore counters, and the docs regex,
Tim's TODO. The ticket's stale 98 percent coverage line is
dead: the coverage percentage gate was removed on 18 Dec 2026.
For Hugo, unpinned: ordering is not auth and is guessable
by construction; the check must sit after auth and CSRF or a
refusal against a missing page is an existence oracle; any new
field belongs in the param-strip list or it leaks into page
state; a lock across CODE execution, unbounded entries, a
forged future value wedging a page under a greater-or-equal
compare, and a missing value reading as zero in a Perl numeric
compare all want his scan.

The legacy residual, named and priced. The direct post is a
standing road in the suites if not in the guide: t/03, t/08,
t/101, t/105, t/1106, t/126, t/16, t/20 and this file's own 612
direct autosave cells post an instruction with no ordering and
expect the save, and any script a user already posts with does
the same, which is what the scoping protects. What it costs,
plainly: a direct carrier delivered late can still land over a
newer editor save with nothing to judge it by, two direct
writers still last-to-land, and an editor carrier stripped of
its ordering is indistinguishable from a direct one, so the
sequence is a guard against races, never against a client that
opts out. Closing that wants its own ticket and a migration of
those suites and that road together, never a quiet widening of
627. Not pinned either way: a direct create of an absent page,
legacy by the same scoping; and any
merge or keep-mine road past the refusal, which no cell here
attempts.

The 661 and 628 composition seam, 20 Dec 2026. 661 settles a
saved id to NFC inside the save, so an ordered carrier typed
NFD must be acked, sequenced and duplicate-judged about the
bytes that stand: the next carrier on the acked revision, a
byte-for-byte duplicate, the carrier after a lost ack and a
nested NFD page all red 409 where the revision is about the
spelling typed, a stale NFD carrier still refuses, and NFC and
ASCII controls stand beside them. A reserved name mints no
ordering state, and an identical carrier over a read-only or
hardlinked page is idempotent, nothing to write. The sweep is
t/1215's unmarked-directory class, not re-pinned here.

=head1 ISSUE 651, DIRECT PLAY RECOVERY

The 612 follow-up from the PR 613 CodeRabbit round, pinned at the
end of this file because the harness is this file's: the real
served editor, its real script in the vm, fetches bridged to the
real app, the navigation or submit that leaves replayed and
followed through its redirects. Play is pressed straight after
typing in every cell, no blur first, because the blur road already
keeps a refused edit and opens the ack destination in the cells
above.

Three reds on master, one per fault. A BOOKMARK naming an existing
directory lands a plain 400, Invalid page id, the editor gone; the
cell allows either honest recovery, the page never leaving with
its editor unlocked and the typed text whole, or the answer landing
on an editor carrying that text, with the refusal shown in words
and the disk untouched beside it. A direct rename saves team/new
whole and renders it at the old URL; the cell judges the landed
path and the content, never the marked render query, whose
stripping out of forwarded parameters stands pinned above, and
whether the old bookmark stands is the standing rename contract,
not this ticket. The trim cost is judged by shape and never by
wall clock, as the ticket rules: the one known quadratic spelling,
an unbounded end-anchored regex literal, is forbidden over the
whole served script, and the real ddTrimSectionText answers the
16000-space interior run exact, keeps a FEFF edge whole so a
JavaScript-whitespace fix is red however linear it runs, and trims
its documented edges. A pattern built at run time through RegExp
is outside the shape cell, NEL and NBSP edges are left unpinned
because the code and its own comment disagree there and this ticket
is the cost, not the set, and a renamed trim function would need
the behaviour cells re-pointed. The controls stand green on master:
an ordinary direct Play renders and saves, and a typed skill page
renders in memory with its file old, so a check-before-leaving fix
that refuses Play with the skill 409 is red.

The hostile round on the fix adds recovery everywhere, small
server posts needing no node: a sectionless form save answers
the editor standing at the page and the root, a root save naming
a directory is refused into the editor with the child untouched,
autosave refusals stay plain 400 at every route, a refused page
runs no CODE with the same spelling running on a kept save
beside it, and markup typed into a refused page stands escaped.
The landing helper now hands the app the path percent-decoded
once as bytes, every hop and the first captured POST alike, the
query raw and the percent address kept for judging: the encoded
rename had been red on the harness, no server asking the app for
an encoded PATH_INFO. One red stands from that round, the
developer's: the blank editor's direct Play naming a bookmark
saves whole and renders the new page at the root it was typed
into, the rename fault one route earlier, pinned encoded so the
landing and its spelling are judged together. Named, not gated:
the exotic slash-space ids, a segment opening on a space and its
kin, stand unpinned residual for a follow-up ruling, never this
ticket's gate; and for Hugo's scan, the blank editor's
data-play-url still spells a transient token URL, a token riding
served HTML and any history it reaches, whether or not the route
honours it - his to judge, no red smuggled in here.

The hostile read of that landing fix adds the refusals the
recovery left plain. In the default config, transient token URLs
off, a page typed into the blank editor with no BOOKMARK yet
answered Play and Save alike with a plain 403 carrying not one
typed word; an explicit Save on a typed skill page answered a
plain 409 the same way. Each is pinned into the editor standing,
the refusal announced, the typed text whole and marked unsaved,
at the refusal's own status or the 400 the standing recovery
answers, with the plain autosave beside it, nothing on disk, the
skill file old, and the tokens-allowed render as control. The
redirect status is pinned 303 exact at the first hop of the
rename and the root: the landing helper follows every 30x as a
GET, so a 307 or 308 stood green here while a real browser
re-posted the instruction, CODE and all, at the new address.

=head1 RESIDUALS

The tidy list, pointers rather than a second copy of the rounds
above; test numbers in the older rounds are the numbers of their
day. The file stands at 522 cells, 40 of them TODO, after the
next gate above (503 at the hostile gate, 489 at the same-origin
ruling); no cell was deleted, the node skip count moving with
the client cells it covers. The older rounds in their numbers: the headline
250-255, the stopped navigation 385-392, security 396-425, the
gate on the session and ack fix 426-432. 226 of that 432 round
were node cells and about 262 skipped on Windows with the POSIX
cells beside them; those two figures are of their round, not
recounted here.

TODO, 40, never silently green: the five pre-existing cells Ryan
ruled out of 612 on 18 Dec 2026 (non-ASCII editor source, the
clean Play rewrite, encoded internal bookmarks) and the eleven
CODE and Ajax capture cells his capture ruling left for its
follow-up, those sixteen failing as TODO; and the eleven ack
spoofing and binding cells his same-origin ruling of 18 Dec 2026
left for the Hugo security ticket, listed whole above, eight of
them TODO passes on the then HMAC code; at the ordinary gate
465 alone passes as TODO and the rest fail as TODO; and the
thirteen exotic parser and id cells Ryan ruled to their follow-up
on 18 Dec 2026, all failing as TODO. Every follow-up is Ryan's to
raise; no number is guessed here.

Pinned red in the security round, the developer's to fix: a 401
read as a 409, Play submitting the form whole into the login page
(422) and the refused text remembered against a later blur after
the session stands again (423); and a spoofed acknowledgement
play_url, absolute or protocol-relative, believed whole and
navigated to off this origin (424-425). The expired-session cells
are the real app answering a real cookie over the bridge; the
spoof is the one labelled fault injection, its nonce read off the
wire. Those five stand fixed at the gate head; pinned red on the
fix itself, 426-432, the developer's to fix: a Save during the
held 401 Play probe swallowed, same text and B typed alike, the
parked render navigating after the ack (426-427); a bookmarkless
spoofed acknowledgement naming another page or dot segments to
/logout, %2e%2e included, believed and navigated to (428-430);
and a FEFF-edged id, BOOKMARK and standing route alike, stored
and acked correct and rejected by a validator stripping FEFF as
whitespace, alerted again on every blur (431-432, outcome only -
believed, trimmed or refused in words all pass).

Rulings still wanted: sequence and ordering whole - carriers can
land out of order with no revision between them, concurrent tabs
included, named in PURPOSE; storage atomicity and its split, the
inventory above, EXDEV, fsync, modes and the time-of-check window
with it; the fetch timeout duration; the double-encoded static
tolerance. De-staled: the stopped navigation is pinned now,
385-392, and Save while a Play waits is pinned under the
latest-intent ruling, neither a flag any more.

Encoding and capture neighbours, unpinned: the provider sha256,
CODE stderr mojibake, ajax filenames beyond ASCII and the path an
ajax failure leaks, the nav data-nav-id, SkillDispatcher's
uri_escape, and the CODE shapes behind a fragment, a POST body
and an edit GET - each named where its round found it.

Unowned, plainly: the id 0 through the Ajax PageRuntime path,
which no ticket owns - an earlier note named two numbers that own
nothing of the kind, struck; and t/41 standing dead on master.

The nonce gate above, 467-481, leaves three named: the answers
standing in the editor HTML, proof against a reader of the wire
alone and never a reader of the page; the stale owed text restored
from the back-forward cache after the disk moved on, the sequence
ruling's; and implicit Enter while a navigation stands over a
doubt, unstaged.

The refill gate above leaves named, unpinned: the indented
header format trade-off, a ruling wanted - the indentation
escape gone, existing pages with indented valid headers in
examples re-parsing, the split and the truncation standing
until a format ruling names an escape or a fence, only the
silent duplicate wipe pinned; a back-forward cache restore
clobbering a standing refill, the empty-pool path carrying no
generation check where the flight does; the refill failure
words telling the user to reload, which discards the edit the
same words say is still here; the nonce refill field taking
precedence over an instruction riding the same post; the parser
line-break exotics past the spellings pinned; the navigation
parser disagreement, PageStore 352 and 804 against
SkillDispatcher 1606; and the dead ddExpectedBookmark, computed
nowhere and judged by nobody. Neighbours checked this round: 55
files, 3148 tests, no introduced red; the XS holes t/99, t/116,
t/38 and their kind standing as they stood; t/104 and t/560
identical on master.

Security residuals, the model as designed, for Hugo's ruling
rather than a red smuggled in. The local alias is port-blind, and
t/130 pins that as intended: a page on another localhost port is
a permitted alias, so a local service gone hostile can autosave
CODE and render it, CSRF check and all. A GET render with no
Sec-Fetch-Site - headerless, or a browser too old to send it -
runs CODE tokenless at loopback. A helper session is a full CODE
editor, no read-only role between helper and admin here. A closing
beacon into an expired session is a silent loss nobody is shown,
the blur alert in 421 being the only warning a close-only edit
never gets. The acknowledgement's content type stood here
too - JSON parsed whatever the answer calls itself - and is a
residual no longer: issue 630 pins it in the last block of this
file, cells 535-573, the genuine saved body believed only as
application/json, case and parameters allowed, every other
name and no name at all a shown failure with the edit still
owed. The block stood at twenty-two cells, 535-556, when it
merged - sixteen was its wrong-name loop alone, the setup,
close, blur-again and three control cells standing beside it,
and the range here said so wrongly until this round. The
CodeRabbit follow-up adds seventeen: seven malformed
spellings at two cells each (a no-break space trailing, before
the semicolon and before the parameter value, a vertical tab,
and a control, DEL and an escaped control inside a quoted
parameter, the JS space class and an unjudged quoted-string
having waved each through) and three controls the tightening
must keep (tab optional whitespace in every seat, escaped
quote and backslash in a quoted parameter, and the delimiters,
space and tab qdtext carries). A percent in a parameter token
is in neither set, % being an RFC 9110 tchar. Play in the
block is judged where the user lands, its one submit replayed
or its one navigation followed to the rendered page, and the
close counts an accepted beacon or keepalive fetch alone. The
counts above are their rounds' numbers, as stated; this block
adds thirty-nine cells in all and moves no standing number,
and its node skip says thirty-nine with it.

Machine and harness limits: a vm with DOM stubs and a virtual
clock, no browser, the page kept standing where a browser would
navigate; mode-bit cells skip as root; POSIX cells skip on
Windows; no suite machine hands over two filesystems, a junction
or a power loss.

Proof honesty, node: 226 of the 432 round needed node, about 262 skipped
on Windows, and node is provisioned by neither install.sh
--jenkins nor install.ps1 -Jenkins, so a Jenkins leg can answer
green over the server half alone. DD_REQUIRE_NODE=1 at the top of
this file bails out whole where node is missing, deliberately not
keyed on AUTOMATED_TESTING. The other half is Peter's and the
Jenkins machinery's, named residual: confirm which legs carry
node, provision it in both Jenkins routes, and set
DD_REQUIRE_NODE=1 in the proof.

=head1 WHY IT EXISTS

The form focusout timer submitted in edit mode before the Play click
could set render, so Play in its main use case only saved.
data-play-url was never read and the button had no accessible name.
No test drove focus then Play, which is why it shipped.

=head1 WHEN TO USE

Run it when the editor script wiring, the focusout autosave, the
top bar or the Play button changes.

=head1 HOW TO USE

    prove -lv t/1191-issue612-play-after-typing.t

It serves real editors in a temporary home, extracts the real
editor script and drives it in Node's vm with DOM stubs and a
virtual clock in browser event order. No browser automation ships.
It skips where node is not available; a skip is not a pass, and
DD_REQUIRE_NODE=1 bails out instead. See RESIDUALS.

Issue 626 update, 19 Dec 2026: Ryan's ruling on issue 626
comment 7866091661 dispositions the eleven capture TODO cells
above. Seven capture cells are un-TODOed and red until the
middle shape lands (t/1212 pins the wider contract); probe612,
openscalar612, openenc612 UTF-16LE and printfmix612 are
explicitly ruled out in writing, their TODO words citing the
ruling; the binmode table is ruled out, its two green cells
standing as 612 regression only. Semicolon and reserved names
stay 657, error bodies 656. No TODO-pass accepted silently.
The counts above are of their round.

=head1 WHAT USES IT

The issue 612 branch proof and the editor neighbour set beside
t/1137, t/1138 and t/16.

=head1 EXAMPLES

Type a marker, pointerdown on Play, focusout, eighty milliseconds,
click: one save carrying the marker, render opened. On master the
zero-millisecond timer submits edit first and the cells red.

=cut
