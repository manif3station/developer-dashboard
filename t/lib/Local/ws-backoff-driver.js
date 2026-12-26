// ws-backoff-driver.js - issue 547 pins driver.
// Drives the bridge library over a scripted transport with
// captured timers: no wall clock is waited out, every
// reconnect delay the library arms is recorded exactly, and
// the driver fires each armed timer itself. A run of failed
// connections, then a successful open, then one more drop,
// so growth, the cap and the reset are all read from the
// delays themselves.
// Usage: node ws-backoff-driver.js <library-file>
'use strict';
const fs = require('fs');
const source = fs.readFileSync(process.argv[2], 'utf8');

const timers = new Map();
let nextTimer = 1;
globalThis.setTimeout = function (fn, ms) {
  const id = nextTimer++;
  timers.set(id, { fn, ms });
  return id;
};
globalThis.clearTimeout = function (id) { timers.delete(id); };
globalThis.setInterval = function () { return nextTimer++; };
globalThis.clearInterval = function () {};

const sockets = [];
class ScriptedWS {
  constructor(url) {
    this.url = url;
    this.readyState = 0;
    this.sent = [];
    sockets.push(this);
  }
  send(data) { this.sent.push(String(data)); }
  close() { this.readyState = 3; }
  deliverOpen() { this.readyState = 1; if (this.onopen) this.onopen(); }
  deliverClose() { this.readyState = 3; if (this.onclose) this.onclose(); }
  deliverError() { if (this.onerror) this.onerror(new Error('scripted')); }
}

globalThis.window = globalThis;
globalThis.location = {
  protocol: 'https:', hostname: '127.0.0.1',
  host: '127.0.0.1:7890', href: 'https://127.0.0.1:7890/',
};
globalThis.WebSocket = ScriptedWS;
delete globalThis.D2WS;
(0, eval)(source);
const lib = globalThis.D2WS;

const states = [];
lib.onstate((s) => states.push(String(s)));
lib.connect({ port: 7531 });

function fireOnlyTimer() {
  const entries = Array.from(timers.entries());
  if (entries.length !== 1) return null;
  const [id, timer] = entries[0];
  timers.delete(id);
  timer.fn();
  return timer.ms;
}

// Eight consecutive failures: each close arms one timer,
// whose delay is recorded before the driver fires it.
const delays = [];
for (let i = 0; i < 8; i++) {
  const ws = sockets[sockets.length - 1];
  if (!ws) break;
  ws.deliverClose();
  const ms = fireOnlyTimer();
  if (ms == null) break;
  delays.push(ms);
}
const statesAfterFailures = states.slice();

// The next socket opens; one more drop must restart the
// delay at the first step, not continue from the cap.
let resetDelay = null;
const live = sockets[sockets.length - 1];
if (live) {
  live.deliverOpen();
  live.deliverClose();
  const entries = Array.from(timers.values());
  if (entries.length === 1) resetDelay = entries[0].ms;
}

// Error followed by close, the browser's usual failure
// shape: one failure, one timer, one delay step. The reset
// timer fires first, so this failure is the second since
// the open and its delay must be the second step.
let errorCloseTimers = null;
let errorCloseDelay = null;
if (timers.size === 1) {
  fireOnlyTimer();
  const ws = sockets[sockets.length - 1];
  if (ws) {
    ws.deliverError();
    ws.deliverClose();
    errorCloseTimers = timers.size;
    const entries = Array.from(timers.values());
    if (entries.length === 1) errorCloseDelay = entries[0].ms;
  }
}

// Late handlers. While the bridge stands down, a handler
// registered after the failure must be told disconnected
// first, not only the reconnecting that overwrote it in the
// last-state record. After a successful open a late handler
// hears the standing state alone, and after a user close it
// hears nothing until the next state fires.
const lateDown = [];
lib.onstate((s) => lateDown.push(String(s)));
const lateDownReplay = lateDown.slice();

let lateOpenReplay = null;
if (timers.size === 1) {
  fireOnlyTimer();
  const ws = sockets[sockets.length - 1];
  if (ws) {
    ws.deliverOpen();
    const late = [];
    lib.onstate((s) => late.push(String(s)));
    lateOpenReplay = late.slice();
  }
}
lib.close();
const lateClosed = [];
lib.onstate((s) => lateClosed.push(String(s)));
const lateClosedReplay = lateClosed.slice();

// A superseded dispatch (CodeRabbit, PR 557): handler A,
// registered before B, answers disconnected by closing the
// library synchronously. The close publishes closed to
// everyone; the outer disconnected dispatch must not then
// carry its stale state on to B, which would end
// disconnected although the bridge is closed and no retry
// stands.
const supersededA = [];
const supersededB = [];
let closeOnDisconnected = true;
lib.onstate((s) => {
  supersededA.push(String(s));
  if (closeOnDisconnected && s === 'disconnected') {
    closeOnDisconnected = false;
    lib.close();
  }
});
lib.onstate((s) => supersededB.push(String(s)));
lib.connect({ port: 7531 });
const doomed = sockets[sockets.length - 1];
if (doomed) doomed.deliverClose();
const supersededTimers = timers.size;
const supersededLate = [];
lib.onstate((s) => supersededLate.push(String(s)));

// A repeated close inside closed (CodeRabbit, PR 557): the
// bridge stands down whole, then A answers the closed
// notification by calling close() again. That call changes
// no session and publishes nothing, so it must not
// invalidate the standing closed dispatch - B, where the
// page handler stands, must still hear closed and clear
// its notice.
const supersededASnapshot = supersededA.slice();
const supersededBSnapshot = supersededB.slice();
const supersededLateSnapshot = supersededLate.slice();
lib.connect({ port: 7531 });
const down = sockets[sockets.length - 1];
if (down) down.deliverClose();
const repeatA = [];
const repeatB = [];
let repeatOnce = true;
lib.onstate((s) => {
  repeatA.push(String(s));
  if (repeatOnce && s === 'closed') {
    repeatOnce = false;
    lib.close();
  }
});
lib.onstate((s) => repeatB.push(String(s)));
repeatA.length = 0;
repeatB.length = 0;
lib.close();
const repeatTimers = timers.size;
const repeatLate = [];
lib.onstate((s) => repeatLate.push(String(s)));

// A call can be registered after the first close. Repeating
// close must still settle it locally instead of leaving it
// pending behind the closedByUser guard.
let postCloseCommandOutcome = 'pending';
lib.runCommand('probe.after-close')
  .then(() => { postCloseCommandOutcome = 'resolved'; })
  .catch((err) => { postCloseCommandOutcome = String(err && err.kind || 'rejected'); });
lib.close();

Promise.resolve().then(() => Promise.resolve()).then(() => {
process.stdout.write('OBS ' + JSON.stringify({
  endpoint: sockets.length ? sockets[0].url : null,
  constructions: sockets.length,
  delays,
  statesAfterFailures,
  states,
  resetDelay,
  errorCloseTimers,
  errorCloseDelay,
  lateDownReplay,
  lateOpenReplay,
  lateClosedReplay,
  supersededA: supersededASnapshot,
  supersededB: supersededBSnapshot,
  supersededTimers,
  supersededLate: supersededLateSnapshot,
  repeatA,
  repeatB,
  repeatTimers,
  repeatLate,
  postCloseCommandOutcome,
}) + '\n');
});
