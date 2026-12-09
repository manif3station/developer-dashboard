// ws-bridge-driver.js - item 84 bridge behaviour driver (t/1059).
//
// Loads the SERVED /js/websocket.js library into Node with a
// minimal window/location stub and drives it against the real
// WebSocket server the Perl wrapper started. Every observation is
// printed as one line: OBS {json}. The wrapper asserts on them.
//
// Usage: node ws-bridge-driver.js <ws-url> <library-file>
'use strict';

const fs = require('fs');

const url = process.argv[2];
const libFile = process.argv[3];

function obs(obj) {
  process.stdout.write('OBS ' + JSON.stringify(obj) + '\n');
}
function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// Browser stubs: the library derives its default endpoint and its
// scheme from the page, so the stub page is a plain http page.
globalThis.window = globalThis;
globalThis.location = {
  protocol: 'http:',
  hostname: '127.0.0.1',
  host: '127.0.0.1',
  href: 'http://127.0.0.1/',
};

// Instrument the WebSocket constructor so the number of underlying
// sockets the library opens is directly observable, and keep a
// handle on the current socket so the drop test can kill it.
const RealWS = globalThis.WebSocket;
let socketCount = 0;
let currentSocket = null;
globalThis.WebSocket = class extends RealWS {
  constructor(...args) {
    super(...args);
    socketCount += 1;
    currentSocket = this;
  }
};

const source = fs.readFileSync(libFile, 'utf8');
(0, eval)(source);
const D2WS = globalThis.D2WS || (globalThis.window && globalThis.window.D2WS);
if (!D2WS) {
  obs({ fatal: 'the library did not define D2WS' });
  process.exit(0);
}

const frames = { A: [], B: [], S: [] };
const states = [];
function recorder(bucket) {
  return function (frame) {
    const raw = typeof frame === 'string' ? frame : frame && frame.raw;
    bucket.push({ raw: String(raw == null ? '' : raw), at: Date.now() });
  };
}

(async () => {
  if (typeof D2WS.onstate === 'function') {
    D2WS.onstate((state) => states.push(String(state)));
  }
  D2WS.connect({ url });

  D2WS.subscribe('ws:collector:flowA', recorder(frames.A));
  D2WS.subscribe('ws:collectors', recorder(frames.S));
  D2WS.subscribe('ws:collector:flowB', recorder(frames.B));
  await sleep(3500);

  obs({ check: 'one_socket_for_three_subscriptions', sockets: socketCount });
  obs({
    check: 'collector_frames_routed',
    aTicks: frames.A.filter((f) => f.raw.indexOf('flowA tick') >= 0).length,
    bTicks: frames.B.filter((f) => f.raw.indexOf('flowB tick') >= 0).length,
  });
  obs({
    check: 'no_cross_delivery',
    aSawSnapshot: frames.A.some((f) => f.raw.indexOf('"hash"') >= 0),
    sSawTick: frames.S.some((f) => f.raw.indexOf('tick') >= 0),
    sSnapshots: frames.S.filter((f) => f.raw.indexOf('"hash"') >= 0).length,
  });

  // Unsubscribe A: its delivery stops while B keeps flowing.
  D2WS.unsubscribe('ws:collector:flowA');
  const aAtUnsub = frames.A.length;
  const bAtUnsub = frames.B.length;
  await sleep(2500);
  obs({
    check: 'unsubscribe_stops_delivery',
    aGrew: frames.A.length - aAtUnsub,
    bGrew: frames.B.length - bAtUnsub,
  });

  // The server was built with a 2 second idle window: once A's
  // producer has idled out, resubscribe restarts it and the
  // re-prime replays ticks written while unsubscribed.
  const unsubWindowStart = Math.floor((Date.now() - 2500) / 1000);
  await sleep(4000);
  const aBeforeResub = frames.A.length;
  const resubAt = Date.now();
  D2WS.resubscribe('ws:collector:flowA');
  await sleep(3000);
  const newA = frames.A.slice(aBeforeResub);
  const primedEpochs = newA
    .map((f) => {
      const m = f.raw.match(/flowA tick (\d+)/);
      return m ? parseInt(m[1], 10) : null;
    })
    .filter((e) => e !== null);
  obs({
    check: 'resubscribe_reprimes',
    newFrames: newA.length,
    sawTickFromUnsubscribedWindow: primedEpochs.some(
      (e) => e >= unsubWindowStart && e * 1000 < resubAt - 1000
    ),
  });

  // Kill the socket under the library: it must reconnect and
  // re-subscribe everything live on its own.
  const bBeforeKill = frames.B.length;
  const sBeforeKill = frames.S.length;
  const statesBeforeKill = states.length;
  if (currentSocket) currentSocket.close();
  await sleep(6000);
  obs({
    check: 'reconnect_after_drop',
    sockets: socketCount,
    statesAfterDrop: states.slice(statesBeforeKill),
    bGrew: frames.B.length - bBeforeKill,
    sGrew: frames.S.length - sBeforeKill,
  });

  obs({ check: 'done' });
  process.exit(0);
})().catch((err) => {
  obs({ fatal: String(err && err.stack ? err.stack : err) });
  process.exit(0);
});
