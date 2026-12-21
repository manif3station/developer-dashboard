// ws-744-driver.js - issue 744: plain unsubscribe after a
// command closing, then immediate subscribe of the same
// identity, must not lose the fresh stream.
//
// The served library runs unmodified in its own vm realm per
// scenario, against a deterministic server MODEL, never a
// script of frames the client is assumed to draw: the model
// holds subscriptions, a command closing detaches and frees
// the identity (a collector closing does not), a leave for
// an identity not held draws the server's exact
// not-subscribed refusal (WebSocket.pm), a leave held is
// accepted silently, and a subscribe is accepted (and held)
// unless the scenario stages a genuine refusal. Verbs queue
// on the socket and are processed in wire order only when
// the scenario pumps, so "same turn, before the refusal
// arrives" is exact by construction, with no sleep and no
// timing window. That shape is what lets either ruled fix
// pass: sending no verb for an ended entry (no refusal is
// then owed, and none is invented here) or arming the
// stale-refusal shield (the refusal arrives, in order,
// ahead of the fresh frames, and is recorded in the server
// log - the frame build 1451 could not show).
//
// Usage: node ws-744-driver.js <library-file>
// Output: lines of "OBS <phase> <json>".
'use strict';
const fs = require('fs');
const vm = require('vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
function obs(n, v) { process.stdout.write('OBS ' + n + ' ' + JSON.stringify(v) + '\n'); }

function realm() {
  const sockets = [];
  let timerSeq = 0;
  const timers = new Map();
  class FakeWS {
    constructor() { sockets.push(this); this.readyState = 0; this.sent = []; this.queue = []; this._l = {}; }
    addEventListener(t, fn) { (this._l[t] = this._l[t] || []).push(fn); }
    removeEventListener() {}
    _fire(t, e) { const p = this['on' + t]; if (typeof p === 'function') p.call(this, e); for (const fn of this._l[t] || []) fn.call(this, e); }
    send(d) { this.sent.push(String(d)); this.queue.push(String(d)); }
    close() { this.readyState = 3; this._fire('close', {}); }
    openNow() { this.readyState = 1; this._fire('open', {}); }
    frame(identity, payload, extra) {
      this._fire('message', { data: JSON.stringify(Object.assign({ identity, payload }, extra || {})) });
    }
  }
  const ctx = {
    console: { error() {}, log() {}, warn() {} },
    location: { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' },
    WebSocket: FakeWS,
    setTimeout: (fn, ms) => { const id = ++timerSeq; timers.set(id, { fn, ms, kind: 'timeout' }); return id; },
    setInterval: (fn, ms) => { const id = ++timerSeq; timers.set(id, { fn, ms, kind: 'interval' }); return id; },
    clearTimeout: (id) => timers.delete(id),
    clearInterval: (id) => timers.delete(id),
  };
  ctx.window = ctx; ctx.globalThis = ctx;
  vm.createContext(ctx);
  vm.runInContext(source, ctx);
  ctx.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
  sockets[0].openNow();

  // The server model. held is this connection's subscriptions;
  // log is every frame the server emitted, in wire order;
  // refuseNext stages one genuine subscribe refusal, and
  // refuseAfter one for a later subscribe of the same verb
  // (skip subscribes accepted first), so a cycle's final
  // subscribe can be refused without refusing its first.
  const server = {
    held: new Set(), log: [], refuseNext: new Map(),
    refuseAfter: new Map(),
    emit(sock, identity, payload, extra) {
      this.log.push({ identity, payload, kind: (extra || {}).kind || null });
      sock.frame(identity, payload, extra);
    },
    pump(sock) {
      while (sock.queue.length) {
        const verb = sock.queue.shift();
        if (verb.indexOf('unsubscribe ') === 0) {
          const id = verb.slice('unsubscribe '.length);
          if (this.held.has(id)) this.held.delete(id);   // accepted silently
          else this.emit(sock, id,
            "Subscription refused: this connection is not subscribed to '" + id + "'",
            { kind: 'refusal', refusal_kind: 'subscription' });
        } else if (verb.indexOf('ws:') === 0) {
          const later = this.refuseAfter.get(verb);
          if (later && later.skip > 0) {
            later.skip -= 1;   // this subscribe accepted whole
            this.held.add(verb);
          } else if (later) {
            this.refuseAfter.delete(verb);
            this.emit(sock, verb, later.words,
              { kind: 'refusal', refusal_kind: 'subscription' });
          } else if (this.refuseNext.has(verb)) {
            // The scenario stages the server's real words
            // (WebSocket.pm), in the real envelope.
            const words = this.refuseNext.get(verb);
            this.refuseNext.delete(verb);
            this.emit(sock, verb, words,
              { kind: 'refusal', refusal_kind: 'subscription' });
          } else this.held.add(verb);
        }
        // Anything else (liveness and the like) is not a
        // subscription verb and draws nothing here.
      }
    },
    // A producer's frames, only for an identity actually
    // held - the premise is the caller's to record.
    stream(sock, id, frames) {
      for (const f of frames) {
        if (f.kind === 'closing' && id.indexOf('ws:collector') !== 0) {
          this.held.delete(id);   // command finalise frees it
        }
        this.emit(sock, id, f.payload, f.kind ? { kind: f.kind } : undefined);
      }
    },
  };
  return { ctx, lib: ctx.D2WS, sock: sockets[0], sockets, server,
    flushTimeouts() {
      // Run standing one-shot timers (the reconnect) in
      // arming order; intervals (staleness) never run.
      for (const [id, t] of [...timers]) {
        if (t.kind === 'timeout' && timers.has(id)) { timers.delete(id); t.fn(); }
      }
    } };
}

const A = 'ws:cmd:a744:fix744.echo';
const B = 'ws:cmd:b744:fix744.echo';
const C = 'ws:collector:c744';
const D = 'ws:cmd:d744:fix744.echo';
// Real genuine refusals, WebSocket.pm: unknown command
// names the command, a just-run command could not be
// started, unknown collector names the collector.
const UNKNOWN_CMD = "Subscription refused: unknown command 'fix744.echo'";
const NOT_STARTED = "Subscription refused: command 'fix744.echo' could not be started";
const UNKNOWN_COLL = "Subscription refused: unknown collector 'c744'";
// One handler per record list, reused on every subscribe:
// a fresh arrow each time would register again and double
// every later delivery.
const handlers = new WeakMap();
function handler(got) {
  if (!handlers.has(got)) handlers.set(got, (f) => got.push(f.raw));
  return handlers.get(got);
}
function ended(r, id, got, tag) {
  // Subscribe, held, one output, command closing delivered.
  r.lib.subscribe(id, handler(got));
  r.server.pump(r.sock);
  const heldBefore = r.server.held.has(id);
  r.server.stream(r.sock, id, [
    { payload: 'first-' + tag },
    { payload: 'closing-' + tag, kind: 'closing' }]);
  return { heldBefore, heldAfterClosing: r.server.held.has(id) };
}

// 1. The deciding road, twice over: a fix that shields once
// and leaves the second cycle bare reds on cycle two.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'one');
  const sentBefore = r.sock.sent.length;
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));   // same turn
  const verbs = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  const heldFresh = r.server.held.has(A);
  const logAtFresh = r.server.log.map((f) => f.payload);
  r.server.stream(r.sock, A, [
    { payload: 'fresh-start-744' }, { payload: 'fresh-mid-744' },
    { payload: 'fresh-terminal-744', kind: 'closing' }]);
  // Cycle two, same identity, same turn again.
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const heldSecond = r.server.held.has(A);
  r.server.stream(r.sock, A, [
    { payload: 'second-start-744' },
    { payload: 'second-terminal-744', kind: 'closing' }]);
  obs('deciding', { pre, verbs, heldFresh, heldSecond, got, logAtFresh,
    log: r.server.log.map((f) => f.payload) });
}

// 2. Reconnect replay of the fresh entry: live entries
// replay, so the falsely not-live entry is skipped whole.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'replay');
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const heldFresh = r.server.held.has(A);
  r.server.stream(r.sock, A, [{ payload: 'fresh-before-drop-744' }]);
  r.sock.readyState = 3; r.sock._fire('close', {});
  r.flushTimeouts();
  const next = r.sockets[r.sockets.length - 1];
  const made = r.sockets.length;
  if (next !== r.sock) next.openNow();
  obs('replay', { pre, heldFresh, got, sockets: made,
    replay: next === r.sock ? [] : next.sent.slice() });
}

// 3. Genuine refusal, no closing anywhere: liveness clears,
// proved two ways - a later frame is not delivered and a
// fresh subscribe really sends its verb again.
{
  const r = realm(); const got = [];
  r.server.refuseNext.set(A, UNKNOWN_CMD);
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  r.sock.frame(A, 'after-genuine-744');
  const sentBefore = r.sock.sent.length;
  r.lib.subscribe(A, handler(got));
  const resent = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  r.server.stream(r.sock, A, [{ payload: 'accepted-after-744' }]);
  obs('genuine', { held, got, resent });
}

// 4. The fresh subscribe itself genuinely refused, behind
// whatever the ended leave drew: a shield may consume the
// stale refusal, never this one.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'freshrefused');
  r.server.refuseNext.set(A, NOT_STARTED);
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  r.sock.frame(A, 'after-fresh-refusal-744');
  const sentBefore = r.sock.sent.length;
  r.lib.subscribe(A, handler(got));
  const resent = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  r.server.stream(r.sock, A, [{ payload: 'recovered-744' }]);
  obs('freshRefused', { pre, held, got, resent,
    log: r.server.log.map((f) => f.payload) });
}

// 5. resubscribe control, unchanged.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'resub');
  r.lib.resubscribe(A);
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  r.server.stream(r.sock, A, [
    { payload: 'resub-start-744' },
    { payload: 'resub-terminal-744', kind: 'closing' }]);
  obs('resubscribe', { pre, held, got });
}

// 6. Live unsubscribe, unchanged: held, leave accepted
// silently, delivery stops, a later subscribe works.
{
  const r = realm(); const got = [];
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  r.server.stream(r.sock, A, [{ payload: 'live-one-744' }]);
  r.lib.unsubscribe(A);
  r.server.pump(r.sock);
  const heldAfterLeave = r.server.held.has(A);
  r.sock.frame(A, 'while-unsubscribed-744');
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  r.server.stream(r.sock, A, [{ payload: 'live-again-744' }]);
  obs('liveUnsub', { heldAfterLeave, got,
    refusals: r.server.log.filter((f) => f.kind === 'refusal').length });
}

// 6b. The command twin of the collector genuine cell
// (Iris): live and held, no closing anywhere, plain
// unsubscribe accepted silently, immediate subscribe
// genuinely refused. No stale exception may be armed by
// a live command leave - a shield armed on ANY command
// unsubscribe swallows this refusal, delivers a later
// frame to the falsely live entry and resends nothing.
{
  const r = realm(); const got = [];
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const heldBefore = r.server.held.has(A);
  r.server.stream(r.sock, A, [{ payload: 'held-live-744' }]);
  r.server.refuseNext.set(A, NOT_STARTED);
  const sentBefore = r.sock.sent.length;
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));   // same turn
  const verbs = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  r.sock.frame(A, 'after-live-refusal-744');
  const beforeResend = r.sock.sent.length;
  r.lib.subscribe(A, handler(got));
  const resent = r.sock.sent.slice(beforeResend);
  r.server.pump(r.sock);
  r.server.stream(r.sock, A, [{ payload: 'live-recovered-744' }]);
  obs('liveRefused', { heldBefore, verbs, held, got, resent,
    refusals: r.server.log.filter((f) => f.kind === 'refusal')
      .map((f) => f.payload) });
}

// 7. Collector closing: the producer stands and the
// subscription stays held, so the leave is accepted and no
// stale exception may be armed - proved by the genuine
// refusal cell beside it.
{
  const r = realm(); const got = [];
  r.lib.subscribe(C, handler(got));
  r.server.pump(r.sock);
  r.server.stream(r.sock, C, [
    { payload: 'collector-one-744' },
    { payload: 'collector-stop-744', kind: 'closing' }]);
  const heldAfterStop = r.server.held.has(C);
  r.lib.unsubscribe(C);
  r.lib.subscribe(C, handler(got));
  r.server.pump(r.sock);
  const heldFresh = r.server.held.has(C);
  r.server.stream(r.sock, C, [{ payload: 'collector-fresh-744' }]);
  obs('collector', { heldAfterStop, heldFresh, got,
    refusals: r.server.log.filter((f) => f.kind === 'refusal').length });
}
{
  const r = realm(); const got = [];
  r.lib.subscribe(C, handler(got));
  r.server.pump(r.sock);
  r.server.stream(r.sock, C, [{ payload: 'collector-stop-744', kind: 'closing' }]);
  r.server.refuseNext.set(C, UNKNOWN_COLL);
  r.lib.unsubscribe(C);
  r.lib.subscribe(C, handler(got));
  r.server.pump(r.sock);
  r.sock.frame(C, 'after-collector-refusal-744');
  const sentBefore = r.sock.sent.length;
  r.lib.subscribe(C, handler(got));
  obs('collectorRefused', { got, resent: r.sock.sent.slice(sentBefore) });
}

// 8. Delayed subscribe: the leave's answer, if one was
// owed, lands before the subscribe is made.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'delayed');
  r.lib.unsubscribe(A);
  r.server.pump(r.sock);          // refusal arrives here
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  r.server.stream(r.sock, A, [{ payload: 'delayed-fresh-744' }]);
  obs('delayed', { pre, held, got });
}

// 9. Different identity in the same turn.
{
  const r = realm(); const gotA = []; const gotB = [];
  const pre = ended(r, A, gotA, 'other');
  r.lib.unsubscribe(A);
  r.lib.subscribe(B, handler(gotB));
  r.server.pump(r.sock);
  const heldB = r.server.held.has(B);
  r.server.stream(r.sock, B, [{ payload: 'other-fresh-744' }]);
  obs('other', { pre, heldB, gotA, gotB });
}

// 10. Double unsubscribe after closing, then subscribe.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'double');
  r.lib.unsubscribe(A);
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  r.server.stream(r.sock, A, [{ payload: 'double-fresh-744' }]);
  obs('double', { pre, held, got });
}

// 11. Ended and left, never revived: nothing delivered
// afterwards, nothing throws.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'left');
  let err = null;
  try { r.lib.unsubscribe(A); r.server.pump(r.sock); }
  catch (e) { err = String(e && e.message || e); }
  r.sock.frame(A, 'after-left-744');
  obs('left', { pre, err, got });
}

// 12. Cross-identity (Iris): a genuine refusal for B queued
// AHEAD of the ended A leave and fresh A, same turn. The
// existing different-identity cell subscribes B after the
// leave and accepted, so the stale refusal is first and
// consumes any shield; here B's genuine refusal is first in
// wire order. A shield armed correctly on the ended leave
// but consulted socket-wide swallows B's refusal (falsely
// live, nothing resent) and A's stale refusal then clears A
// - both identities wrong. Per-entry, no-verb and
// shape-correlated fixes all stand: B cleared and resent
// exact, A fresh delivered. This discharges command and
// collector cross-talk at the seam (a socket-wide
// exception), no collector twin.
{
  const r = realm(); const gotA = []; const gotB = [];
  const pre = ended(r, A, gotA, 'cross');
  r.server.refuseNext.set(B, NOT_STARTED);
  const sentBefore = r.sock.sent.length;
  r.lib.subscribe(B, handler(gotB));   // refused, first
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(gotA));   // same turn
  const verbs = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  const heldA = r.server.held.has(A);
  const heldB = r.server.held.has(B);
  const refusals = r.server.log.filter((f) => f.kind === 'refusal')
    .map((f) => f.identity + '|' + f.payload);
  r.sock.frame(B, 'after-cross-refusal-744');
  r.server.stream(r.sock, A, [
    { payload: 'cross-fresh-744' },
    { payload: 'cross-terminal-744', kind: 'closing' }]);
  const beforeResend = r.sock.sent.length;
  r.lib.subscribe(B, handler(gotB));
  const resent = r.sock.sent.slice(beforeResend);
  r.server.pump(r.sock);
  r.server.stream(r.sock, B, [{ payload: 'cross-recovered-744' }]);
  obs('crosstalk', { pre, verbs, heldA, heldB, refusals, gotA, gotB, resent });
}

// 13. Two ended commands (Iris): A and D both held then
// closing, same turn unsubscribe both then subscribe both.
// The only cell arming two shields in one realm: a
// single-slot shield (arming one clears the other, or
// consuming one stale refusal clears all) loses one fresh
// stream, while per-entry, no-verb and shape-correlated
// fixes deliver both.
{
  const r = realm(); const gotA = []; const gotD = [];
  const preA = ended(r, A, gotA, 'two-a');
  const preD = ended(r, D, gotD, 'two-d');
  const sentBefore = r.sock.sent.length;
  r.lib.unsubscribe(A);
  r.lib.unsubscribe(D);
  r.lib.subscribe(A, handler(gotA));
  r.lib.subscribe(D, handler(gotD));   // same turn
  const verbs = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  const heldA = r.server.held.has(A);
  const heldD = r.server.held.has(D);
  const refusals = r.server.log.filter((f) => f.kind === 'refusal')
    .map((f) => f.identity + '|' + f.payload);
  r.server.stream(r.sock, A, [
    { payload: 'two-a-fresh-744' },
    { payload: 'two-a-terminal-744', kind: 'closing' }]);
  r.server.stream(r.sock, D, [
    { payload: 'two-d-fresh-744' },
    { payload: 'two-d-terminal-744', kind: 'closing' }]);
  obs('twoEnded', { preA, preD, verbs, heldA, heldD, refusals, gotA, gotD });
}

// 14. Second cycle before any answer (hostile): ended,
// unsubscribe, subscribe, unsubscribe, subscribe, all one
// turn. The first leave's refusal is still in flight when
// the second (held, silently accepted) leave is made, so a
// shield assignment that re-judges ended-ness alone clears
// the armed exception and the stale refusal then drops the
// final fresh stream the server holds.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'cycle');
  const sentBefore = r.sock.sent.length;
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  const verbs = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  const refusals = r.server.log.filter((f) => f.kind === 'refusal')
    .map((f) => f.payload);
  r.server.stream(r.sock, A, [
    { payload: 'cycle-fresh-744' },
    { payload: 'cycle-terminal-744', kind: 'closing' }]);
  obs('cycle', { pre, verbs, held, refusals, got });
}

// 15. Cycle plus genuine final (Iris): the cycle of 14, but
// the final subscribe is genuinely refused - ended,
// unsubscribe, subscribe accepted, unsubscribe held and
// silently accepted, final subscribe refused
// could-not-be-started, all one turn. The refusal is staged
// for the second subscribe, not the first. Refusals in wire
// order are the stale not-subscribed (where a leave went
// out) then the genuine one, and the genuine one must clear
// liveness whole: a shield that counts each unsubscribe
// where ended or a shield already stands, spent one per
// refusal of any shape, holds a leftover count from the
// cycle and swallows it (later frame delivered to the
// falsely live entry, nothing resent). Preserve-armed,
// counted-ended, shape-correlated counting and no-verb all
// stand. Not widened: an intermediate subscribe genuinely
// refused same turn is the general generation problem,
// standing beyond 744 and not claimed here.
{
  const r = realm(); const got = [];
  const pre = ended(r, A, got, 'cyclerefused');
  r.server.refuseAfter.set(A, { skip: 1, words: NOT_STARTED });
  const sentBefore = r.sock.sent.length;
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  r.lib.unsubscribe(A);
  r.lib.subscribe(A, handler(got));
  const verbs = r.sock.sent.slice(sentBefore);
  r.server.pump(r.sock);
  const held = r.server.held.has(A);
  const refusals = r.server.log.filter((f) => f.kind === 'refusal')
    .map((f) => f.payload);
  r.sock.frame(A, 'after-cycle-refusal-744');
  const beforeResend = r.sock.sent.length;
  r.lib.subscribe(A, handler(got));
  const resent = r.sock.sent.slice(beforeResend);
  r.server.pump(r.sock);
  r.server.stream(r.sock, A, [{ payload: 'cycle-recovered-744' }]);
  obs('cycleRefused', { pre, verbs, held, refusals, got, resent });
}
