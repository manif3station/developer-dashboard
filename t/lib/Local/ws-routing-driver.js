// ws-routing-driver.js - item 87 client-half driver.
// Loads the SERVED websocket.js bridge into Node over a
// browser-shaped WebSocket transport presenting a session
// cookie (the ws-send-driver.js pattern), and runs two phases.
// Phase 1: one connection holding two command subscriptions
// (wsroute.aaa, wsroute.bbb) against the real server; each
// handler's frames are tallied by content - own producer's
// lines, the other producer's lines, anything else. Phase 2: a
// fresh library load with NO session cookie; both command
// subscriptions are refused, and each handler's refusals are
// tallied with the identity each refusal names, if any. Since
// the loopback session ruling, a loopback peer is exempt from
// the gate, so phase 2 runs against a second URL - the wide
// bind's non-loopback address - when the test passes one
// (argv[5], with the handshake Host header override in
// argv[6]); with no second URL it reports presented 0 and the
// test skips the phase by name.
//
// Usage: node ws-routing-driver.js <ws-url> <library-file> <cookie> [phase2-url] [phase2-host-header]
// Output: lines of "OBS <phase> <json>".

'use strict';
const net = require('net');
const crypto = require('crypto');
const fs = require('fs');

const [, , url, libFile] = process.argv;
let currentCookie = process.argv[4] || '';
const phase2Url = process.argv[5] || '';
const phase2HostHeader = process.argv[6] || '';
let currentHostHeader = '';
const source = fs.readFileSync(libFile, 'utf8');

function obs(name, value) { process.stdout.write('OBS ' + name + ' ' + JSON.stringify(value) + '\n'); }
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }

class CookieWebSocket {
  constructor(wsUrl) {
    CookieWebSocket.lastInstance = this;
    this.readyState = 0;
    this._listeners = {};
    this._buf = Buffer.alloc(0);
    this._frag = [];
    const m = /^ws:\/\/([^/:]+):(\d+)(\/.*)$/.exec(wsUrl);
    if (!m) throw new Error('unsupported url ' + wsUrl);
    const key = crypto.randomBytes(16).toString('base64');
    this._sock = net.connect(Number(m[2]), m[1], () => {
      const lines = [
        'GET ' + m[3] + ' HTTP/1.1',
        'Host: ' + (currentHostHeader || (m[1] + ':' + m[2])),
        'Upgrade: websocket',
        'Connection: Upgrade',
        'Sec-WebSocket-Key: ' + key,
        'Sec-WebSocket-Version: 13',
      ];
      if (currentCookie) lines.push('Cookie: ' + currentCookie);
      lines.push('', '');
      this._sock.write(lines.join('\r\n'));
    });
    let handshaken = false;
    this._sock.on('data', (chunk) => {
      this._buf = Buffer.concat([this._buf, chunk]);
      if (!handshaken) {
        const idx = this._buf.indexOf('\r\n\r\n');
        if (idx < 0) return;
        const head = this._buf.slice(0, idx).toString('latin1');
        if (!/^HTTP\/1\.1 101/.test(head)) { this._emit('error', new Error('handshake: ' + head.split('\r\n')[0])); return; }
        this._buf = this._buf.slice(idx + 4);
        handshaken = true;
        this.readyState = 1;
        this._emit('open', {});
      }
      for (;;) {
        if (this._buf.length < 2) return;
        const fin = (this._buf[0] & 0x80) !== 0;
        const opcode = this._buf[0] & 0x0f;
        let len = this._buf[1] & 0x7f;
        let off = 2;
        if (len === 126) { if (this._buf.length < 4) return; len = this._buf.readUInt16BE(2); off = 4; }
        else if (len === 127) { if (this._buf.length < 10) return; len = Number(this._buf.readBigUInt64BE(2)); off = 10; }
        if (this._buf.length < off + len) return;
        const payload = this._buf.slice(off, off + len);
        this._buf = this._buf.slice(off + len);
        if (opcode === 9) { continue; }
        if (opcode === 8) { this.readyState = 3; this._emit('close', {}); return; }
        if (opcode === 1 || opcode === 2 || opcode === 0) {
          this._frag.push(payload);
          if (fin) {
            const data = Buffer.concat(this._frag).toString('utf8');
            this._frag = [];
            this._emit('message', { data });
          }
        }
      }
    });
    this._sock.on('error', (err) => this._emit('error', err));
    this._sock.on('close', () => { if (this.readyState !== 3) { this.readyState = 3; this._emit('close', {}); } });
  }
  _emit(type, event) {
    const prop = this['on' + type];
    if (typeof prop === 'function') { try { prop.call(this, event); } catch (err) {} }
    for (const fn of this._listeners[type] || []) { try { fn.call(this, event); } catch (err) {} }
  }
  addEventListener(type, fn) { (this._listeners[type] = this._listeners[type] || []).push(fn); }
  removeEventListener(type, fn) {
    const arr = this._listeners[type] || [];
    const idx = arr.indexOf(fn);
    if (idx >= 0) arr.splice(idx, 1);
  }
  send(data) {
    const payload = Buffer.isBuffer(data) ? data : Buffer.from(String(data), 'utf8');
    const mask = crypto.randomBytes(4);
    let head;
    if (payload.length < 126) { head = Buffer.from([0x81, 0x80 | payload.length]); }
    else if (payload.length < 65536) { head = Buffer.alloc(4); head[0] = 0x81; head[1] = 0x80 | 126; head.writeUInt16BE(payload.length, 2); }
    else { head = Buffer.alloc(10); head[0] = 0x81; head[1] = 0x80 | 127; head.writeBigUInt64BE(BigInt(payload.length), 2); }
    const masked = Buffer.from(payload);
    for (let i = 0; i < masked.length; i++) masked[i] ^= mask[i % 4];
    this._sock.write(Buffer.concat([head, mask, masked]));
  }
  close() { try { this._sock.destroy(); } catch (err) {} this.readyState = 3; }
}

const HTTP_PAGE = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };

function loadLibrary() {
  globalThis.window = globalThis;
  globalThis.location = HTTP_PAGE;
  globalThis.WebSocket = CookieWebSocket;
  delete globalThis.D2WS;
  (0, eval)(source);
  return globalThis.D2WS;
}

function recorder(bucket) {
  return function (frame) {
    const raw = typeof frame === 'string' ? frame : frame && frame.raw;
    const json = frame && typeof frame === 'object' ? frame.json : null;
    bucket.push({ raw: String(raw == null ? '' : raw), json: json || null });
  };
}

const AAA = 'ws:cmd@wsroute.aaa';
const BBB = 'ws:cmd@wsroute.bbb';

function tallyStream(lines, ownTag, otherTag) {
  let own = 0, other = 0, rest = 0;
  for (const entry of lines) {
    if (entry.raw.indexOf(ownTag) >= 0) own++;
    else if (entry.raw.indexOf(otherTag) >= 0) other++;
    else rest++;
  }
  return { total: lines.length, own, other, rest };
}

function tallyRefusals(lines) {
  const refusals = lines.filter((e) => /refus/i.test(e.raw));
  const named = refusals.map((e) => (e.json && typeof e.json.identity === 'string') ? e.json.identity : null);
  return { refusals: refusals.length, named };
}

(async () => {
  // Phase 1: two live command subscriptions, one socket.
  const lib1 = loadLibrary();
  const a1 = [], b1 = [];
  lib1.connect({ url });
  lib1.subscribe(AAA, recorder(a1));
  lib1.subscribe(BBB, recorder(b1));
  await sleep(6000);
  obs('phase1A', tallyStream(a1, 'AAA line', 'BBB line'));
  obs('phase1B', tallyStream(b1, 'BBB line', 'AAA line'));

  // Phase 1b: a collectors snapshot subscription and a command
  // subscription interleaved on the same socket - each kind
  // lands only on its own handler.
  const col = [], cmd = [];
  lib1.subscribe('ws:collectors', recorder(col));
  lib1.subscribe(AAA, recorder(cmd));
  await sleep(4000);
  const colSnaps = col.filter((e) => e.json && Array.isArray(e.json.array)).length;
  const colLeaks = col.filter((e) => e.raw.indexOf('AAA line') >= 0 || e.raw.indexOf('BBB line') >= 0).length;
  const cmdLines = cmd.filter((e) => e.raw.indexOf('AAA line') >= 0).length;
  const cmdLeaks = cmd.filter((e) => e.json && Array.isArray(e.json.array)).length;
  obs('phase1Mix', { colSnaps, colLeaks, cmdLines, cmdLeaks });
  lib1.close();
  await sleep(300);

  // Phase 2: no session - both subscriptions refused; a refusal
  // belongs to the subscription it answers. The connection goes
  // to the wide bind's non-loopback address (phase2Url), so the
  // peer the gate decides on is not loopback; the handshake's
  // Host header names the loopback alias, as a local page would
  // send it. With no phase2Url the phase cannot be presented
  // and reports presented 0.
  currentCookie = '';
  if (!phase2Url) {
    obs('phase2Present', { presented: 0 });
    obs('phase2A', { refusals: 0, named: [] });
    obs('phase2B', { refusals: 0, named: [] });
  } else {
    currentHostHeader = phase2HostHeader;
    const lib2 = loadLibrary();
    const a2 = [], b2 = [];
    let opened = 0;
    lib2.onstate((st) => { if (st === 'open' || st === 'reconnected') opened = 1; });
    lib2.connect({ url: phase2Url });
    lib2.subscribe(AAA, recorder(a2));
    lib2.subscribe(BBB, recorder(b2));
    await sleep(4000);
    obs('phase2Present', { presented: opened });
    obs('phase2A', tallyRefusals(a2));
    obs('phase2B', tallyRefusals(b2));
    lib2.close();
    currentHostHeader = '';
    await sleep(300);
  }

  // Phase 3: an attributed refusal marks its subscription
  // not-live - after an unexpected socket drop and the
  // library's reconnect, the refused identity is not re-sent
  // (no second refusal), while a live identity is re-sent and
  // keeps streaming.
  currentCookie = process.argv[4] || '';
  const lib3 = loadLibrary();
  const nope = [], live = [];
  lib3.connect({ url });
  lib3.subscribe('ws:cmd@wsroute.nope', recorder(nope));
  lib3.subscribe(AAA, recorder(live));
  await sleep(3000);
  const refusalsBefore = nope.filter((e) => /refus/i.test(e.raw)).length;
  const linesBefore = live.filter((e) => e.raw.indexOf('AAA line') >= 0).length;
  if (CookieWebSocket.lastInstance && CookieWebSocket.lastInstance._sock) {
    CookieWebSocket.lastInstance._sock.destroy();
  }
  await sleep(5000);
  const refusalsAfter = nope.filter((e) => /refus/i.test(e.raw)).length;
  const linesAfter = live.filter((e) => e.raw.indexOf('AAA line') >= 0).length;
  obs('phase3', { refusalsBefore, refusalsAfter, linesBefore, linesAfter });
  lib3.close();
  process.exit(0);
})().catch((err) => { obs('driverError', String(err && err.message || err)); process.exit(0); });
