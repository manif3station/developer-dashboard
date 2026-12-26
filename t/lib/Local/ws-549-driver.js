// Issue 549 client half: a stale socket is closed and the
// library reconnects, never left permanent. Date.now is
// advanced so the 45 second threshold is judged without
// waiting it out; timers stay real.
'use strict';
const fs = require('fs');
const source = fs.readFileSync(process.argv[2], 'utf8');
let now = Date.now();
const realNow = Date.now;
Date.now = () => now;
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }
class FakeWS {
  constructor() { this.bornAt = realNow(); FakeWS.all.push(this); this.readyState = 0; this.sent = []; this.wireSent = []; this._l = {}; this.closed = false; }
  addEventListener(t, fn) { (this._l[t] = this._l[t] || []).push(fn); }
  removeEventListener() {}
  _fire(t, e) { const p = this['on' + t]; if (typeof p === 'function') p.call(this, e); for (const fn of this._l[t] || []) fn.call(this, e); }
  send(d) {
    const wire = String(d);
    this.wireSent.push(wire);
    const declaration = /^d2-declare ([0-9]{1,20}) (ws:cmd[^\n]*)$/.exec(wire);
    this.sent.push(declaration ? declaration[2] : wire);
    if (declaration) this.frame(declaration[2], '', 'declaration', {
      declaration_id: declaration[1], run_id: 'fake-declaration-' + declaration[1]
    });
  }
  close() { this.closedAt = realNow(); this.closed = true; this.readyState = 3; this._fire('close', {}); }
  openNow() { this.readyState = 1; this._fire('open', {}); }
  frame(identity, payload, kind, extra) {
    const env = { identity, payload, ...(extra || {}) };
    if (kind) env.kind = kind;
    this._fire('message', { data: JSON.stringify(env) });
  }
}
FakeWS.all = [];
globalThis.window = globalThis;
globalThis.location = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };
globalThis.WebSocket = FakeWS;
(0, eval)(source);
(async () => {
  // Explicit close arm (Iris re-attack, 18 Dec 2026), run as
  // its own invocation so it is independent of the watchdog
  // arms: a page that closes the library itself must stay
  // closed. The transport's close is the stuck one - it
  // stands in CLOSING and never fires onclose - because a
  // watchdog that completes any stuck close without asking
  // whose close it was would resurrect a connection the
  // page deliberately ended, replaying its subscriptions.
  // The wait runs well past the five second watchdog plus
  // the standing one second timer, on both clocks, and the
  // late real close event is fired too: neither may open a
  // successor or publish a state.
  if (process.argv[3] === 'explicit-close') {
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const only = FakeWS.all[0];
    only.openNow();
    globalThis.D2WS.subscribe('ws:collector:flow549', () => {});
    let settled = 'pending', output = null;
    globalThis.D2WS.runCommand('fix549.echo', { identity: 'explicit549' })
      .then(() => { settled = 'resolved'; },
            (e) => { settled = 'rejected:' + (e && e.kind);
                     output = e && e.output; });
    only.frame('ws:cmd:explicit549:fix549.echo', 'explicit-partial');
    only.closeCalls = 0;
    only.close = function () {
      this.closeCalls++;
      if (!this.closedAt) this.closedAt = realNow();
      this.closed = true; this.readyState = 2;
    };
    // Arm the watchdog first, on a genuine stale close: a
    // cell that only ever closes explicitly never stages a
    // standing watchdog for the explicit close to cancel or
    // outrank, and would pass an implementation whose armed
    // timer fires regardless.
    now += 46000;
    for (let i = 0; i < 30 && !only.closeCalls; i++) { await sleep(100); now += 100; }
    const armed = { closeCalls: only.closeCalls,
      readyState: only.readyState, sockets: FakeWS.all.length,
      settled, states: states.slice() };
    globalThis.D2WS.close();
    await sleep(100); now += 100;
    const premise = { armed, closeCalls: only.closeCalls,
      readyState: only.readyState, sockets: FakeWS.all.length,
      settled, states: states.slice() };
    // Past every bound on both clocks: the stale threshold
    // in Date.now again, the watchdog and the standing
    // timer in real time with slack.
    now += 46000;
    const t0 = realNow();
    while (realNow() - t0 < 9000) { await sleep(100); now += 100; }
    const afterWatchdog = { sockets: FakeWS.all.length,
      states: states.slice() };
    only.readyState = 3; only._fire('close', {});
    await sleep(1500); now += 1500;
    console.log(JSON.stringify({ explicit: { premise, afterWatchdog,
      sockets: FakeWS.all.length, states, settled, output,
      closeCalls: only.closeCalls } }));
    process.exit(0);
  }
  // Late frame on a stale-closing socket (CodeRabbit,
  // PR 566), its own invocation: checkStale has fired
  // stale and asked the transport to close, and the
  // transport stands in CLOSING firing nothing. A frame
  // already in flight then lands on that old socket. It
  // may still reach its handler, but it must never
  // publish open: the socket is closing under the
  // watchdog, and open would tell the page the dead
  // connection recovered, with no close or reconnect
  // state until the watchdog completes it.
  if (process.argv[3] === 'late-frame') {
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const only = FakeWS.all[0];
    only.openNow();
    const got = [];
    globalThis.D2WS.subscribe('ws:collector:flow549',
      (f) => got.push(f.raw));
    only.frame('ws:collector:flow549', 'before');
    only.closeCalls = 0;
    only.close = function () {
      this.closeCalls++;
      if (!this.closedAt) this.closedAt = realNow();
      this.closed = true; this.readyState = 2;
    };
    const statesAt = states.length;
    now += 46000;
    for (let i = 0; i < 30 && !only.closeCalls; i++) { await sleep(100); now += 100; }
    const premise = { closeCalls: only.closeCalls,
      readyState: only.readyState, sockets: FakeWS.all.length,
      states: states.slice(statesAt), got: got.slice() };
    only.frame('ws:collector:flow549', 'late');
    await sleep(150); now += 150;
    console.log(JSON.stringify({ late: { premise,
      states: states.slice(statesAt), got,
      sockets: FakeWS.all.length, readyState: only.readyState } }));
    process.exit(0);
  }
  // Old-socket frame and the successor stale clock
  // (Amazon Q, PR 566 at 2e10e9cb, mechanism trued): a
  // frame landing on the CLOSING socket before the
  // successor opens cannot delay anything, because
  // onopen stamps lastFrameAt itself. The standing hole
  // is later: onmessage is never detached and noteFrame
  // knows no socket identity, so a frame already in
  // flight on the old socket, delivered after the
  // successor stands open and silent, advances the
  // successor clock. One such frame at 44 seconds of
  // successor silence must not buy that connection a
  // fresh 45: at 46 seconds since the successor opened,
  // with no frame on the successor itself, stale must
  // fire on it. Whether the old frame reaches its
  // handler is left open, as in the late-frame arm.
  if (process.argv[3] === 'old-socket-clock') {
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const old = FakeWS.all[0];
    old.openNow();
    globalThis.D2WS.subscribe('ws:collector:flow549', () => {});
    old.frame('ws:collector:flow549', 'before');
    const stuck = (ws) => {
      ws.closeCalls = 0;
      ws.close = function () {
        this.closeCalls++;
        if (!this.closedAt) this.closedAt = realNow();
        this.closed = true; this.readyState = 2;
      };
    };
    stuck(old);
    now += 46000;
    for (let i = 0; i < 120 && FakeWS.all.length < 2; i++) {
      await sleep(100); now += 100;
    }
    const next = FakeWS.all[1];
    let premise = { sockets: FakeWS.all.length,
      oldReadyState: old.readyState, oldCloseCalls: old.closeCalls,
      states: states.slice() };
    if (next) {
      stuck(next);
      next.openNow();
      premise = { ...premise, nextReadyState: next.readyState,
        nextCloseCalls: next.closeCalls, states: states.slice() };
      // Synchronous on purpose: no stale tick may run
      // between the 44 second advance and the old frame.
      now += 44000;
      old.frame('ws:collector:flow549', 'old-late');
      now += 2000;
      for (let i = 0; i < 30 && !next.closeCalls; i++) {
        await sleep(100); now += 100;
      }
    }
    console.log(JSON.stringify({ oldClock: { premise,
      sockets: FakeWS.all.length,
      nextCloseCalls: next ? next.closeCalls : null,
      nextReadyState: next ? next.readyState : null,
      states } }));
    process.exit(0);
  }
  // A resubscribed inactive entry keeps its page ownership
  // (CodeRabbit, PR 566), its own invocation. A shared
  // helper completes, so the entry stands inactive with
  // the page handler retained; the page unsubscribes the
  // inactive entry and then resubscribes it, which revives
  // the subscription for that same handler. A helper on
  // the revived identity then times out: its cleanup must
  // read the page's interest as standing again and send
  // no leave, and frames must still reach the page.
  if (process.argv[3] === 'resubscribed-page') {
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const only = FakeWS.all[0];
    only.openNow();
    const identity = 'ws:cmd:revived549:fix549.echo';
    const got = [];
    globalThis.D2WS.subscribe(identity, (f) => got.push(f.raw));
    let firstSettled = 'pending';
    globalThis.D2WS.runCommand('fix549.echo', { identity: 'revived549' })
      .then((v) => { firstSettled = 'resolved:' + v; },
            (e) => { firstSettled = 'rejected:' + (e && e.kind); });
    only.frame(identity, 'line1');
    only.frame(identity,
      "Command 'fix549.echo' finished - stream ended", 'closing');
    await sleep(50);
    globalThis.D2WS.unsubscribe(identity);
    const sentAtResubscribe = only.sent.length;
    globalThis.D2WS.resubscribe(identity);
    only.frame(identity, 'revived-line');
    await sleep(50);
    const premise = { firstSettled, got: got.slice(),
      resubscribed: only.sent.slice(sentAtResubscribe) };
    const sentAtHelper = only.sent.length;
    let secondSettled = 'pending';
    globalThis.D2WS.runCommand('fix549.echo',
      { identity: 'revived549', timeoutMs: 100 })
      .then(() => { secondSettled = 'resolved'; },
            (e) => { secondSettled = 'rejected:' + (e && e.kind); });
    await sleep(400);
    const helperSent = only.sent.slice(sentAtHelper);
    only.frame(identity, 'after-timeout');
    await sleep(50);
    console.log(JSON.stringify({ revived: { premise, secondSettled,
      helperSent, leaves: helperSent.filter(
        (m) => m === 'unsubscribe ' + identity).length, got } }));
    process.exit(0);
  }
  // Short-form replay after a stale close (Ryan ruling,
  // 19 Dec 2026, on CodeRabbit's PR 566 Major): never
  // replay the short form without a fresh page declaration.
  // The short form has no attach, so its replay is an
  // ordinary subscription: where the run finished and was
  // removed while the page heard only silence, replaying
  // starts a fresh run and repeats its side effects. A
  // short-form subscription standing at the stale close -
  // the ws:cmd@ spelling and the same form spelled long,
  // name equal to command - must send nothing on the
  // successor. What the page itself declares is different:
  // a new short form declared inside the window goes out
  // on the successor, and re-declaring the stood identity
  // after the reconnect sends it again, delivering. The
  // named and collector controls prove the replay itself
  // ran, so an empty successor cannot pass this.
  if (process.argv[3] === 'short-replay') {
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const first = FakeWS.all[0];
    first.openNow();
    const short = 'ws:cmd@fix549.echo?side';
    const longShort = 'ws:cmd:fix549.other:fix549.other';
    const named = 'ws:cmd:named549:fix549.echo';
    const got = [], freshGot = [];
    globalThis.D2WS.subscribe(short, (f) => got.push(f.raw));
    globalThis.D2WS.subscribe(longShort, () => {});
    globalThis.D2WS.subscribe(named, () => {});
    globalThis.D2WS.subscribe('ws:collector:flow549', () => {});
    first.frame(short, 'before-stale');
    const premise = { sent: first.sent.slice(), got: got.slice(),
      states: states.slice() };
    async function staleCycle(ws, n) {
      now += 46000;
      for (let i = 0; i < 40 && !ws.closed; i++) { await sleep(100); now += 100; }
      const closed = ws.closed;
      return closed;
    }
    async function successor(n) {
      for (let i = 0; i < 40 && FakeWS.all.length < n; i++) { await sleep(250); now += 250; }
      const ws = FakeWS.all[n - 1];
      if (ws) { ws.openNow(); await sleep(400); now += 400; }
      return ws;
    }
    const staleClosed = await staleCycle(first, 2);
    // Declared by the page inside the window, before the
    // successor stands: a fresh declaration, not a replay.
    const windowShort = 'ws:cmd@fix549.fresh';
    globalThis.D2WS.subscribe(windowShort, (f) => freshGot.push(f.raw));
    const second = await successor(2);
    const replay = second ? second.sent.slice() : [];
    const statesAtReplay = states.slice();
    // The page re-declares the stood identity itself.
    let freshSent = [];
    if (second) {
      const at = second.sent.length;
      globalThis.D2WS.subscribe(short, (f) => got.push(f.raw));
      await sleep(200); now += 200;
      freshSent = second.sent.slice(at);
      second.frame(short, 'after-fresh');
      second.frame(windowShort, 'window-line');
      await sleep(100); now += 100;
    }
    // A second stale close judges the freshly declared
    // run the same way: standing at that close, it is not
    // replayed either, so a one-time flag cannot pass.
    let replay2 = [], staleClosed2 = false;
    if (second) {
      staleClosed2 = await staleCycle(second, 3);
      const third = await successor(3);
      replay2 = third ? third.sent.slice() : [];
    }
    console.log(JSON.stringify({ shortReplay: { premise,
      staleClosed, replay, statesAtReplay, freshSent,
      got, freshGot, staleClosed2, replay2,
      sockets: FakeWS.all.length, states } }));
    process.exit(0);
  }
  // The declared-after-stale mark must not outlive its
  // socket (hostile read, 19 Dec 2026). Five steps: a
  // socket goes stale and stands in CLOSING under the
  // watchdog; the page freshly declares a short form
  // inside that window, earning the fresh-declaration
  // mark; before the bound the page closes the library
  // itself, so that socket's close path - the one place
  // the mark was cleared - never runs; the page connects
  // again and the entry legitimately travels and stands,
  // delivering; that successor then goes stale with no
  // fresh declaration since. A leaked mark reads the old
  // declaration as fresh for this second close too,
  // leaves the entry live, and the next reconnect sends
  // the short form unasked - the side-effect repeat the
  // ruling forbids. The collector control proves the
  // final replay ran, so an empty successor cannot pass.
  if (process.argv[3] === 'stale-retire-leak') {
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const first = FakeWS.all[0];
    first.openNow();
    const short = 'ws:cmd@fix549.retire';
    const got = [];
    globalThis.D2WS.subscribe('ws:collector:flow549', () => {});
    first.closeCalls = 0;
    first.close = function () {
      this.closeCalls++;
      if (!this.closedAt) this.closedAt = realNow();
      this.closed = true; this.readyState = 2;
    };
    now += 46000;
    for (let i = 0; i < 30 && !first.closeCalls; i++) { await sleep(100); now += 100; }
    const armed = { closeCalls: first.closeCalls,
      readyState: first.readyState, sockets: FakeWS.all.length,
      states: states.slice() };
    // Fresh page declaration inside the stale-closing
    // window, then explicit close before the five second
    // watchdog bound.
    globalThis.D2WS.subscribe(short, (f) => got.push(f.raw));
    const declared = { sockets: FakeWS.all.length,
      firstSent: first.sent.slice() };
    globalThis.D2WS.close();
    await sleep(100); now += 100;
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const second = FakeWS.all[1];
    let stoodSent = [], staleClosed2 = false, replay = [];
    if (second) {
      second.openNow(); await sleep(300); now += 300;
      stoodSent = second.sent.slice();
      second.frame(short, 'stood-line');
      await sleep(100); now += 100;
      // Second stale close, no fresh declaration since the
      // run that stood on this socket.
      now += 46000;
      for (let i = 0; i < 40 && !second.closed; i++) { await sleep(100); now += 100; }
      staleClosed2 = second.closed;
      for (let i = 0; i < 40 && FakeWS.all.length < 3; i++) { await sleep(250); now += 250; }
      const third = FakeWS.all[2];
      if (third) { third.openNow(); await sleep(400); now += 400;
        replay = third.sent.slice(); }
    }
    console.log(JSON.stringify({ retireLeak: { armed, declared,
      stoodSent, got, staleClosed2, replay,
      sockets: FakeWS.all.length, states } }));
    process.exit(0);
  }
  // Retained page handlers (CodeRabbit PR 566 Major,
  // 19 Dec 2026), its own invocation. Both leave paths
  // overwrote retainedPageHandlers with the current page
  // handlers, so a leave finding none active lost the
  // saved list. Sequence one: the page unsubscribes
  // twice, then resubscribes - the second leave must not
  // empty what the first saved. Sequence two: the page
  // leaves, a helper revives the entry and its cleanup
  // leaves the live entry, then the page resubscribes -
  // the helper's leave must not empty it either. In both,
  // a later helper timeout must send no leave against a
  // subscription the page is listening to again.
  if (process.argv[3] === 'retained-handlers') {
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const only = FakeWS.all[0];
    only.openNow();
    async function helperTimeout(name) {
      let settled = 'pending';
      globalThis.D2WS.runCommand('fix549.echo',
        { identity: name, timeoutMs: 100 })
        .then(() => { settled = 'resolved'; },
              (e) => { settled = 'rejected:' + (e && e.kind); });
      await sleep(400);
      return settled;
    }
    const a = 'ws:cmd:double549:fix549.echo';
    const gotA = [];
    globalThis.D2WS.subscribe(a, (f) => gotA.push(f.raw));
    only.frame(a, 'a-before');
    globalThis.D2WS.unsubscribe(a);
    globalThis.D2WS.unsubscribe(a);
    const atResubA = only.sent.length;
    globalThis.D2WS.resubscribe(a);
    only.frame(a, 'a-revived');
    await sleep(50);
    const premiseA = { got: gotA.slice(),
      resubscribed: only.sent.slice(atResubA) };
    const atHelperA = only.sent.length;
    const settledA = await helperTimeout('double549');
    const leavesA = only.sent.slice(atHelperA).filter(
      (m) => m === 'unsubscribe ' + a).length;
    only.frame(a, 'a-after');
    const b = 'ws:cmd:helper549:fix549.echo';
    const gotB = [];
    globalThis.D2WS.subscribe(b, (f) => gotB.push(f.raw));
    only.frame(b, 'b-before');
    globalThis.D2WS.unsubscribe(b);
    const atReviveB = only.sent.length;
    const reviveSettled = await helperTimeout('helper549');
    const reviveSent = only.sent.slice(atReviveB);
    const atResubB = only.sent.length;
    globalThis.D2WS.resubscribe(b);
    only.frame(b, 'b-revived');
    await sleep(50);
    const premiseB = { got: gotB.slice(), reviveSettled, reviveSent,
      resubscribed: only.sent.slice(atResubB) };
    const atHelperB = only.sent.length;
    const settledB = await helperTimeout('helper549');
    const leavesB = only.sent.slice(atHelperB).filter(
      (m) => m === 'unsubscribe ' + b).length;
    only.frame(b, 'b-after');
    await sleep(50);
    console.log(JSON.stringify({ retained: { premiseA, settledA,
      leavesA, gotA, premiseB, settledB, leavesB, gotB } }));
    process.exit(0);
  }
  // The connection outcome after the stale mark
  // (CodeRabbit PR 566, 19 Dec 2026), its own invocation.
  // The header contract: a call still silent at the stale
  // mark rejects as connection, carrying what it
  // collected, the close completed by the five second
  // watchdog where the event never lands. Here timeoutMs
  // expires inside that watchdog window, after the mark:
  // the timer must not replace the documented outcome
  // with timeout. A control call whose timeout expires
  // before any stale mark still rejects as timeout.
  if (process.argv[3] === 'stale-timeout') {
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const only = FakeWS.all[0];
    only.openNow();
    let control = 'pending';
    globalThis.D2WS.runCommand('fix549.echo',
      { identity: 'control549', timeoutMs: 100 })
      .then(() => { control = 'resolved'; },
            (e) => { control = 'rejected:' + (e && e.kind); });
    await sleep(300);
    let settled = 'pending', output = null;
    globalThis.D2WS.runCommand('fix549.echo',
      { identity: 'staletimeout549', timeoutMs: 3000 })
      .then(() => { settled = 'resolved'; },
            (e) => { settled = 'rejected:' + (e && e.kind);
                     output = e && e.output; });
    only.frame('ws:cmd:staletimeout549:fix549.echo', 'stale-partial');
    only.closeCalls = 0;
    only.close = function () {
      this.closeCalls++;
      if (!this.closedAt) this.closedAt = realNow();
      this.closed = true; this.readyState = 2;
    };
    const pendingBefore = settled;
    now += 46000;
    for (let i = 0; i < 30 && !only.closeCalls; i++) { await sleep(100); now += 100; }
    const premise = { control, pendingBefore,
      closeCalls: only.closeCalls, readyState: only.readyState,
      sockets: FakeWS.all.length, states: states.slice() };
    // Past timeoutMs and the watchdog bound alike.
    for (let i = 0; i < 100 && settled === 'pending'; i++) {
      await sleep(100); now += 100;
    }
    console.log(JSON.stringify({ staleTimeout: { premise,
      settled, output, states, sockets: FakeWS.all.length } }));
    process.exit(0);
  }

  // Server liveness eviction (Ryan ruling, 19 Dec 2026):
  // the server evicting a socket silent on the received
  // side must not restart commands, exactly as the client
  // stale close does not. Today the drop is a plain socket
  // close, so the page sees an abnormal closure identical
  // to a network drop and replays the short form as an
  // ordinary subscription - a run that finished during
  // the silence starts again, side effects and all. The
  // contract pinned here and on the wire in t/1177: the
  // eviction close frame carries application code 4001
  // with reason d2-liveness, and on that code alone the
  // client ends short-form commands standing at the close.
  // The one read-only exception is ws:cmd@d2.ws.status,
  // which replays; a lookalike command does not. An
  // ordinary drop (1006, no close frame) keeps the
  // documented replay, so the code is what distinguishes,
  // never every close.
  // The same arm under server-overflow (Ryan ruling,
  // 19 Dec 2026): the output-overflow drop carries 4002
  // d2-overflow, and the client owes it the same ending -
  // the loud code exists so a command that finished while
  // its output was discarded is never restarted. Only the
  // code and reason differ; every entry, control and wait
  // is the eviction arm's own, so the two codes cannot
  // drift apart in what they are judged on.
  if (process.argv[3] === 'server-eviction'
      || process.argv[3] === 'server-overflow') {
    const overflow = process.argv[3] === 'server-overflow';
    const states = [];
    globalThis.D2WS.onstate((s) => states.push(s));
    globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
    const first = FakeWS.all[0];
    first.openNow();
    const short = 'ws:cmd@fix549.evict?side';
    const longShort = 'ws:cmd:fix549.other:fix549.other';
    const lookalike = 'ws:cmd@d2.ws.statusx';
    const status = 'ws:cmd@d2.ws.status';
    const got = [], statusGot = [];
    globalThis.D2WS.subscribe(short, (f) => got.push(f.raw));
    globalThis.D2WS.subscribe(longShort, () => {});
    globalThis.D2WS.subscribe(lookalike, () => {});
    globalThis.D2WS.subscribe(status, (f) => statusGot.push(f.raw));
    globalThis.D2WS.subscribe('ws:cmd:named549:fix549.echo', () => {});
    globalThis.D2WS.subscribe('ws:collector:flow549', () => {});
    first.frame(short, 'before-eviction');
    first.frame(status, 'status-before');
    const premise = { sent: first.sent.slice(), got: got.slice(),
      statusGot: statusGot.slice(), states: states.slice() };
    async function successor(n) {
      for (let i = 0; i < 40 && FakeWS.all.length < n; i++) { await sleep(250); now += 250; }
      const ws = FakeWS.all[n - 1];
      if (ws) { ws.openNow(); await sleep(400); now += 400; }
      return ws;
    }
    first.readyState = 3;
    first._fire('close', overflow
      ? { code: 4002, reason: 'd2-overflow' }
      : { code: 4001, reason: 'd2-liveness' });
    const second = await successor(2);
    const replay = second ? second.sent.slice() : [];
    let freshSent = [], replayOrdinary = [];
    if (second) {
      second.frame(status, 'status-after-eviction');
      const at = second.sent.length;
      globalThis.D2WS.subscribe(short, (f) => got.push(f.raw));
      await sleep(200); now += 200;
      freshSent = second.sent.slice(at);
      second.frame(short, 'after-fresh');
      await sleep(100); now += 100;
      // Ordinary drop control: no eviction code, the
      // documented replay stands for the run the page
      // itself declared on this socket.
      second.readyState = 3;
      second._fire('close', { code: 1006, reason: '' });
      const third = await successor(3);
      replayOrdinary = third ? third.sent.slice() : [];
    }
    console.log(JSON.stringify({ eviction: { premise, replay,
      freshSent, replayOrdinary, got, statusGot,
      sockets: FakeWS.all.length, states } }));
    process.exit(0);
  }
  const states = [];
  globalThis.D2WS.onstate((s) => states.push(s));
  globalThis.D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
  const first = FakeWS.all[0];
  first.openNow();
  globalThis.D2WS.subscribe('ws:collector:flow549', () => {});
  // Shared identity: an ordinary handler and a pending
  // one-shot call stand on the one named run. The stale
  // close rejects the call; its cleanup must not revoke
  // the ordinary handler's independently owned interest.
  globalThis.D2WS.subscribe('ws:cmd:shared549:fix549.echo', () => {});
  let sharedSettled = 'pending';
  globalThis.D2WS.runCommand('fix549.echo', { identity: 'shared549' })
    .then(() => { sharedSettled = 'resolved'; },
          (e) => { sharedSettled = 'rejected:' + (e && e.kind); });
  // Deferred retirement: a page handler and a helper share
  // A, another subscription declares replacement B, and the
  // helper aborts before B answers. B is then refused, so
  // the server kept A: the page's entry must still be live
  // and deliver, never retired by the helper's early settle.
  const deferA = 'ws:cmd:defer549:fix549.echo';
  const deferGot = [];
  globalThis.D2WS.subscribe(deferA, (f) => deferGot.push(f.raw));
  first.frame(deferA, 'before');
  const aborter = new AbortController();
  let deferSettled = 'pending';
  globalThis.D2WS.runCommand('fix549.echo',
    { identity: 'defer549', signal: aborter.signal })
    .then(() => { deferSettled = 'resolved'; },
          (e) => { deferSettled = 'rejected:' + (e && e.kind); });
  globalThis.D2WS.subscribe(deferA + '?x', () => {});
  aborter.abort();
  await sleep(50);
  first.frame(deferA + '?x',
    "Subscription refused: unknown command 'fix549.echo'", 'refusal');
  first.frame(deferA, 'after-refusal');
  const deferLeaves = first.sent.filter(
    (m) => m === 'unsubscribe ' + deferA).length;
  // Ended entry: a shared helper completes normally, so the
  // entry stands inactive, and the page then unsubscribes.
  // That leave must clear the page's interest even though
  // no verb is owed, or a helper reviving the identity
  // reads stale interest and its timeout sends no leave.
  const ended = 'ws:cmd:ended549:fix549.echo';
  globalThis.D2WS.subscribe(ended, () => {});
  let endedFirst = 'pending';
  globalThis.D2WS.runCommand('fix549.echo', { identity: 'ended549' })
    .then((v) => { endedFirst = 'resolved:' + v; },
          (e) => { endedFirst = 'rejected:' + (e && e.kind); });
  first.frame(ended, 'line1');
  first.frame(ended,
    "Command 'fix549.echo' finished - stream ended", 'closing');
  await sleep(50);
  globalThis.D2WS.unsubscribe(ended);
  let endedSecond = 'pending';
  globalThis.D2WS.runCommand('fix549.echo',
    { identity: 'ended549', timeoutMs: 100 })
    .then(() => { endedSecond = 'resolved'; },
          (e) => { endedSecond = 'rejected:' + (e && e.kind); });
  await sleep(300);
  const endedLeaves = first.sent.filter(
    (m) => m === 'unsubscribe ' + ended).length;
  const closedAt0 = realNow();
  now += 46000;
  await sleep(1600);
  const staleClosed = first.closed;
  let reconnectDelay = -1;
  for (let i = 0; i < 40 && FakeWS.all.length < 2; i++) await sleep(250);
  if (FakeWS.all.length >= 2 && first.closedAt) reconnectDelay = (FakeWS.all[1].bornAt - first.closedAt) / 1000;
  let replayed = false;
  if (FakeWS.all[1]) { FakeWS.all[1].openNow(); await sleep(400); replayed = FakeWS.all[1].sent.indexOf('ws:collector:flow549') >= 0; }
  const replaySent = FakeWS.all[1] ? FakeWS.all[1].sent : [];
  // Bounded close watchdog (Ryan ruling, 18 Dec 2026).
  // Root cause on Lucas's discriminator: a raw socket close
  // was answered in 2 ms and reconnected in 1016 ms, while
  // the library transport's close took 28757 ms on Windows,
  // its output lost and cell 60 failing 7 of 10. The library
  // armed reconnect only in onclose, so a close event that
  // never lands left the page unreconnected for ever. The
  // ruled contract: a five second close watchdog, then the
  // standing one second reconnect timer. The cells below
  // allow poll and scheduling slack over that named bound,
  // never an unbounded wait. Date.now advances with the
  // real waits here, so a watchdog on either clock is judged.
  async function waitSockets(n, maxMs) {
    const t0 = realNow();
    while (FakeWS.all.length < n && realNow() - t0 < maxMs) {
      await sleep(250); now += 250;
    }
    return FakeWS.all.length >= n;
  }
  // Iris re-attack: a watchdog cell is vacuous unless its
  // premise stands as evidence (the close was really asked,
  // the transport really stands in CLOSING firing nothing,
  // no successor and no settle yet), and the five seconds
  // must be discriminated, not merely bounded above: no
  // successor at four seconds, one after the watchdog plus
  // the standing one second timer. An immediate reconnect
  // and a ten second watchdog both fail these cells.
  async function waitReal(ms) {
    const t0 = realNow();
    while (realNow() - t0 < ms) { await sleep(100); now += 100; }
  }
  function stuckClose(ws) {
    ws.closeCalls = 0;
    ws.close = function () {
      this.closeCalls++;
      if (!this.closedAt) this.closedAt = realNow();
      this.closed = true; this.readyState = 2;
    };
  }
  const watch = {};
  const second = FakeWS.all[1];
  if (second) {
    let watchSettled = 'pending', watchOutput = null, watchMessage = null;
    globalThis.D2WS.runCommand('fix549.echo', { identity: 'watch549' })
      .then(() => { watchSettled = 'resolved'; },
            (e) => { watchSettled = 'rejected:' + (e && e.kind);
                     watchOutput = e && e.output; watchMessage = e && e.message; });
    second.frame('ws:cmd:watch549:fix549.echo', 'watch-partial');
    stuckClose(second);
    const statesAtArm = states.length;
    now += 46000;
    for (let i = 0; i < 30 && !second.closeCalls; i++) { await sleep(100); now += 100; }
    watch.stalePremise = {
      closeCalls: second.closeCalls, readyState: second.readyState,
      sockets: FakeWS.all.length, settled: watchSettled,
      states: states.slice(statesAtArm) };
    if (second.closedAt) await waitReal(Math.max(0, second.closedAt + 4000 - realNow()));
    watch.staleNoEarly = FakeWS.all.length === 2;
    watch.staleSuccessor = await waitSockets(3, 10000);
    watch.staleDelay = watch.staleSuccessor && second.closedAt
      ? (FakeWS.all[2].bornAt - second.closedAt) / 1000 : -1;
    watch.settled = watchSettled; watch.output = watchOutput;
    watch.message = watchMessage; watch.closeCalls = second.closeCalls;
    if (FakeWS.all[2]) {
      FakeWS.all[2].openNow(); await sleep(400); now += 400;
      watch.replayed = FakeWS.all[2].sent.indexOf('ws:collector:flow549') >= 0;
      const beforeLate = FakeWS.all.length, statesBefore = states.length;
      second.readyState = 3; second._fire('close', {});
      await sleep(1400); now += 1400;
      watch.lateQuiet = FakeWS.all.length === beforeLate
        && states.length === statesBefore;
      // Stuck in CLOSING on its own. Its close() is the
      // stuck one too: the standing fake close fires
      // onclose at once, so leaving it would let a
      // watchdog that merely re-asks pass on the event
      // this cell exists to withhold.
      const third = FakeWS.all[2];
      stuckClose(third);
      const closingAt = realNow();
      third.readyState = 2;
      watch.externalPremise = { closeCalls: third.closeCalls,
        readyState: third.readyState, sockets: FakeWS.all.length };
      await waitReal(4000);
      watch.externalNoEarly = FakeWS.all.length === 3;
      watch.externalSuccessor = await waitSockets(4, 10000);
      watch.externalDelay = watch.externalSuccessor
        ? (FakeWS.all[3].bornAt - closingAt) / 1000 : -1;
      if (FakeWS.all[3]) {
        FakeWS.all[3].openNow(); await sleep(300); now += 300;
        FakeWS.all[3].close();
        watch.normalPremise = { readyState: FakeWS.all[3].readyState,
          sockets: FakeWS.all.length };
        watch.normalSuccessor = await waitSockets(5, 6000);
        watch.normalDelay = watch.normalSuccessor && FakeWS.all[3].closedAt
          ? (FakeWS.all[4].bornAt - FakeWS.all[3].closedAt) / 1000 : -1;
        if (FakeWS.all[4]) {
          const fifth = FakeWS.all[4];
          fifth.openNow(); await sleep(300); now += 300;
          // onerror runs the close path and asks the
          // transport to close, but reconnect was armed
          // only in onclose - and the close path clears
          // the stale interval, so a watchdog riding
          // that interval alone never sees this socket.
          let errSettled = 'pending', errOutput = null;
          globalThis.D2WS.runCommand('fix549.echo', { identity: 'err549' })
            .then(() => { errSettled = 'resolved'; },
                  (e) => { errSettled = 'rejected:' + (e && e.kind);
                           errOutput = e && e.output; });
          fifth.frame('ws:cmd:err549:fix549.echo', 'err-partial');
          stuckClose(fifth);
          const errorAt = realNow();
          fifth._fire('error', {});
          await sleep(100); now += 100;
          watch.errorPremise = { closeCalls: fifth.closeCalls,
            readyState: fifth.readyState, sockets: FakeWS.all.length };
          await waitReal(Math.max(0, errorAt + 4000 - realNow()));
          watch.errorNoEarly = FakeWS.all.length === 5;
          watch.errorSuccessor = await waitSockets(6, 10000);
          watch.errorDelay = watch.errorSuccessor
            ? (FakeWS.all[5].bornAt - errorAt) / 1000 : -1;
          watch.errorSettled = errSettled; watch.errorOutput = errOutput;
          if (FakeWS.all[5]) {
            FakeWS.all[5].openNow(); await sleep(400); now += 400;
            watch.errorReplayed =
              FakeWS.all[5].sent.indexOf('ws:collector:flow549') >= 0;
            const b = FakeWS.all.length, sb = states.length;
            fifth.readyState = 3; fifth._fire('close', {});
            await sleep(1400); now += 1400;
            watch.errorLateQuiet = FakeWS.all.length === b && states.length === sb;
          }
        }
      }
    }
  }
  watch.sockets = FakeWS.all.length;
  watch.states = states.slice();
  console.log(JSON.stringify({ states, staleClosed, sockets: FakeWS.all.length, replayed, reconnectDelay, sharedSettled, replaySent, deferGot, deferSettled, deferLeaves, endedFirst, endedSecond, endedLeaves, watch }));
  process.exit(0);
})();
