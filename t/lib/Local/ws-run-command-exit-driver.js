'use strict';
// Issue 548 JS half: D2WS.runCommand settlement on structural
// closing fields. Fake transport, fresh library per case, the
// ws-error-settle-driver shape. The closing TEXT is the success
// line in every exit case, so only the envelope fields
// (exit_code / signal) can explain different settlements; the
// real-wire texts are pinned by the Perl half of t/1173.
const fs = require('fs');
const source = fs.readFileSync(process.argv[2], 'utf8');
function obs(name, value) {
  process.stdout.write('OBS ' + name + ' ' + JSON.stringify(value) + '\n');
}
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }
class FakeWS {
  constructor(url) { FakeWS.last = this; this.readyState = 0; this.sent = []; }
  send(data) { this.sent.push(String(data)); }
  close() { this.readyState = 3; }
  openNow() { this.readyState = 1; if (this.onopen) this.onopen(); }
  receive(obj) { if (this.onmessage) this.onmessage({ data: JSON.stringify(obj) }); }
}
function loadLibrary() {
  globalThis.window = globalThis;
  globalThis.location = {
    protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1',
    href: 'http://127.0.0.1/'
  };
  globalThis.WebSocket = FakeWS;
  delete globalThis.D2WS;
  (0, eval)(source);
  return globalThis.D2WS;
}
const END = "Command 'runfix.lines' finished - stream ended";
const ERR = "Command 'runfix.lines' finished - output could not be read, stream ended";
const UNKNOWN = "Command 'runfix.lines' finished - exit status could not be read, stream ended";
async function runCase(name, closing, options) {
  const lib = loadLibrary();
  lib.connect({ url: 'ws://127.0.0.1:9/ws' });
  const sock = FakeWS.last;
  sock.openNow();
  const rec = { settles: 0, resolved: null, rejected: null };
  const done = lib.runCommand('runfix.lines',
    Object.assign({ identity: name }, options || {})).then(
    (v) => { rec.settles += 1; rec.resolved = v; },
    (e) => {
      rec.settles += 1;
      rec.rejected = {
        kind: e && e.kind != null ? String(e.kind) : null,
        output: e && e.output != null ? String(e.output) : null,
        message: e && e.message ? String(e.message) : String(e),
        exitCode: e && e.exitCode !== undefined ? e.exitCode : null,
        signal: e && e.signal !== undefined ? e.signal : null,
        hasExitCode: !!(e && 'exitCode' in e),
        hasSignal: !!(e && 'signal' in e)
      };
    });
  const identity = sock.sent[0];
  sock.receive({ identity, kind: 'output', payload: 'alpha one' });
  sock.receive({ identity, kind: 'output', payload: 'alpha two' });
  if (closing) {
    sock.receive(Object.assign(
      { identity, kind: 'closing', payload: END }, closing));
  }
  await Promise.race([done, sleep(2000)]);
  obs(name, Object.assign({ identity, sent: sock.sent.slice() }, rec));
  lib.close();
}
setTimeout(() => { obs('driverError', { message: 'driver watchdog: 30 seconds' }); process.exit(2); }, 30000);
(async () => {
  await runCase('exit0', { exit_code: 0, signal: null });
  await runCase('exit3', { exit_code: 3, signal: null });
  await runCase('signalled', { exit_code: null, signal: 9 });
  await runCase('unreadable0', { exit_code: 0, signal: null, payload: ERR });
  await runCase('unreadable1', { exit_code: 1, signal: null, payload: ERR });
  // Unknown status (Ryan's ruling): both fields present and
  // null. Once under the success text, so the fields alone
  // decide, and once under the real wire text the server sends.
  await runCase('unknownFields', { exit_code: null, signal: null });
  await runCase('unknownWire', { exit_code: null, signal: null, payload: UNKNOWN });
  // Unknown breadth (bac81a0f): malformed or line-itself arms.
  // A string code is never a number, the unknown line errors
  // with no fields at all, and it beats a numeric zero.
  await runCase('stringCode0', { exit_code: '0', signal: null });
  await runCase('unknownFieldless', { payload: UNKNOWN });
  await runCase('unknownExit0', { exit_code: 0, signal: null, payload: UNKNOWN });
  await runCase('malformedExit3', { exit_code: 3, signal: 'x' });
  await runCase('unknownExit3', { exit_code: 3, signal: null, payload: UNKNOWN });
  await runCase('failedTextFieldless', { payload: "Command 'runfix.lines' failed with exit code 3 - stream ended" });
  await runCase('fieldless', {});
  await runCase('timeout', null, { timeoutMs: 120 });
  obs('done', { ok: true });
  process.exit(0);
})().catch((e) => {
  obs('driverError', { message: String(e && e.message || e) });
  process.exit(0);
});
