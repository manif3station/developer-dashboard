// ws-longform-driver.js - the node driver for
// t/1095-websocket-js-longform-routing.t (issue 268).
//
// Loads the product's own browser WebSocket library
// (share/public/js/websocket.js) into a vm sandbox whose WebSocket
// is Node's real client, connects to the real in-process server the
// .t started, subscribes each identity named on the command line,
// and records every payload each subscription's handler receives.
// After the wait it prints one JSON object on stdout mapping each
// identity to its received payloads, in arrival order.
//
// Usage: node ws-longform-driver.js <lib-path> <port> <wait-ms>
//          <identity> [<identity> ...]
// Exit code 0 whenever the run completed; the .t asserts on the
// printed JSON. A library that fails to load prints an object with
// a __driver_error key instead.
'use strict';

const fs = require('fs');
const vm = require('vm');

const libPath = process.argv[2];
const port = Number(process.argv[3]);
const waitMs = Number(process.argv[4]);
const identities = process.argv.slice(5);

function report(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

let libSource;
try {
  libSource = fs.readFileSync(libPath, 'utf8');
} catch (err) {
  report({ __driver_error: 'cannot read library: ' + err.message });
  process.exit(0);
}

const sandbox = {};
sandbox.window = sandbox;
sandbox.globalThis = sandbox;
sandbox.location = { protocol: 'http:', hostname: '127.0.0.1' };
sandbox.WebSocket = WebSocket;
sandbox.setTimeout = setTimeout;
sandbox.clearTimeout = clearTimeout;
sandbox.setInterval = setInterval;
sandbox.clearInterval = clearInterval;
sandbox.console = console;
vm.createContext(sandbox);
try {
  vm.runInContext(libSource, sandbox);
} catch (err) {
  report({ __driver_error: 'library failed to load: ' + err.message });
  process.exit(0);
}

const D2WS = sandbox.D2WS;
if (!D2WS) {
  report({ __driver_error: 'library did not define D2WS' });
  process.exit(0);
}

const received = {};
for (const identity of identities) received[identity] = [];

D2WS.connect({ port: port });
for (const identity of identities) {
  D2WS.subscribe(identity, function (frame) {
    received[identity].push(frame.raw);
  });
}

setTimeout(function () {
  try { D2WS.close(); } catch (err) {}
  report(received);
  process.exit(0);
}, waitMs);
