// ws-callback-driver.js - item 89 driver: page callback
// exceptions in the served bridge library. The library is
// loaded unmodified over a recording fake transport, with
// console.error captured before the library is evaluated.
// Throwing and recording handlers are registered side by side
// for a subscription delivery and for a connection-state
// announcement: the pins observe whether the exception is
// reported with its context, and whether the surviving
// handlers still ran.
//
// Usage: node ws-callback-driver.js <library-file>
// Output: lines of "OBS <phase> <json>".

'use strict';
const fs = require('fs');

const [, , libFile] = process.argv;
const source = fs.readFileSync(libFile, 'utf8');

function obs(name, value) { process.stdout.write('OBS ' + name + ' ' + JSON.stringify(value) + '\n'); }
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }

// Capture the diagnostic channel before the library loads, so
// nothing the library reports can slip past the recording.
const errorLines = [];
console.error = (...args) => {
  errorLines.push(args.map((a) => String(a && a.message ? a.message : a)).join(' '));
};

class FakeWS {
  constructor(target) {
    FakeWS.last = this;
    this.readyState = 0;
    this.sent = [];
    this._listeners = {};
  }
  addEventListener(type, fn) { (this._listeners[type] = this._listeners[type] || []).push(fn); }
  removeEventListener(type, fn) {
    const arr = this._listeners[type] || [];
    const idx = arr.indexOf(fn);
    if (idx >= 0) arr.splice(idx, 1);
  }
  _fire(type, event) {
    const prop = this['on' + type];
    if (typeof prop === 'function') { try { prop.call(this, event); } catch (err) {} }
    for (const fn of this._listeners[type] || []) { try { fn.call(this, event); } catch (err) {} }
  }
  send(data) { this.sent.push(String(data)); }
  close() { this.readyState = 3; this._fire('close', {}); }
  openNow() { this.readyState = 1; this._fire('open', {}); }
  deliver(data) { this._fire('message', { data }); }
}

const HTTP_PAGE = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };

function loadLibrary(transport) {
  globalThis.window = globalThis;
  globalThis.location = HTTP_PAGE;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  (0, eval)(source);
  return globalThis.D2WS;
}

(async () => {
  const lib = loadLibrary(FakeWS);
  lib.connect({ url: 'ws://127.0.0.1:9/ws' });
  FakeWS.last.openNow();
  const sock = FakeWS.last;

  // Subscription delivery: a throwing handler and a recording
  // handler on the same identity, a recording handler on
  // another identity.
  const secondGot = [];
  const otherGot = [];
  const frameText = (f) => String((f && f.raw) || f);
  lib.subscribe('ws:cmd@wsfixture.echo', () => { throw new Error('boom-sub'); });
  lib.subscribe('ws:cmd@wsfixture.echo', (f) => secondGot.push(frameText(f)));
  lib.subscribe('ws:collector:flowA', (f) => otherGot.push(frameText(f)));
  const beforeSub = errorLines.length;
  sock.deliver(JSON.stringify({ identity: 'ws:cmd@wsfixture.echo', payload: 'echo: one' }));
  await sleep(200);
  const subErrors = errorLines.slice(beforeSub);
  sock.deliver(JSON.stringify({ identity: 'ws:collector:flowA', payload: 'flowA tick' }));
  await sleep(200);
  obs('subscription', {
    errors: subErrors,
    reported: subErrors.some((l) => /boom-sub/.test(l) && l.indexOf('ws:cmd@wsfixture.echo') >= 0),
    secondRan: secondGot.length === 1 && /echo: one/.test(secondGot[0]),
    otherIdentityRan: otherGot.length === 1,
    cleanSilent: errorLines.length === beforeSub + subErrors.length,
  });

  // Connection state: a throwing onstate handler and a
  // recording one; closing the socket announces the state.
  const statesSeen = [];
  lib.onstate(() => { throw new Error('boom-state'); });
  lib.onstate((s) => statesSeen.push(s));
  const beforeState = errorLines.length;
  sock.close();
  await sleep(300);
  const stateErrors = errorLines.slice(beforeState);
  obs('state', {
    errors: stateErrors,
    reported: stateErrors.some((l) => /boom-state/.test(l) && /(close|reconnecting)/.test(l)),
    survivorRan: statesSeen.length >= 1,
  });

  lib.close();
  process.exit(0);
})().catch((err) => { obs('driverError', String(err && err.message || err)); process.exit(0); });
