// ws-send-driver.js - item 85 I5 driver.
//
// Loads the SERVED websocket.js bridge into Node over a
// browser-shaped WebSocket transport that can present the
// fixture session cookie at the handshake - a browser sends its
// cookies automatically and Node's built-in WebSocket cannot
// set handshake headers, so this transport speaks RFC 6455 over
// a raw socket and implements the browser interface the library
// uses (constructor, addEventListener, on* properties, send,
// close, readyState). The library's own code runs unmodified
// over it; the scenario is the I1 flow through the library:
// subscribe an echo command, and once it streams, D2WS.send the
// payload and wait for it to come back on the stream.
//
// Usage: node ws-send-driver.js <ws-url> <library-file> <cookie> <identity>
// Output: lines of "OBS <name> <value>".

'use strict';
const net = require('net');
const crypto = require('crypto');
const fs = require('fs');

const [, , url, libFile, cookie, identity] = process.argv;

function obs(name, value) { process.stdout.write(`OBS ${name} ${value}\n`); }

class CookieWebSocket {
  constructor(wsUrl) {
    this.readyState = 0;
    this._listeners = {};
    this._buf = Buffer.alloc(0);
    this._frag = [];
    const m = /^ws:\/\/([^/:]+):(\d+)(\/.*)$/.exec(wsUrl);
    if (!m) throw new Error('unsupported url ' + wsUrl);
    const key = crypto.randomBytes(16).toString('base64');
    this._sock = net.connect(Number(m[2]), m[1], () => {
      const lines = [
        `GET ${m[3]} HTTP/1.1`,
        `Host: ${m[1]}:${m[2]}`,
        'Upgrade: websocket',
        'Connection: Upgrade',
        `Sec-WebSocket-Key: ${key}`,
        'Sec-WebSocket-Version: 13',
      ];
      if (cookie) lines.push(`Cookie: ${cookie}`);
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
      this._drainFrames();
    });
    this._sock.on('close', () => { this.readyState = 3; this._emit('close', {}); });
    this._sock.on('error', (err) => { this._emit('error', err); });
  }
  _emit(type, ev) {
    for (const fn of this._listeners[type] || []) { try { fn(ev); } catch (e) { /* listener errors stay local */ } }
    const prop = this['on' + type];
    if (typeof prop === 'function') { try { prop(ev); } catch (e) { /* as above */ } }
  }
  addEventListener(type, fn) { (this._listeners[type] = this._listeners[type] || []).push(fn); }
  removeEventListener(type, fn) { this._listeners[type] = (this._listeners[type] || []).filter((f) => f !== fn); }
  _drainFrames() {
    for (;;) {
      if (this._buf.length < 2) return;
      const b0 = this._buf[0], b1 = this._buf[1];
      const fin = (b0 & 0x80) !== 0, opcode = b0 & 0x0f;
      let len = b1 & 0x7f, off = 2;
      if (len === 126) { if (this._buf.length < 4) return; len = this._buf.readUInt16BE(2); off = 4; }
      else if (len === 127) { if (this._buf.length < 10) return; len = Number(this._buf.readBigUInt64BE(2)); off = 10; }
      if (this._buf.length < off + len) return;
      const payload = this._buf.slice(off, off + len);
      this._buf = this._buf.slice(off + len);
      if (opcode === 0x9) { this._sendFrame(0xA, payload); continue; }
      if (opcode === 0x8) { this.readyState = 3; this._emit('close', {}); continue; }
      if (opcode === 0x1 || opcode === 0x2 || opcode === 0x0) {
        this._frag.push(payload);
        if (fin) {
          const data = Buffer.concat(this._frag).toString('utf8');
          this._frag = [];
          this._emit('message', { data });
        }
      }
    }
  }
  _sendFrame(opcode, data) {
    const payload = Buffer.isBuffer(data) ? data : Buffer.from(String(data), 'utf8');
    const mask = crypto.randomBytes(4);
    let head;
    if (payload.length < 126) { head = Buffer.from([0x80 | opcode, 0x80 | payload.length]); }
    else if (payload.length < 65536) { head = Buffer.alloc(4); head[0] = 0x80 | opcode; head[1] = 0x80 | 126; head.writeUInt16BE(payload.length, 2); }
    else { head = Buffer.alloc(10); head[0] = 0x80 | opcode; head[1] = 0x80 | 127; head.writeBigUInt64BE(BigInt(payload.length), 2); }
    const masked = Buffer.from(payload);
    for (let i = 0; i < masked.length; i++) masked[i] ^= mask[i % 4];
    this._sock.write(Buffer.concat([head, mask, masked]));
  }
  send(data) { this._sendFrame(0x1, data); }
  close() { try { this._sendFrame(0x8, Buffer.alloc(0)); } catch (e) { /* already gone */ } this._sock.end(); }
}
CookieWebSocket.CONNECTING = 0; CookieWebSocket.OPEN = 1; CookieWebSocket.CLOSING = 2; CookieWebSocket.CLOSED = 3;

const window = { location: { protocol: 'http:', host: '127.0.0.1' }, WebSocket: CookieWebSocket };
global.window = window;
global.WebSocket = CookieWebSocket;
global.location = window.location;
const src = fs.readFileSync(libFile, 'utf8');
try {
  eval(src);
} catch (err) {
  obs('error', 'eval-failed: ' + String(err && err.message ? err.message : err));
  process.exit(0);
}
const D2WS = window.D2WS || global.D2WS;
if (!D2WS) { obs('error', 'no-d2ws'); process.exit(0); }

let sent = false;
let done = false;
D2WS.connect({ url });
D2WS.subscribe(identity, (text) => {
  const s = typeof text === 'string' ? text : String((text && text.raw) || '');
  if (!sent && /args:/.test(s)) {
    sent = true;
    D2WS.send(identity, 'hello via bridge');
  }
  if (/echo: hello via bridge/.test(s)) {
    done = true;
    obs('roundTrip', 'true');
    process.exit(0);
  }
});
setTimeout(() => { obs('roundTrip', done ? 'true' : 'false'); process.exit(0); }, 20000);
