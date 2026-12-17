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
  constructor() { FakeWS.all.push(this); this.readyState = 0; this.sent = []; this._l = {}; this.closed = false; }
  addEventListener(t, fn) { (this._l[t] = this._l[t] || []).push(fn); }
  removeEventListener() {}
  _fire(t, e) { const p = this['on' + t]; if (typeof p === 'function') p.call(this, e); for (const fn of this._l[t] || []) fn.call(this, e); }
  send(d) { this.sent.push(String(d)); }
  close() { this.closed = true; this.readyState = 3; this._fire('close', {}); }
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
  now += 46000;
  await sleep(1600);
  const staleClosed = first.closed;
  await sleep(2500);
  console.log(JSON.stringify({ states, staleClosed, sockets: FakeWS.all.length }));
  process.exit(0);
})();
