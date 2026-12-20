// ws-bridge-driver.js - item 84 bridge behaviour driver (t/1059).
//
// Loads the SERVED /js/websocket.js library into Node with a
// minimal window/location stub and drives it against the real
// WebSocket server the Perl wrapper started. Every observation is
// printed as one line: OBS {json}. The wrapper asserts on them.
//
// Phase 1 is the original J2 to J4 scenario. Phases 2 to 7 are
// the coverage scenarios Ryan ruled on 9 Dec 2026 after the V8
// measurement (82.2 percent of the library's lines, five
// functions never entered): status through the library, refusal
// attribution, default endpoint derivation, close and
// unsubscribeAll, error and handler isolation, and the verb arms.
// Each later phase loads a FRESH copy of the library (its state
// lives in the load's closure) over a chosen transport: the
// instrumented built-in client, a cookie-carrying raw client for
// the session-gated status command, or a recording fake for the
// endpoint derivation shapes no real server can answer.
//
// Usage: node ws-bridge-driver.js <ws-url> <library-file> [cookie] [dead-port]
'use strict';

const fs = require('fs');
const net = require('net');
const crypto = require('crypto');

const url = process.argv[2];
const libFile = process.argv[3];
const cookie = process.argv[4] || '';
const deadPort = parseInt(process.argv[5] || '0', 10);
const source = fs.readFileSync(libFile, 'utf8');

function obs(obj) {
  process.stdout.write('OBS ' + JSON.stringify(obj) + '\n');
}
function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// Wait until a condition a phase asserts has actually been met,
// polling on a short cadence to a bounded deadline, in the shape
// the row-shape phase already uses (issue 404). A phase reads its
// observation when the condition holds, or when the bound expires
// and the observation stands as the failure evidence: a loaded
// leg stretches the wait, never the verdict. The bounds are set
// well past the cycles they wait on - the library's one-second
// reconnect schedule, the server's tick cadence - so a green run
// is fast and only a genuinely absent condition spends the bound.
async function waitFor(condition, boundMs) {
  const deadline = Date.now() + boundMs;
  while (Date.now() < deadline) {
    if (condition()) return true;
    await sleep(250);
  }
  return condition();
}

// --- transports -------------------------------------------------

// The built-in client, instrumented: the number of underlying
// sockets the library opens is directly observable, and the
// current socket is reachable so a phase can kill it.
const RealWS = globalThis.WebSocket;
let socketCount = 0;
let currentSocket = null;
class CountingWS extends RealWS {
  constructor(...args) {
    super(...args);
    socketCount += 1;
    currentSocket = this;
  }
}

// A CountingWS that swallows the server's liveness envelopes
// before they reach the library: the connection then sees
// total frame silence even though the server keeps beating,
// which is the real shape of a stale connection - the only
// way a driver can let the library's own stale clock run
// out, since the server's 15-second beats otherwise always
// reset it. Only the ws:liveness identity is swallowed;
// every other frame is delivered untouched.
class LivenessDropWS extends CountingWS {
  set onmessage(fn) {
    super.onmessage = (event) => {
      let env = null;
      try { env = JSON.parse(event.data); } catch (err) { env = null; }
      if (env && env.identity === 'ws:liveness') return;
      // The frames actually delivered, with their times, so a
      // scenario can judge the stale clock from the last frame
      // the library saw rather than from when its call began:
      // a loaded leg stretches the staging before that frame,
      // and the silence bound must not be charged for it.
      LivenessDropWS.delivered.push(
        { at: Date.now(), text: String(event.data).slice(0, 300) });
      fn(event);
    };
  }
  get onmessage() {
    return super.onmessage;
  }
}
LivenessDropWS.delivered = [];

// A CountingWS that holds one chosen outbound frame back
// for a set delay, so a scenario can make a server-side
// ordering the staging depends on - here, the older run
// emitting before the server reads the newer subscription -
// happen by construction rather than by the server's pass
// timing.
class DelayedWS extends CountingWS {
  send(text) {
    if (DelayedWS.holdText && String(text) === DelayedWS.holdText) {
      const held = String(text);
      setTimeout(() => { super.send(held); }, DelayedWS.delayMs || 2000);
      return;
    }
    super.send(text);
  }
}
DelayedWS.holdText = null;
DelayedWS.delayMs = 2000;

// A refused-connect transport, standing at the same seam for the
// dead-endpoint phase (issue 404). A real client's refused
// connect delivers its error event and, on some legs, never its
// close event - the library schedules its retries off the close
// path, so a phase judging the retry behaviour through the real
// client judges the leg's networking instead (deterministic on
// the ARM64 leg, intermittent on macOS, recorded on issue 404).
// This transport has no network life to wrap: construction
// counts as a socket, as CountingWS's does, and the refusal is
// delivered the way the contract reads - the error event, then
// the close the library's own error handler asks for - on a
// short deterministic schedule, identically on every leg.
class RefusedWS {
  constructor(url) {
    socketCount += 1;
    currentSocket = this;
    this.url = String(url);
    this.readyState = 0;
    this._refused = false;
    setTimeout(() => {
      if (this._refused) return;
      if (this.onerror) this.onerror({ type: 'error' });
      this.close();
    }, 25);
  }
  send() {}
  close() {
    if (this._refused) return;
    this._refused = true;
    this.readyState = 3;
    setTimeout(() => { if (this.onclose) this.onclose({ type: 'close', code: 1006 }); }, 0);
  }
}

// A CountingWS that records every frame the library sends,
// so a scenario can judge a verb the library owes the server
// directly at the wire: the deferred-leave scenario reads
// the capture for the unsubscribe its sequence is owed.
let spySent = [];
// A transport whose first construction throws, as a
// malformed endpoint does in a browser, and which behaves
// ordinarily afterwards: the setup-throw staging.
let throwOnceArmed = true;
class ThrowOnceWS extends CountingWS {
  constructor(url) {
    if (throwOnceArmed) {
      throwOnceArmed = false;
      throw new SyntaxError('bad URL');
    }
    super(url);
  }
}

// A transport that holds one exact outbound frame until a
// gate the scenario sets is released: the replay staging's
// order is enforced by the gate, not by a delay.
let gateReleased = false;
let gateHeldSend = null;
class GatedWS extends CountingWS {
  constructor(url) {
    super(url);
    this.holdText = null;
  }
  send(data) {
    if (this.holdText !== null && data === this.holdText && !gateReleased) {
      gateHeldSend = () => super.send(data);
      return;
    }
    super.send(data);
  }
}

class SpyWS extends CountingWS {
  send(text) {
    spySent.push(String(text));
    super.send(text);
  }
}

// A spy transport whose first armed construction throws,
// as a malformed endpoint does in a browser, and which
// behaves ordinarily afterwards: the same-instance retry
// staging for a setup throw.
let throwSpyArmed = false;
class ThrowSpyWS extends SpyWS {
  constructor(url) {
    if (throwSpyArmed) {
      throwSpyArmed = false;
      throw new SyntaxError('bad URL');
    }
    super(url);
  }
}

// A transport that queues inbound frames while its hold
// flag stands and delivers them in order when released:
// server-queued frames held back from the library while
// time passes in the page, the timer-declaration staging.
class HoldWS extends CountingWS {
  set onmessage(fn) {
    this._deliver = fn;
    super.onmessage = (event) => {
      if (this.holdInbound) { this.heldInbound.push(event); return; }
      fn(event);
    };
  }
  get onmessage() { return super.onmessage; }
  releaseInbound() {
    this.holdInbound = false;
    const held = this.heldInbound.splice(0);
    for (const ev of held) this._deliver(ev);
    return held.length;
  }
}

// A minimal RFC 6455 client over a raw socket presenting the
// fixture session cookie at the handshake - the built-in client
// cannot set handshake headers, and the status command sits
// behind the helper-login gate on every bind.
class CookieWS {
  constructor(target) {
    this.readyState = 0;
    this._buf = Buffer.alloc(0);
    this._frag = [];
    const u = new URL(target);
    const key = crypto.randomBytes(16).toString('base64');
    const sock = net.connect(parseInt(u.port, 10), u.hostname);
    this._sock = sock;
    let handshook = false;
    sock.on('connect', () => {
      sock.write(
        'GET ' + (u.pathname || '/') + ' HTTP/1.1\r\n' +
        'Host: ' + u.host + '\r\n' +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        'Sec-WebSocket-Key: ' + key + '\r\n' +
        'Sec-WebSocket-Version: 13\r\n' +
        'Cookie: ' + cookie + '\r\n\r\n'
      );
    });
    sock.on('data', (chunk) => {
      this._buf = Buffer.concat([this._buf, chunk]);
      if (!handshook) {
        const end = this._buf.indexOf('\r\n\r\n');
        if (end < 0) return;
        const head = this._buf.slice(0, end).toString('latin1');
        this._buf = this._buf.slice(end + 4);
        handshook = true;
        this.readyState = 1;
        if (!/ 101 /.test(head.split('\r\n')[0] + ' ')) {
          if (this.onerror) this.onerror(new Error('handshake refused: ' + head.split('\r\n')[0]));
          return;
        }
        if (this.onopen) this.onopen();
      }
      this._drain();
    });
    sock.on('error', (err) => { if (this.onerror) this.onerror(err); });
    sock.on('close', () => {
      this.readyState = 3;
      if (this.onclose) this.onclose();
    });
  }
  _drain() {
    for (;;) {
      if (this._buf.length < 2) return;
      const b0 = this._buf[0];
      const b1 = this._buf[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      let len = b1 & 0x7f;
      let off = 2;
      if (len === 126) {
        if (this._buf.length < 4) return;
        len = this._buf.readUInt16BE(2);
        off = 4;
      } else if (len === 127) {
        if (this._buf.length < 10) return;
        len = Number(this._buf.readBigUInt64BE(2));
        off = 10;
      }
      if (this._buf.length < off + len) return;
      const payload = this._buf.slice(off, off + len);
      this._buf = this._buf.slice(off + len);
      if (opcode === 8) {
        this.close();
        return;
      }
      if (opcode === 9) continue;
      this._frag.push(payload);
      if (fin) {
        const whole = Buffer.concat(this._frag).toString('utf8');
        this._frag = [];
        if (this.onmessage) this.onmessage({ data: whole });
      }
    }
  }
  send(text) {
    const data = Buffer.from(String(text), 'utf8');
    const mask = crypto.randomBytes(4);
    let head;
    if (data.length < 126) {
      head = Buffer.from([0x81, 0x80 | data.length]);
    } else if (data.length < 65536) {
      head = Buffer.alloc(4);
      head[0] = 0x81;
      head[1] = 0x80 | 126;
      head.writeUInt16BE(data.length, 2);
    } else {
      head = Buffer.alloc(10);
      head[0] = 0x81;
      head[1] = 0x80 | 127;
      head.writeBigUInt64BE(BigInt(data.length), 2);
    }
    const masked = Buffer.from(data);
    for (let i = 0; i < masked.length; i++) masked[i] ^= mask[i % 4];
    this._sock.write(Buffer.concat([head, mask, masked]));
  }
  close() {
    try { this._sock.destroy(); } catch (err) {}
    this.readyState = 3;
  }
}

// The raw transport for issue 549's cell-58 discriminator:
// CookieWS's plain net socket, except close() sends a real
// masked close frame and waits for the server's reply or the
// TCP end instead of destroying the socket. The library, the
// staging and the server are then identical to the built-in
// cell, and only Node's built-in WebSocket client leaves the
// road: a fast raw close beside a stalled built-in close names
// the built-in client, a stalled raw close names the server's
// reading of that socket. One named difference: this transport
// does not pong protocol pings (CookieWS skips them), so server
// liveness counts from the last frame it did receive; the
// staging is far inside that bound and the close frame itself
// is a received frame if it is read at all.
class RawCloseWS extends CookieWS {
  constructor(target) {
    super(target);
    socketCount += 1;
    currentSocket = this;
    this._closeSent = false;
  }
  close() {
    if (this._closeSent || this.readyState !== 1) {
      try { this._sock.destroy(); } catch (err) {}
      this.readyState = 3;
      return;
    }
    this._closeSent = true;
    this.readyState = 2;
    const data = Buffer.from([0x03, 0xe8]);
    const mask = crypto.randomBytes(4);
    const masked = Buffer.from(data);
    for (let i = 0; i < masked.length; i++) masked[i] ^= mask[i % 4];
    this._sock.write(Buffer.concat(
      [Buffer.from([0x88, 0x80 | data.length]), mask, masked]));
  }
}

// A raw-socket witness for issue 549's Windows close defect
// (proof 1215: the library socket's close event arrived 28.7
// seconds after close() on an open socket, with nothing in the
// log saying whether the serving loop was blocked whole, that
// one socket was not read, or the client's own close timed
// out). One fresh raw connection, no library and no built-in
// WebSocket client in the road: TCP connect, handshake, a
// refusal text frame, then its own close frame, every step
// timed against the caller's clock. Read beside the cell's
// states: every step slow together means the loop was
// elsewhere; the witness fast while the library close stands
// unanswered means that socket was not reported or not read,
// or the built-in client sat on its close; handshake fast but
// text and close slow means accept ran and reading did not.
// Bounded whole, and the record says exactly which step never
// landed instead of failing as a bare timeout.
function rawProbe549(target, t0, name, boundMs) {
  return new Promise((resolve) => {
    const rec = { name, launchedAt: Date.now() - t0 };
    const u = new URL(target);
    const identity = 'ws:collector:no-such-probe549-' + name;
    let buf = Buffer.alloc(0);
    let handshook = false;
    let done = false;
    const sock = net.connect(parseInt(u.port, 10), u.hostname);
    const finish = (why) => {
      if (done) return;
      done = true;
      rec.ended = why;
      rec.endedAt = Date.now() - t0;
      try { sock.destroy(); } catch (err) {}
      resolve(rec);
    };
    setTimeout(() => finish('bound'), boundMs);
    const sendFrame = (opcode, payload) => {
      const data = Buffer.isBuffer(payload) ? payload : Buffer.from(String(payload), 'utf8');
      const mask = crypto.randomBytes(4);
      let head;
      if (data.length < 126) {
        head = Buffer.from([0x80 | opcode, 0x80 | data.length]);
      } else {
        head = Buffer.alloc(4);
        head[0] = 0x80 | opcode;
        head[1] = 0x80 | 126;
        head.writeUInt16BE(data.length, 2);
      }
      const masked = Buffer.from(data);
      for (let i = 0; i < masked.length; i++) masked[i] ^= mask[i % 4];
      sock.write(Buffer.concat([head, mask, masked]));
    };
    sock.on('connect', () => {
      rec.tcpAt = Date.now() - t0;
      sock.write(
        'GET ' + (u.pathname || '/') + ' HTTP/1.1\r\n' +
        'Host: ' + u.host + '\r\n' +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        'Sec-WebSocket-Key: ' + crypto.randomBytes(16).toString('base64') + '\r\n' +
        'Sec-WebSocket-Version: 13\r\n\r\n');
    });
    sock.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (!handshook) {
        const end = buf.indexOf('\r\n\r\n');
        if (end < 0) return;
        rec.status = buf.slice(0, end).toString('latin1').split('\r\n')[0];
        rec.handshakeAt = Date.now() - t0;
        buf = buf.slice(end + 4);
        handshook = true;
        rec.textSentAt = Date.now() - t0;
        sendFrame(1, identity);
      }
      for (;;) {
        if (buf.length < 2) return;
        const opcode = buf[0] & 0x0f;
        let len = buf[1] & 0x7f;
        let off = 2;
        if (len === 126) {
          if (buf.length < 4) return;
          len = buf.readUInt16BE(2); off = 4;
        } else if (len === 127) {
          if (buf.length < 10) return;
          len = Number(buf.readBigUInt64BE(2)); off = 10;
        }
        if (buf.length < off + len) return;
        const payload = buf.slice(off, off + len);
        buf = buf.slice(off + len);
        if (opcode === 1 && rec.textAt === undefined
            && payload.toString('utf8').indexOf(identity) >= 0) {
          rec.textAt = Date.now() - t0;
          rec.closeSentAt = Date.now() - t0;
          sendFrame(8, Buffer.from([0x03, 0xe8]));
        } else if (opcode === 8) {
          rec.closeReplyAt = Date.now() - t0;
          finish('close-reply');
          return;
        }
      }
    });
    sock.on('error', (err) => { rec.error = String(err && err.message || err); finish('error'); });
    sock.on('close', () => finish('tcp-close'));
  });
}

// A recording fake: captures the URL the library constructs and
// never opens, for the endpoint shapes (https scheme, default
// port) no plain server can answer.
const fakeUrls = [];
let lastFake = null;
class FakeWS {
  constructor(target) {
    fakeUrls.push(String(target));
    lastFake = this;
    this.readyState = 0;
  }
  send() {}
  close() {}
}

// Load a fresh copy of the library over a chosen transport and
// page stub, and return its D2WS. The library keeps its state in
// the load's closure, so each load starts clean.
function loadLibrary(transport, location) {
  globalThis.window = globalThis;
  globalThis.location = location;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  (0, eval)(source);
  return globalThis.D2WS;
}

// The declaration-tracking maps live inside the library
// closure, so a test that must judge them loads an
// instrumented copy: the shipped source unmodified but
// for one introspection hook appended where the maps
// are in scope. The hook only counts keys.
function loadLibraryMaps(transport, location) {
  globalThis.window = globalThis;
  globalThis.location = location;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  const hook = '  D2WS.__mapCounts = function () { return {'
    + ' groups: Object.keys(groupDeclarations).length,'
    + ' confirmed: Object.keys(confirmedDeclarations).length,'
    + ' frames: Object.keys(declarationFrame).length,'
    + ' refused: Object.keys(refusedDeclarations).length,'
    + ' rollbacks: Object.keys(groupRollbackCount).length,'
    + ' spelling: Object.keys(spellingMarks).length }; };\n';
  const instrumented = source.replace(
    '  global.D2WS = D2WS;', hook + '  global.D2WS = D2WS;');
  if (instrumented === source) throw new Error('map hook anchor missing');
  (0, eval)(instrumented);
  return globalThis.D2WS;
}

function loadLibraryState(transport, location) {
  globalThis.window = globalThis;
  globalThis.location = location;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  const hook = '  D2WS.__entryLive = function (id) {'
    + ' var e = subscriptions[id];'
    + ' return e ? !!e.live : null; };\n';
  const instrumented = source.replace(
    '  global.D2WS = D2WS;', hook + '  global.D2WS = D2WS;');
  if (instrumented === source) throw new Error('state hook anchor missing');
  (0, eval)(instrumented);
  return globalThis.D2WS;
}

function recorder(bucket) {
  return function (frame) {
    const raw = typeof frame === 'string' ? frame : frame && frame.raw;
    const json = frame && typeof frame === 'object' ? frame.json : null;
    bucket.push({ raw: String(raw == null ? '' : raw), json: json || null, at: Date.now() });
  };
}

const HTTP_PAGE = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };

// --- Issue 362: the one-shot command helper (runCommand). ------
// Gated on argv[6] === 'runcmd': the phases below never run in
// this mode, and this mode never runs in theirs (t/1059 passes
// no sixth argument). Each scenario loads a fresh copy of the
// library, drives D2WS.runCommand against the real server the
// Perl wrapper started, and reports one OBS line per scenario.
// The wrapper (t/1125) asserts on the fields.

function rcSegments(text) {
  if (typeof text !== 'string') return null;
  const parts = text.split('\n');
  if (parts.length && parts[parts.length - 1] === '') parts.pop();
  return parts;
}

function rcStartEpoch(parts) {
  if (!parts || !parts.length) return null;
  const m = /^start (\d+)$/.exec(parts[0]);
  return m ? parseInt(m[1], 10) : null;
}

function rcSettle(promise) {
  const rec = { settles: 0, resolved: null, rejected: null };
  const done = Promise.resolve(promise).then(
    (v) => { rec.settles += 1; rec.resolved = v; },
    (e) => {
      rec.settles += 1;
      rec.rejected = {
        kind: e && e.kind != null ? String(e.kind) : null,
        message: e && e.message ? String(e.message) : String(e),
        output: e && e.output != null ? String(e.output) : null,
      };
    }
  );
  return { rec, done };
}

async function rcAwait(rec, done, boundMs) {
  await Promise.race([done, sleep(boundMs)]);
  return rec.settles > 0;
}

async function rcWaitFor(fn, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const v = fn();
    if (v) return v;
    if (Date.now() >= deadline) return null;
    await sleep(150);
  }
}

// After a helper call settles on an identity, subscribe to the
// same identity in the ordinary streaming way and report the
// first start-line epoch the fresh subscription observes: a
// fresh producer carries a new epoch; a record the helper left
// standing replays the old one. With wantTerminal, the sampling
// also waits for the run's terminal frame before returning:
// the terminal follows the start line by the server's
// exit-confirm window, so sampling it at first sight of the
// start line reads it too early.
async function rcFollowUp(lib, identity, waitMs, wantTerminal) {
  const frames = [];
  lib.subscribe(identity, recorder(frames));
  const firstStart = await rcWaitFor(() => {
    for (const f of frames) {
      const m = /^start (\d+)$/.exec(f.raw);
      if (m) return parseInt(m[1], 10);
    }
    return null;
  }, waitMs);
  let sawTerminal = frames.some((f) => f.raw.indexOf('finished -') >= 0);
  if (wantTerminal && !sawTerminal) {
    const found = await rcWaitFor(() => {
      return frames.some((f) => f.raw.indexOf('finished -') >= 0) ? true : null;
    }, 6000);
    sawTerminal = !!found;
  }
  lib.unsubscribe(identity);
  return { firstStart, sawTerminal, frameCount: frames.length };
}

// Premise wait for the abandoned-run cells (proof 1261, Windows
// cells 15/18): a fixed 8.5 second sleep assumed the abandoned
// run had ended, but the identity frees only at connect + spawn
// + the sleeper's 6 seconds + the server's 2 second
// exit-confirm window, so over half a second of staging (routine
// on Windows) made the follow subscription join the dying run,
// which replays no start line and delivers only its closing
// frame. Observe the identity from outside itself instead: the
// built-in status stream, subscribed BEFORE the cell's library
// loads (loadLibrary swaps the global transport, and the cell's
// own reconnect must keep its instrumented client; CookieWS also
// never takes currentSocket from the socket-close cell). A
// snapshot counts only whole - the summary, then exactly the
// live_subscriptions rows it names - so a row absent from a
// torn snapshot is never read as gone. Seen first, or absence
// is vacuous; then a later whole snapshot without the row.
function rcStatusWatcher(identity) {
  const frames = [];
  const lib = loadLibrary(CookieWS, HTTP_PAGE);
  lib.connect({ url });
  lib.subscribe('ws:cmd@d2.ws.status', recorder(frames));
  const snapshots = () => {
    const whole = [];
    let want = null;
    let rows = [];
    for (const f of frames) {
      const j = f.json;
      if (!j) continue;
      if (typeof j.server_uptime_seconds === 'number') {
        want = j.live_subscriptions;
        rows = [];
        if (want === 0) { whole.push(rows); want = null; }
      } else if (want !== null && typeof j.identity === 'string') {
        rows.push(j.identity);
        if (rows.length === want) { whole.push(rows); want = null; rows = []; }
      }
    }
    return whole;
  };
  return {
    // Issue 701 diagnostic only: last whole snapshot's view.
    // Snapshot cadence may lag the instant asked; the record
    // names the count so the reader can judge that.
    peek() {
      const whole = snapshots();
      return {
        seen: whole.some((rows) => rows.indexOf(identity) >= 0),
        standingInLast: whole.length
          ? whole[whole.length - 1].indexOf(identity) >= 0 : null,
        snapshots: whole.length,
      };
    },
    async gone(boundMs) {
      const t0 = Date.now();
      let seen = false;
      let gone = false;
      let count = 0;
      await waitFor(() => {
        const whole = snapshots();
        count = whole.length;
        // Fresh in snapshot order every poll: a latched seen
        // re-judged against the snapshots before the producer
        // stood reads their absence as gone.
        seen = false;
        gone = false;
        for (const rows of whole) {
          if (rows.indexOf(identity) >= 0) seen = true;
          else if (seen) gone = true;
        }
        return gone;
      }, boundMs);
      lib.close();
      const rec = { seen, gone, snapshots: count, waitedMs: Date.now() - t0, rows: snapshots() };
      return rec;
    },
  };
}

async function runcmdMain() {
  const surfaceLib = loadLibrary(CountingWS, HTTP_PAGE);
  const surface = {
    check: 'runcmd_surface',
    present: !!(surfaceLib && typeof surfaceLib.runCommand === 'function'),
    calls: {},
  };
  for (const name of ['connect', 'subscribe', 'unsubscribe', 'resubscribe', 'send', 'onstate', 'unsubscribeAll', 'close']) {
    surface.calls[name] = surfaceLib ? typeof surfaceLib[name] : 'missing';
  }
  obs(surface);
  if (!surface.present) {
    obs({ check: 'runcmd_absent' });
    return;
  }

  const freshLib = () => {
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.connect({ url });
    return lib;
  };

  // Success on a generated identity.
  {
    const lib = freshLib();
    const t0 = Date.now();
    const { rec, done } = rcSettle(lib.runCommand('runfix.lines'));
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_success',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
      resolvedHasTerminal: typeof rec.resolved === 'string' && rec.resolved.indexOf('finished -') >= 0,
      elapsedMs: Date.now() - t0,
    });
    lib.close();
  }

  // A final partial line is part of the complete output.
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(lib.runCommand('runfix.partial'));
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_partial_line',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
    });
    lib.close();
  }

  // A supplied identity is the name slot of the long form: the
  // helper builds ws:cmd:<name>:<command> around it.
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.lines', { identity: 'supplied1' })
    );
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_supplied_identity',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
    });
    lib.close();
  }

  // Two invocations under one supplied name join the same run:
  // both resolve with the one run's output, one start epoch.
  {
    const lib = freshLib();
    const a = rcSettle(lib.runCommand('runfix.lines', { identity: 'joined1' }));
    const b = rcSettle(lib.runCommand('runfix.lines', { identity: 'joined1' }));
    const sa = await rcAwait(a.rec, a.done, 12000);
    const sb = await rcAwait(b.rec, b.done, 12000);
    const aSeg = rcSegments(a.rec.resolved);
    const bSeg = rcSegments(b.rec.resolved);
    obs({
      check: 'runcmd_joined_run',
      aSettled: sa,
      bSettled: sb,
      aSegments: aSeg,
      bSegments: bSeg,
      sameEpoch: rcStartEpoch(aSeg) !== null && rcStartEpoch(aSeg) === rcStartEpoch(bSeg),
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
    });
    lib.close();
  }

  // Two invocations in flight keep their outputs apart.
  {
    const lib = freshLib();
    const a = rcSettle(lib.runCommand('runfix.lines'));
    const b = rcSettle(lib.runCommand('runfix.lines2'));
    const sa = await rcAwait(a.rec, a.done, 12000);
    const sb = await rcAwait(b.rec, b.done, 12000);
    obs({
      check: 'runcmd_concurrent',
      aSettled: sa,
      bSettled: sb,
      aSegments: rcSegments(a.rec.resolved),
      bSegments: rcSegments(b.rec.resolved),
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
    });
    lib.close();
  }

  // Refusal: an unknown command is refused by the server, and
  // the rejection does not wedge the library.
  {
    const lib = freshLib();
    const bad = rcSettle(lib.runCommand('runfix.absent', { identity: 'refused1' }));
    const settledBad = await rcAwait(bad.rec, bad.done, 12000);
    const good = rcSettle(lib.runCommand('runfix.lines'));
    const settledGood = await rcAwait(good.rec, good.done, 12000);
    obs({
      check: 'runcmd_refusal',
      settled: settledBad,
      settles: bad.rec.settles,
      rejected: bad.rec.rejected,
      followUpSettled: settledGood,
      followUpSegments: rcSegments(good.rec.resolved),
    });
    lib.close();
  }

  // The error closing line: where the command's output could
  // not be read, the helper rejects with kind 'error' and the
  // error carries the output collected before that line. The
  // fixture command unlinks its own producer spool mid-run,
  // after the server has observed content (the t/1097 staging).
  // The cleanup follow-up does NOT re-run the spool-unlinking
  // command - its producer would fire the glob again a second
  // and a half later, inside whatever cell follows - it
  // observes a fresh run of the benign lines command under the
  // same name instead.
  {
    const lib = freshLib();
    const name = 'error1';
    const built = 'ws:cmd:error1:runfix.lines';
    const { rec, done } = rcSettle(lib.runCommand('runfix.unreadable', { identity: name }));
    const settled = await rcAwait(rec, done, 15000);
    const follow = await rcFollowUp(lib, built, 8000);
    obs({
      check: 'runcmd_error_variant',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      outputSegments: rec.rejected ? rcSegments(rec.rejected.output) : null,
      followEpoch: follow.firstStart,
    });
    lib.close();
  }

  // Cleanup after success: once the helper resolves on a
  // supplied identity, an ordinary subscription to that identity
  // starts a fresh run (a new start epoch), not a replay of the
  // run the helper consumed.
  {
    const lib = freshLib();
    const built = 'ws:cmd:cleanup1:runfix.lines';
    const { rec, done } = rcSettle(lib.runCommand('runfix.lines', { identity: 'cleanup1' }));
    const settled = await rcAwait(rec, done, 12000);
    const firstEpoch = rcStartEpoch(rcSegments(rec.resolved));
    const follow = await rcFollowUp(lib, built, 8000, true);
    obs({
      check: 'runcmd_cleanup_success',
      settled,
      firstEpoch,
      followEpoch: follow.firstStart,
      followSawTerminal: follow.sawTerminal,
    });
    lib.close();
  }

  // A shared identity: the caller's own handler on the same
  // identity is untouched by the helper's cleanup - it receives
  // both runs whole, terminal frames included, while the
  // helper resolves each time.
  {
    const lib = freshLib();
    const built = 'ws:cmd:shared1:runfix.lines';
    const callerFrames = [];
    lib.subscribe(built, recorder(callerFrames));
    const first = rcSettle(lib.runCommand('runfix.lines', { identity: 'shared1' }));
    const settledFirst = await rcAwait(first.rec, first.done, 12000);
    const second = rcSettle(lib.runCommand('runfix.lines', { identity: 'shared1' }));
    const settledSecond = await rcAwait(second.rec, second.done, 12000);
    await sleep(600);
    obs({
      check: 'runcmd_shared_identity',
      settledFirst,
      settledSecond,
      firstSegments: rcSegments(first.rec.resolved),
      secondSegments: rcSegments(second.rec.resolved),
      callerStartLines: callerFrames.filter((f) => /^start \d+$/.test(f.raw)).length,
      callerAlphaOnes: callerFrames.filter((f) => f.raw === 'alpha one').length,
      callerTerminals: callerFrames.filter((f) => f.raw.indexOf('finished -') >= 0).length,
    });
    lib.close();
  }

  // Timeout: a short caller timeout rejects a long-running
  // command, and the helper still unsubscribes - judged by the
  // fresh start epoch a later ordinary subscription observes
  // once the abandoned run has ended.
  {
    const built = 'ws:cmd:timeout1:runfix.sleeper6';
    const status = rcStatusWatcher(built);
    const lib = freshLib();
    const t0 = Date.now();
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.sleeper6', { identity: 'timeout1', timeoutMs: 1500 })
    );
    const settled = await rcAwait(rec, done, 6000);
    const rejectedMs = Date.now() - t0;
    const premise = await status.gone(30000);
    const follow = await rcFollowUp(lib, built, 8000);
    obs({
      check: 'runcmd_timeout',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      rejectedMs,
      windowStartEpoch: Math.floor(t0 / 1000),
      followEpoch: follow.firstStart,
      followSawTerminal: follow.sawTerminal,
      statusPremise: premise,
    });
    lib.close();
  }

  // Cancellation: aborting the signal mid-run rejects as
  // cancelled and cleans up the same way.
  {
    const built = 'ws:cmd:cancel1:runfix.sleeper7';
    const status = rcStatusWatcher(built);
    const lib = freshLib();
    const t0 = Date.now();
    const controller = new AbortController();
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.sleeper7', { identity: 'cancel1', signal: controller.signal })
    );
    await sleep(600);
    controller.abort();
    const settled = await rcAwait(rec, done, 6000);
    const premise = await status.gone(30000);
    const follow = await rcFollowUp(lib, built, 8000);
    obs({
      check: 'runcmd_cancel',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      windowStartEpoch: Math.floor(t0 / 1000),
      followEpoch: follow.firstStart,
      followSawTerminal: follow.sawTerminal,
      statusPremise: premise,
    });
    lib.close();
  }

  // Issue 701 DIAGNOSTIC ONLY, no judgement in the wrapper:
  // replay the pre-549 fixed 8.5 second follow (proof 1363
  // shape) beside the status watcher, once unstaged and once
  // with a staged 2 second pre-start delay in the fixture
  // (mechanism variant, never claimed as the 1363 instance).
  // Epochs, identity standing at the follow, retirement and
  // the fresh epoch after are reported for reading; the
  // shipped cells above are unchanged and nothing here is
  // asserted, so timing on any leg cannot red the suite.
  for (const variant of [
    { name: 'diag701_old', cmd: 'runfix.sleeper6', id: 'diag701a', timeoutMs: 1500 },
    { name: 'diag701_delay', cmd: 'runfix.sleeper701delay', id: 'diag701b', timeoutMs: 5000 },
  ]) {
    const built = 'ws:cmd:' + variant.id + ':' + variant.cmd;
    const status = rcStatusWatcher(built);
    const lib = freshLib();
    const t0 = Date.now();
    const { rec, done } = rcSettle(
      lib.runCommand(variant.cmd, { identity: variant.id, timeoutMs: variant.timeoutMs })
    );
    const settled = await rcAwait(rec, done, 9000);
    const rejectedMs = Date.now() - t0;
    const out = rec.rejected && rec.rejected.output;
    const m = typeof out === 'string' ? /^start (\d+)$/m.exec(out) : null;
    const remaining = 8500 - (Date.now() - t0);
    if (remaining > 0) await sleep(remaining);
    const atFollow = status.peek();
    const followAtMs = Date.now() - t0;
    const follow = await rcFollowUp(lib, built, 8000);
    const followDoneMs = Date.now() - t0;
    const premise = await status.gone(30000);
    const fresh = await rcFollowUp(lib, built, 8000);
    const windowStartEpoch = Math.floor(t0 / 1000);
    obs({
      check: variant.name,
      settled, rejectedMs, rejected: rec.rejected,
      firstEpoch: m ? parseInt(m[1], 10) : null,
      windowStartEpoch, atFollow, followAtMs, followDoneMs,
      followEpoch: follow.firstStart,
      followSawTerminal: follow.sawTerminal,
      followFrames: follow.frameCount,
      // The shipped predicate (t/1125 timeout/cancel), read
      // as evidence only: a held identity should not pass it.
      predicateWouldPass: follow.firstStart !== null
        && follow.firstStart > windowStartEpoch + 4,
      retirement: { seen: premise.seen, gone: premise.gone,
        waitedMs: premise.waitedMs, snapshots: premise.snapshots },
      freshEpoch: fresh.firstStart,
      totalMs: Date.now() - t0,
    });
    lib.close();
  }

  // An already-aborted signal rejects before anything is
  // subscribed: an ordinary subscription afterwards observes a
  // run that starts only then.
  {
    const lib = freshLib();
    const built = 'ws:cmd:preabort1:runfix.sleeper8';
    let subscribeCalls = 0;
    const subscribe = lib.subscribe;
    lib.subscribe = function (...args) {
      subscribeCalls++;
      return subscribe.apply(this, args);
    };
    const controller = new AbortController();
    controller.abort();
    const callEpoch = Math.floor(Date.now() / 1000);
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.sleeper8', { identity: 'preabort1', signal: controller.signal })
    );
    const settled = await rcAwait(rec, done, 6000);
    await sleep(2500);
    const preAbortSubscribeCalls = subscribeCalls;
    lib.subscribe = subscribe;
    const follow = await rcFollowUp(lib, built, 8000);
    obs({
      check: 'runcmd_pre_aborted',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      preAbortSubscribeCalls,
      callEpoch,
      followEpoch: follow.firstStart,
    });
    lib.close();
  }

  // Connection failure: no server listening at the endpoint.
  if (deadPort) {
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.connect({ url: 'ws://127.0.0.1:' + deadPort });
    const { rec, done } = rcSettle(lib.runCommand('runfix.lines'));
    const settled = await rcAwait(rec, done, 15000);
    obs({
      check: 'runcmd_connection',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
    });
    lib.close();
  }

  // Connection, the settled wording exactly: the socket
  // closes while the call is pending. The library itself will
  // reconnect, but the call rejects as connection, and the
  // helper's cleanup stands - judged, once the abandoned run
  // has ended, by the fresh start epoch an ordinary
  // subscription observes, as the other rejection cells judge
  // it. The socket kill is the driver's own phase 1 pattern.
  {
    const built = 'ws:cmd:close1:runfix.sleeper9';
    const status = rcStatusWatcher(built);
    const lib = freshLib();
    const t0 = Date.now();
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.sleeper9', { identity: 'close1' })
    );
    await sleep(1000);
    if (currentSocket) currentSocket.close();
    const settled = await rcAwait(rec, done, 8000);
    const premise = await status.gone(30000);
    const follow = await rcFollowUp(lib, built, 8000);
    obs({
      check: 'runcmd_socket_close',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      windowStartEpoch: Math.floor(t0 / 1000),
      followEpoch: follow.firstStart,
      followSawTerminal: follow.sawTerminal,
      statusPremise: premise,
    });
    lib.close();
  }

  // No timeout of the helper's own when timeoutMs is absent: a
  // command that runs for three seconds still resolves.
  {
    const lib = freshLib();
    const t0 = Date.now();
    const { rec, done } = rcSettle(lib.runCommand('runfix.slow'));
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_no_default_timeout',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
      elapsedMs: Date.now() - t0,
    });
    lib.close();
  }

  // The stale close rejects a pending call (issue 549,
  // Ryan's ruling 18 Dec 2026: the rejecting contract
  // stands). The library marks the socket stale after 45
  // seconds of total frame silence and closes it in the
  // same tick, never leaving a half-open socket standing,
  // so a call whose command is still silent at that mark
  // rejects as connection - the close, not the command's
  // end, settles it - carrying the output collected before
  // the silence and nothing the command prints after it.
  // This cell replaces the pre-549 cell in place: that one
  // pinned the opposite contract, a silent command
  // resolving after the stale window, which the stale
  // close makes false by design. The fixture is silent for
  // 48 seconds. The server's liveness beats would normally
  // keep resetting the stale clock (that is their design),
  // so this scenario loads the library over the transport
  // that swallows the beats: the stale state is then
  // genuinely entered. The observation records the states
  // with their times, the last frame the library saw before
  // the stale state (the silence is judged from that frame,
  // not from when the call began, so staging time on a
  // loaded leg is never charged to the bound), that the
  // call was still pending when the stale state fired, and
  // the call's standing after the reconnect and after the
  // window in which the command's resumed line was due:
  // the settled call is untouched by either. A replay may
  // launch a fresh run of the command server-side (the
  // known 549 follow-up); this cell asserts nothing about
  // that run, only that the settled call does not move.
  {
    LivenessDropWS.delivered = [];
    const lib = loadLibrary(LivenessDropWS, HTTP_PAGE);
    lib.connect({ url });
    const holder = { rec: null, staleAt: null, pendingAtStale: null, states: [] };
    lib.onstate((state) => {
      holder.states.push({ state, at: Date.now() });
      if (state === 'stale' && holder.staleAt === null) {
        holder.staleAt = Date.now();
        holder.pendingAtStale = holder.rec ? holder.rec.settles === 0 : null;
      }
    });
    const t0 = Date.now();
    const { rec, done } = rcSettle(lib.runCommand('runfix.slowstale'));
    holder.rec = rec;
    const settled = await rcAwait(rec, done, 75000);
    const settleAt = settled ? Date.now() : null;
    const startFrame = LivenessDropWS.delivered.find(
      (f) => /start \d+/.test(f.text)) || null;
    const beforeStale = holder.staleAt === null ? []
      : LivenessDropWS.delivered.filter((f) => f.at <= holder.staleAt);
    const lastFrame = beforeStale.length
      ? beforeStale[beforeStale.length - 1] : null;
    if (settled) {
      // Stand through the reconnect and past the resumed
      // line's window: the fixture prints it 48 seconds
      // after its start line, and the start frame reached
      // the library no earlier than it was printed, so four
      // seconds past that mark is past the line itself.
      await waitFor(
        () => holder.states.some((s) => s.state === 'reconnected'), 10000);
      const resumedBy = (startFrame ? startFrame.at : t0) + 52000;
      const remaining = resumedBy - Date.now();
      if (remaining > 0) await sleep(remaining);
    }
    obs({
      check: 'runcmd_stale_close_rejects',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      resolved: rec.resolved,
      startDelivered: startFrame !== null,
      sawStale: holder.staleAt !== null,
      staleAfterMs: holder.staleAt === null ? null : holder.staleAt - t0,
      pendingAtStale: holder.pendingAtStale,
      silenceMs: (lastFrame && holder.staleAt !== null)
        ? holder.staleAt - lastFrame.at : null,
      settleAfterSilenceMs: (lastFrame && settleAt !== null)
        ? settleAt - lastFrame.at : null,
      settleAfterStaleMs: (holder.staleAt !== null && settleAt !== null)
        ? settleAt - holder.staleAt : null,
      elapsedMs: settleAt === null ? null : settleAt - t0,
      states: holder.states.map((s) => s.state),
    });
    lib.close();
  }

  // Guard (ticket R1 and AC4): an ordinary long-running
  // subscription runs undisturbed alongside a one-shot call,
  // and the ordinary unsubscribe still stops its delivery.
  {
    const lib = freshLib();
    const guardFrames = [];
    lib.subscribe('ws:cmd@runfix.guard', recorder(guardFrames));
    const { rec, done } = rcSettle(lib.runCommand('runfix.lines'));
    const settled = await rcAwait(rec, done, 12000);
    await sleep(2600);
    lib.unsubscribe('ws:cmd@runfix.guard');
    await sleep(400);
    const ticksAtUnsub = guardFrames.filter((f) => /^tick \d+$/.test(f.raw)).length;
    await sleep(2300);
    const ticksLater = guardFrames.filter((f) => /^tick \d+$/.test(f.raw)).length;
    obs({
      check: 'runcmd_guard_streaming',
      oneShotSettled: settled,
      oneShotSegments: rcSegments(rec.resolved),
      guardSawStart: guardFrames.some((f) => /^start \d+$/.test(f.raw)),
      guardSawRefusal: guardFrames.some((f) => /refused/i.test(f.raw)),
      ticksAtUnsub,
      ticksGrewAfterUnsub: ticksLater - ticksAtUnsub,
    });
    lib.close();
  }

  // Pin round 2 (PR 363 adjudication): a validation refusal
  // carries kind 'invalid', distinct from 'error'.
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(lib.runCommand(''));
    const settled = await rcAwait(rec, done, 6000);
    obs({
      check: 'runcmd_invalid_kind',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
    });
    lib.close();
  }

  // Pin round 2: an explicit close() settles a pending call
  // with kind 'connection'.
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.sleeper6', { identity: 'xclose1' })
    );
    await sleep(1000);
    lib.close();
    const settled = await rcAwait(rec, done, 8000);
    obs({
      check: 'runcmd_explicit_close',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
    });
  }

  // Pin round 2: a settled call's state handler is spliced
  // by its cleanup, so the handler count returns to its
  // baseline - a later state change must not reach it. The
  // driver's patch of the public onstate counts the handlers
  // registered during the call and every invocation each
  // receives; the snapshot at settlement is compared with
  // the count after a forced close-and-reconnect cycle.
  {
    const lib = freshLib();
    const registrations = [];
    const origOnstate = lib.onstate;
    lib.onstate = function (fn) {
      const entry = { calls: 0 };
      registrations.push(entry);
      return origOnstate.call(lib, function (state) {
        entry.calls += 1;
        fn(state);
      });
    };
    const before = registrations.length;
    const { rec, done } = rcSettle(lib.runCommand('runfix.lines'));
    const settled = await rcAwait(rec, done, 12000);
    const during = registrations.slice(before);
    const callsAtSettle = during.map((e) => e.calls);
    if (currentSocket) currentSocket.close();
    await sleep(4000);
    const callsAfter = during.map((e) => e.calls);
    obs({
      check: 'runcmd_state_handler_cleanup',
      settled,
      segments: rcSegments(rec.resolved),
      registeredDuringCall: during.length,
      callsAtSettle,
      callsAfter,
    });
    lib.close();
  }

  // Pin round 2: two calls joined on one entry - the first
  // settling early, on its own timeout, removes only its
  // own handler and sends no unsubscribe while the second
  // still pends on the entry; the second still receives
  // its closing line and settles on the run's output.
  {
    const lib = freshLib();
    const a = rcSettle(
      lib.runCommand('runfix.slow', { identity: 'join2', timeoutMs: 800 })
    );
    const b = rcSettle(lib.runCommand('runfix.slow', { identity: 'join2' }));
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    obs({
      check: 'runcmd_joined_early_settle',
      aSettled,
      aRejected: a.rec.rejected,
      bSettled,
      bRejected: b.rec.rejected,
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
  }

  // Pin round 2: a pending call under a supplied name
  // follows the replacement run declared when a later
  // subscription under the same name changes the arguments
  // - it receives the replacement run's output and its
  // closing line. The second call's own start epoch is
  // reported so the wrapper can judge that the first call
  // received the replacement run's start line, not only
  // the first run's.
  {
    const lib = freshLib();
    const a = rcSettle(lib.runCommand('runfix.slow', { identity: 'repl1' }));
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.slow again', { identity: 'repl1' })
    );
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const aSegments = rcSegments(a.rec.resolved);
    const bSegments = rcSegments(b.rec.resolved);
    obs({
      check: 'runcmd_replacement_follows',
      aSettled,
      aRejected: a.rec.rejected,
      aSegments,
      aStartEpochs: (aSegments || [])
        .map((s) => /^start (\d+)$/.exec(s))
        .filter(Boolean)
        .map((m) => parseInt(m[1], 10)),
      bSettled,
      bRejected: b.rec.rejected,
      bSegments,
      bStartEpoch: rcStartEpoch(bSegments),
    });
    lib.close();
  }

  // Pin round 2: the closing-line checks match the exact
  // text for the subscribed command - a closing-shaped
  // line belonging to another command, printed as output,
  // does not end the call, in either closing shape.
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(lib.runCommand('runfix.decoy'));
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_decoy_close',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
    });
    lib.close();
  }
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(lib.runCommand('runfix.decoyerr'));
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_decoy_error',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
    });
    lib.close();
  }

  // Owen's senior-review pin: the command-line parse must
  // not assume its match - a command string with no
  // non-space word (whitespace only, or leading whitespace)
  // is a malformed call and must settle under the contract,
  // kind 'invalid' with the output property present, never
  // as a raw error with neither. The leading-whitespace
  // call is judged on the contract floor only: it settles,
  // and any rejection carries a kind and the output
  // property.
  {
    const lib = freshLib();
    const a = rcSettle(lib.runCommand('   '));
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const b = rcSettle(lib.runCommand(' runfix.lines'));
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    obs({
      check: 'runcmd_whitespace_invalid',
      aSettled,
      aRejected: a.rec.rejected,
      bSettled,
      bRejected: b.rec.rejected,
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
  }

  // Adjudicated pin round 3: a call whose supplied name
  // equals its command canonicalises to the short form,
  // whose extracted command segment is empty - the expected
  // closing text then names an empty command and the call
  // pends indefinitely. The call must resolve on the
  // server's real closing line for its command.
  {
    const lib = freshLib();
    const { rec, done } = rcSettle(
      lib.runCommand('runfix.lines', { identity: 'runfix.lines' })
    );
    const settled = await rcAwait(rec, done, 12000);
    obs({
      check: 'runcmd_identity_is_command',
      settled,
      settles: rec.settles,
      rejected: rec.rejected,
      segments: rcSegments(rec.resolved),
    });
    lib.close();
  }

  // Adjudicated pin round 3: after a call follows a
  // replacement, its vacated entry stands live with no
  // handlers, so a later call on that identity registers
  // its handler but sends no subscription and receives no
  // frames. The later call must subscribe and complete.
  {
    const lib = freshLib();
    const a = rcSettle(lib.runCommand('runfix.slow', { identity: 'vac1' }));
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.slow again', { identity: 'vac1' })
    );
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const c = rcSettle(lib.runCommand('runfix.slow', { identity: 'vac1' }));
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    obs({
      check: 'runcmd_vacated_identity',
      aSettled,
      bSettled,
      cSettled,
      cRejected: c.rec.rejected,
      cSegments: rcSegments(c.rec.resolved),
    });
    lib.close();
  }

  // Adjudicated pin round 4: the early settle. A call
  // watching its replacement aborts before the
  // replacement's first frame; its cleanup leaves by the
  // unsubscribe verb under its own identity, which the
  // server resolves by id to the id's current run - the
  // replacement's - and removes this connection from it.
  // The replacement must remain subscribed and complete
  // on its own run.
  {
    const lib = freshLib();
    const controller = new AbortController();
    const a = rcSettle(
      lib.runCommand('runfix.slow', {
        identity: 'es1',
        signal: controller.signal,
      })
    );
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.slow again', { identity: 'es1' })
    );
    controller.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    obs({
      check: 'runcmd_early_settle',
      aSettled,
      aRejected: a.rec.rejected,
      bSettled,
      bRejected: b.rec.rejected,
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
  }

  // Adjudicated pin round 4: the short-form follow. Two
  // calls whose supplied name equals the command stand on
  // the server as two independent short-form runs - a
  // replacement can never reach a short-form run - so the
  // first call must settle on its own run's output only,
  // with no promotion onto the second stream. The mark
  // fixture names its own argument list in its output, so
  // a joined run (one identity serving both calls) is
  // told from two runs by the marker each call carries.
  {
    const lib = freshLib();
    const a = rcSettle(
      lib.runCommand('runfix.mark', { identity: 'runfix.mark' })
    );
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.mark again', { identity: 'runfix.mark' })
    );
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    obs({
      check: 'runcmd_short_form_no_follow',
      aSettled,
      aRejected: a.rec.rejected,
      aSegments: rcSegments(a.rec.resolved),
      bSettled,
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
  }

  // Adjudicated pin round 5: duplicate watches. Two calls
  // declare the same replacement before it emits, so the
  // first call holds two watches on the one identity; when
  // the replacement's first frame lands, the second watch
  // must not promote the call off the run it just joined.
  // The replacement is the gated slow3, so both
  // declarations land before any frame, on any machine
  // speed. Judged by all three calls settling on the
  // replacement.
  {
    const lib = freshLib();
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow3-started';
    const releaseFile = tmp + '/d2-slow3-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const a = rcSettle(lib.runCommand('runfix.slow3', { identity: 'd1' }));
    await sleep(1000);
    const b1 = rcSettle(
      lib.runCommand('runfix.slow3 wait', { identity: 'd1' })
    );
    let bStood = false;
    const stoodDeadline = Date.now() + 10000;
    while (Date.now() < stoodDeadline) {
      if (fs.existsSync(startedFile)) { bStood = true; break; }
      await sleep(100);
    }
    const b2 = rcSettle(
      lib.runCommand('runfix.slow3 wait', { identity: 'd1' })
    );
    await sleep(300);
    try { fs.writeFileSync(releaseFile, ''); } catch (err) {}
    const b1Settled = await rcAwait(b1.rec, b1.done, 12000);
    const b2Settled = await rcAwait(b2.rec, b2.done, 12000);
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const aSegments = rcSegments(a.rec.resolved);
    const b1Segments = rcSegments(b1.rec.resolved);
    obs({
      check: 'runcmd_duplicate_watches',
      bStood,
      aSettled,
      aRejected: a.rec.rejected,
      aSegments,
      aStartEpochs: (aSegments || [])
        .map((s) => /^start (\d+)$/.exec(s))
        .filter(Boolean)
        .map((m) => parseInt(m[1], 10)),
      b1Settled,
      b1Segments,
      b1StartEpoch: rcStartEpoch(b1Segments),
      b2Settled,
      b2Segments: rcSegments(b2.rec.resolved),
    });
    lib.close();
  }

  // Adjudicated pin round 5: the unretired vacated entry.
  // A call watching its replacement aborts before the
  // replacement's first frame; the group guard rightly
  // sends no unsubscribe, but its own entry is left
  // standing live and empty. A later call on the first
  // call's original arguments must subscribe afresh and
  // complete on a fresh run of its own, not stand in the
  // empty entry receiving nothing.
  {
    const lib = freshLib();
    const controller = new AbortController();
    const a = rcSettle(
      lib.runCommand('runfix.slow', {
        identity: 'v1',
        signal: controller.signal,
      })
    );
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.slow again', { identity: 'v1' })
    );
    controller.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    const c = rcSettle(lib.runCommand('runfix.slow', { identity: 'v1' }));
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    const bSegments = rcSegments(b.rec.resolved);
    const cSegments = rcSegments(c.rec.resolved);
    obs({
      check: 'runcmd_unretired_vacated',
      aSettled,
      aRejected: a.rec.rejected,
      bSettled,
      bSegments,
      bStartEpoch: rcStartEpoch(bSegments),
      cSettled,
      cRejected: c.rec.rejected,
      cSegments,
      cStartEpoch: rcStartEpoch(cSegments),
    });
    lib.close();
  }

  // Adjudicated pin round 5: the return to earlier
  // arguments. A call on the first arguments, a
  // replacement declared on the second, then a third call
  // on the first arguments again, all before the
  // replacement emits (the gated slow3 again): the third
  // call joins an identity whose run the group has
  // already replaced, so it must follow the group to the
  // replacement and settle on its output.
  {
    const lib = freshLib();
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow3-started';
    const releaseFile = tmp + '/d2-slow3-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const a = rcSettle(lib.runCommand('runfix.slow3', { identity: 'r3' }));
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.slow3 wait', { identity: 'r3' })
    );
    let bStood = false;
    const stoodDeadline = Date.now() + 10000;
    while (Date.now() < stoodDeadline) {
      if (fs.existsSync(startedFile)) { bStood = true; break; }
      await sleep(100);
    }
    const c = rcSettle(lib.runCommand('runfix.slow3', { identity: 'r3' }));
    await sleep(300);
    try { fs.writeFileSync(releaseFile, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    const bSegments = rcSegments(b.rec.resolved);
    const cSegments = rcSegments(c.rec.resolved);
    obs({
      check: 'runcmd_return_to_earlier',
      bStood,
      aSettled,
      bSettled,
      bSegments,
      bStartEpoch: rcStartEpoch(bSegments),
      cSettled,
      cRejected: c.rec.rejected,
      cSegments,
      cStartEpochs: (cSegments || [])
        .map((s) => /^start (\d+)$/.exec(s))
        .filter(Boolean)
        .map((m) => parseInt(m[1], 10)),
    });
    lib.close();
  }

  // Adjudicated pin round 4: the discarded earlier watch.
  // A watches replacement B; before B emits, replacement
  // C is declared under the same name, discarding A's
  // watch on B; C's creation is then refused while the
  // server preserves B. A must still receive B's output
  // and closing line and settle on B; at the pre-fix head
  // A pends, and the bounded wait reads the pend as the
  // failure. The frame order is gated, not timed: B's
  // fixture (slow3, the 'wait' argument) signals that its
  // producer stands by creating a file in the temp dir
  // and holds all output until the driver creates the
  // release file, which it does only after observing C's
  // refusal - so B cannot emit before C is declared, on
  // any machine speed, and each prerequisite wait is
  // bounded and named in the observations. The wrapper
  // passes the slow3 path as the ninth argument.
  {
    const lib = freshLib();
    const slow3Fixture = process.argv[8] || '';
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow3-started';
    const releaseFile = tmp + '/d2-slow3-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const a = rcSettle(lib.runCommand('runfix.slow3', { identity: 'w1' }));
    await sleep(1000);
    const b = rcSettle(
      lib.runCommand('runfix.slow3 wait', { identity: 'w1' })
    );
    let bStood = false;
    const stoodDeadline = Date.now() + 10000;
    while (Date.now() < stoodDeadline) {
      if (fs.existsSync(startedFile)) { bStood = true; break; }
      await sleep(100);
    }
    let removed = false;
    if (slow3Fixture) {
      try { fs.unlinkSync(slow3Fixture); } catch (err) {}
      removed = !fs.existsSync(slow3Fixture);
    }
    const c = rcSettle(
      lib.runCommand('runfix.slow3 more', { identity: 'w1' })
    );
    const cSettled = await rcAwait(c.rec, c.done, 10000);
    try { fs.writeFileSync(releaseFile, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 15000);
    const aSettled = await rcAwait(a.rec, a.done, 15000);
    const aSegments = rcSegments(a.rec.resolved);
    const bSegments = rcSegments(b.rec.resolved);
    obs({
      check: 'runcmd_discarded_watch',
      bStood,
      removed,
      aSettled,
      aRejected: a.rec.rejected,
      aSegments,
      aStartEpochs: (aSegments || [])
        .map((s) => /^start (\d+)$/.exec(s))
        .filter(Boolean)
        .map((m) => parseInt(m[1], 10)),
      bSettled,
      bSegments,
      bStartEpoch: rcStartEpoch(bSegments),
      cSettled,
      cRejected: c.rec.rejected,
    });
    lib.close();
  }

  // Adjudicated pin round 3: a refused replacement must
  // leave the first call bound to its own run. The staging
  // is the dispatcher's live resolution: a producer
  // creation resolves its command file on the filesystem
  // at that moment, with no cache, so removing the slow
  // fixture executable after the first call's producer
  // stands (its start line seen) makes the second call's
  // creation resolve to nothing and refuse, while the
  // server preserves the first run untouched. This
  // scenario runs last: it removes the fixture the
  // earlier scenarios used. The wrapper passes the
  // fixture's path as the eighth argument.
  {
    const lib = freshLib();
    const slowFixture = process.argv[7] || '';
    const a = rcSettle(lib.runCommand('runfix.slow', { identity: 'refx' }));
    let sawStart = false;
    lib.subscribe('ws:cmd:refx:runfix.slow', (frame) => {
      const raw = frame && typeof frame === 'object' ? frame.raw : '';
      if (String(raw).indexOf('start ') >= 0) sawStart = true;
    });
    const startDeadline = Date.now() + 10000;
    while (!sawStart && Date.now() < startDeadline) await sleep(100);
    let removed = false;
    if (sawStart && slowFixture) {
      try { fs.unlinkSync(slowFixture); } catch (err) {}
      removed = !fs.existsSync(slowFixture);
    }
    const b = rcSettle(
      lib.runCommand('runfix.slow again', { identity: 'refx' })
    );
    const bSettled = await rcAwait(b.rec, b.done, 10000);
    const aSettled = await rcAwait(a.rec, a.done, 15000);
    obs({
      check: 'runcmd_refused_replacement',
      sawStart,
      removed,
      aSettled,
      aRejected: a.rec.rejected,
      aSegments: rcSegments(a.rec.resolved),
      bSettled,
      bRejected: b.rec.rejected,
    });
    lib.close();
  }

  // Adjudicated pin round 5: the ordinary-subscribe
  // declaration. A replacement can be declared by a
  // page-level D2WS.subscribe under the same name and
  // command with different arguments, not only by another
  // runCommand; a pending call must follow it and settle
  // on its output - and must keep its original binding
  // when that declaration is refused (the second half:
  // the fixture executable removed before the page
  // subscribes, so the declaration refuses and the call
  // completes on its own run). The scenario has its own
  // fixture, slow4, whose removal disturbs no other
  // staging; the wrapper passes its path as the tenth
  // argument.
  {
    const lib = freshLib();
    const slow4Fixture = process.argv[9] || '';
    // Each page action waits, bounded, for the original
    // run's start frame: a fixed delay does not establish
    // that the producer is up and its output exists to
    // carry over, nor that it has read its executable.
    const watch1 = [];
    lib.subscribe('ws:cmd:p4:runfix.slow4',
      (f) => { watch1.push(f.raw); });
    const a1 = rcSettle(lib.runCommand('runfix.slow4', { identity: 'p4' }));
    await rcWaitFor(() => watch1.some(
      (x) => x.indexOf('start ') >= 0), 10000);
    lib.subscribe('ws:cmd:p4:runfix.slow4?again', () => {});
    const a1Settled = await rcAwait(a1.rec, a1.done, 12000);
    const a1Segments = rcSegments(a1.rec.resolved);
    const watch2 = [];
    lib.subscribe('ws:cmd:p5:runfix.slow4',
      (f) => { watch2.push(f.raw); });
    const a2 = rcSettle(lib.runCommand('runfix.slow4', { identity: 'p5' }));
    await rcWaitFor(() => watch2.some(
      (x) => x.indexOf('start ') >= 0), 10000);
    let removed = false;
    if (slow4Fixture) {
      try { fs.unlinkSync(slow4Fixture); } catch (err) {}
      removed = !fs.existsSync(slow4Fixture);
    }
    lib.subscribe('ws:cmd:p5:runfix.slow4?again', () => {});
    const a2Settled = await rcAwait(a2.rec, a2.done, 12000);
    obs({
      check: 'runcmd_page_subscribe_declares',
      a1Settled,
      a1Rejected: a1.rec.rejected,
      a1Segments,
      a1StartEpochs: (a1Segments || [])
        .map((s) => /^start (\d+)$/.exec(s))
        .filter(Boolean)
        .map((m) => parseInt(m[1], 10)),
      removed,
      a2Settled,
      a2Rejected: a2.rec.rejected,
      a2Segments: rcSegments(a2.rec.resolved),
    });
    lib.close();
  }

  // Deferred retirements carry through later declarations:
  // an earlier call stands on the first call's identity, so
  // when the first call aborts against the first declared
  // replacement, the earlier call's watch on that identity
  // keeps the vacated entry standing - the last-helper
  // retirement cannot fire, and only the carry can retire
  // the entry, when the second replacement's first frame
  // confirms the retirement the first declaration was owed.
  // The vacated entry's retirement is judged by a retry of
  // the first call: carried, the retry subscribes a fresh
  // run of its own; uncarried, the retry stands in the
  // live-but-empty entry and no producer ever stands for
  // it. The two-channel fixture holds the first spellings
  // on channel 1 and the replacements on channel 2, so the
  // second replacement runs to completion before the retry
  // while the first replacement never emits at all.
  {
    const lib = freshLib();
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow7-started-1';
    const release1 = tmp + '/d2-slow7-release-1';
    const started2 = tmp + '/d2-slow7-started-2';
    const release2 = tmp + '/d2-slow7-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    const a0 = rcSettle(lib.runCommand('runfix.slow7 wait1 a0', { identity: 'g7' }));
    const a0Stood = await stood(started1);
    try { fs.unlinkSync(started1); } catch (err) {}
    const controller = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'g7', signal: controller.signal }));
    const aStood = await stood(started1);
    try { fs.unlinkSync(started1); } catch (err) {}
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2 x', { identity: 'g7' }));
    const bStood = await stood(started2);
    try { fs.unlinkSync(started2); } catch (err) {}
    controller.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const c = rcSettle(lib.runCommand('runfix.slow7 wait2 y', { identity: 'g7' }));
    const cStood = await stood(started2);
    try { fs.unlinkSync(started2); } catch (err) {}
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    const a0Settled = await rcAwait(a0.rec, a0.done, 12000);
    const a2 = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'g7' }));
    const a2Stood = await stood(started1);
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    const a2Settled = await rcAwait(a2.rec, a2.done, 12000);
    obs({
      check: 'runcmd_deferred_carries',
      a0Stood, aStood, bStood, cStood, aSettled,
      aRejected: a.rec.rejected,
      bSettled,
      bRejected: b.rec.rejected,
      bSegments: rcSegments(b.rec.resolved),
      cSettled,
      cRejected: c.rec.rejected,
      cSegments: rcSegments(c.rec.resolved),
      a0Settled, a2Stood, a2Settled,
      a2Rejected: a2.rec.rejected,
      a2Segments: rcSegments(a2.rec.resolved),
    });
    lib.close();
  }

  // Only the group-empty sweep can retire the handlerless
  // short-form entry: it never gets its own helper cleanup
  // and is outside the named declaration list. Hold and
  // discard its initial send so only a fresh probe can
  // start its producer.
  {
    const lib = loadLibrary(GatedWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow6-started';
    const releaseFile = tmp + '/d2-slow6-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const stood = async () => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(startedFile)) return true;
        await sleep(120);
      }
      return fs.existsSync(startedFile);
    };
    const probeIdentity = 'ws:cmd@runfix.slow6?wait';
    gateReleased = false;
    gateHeldSend = null;
    const sock = await rcWaitFor(() => currentSocket?.readyState === 1 && currentSocket, 6000);
    if (sock) {
      sock.holdText = probeIdentity;
      lib.subscribe(probeIdentity);
      sock.holdText = null;
    }
    const probeSeeded = !!gateHeldSend;
    gateHeldSend = null;
    const shared = new AbortController();
    const a1 = rcSettle(lib.runCommand('runfix.slow6 wait a', { identity: 'runfix.slow6', signal: shared.signal }));
    const a2 = rcSettle(lib.runCommand('runfix.slow6 wait a', { identity: 'runfix.slow6', signal: shared.signal }));
    const aStood = await stood();
    try { fs.unlinkSync(startedFile); } catch (err) {}
    const bController = new AbortController();
    const b = rcSettle(lib.runCommand('runfix.slow6 wait x', { identity: 'runfix.slow6', signal: bController.signal }));
    const bStood = await stood();
    shared.abort();
    const a1Settled = await rcAwait(a1.rec, a1.done, 6000);
    const a2Settled = await rcAwait(a2.rec, a2.done, 6000);
    // A's per-identity cleanup must leave the handlerless
    // entry live while B is still pending.
    if (probeSeeded) {
      sock.holdText = probeIdentity;
      lib.subscribe(probeIdentity);
      sock.holdText = null;
    }
    const probeStillLive = probeSeeded && !gateHeldSend;
    gateHeldSend = null;
    bController.abort();
    const bSettled = await rcAwait(b.rec, b.done, 6000);
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    let probeStart = false;
    const canProbe = probeStillLive && a1Settled && a2Settled && bSettled;
    if (canProbe) {
      lib.subscribe(probeIdentity, (frame) => {
        if (frame && typeof frame.raw === 'string'
          && /^start \d+$/.test(frame.raw)) probeStart = true;
      });
    }
    const probeStood = canProbe && await stood();
    try { fs.writeFileSync(releaseFile, ''); } catch (err) {}
    const probeStartSeen = probeStood && !!(await rcWaitFor(() => probeStart, 8000));
    obs({
      check: 'runcmd_deferred_last_detach',
      aStood, bStood, a1Settled, a2Settled,
      a1Rejected: a1.rec.rejected,
      a2Rejected: a2.rec.rejected,
      bSettled,
      bRejected: b.rec.rejected,
      probeSeeded, probeStillLive, probeStood, probeStart: probeStartSeen,
    });
    lib.close();
  }

  // A replacement declared by resubscribe is followed: the
  // resubscribed identity's entry was created and
  // unsubscribed before the call, and a later declaration
  // in the group was interposed and unsubscribed, so the
  // group's latest at the call's creation names the other
  // identity and only the resubscribe's own registration
  // can set the call watching the replacement it declares.
  {
    const lib = freshLib();
    const noop = () => {};
    lib.subscribe('ws:cmd:z6:runfix.slow5?b', noop);
    lib.unsubscribe('ws:cmd:z6:runfix.slow5?b');
    lib.subscribe('ws:cmd:z6:runfix.slow5?c', noop);
    lib.unsubscribe('ws:cmd:z6:runfix.slow5?c');
    const { rec, done } = rcSettle(lib.runCommand('runfix.slow5 a', { identity: 'z6' }));
    await sleep(400);
    lib.resubscribe('ws:cmd:z6:runfix.slow5?b');
    const aSettled = await rcAwait(rec, done, 12000);
    const aSegments = rcSegments(rec.resolved);
    obs({
      check: 'runcmd_resubscribe_declares',
      aSettled,
      aRejected: rec.rejected,
      aSegments,
    });
    lib.close();
  }

  // Declaration order across the socket-open replay: two
  // calls under one name are issued before the socket opens,
  // so both subscriptions stand when the connection lands
  // and the replay re-sends the older spelling after the
  // newer declaration was already made at subscribe time.
  // The replayed older declaration must not install a watch
  // on the newer call: the older run emits its start line
  // before the server reads the newer verb, and a backward
  // watch would promote the newer call onto the older run,
  // retire the newer entry, and drop the replacement's
  // frames - closing line included - leaving both pending.
  // The transport holds the newer verb until the older
  // run's first frame has been delivered to a page handler
  // on the older identity, so the order is enforced by the
  // delivery itself, not by a delay: read in one pass, the
  // server would retire the older run before it ever
  // emitted and the staging would judge nothing. The gate
  // is bounded; if the older run never emits, the staging
  // reports the gate as failed rather than passing quietly.
  {
    gateReleased = false;
    gateHeldSend = null;
    let gateFailed = false;
    const lib = loadLibrary(GatedWS, HTTP_PAGE);
    lib.connect({ url });
    if (currentSocket) {
      currentSocket.holdText = 'ws:cmd:p7:runfix.slow5?again';
    }
    const a = rcSettle(lib.runCommand('runfix.slow5', { identity: 'p7' }));
    lib.subscribe('ws:cmd:p7:runfix.slow5', () => {
      if (!gateReleased) {
        gateReleased = true;
        if (gateHeldSend) {
          const send = gateHeldSend;
          gateHeldSend = null;
          send();
        }
      }
    });
    const gateWatchdog = setTimeout(() => {
      if (!gateReleased) {
        gateFailed = true;
        gateReleased = true;
        if (gateHeldSend) {
          const send = gateHeldSend;
          gateHeldSend = null;
          send();
        }
      }
    }, 10000);
    const b = rcSettle(lib.runCommand('runfix.slow5 again', { identity: 'p7' }));
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    clearTimeout(gateWatchdog);
    const aSegments = rcSegments(a.rec.resolved);
    const bSegments = rcSegments(b.rec.resolved);
    obs({
      check: 'runcmd_declaration_order_replay',
      aSettled, bSettled, gateFailed,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      aSegments, bSegments,
      aStartEpochs: (aSegments || [])
        .map((s) => /^start (\d+)$/.exec(s))
        .filter(Boolean)
        .map((m) => parseInt(m[1], 10)),
      bStartEpoch: rcStartEpoch(bSegments),
    });
    lib.close();
  }

  // Declaration order across resubscribe: a replacement is
  // declared while the first call's run stands held, then
  // the older spelling is resubscribed before the
  // replacement emits. The resubscribe re-sends the older
  // spelling, but it is not the group's latest declaration,
  // so it must not move the replacement call onto the
  // resubscribed run: judged first in the window where only
  // the resubscribed run is released - the replacement call
  // must not settle there - and then on the replacement's
  // own release, where both calls settle on the one run.
  {
    const lib = freshLib();
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow7-started-1';
    const release1 = tmp + '/d2-slow7-release-1';
    const started2 = tmp + '/d2-slow7-started-2';
    const release2 = tmp + '/d2-slow7-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'o7' }));
    const aStood = await stood(started1);
    try { fs.unlinkSync(started1); } catch (err) {}
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2 x', { identity: 'o7' }));
    const bStood = await stood(started2);
    try { fs.unlinkSync(started2); } catch (err) {}
    lib.resubscribe('ws:cmd:o7:runfix.slow7?wait1 a');
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    const bSettledEarly = await rcAwait(b.rec, b.done, 6000);
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    obs({
      check: 'runcmd_declaration_order_resubscribe',
      aStood, bStood, bSettledEarly, aSettled, bSettled,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      aSegments: rcSegments(a.rec.resolved),
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
  }

  // The server leave owed when a locally retired identity's
  // replacement is refused: the first call aborts against a
  // declared replacement and, standing last on its identity,
  // its entry is retired locally at once. The replacement
  // is then refused - its fixture is removed before it is
  // requested, and the abort lands in the same tick, before
  // the refusal can arrive - so the server never moved the
  // connection and still holds the first subscription. The
  // deferred retirement's leave is owed at the wire whatever
  // the local entry's state: judged by the unsubscribe verb
  // for the vacated identity in the captured sent frames.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const slow8Fixture = process.argv[12] || '';
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow8-started';
    const releaseFile = tmp + '/d2-slow8-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const stood = async () => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(startedFile)) return true;
        await sleep(120);
      }
      return fs.existsSync(startedFile);
    };
    const controller = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow8 wait', { identity: 'l7', signal: controller.signal }));
    const aStood = await stood();
    let removed = false;
    if (slow8Fixture) {
      try { fs.unlinkSync(slow8Fixture); } catch (err) {}
      removed = !fs.existsSync(slow8Fixture);
    }
    const b = rcSettle(lib.runCommand('runfix.slow8 wait x', { identity: 'l7' }));
    controller.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    await sleep(1000);
    const leaveSent = spySent.some(
      (f) => f === 'unsubscribe ws:cmd:l7:runfix.slow8?wait');
    obs({
      check: 'runcmd_deferred_leave_on_refusal',
      aStood, removed, aSettled, bSettled, leaveSent,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
    });
    lib.close();
  }

  // An explicit close settles a pending call locally, and
  // owes the server nothing on the wire: close() settles the
  // pending calls before it marks the close and detaches
  // the socket, so a call standing last on its identity has
  // its cleanup unsubscribe sent mid-close, while the socket
  // is still open. Judged at the wire with the sent-frame
  // capture, cleared once the gated run stands so only what
  // close() itself sends is judged: no unsubscribe frame for
  // the call's identity, and the call settled as connection.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow6-started';
    const releaseFile = tmp + '/d2-slow6-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const stood = async () => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(startedFile)) return true;
        await sleep(120);
      }
      return fs.existsSync(startedFile);
    };
    const a = rcSettle(lib.runCommand('runfix.slow6 wait', { identity: 'c7' }));
    const aStood = await stood();
    spySent = [];
    lib.close();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const unsubscribeSent = spySent.some(
      (f) => f === 'unsubscribe ws:cmd:c7:runfix.slow6?wait');
    obs({
      check: 'runcmd_close_sends_no_unsubscribe',
      aStood, aSettled, unsubscribeSent,
      aRejected: a.rec.rejected,
    });
  }

  // A group whose only declaration is refused ends with no
  // latest standing: the declaration is registered before
  // its outcome is known, and a refusal withdraws the watch
  // a joining call placed on it - but the group's latest
  // pointer is the declaration itself, and nothing clears
  // it, so a later call in the group joins by the refused
  // identity and watches it. Staged with the fixture
  // removed for the first call and restored for the rest:
  // the second call is made, the refused identity is
  // subscribed again and its run released first, and the
  // second call must not settle on that run - it completes
  // on its own run when its own gate opens, its output
  // named by its own arguments.
  {
    const lib = freshLib();
    const slow9Fixture = process.argv[13] || '';
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow9-started-1';
    const release1 = tmp + '/d2-slow9-release-1';
    const started2 = tmp + '/d2-slow9-started-2';
    const release2 = tmp + '/d2-slow9-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    let removed = false;
    let restored = false;
    if (slow9Fixture) {
      try { fs.copyFileSync(slow9Fixture, slow9Fixture + '.bak'); } catch (err) {}
      try { fs.unlinkSync(slow9Fixture); } catch (err) {}
      removed = !fs.existsSync(slow9Fixture);
    }
    const a = rcSettle(lib.runCommand('runfix.slow9 wait1 a', { identity: 'd7' }));
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    if (slow9Fixture && removed) {
      try {
        fs.copyFileSync(slow9Fixture + '.bak', slow9Fixture);
        fs.chmodSync(slow9Fixture, 0o755);
        restored = fs.existsSync(slow9Fixture);
      } catch (err) {}
    }
    const b = rcSettle(lib.runCommand('runfix.slow9 wait2 x', { identity: 'd7' }));
    const bStood = await stood(started2);
    try { fs.unlinkSync(started2); } catch (err) {}
    const a2 = rcSettle(lib.runCommand('runfix.slow9 wait1 a', { identity: 'd7' }));
    const a2Stood = await stood(started1);
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    const bSettledEarly = await rcAwait(b.rec, b.done, 6000);
    const a2Settled = await rcAwait(a2.rec, a2.done, 12000);
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    obs({
      check: 'runcmd_refused_sole_declaration',
      removed, restored, aSettled, bStood, a2Stood,
      bSettledEarly, a2Settled, bSettled,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      a2Segments: rcSegments(a2.rec.resolved),
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
  }

  // A subscription setup that throws - the socket
  // constructor on a malformed endpoint - must route the
  // call through the typed rejection and cleanup path: the
  // call rejects as connection, and the connection flag is
  // reset, so a later call on the same library can open a
  // socket and complete. Staged with a transport whose
  // first construction throws and which behaves ordinarily
  // afterwards.
  {
    // Part one: the call is the first thing to touch the
    // library, so its own subscribe constructs the socket
    // and meets the throw.
    throwOnceArmed = true;
    const lib = loadLibrary(ThrowOnceWS, HTTP_PAGE);
    const a = rcSettle(lib.runCommand('runfix.lines', {}));
    const aSettled = await rcAwait(a.rec, a.done, 8000);
    // Part two: a page whose connect met the throw - the
    // driver catches it here, as the page would - must not
    // be left with the connection flag stuck: a later call
    // opens a socket and completes.
    throwOnceArmed = true;
    const lib2 = loadLibrary(ThrowOnceWS, HTTP_PAGE);
    try { lib2.connect({ url }); } catch (err) {}
    const b = rcSettle(lib2.runCommand('runfix.lines', {}));
    const bSettled = await rcAwait(b.rec, b.done, 15000);
    obs({
      check: 'runcmd_setup_throw',
      aSettled, bSettled,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      bSegments: rcSegments(b.rec.resolved),
    });
    lib.close();
    lib2.close();
  }

  // A completed declaration is not a standing declaration:
  // when its call completes, the group's order and latest
  // pointer must stop naming it, so a later refusal in the
  // group has no completed identity to roll back to, and a
  // later call does not watch the completed run's identity
  // when it is revived. Staged on the two-channel fixture:
  // the first call completes, the second is refused with
  // the fixture removed, the third is made and gated, the
  // completed identity is subscribed again and released
  // first - the third call must not settle on the revived
  // run, and completes on its own run.
  {
    const lib = freshLib();
    const slow9Fixture = process.argv[13] || '';
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow9-started-1';
    const release1 = tmp + '/d2-slow9-release-1';
    const started2 = tmp + '/d2-slow9-started-2';
    const release2 = tmp + '/d2-slow9-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    const a = rcSettle(lib.runCommand('runfix.slow9 wait1 a', { identity: 'a41' }));
    const aStood = await stood(started1);
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    const aSettled = await rcAwait(a.rec, a.done, 15000);
    let removed = false;
    let restored = false;
    if (slow9Fixture) {
      try { fs.copyFileSync(slow9Fixture, slow9Fixture + '.bak'); } catch (err) {}
      try { fs.unlinkSync(slow9Fixture); } catch (err) {}
      removed = !fs.existsSync(slow9Fixture);
    }
    const b = rcSettle(lib.runCommand('runfix.slow9 wait2 b', { identity: 'a41' }));
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    if (slow9Fixture && removed) {
      try {
        fs.copyFileSync(slow9Fixture + '.bak', slow9Fixture);
        fs.chmodSync(slow9Fixture, 0o755);
        restored = fs.existsSync(slow9Fixture);
      } catch (err) {}
    }
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const c = rcSettle(lib.runCommand('runfix.slow9 wait2 c', { identity: 'a41' }));
    const cStood = await stood(started2);
    try { fs.unlinkSync(started2); } catch (err) {}
    const d = rcSettle(lib.runCommand('runfix.slow9 wait1 a', { identity: 'a41' }));
    const dStood = await stood(started1);
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    const cSettledEarly = await rcAwait(c.rec, c.done, 6000);
    const dSettled = await rcAwait(d.rec, d.done, 12000);
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    obs({
      check: 'runcmd_completed_declaration_released',
      aStood, aSettled, removed, restored, bSettled, cStood, dStood,
      cSettledEarly, dSettled, cSettled,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      cRejected: c.rec.rejected,
      aSegments: rcSegments(a.rec.resolved),
      cSegments: rcSegments(c.rec.resolved),
      dSegments: rcSegments(d.rec.resolved),
    });
    lib.close();
  }

  // A watch superseded by a later declaration before its
  // frame arrived must not be spent on that account alone:
  // a page handler on the watched identity declares the
  // next replacement during the watched run's first frame,
  // and that declaration is then refused - the rollback
  // restores the pointer, and the call must still be
  // carried by the watched run to its end. Staged on the
  // two-channel fixture: the page handler declares the
  // third spelling from inside the second run's first
  // frame, with the fixture removed so the declaration is
  // refused; the watched run is then released to its end.
  {
    const lib = freshLib();
    const slow7Fixture = process.argv[14] || '';
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow7-started-1';
    const release1 = tmp + '/d2-slow7-release-1';
    const started2 = tmp + '/d2-slow7-started-2';
    const release2 = tmp + '/d2-slow7-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'a50' }));
    const aStood = await stood(started1);
    let cRefused = false;
    let bFrames = 0;
    lib.subscribe('ws:cmd:a50:runfix.slow7?wait2 b', () => {
      bFrames += 1;
      if (bFrames === 1) {
        if (slow7Fixture) {
          try { fs.copyFileSync(slow7Fixture, slow7Fixture + '.bak'); } catch (err) {}
          try { fs.unlinkSync(slow7Fixture); } catch (err) {}
        }
        lib.subscribe('ws:cmd:a50:runfix.slow7?wait1 c', (f) => {
          if (/^(Subscription|Send) refused:/.test(f.raw)) cRefused = true;
        });
      }
    });
    const bStood = await stood(started2);
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    const refusedSeen = await rcWaitFor(() => cRefused, 3000);
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    await rcAwait(a.rec, a.done, 12000);
    obs({
      check: 'runcmd_watch_survives_refused_declaration',
      aStood, bStood, aSettled, refusedSeen,
      aRejected: a.rec.rejected,
      aSegments: rcSegments(a.rec.resolved),
    });
    lib.close();
  }

  // The same declaration refused before the watched run
  // emits anything: the rollback precedes the frames, and
  // the call is carried by the watched run as usual. The
  // guard half of the pair above.
  {
    const lib = freshLib();
    const slow7Fixture = process.argv[14] || '';
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow7-started-1';
    const release1 = tmp + '/d2-slow7-release-1';
    const started2 = tmp + '/d2-slow7-started-2';
    const release2 = tmp + '/d2-slow7-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    if (slow7Fixture && !fs.existsSync(slow7Fixture)
      && fs.existsSync(slow7Fixture + '.bak')) {
      try {
        fs.copyFileSync(slow7Fixture + '.bak', slow7Fixture);
        fs.chmodSync(slow7Fixture, 0o755);
      } catch (err) {}
    }
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'a51' }));
    const aStood = await stood(started1);
    lib.subscribe('ws:cmd:a51:runfix.slow7?wait2 b', () => {});
    const bStood = await stood(started2);
    let cRefused = false;
    if (slow7Fixture) {
      try { fs.copyFileSync(slow7Fixture, slow7Fixture + '.bak'); } catch (err) {}
      try { fs.unlinkSync(slow7Fixture); } catch (err) {}
    }
    lib.subscribe('ws:cmd:a51:runfix.slow7?wait1 c', (f) => {
      if (/^(Subscription|Send) refused:/.test(f.raw)) cRefused = true;
    });
    const refusedSeen = await rcWaitFor(() => cRefused, 8000);
    if (slow7Fixture) {
      try {
        fs.copyFileSync(slow7Fixture + '.bak', slow7Fixture);
        fs.chmodSync(slow7Fixture, 0o755);
      } catch (err) {}
    }
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    const aSettled = await rcAwait(a.rec, a.done, 12000);
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    await rcAwait(a.rec, a.done, 12000);
    obs({
      check: 'runcmd_watch_refusal_before_frame',
      aStood, bStood, refusedSeen, aSettled,
      aRejected: a.rec.rejected,
      aSegments: rcSegments(a.rec.resolved),
    });
    lib.close();
  }

  // Cancellation order, replacement first: the replacement
  // is cancelled while the original call still watches it,
  // then the original cancels - the group's owed leave
  // belongs to the group, not to the last call's own
  // identity, and the held replacement must be detached,
  // so a later call on the replacement identity subscribes
  // afresh and completes. Judged at the wire and by the
  // later call.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow7-started-1';
    const release1 = tmp + '/d2-slow7-release-1';
    const started2 = tmp + '/d2-slow7-started-2';
    const release2 = tmp + '/d2-slow7-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    const slow7Path = process.argv[14] || '';
    if (slow7Path && !fs.existsSync(slow7Path)
      && fs.existsSync(slow7Path + '.bak')) {
      try {
        fs.copyFileSync(slow7Path + '.bak', slow7Path);
        fs.chmodSync(slow7Path, 0o755);
      } catch (err) {}
    }
    const ctlA = new AbortController();
    const ctlB = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1', { identity: 'a55', signal: ctlA.signal }));
    const aStood = await stood(started1);
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2', { identity: 'a55', signal: ctlB.signal }));
    const bStood = await stood(started2);
    ctlB.abort();
    const bSettled = await rcAwait(b.rec, b.done, 6000);
    const leavesAfterFirst = spySent.filter(
      (f) => f.indexOf('unsubscribe ') === 0).length;
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const leavesAfterLast = spySent.filter(
      (f) => f.indexOf('unsubscribe ') === 0).length;
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    await sleep(6000);
    spySent = [];
    const c = rcSettle(lib.runCommand('runfix.slow7 wait2', { identity: 'a55' }));
    await sleep(800);
    const cVerbSent = spySent.some(
      (f) => f === 'ws:cmd:a55:runfix.slow7?wait2');
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    obs({
      check: 'runcmd_cancel_replacement_first',
      aStood, bStood, aSettled, bSettled, cVerbSent, cSettled,
      leavesAfterFirst, leavesAfterLast,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      cRejected: c.rec.rejected,
      cSegments: rcSegments(c.rec.resolved),
    });
    lib.close();
  }

  // Cancellation order, original first: the original
  // cancels while the replacement is still pending, then
  // the replacement cancels - the group detaches, and a
  // later call subscribes afresh and completes. The guard
  // half of the pair above.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const started1 = tmp + '/d2-slow7-started-1';
    const release1 = tmp + '/d2-slow7-release-1';
    const started2 = tmp + '/d2-slow7-started-2';
    const release2 = tmp + '/d2-slow7-release-2';
    for (const f of [started1, release1, started2, release2]) {
      try { fs.unlinkSync(f); } catch (err) {}
    }
    const stood = async (file) => {
      const deadline = Date.now() + 10000;
      while (Date.now() < deadline) {
        if (fs.existsSync(file)) return true;
        await sleep(120);
      }
      return fs.existsSync(file);
    };
    const slow7Path = process.argv[14] || '';
    if (slow7Path && !fs.existsSync(slow7Path)
      && fs.existsSync(slow7Path + '.bak')) {
      try {
        fs.copyFileSync(slow7Path + '.bak', slow7Path);
        fs.chmodSync(slow7Path, 0o755);
      } catch (err) {}
    }
    const ctlA = new AbortController();
    const ctlB = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1', { identity: 'a56', signal: ctlA.signal }));
    const aStood = await stood(started1);
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2', { identity: 'a56', signal: ctlB.signal }));
    const bStood = await stood(started2);
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const leavesAfterFirst = spySent.filter(
      (f) => f.indexOf('unsubscribe ') === 0).length;
    ctlB.abort();
    const bSettled = await rcAwait(b.rec, b.done, 6000);
    const leavesAfterLast = spySent.filter(
      (f) => f.indexOf('unsubscribe ') === 0).length;
    try { fs.writeFileSync(release1, ''); } catch (err) {}
    try { fs.writeFileSync(release2, ''); } catch (err) {}
    await sleep(6000);
    spySent = [];
    const c = rcSettle(lib.runCommand('runfix.slow7 wait2', { identity: 'a56' }));
    await sleep(800);
    const cVerbSent = spySent.some(
      (f) => f === 'ws:cmd:a56:runfix.slow7?wait2');
    const cSettled = await rcAwait(c.rec, c.done, 12000);
    obs({
      check: 'runcmd_cancel_original_first',
      aStood, bStood, aSettled, bSettled, cVerbSent, cSettled,
      leavesAfterFirst, leavesAfterLast,
      aRejected: a.rec.rejected,
      bRejected: b.rec.rejected,
      cRejected: c.rec.rejected,
      cSegments: rcSegments(c.rec.resolved),
    });
    lib.close();
  }

  // CodeRabbit 4907891934, the canonicalized case: when
  // the identity equals the command name, both records
  // take the short form, no watch or deferred path exists
  // between them, and the first call's cleanup is the only
  // retirement its entry can get. Aborting the first call
  // while the second is pending must still retire the
  // first entry once the second call ends: a later call on
  // the first identity subscribes afresh and completes.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const startedFile = tmp + '/d2-slow6-started';
    const releaseFile = tmp + '/d2-slow6-release';
    try { fs.unlinkSync(startedFile); } catch (err) {}
    try { fs.unlinkSync(releaseFile); } catch (err) {}
    const ctlA = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow6 wait',
      { identity: 'runfix.slow6', signal: ctlA.signal }));
    const deadline = Date.now() + 10000;
    while (!fs.existsSync(startedFile) && Date.now() < deadline) {
      await sleep(120);
    }
    const b = rcSettle(lib.runCommand('runfix.slow6 wait more',
      { identity: 'runfix.slow6' }));
    await sleep(900);
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    try { fs.writeFileSync(releaseFile, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 15000);
    await sleep(700);
    spySent = [];
    const c = rcSettle(lib.runCommand('runfix.slow6 wait',
      { identity: 'runfix.slow6' }));
    await sleep(800);
    const cVerbSent = spySent.some(
      (f) => f === 'ws:cmd@runfix.slow6?wait');
    const cSettled = await rcAwait(c.rec, c.done, 8000);
    obs({
      check: 'runcmd_short_form_abort_leaves_entry',
      aSettled, bSettled, cSettled, cVerbSent,
      aRejected: a.rec.rejected,
      bSegments: rcSegments(b.rec.resolved),
      cSegments: rcSegments(c.rec.resolved),
    });
    lib.close();
  }

  // CodeRabbit 4909464924: a completed identity's revival
  // that displaces a standing call is a replacement, not a
  // re-stand: B completes, A stands under the same name, B
  // is requested again - the displaced A follows the
  // revived B and settles on its output, without A's own
  // channel ever being released.
  {
    const lib = freshLib();
    const fix9 = process.argv[13] || '';
    if (fix9 && !fs.existsSync(fix9) && fs.existsSync(fix9 + '.bak')) {
      try { fs.copyFileSync(fix9 + '.bak', fix9); fs.chmodSync(fix9, 0o755); } catch (err) {}
    }
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow9-started-1', r1 = tmp + '/d2-slow9-release-1';
    const s2 = tmp + '/d2-slow9-started-2', r2 = tmp + '/d2-slow9-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const b = rcSettle(lib.runCommand('runfix.slow9 wait1 b', { identity: 'p1' }));
    await stood(s1);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 15000);
    for (const f of [s1, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const a = rcSettle(lib.runCommand('runfix.slow9 wait2 a', { identity: 'p1' }));
    const aStood = await stood(s2);
    const b2 = rcSettle(lib.runCommand('runfix.slow9 wait1 b', { identity: 'p1' }));
    await stood(s1);
    await sleep(400);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const b2Settled = await rcAwait(b2.rec, b2.done, 15000);
    await sleep(600);
    const aSettledEarly = a.rec.settles > 0;
    const aSegmentsEarly = rcSegments(a.rec.resolved);
    try { fs.writeFileSync(r2, ''); } catch (err) {}
    await rcAwait(a.rec, a.done, 12000);
    obs({ check: 'runcmd_revival_completed_follows',
      bSettled, aStood, b2Settled, aSettledEarly, aSegmentsEarly });
    lib.close();
  }

  // CodeRabbit 4909464938: two declarations under one name
  // are both refused, the first while the second is latest:
  // the first still comes off the order, so the second's
  // rollback restores the standing call, and a resubscribe
  // of it sends its verb.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const fix7 = process.argv[14] || '';
    if (fix7 && !fs.existsSync(fix7) && fs.existsSync(fix7 + '.bak')) {
      try { fs.copyFileSync(fix7 + '.bak', fix7); fs.chmodSync(fix7, 0o755); } catch (err) {}
    }
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    for (const f of [s1, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'p3' }));
    const aStood = await stood(s1);
    if (fix7 && fs.existsSync(fix7)) {
      try { if (!fs.existsSync(fix7 + '.bak')) fs.copyFileSync(fix7, fix7 + '.bak'); } catch (err) {}
      try { fs.unlinkSync(fix7); } catch (err) {}
    }
    let bRefused = false, cRefused = false;
    lib.subscribe('ws:cmd:p3:runfix.slow7?wait2 b', (f) => {
      if (/^(Subscription|Send) refused:/.test(f.raw)) bRefused = true;
    });
    lib.subscribe('ws:cmd:p3:runfix.slow7?wait1 c', (f) => {
      if (/^(Subscription|Send) refused:/.test(f.raw)) cRefused = true;
    });
    const deadline = Date.now() + 10000;
    while ((!bRefused || !cRefused) && Date.now() < deadline) await sleep(120);
    if (fix7 && fs.existsSync(fix7 + '.bak')) {
      try { fs.copyFileSync(fix7 + '.bak', fix7); fs.chmodSync(fix7, 0o755); } catch (err) {}
    }
    spySent = [];
    lib.resubscribe('ws:cmd:p3:runfix.slow7?wait1 a');
    await sleep(800);
    const verbSent = spySent.some(
      (f) => f === 'ws:cmd:p3:runfix.slow7?wait1 a');
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    obs({ check: 'runcmd_refused_nonlatest_rollback',
      aStood, bRefused, cRefused, verbSent });
    lib.close();
  }

  // CodeRabbit 4909464945 with 4909464976: a construction
  // throw settles the call before it is registered; a
  // retry of the same command on the SAME library stands,
  // and its cancellation sends its unsubscribe - no settled
  // record stands in the pending registry against it.
  {
    spySent = [];
    throwSpyArmed = false;
    const lib = loadLibrary(ThrowSpyWS, HTTP_PAGE);
    lib.connect({ url });
    const sock = await rcWaitFor(() => currentSocket?.readyState === 1 && currentSocket, 6000);
    const command = 'runfix.slow6 wait setup-retry';
    let a = null;
    let setupConsumedThrow = false;
    let stageArmed = !!sock;
    lib.onstate((state) => {
      if (!stageArmed || state !== 'close') return;
      stageArmed = false;
      throwSpyArmed = true;
      a = rcSettle(lib.runCommand(command,
        { identity: 'runfix.slow6' }));
      setupConsumedThrow = !throwSpyArmed;
      throwSpyArmed = false;
    });
    if (sock) sock.close();
    await rcWaitFor(() => a, 6000);
    const aSettled = !!a && await rcAwait(a.rec, a.done, 8000);
    if (!setupConsumedThrow || !aSettled || a.rec.rejected?.kind !== 'connection') {
      obs({ check: 'runcmd_setup_throw_retry_cancels',
        setupConsumedThrow, aSettled, aRejected: a?.rec.rejected });
      lib.close();
    } else {
      const tmp = process.env.TMPDIR || '/tmp';
      const startedFile = tmp + '/d2-slow6-started';
      const releaseFile = tmp + '/d2-slow6-release';
      try { fs.unlinkSync(startedFile); } catch (err) {}
      try { fs.unlinkSync(releaseFile); } catch (err) {}
      const ctlB = new AbortController();
      const b = rcSettle(lib.runCommand(command,
        { identity: 'runfix.slow6', signal: ctlB.signal }));
      const deadline = Date.now() + 10000;
      while (!fs.existsSync(startedFile) && Date.now() < deadline) await sleep(120);
      const bStood = fs.existsSync(startedFile);
      spySent = [];
      ctlB.abort();
      const bSettled = await rcAwait(b.rec, b.done, 6000);
      await sleep(500);
      const leaveSent = spySent.some(
        (f) => f === 'unsubscribe ws:cmd@runfix.slow6?wait setup-retry');
      try { fs.writeFileSync(releaseFile, ''); } catch (err) {}
      obs({ check: 'runcmd_setup_throw_retry_cancels',
        setupConsumedThrow, aSettled, aRejected: a.rec.rejected, bStood, bSettled, leaveSent });
      lib.close();
    }
  }

  // CodeRabbit 4909464952: the watched run's frames are
  // queued undelivered while a page timer declares C; C is
  // refused; the queued frames then deliver in order - the
  // call still receives the watched run's output and
  // settles on its closing line.
  {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    const fix7 = process.argv[14] || '';
    if (fix7 && !fs.existsSync(fix7) && fs.existsSync(fix7 + '.bak')) {
      try { fs.copyFileSync(fix7 + '.bak', fix7); fs.chmodSync(fix7, 0o755); } catch (err) {}
    }
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1 a', { identity: 'p5' }));
    const aStood = await stood(s1);
    const B = 'ws:cmd:p5:runfix.slow7?wait2 b';
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    try { fs.writeFileSync(r2, ''); } catch (err) {}
    const C = 'ws:cmd:p5:runfix.slow7?wait1 c';
    const closing = "Command 'runfix.slow7' finished - stream ended";
    const refusal = "Subscription refused: unknown command 'runfix.slow7'";
    const queuedIndex = (identity, payload) => sock.heldInbound.findIndex((ev) => {
      try {
        const frame = JSON.parse(ev.data);
        return frame.identity === identity && frame.payload === payload;
      } catch (err) { return false; }
    });
    const bClosingQueued = !!(await rcWaitFor(() => queuedIndex(B, closing) >= 0, 12000));
    let refusedSeen = false;
    let refusalQueued = false;
    let closingFirst = false;
    if (bClosingQueued && fix7 && fs.existsSync(fix7)) {
      const backup = fix7 + '.timerbak';
      fs.renameSync(fix7, backup);
      try {
        lib.subscribe(C, (f) => { if (f.raw === refusal) refusedSeen = true; });
        refusalQueued = !!(await rcWaitFor(() => queuedIndex(C, refusal) >= 0, 10000));
        const bIndex = queuedIndex(B, closing);
        closingFirst = refusalQueued && bIndex >= 0 && bIndex < queuedIndex(C, refusal);
      } finally {
        fs.renameSync(backup, fix7);
      }
    }
    if (closingFirst) sock.releaseInbound();
    const aSettled = closingFirst && await rcAwait(a.rec, a.done, 10000);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    obs({ check: 'runcmd_watch_timer_declaration',
      aStood, bStood, bClosingQueued, refusalQueued, closingFirst,
      refusedSeen, aSettled, aSegments: rcSegments(a.rec.resolved) });
    lib.close();
  }

  // CodeRabbit 4909464964: a cancelled short-form call
  // whose arguments differ from a pending short-form
  // call's is its own server run: its leave goes out at
  // its own cancellation, naming its exact identity.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const ctlA = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1',
      { identity: 'runfix.slow7', signal: ctlA.signal }));
    const aStood = await stood(s1);
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2',
      { identity: 'runfix.slow7' }));
    const bStood = await stood(s2);
    spySent = [];
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    await sleep(500);
    const leaveSent = spySent.some(
      (f) => f === 'unsubscribe ws:cmd@runfix.slow7?wait1');
    try { fs.writeFileSync(r2, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 15000);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    obs({ check: 'runcmd_short_form_other_args_leave',
      aStood, bStood, aSettled, bSettled, leaveSent });
    lib.close();
  }
  // CodeRabbit 4912098200: a refused different replacement
  // must not taint the group - a later successful
  // replacement still moves the standing call, which
  // follows it and settles on its output.
  {
    const lib = freshLib();
    const fix9 = process.argv[13] || '';
    const restore9 = () => { if (fix9 && !fs.existsSync(fix9) && fs.existsSync(fix9 + '.bak')) {
      try { fs.copyFileSync(fix9 + '.bak', fix9); fs.chmodSync(fix9, 0o755); } catch (err) {} } };
    restore9();
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow9-started-1', r1 = tmp + '/d2-slow9-release-1';
    const s2 = tmp + '/d2-slow9-started-2', r2 = tmp + '/d2-slow9-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const a = rcSettle(lib.runCommand('runfix.slow9 wait2 a', { identity: 'q1' }));
    const aStood = await stood(s2);
    if (fix9 && fs.existsSync(fix9)) {
      try { if (!fs.existsSync(fix9 + '.bak')) fs.copyFileSync(fix9, fix9 + '.bak'); } catch (err) {}
      try { fs.unlinkSync(fix9); } catch (err) {}
    }
    const b = rcSettle(lib.runCommand('runfix.slow9 wait1 b', { identity: 'q1' }));
    const bSettled = await rcAwait(b.rec, b.done, 8000);
    restore9();
    const c = rcSettle(lib.runCommand('runfix.slow9 wait1 c', { identity: 'q1' }));
    const cStood = await stood(s1);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const cSettled = await rcAwait(c.rec, c.done, 15000);
    await sleep(600);
    const aSettledEarly = a.rec.settles > 0;
    const aSegmentsEarly = rcSegments(a.rec.resolved);
    try { fs.writeFileSync(r2, ''); } catch (err) {}
    await rcAwait(a.rec, a.done, 12000);
    obs({ check: 'runcmd_refused_then_successful_replacement',
      aStood, bSettled, bRejected: b.rec.rejected, cStood, cSettled,
      aSettledEarly, aSegmentsEarly });
    lib.close();
  }

  // CodeRabbit 4912098208: confirmation belongs to the
  // declaration, not the spelling - a completed spelling's
  // stale confirmation must not discard a different run's
  // closing line for a watching call.
  {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    const fix9 = process.argv[13] || '';
    const restore9 = () => { if (fix9 && !fs.existsSync(fix9) && fs.existsSync(fix9 + '.bak')) {
      try { fs.copyFileSync(fix9 + '.bak', fix9); fs.chmodSync(fix9, 0o755); } catch (err) {} } };
    restore9();
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow9-started-1', r1 = tmp + '/d2-slow9-release-1';
    const s2 = tmp + '/d2-slow9-started-2', r2 = tmp + '/d2-slow9-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const c1 = rcSettle(lib.runCommand('runfix.slow9 wait1 c', { identity: 'q2' }));
    await stood(s1);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const c1Settled = await rcAwait(c1.rec, c1.done, 15000);
    for (const f of [s1, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const a = rcSettle(lib.runCommand('runfix.slow9 wait2 a', { identity: 'q2' }));
    const aStood = await stood(s2);
    const b = rcSettle(lib.runCommand('runfix.slow9 wait1 b', { identity: 'q2' }));
    const bStood = await stood(s1);
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const bClosingQueued = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => String(ev.data).indexOf(
        "Command 'runfix.slow9' finished - stream ended") >= 0),
      45000);
    if (fix9 && fs.existsSync(fix9)) {
      try { if (!fs.existsSync(fix9 + '.bak')) fs.copyFileSync(fix9, fix9 + '.bak'); } catch (err) {}
      try { fs.unlinkSync(fix9); } catch (err) {}
    }
    const c2 = rcSettle(lib.runCommand('runfix.slow9 wait1 c', { identity: 'q2' }));
    const refusalQueued = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => String(ev.data).indexOf('refused') >= 0), 20000);
    restore9();
    sock.releaseInbound();
    const bSettled = await rcAwait(b.rec, b.done, 10000);
    const c2Settled = await rcAwait(c2.rec, c2.done, 6000);
    const aSettled = await rcAwait(a.rec, a.done, 8000);
    try { fs.writeFileSync(r2, ''); } catch (err) {}
    obs({ check: 'runcmd_stale_confirmation_watch',
      c1Settled, aStood, bStood, bClosingQueued, refusalQueued,
      bSettled, c2Settled, c2Rejected: c2.rec.rejected, aSettled,
      aSegments: rcSegments(a.rec.resolved) });
    lib.close();
  }

  // CodeRabbit 4912098213: a short-form call the page has
  // already unsubscribed sends no second leave when it is
  // cancelled, and its immediate retry is not refused.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const ctlA = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1',
      { identity: 'runfix.slow7', signal: ctlA.signal }));
    const aStood = await stood(s1);
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2',
      { identity: 'runfix.slow7' }));
    const bStood = await stood(s2);
    lib.unsubscribe('ws:cmd@runfix.slow7?wait1');
    await sleep(400);
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const leavesForA = spySent.filter(
      (f) => f === 'unsubscribe ws:cmd@runfix.slow7?wait1').length;
    const retry = rcSettle(lib.runCommand('runfix.slow7 wait1',
      { identity: 'runfix.slow7' }));
    const retryStood = await stood(s1);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const retrySettled = await rcAwait(retry.rec, retry.done, 12000);
    try { fs.writeFileSync(r2, ''); } catch (err) {}
    const bSettled = await rcAwait(b.rec, b.done, 12000);
    obs({ check: 'runcmd_unsubscribed_short_form_retry',
      aStood, bStood, aSettled, leavesForA, retryStood, retrySettled,
      retryRejected: retry.rec.rejected,
      retrySegments: rcSegments(retry.rec.resolved), bSettled });
    lib.close();
  }
  // CodeRabbit 4914197268: a replacement withdrawn before
  // the socket opens must not block resubscribe of the
  // standing entry in its group.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz:runfix.slow7?wait2 b';
    const framesA = [];
    lib.subscribe(A, (f) => { framesA.push(f.raw); });
    lib.subscribe(B, () => {});
    lib.unsubscribe(B);
    const aStood = await stood(s1);
    const bStood = fs.existsSync(s2);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const aEmitted = await rcWaitFor(
      () => framesA.some((x) => x.indexOf('slow end') >= 0), 15000);
    const mark = spySent.length;
    lib.resubscribe(A);
    await sleep(1200);
    const after = spySent.slice(mark);
    const resubVerbs = after.filter((f) =>
      f === 'unsubscribe ' + A || f === A);
    obs({ check: 'runcmd_withdrawn_replacement_resubscribe',
      aStood, bStood, aEmitted: !!aEmitted, resubVerbs });
    lib.close();
  }

  // CodeRabbit 4914197284: a named call the page has
  // already unsubscribed, alone in its group, sends no
  // second leave when it is cancelled, and its immediate
  // retry is not refused.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const ctlA = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1',
      { identity: 'q3', signal: ctlA.signal }));
    const aStood = await stood(s1);
    lib.unsubscribe('ws:cmd:q3:runfix.slow7?wait1');
    await sleep(400);
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const leavesForA = spySent.filter(
      (f) => f === 'unsubscribe ws:cmd:q3:runfix.slow7?wait1').length;
    const retry = rcSettle(lib.runCommand('runfix.slow7 wait1',
      { identity: 'q3' }));
    const retryStood = await stood(s1);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const retrySettled = await rcAwait(retry.rec, retry.done, 12000);
    obs({ check: 'runcmd_unsubscribed_named_retry',
      aStood, aSettled, leavesForA, retryStood, retrySettled,
      retryRejected: retry.rec.rejected,
      retrySegments: rcSegments(retry.rec.resolved) });
    lib.close();
  }
  // Withdrawing an ACCEPTED replacement: B replaced A
  // on the server, so unsubscribing B cannot restore A.
  // Resubscribing A must restart it cleanly - the leave
  // it sends for the displaced entry must not disable
  // the restarted stream.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz2:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz2:runfix.slow7?wait2 b';
    const framesA = [];
    lib.subscribe(A, (f) => { framesA.push(f.raw); });
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(500);
    try { fs.unlinkSync(s1); } catch (err) {}
    const mark = spySent.length;
    const framesBefore = framesA.length;
    lib.resubscribe(A);
    await sleep(800);
    const resubVerbs = spySent.slice(mark);
    const aRestood = await stood(s1);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    // The fixture prints its end line 3 seconds after
    // its start line; wait for it, bounded, rather than
    // sampling on a fixed interval. The closing frame
    // is waited for and judged separately, and kept out
    // of the output segments.
    const closingRe = /^Command '.*' finished - stream ended$/;
    { const deadline = Date.now() + 9000;
      while (Date.now() < deadline) {
        const fresh = framesA.slice(framesBefore);
        if (fresh.some((x) => x.indexOf('slow end') >= 0)
          && fresh.some((x) => closingRe.test(x))) break;
        await sleep(150);
      } }
    const newFrames = framesA.slice(framesBefore);
    const refusalSeen = newFrames.some(
      (x) => /^(Subscription|Send) refused:/.test(x));
    const closingSeen = newFrames.some((x) => closingRe.test(x));
    obs({ check: 'runcmd_accepted_replacement_withdrawn',
      bStood, resubVerbs, aRestood, refusalSeen, closingSeen,
      aSegments: rcSegments(newFrames.filter(
        (x) => !closingRe.test(x)).join('\n')) });
    lib.close();
  }

  // Group leave ownership: helper A is unsubscribed at
  // page level while pending; helper B replaces it.
  // Cancelling B defers its leave to A's watch; when A
  // is cancelled last, the leave owed is B's, and A's
  // earlier leave must not discharge it.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:x2:runfix.slow7?wait1';
    const B = 'ws:cmd:x2:runfix.slow7?wait2';
    lib.subscribe(A, () => {});
    const ctlA = new AbortController();
    const a = rcSettle(lib.runCommand('runfix.slow7 wait1',
      { identity: 'x2', signal: ctlA.signal }));
    const aStood = await stood(s1);
    lib.unsubscribe(A);
    await sleep(400);
    const ctlB = new AbortController();
    const b = rcSettle(lib.runCommand('runfix.slow7 wait2',
      { identity: 'x2', signal: ctlB.signal }));
    const bStood = await stood(s2);
    ctlB.abort();
    const bSettled = await rcAwait(b.rec, b.done, 6000);
    const leavesAfterB = spySent.filter(
      (f) => f.indexOf('unsubscribe ') === 0);
    ctlA.abort();
    const aSettled = await rcAwait(a.rec, a.done, 6000);
    const leavesAfterA = spySent.filter(
      (f) => f.indexOf('unsubscribe ') === 0);
    obs({ check: 'runcmd_group_leave_ownership',
      aStood, bStood, bSettled, aSettled,
      bRejected: b.rec.rejected, aRejected: a.rec.rejected,
      leavesAfterB, leavesAfterA });
    lib.close();
  }
  // An unsent replacement declaration must not retire
  // the standing entry: B's entry carries transmitted
  // from its earlier subscription, but the declaration
  // made while the socket was down was never sent, so
  // withdrawing it displaces nothing and A replays on
  // the reconnect.
  {
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz3:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz3:runfix.slow7?wait2 b';
    const framesA = [];
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    lib.subscribe(A, (f) => { framesA.push(f.raw); });
    const aStood = await stood(s1);
    // Windows first run (proof 1210): a fixed six seconds
    // is not a premise. The close and the reconnect are
    // waited for by name, with their times recorded, so a
    // slow close handshake or a blocked server loop reads
    // in the observation instead of as a bare segment miss.
    const states = [];
    const t0 = Date.now();
    lib.onstate((st) => { states.push(st + '@' + (Date.now() - t0)); });
    const readyBeforeClose = currentSocket ? currentSocket.readyState : null;
    if (currentSocket) currentSocket.close();
    lib.subscribe(B, () => {});
    lib.unsubscribe(B);
    // Raw witnesses beside the close wait (issue 549, proof
    // 1215): one at the close itself, and a second only if no
    // close state has landed inside six seconds, so a healthy
    // leg pays for one refusal and a sick leg says whether the
    // loop, the socket, or the built-in client held the close.
    // Unique refusal identities: no producer stands, and the
    // replay judged below is untouched.
    const rawRuns = [rawProbe549(url, t0, 'at-close', 40000)];
    let reconnected = false;
    { const deadline = Date.now() + 25000;
      while (Date.now() < deadline) {
        if (states.some((x) => x.indexOf('reconnected@') === 0)) {
          reconnected = true; break;
        }
        if (rawRuns.length === 1 && Date.now() - t0 >= 6000
            && !states.some((x) => x.indexOf('close@') === 0)) {
          rawRuns.push(rawProbe549(url, t0, 'close-unanswered', 40000));
        }
        await sleep(150);
      }
      reconnected = reconnected
        || states.some((x) => x.indexOf('reconnected@') === 0); }
    await sleep(600);
    // The replay is judged by the output itself: a
    // resubscription inside the server's grace rejoins
    // the standing run, which never rewrites its start
    // marker, so the marker cannot carry this reading.
    const framesBefore = framesA.length;
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const closingRe = /^Command '.*' finished - stream ended$/;
    { const deadline = Date.now() + 20000;
      while (Date.now() < deadline) {
        const fresh = framesA.slice(framesBefore);
        if (fresh.some((x) => x.indexOf('slow end') >= 0)
          && fresh.some((x) => closingRe.test(x))) break;
        await sleep(150);
      } }
    const newFrames = framesA.slice(framesBefore);
    const closingSeen = newFrames.some((x) => closingRe.test(x));
    const rawProbes = await Promise.all(rawRuns);
    obs({ check: 'runcmd_unsent_replacement_withdrawn',
      bStood, aStood, closingSeen, states, reconnected, rawProbes,
      readyBeforeClose, framesBefore, allFrames: framesA,
      aSegments: rcSegments(newFrames.filter(
        (x) => !closingRe.test(x)).join('\n')) });
    lib.close();
  }

  // Issue 549 discriminator (proof 1234): the cell above
  // again, identical staging, over RawCloseWS instead of
  // Node's built-in client. The raw witness beside the
  // built-in cell was answered in 97ms while the library
  // close took 28.8 seconds, which clears the serving loop
  // and leaves that socket's reading or the built-in client.
  // This cell is that socket without the built-in client:
  // fast here names the built-in client, stalled here names
  // the server. It runs after the built-in cell, so the
  // server's accumulated history is no smaller.
  {
    const lib = loadLibrary(RawCloseWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz3r:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz3r:runfix.slow7?wait2 b';
    const framesA = [];
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    lib.subscribe(A, (f) => { framesA.push(f.raw); });
    const aStood = await stood(s1);
    // Windows first run (proof 1210): a fixed six seconds
    // is not a premise. The close and the reconnect are
    // waited for by name, with their times recorded, so a
    // slow close handshake or a blocked server loop reads
    // in the observation instead of as a bare segment miss.
    const states = [];
    const t0 = Date.now();
    lib.onstate((st) => { states.push(st + '@' + (Date.now() - t0)); });
    const readyBeforeClose = currentSocket ? currentSocket.readyState : null;
    if (currentSocket) currentSocket.close();
    lib.subscribe(B, () => {});
    lib.unsubscribe(B);
    const rawRuns = [];
    let reconnected = false;
    { const deadline = Date.now() + 25000;
      while (Date.now() < deadline) {
        if (states.some((x) => x.indexOf('reconnected@') === 0)) {
          reconnected = true; break;
        }
        await sleep(150);
      }
      reconnected = reconnected
        || states.some((x) => x.indexOf('reconnected@') === 0); }
    await sleep(600);
    // The replay is judged by the output itself: a
    // resubscription inside the server's grace rejoins
    // the standing run, which never rewrites its start
    // marker, so the marker cannot carry this reading.
    const framesBefore = framesA.length;
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const closingRe = /^Command '.*' finished - stream ended$/;
    { const deadline = Date.now() + 20000;
      while (Date.now() < deadline) {
        const fresh = framesA.slice(framesBefore);
        if (fresh.some((x) => x.indexOf('slow end') >= 0)
          && fresh.some((x) => closingRe.test(x))) break;
        await sleep(150);
      } }
    const newFrames = framesA.slice(framesBefore);
    const closingSeen = newFrames.some((x) => closingRe.test(x));
    const rawProbes = await Promise.all(rawRuns);
    obs({ check: 'runcmd_unsent_replacement_raw549',
      bStood, aStood, closingSeen, states, reconnected, rawProbes,
      readyBeforeClose, framesBefore, allFrames: framesA,
      aSegments: rcSegments(newFrames.filter(
        (x) => !closingRe.test(x)).join('\n')) });
    lib.close();
  }

  // The stale-leave shield belongs to a leave actually
  // transmitted: a resubscribe made while disconnected
  // sends no leave, so the genuine refusal of the
  // replayed declaration must reach both consumers.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz4:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz4:runfix.slow7?wait2 b';
    const pageFrames = [];
    lib.subscribe(A, (f) => { pageFrames.push(f.raw); });
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    const slow7Path = process.argv[14];
    let moved = false;
    let call = null;
    let stageArmed = false;
    let entryLiveAfterResubscribe = null;
    try {
      fs.renameSync(slow7Path, slow7Path + '.cr16bak');
      moved = true;
      // Stage while the library has cleared the socket and
      // before its close handler schedules reconnect.
      const states = [];
      const t0 = Date.now();
      lib.onstate((state) => {
        states.push(state + '@' + (Date.now() - t0));
        if (!stageArmed || state !== 'close') return;
        stageArmed = false;
        spySent = [];
        lib.resubscribe(A);
        entryLiveAfterResubscribe = lib.__entryLive(A);
        call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
          { identity: 'rz4' }));
      });
      stageArmed = true;
      const readyBeforeClose = currentSocket ? currentSocket.readyState : null;
      if (currentSocket) currentSocket.close();
      // Proof 1210, Windows: the close notification did not
      // stage the call inside six seconds, and nothing in
      // the observation said why. Wait on the premise with
      // a platform allowance and record every state.
      const callStaged = !!(await rcWaitFor(() => call, 25000));
      const settled = callStaged && await rcAwait(call.rec, call.done, 20000);
      const pageRefusals = pageFrames.filter(
        (x) => /^(Subscription|Send) refused:/.test(x)).length;
      const pageRefusalExact = pageFrames.some(
        (x) => x === "Subscription refused: unknown command 'runfix.slow7'");
      const replaySubscribeSent = spySent.some((f) => f === A);
      const replayLeaveSent = spySent.some(
        (f) => f === 'unsubscribe ' + A);
      obs({ check: 'runcmd_disconnected_shield_refusal',
        bStood, callStaged, entryLiveAfterResubscribe, settled,
        rejected: call?.rec.rejected, pageRefusals, pageRefusalExact,
        replaySubscribeSent, replayLeaveSent, states,
        readyBeforeClose, pageFrames, spySent });
    } finally {
      stageArmed = false;
      try {
        if (moved) fs.renameSync(slow7Path + '.cr16bak', slow7Path);
      } finally {
        lib.close();
      }
    }
  }
  // A same-turn retry must keep the shield its
  // resubscribe armed: the stale leave's refusal is
  // still queued when the retry declares, and it
  // answers the leave, not the retry.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz5:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz5:runfix.slow7?wait2 b';
    lib.subscribe(A, () => {});
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    lib.resubscribe(A);
    lib.unsubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz5' }));
    await sleep(1200);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const settled = await rcAwait(call.rec, call.done, 12000);
    obs({ check: 'runcmd_shielded_retry',
      bStood, settled, rejected: call.rec.rejected,
      output: call.rec.resolved
        ? rcSegments(call.rec.resolved) : null });
    lib.close();
  }
  // Two stale leaves in one turn leave two refusals
  // outstanding: both belong to the leaves, and neither
  // may reach the call that joined the accepted stream.
  {
    spySent = [];
    const lib = loadLibrary(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    // The one-turn sequence is staged only once the
    // socket is open: a leave sent while CONNECTING is
    // dropped and never replayed, so staging it early
    // would exercise nothing.
    const socketOpen = await rcWaitFor(
      () => currentSocket && currentSocket.readyState === 1,
      10000);
    const tmp = process.env.TMPDIR || '/tmp';
    const r1 = tmp + '/d2-slow7-release-1';
    try { fs.unlinkSync(r1); } catch (err) {}
    const A = 'ws:cmd:rz6:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz6:runfix.slow7?wait2 b';
    lib.subscribe(A, () => {});
    lib.subscribe(B, () => {});
    lib.unsubscribe(B);
    lib.resubscribe(A);
    lib.subscribe(B, () => {});
    lib.unsubscribe(B);
    lib.resubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz6' }));
    await sleep(2000);
    try { fs.writeFileSync(r1, ''); } catch (err) {}
    const settled = await rcAwait(call.rec, call.done, 12000);
    obs({ check: 'runcmd_two_stale_leaves', socketOpen, settled,
      rejected: call.rec.rejected,
      output: call.rec.resolved
        ? rcSegments(call.rec.resolved) : null });
    lib.close();
  }

  // A leave that resolves to a held run draws no
  // refusal, so no shield may stand from it: the next
  // refusal on the identity is a genuine one and must
  // reach its consumers.
  {
    spySent = [];
    const lib = loadLibraryState(SpyWS, HTTP_PAGE);
    lib.connect({ url });
    const tmp = process.env.TMPDIR || '/tmp';
    const s1 = tmp + '/d2-slow7-started-1', r1 = tmp + '/d2-slow7-release-1';
    const s2 = tmp + '/d2-slow7-started-2', r2 = tmp + '/d2-slow7-release-2';
    const stood = async (f) => { const d = Date.now() + 10000;
      while (Date.now() < d) { if (fs.existsSync(f)) return true; await sleep(120); }
      return fs.existsSync(f); };
    for (const f of [s1, r1, s2, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz7:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz7:runfix.slow7?wait2 b';
    const C = 'ws:cmd:rz7:runfix.slow7?wait2 c';
    const D = 'ws:cmd:rz7:runfix.slow7?wait2 d';
    const pageFrames = [];
    lib.subscribe(A, (f) => { pageFrames.push(f.raw); });
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    // C shares B's channel marker: clear it, so the
    // stood reading that follows is C's own start.
    try { fs.unlinkSync(s2); } catch (err) {}
    lib.subscribe(C, () => {});
    const cStood = await stood(s2);
    // Clear A's marker and wait for the restarted
    // producer's own: its creation is what resolves
    // the executable, so the marker proves the server
    // processed the resubscription before anything is
    // removed, while the gated run holds its output.
    try { fs.unlinkSync(s1); } catch (err) {}
    lib.resubscribe(A);
    const aRestarted = await stood(s1);
    // Drop the held A producer without a frame on the
    // identity: a different-arguments declaration under
    // the same id replaces it and terminates its run.
    try { fs.unlinkSync(s2); } catch (err) {}
    lib.subscribe(D, () => {});
    const dStood = await stood(s2);
    const slow7Path = process.argv[14];
    try { fs.copyFileSync(slow7Path, slow7Path + '.cr21bak'); } catch (err) {}
    try { fs.unlinkSync(slow7Path); } catch (err) {}
    // A is no longer the latest declaration, so this
    // withdrawal sends no leave; the retry below then
    // declares A afresh and runs the executable lookup.
    lib.unsubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz7' }));
    const settled = await rcAwait(call.rec, call.done, 6000);
    const pageRefusals = pageFrames.filter(
      (x) => /^(Subscription|Send) refused:/.test(x)).length;
    try { fs.copyFileSync(slow7Path + '.cr21bak', slow7Path); } catch (err) {}
    {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp2 = process.env.TMPDIR || '/tmp';
    const s1 = tmp2 + '/d2-slow7-started-1';
    const s2 = tmp2 + '/d2-slow7-started-2';
    const r1 = tmp2 + '/d2-slow7-release-1';
    for (const f of [s1, s2, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz8:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz8:runfix.slow7?wait2 b';
    const C = 'ws:cmd:rz8:runfix.slow7?wait2 c';
    lib.subscribe(A, () => {});
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    const slow7Path = process.argv[14];
    try { fs.copyFileSync(slow7Path, slow7Path + '.rz8bak'); } catch (err) {}
    try { fs.unlinkSync(slow7Path); } catch (err) {}
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    lib.subscribe(C, () => {});
    // The restore waits for C's own refusal to be in
    // flight: restoring earlier would let a slow
    // server's lookup for C succeed and no refusal
    // would exist to hold.
    const heldRefusalFor = (identity) => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(identity) >= 0
        && /refused/.test(ev.data));
    const cRefusalHeld = await rcWaitFor(() => heldRefusalFor(C),
      10000);
    try { fs.copyFileSync(slow7Path + '.rz8bak', slow7Path); } catch (err) {}
    lib.resubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz8' }));
    const aRefusalHeld = await rcWaitFor(() => heldRefusalFor(A),
      10000);
    const heldCount = sock.heldInbound.length;
    sock.releaseInbound();
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    const settled = await rcAwait(call.rec, call.done, 9000);
    obs({ check: 'runcmd_unanswered_groupmate', bStood,
      cRefusalHeld, aRefusalHeld, heldCount,
      settled, rejected: call.rec.rejected,
      segments: typeof call.rec.resolved === 'string'
        ? rcSegments(call.rec.resolved) : [] });
    lib.close();
    }

    {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow7-started-1';
    const s2 = tmp3 + '/d2-slow7-started-2';
    const r1 = tmp3 + '/d2-slow7-release-1';
    for (const f of [s1, s2, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz9:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz9:runfix.slow7?wait2 b';
    const C = 'ws:cmd:rz9:runfix.slow7?wait2 c';
    lib.subscribe(A, () => {});
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    lib.resubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz9' }));
    // C's declaration replaces A's run and carries the
    // joined call to C's own run, so it is C's channel
    // the release below must open. C is declared in
    // this same turn, before the refusal is delivered;
    // its start is waited for on its own marker, the
    // shared channel marker cleared first.
    try { fs.unlinkSync(s2); } catch (err) {}
    lib.subscribe(C, () => {});
    const cStood = await stood(s2);
    const aRefusalHeld = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /refused/.test(ev.data)), 10000);
    sock.releaseInbound();
    const r2 = tmp3 + '/d2-slow7-release-2';
    try { fs.writeFileSync(r2, 'go\n'); } catch (err) {}
    const settled = await rcAwait(call.rec, call.done, 9000);
    {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow7-started-1';
    const s2 = tmp3 + '/d2-slow7-started-2';
    const r1 = tmp3 + '/d2-slow7-release-1';
    for (const f of [s1, s2, r1]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz10:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz10:runfix.slow7?wait2 b';
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    lib.subscribe(A, () => {});
    const aStood = await stood(s1);
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    const oldFrameHeld = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /start \d+/.test(ev.data)), 10000);
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    lib.resubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz10' }));
    const refusalHeld = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /refused/.test(ev.data)), 10000);
    sock.releaseInbound();
    const settled = await rcAwait(call.rec, call.done, 12000);
    obs({ check: 'runcmd_earlier_output', aStood, oldFrameHeld,
      bStood, refusalHeld, settled, rejected: call.rec.rejected,
      segments: typeof call.rec.resolved === 'string'
        ? rcSegments(call.rec.resolved) : [] });
    lib.close();
    }

    {
    const lib = loadLibrary(WebSocket, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow7-started-1';
    const s2 = tmp3 + '/d2-slow7-started-2';
    const r1 = tmp3 + '/d2-slow7-release-1';
    for (const f of [s1, s2, r1, tmp3 + '/d2-slow7-release-2']) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz11:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz11:runfix.slow7?wait2 b';
    const C = 'ws:cmd:rz11:runfix.slow7?wait2 c';
    lib.subscribe(A, () => {});
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    try { fs.unlinkSync(s2); } catch (err) {}
    lib.subscribe(C, () => {});
    const cStood = await stood(s2);
    lib.resubscribe(A);
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz11' }));
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    const settled = await rcAwait(call.rec, call.done, 12000);
    {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow10-started-1';
    const s2 = tmp3 + '/d2-slow10-started-2';
    const r1 = tmp3 + '/d2-slow10-release-1';
    for (const f of [s1, s2, r1, tmp3 + '/d2-slow10-release-2']) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz12:runfix.slow10?wait1 a';
    const B = 'ws:cmd:rz12:runfix.slow10?wait2 b';
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    const startMarker = (identity, except) => {
      for (const ev of sock.heldInbound) {
        if (typeof ev.data !== 'string') continue;
        try {
          const j = JSON.parse(ev.data);
          if (j.identity !== identity) continue;
          const m = /^start (\d+)$/.exec(j.payload || '');
          if (m && parseInt(m[1], 10) !== except) return parseInt(m[1], 10);
        } catch (err) {}
      }
      return null;
    };
    lib.subscribe(A, () => {});
    const aStood = await stood(s1);
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    const oldFrameHeld = await rcWaitFor(
      () => startMarker(A, null) !== null, 10000);
    const oldMarker = startMarker(A, null);
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    lib.resubscribe(A);
    const cx = rcSettle(lib.runCommand('runfix.slow10 wait1 a',
      { identity: 'rz12' }));
    const cy = rcSettle(lib.runCommand('runfix.slow10 wait1 a',
      { identity: 'rz12' }));
    const refusalHeld = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /refused/.test(ev.data)), 10000);
    const revivedHeld = await rcWaitFor(
      () => startMarker(A, oldMarker) !== null, 10000);
    const currentMarker = startMarker(A, oldMarker);
    sock.releaseInbound();
    const settledX = await rcAwait(cx.rec, cx.done, 12000);
    const settledY = await rcAwait(cy.rec, cy.done, 12000);
    obs({ check: 'runcmd_two_joined', aStood, oldFrameHeld, oldMarker,
      bStood, refusalHeld, revivedHeld, currentMarker, settledX, settledY,
      xRejected: cx.rec.rejected, yRejected: cy.rec.rejected,
      xSegments: typeof cx.rec.resolved === 'string'
        ? rcSegments(cx.rec.resolved) : [],
      ySegments: typeof cy.rec.resolved === 'string'
        ? rcSegments(cy.rec.resolved) : [] });
    lib.close();
    }

    {
    const lib = loadLibrary(WebSocket, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow7-started-1';
    const s2 = tmp3 + '/d2-slow7-started-2';
    const r1 = tmp3 + '/d2-slow7-release-1';
    for (const f of [s1, s2, r1, tmp3 + '/d2-slow7-release-2']) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz13:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz13:runfix.slow7?wait2 b';
    const C = 'ws:cmd:rz13:runfix.slow7?wait2 c';
    const aFrames = [];
    lib.subscribe(A, (f) => { aFrames.push(f.raw); });
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    try { fs.unlinkSync(s2); } catch (err) {}
    lib.subscribe(C, () => {});
    const cStood = await stood(s2);
    lib.resubscribe(A);
    const ac = new AbortController();
    const call = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz13', signal: ac.signal }));
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    // The abort waits until the run's start line has
    // been delivered on the identity while the count
    // stands: the page handler above receives the same
    // frame the call holds undecided, in the same
    // delivery, so its receipt is the buffer's proof.
    const lineHeld = await rcWaitFor(() => aFrames.some(
      (raw) => /^start \d+$/.test(raw)), 10000);
    ac.abort();
    const settled = await rcAwait(call.rec, call.done, 9000);
    obs({ check: 'runcmd_held_line_cancel', bStood, cStood, lineHeld, settled,
      rejected: call.rec.rejected });
    lib.close();
    }

    {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow10-started-1';
    const s2 = tmp3 + '/d2-slow10-started-2';
    const r1 = tmp3 + '/d2-slow10-release-1';
    const r2 = tmp3 + '/d2-slow10-release-2';
    for (const f of [s1, s2, r1, r2]) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz14:runfix.slow10?wait1 a';
    const B = 'ws:cmd:rz14:runfix.slow10?wait2 b';
    const A2 = 'ws:cmd:rz14:runfix.slow10?wait2 c';
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    const startMarker = (identity, except) => {
      for (const ev of sock.heldInbound) {
        if (typeof ev.data !== 'string') continue;
        try {
          const j = JSON.parse(ev.data);
          if (j.identity !== identity) continue;
          const m = /^start (\d+)$/.exec(j.payload || '');
          if (m && parseInt(m[1], 10) !== except) return parseInt(m[1], 10);
        } catch (err) {}
      }
      return null;
    };
    lib.subscribe(A, () => {});
    const aStood = await stood(s1);
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    const oldFrameHeld = await rcWaitFor(
      () => startMarker(A, null) !== null, 10000);
    const oldMarker = startMarker(A, null);
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    lib.resubscribe(A);
    const cx = rcSettle(lib.runCommand('runfix.slow10 wait1 a',
      { identity: 'rz14' }));
    const refusalHeld = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /refused/.test(ev.data)), 10000);
    let deliveredOld = false;
    for (let i2 = 0; i2 < sock.heldInbound.length; i2++) {
      const ev = sock.heldInbound[i2];
      if (typeof ev.data === 'string' && ev.data.indexOf(A) >= 0
        && /start \d+/.test(ev.data)) {
        sock.heldInbound.splice(i2, 1);
        sock._deliver(ev);
        deliveredOld = true;
        break;
      }
    }
    await sleep(300);
    const revivedHeld = await rcWaitFor(
      () => startMarker(A, oldMarker) !== null, 10000);
    const revivedMarker = startMarker(A, oldMarker);
    try { fs.unlinkSync(s2); } catch (err) {}
    const a2Frames = [];
    lib.subscribe(A2, (f) => { a2Frames.push(f.raw); });
    const a2Stood = await stood(s2);
    sock.releaseInbound();
    try { fs.writeFileSync(r2, 'go\n'); } catch (err) {}
    const settledX = await rcAwait(cx.rec, cx.done, 12000);
    const a2Line = a2Frames.find((raw) => /^start \d+$/.test(raw));
    const a2Marker = a2Line ? parseInt(a2Line.split(' ')[1], 10) : null;
    obs({ check: 'runcmd_promoted_shield', aStood, oldFrameHeld, bStood,
      refusalHeld, oldMarker, deliveredOld, revivedHeld, revivedMarker,
      a2Stood, a2Marker, settledX,
      xResolved: typeof cx.rec.resolved === 'string'
        ? cx.rec.resolved : null,
      xRejected: cx.rec.rejected,
      xSegments: typeof cx.rec.resolved === 'string'
        ? rcSegments(cx.rec.resolved) : [] });
    lib.close();
    }

    {
    const lib = loadLibrary(HoldWS, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const tmp3 = process.env.TMPDIR || '/tmp';
    const s1 = tmp3 + '/d2-slow7-started-1';
    const s2 = tmp3 + '/d2-slow7-started-2';
    const r1 = tmp3 + '/d2-slow7-release-1';
    for (const f of [s1, s2, r1, tmp3 + '/d2-slow7-release-2']) { try { fs.unlinkSync(f); } catch (err) {} }
    const A = 'ws:cmd:rz16:runfix.slow7?wait1 a';
    const B = 'ws:cmd:rz16:runfix.slow7?wait2 b';
    const C = 'ws:cmd:rz16:runfix.slow7?wait2 c';
    const B2 = 'ws:cmd:rz16:runfix.slow7?wait2 d';
    const sock = currentSocket;
    sock.holdInbound = true; sock.heldInbound = [];
    lib.subscribe(A, () => {});
    lib.subscribe(B, () => {});
    const bStood = await stood(s2);
    lib.unsubscribe(B);
    await sleep(400);
    try { fs.unlinkSync(s2); } catch (err) {}
    lib.subscribe(C, () => {});
    const cStood = await stood(s2);
    lib.resubscribe(A);
    const cx = rcSettle(lib.runCommand('runfix.slow7 wait1 a',
      { identity: 'rz16' }));
    try { fs.writeFileSync(r1, 'go\n'); } catch (err) {}
    const a1Held = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /start \d+/.test(ev.data)), 10000);
    let deliveredA1 = false;
    for (let i = 0; i < sock.heldInbound.length; i++) {
      const ev = sock.heldInbound[i];
      if (typeof ev.data === 'string' && ev.data.indexOf(A) >= 0
        && /start \d+/.test(ev.data)) {
        sock.heldInbound.splice(i, 1);
        sock._deliver(ev);
        deliveredA1 = true;
        break;
      }
    }
    await sleep(300);
    const a2Queued = await rcWaitFor(() => sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /slow end/.test(ev.data)), 10000);
    const closingQueued = sock.heldInbound.some(
      (ev) => typeof ev.data === 'string'
        && ev.data.indexOf(A) >= 0 && /stream ended/.test(ev.data));
    lib.subscribe(B2, () => {});
    await sleep(400);
    sock.releaseInbound();
    await sleep(1500);
    try { fs.writeFileSync(tmp3 + '/d2-slow7-release-2', 'go\n'); } catch (err) {}
    const settledX = await rcAwait(cx.rec, cx.done, 12000);
    obs({ check: 'runcmd_buffer_order', bStood, cStood, a1Held, deliveredA1, a2Queued, closingQueued,
      settledX, xRejected: cx.rec.rejected,
      xResolved: typeof cx.rec.resolved === 'string'
        ? cx.rec.resolved : null,
      xSegments: typeof cx.rec.resolved === 'string'
        ? rcSegments(cx.rec.resolved) : [] });
    lib.close();
    }


    obs({ check: 'runcmd_silent_leave', bStood, cStood, settled,
      rejected: call.rec.rejected,
      segments: typeof call.rec.resolved === 'string'
        ? rcSegments(call.rec.resolved) : [] });
    lib.close();
    }

    obs({ check: 'runcmd_late_declaration', bStood, cStood, aRefusalHeld,
      settled, rejected: call.rec.rejected,
      segments: typeof call.rec.resolved === 'string'
        ? rcSegments(call.rec.resolved) : [] });
    lib.close();
    }

    {
    const lib = loadLibraryMaps(WebSocket, HTTP_PAGE);
    lib.connect({ url });
    await sleep(800);
    const before = lib.__mapCounts();
    let resolvedCount = 0;
    for (let i = 0; i < 12; i++) {
      const c = rcSettle(lib.runCommand('runfix.lines'));
      if (await rcAwait(c.rec, c.done, 8000) && typeof c.rec.resolved === 'string') {
        resolvedCount++;
      }
    }
    await sleep(600);
    const after = lib.__mapCounts();
    obs({ check: 'runcmd_map_residue', resolvedCount,
      groups: after.groups - before.groups,
      confirmed: after.confirmed - before.confirmed,
      frames: after.frames - before.frames,
      refused: after.refused - before.refused,
      rollbacks: after.rollbacks - before.rollbacks,
      spelling: after.spelling - before.spelling });
    lib.close();
    }

    obs({ check: 'runcmd_succeeded_leave_refusal',
      bStood, cStood, aRestarted, dStood, settled,
      rejected: call.rec.rejected, pageRefusals });
    lib.close();
  }
}

(async () => {
  if (process.argv[6] === 'runcmd') {
    await runcmdMain();
    obs({ check: 'done' });
    process.exit(0);
  }

  // --- Phase 1: J2 to J4, the original scenario. ---------------
  const frames = { A: [], B: [], S: [] };
  const states = [];
  const D2WS = loadLibrary(CountingWS, HTTP_PAGE);
  if (!D2WS) {
    obs({ fatal: 'the library did not define D2WS' });
    process.exit(0);
  }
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

  // The pulse fixture's long tick cycles its indicator row
  // between in-flight and done, so the collectors producer pushes
  // real {prog, status} row frames - the routed shape only a live
  // transition produces. Wait for one to reach the handlers.
  {
    const deadline = Date.now() + 15000;
    let rowPushes = 0;
    while (Date.now() < deadline) {
      rowPushes = frames.S.filter(
        (f) => f.json && typeof f.json.prog === 'string' && typeof f.json.status === 'string'
      ).length;
      if (rowPushes >= 1) break;
      await sleep(500);
    }
    obs({ check: 'row_shape_routed', rowPushes });
  }

  // Unsubscribe A: its delivery stops while B keeps flowing.
  D2WS.unsubscribe('ws:collector:flowA');
  const aAtUnsub = frames.A.length;
  const bAtUnsub = frames.B.length;
  const unsubAt = Date.now();
  await waitFor(() => frames.B.length - bAtUnsub >= 2, 10000);
  obs({
    check: 'unsubscribe_stops_delivery',
    aGrew: frames.A.length - aAtUnsub,
    bGrew: frames.B.length - bAtUnsub,
  });

  // The server was built with a 2 second idle window: once A's
  // producer has idled out, resubscribe restarts it and the
  // re-prime replays ticks written while unsubscribed.
  const unsubWindowStart = Math.floor(unsubAt / 1000);
  await sleep(4000);
  const aBeforeResub = frames.A.length;
  const resubAt = Date.now();
  D2WS.resubscribe('ws:collector:flowA');
  await waitFor(() => frames.A.slice(aBeforeResub).some((f) => {
    const m = f.raw.match(/flowA tick (\d+)/);
    return m && parseInt(m[1], 10) >= unsubWindowStart
      && parseInt(m[1], 10) * 1000 < resubAt - 1000;
  }), 12000);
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
  await waitFor(() => {
    const st = states.slice(statesBeforeKill).join(' ');
    return socketCount === 2 && /close/.test(st) && /reconnect/.test(st)
      && frames.B.length - bBeforeKill >= 1
      && frames.S.length - sBeforeKill >= 1;
  }, 15000);
  obs({
    check: 'reconnect_after_drop',
    sockets: socketCount,
    statesAfterDrop: states.slice(statesBeforeKill),
    bGrew: frames.B.length - bBeforeKill,
    sGrew: frames.S.length - sBeforeKill,
  });
  D2WS.close();

  // --- Phase 2: the status command through the library. --------
  // The session-gated identity routed by its envelope identity
  // to its own handlers, over the cookie transport; the
  // snapshot's newline-joined frame must arrive as several
  // deliveries (route's split path), and the collectors identity must not
  // receive the status shapes, nor the status identity the
  // collectors snapshot.
  if (cookie) {
    const st = [];
    const col = [];
    const lib = loadLibrary(CookieWS, HTTP_PAGE);
    lib.connect({ url });
    lib.subscribe('ws:cmd@d2.ws.status', recorder(st));
    lib.subscribe('ws:collectors', recorder(col));
    await waitFor(
      () => st.some((f) => f.json && typeof f.json.server_uptime_seconds === 'number')
        && st.some((f) => f.json && typeof f.json.identity === 'string')
        && col.some((f) => f.raw.indexOf('"hash"') >= 0),
      6000);
    const summaries = st.filter((f) => f.json && typeof f.json.server_uptime_seconds === 'number');
    const rows = st.filter((f) => f.json && typeof f.json.identity === 'string');
    obs({
      check: 'status_routed_through_library',
      summaries: summaries.length,
      rows: rows.length,
      splitDeliveries: st.length,
      collectorsSnapshots: col.filter((f) => f.raw.indexOf('"hash"') >= 0).length,
      statusSawCollectorsSnapshot: st.some((f) => f.raw.indexOf('"hash"') >= 0),
    });
    // A command whose output is a JSON object: routing is on
    // the frame envelope's identity alone (item 87), so the
    // object reaches the producing command's handlers only -
    // the status and collectors identities never see it,
    // whatever its shape.
    const cmdBucket = [];
    const stBefore = st.length;
    const colBefore = col.length;
    lib.subscribe('ws:cmd@jsonfix.plain', recorder(cmdBucket));
    const isPlain = (f) => f.json && f.json.note === 'plain object';
    await waitFor(() => cmdBucket.some(isPlain), 6000);
    obs({
      check: 'plain_json_routed_by_identity',
      statusGot: st.slice(stBefore).some(isPlain),
      collectorsGot: col.slice(colBefore).some(isPlain),
      cmdGot: cmdBucket.some(isPlain),
    });
    lib.close();
  }

  // --- Phase 3: refusal attribution. ---------------------------
  // A command subscription without the session is refused by
  // the server; the refusal travels in an envelope naming the
  // identity it answers (item 87), and the library delivers it
  // to that subscription's handler alone - no other live
  // handler sees it.
  {
    const a = [];
    const b = [];
    const s = [];
    const cmd = [];
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.connect({ url });
    lib.subscribe('ws:collector:flowA', recorder(a));
    lib.subscribe('ws:collector:flowB', recorder(b));
    lib.subscribe('ws:collectors', recorder(s));
    await waitFor(() => a.length >= 1 && b.length >= 1 && s.length >= 1, 6000);
    lib.subscribe('ws:cmd@wsfixture.echo', recorder(cmd));
    await waitFor(() => cmd.some((f) => /refused/i.test(f.raw)), 6000);
    const refused = (bucket) => bucket.some((f) => /refused/i.test(f.raw));
    obs({
      check: 'refusal_attributed',
      a: refused(a),
      b: refused(b),
      s: refused(s),
      cmd: refused(cmd),
    });
    // D2WS.send itself: the server has the send verb (item 85);
    // a send to a collector identity, which takes no input,
    // draws its named refusal, enveloped under the identity it
    // answers and delivered to that identity's handler alone.
    const aBefore = a.length;
    lib.send('ws:collector:flowA', 'hello');
    await waitFor(
      () => a.slice(aBefore).some((f) => /refused/i.test(f.raw)), 6000);
    obs({
      check: 'send_refusal_attributed',
      newRefusalAtA: a.slice(aBefore).some((f) => /refused/i.test(f.raw)),
    });
    lib.close();
  }

  // --- Phase 4: default endpoint derivation. ------------------
  // The fake captures constructed URLs: https page -> wss with
  // the default port; a page with no hostname falls back to
  // 127.0.0.1. Then the real derivation: connect with only a
  // port, over the real transport, and a tick must flow.
  {
    fakeUrls.length = 0;
    const libHttps = loadLibrary(FakeWS, { protocol: 'https:', hostname: 'dash.example', host: 'dash.example', href: 'https://dash.example/' });
    libHttps.connect();
    const libFallback = loadLibrary(FakeWS, { protocol: 'http:', host: '', href: 'http:///' });
    libFallback.connect({ port: 7599 });
    const port = new URL(url).port;
    const ticks = [];
    const st4 = [];
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.onstate((state) => st4.push(String(state)));
    lib.connect({ port: parseInt(port, 10) });
    lib.subscribe('ws:collector:flowA', recorder(ticks));
    // The state trail and the connected flag are diagnostic
    // only (issue 404): this connect follows the previous
    // phase's close with the tightest spacing in the file and
    // has twice read no tick on the Windows leg, so the
    // observation carries whether its socket ever opened, so
    // a further failure names its own mechanism.
    await waitFor(
      () => ticks.some((f) => f.raw.indexOf('flowA tick') >= 0), 10000);
    obs({
      check: 'default_endpoint',
      httpsUrl: fakeUrls[0] || '',
      fallbackUrl: fakeUrls[1] || '',
      realTicks: ticks.filter((f) => f.raw.indexOf('flowA tick') >= 0).length,
      connected: st4.some((s) => s === 'open' || s === 'reconnected'),
      states: st4,
    });
    lib.close();
  }

  // --- Phase 5: close and unsubscribeAll. -----------------------
  {
    const a = [];
    const b = [];
    const st5 = [];
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.onstate((state) => st5.push(String(state)));
    lib.connect({ url });
    lib.subscribe('ws:collector:flowA', recorder(a));
    lib.subscribe('ws:collector:flowB', recorder(b));
    // Proof 1347, Windows, test 19: fixed sleeps here named the
    // leg's speed, the proof 1297 fault in the one phase that
    // still had them. Three seconds never proved a tick had
    // arrived (so the silence below could read vacuous), and
    // 2.5 seconds after the resubscribe assumed a whole new
    // collector run inside a window a loaded Windows leg does
    // not keep - that leg took 146 seconds for this file
    // against 39 to 50 on Linux, and resumedAfterResub read 0
    // with silence and close both correct. Conditions, not
    // cadence, as in phase 1 and the verb arms; only the
    // silence window itself stays a duration, because silence
    // is what it judges.
    await waitFor(
      () => a.some((f) => f.raw.indexOf('flowA tick') >= 0)
        && b.some((f) => f.raw.indexOf('flowB tick') >= 0),
      60000);
    const premise = {
      a: a.filter((f) => f.raw.indexOf('flowA tick') >= 0).length,
      b: b.filter((f) => f.raw.indexOf('flowB tick') >= 0).length,
    };
    lib.unsubscribeAll();
    const aAt = a.length;
    const bAt = b.length;
    await sleep(2300);
    const grewAfterAll = { a: a.length - aAt, b: b.length - bAt };
    lib.resubscribe('ws:collector:flowA');
    await waitFor(() => a.length > aAt, 60000);
    const resumed = a.length - aAt;
    const socketsAtClose = socketCount;
    const statesAtClose = st5.length;
    lib.close();
    await sleep(3300);
    obs({
      check: 'close_and_unsubscribe_all',
      aGrewAfterUnsubAll: grewAfterAll.a,
      bGrewAfterUnsubAll: grewAfterAll.b,
      resumedAfterResub: resumed,
      premiseATicks: premise.a,
      premiseBTicks: premise.b,
      states: st5.slice(),
      socketsAfterClose: socketCount - socketsAtClose,
      statesAfterClose: st5.slice(statesAtClose),
    });
  }

  // --- Phase 6: error path and handler isolation. ---------------
  {
    const healthy = [];
    const st6 = [];
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.onstate(() => { throw new Error('state handler boom'); });
    lib.onstate((state) => st6.push(String(state)));
    lib.connect({ url });
    lib.subscribe('ws:collector:flowA', () => { throw new Error('handler boom'); });
    lib.subscribe('ws:collector:flowA', recorder(healthy));
    await waitFor(
      () => healthy.filter((f) => f.raw.indexOf('flowA tick') >= 0).length >= 1
        && st6.length >= 1,
      10000);
    obs({
      check: 'handler_isolation',
      healthyTicks: healthy.filter((f) => f.raw.indexOf('flowA tick') >= 0).length,
      statesRecorded: st6.length,
    });
    lib.close();

    if (deadPort) {
      const stErr = [];
      const before = socketCount;
      // The dead-endpoint phase runs over the refused-connect
      // transport, not the leg's real client: the retry behaviour
      // judged here is the library's, and the real client's
      // close delivery on a refused connect is a leg property
      // (issue 404's named exclusion), not the library's.
      const libErr = loadLibrary(RefusedWS, HTTP_PAGE);
      libErr.onstate((state) => stErr.push(String(state)));
      libErr.connect({ url: 'ws://127.0.0.1:' + deadPort });
      libErr.subscribe('ws:collector:flowA', () => {});
      await waitFor(() => {
        const st = stErr.join(' ');
        return socketCount - before >= 2 && /close/.test(st) && /reconnect/.test(st);
      }, 12000);
      const attemptsAtResub = socketCount - before;
      // Resubscribe while no socket is open: the verb's
      // open-a-socket arm, exercised against the dead endpoint -
      // the library must keep retrying, not wedge or throw.
      libErr.resubscribe('ws:collector:flowA');
      await waitFor(() => socketCount - before > attemptsAtResub, 12000);
      obs({
        check: 'error_path',
        attempts: socketCount - before,
        attemptsAtResub: attemptsAtResub,
        states: stErr,
      });
      libErr.close();
    }
  }

  // --- Phase 7: the verb arms. ----------------------------------
  {
    const a1 = [];
    const a2 = [];
    const b = [];
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.connect({ url });
    await waitFor(() => currentSocket && currentSocket.readyState === 1, 10000);
    const socketsBefore = socketCount;
    lib.subscribe('ws:collector:flowB', recorder(b));
    await waitFor(
      () => b.filter((f) => f.raw.indexOf('flowB tick') >= 0).length >= 1, 10000);
    const recA = recorder(a1);
    lib.subscribe('ws:collector:flowA', recA);
    lib.subscribe('ws:collector:flowA', recA);
    lib.subscribe('ws:collector:flowA', recorder(a2));
    await waitFor(
      () => a1.filter((f) => f.raw.indexOf('flowA tick') >= 0).length >= 1
        && a2.filter((f) => f.raw.indexOf('flowA tick') >= 0).length >= 1,
      10000);
    const a1Ticks = a1.filter((f) => f.raw.indexOf('flowA tick') >= 0).length;
    const a2Ticks = a2.filter((f) => f.raw.indexOf('flowA tick') >= 0).length;
    lib.unsubscribe('ws:collector:never-held');
    lib.resubscribe('ws:collector:never-held');
    const bAt = b.length;
    lib.resubscribe('ws:collector:flowA');
    // Proof 1297, Windows: unlike the prime-fed waits above, this
    // one needs a whole new collector run on each stream (the
    // standing producer is not fresh, so a resubscribe reprimes
    // nothing), and ten seconds assumed a cadence a loaded
    // Windows leg does not keep. The condition is unchanged;
    // only its bound stops naming the leg's speed.
    await waitFor(
      () => a1.filter((f) => f.raw.indexOf('flowA tick') >= 0).length > a1Ticks
        && b.length > bAt,
      60000);
    obs({
      check: 'verb_arms',
      openSubscribeTicks: b.filter((f) => f.raw.indexOf('flowB tick') >= 0).length,
      socketsStillOne: socketCount - socketsBefore,
      dedupeA1: a1Ticks,
      dedupeA2: a2Ticks,
      bKeptFlowing: b.length - bAt,
      aAfterLiveResub: a1.filter((f) => f.raw.indexOf('flowA tick') >= 0).length - a1Ticks,
      sawRefusal: a1.concat(a2, b).some((f) => /refused/i.test(f.raw)),
    });
    lib.close();
  }

  // --- Phase 9: hostile transport arms. -------------------------
  // Arms no well-behaved transport reaches, driven at the seams
  // the library itself uses. A non-string message at onmessage:
  // a browser surfaces a binary frame this way, and this server
  // never sends one, so the String(data) arm is exercised here
  // and labelled as a seam drive. Routing is on the envelope
  // identity alone (item 87), so the stringified frame, which
  // is no envelope, is delivered nowhere. A socket whose
  // close() throws, under both D2WS.close and the error
  // handler: neither guarded close may let the throw escape.
  {
    const texts = [];
    const lib = loadLibrary(CountingWS, HTTP_PAGE);
    lib.connect({ url });
    lib.subscribe('ws:collector:flowA', recorder(texts));
    await sleep(2500);
    if (currentSocket && currentSocket.onmessage) {
      currentSocket.onmessage({ data: 42 });
    }
    await sleep(400);
    const seamDelivered = texts.some((f) => f.raw === '42');
    lib.close();

    class ThrowCloseWS extends FakeWS {
      close() { throw new Error('close boom'); }
    }
    let closeThrew = false;
    let errorThrew = false;
    const libT = loadLibrary(ThrowCloseWS, HTTP_PAGE);
    try {
      libT.connect({ url });
      libT.close();
    } catch (err) { closeThrew = true; }
    const libE = loadLibrary(ThrowCloseWS, HTTP_PAGE);
    try {
      libE.connect({ url });
      if (lastFake && lastFake.onerror) lastFake.onerror(new Error('seam error'));
    } catch (err) { errorThrew = true; }
    obs({ check: 'hostile_arms', seamDelivered, closeThrew, errorThrew });
  }

  // --- Phase 8: the bootstrap arm. ------------------------------
  // Loaded with no window defined, the library must bind to
  // globalThis itself (its Node-side arm).
  {
    delete globalThis.window;
    delete globalThis.D2WS;
    globalThis.WebSocket = CountingWS;
    globalThis.location = HTTP_PAGE;
    (0, eval)(source);
    obs({
      check: 'bootstrap_without_window',
      defined: typeof globalThis.D2WS === 'object' && typeof globalThis.D2WS.subscribe === 'function',
    });
    globalThis.window = globalThis;
  }

  obs({ check: 'done' });
  process.exit(0);
})().catch((err) => {
  obs({ fatal: String(err && err.stack ? err.stack : err) });
  process.exit(0);
});
