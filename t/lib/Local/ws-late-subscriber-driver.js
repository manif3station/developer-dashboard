// ws-late-subscriber-driver.js - item 97 late-subscriber driver.
//
// Loads the real share/public/js/websocket.js into a fresh vm
// context per scenario, over a scripted fake WebSocket the driver
// controls frame by frame: when the socket opens, what arrives,
// when it drops. A one-shot command wrapper is modelled exactly
// as a page writes one against the public D2WS API - subscribe to
// the command identity, learn the connection state through
// onstate, send once when open, settle on the answering frame or
// on a refusal. The driver prints one JSON line of facts per
// scenario; the assertions live in
// t/1080-websocket-js-late-subscriber.t.
//
// Usage: node ws-late-subscriber-driver.js <path to websocket.js>

'use strict';

const fs = require('fs');
const vm = require('vm');

const source = fs.readFileSync(process.argv[2], 'utf8');

const CMD = 'ws:cmd@d2.ws.echo';
const STATUS = 'ws:collectors';

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function makeWorld() {
  const world = {
    sockets: [],
    consoleErrors: [],
  };
  class FakeWebSocket {
    constructor(url) {
      this.url = url;
      this.readyState = 0;
      this.sent = [];
      world.sockets.push(this);
    }
    send(text) { this.sent.push(String(text)); }
    close() { this.readyState = 3; }
    open() {
      this.readyState = 1;
      if (this.onopen) this.onopen();
    }
    receive(payload) {
      if (this.onmessage) {
        this.onmessage({ data: JSON.stringify(payload) });
      }
    }
    drop() {
      this.readyState = 3;
      if (this.onclose) this.onclose();
    }
  }
  const sandbox = {
    WebSocket: FakeWebSocket,
    location: { protocol: 'http:', hostname: '127.0.0.1' },
    console: {
      error: (...args) => world.consoleErrors.push(args.map(String).join(' ')),
      log: () => {},
      warn: () => {},
    },
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
  };
  vm.createContext(sandbox);
  vm.runInContext(source, sandbox);
  world.D2WS = sandbox.D2WS;
  return world;
}

function commandFrames(world) {
  const frames = [];
  for (const socket of world.sockets) {
    for (const text of socket.sent) {
      if (text.startsWith('send ')) frames.push(text);
    }
  }
  return frames;
}

function oneShot(D2WS, identity, text, timeoutMs) {
  const outcome = { settled: 'pending', value: null };
  let sent = false;
  let resolvePromise;
  const promise = new Promise((resolve) => { resolvePromise = resolve; });
  const done = (settled, value) => {
    if (outcome.settled !== 'pending') return;
    outcome.settled = settled;
    outcome.value = value;
    resolvePromise(outcome);
  };
  D2WS.subscribe(identity, (frame) => {
    if (typeof frame.raw === 'string'
        && /^(Subscription|Send) refused:/.test(frame.raw)) {
      done('rejected', frame.raw);
    } else if (sent) {
      done('resolved', frame.raw);
    }
  });
  D2WS.onstate((state) => {
    if ((state === 'open' || state === 'reconnected') && !sent) {
      sent = true;
      // D2WS publishes the state before replaying declarations
      // on the new socket. Queue the one-shot send as a microtask
      // so the synchronous open handler finishes replay first;
      // the public send contract refuses input before that point.
      queueMicrotask(() => {
        let result;
        try {
          result = D2WS.send(identity, text);
        } catch (err) {
          done('rejected', 'send threw: ' + err.message);
          return;
        }
        if (result === false) done('rejected', 'send reported failure');
      });
    }
  });
  setTimeout(() => done('timeout', null), timeoutMs);
  return { outcome, promise };
}

async function scenarioLateState() {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  world.sockets[0].open();
  const seen = [];
  D2WS.onstate((state) => seen.push(state));
  await sleep(60);
  D2WS.close();
  return { scenario: 'late-state', statesSeen: seen,
           consoleErrors: world.consoleErrors.length };
}

async function scenarioAfterOpen() {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  world.sockets[0].open();
  let statusFrames = 0;
  D2WS.subscribe(STATUS, () => { statusFrames++; });
  world.sockets[0].receive({ identity: STATUS, payload: { ok: 1 } });
  const shot = oneShot(D2WS, CMD, 'ping', 1500);
  await sleep(30);
  const framesBeforeAnswer = commandFrames(world).length;
  if (framesBeforeAnswer > 0) {
    world.sockets[0].receive({ identity: CMD, payload: 'echo: ping' });
  }
  const outcome = await shot.promise;
  world.sockets[0].receive({ identity: STATUS, payload: { ok: 2 } });
  await sleep(10);
  D2WS.close();
  return { scenario: 'after-open', outcome: outcome.settled,
           outcomeValue: outcome.value,
           commandFrames: commandFrames(world).length,
           statusFrames,
           consoleErrors: world.consoleErrors.length };
}

async function scenarioWhileConnecting() {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  const shot = oneShot(D2WS, CMD, 'ping', 1500);
  await sleep(30);
  const framesBeforeOpen = commandFrames(world).length;
  world.sockets[0].open();
  await sleep(30);
  if (commandFrames(world).length > 0) {
    world.sockets[0].receive({ identity: CMD, payload: 'echo: ping' });
  }
  const outcome = await shot.promise;
  D2WS.close();
  return { scenario: 'while-connecting', outcome: outcome.settled,
           framesBeforeOpen,
           commandFrames: commandFrames(world).length,
           consoleErrors: world.consoleErrors.length };
}

async function reconnectWorld(world) {
  world.sockets[0].drop();
  await sleep(1300);
  const next = world.sockets[world.sockets.length - 1];
  if (next && next !== world.sockets[0]) next.open();
  await sleep(30);
  return next;
}

async function scenarioReconnectCompleted() {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  world.sockets[0].open();
  let statusFrames = 0;
  D2WS.subscribe(STATUS, () => { statusFrames++; });
  const shot = oneShot(D2WS, CMD, 'ping', 1500);
  await sleep(30);
  world.sockets[0].receive({ identity: CMD, payload: 'echo: ping' });
  await shot.promise;
  const framesBeforeDrop = commandFrames(world).length;
  const second = await reconnectWorld(world);
  const resent = second ? second.sent.slice() : [];
  if (second) second.receive({ identity: STATUS, payload: { ok: 3 } });
  await sleep(10);
  D2WS.close();
  return { scenario: 'reconnect-completed',
           framesBeforeDrop,
           commandFrames: commandFrames(world).length,
           resentOnReconnect: resent,
           statusFrames,
           consoleErrors: world.consoleErrors.length };
}

async function scenarioReconnectInFlight() {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  const shot = oneShot(D2WS, CMD, 'ping', 400);
  world.sockets[0].open();
  await sleep(30);
  const framesBeforeDrop = commandFrames(world).length;
  await reconnectWorld(world);
  D2WS.close();
  return { scenario: 'reconnect-inflight',
           framesBeforeDrop,
           commandFrames: commandFrames(world).length,
           wrapperState: shot.outcome.settled,
           consoleErrors: world.consoleErrors.length };
}

async function scenarioRefusal(kind) {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  const shot = oneShot(D2WS, CMD, 'ping', 1500);
  world.sockets[0].open();
  await sleep(30);
  if (kind === 'subscription') {
    world.sockets[0].receive(
      { identity: CMD, payload: 'Subscription refused: unknown identity' });
  } else if (commandFrames(world).length > 0) {
    world.sockets[0].receive(
      { identity: CMD, payload: 'Send refused: not permitted' });
  }
  const outcome = await shot.promise;
  D2WS.close();
  return { scenario: 'refusal-' + kind, outcome: outcome.settled,
           outcomeValue: outcome.value,
           consoleErrors: world.consoleErrors.length };
}

async function scenarioFailedSend() {
  const world = makeWorld();
  const { D2WS } = world;
  D2WS.connect({ port: 7531 });
  world.sockets[0].open();
  world.sockets[0].drop();
  let signal;
  try {
    const result = D2WS.send(CMD, 'ping');
    signal = result === false ? 'reported-failure' : 'silent';
  } catch (err) {
    signal = 'threw';
  }
  D2WS.close();
  return { scenario: 'failed-send', signal,
           consoleErrors: world.consoleErrors.length };
}

(async () => {
  const scenarios = [
    scenarioLateState,
    scenarioAfterOpen,
    scenarioWhileConnecting,
    scenarioReconnectCompleted,
    scenarioReconnectInFlight,
    () => scenarioRefusal('subscription'),
    () => scenarioRefusal('send'),
    scenarioFailedSend,
  ];
  for (const run of scenarios) {
    const result = await run();
    process.stdout.write(JSON.stringify(result) + '\n');
  }
  process.exit(0);
})().catch((err) => {
  process.stdout.write(
    JSON.stringify({ scenario: 'driver-error', error: String(err) }) + '\n');
  process.exit(1);
});
