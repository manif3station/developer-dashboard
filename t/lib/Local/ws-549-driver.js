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
  console.log(JSON.stringify({ states, staleClosed, sockets: FakeWS.all.length, replayed, reconnectDelay, sharedSettled, replaySent, deferGot, deferSettled, deferLeaves, endedFirst, endedSecond, endedLeaves }));
  process.exit(0);
})();
