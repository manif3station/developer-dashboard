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

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET ();
use JSON::PP ();
use MIME::Base64 qw(decode_base64 encode_base64);
use Test::More;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Node discovery by path, node and node.exe alike, never a shell
# lookup a Windows leg spells differently.
sub _find_node {
    for my $dir ( File::Spec->path ) {
        for my $name (qw(node node.exe)) {
            my $candidate = File::Spec->catfile( $dir, $name );
            return $candidate if -x $candidate;
        }
    }
    return undef;
}
my $NODE = _find_node();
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
    my $serve_one = sub {
        my ($client) = @_;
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
        my $ask  = eval { JSON::PP->new->decode($body) } || {};
        my $wire = decode_base64( $ask->{body_b64} // '' );
        my $destination = $ask->{url} // '/';
        $destination =~ s{\Ahttps?://[^/]+}{};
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
    require IO::Select;
    require POSIX;
    my $pid = IPC::Open3::open3( my $node_in, '>&' . fileno($out_fh), '>&' . fileno($err_fh),
        $NODE, $write->( 'driver.js', $driver_text ), $write->( 'editor.js', $script_text ),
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
my ($play_attrs)  = $html =~ /<button([^>]*\bid="play-button"[^>]*)>Play<\/button>/;
my ($play_url)    = ( $play_attrs // '' ) =~ /data-play-url="([^"]*)"/;
$play_url //= '';
my @inputs;
while ( ( $form_html // '' ) =~ /<input([^>]*)>/g ) {
    my $attrs = $1;
    my %input = map { $_ => ( ( $attrs =~ /\b$_="([^"]*)"/ )[0] // '' ) } qw(id name value type);
    push @inputs, \%input if $input{id} ne 'instruction-mode' && $input{name} ne '';
}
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
    set textContent(v) { this._text = String(v); }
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
      preventDefault() { this.defaultPrevented = true; }, stopPropagation() {} }, ev || {});
    for (const fn of (el.listeners[type] || []).slice()) {
      try { fn.call(el, ev); } catch (e) { out.errors.push(type + ': ' + e); } }
    return ev;
  }

  const form = new El('instruction-form');
  form.action = FORM_ACTION; form.method = 'post';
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
  const byId = { 'instruction-form': form, 'instruction-source': source, 'instruction-mode': mode,
    'instruction-blocks': blocks, 'play-button': play, 'editor-save-button': save };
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
  const capped = v => typeof v === 'string' && v.length > 2000 ? v.slice(0, 2000) : v;
  form.submit = () => out.submits.push({ n: ++carrierSeq, action: String(form.action),
    mode: mode.value, instruction: capped(source.value) });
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
  const fetchStub = (url, opts) => {
    const wire = wireEncode(opts && opts.body);
    const bytes = Buffer.byteLength(wire.body, 'utf8');
    const planned = fetchQueue.length ? fetchQueue.shift() : 'ok';
    const record = { n: ++carrierSeq, url: String(url), method: (opts && opts.method) || 'GET',
      body: capped(wire.body), bytes, keepalive: !!(opts && opts.keepalive),
      accepted: 1, outcome: planned, at: now, instruction: capped(source.value) };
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
    return new Promise((resolveAnswer, rejectAnswer) => {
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
        if (outcome === '500' || outcome === '409') {
          record.accepted = 0;
          const status = Number(outcome);
          resolve({ ok: false, status, url: String(url), redirected: false,
            headers: { get: () => 'text/plain; charset=utf-8' },
            text: () => Promise.resolve('save failed') });
          return;
        }
        bridgeRequest(record.method, url, wire.body, wire.contentType).then(a => {
          record.answerStatus = a.status;
          record.accepted = a.status >= 200 && a.status < 300 ? 1 : 0;
          resolve({ ok: a.status >= 200 && a.status < 300, status: a.status,
            url: a.url, redirected: !!a.redirected,
            headers: { get: () => a.contentType || null },
            text: () => Promise.resolve(a.body) });
        }, e => { record.accepted = 0; record.outcome = 'bridge-error'; reject(e); });
      };
      const signal = opts && opts.signal;
      if (signal) {
        if (signal.aborted) { finish('aborted'); return; }
        if (typeof signal.addEventListener === 'function')
          signal.addEventListener('abort', () => finish('aborted'));
      }
      if (planned === 'hold') held.push(() => finish('ok'));
      else finish(planned);
    });
  };
  const navigator = { sendBeacon(url, data) {
    if (beaconPlan === 'throw') throw new TypeError('sendBeacon threw where it stood');
    const wire = wireEncode(data);
    const bytes = Buffer.byteLength(wire.body, 'utf8');
    const accepted = beaconPlan !== 'false' && keepaliveInFlight + bytes <= 65536 ? 1 : 0;
    const record = { n: ++carrierSeq, url: String(url), body: capped(wire.body), bytes,
      accepted, at: now, instruction: capped(source.value) };
    out.beacons.push(record);
    if (accepted) {
      keepaliveInFlight += bytes;
      // A queued beacon reaches the real app whole, and the
      // browser share is freed once it is sent - what stands
      // past that is the page's own accounting, the thing judged.
      bridgeRequest('POST', url, wire.body, wire.contentType).then(a => {
        record.answerStatus = a.status; keepaliveInFlight -= bytes;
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
  vm.runInContext(script, ctx);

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
  function pressIntent(events) {
    for (const type of events) dispatch(play, type, {});
    document.activeElement = play;
    dispatch(form, 'focusout', { relatedTarget: play, target: editor });
  }
  function beforeUnload() {
    const ev = dispatch(window, 'beforeunload', {});
    return { warned: ev.defaultPrevented ? 1 : 0, words: String(ev.returnValue || '') };
  }
  function snap(key) {
    out.snaps[key] = { at: now, fetches: out.fetches.length, beacons: out.beacons.length,
      submits: out.submits.length, alerts: out.alerts.length,
      navigations: out.navigations.length, errors: out.errors.length };
  }
  const A40 = 'TITLE: Pin631 first-631 ' + 'x'.repeat(40000);
  const B40 = 'TITLE: Pin631 newer-631 ' + 'y'.repeat(40000);

  if (name === 'timeout_abort_30s' || name === 'timeout_no_abort_30s'
      || name === 'timeout_no_abort_unknown') {
    // A hung save. The fetch posts at the 300ms blur deferral;
    // the bound is judged one millisecond before it and on it,
    // virtual time whole, no real waiting anywhere.
    fetchQueue = ['hold'];
    typeText('TITLE: Pin631 hung-631');
    await blur(300);
    snap('posted');
    await advance(29999);
    snap('justBefore');
    await advance(1);
    snap('onBound');
    if (name === 'timeout_no_abort_unknown') {
      // Disk unknown, never refused: the loaded text typed back
      // exact is a real edit again, where a known disk would
      // drop it as already saved.
      typeText(LOADED);
      await blur(1000);
    } else if (name === 'timeout_no_abort_30s') {
      // The same text blurred again retries - a refused text is
      // suppressed on a passive blur (the 409 control), a lost
      // answer never is. Then the hung fetch lands late, whole,
      // and must neither alert again nor navigate.
      await blur(1000);
      snap('retried');
      while (held.length) held.shift()();
      await settle(); await advance(1000);
    }
  }
  else if (name === 'refused_control') {
    fetchQueue = ['409'];
    typeText('TITLE: Pin631 refused-631');
    await blur(1000);
    snap('refused');
    await blur(1000);
  }
  else if (name === 'sync_throw_autosave') {
    fetchQueue = ['sync_throw'];
    typeText('TITLE: Pin631 throw-631');
    await blur(1000);
    snap('thrown');
    await blur(1000);
  }
  else if (name === 'flight_release_success' || name === 'flight_release_failure') {
    // 40KiB settled, then 40KiB again: inside the quota alone,
    // past it beside a share never released.
    if (name === 'flight_release_failure') fetchQueue = ['500'];
    typeText(A40);
    await blur(1000);
    snap('settled');
    typeText(B40);
    await blur(1000);
  }
  else if (name.startsWith('beacon_decay_') || name.startsWith('frozen_decay_')) {
    const wait = name.endsWith('_119') ? 119000 : 121000;
    if (name.startsWith('beacon_')) {
      typeText(A40);
      dispatch(window, 'pagehide', { persisted: true });
      await settle();
    } else {
      // The frozen closing carrier: beacon refused, the closing
      // fetch held with no timeout and no settle handler on it,
      // the page frozen and restored over it. An autosave flight
      // frozen the same way is no such hold - its thirty second
      // abort settles it and the settle releases the share, the
      // flight cells above - so the hold that can stand for the
      // page life, and the one decay is owed for, is this one.
      // Carrier and freeze stand at the one moment, so a hold
      // stamped at either is judged at the same boundary.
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
    // Where the close was not warned, the same edit blurred
    // must ask keepalive: the page believes the quota free.
    if (!out.closeProbe.warned) await blur(1000);
  }
  else if (name === 'intent_mouseup') {
    // A mouse with no pointer events: mousedown notes the
    // intent today, and no mouseup anywhere clears it.
    typeText('TITLE: Pin631 mouse-631');
    pressIntent(['mousedown']);
    await advance(1000);
    snap('heldPress');
    dispatch(window, 'mouseup', {});
    await advance(3000);
  }
  else if (name === 'intent_window_blur') {
    // Alt-tab mid-press: no pointerup, no cancel, the window
    // itself loses focus.
    typeText('TITLE: Pin631 blur-631');
    pressIntent(['pointerdown', 'mousedown']);
    await advance(1000);
    snap('heldPress');
    dispatch(window, 'blur', {});
    await advance(3000);
  }
  else if (name === 'intent_held_press') {
    // Events only, no watchdog: ten virtual minutes held, no
    // autosave under the press, and the click that finally
    // lands is still the one render of the typed text.
    typeText('TITLE: Pin631 held-631');
    pressIntent(['pointerdown', 'mousedown']);
    await advance(600000);
    snap('heldPress');
    dispatch(window, 'pointerup', {});
    dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }
  else if (name === 'intent_pointercancel_control') {
    typeText('TITLE: Pin631 cancel-631');
    pressIntent(['pointerdown', 'mousedown']);
    await advance(1000);
    dispatch(window, 'pointercancel', {});
    await advance(3000);
  }
  else if (name === 'beacon_throw_fetch') {
    beaconPlan = 'throw';
    typeText('TITLE: Pin631 beacon-throw-631');
    dispatch(window, 'pagehide', { persisted: false });
    await settle(); await advance(1000);
  }
  else if (name === 'carrier_not_handed' || name === 'carrier_handed_control') {
    // Recorded only when handed over, judged by the restore: a
    // recorded carrier of another text makes the disk unknown,
    // so the loaded text typed back exact is owed a carrier
    // again; no handover, no doubt, and that same close is
    // silent. The pair is the pin - either half alone could
    // pass on a page that doubts everything or nothing.
    if (name === 'carrier_not_handed') { beaconPlan = 'false'; fetchQueue = ['sync_throw']; }
    typeText('TITLE: Pin631 closing-631');
    dispatch(window, 'pagehide', { persisted: true });
    await settle();
    snap('closed');
    dispatch(window, 'pageshow', { persisted: true });
    typeText(LOADED);
    dispatch(window, 'pagehide', { persisted: false });
    await settle(); await advance(1000);
  }
  else if (name === 'large_close_warning') {
    // Past the quota whole: warned in words, the save started
    // as an ordinary fetch while the page stands, and no
    // closing carrier claimed for a close the user confirms.
    // Behaviour only, ruled: no invented exact string; Tim's
    // Pages.pod carries the contract substance.
    fetchQueue = ['hold'];
    typeText('TITLE: Pin631 large-631 ' + 'x'.repeat(80000));
    out.closeProbe = beforeUnload();
    await settle();
    snap('warned');
    dispatch(window, 'pagehide', { persisted: false });
    await settle(); await advance(1000);
  }
  return out;
}

(async () => {
  const names = ['timeout_abort_30s', 'timeout_no_abort_30s', 'timeout_no_abort_unknown',
    'refused_control', 'sync_throw_autosave',
    'flight_release_success', 'flight_release_failure',
    'beacon_decay_119', 'beacon_decay_121', 'frozen_decay_119', 'frozen_decay_121',
    'intent_mouseup', 'intent_window_blur', 'intent_held_press',
    'intent_pointercancel_control', 'beacon_throw_fetch',
    'carrier_not_handed', 'carrier_handed_control', 'large_close_warning'];
  const facts = {};
  for (const name of names) facts[name] = await scenario(name);
  process.stdout.write(JSON.stringify(facts));
})().catch(e => { console.error(String(e && e.stack || e)); process.exit(1); });
JS

SKIP: {
    skip 'node is not available on this machine', 30 if !$NODE;
    skip 'the editor script was not served', 30 if !defined $script;

    my ( $out, $err, $exit ) = _run_driver( $driver, $wiring, {
        play_url => $play_url, form_action => $form_action // '', inputs => \@inputs } );
    my $f = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
    ok( $f, 'driver: the real served editor script ran every scenario in the vm' )
      or diag "node exit $exit: $err";
    SKIP: {
        skip 'the driver produced no facts', 29 if !$f;
        my $carries = sub { my ( $r, $m ) = @_;
            return ( $r->{instruction} // '' ) =~ /\Q$m\E/ || ( $r->{body} // '' ) =~ /\Q$m\E/ };

        my $t = $f->{timeout_abort_30s};
        ok( $t->{snaps}{posted}{fetches} == 1 && $t->{snaps}{justBefore}{alerts} == 0,
            '631 timeout control: a hung save stands unalerted one millisecond before thirty seconds' )
          or diag( JSON::PP->new->encode($t) );
        ok( $t->{snaps}{onBound}{alerts} == 1,
            '631 timeout: the hung save is given up and told on the thirty second bound, AbortController standing' )
          or diag( JSON::PP->new->encode($t) );

        my $n = $f->{timeout_no_abort_30s};
        ok( $n->{snaps}{posted}{fetches} == 1 && $n->{snaps}{justBefore}{alerts} == 0,
            '631 no AbortController: the hung save still stands one millisecond before the bound' )
          or diag( JSON::PP->new->encode($n) );
        ok( $n->{snaps}{onBound}{alerts} == 1,
            '631 no AbortController: a race timer gives the hung save up at thirty seconds and tells the user, never a flight hung for the page life' )
          or diag( JSON::PP->new->encode($n) );
        ok( $n->{snaps}{retried}{fetches} == 2
              && ( grep { $_->{accepted} } @{ $n->{fetches} } ),
            '631 no AbortController: the timed out text blurred again retries and lands - a lost answer, never a refusal' )
          or diag( JSON::PP->new->encode($n) );
        ok( @{ $n->{alerts} } == 1 && !@{ $n->{navigations} },
            '631 no AbortController: the hung fetch landing late alerts nothing again and navigates nowhere' )
          or diag( JSON::PP->new->encode($n) );

        my $u = $f->{timeout_no_abort_unknown};
        ok( $u->{snaps}{onBound}{alerts} == 1 && @{ $u->{fetches} } == 2,
            '631 no AbortController: past the bound the disk stands unknown, so the loaded text typed back exact saves again instead of dropping as already saved' )
          or diag( JSON::PP->new->encode($u) );

        my $r = $f->{refused_control};
        ok( $r->{snaps}{refused}{alerts} == 1 && @{ $r->{fetches} } == 1,
            '631 control: an explicit 409 refusal is told once and the same text on a passive blur is suppressed - the distinction the lost-answer cells judge against' )
          or diag( JSON::PP->new->encode($r) );

        my $s = $f->{sync_throw_autosave};
        ok( $s->{snaps}{thrown}{alerts} == 1 && !@{ $s->{errors} }
              && @{ $s->{fetches} } == 2 && $s->{fetches}[1]{accepted},
            '631 synchronous throw: a fetch throwing where it stands is caught, told, and the edit retries whole on the next blur' )
          or diag( JSON::PP->new->encode($s) );

        for my $cell ( [ flight_release_success => 'acked' ], [ flight_release_failure => 'failed' ] ) {
            my $c = $f->{ $cell->[0] };
            ok( $c->{snaps}{settled}{fetches} == 1 && @{ $c->{fetches} } == 2
                  && $c->{fetches}[1]{keepalive} && $c->{fetches}[1]{accepted},
                "631 flight hold: a 40KiB flight $cell->[1] releases its share on settle, so the next 40KiB edit still asks keepalive and lands" )
              or diag( JSON::PP->new->encode($c) );
        }

        for my $kind (qw(beacon frozen)) {
            my $before = $f->{"${kind}_decay_119"};
            my $after  = $f->{"${kind}_decay_121"};
            ok( $before->{closeProbe}{warned},
                "631 $kind hold: 119 seconds on, the held 40KiB share still stands and a 40KiB close beside it is warned, never dropped" )
              or diag( JSON::PP->new->encode($before) );
            ok( !$after->{closeProbe}{warned},
                "631 $kind hold: 121 seconds on the share has decayed, so the same close is not warned over a carrier long since gone" )
              or diag( JSON::PP->new->encode($after) );
            my @later = grep { $carries->( $_, 'newer-631' ) } @{ $after->{fetches} };
            ok( @later && $later[-1]{keepalive},
                "631 $kind hold: past the decay the newer edit asks keepalive again, the page accounting free and not only the warning gone" )
              or diag( JSON::PP->new->encode($after) );
        }

        my $m = $f->{intent_mouseup};
        ok( $m->{snaps}{heldPress}{fetches} == 0
              && ( grep { $carries->( $_, 'mouse-631' ) && $_->{accepted} } @{ $m->{fetches} } ),
            '631 intent: mousedown with no pointer events, released off the button, autosaves the deferred edit - mouseup clears the intent' )
          or diag( JSON::PP->new->encode($m) );

        my $b = $f->{intent_window_blur};
        ok( $b->{snaps}{heldPress}{fetches} == 0
              && ( grep { $carries->( $_, 'blur-631' ) && $_->{accepted} } @{ $b->{fetches} } ),
            '631 intent: the window losing focus mid-press, no pointerup ever arriving, autosaves the deferred edit' )
          or diag( JSON::PP->new->encode($b) );

        my $h = $f->{intent_held_press};
        ok( $h->{snaps}{heldPress}{fetches} == 0 && $h->{snaps}{heldPress}{submits} == 0
              && $h->{snaps}{heldPress}{alerts} == 0,
            '631 intent, no watchdog: a press held ten virtual minutes autosaves nothing under itself and says nothing' )
          or diag( JSON::PP->new->encode($h) );
        ok( ( grep { ( $_->{mode} // '' ) eq 'render' && $carries->( $_, 'held-631' ) } @{ $h->{submits} } )
              || ( @{ $h->{navigations} }
                && grep { $carries->( $_, 'held-631' ) } @{ $h->{fetches} } ),
            '631 intent: the click ending that held press is still the one render of the typed text' )
          or diag( JSON::PP->new->encode($h) );

        my $c = $f->{intent_pointercancel_control};
        ok( ( grep { $carries->( $_, 'cancel-631' ) && $_->{accepted} } @{ $c->{fetches} } ),
            '631 control: pointercancel still releases the deferred autosave, the standing event beside the two new ones' )
          or diag( JSON::PP->new->encode($c) );

        my $bt = $f->{beacon_throw_fetch};
        ok( !@{ $bt->{errors} }
              && ( grep { $carries->( $_, 'beacon-throw-631' ) && $_->{accepted} } @{ $bt->{fetches} } ),
            '631 closing carrier: sendBeacon throwing where it stands falls through to a fetch that carries the edit whole, nothing thrown out of pagehide' )
          or diag( JSON::PP->new->encode($bt) );

        my $nh = $f->{carrier_not_handed};
        ok( $nh->{snaps}{closed}{fetches} == 1 && $nh->{snaps}{closed}{beacons} == 1
              && !$nh->{beacons}[0]{accepted}
              && $nh->{fetches}[0]{outcome} eq 'sync_throw',
            '631 closing carrier premise: the beacon really was refused and the closing fetch really threw, so no handover stood to record' )
          or diag( JSON::PP->new->encode($nh) );
        ok( @{ $nh->{fetches} } == $nh->{snaps}{closed}{fetches}
              && @{ $nh->{beacons} } == $nh->{snaps}{closed}{beacons},
            '631 closing carrier: a beacon refused and a fetch throwing handed nothing over, so nothing stands recorded - the restored page closing on the loaded text exact is silent, no doubt invented' )
          or diag( JSON::PP->new->encode($nh) );

        my $hc = $f->{carrier_handed_control};
        ok( @{ $hc->{fetches} } + @{ $hc->{beacons} }
              > $hc->{snaps}{closed}{fetches} + $hc->{snaps}{closed}{beacons},
            '631 control: a beacon handed over does stand recorded, so the restored page doubts the disk and the loaded text typed back is carried again' )
          or diag( JSON::PP->new->encode($hc) );

        my $l = $f->{large_close_warning};
        ok( $l->{closeProbe}{warned} && $l->{closeProbe}{words} ne '',
            '631 large close: an edit past the quota whole warns the close in words, never a silent drop' )
          or diag( JSON::PP->new->encode($l) );
        ok( @{ $l->{fetches} } == 1 && !$l->{fetches}[0]{keepalive} && !@{ $l->{beacons} },
            '631 large close: the save starts as an ordinary fetch while the page stands and no closing carrier is claimed for it - warning and contract, no rescue promise in behaviour' )
          or diag( JSON::PP->new->encode($l) );

        my @errors = map { @{ $f->{$_}{errors} } } keys %$f;
        is( scalar @errors, 0, '631: no scenario throws in the page script' )
          or diag join "\n", @errors;
    }
}

done_testing();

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
judged at 119 and 121;
action intent cleared by mouseup and window blur, events only,
a press held ten virtual minutes autosaving nothing under
itself; a sendBeacon throw falling through to fetch; a closing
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
itself.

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
