// ws-728-driver.js - issue 728: bare __proto__/constructor/
// toString identities in the served bridge library. Every
// scenario loads the library unmodified in its OWN vm realm,
// so each cell starts from a provably clean Object.prototype
// and a polluting cell cannot pollute the next. The clean
// judgement is the whole own-property census of
// Object.prototype, Object and the inherited functions a
// bare identity can resolve to, taken before the library
// loads and compared after - never a list of the three
// stamps already known.
//
// Usage: node ws-728-driver.js <library-file>
// Output: lines of "OBS <phase> <json>".
'use strict';
const fs = require('fs');
const vm = require('vm');
const util = require('util');
const source = fs.readFileSync(process.argv[2], 'utf8');
function obs(n, v) { process.stdout.write('OBS ' + n + ' ' + JSON.stringify(v) + '\n'); }

function realm() {
  const errors = [], timers = [], sockets = [];
  class FakeWS {
    constructor() { sockets.push(this); this.readyState = 0; this.sent = []; this._l = {}; }
    addEventListener(t, fn) { (this._l[t] = this._l[t] || []).push(fn); }
    removeEventListener() {}
    _fire(t, e) { const p = this['on' + t]; if (typeof p === 'function') p.call(this, e); for (const fn of this._l[t] || []) fn.call(this, e); }
    send(d) { this.sent.push(String(d)); }
    close() { this.readyState = 3; this._fire('close', {}); }
    openNow() { this.readyState = 1; this._fire('open', {}); }
    frame(identity, payload, extra) {
      this._fire('message', { data: JSON.stringify(Object.assign({ identity, payload }, extra || {})) });
    }
  }
  const ctx = {
    console: { error: (...a) => errors.push(a), log() {}, warn() {} },
    location: { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' },
    WebSocket: FakeWS,
    setTimeout: (fn, ms) => { timers.push({ fn, ms, kind: 'timeout' }); return timers.length; },
    setInterval: (fn, ms) => { timers.push({ fn, ms, kind: 'interval' }); return timers.length; },
    clearTimeout() {}, clearInterval() {},
  };
  ctx.window = ctx; ctx.globalThis = ctx;
  vm.createContext(ctx);
  // Generic census: Object.prototype, Object, and EVERY
  // inherited member a bare identity can resolve to - the
  // member list is derived in-realm from
  // Object.getOwnPropertyNames(Object.prototype) (constructor
  // included there, and named again below), never a hand list,
  // so a stamp on any inherited function, or on the __proto__
  // accessor pair, is seen.
  const census = () => vm.runInContext(`(function () {
    function own(v) { return (typeof v === 'function' || (v && typeof v === 'object'))
      ? Object.getOwnPropertyNames(v).sort() : String(v); }
    var members = Object.create(null);
    Object.getOwnPropertyNames(Object.prototype).sort().forEach(function (n) {
      var d = Object.getOwnPropertyDescriptor(Object.prototype, n);
      members[n] = d.get || d.set
        ? { get: own(d.get), set: own(d.set) } : own(d.value);
    });
    return JSON.stringify({
      proto: Object.getOwnPropertyNames(Object.prototype).sort(),
      object: Object.getOwnPropertyNames(Object).sort(),
      constructor: own(({}).constructor),
      members: members,
      fresh: Object.keys({}),
      stamps: [({}).wireSpelling, ({}).live, ({}).serverEnded,
        ({}).handlers, ({}).pageHandlers, ({}).retainedPageHandlers]
        .map(function (v) { return v === undefined ? null : String(v); })
    });
  })()`, ctx);
  const before = census();
  vm.runInContext(source, ctx);
  ctx.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
  sockets[0].openNow();
  return { ctx, lib: ctx.D2WS, sock: sockets[0], sockets, errors, timers,
           clean: () => census() === before, census, before };
}
function attempt(fn) { try { fn(); return null; } catch (e) { return String(e && e.message || e); } }
// A normal prefixed subscription beside the hostile identity,
// so every cell proves the library was live and routing, and
// still routes afterwards - a dead library cannot pass clean.
function control(r, tag) {
  const got = [];
  r.lib.subscribe('ws:collector:ctl728', (f) => got.push(f.raw));
  r.sock.frame('ws:collector:ctl728', 'ctl-' + tag);
  return got;
}

// Derived, not listed: every own name of Object.prototype
// plus constructor (already among them; the union is kept so
// the class is whole by construction). A blocklist of the
// five words first probed reds on the rest.
const HOSTILE = [...new Set(
  Object.getOwnPropertyNames(Object.prototype).concat(['constructor']))].sort();
obs('hostileList', { list: HOSTILE });
const FRAMES = {
  ordinary: (r, id) => r.sock.frame(id, 'ordinary-728'),
  closing: (r, id) => r.sock.frame(id, 'closing-728', { kind: 'closing' }),
  refusal: (r, id) => r.sock.frame(id, 'Subscription refused: no', { kind: 'refusal' }),
  sendRefusal: (r, id) => r.sock.frame(id, 'Send refused: no', { kind: 'refusal', refusal_kind: 'send' }),
  legacyRefusal: (r, id) => r.sock.frame(id, 'Subscription refused: legacy'),
};
for (const id of HOSTILE) {
  for (const [kind, send] of Object.entries(FRAMES)) {
    const r = realm();
    const preClean = r.clean();
    const got = control(r, 'pre');
    const err = attempt(() => send(r, id));
    r.sock.frame('ws:collector:ctl728', 'ctl-post');
    obs('frame_' + id + '_' + kind, { preClean, err, clean: r.clean(),
      control: got, census: r.clean() ? null : r.census() });
  }
  // subscribe with a handler, subscribe bare, unsubscribe
  // held and unheld: each its own realm.
  let r = realm(); let got = control(r, 'pre');
  let err = attempt(() => r.lib.subscribe(id, () => {}));
  r.sock.frame('ws:collector:ctl728', 'ctl-post');
  obs('subscribe_' + id, { err, clean: r.clean(), control: got, sent: r.sock.sent });

  r = realm(); got = control(r, 'pre');
  err = attempt(() => r.lib.subscribe(id));
  r.sock.frame('ws:collector:ctl728', 'ctl-post');
  obs('subscribeBare_' + id, { err, clean: r.clean(), control: got });

  r = realm(); got = control(r, 'pre');
  err = attempt(() => r.lib.unsubscribe(id));
  r.sock.frame('ws:collector:ctl728', 'ctl-post');
  obs('unsubscribeUnheld_' + id, { err, clean: r.clean(), control: got });

  r = realm(); got = control(r, 'pre');
  err = attempt(() => { r.lib.subscribe(id, () => {}); r.lib.unsubscribe(id); r.lib.unsubscribe(id); });
  r.sock.frame('ws:collector:ctl728', 'ctl-post');
  obs('subscribeUnsubscribe_' + id, { err, clean: r.clean(), control: got });

  // Frames after a hostile subscribe: the entry, however the
  // fix holds or refuses it, must never be the prototype.
  r = realm(); got = control(r, 'pre');
  err = attempt(() => { r.lib.subscribe(id, () => {});
    FRAMES.ordinary(r, id); FRAMES.closing(r, id); FRAMES.refusal(r, id); });
  r.sock.frame('ws:collector:ctl728', 'ctl-post');
  obs('heldFrames_' + id, { err, clean: r.clean(), control: got });
}

// Normal behaviour unchanged, whole: ordinary, closing,
// refusal ends liveness, send refusal does not, unsubscribe
// stops delivery, colon command routing.
{
  const r = realm(); const got = [];
  r.lib.subscribe('ws:collector:flow728', (f) => got.push([f.raw, f.kind || null]));
  r.sock.frame('ws:collector:flow728', 'one');
  r.sock.frame('ws:collector:flow728', 'stop', { kind: 'closing' });
  r.sock.frame('ws:collector:flow728', 'two');
  const refused = [];
  r.lib.subscribe('ws:collector:ref728', (f) => refused.push(f.raw));
  r.sock.frame('ws:collector:ref728', 'Subscription refused: no', { kind: 'refusal' });
  r.sock.frame('ws:collector:ref728', 'after-refusal');
  const sendRef = [];
  r.lib.subscribe('ws:collector:send728', (f) => sendRef.push(f.raw));
  r.sock.frame('ws:collector:send728', 'Send refused: no', { kind: 'refusal', refusal_kind: 'send' });
  r.sock.frame('ws:collector:send728', 'still-live');
  r.lib.unsubscribe('ws:collector:send728');
  r.sock.frame('ws:collector:send728', 'after-unsubscribe');
  obs('normal', { got, refused, sendRef, clean: r.clean(), sent: r.sock.sent });
}

// The other identity dictionaries, exercised where a page can
// reach them: colon declarations whose name or base command
// is a hostile word (latestByGroup, groupDeclarations,
// groupRollbackCount keyed name + newline + base;
// declarationFrame, refusedDeclarations,
// confirmedDeclarations, spellingMarks keyed by the whole
// prefixed identity), a refusal rollback, a closing, and a
// reconnect replay (rejoinedIds keyed by the prefixed bare
// form). Delivery must stand and the realm stay clean.
for (const [tag, id] of [
  ['protoName', 'ws:cmd:__proto__:fix728.echo'],
  ['ctorName', 'ws:cmd:constructor:fix728.echo'],
  ['protoBase', 'ws:cmd:name728:__proto__'],
  ['toStringName', 'ws:cmd:toString:fix728.echo'],
]) {
  const r = realm(); const got = [];
  const err = attempt(() => {
    r.lib.subscribe(id, (f) => got.push(f.raw));
    r.sock.frame(id, 'declared-' + tag);
    r.sock.frame(id, 'Subscription refused: no', { kind: 'refusal' });
    r.lib.subscribe(id, (f) => got.push('again:' + f.raw));
    r.sock.frame(id, 'revived-' + tag);
  });
  obs('group_' + tag, { err, got, clean: r.clean() });

  const r2 = realm(); const got2 = [];
  let replay = null;
  const err2 = attempt(() => {
    r2.lib.subscribe(id, (f) => got2.push(f.raw));
    r2.sock.frame(id, 'before-drop');
    r2.sock.close();
    // Fire the standing reconnect timer by hand.
    const t = r2.timers.filter((x) => x.kind === 'timeout').pop();
    if (t) t.fn();
    const next = r2.sockets[r2.sockets.length - 1];
    if (next !== r2.sock) { next.openNow(); replay = next.sent.slice(); }
  });
  obs('replay_' + tag, { err: err2, got: got2, replay, clean: r2.clean() });
}

// One plain bare control: a non-ws: identity that is not an
// inherited member subscribes, is sent, delivers, and
// unsubscribe stops it - so a fix dropping every non-ws:
// identity reds. Hostile delivery itself is not required.
{
  const r = realm(); const got = [];
  const err = attempt(() => {
    r.lib.subscribe('plainbare728', (f) => got.push(f.raw));
    r.sock.frame('plainbare728', 'hello-bare');
    r.lib.unsubscribe('plainbare728');
    r.sock.frame('plainbare728', 'after-unsubscribe-bare');
  });
  obs('bare', { err, got, sent: r.sock.sent, clean: r.clean() });
}

// Console hygiene: the identity is its own argument, never
// part of the format string, and the error is always shown
// whole however many format specifiers the identity carries.
for (const [tag, id] of [
  ['s', 'ws:collector:%s728'], ['o', 'ws:collector:%o728'],
  ['c', 'ws:collector:%c728'], ['all', 'ws:collector:%s%o%c%%728'],
  ['plain', 'ws:collector:plain728'],
]) {
  const r = realm(); const survivor = [];
  r.lib.subscribe(id, () => { throw new Error('boom-728-' + tag); });
  r.lib.subscribe(id, (f) => survivor.push(f.raw));
  r.sock.frame(id, 'payload-' + tag);
  const call = r.errors[r.errors.length - 1] || [];
  obs('console_' + tag, {
    identity: id,
    argc: call.length,
    first: typeof call[0] === 'string' ? call[0] : String(call[0]),
    identityOwnArg: call.some((a) => a === id),
    errorOwnArg: call.some((a) => a && a.message === 'boom-728-' + tag),
    formatted: util.format(...call),
    survivor, clean: r.clean(),
  });
}
process.exit(0);
