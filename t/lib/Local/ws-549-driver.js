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
  constructor() { this.bornAt = realNow(); FakeWS.all.push(this); this.readyState = 0; this.sent = []; this._l = {}; this.closed = false; }
  addEventListener(t, fn) { (this._l[t] = this._l[t] || []).push(fn); }
  removeEventListener() {}
  _fire(t, e) { const p = this['on' + t]; if (typeof p === 'function') p.call(this, e); for (const fn of this._l[t] || []) fn.call(this, e); }
  send(d) { this.sent.push(String(d)); }
  close() { this.closedAt = realNow(); this.closed = true; this.readyState = 3; this._fire('close', {}); }
  openNow() { this.readyState = 1; this._fire('open', {}); }
  frame(identity, payload, kind) {
    const env = { identity, payload };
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
  const watch = {};
  const second = FakeWS.all[1];
  if (second) {
    let watchSettled = 'pending', watchOutput = null, watchMessage = null;
    globalThis.D2WS.runCommand('fix549.echo', { identity: 'watch549' })
      .then(() => { watchSettled = 'resolved'; },
            (e) => { watchSettled = 'rejected:' + (e && e.kind);
                     watchOutput = e && e.output; watchMessage = e && e.message; });
    second.frame('ws:cmd:watch549:fix549.echo', 'watch-partial');
    // A transport whose close records, enters CLOSING and
    // fires nothing, ever.
    second.closeCalls = 0;
    second.close = function () {
      this.closeCalls++; this.closedAt = realNow();
      this.closed = true; this.readyState = 2;
    };
    now += 46000;
    watch.staleSuccessor = await waitSockets(3, 14000);
    watch.staleDelay = watch.staleSuccessor && second.closedAt
      ? (FakeWS.all[2].bornAt - second.closedAt) / 1000 : -1;
    watch.settled = watchSettled; watch.output = watchOutput;
    watch.message = watchMessage; watch.closeCalls = second.closeCalls;
    if (FakeWS.all[2]) {
      FakeWS.all[2].openNow(); await sleep(400); now += 400;
      watch.replayed = FakeWS.all[2].sent.indexOf('ws:collector:flow549') >= 0;
      // The late real close event publishes and arms nothing.
      const beforeLate = FakeWS.all.length, statesBefore = states.length;
      second.readyState = 3; second._fire('close', {});
      await sleep(1400); now += 1400;
      watch.lateQuiet = FakeWS.all.length === beforeLate
        && states.length === statesBefore;
      // A transport stuck in CLOSING without the library
      // having asked: cell 58's shape, where the close was
      // the transport's own and onclose never landed.
      const third = FakeWS.all[2];
      const closingAt = realNow();
      third.readyState = 2;
      watch.externalSuccessor = await waitSockets(4, 14000);
      watch.externalDelay = watch.externalSuccessor
        ? (FakeWS.all[3].bornAt - closingAt) / 1000 : -1;
      if (FakeWS.all[3]) {
        FakeWS.all[3].openNow(); await sleep(300); now += 300;
        // Normal close unchanged: the event lands at once,
        // the standing one second timer, no watchdog double.
        FakeWS.all[3].close();
        watch.normalSuccessor = await waitSockets(5, 6000);
        watch.normalDelay = watch.normalSuccessor && FakeWS.all[3].closedAt
          ? (FakeWS.all[4].bornAt - FakeWS.all[3].closedAt) / 1000 : -1;
        if (FakeWS.all[4]) FakeWS.all[4].openNow();
        await sleep(1500); now += 1500;
      }
    }
  }
  watch.sockets = FakeWS.all.length;
  watch.states = states.slice();
  console.log(JSON.stringify({ states, staleClosed, sockets: FakeWS.all.length, replayed, reconnectDelay, sharedSettled, replaySent, deferGot, deferSettled, deferLeaves, endedFirst, endedSecond, endedLeaves, watch }));
  process.exit(0);
})();
