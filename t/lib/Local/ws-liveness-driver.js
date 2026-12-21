// ws-liveness-driver.js - item 87 liveness driver (client
// half). Phase A runs the served library against the real
// server with no subscriptions: the connection must report
// itself open and never stale while the server's heartbeat
// floor keeps frames arriving. Phase B runs the library over
// a silent fake transport: after 45 seconds without a frame
// the library must mark the connection stale through onstate
// and close that socket in the same tick (issue 549). A frame
// arriving late on the stale socket resurrects nothing; the
// only recovery is the reconnect, replaying subscriptions.
//
// Phase D drives captured timers (issue 547 combined with
// 549): the stale, watchdog and loud-close roads into the
// backoff, and the real page handler over the real library.
// Usage: node ws-liveness-driver.js <ws-url> <library-file> <cookie> <page-file>
// Output: lines of "OBS <phase> <json>".

'use strict';
const fs = require('fs');

const [, , url, libFile, cookie, pageFile] = process.argv;
const source = fs.readFileSync(libFile, 'utf8');

function obs(name, value) { process.stdout.write('OBS ' + name + ' ' + JSON.stringify(value) + '\n'); }
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }

// The real-socket transport, in the ws-send-driver.js shape:
// RFC 6455 over a raw socket, presenting the session cookie.
const net = require('net');
const crypto = require('crypto');
class CookieWebSocket {
  constructor(wsUrl) {
    this.readyState = 0;
    this._listeners = {};
    this._buf = Buffer.alloc(0);
    this._frag = [];
    this.pingsAnswered = 0;
    CookieWebSocket.last = this;
    const m = /^ws:\/\/([^/:]+):(\d+)(\/.*)$/.exec(wsUrl);
    if (!m) throw new Error('unsupported url ' + wsUrl);
    const key = crypto.randomBytes(16).toString('base64');
    this._sock = net.connect(Number(m[2]), m[1], () => {
      const lines = [
        'GET ' + m[3] + ' HTTP/1.1',
        'Host: ' + m[1] + ':' + m[2],
        'Upgrade: websocket',
        'Connection: Upgrade',
        'Sec-WebSocket-Key: ' + key,
        'Sec-WebSocket-Version: 13',
      ];
      if (cookie) lines.push('Cookie: ' + cookie);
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
        if (opcode === 9) {
          // A browser pongs a protocol ping itself, below script
          // (issue 549). Discarding it staged a half-open peer, not
          // the healthy page phase A claims: the server's received
          // clock, stamped at the handshake, would evict at 45s.
          this.pingsAnswered++;
          this._sendFrame(0x8a, payload);
          continue;
        }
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
  send(data) { this._sendFrame(0x81, Buffer.isBuffer(data) ? data : Buffer.from(String(data), 'utf8')); }
  _sendFrame(first, payload) {
    const mask = crypto.randomBytes(4);
    let head;
    if (payload.length < 126) { head = Buffer.from([first, 0x80 | payload.length]); }
    else if (payload.length < 65536) { head = Buffer.alloc(4); head[0] = first; head[1] = 0x80 | 126; head.writeUInt16BE(payload.length, 2); }
    else { head = Buffer.alloc(10); head[0] = first; head[1] = 0x80 | 127; head.writeBigUInt64BE(BigInt(payload.length), 2); }
    const masked = Buffer.from(payload);
    for (let i = 0; i < masked.length; i++) masked[i] ^= mask[i % 4];
    this._sock.write(Buffer.concat([head, mask, masked]));
  }
  close() { try { this._sock.destroy(); } catch (err) {} this.readyState = 3; }
}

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

async function waitSuccessor(previous) {
  const t0 = Date.now();
  while (FakeWS.last === previous && Date.now() - t0 < 8000) { await sleep(50); }
}

function loadLibrary(transport) {
  globalThis.window = globalThis;
  globalThis.location = HTTP_PAGE;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  (0, eval)(source);
  return globalThis.D2WS;
}

(async () => {
  // Phase A: real server, no subscriptions - heartbeat floor.
  const libA = loadLibrary(CookieWebSocket);
  const statesA = [];
  libA.onstate((s) => statesA.push(s));
  libA.connect({ url });
  // Condition-bounded, not a fixed window a slow handshake can
  // eat: wait for open, stand connected at least 22 seconds,
  // then wait for the first protocol ping (due at a third of
  // the 45 second bound) to actually be answered. A broken
  // pong or a server that never pings reds by name instead of
  // passing on no-close alone.
  const aStart = Date.now();
  while (statesA.indexOf('open') < 0 && Date.now() - aStart < 30000) { await sleep(100); }
  const aOpen = Date.now();
  while (Date.now() - aOpen < 22000) { await sleep(200); }
  while ((!CookieWebSocket.last || CookieWebSocket.last.pingsAnswered < 1)
         && Date.now() - aOpen < 40000) { await sleep(200); }
  obs('phaseA', { states: statesA, staleSeen: statesA.indexOf('stale') >= 0, openSeen: statesA.indexOf('open') >= 0,
    pingsAnswered: CookieWebSocket.last ? CookieWebSocket.last.pingsAnswered : 0 });
  libA.close();
  await sleep(300);

  // Phase B: silent fake transport - the stale threshold,
  // the close in the same tick (issue 549), and recovery by
  // reconnect alone. A subscription stands before the
  // silence, so the replay is judged on the new socket; a
  // liveness frame delivered late on the stale socket must
  // publish no open - yesterday's contract cleared the mark
  // on that frame, today's socket is already gone.
  const libB = loadLibrary(FakeWS);
  const statesB = [];
  const t0 = Date.now();
  let staleAt = -1;
  libB.onstate((s) => {
    statesB.push(s);
    if (s === 'stale' && staleAt < 0) staleAt = (Date.now() - t0) / 1000;
  });
  libB.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleSock = FakeWS.last;
  staleSock.openNow();
  libB.subscribe('ws:collector:flow549', () => {});
  const subscribedBefore = staleSock.sent.indexOf('ws:collector:flow549') >= 0;
  while (Date.now() - t0 < 52000 && staleAt < 0) { await sleep(250); }
  const staleSocketClosed = staleSock.readyState === 3;
  let openAfterLateFrame = null;
  let newSocket = false;
  let replayed = false;
  if (staleAt >= 0) {
    const before = statesB.length;
    staleSock.deliver(JSON.stringify({ identity: 'ws:liveness', payload: { seq: 1 } }));
    openAfterLateFrame = statesB.slice(before).indexOf('open') >= 0;
    // The standing reconnect timer constructs the successor;
    // wait for it by identity, never assume the delay.
    const wait0 = Date.now();
    while (FakeWS.last === staleSock && Date.now() - wait0 < 8000) { await sleep(100); }
    const sockB2 = FakeWS.last;
    newSocket = !!sockB2 && sockB2 !== staleSock;
    if (newSocket) {
      sockB2.openNow();
      await sleep(300);
      replayed = sockB2.sent.indexOf('ws:collector:flow549') >= 0;
    }
  }
  obs('phaseB', { staleAt, subscribedBefore, staleSocketClosed, openAfterLateFrame, newSocket, replayed, states: statesB });
  libB.close();
  await sleep(300);

  // Phase C: the liveness identity's two payload shapes, over
  // the fake transport. A heartbeat envelope (object payload
  // carrying seq) is consumed as a beat only: it is not
  // delivered to the identity's handler, and the subscription
  // stays live across a reconnect. A refusal envelope (string
  // payload) under the same identity is delivered to its
  // handler and marks the subscription not-live: on the next
  // reconnect it is not re-sent, while a live subscription is.
  // The tell is the payload shape (PR 221 ruling, 9 Dec 2026).
  const libC = loadLibrary(FakeWS);
  const livBucket = [];
  const flowBucket = [];
  const record = (bucket) => (frame) => { bucket.push(typeof frame === 'string' ? frame : String((frame && frame.raw) || '')); };
  libC.connect({ url: 'ws://127.0.0.1:9/ws' });
  FakeWS.last.openNow();
  libC.subscribe('ws:liveness', record(livBucket));
  libC.subscribe('ws:collector:flowA', record(flowBucket));
  const sock1 = FakeWS.last;
  sock1.deliver(JSON.stringify({ identity: 'ws:liveness', payload: { seq: 1 } }));
  await sleep(300);
  const heartbeatDelivered = livBucket.length > 0;
  sock1.close();
  // Condition-bounded by identity, never a fixed sleep with a
  // jitter margin (issue 547): the delay census and the
  // reset-on-open are judged by timer capture in t/1174, so
  // this phase only waits for the successor to stand.
  await waitSuccessor(sock1);
  const sock2 = FakeWS.last;
  // The reconnected fake socket must be opened before its
  // sent record means anything: FakeWS fires onopen only from
  // openNow(), and the library sends resubscriptions from its
  // onopen handler (driver defect found by Robin, 9 Dec 2026).
  if (sock2 && sock2 !== sock1) { sock2.openNow(); await sleep(300); }
  const resent1 = sock2 && sock2 !== sock1 ? sock2.sent.slice() : [];
  const liveAfterHeartbeat = resent1.indexOf('ws:liveness') >= 0 && resent1.indexOf('ws:collector:flowA') >= 0;
  if (sock2 && sock2 !== sock1) {
    sock2.deliver(JSON.stringify({ identity: 'ws:liveness', payload: 'Subscription refused: the liveness identity is reserved and cannot be subscribed' }));
    await sleep(300);
  }
  const refusalDelivered = livBucket.some((t) => /refused/i.test(t));
  if (sock2 && sock2 !== sock1) sock2.close();
  await waitSuccessor(sock2);
  const sock3 = FakeWS.last;
  if (sock3 && sock3 !== sock2) { sock3.openNow(); await sleep(300); }
  const resent2 = sock3 && sock3 !== sock2 ? sock3.sent.slice() : [];
  const notLiveAfterRefusal = resent2.indexOf('ws:liveness') < 0 && resent2.indexOf('ws:collector:flowA') >= 0;
  obs('phaseC', { heartbeatDelivered, liveAfterHeartbeat, refusalDelivered, notLiveAfterRefusal });
  libC.close();

  // Phase D: captured timers, no wall clock waited out. Each
  // scenario loads the library fresh over a scripted socket,
  // so a delay read here is the delay that road armed, and
  // the next failure reads whether it took one step or two.
  // The whole delay census (1/2/4/8/16/30/30), reset on open
  // and error+close stand in t/1174; the watchdog bound and
  // the 4001/4002 replay rules stand in t/1177; the 728
  // dictionaries stand in t/1261. Only the seams between
  // those roads and the backoff are judged here.
  const realSetTimeout = globalThis.setTimeout;
  const realClearTimeout = globalThis.clearTimeout;
  const realSetInterval = globalThis.setInterval;
  const realClearInterval = globalThis.clearInterval;
  const realNow = Date.now;
  let fakeNow = 1000000;

  function scripted() {
    const ctx = { timers: new Map(), intervals: new Map(), sockets: [], next: 1, states: [] };
    globalThis.setTimeout = (fn, ms) => { const id = ctx.next++; ctx.timers.set(id, { fn, ms }); return id; };
    globalThis.clearTimeout = (id) => { ctx.timers.delete(id); };
    globalThis.setInterval = (fn, ms) => { const id = ctx.next++; ctx.intervals.set(id, { fn, ms }); return id; };
    globalThis.clearInterval = (id) => { ctx.intervals.delete(id); };
    Date.now = () => fakeNow;
    class ScriptedWS {
      constructor() { this.readyState = 0; this.sent = []; ctx.sockets.push(this); }
      send(data) { this.sent.push(String(data)); }
      // A transport that delivers its close event, unless the
      // scenario stands it in CLOSING first.
      close() {
        if (this.readyState === 2) return;
        this.readyState = 3;
        if (this.onclose) this.onclose({});
      }
      openNow() { this.readyState = 1; if (this.onopen) this.onopen(); }
      closeNow(code) { this.readyState = 3; if (this.onclose) this.onclose(code ? { code } : {}); }
    }
    ctx.lib = loadLibrary(ScriptedWS);
    ctx.lib.onstate((st) => ctx.states.push(st));
    ctx.delays = () => Array.from(ctx.timers.values()).map((t) => t.ms);
    ctx.fireOnly = () => {
      const entries = Array.from(ctx.timers.entries());
      if (entries.length !== 1) return null;
      ctx.timers.delete(entries[0][0]);
      entries[0][1].fn();
      return entries[0][1].ms;
    };
    ctx.runIntervals = () => { Array.from(ctx.intervals.values()).forEach((t) => t.fn()); };
    ctx.last = () => ctx.sockets[ctx.sockets.length - 1];
    return ctx;
  }

  // Stale: 45 seconds of silence on an opened socket enters
  // the backoff at step one, one timer, one step.
  const dStale = (() => {
    const c = scripted();
    c.lib.connect({ url: 'ws://127.0.0.1:9/ws' });
    c.last().openNow();
    fakeNow += 45000;
    c.runIntervals();
    const armed = c.delays();
    c.fireOnly();
    c.last().closeNow();
    return { armed, next: c.delays(), states: c.states };
  })();

  // Watchdog: a socket found in CLOSING, completed at the
  // bound, arms one reconnect timer and takes one step; the
  // late real close event arms and publishes nothing.
  const dWatch = (() => {
    const c = scripted();
    c.lib.connect({ url: 'ws://127.0.0.1:9/ws' });
    const sock = c.last();
    sock.openNow();
    sock.readyState = 2;
    c.runIntervals();
    const watchdog = c.delays();
    c.fireOnly();
    const armed = c.delays();
    const statesBeforeLate = c.states.slice();
    sock.closeNow();
    const afterLate = c.delays();
    const lateQuiet = JSON.stringify(c.states) === JSON.stringify(statesBeforeLate);
    c.fireOnly();
    c.last().closeNow();
    return { watchdog, armed, afterLate, lateQuiet, next: c.delays(), states: c.states };
  })();

  // Loud closes through the backoff, never a hot loop and
  // never a special bypass: one timer at step one, then one
  // step for the next failure.
  function loudClose(code) {
    const c = scripted();
    c.lib.connect({ url: 'ws://127.0.0.1:9/ws' });
    c.last().openNow();
    c.last().closeNow(code);
    const armed = c.delays();
    c.fireOnly();
    c.last().closeNow();
    return { armed, next: c.delays(), states: c.states };
  }
  const d4001 = loudClose(4001);
  const d4002 = loudClose(4002);

  // The page surface, the page's own onstate handler lifted
  // whole from the rendered page and run over the real
  // library: hidden healthy, shown down, cleared by
  // reconnected, shown again, cleared by an explicit close,
  // and no late event resurrects it. The failed-socket and
  // first-open DOM cells stand in t/1174; reconnected,
  // closed and no-resurrection are the seams here.
  const dSurface = (() => {
    if (!pageFile) return { error: 'no page file' };
    const page = fs.readFileSync(pageFile, 'utf8');
    const tag = /<div id="bridge-disconnected"[^>]*>/.exec(page);
    const at = page.indexOf('D2WS.onstate(');
    if (!tag || at < 0) return { error: 'surface or wiring absent' };
    let i = page.indexOf('(', at);
    let depth = 0; let quote = null;
    for (; i < page.length; i++) {
      const ch = page[i];
      if (quote) { if (ch === '\\') i++; else if (ch === quote) quote = null; continue; }
      if (ch === "'" || ch === '"' || ch === '`') { quote = ch; continue; }
      if (ch === '(') depth++;
      else if (ch === ')' && --depth === 0) { i++; break; }
    }
    const wiring = page.slice(at, i);
    const c = scripted();
    const node = { hidden: /\bhidden\b/.test(tag[0]) };
    globalThis.document = { getElementById: (id) => (id === 'bridge-disconnected' ? node : null) };
    (0, eval)(wiring);
    const hiddenAtLoad = node.hidden;
    c.lib.connect({ url: 'ws://127.0.0.1:9/ws' });
    c.last().openNow();
    const hiddenHealthy = node.hidden;
    c.last().closeNow();
    const shownDown = !node.hidden;
    c.fireOnly();
    const second = c.last();
    second.openNow();
    const hiddenReconnected = node.hidden;
    second.closeNow();
    const shownAgain = !node.hidden;
    const socketsDown = c.sockets.length;
    c.lib.close();
    const hiddenClosed = node.hidden;
    second.closeNow();
    return { hiddenAtLoad, hiddenHealthy, shownDown, hiddenReconnected,
      shownAgain, hiddenClosed, hiddenAfterLate: node.hidden,
      timersAfterClose: c.timers.size, socketsDown,
      socketsAfterLate: c.sockets.length, states: c.states };
  })();

  globalThis.setTimeout = realSetTimeout;
  globalThis.clearTimeout = realClearTimeout;
  globalThis.setInterval = realSetInterval;
  globalThis.clearInterval = realClearInterval;
  Date.now = realNow;
  obs('phaseD', { stale: dStale, watch: dWatch, c4001: d4001, c4002: d4002, surface: dSurface });
  process.exit(0);
})().catch((err) => { obs('driverError', String(err && err.message || err)); process.exit(0); });
