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
  console.log(JSON.stringify({ states, staleClosed, sockets: FakeWS.all.length, replayed, reconnectDelay, sharedSettled, replaySent }));
  process.exit(0);
})();
