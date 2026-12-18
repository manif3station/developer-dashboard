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
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use URI::Escape qw(uri_escape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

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

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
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
const script = fs.readFileSync(process.argv[2], 'utf8');
const spec = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'));
const PLAY_URL = '/app/pin612-render-destination';
const FORM_ACTION = '/app/pin612/edit';
const MARKER = 'typed-marker-612';

async function scenario(name) {
  const out = { submits: [], fetches: [], navigations: [], alerts: [], texts: [], errors: [] };
  let now = 0, seq = 0;
  const timers = new Map();
  function setTimeoutStub(fn, ms) { const id = ++seq; timers.set(id, { fn, due: now + (ms || 0) }); return id; }
  function clearTimeoutStub(id) { timers.delete(id); }
  async function advance(ms) {
    const end = now + ms;
    for (;;) {
      let next = null;
      for (const [id, t] of timers) if (t.due <= end && (!next || t.due < next.t.due)) next = { id, t };
      if (!next) break;
      timers.delete(next.id); now = Math.max(now, next.t.due);
      try { next.t.fn(); } catch (e) { out.errors.push(String(e)); }
      await settle();
    }
    now = end; await settle();
  }
  async function settle() { for (let i = 0; i < 5; i++) await Promise.resolve(); }

  class El {
    constructor(id) {
      this.id = id || ''; this.listeners = {}; this.dataset = {}; this.style = {};
      this.attrs = {}; this.children = []; this.value = ''; this.disabled = false;
      this._text = '';
      const classes = new Set();
      this.classList = { add: c => classes.add(c), remove: c => classes.delete(c), contains: c => classes.has(c), toggle: c => classes.has(c) ? classes.delete(c) : classes.add(c) };
    }
    get textContent() { return this._text; }
    set textContent(v) { this._text = String(v); if (this._text) out.texts.push(this._text); }
    addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); }
    removeEventListener(type, fn) { this.listeners[type] = (this.listeners[type] || []).filter(f => f !== fn); }
    setAttribute(k, v) { this.attrs[k] = String(v); }
    getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
    removeAttribute(k) { delete this.attrs[k]; }
    appendChild(c) { this.children.push(c); c.parentNode = this; return c; }
    insertBefore(c) { return this.appendChild(c); }
    remove() {}
    focus() { document.activeElement = this; }
    blur() {}
    contains(el) { return el === this || this._contains === el || this.children.includes(el); }
    querySelector() { return null; }
    querySelectorAll() { return []; }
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
  const editor = new El(''); editor.value = 'TITLE: Pin612';
  const block = new El('');
  block.querySelector = sel => sel.includes('instruction-block-editor') ? editor : null;
  blocks.querySelectorAll = sel => sel.includes('editor-block') ? [block] : [];
  form._contains = editor;
  form.contains = el => el === form || el === editor || el === source || el === blocks || el === block;
  const play = new El('play-button');
  if (spec.has_play_url) { play.dataset.playUrl = PLAY_URL; play.attrs['data-play-url'] = PLAY_URL; }
  const save = new El('editor-save-button');
  form.submit = () => out.submits.push({ action: String(form.action), mode: mode.value, instruction: source.value });
  form.requestSubmit = () => { const ev = dispatch(form, 'submit', {}); if (!ev.defaultPrevented) form.submit(); };

  const byId = { 'instruction-form': form, 'instruction-source': source, 'instruction-mode': mode,
    'instruction-blocks': blocks, 'play-button': play, 'editor-save-button': save };
  const document = { activeElement: null, body: new El('body'),
    getElementById: id => byId[id] || null,
    createElement: () => new El(''), querySelector: () => null, querySelectorAll: () => [],
    addEventListener() {} };
  const location = { _href: FORM_ACTION,
    get href() { return this._href; },
    set href(v) { this._href = String(v); out.navigations.push(String(v)); },
    assign(v) { out.navigations.push(String(v)); }, replace(v) { out.navigations.push(String(v)); } };
  const fetchStub = (url, opts) => {
    let body = '';
    if (opts && opts.body) body = typeof opts.body === 'string' ? opts.body : (opts.body._dump ? opts.body._dump() : String(opts.body));
    out.fetches.push({ url: String(url), method: (opts && opts.method) || 'GET', body, mode: mode.value, instruction: source.value });
    const ok = name !== 'save_failure';
    return Promise.resolve({ ok, status: ok ? 200 : 500, text: () => Promise.resolve(ok ? 'ok' : 'save failed'), json: () => Promise.resolve({}) });
  };
  class FormDataStub { constructor() { this.parts = []; } append(k, v) { this.parts.push(k + '=' + v); } set(k, v) { this.append(k, v); } _dump() { return this.parts.join('&') + '&instruction=' + source.value + '&mode=' + mode.value; } }
  const window = { setTimeout: setTimeoutStub, clearTimeout: clearTimeoutStub, addEventListener() {},
    location, document, fetch: fetchStub, alert: m => out.alerts.push(String(m)) };
  const ctx = { document, window, location, console, fetch: fetchStub, FormData: FormDataStub,
    setTimeout: setTimeoutStub, clearTimeout: clearTimeoutStub, setInterval: () => 0, clearInterval() {},
    requestAnimationFrame: fn => setTimeoutStub(fn, 0), alert: window.alert, URL, URLSearchParams, navigator: {} };
  window.window = window;
  vm.createContext(ctx);
  vm.runInContext(script, ctx);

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
    dispatch(play, 'pointerup', {}); dispatch(play, 'mouseup', {});
    dispatch(play, 'click', {});
    await settle(); await advance(1000);
  }

  if (name === 'type_then_play' || name === 'save_failure') { type(); await pointerPlay(); }
  else if (name === 'double_play') { type(); await pointerPlay(); dispatch(play, 'click', {}); await settle(); await advance(1000); }
  else if (name === 'no_edit') { document.activeElement = play; dispatch(play, 'click', {}); await settle(); await advance(1000); }
  else if (name === 'blur_first') {
    type(); document.activeElement = document.body;
    dispatch(form, 'focusout', { relatedTarget: document.body, target: editor });
    await advance(1000);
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
  for (const name of ['type_then_play','no_edit','blur_first','save_failure','double_play','keyboard_enter','keyboard_space'])
    facts[name] = await scenario(name);
  process.stdout.write(JSON.stringify(facts));
})();
JS

SKIP: {
    skip 'node is not available on this machine', 18 if !command_in_path('node');
    skip 'the editor script was not served', 18 if !defined $script;

    # Block loading needs a full DOM and is not under test; the
    # wiring under test stands before it. Remove only those two
    # load lines, keep every handler the page ships.
    my $wiring = $script;
    $wiring =~ s/^ddSource\.value = .*;$//m;
    $wiring =~ s/^ddLoadBlocks\(ddSource\.value\);$//m;

    my $dir = tempdir( CLEANUP => 1 );
    my $write = sub {
        my ( $name, $content ) = @_;
        my $path = File::Spec->catfile( $dir, $name );
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $content;
        close $fh or die "close $path: $!";
        return $path;
    };
    my $script_path = $write->( 'editor.js', $wiring );
    my $driver_path = $write->( 'driver.js', $driver );
    my $spec_path   = $write->( 'spec.json', JSON::PP->new->encode( { has_play_url => $has_play_url } ) );
    my ( $out, $err, $exit ) = capture { system( 'node', $driver_path, $script_path, $spec_path ) };
    my $facts = $exit == 0 ? eval { JSON::PP->new->decode($out) } : undef;
    ok( $facts, 'driver: the real served editor script ran in the vm' )
      or diag "node exit $exit: $err";

    SKIP: {
        skip 'the driver produced no facts', 17 if !$facts;

        my $saves = sub { my ($f) = @_; return [ @{ $f->{submits} }, @{ $f->{fetches} } ] };
        my $render_opened = sub {
            my ($f) = @_;
            return 1 if grep { ( $_->{mode} // '' ) eq 'render' } @{ $f->{submits} };
            return 1 if grep { /pin612-render-destination/ } @{ $f->{navigations} };
            return 1 if grep { ( $_->{action} // '' ) =~ /pin612-render-destination/ } @{ $f->{submits} };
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
        ok( !$has_play_url
              || ( grep { /pin612-render-destination/ } @{ $t->{navigations} } )
              || ( grep { ( $_->{action} // $_->{url} // '' ) =~ /pin612-render-destination/ } @{ $saves->($t) } ),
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

        ok( !( grep { @{ $facts->{$_}{errors} } } keys %$facts ),
            'no scenario throws in the page script' )
          or diag( JSON::PP->new->encode( { map { $_ => $facts->{$_}{errors} } keys %$facts } ) );
    }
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
exact title and aria-label "Open the rendered page".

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

It serves the blank editor in a temporary home, extracts the real
editor script and drives it in Node's vm with DOM stubs and a
virtual clock in browser event order. No browser automation ships.
It skips where node is not available; a skip is not a pass.

=head1 WHAT USES IT

The issue 612 branch proof and the editor neighbour set beside
t/1137, t/1138 and t/16.

=head1 EXAMPLES

Type a marker, pointerdown on Play, focusout, eighty milliseconds,
click: one save carrying the marker, render opened. On master the
zero-millisecond timer submits edit first and the cells red.

=cut
