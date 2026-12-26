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
// Usage: node ws-liveness-driver.js <ws-url> <library-file> <cookie>
// Output: lines of "OBS <phase> <json>".

'use strict';
const fs = require('fs');

const [, , url, libFile, cookie] = process.argv;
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
    this.applicationHeartbeats = 0;
    this.sent = [];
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
            if (opcode === 1) {
              const envelope = JSON.parse(data);
              if (CookieWebSocket.suppressIdentity
                  && envelope && envelope.identity === CookieWebSocket.suppressIdentity) {
                CookieWebSocket.suppressedEnvelope = envelope;
                continue;
              }
              if (envelope && envelope.identity === 'ws:liveness'
                  && envelope.payload && typeof envelope.payload === 'object'
                  && !Array.isArray(envelope.payload)
                  && Number.isSafeInteger(envelope.payload.seq)
                  && envelope.payload.seq > 0) {
                this.applicationHeartbeats++;
              }
            }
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
    this.sent.push(String(data));
    this._sendFrame(0x81, Buffer.isBuffer(data) ? data : Buffer.from(String(data), 'utf8'));
  }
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
    this.wireSent = [];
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
  send(data) {
    const wire = String(data);
    this.wireSent.push(wire);
    const declaration = /^d2-declare ([0-9]{1,20}) (ws:cmd[^\n]*)$/.exec(wire);
    this.sent.push(declaration ? declaration[2] : wire);
    if (FakeWS.autoAckDeclarations) {
      if (declaration) {
        this.deliver(JSON.stringify({ identity: declaration[2], payload: '', kind: 'declaration',
          declaration_id: declaration[1], run_id: 'fake-declaration-' + declaration[1] }));
      }
    }
  }
  close() { this.readyState = 3; this._fire('close', {}); }
  openNow() { this.readyState = 1; this._fire('open', {}); }
  deliver(data) { this._fire('message', { data }); }
}
FakeWS.autoAckDeclarations = true;

function sentDeclarationCount(sent, identity) {
  return sent.filter((item) => item === identity
    || (/^d2-declare [0-9]{1,20} /.test(item)
      && item.replace(/^d2-declare [0-9]{1,20} /, '') === identity)).length;
}

function sentDeclarationIndex(sent, identity) {
  for (let i = sent.length - 1; i >= 0; i--) {
    if (sent[i] === identity || (/^d2-declare [0-9]{1,20} /.test(sent[i])
        && sent[i].replace(/^d2-declare [0-9]{1,20} /, '') === identity)) return i;
  }
  return -1;
}

const HTTP_PAGE = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };

function loadLibrary(transport, captureNullMaps) {
  globalThis.window = globalThis;
  globalThis.location = HTTP_PAGE;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  const originalCreate = Object.create;
  const nullMaps = [];
  if (captureNullMaps) {
    Object.create = function (prototype) {
      const created = originalCreate.call(Object, prototype);
      if (prototype === null) nullMaps.push(created);
      return created;
    };
  }
  try { (0, eval)(source); }
  catch (err) { Object.create = originalCreate; throw err; }
  if (!captureNullMaps) Object.create = originalCreate;
  return captureNullMaps ? {
    library: globalThis.D2WS,
    nullMaps,
    restoreCreate: () => { Object.create = originalCreate; }
  } : globalThis.D2WS;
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
    closeSeen: statesA.some((s) => s === 'close' || s === 'reconnecting' || s === 'reconnected'),
    pingsAnswered: CookieWebSocket.last ? CookieWebSocket.last.pingsAnswered : 0,
    applicationHeartbeats: CookieWebSocket.last ? CookieWebSocket.last.applicationHeartbeats : 0 });
  libA.close();
  await sleep(300);

  // Phase E: leave a different named spelling standing on the
  // server while its first confirmation is withheld from D2WS.
  // After the socket drops and that spelling is withdrawn offline,
  // reconnect must attach to the id instead of replacing the run.
  const libReal = loadLibrary(CookieWebSocket);
  const realPrevious = 'ws:cmd:real-replacement549:wsfixture549.echo?alpha';
  const realUnconfirmed = 'ws:cmd:real-replacement549:wsfixture549.echo?beta';
  const realOutput = [];
  libReal.connect({ url });
  const realStartedAt = Date.now();
  while ((!CookieWebSocket.last || CookieWebSocket.last.readyState !== 1)
         && Date.now() - realStartedAt < 10000) { await sleep(50); }
  libReal.subscribe(realPrevious, (frame) => realOutput.push(String(frame.raw)));
  while (!realOutput.some((line) => line.indexOf('args: alpha') >= 0)
         && Date.now() - realStartedAt < 15000) { await sleep(50); }
  CookieWebSocket.suppressIdentity = realUnconfirmed;
  CookieWebSocket.suppressedEnvelope = null;
  libReal.subscribe(realUnconfirmed, (frame) => realOutput.push(String(frame.raw)));
  while (!CookieWebSocket.suppressedEnvelope
         && Date.now() - realStartedAt < 20000) { await sleep(50); }
  const differentSpellingWasStanding = !!CookieWebSocket.suppressedEnvelope;
  CookieWebSocket.suppressIdentity = null;
  const realRetiredSocket = CookieWebSocket.last;
  const holderLib = loadLibrary(CookieWebSocket);
  const holderOutput = [];
  holderLib.connect({ url });
  const holderStartedAt = Date.now();
  while ((!CookieWebSocket.last || CookieWebSocket.last === realRetiredSocket
          || CookieWebSocket.last.readyState !== 1)
         && Date.now() - holderStartedAt < 10000) { await sleep(50); }
  holderLib.subscribe(realUnconfirmed, (frame) => holderOutput.push(String(frame.raw)));
  while (!CookieWebSocket.last.sent.includes(realUnconfirmed)
         && Date.now() - holderStartedAt < 15000) { await sleep(50); }
  const realHolderSocket = CookieWebSocket.last;
  if (realRetiredSocket) realRetiredSocket._sock.destroy();
  await sleep(100);
  libReal.unsubscribe(realUnconfirmed);
  const realReconnectStartedAt = Date.now();
  while ((!CookieWebSocket.last || CookieWebSocket.last === realHolderSocket
          || CookieWebSocket.last.readyState !== 1)
         && Date.now() - realReconnectStartedAt < 10000) { await sleep(50); }
  const realSuccessor = CookieWebSocket.last;
  const realAttach = 'ws:attach:real-replacement549:wsfixture549.echo';
  const realAttached = !!realSuccessor && realSuccessor !== realHolderSocket
    && realSuccessor.sent.indexOf(realAttach) >= 0;
  const realReplacementDeclarationCount = realSuccessor
    ? realSuccessor.sent.filter((item) => item === realPrevious).length : 0;
  const holderWakeupAccepted = realAttached && holderLib.send(realUnconfirmed, 'holder-wakeup');
  while ((!holderOutput.some((line) => line.indexOf('echo: holder-wakeup') >= 0)
          || !realOutput.some((line) => line.indexOf('echo: holder-wakeup') >= 0))
         && Date.now() - realReconnectStartedAt < 15000) { await sleep(50); }
  const differentSpellingStayedLive = holderWakeupAccepted
    && holderOutput.some((line) => line.indexOf('echo: holder-wakeup') >= 0);
  const restoredHandlerReceivedEcho = realOutput.some((line) => line.indexOf('echo: holder-wakeup') >= 0);
  obs('phaseE', { differentSpellingWasStanding, realAttached,
    realReplacementDeclarationCount,
    differentSpellingStayedLive, restoredHandlerReceivedEcho });
  libReal.close();
  holderLib.close();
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
  await sleep(1600);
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
  await sleep(1600);
  const sock3 = FakeWS.last;
  if (sock3 && sock3 !== sock2) { sock3.openNow(); await sleep(300); }
  const resent2 = sock3 && sock3 !== sock2 ? sock3.sent.slice() : [];
  const notLiveAfterRefusal = resent2.indexOf('ws:liveness') < 0 && resent2.indexOf('ws:collector:flowA') >= 0;
  obs('phaseC', { heartbeatDelivered, liveAfterHeartbeat, refusalDelivered, notLiveAfterRefusal });
  libC.close();

  // Deterministic stale/reconnect regressions: exercise the
  // client lifecycle without waiting through a 45 second clock.
  // A stale listener that declares a short form must preserve it
  // for the successor; a reconnected listener that declares an
  // ended short form must send it only once on that socket.
  const realNow = Date.now;
  const realSetInterval = globalThis.setInterval;
  const realClearInterval = globalThis.clearInterval;
  const realSetTimeout = globalThis.setTimeout;
  const realClearTimeout = globalThis.clearTimeout;
  let fakeNow = 100000;
  let staleTick = null;
  let timers = [];
  Date.now = () => fakeNow;
  globalThis.setInterval = (fn) => { staleTick = fn; return 1; };
  globalThis.clearInterval = () => {};
  globalThis.setTimeout = (fn, delay) => {
    const timer = { fn, delay, cleared: false };
    timers.push(timer);
    return timer;
  };
  globalThis.clearTimeout = (timer) => { if (timer) timer.cleared = true; };
  let staleListenerSendCount = 0;
  let reconnectListenerSendCount = 0;
  let reconnectListenerInputAccepted = false;
  let reconnectListenerInputSentBeforeReplay = false;
  let staleResubscribeSendCount = 0;
  let staleExistingSubscribeSendCount = 0;
  let staleListenerOldSocketSendCount = 0;
  let staleListenerInputAccepted = false;
  let staleListenerRetryAccepted = false;
  let staleListenerRetrySentCount = 0;
  let staleListenerInputOldSocketCount = 0;
  let staleExistingInputAccepted = false;
  let staleExistingInputOldSocketCount = 0;
  let staleResubscribeOldSocketSendCount = 0;
  let staleExistingOldSocketSendCount = 0;
  let explicitReconnectReplayCount = 0;
  let deduplicatedAttachCount = 0;
  let deduplicatedInputAccepted = false;
  let deduplicatedInputAfterAttach = false;
  let deduplicatedRevivalDeclarationCount = 0;
  let deduplicatedRevivalAttachCount = 0;
  let staleNamedResubscribePreservesIntent = false;
  let staleNamedOldIdentityCount = 0;
  let staleNamedAttachCount = 0;
  let staleNamedOldUnsubscribeCount = 0;
  let staleNamedOldSent = [];
  let staleNamedSuccessorSent = [];
  let lateCloseReconnectArmed = false;
  let reentrantCloseRetryArmed = false;
  let synchronousOpenCloseOldDeclarationCount = 0;
  let synchronousOpenCloseSuccessorDeclarationCount = 0;
  let staleNamedRecoveryUsesDeclarationOrder = false;
  let openCallbackPreservesDeclarationOrder = false;
  let sharedHoldWithdrawalRevivesSibling = false;
  let reconnectedNamedResubscribePreservesIntent = false;
  let openingReplayWithdrawalAvoidsLeave = false;

  const libD = loadLibrary(FakeWS);
  libD.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleD1 = FakeWS.last;
  staleD1.openNow();
  libD.onstate((state) => {
    if (state === 'stale') {
      libD.subscribe('ws:cmd@stale-listener549', () => {});
      staleListenerInputAccepted = libD.send('ws:cmd@stale-listener549', 'early input');
    }
    if (state === 'reconnected') {
      staleListenerRetryAccepted = libD.send('ws:cmd@stale-listener549', 'early input');
    }
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  let staleRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (staleRetry) staleRetry.fn();
  const staleD2 = FakeWS.last;
  if (staleD2 && staleD2 !== staleD1) staleD2.openNow();
  staleListenerOldSocketSendCount = staleD1.sent.filter((item) => item === 'ws:cmd@stale-listener549').length;
  staleListenerInputOldSocketCount = staleD1.sent.filter((item) => item === 'send ws:cmd@stale-listener549 early input').length;
  staleListenerRetrySentCount = staleD2
    ? staleD2.sent.filter((item) => item === 'send ws:cmd@stale-listener549 early input').length : 0;
  staleListenerSendCount = staleD2
    ? staleD2.sent.filter((item) => item === 'ws:cmd@stale-listener549').length : 0;
  libD.close();

  timers = [];
  const libE = loadLibrary(FakeWS);
  libE.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleE1 = FakeWS.last;
  staleE1.openNow();
  libE.subscribe('ws:cmd@reconnected-listener549', () => {});
  libE.onstate((state) => {
    if (state === 'reconnected') {
      reconnectListenerInputAccepted = libE.send('ws:cmd@reconnected-listener549', 'retry input');
      reconnectListenerInputSentBeforeReplay = !!(FakeWS.last && FakeWS.last.sent.some(
        (item) => item === 'send ws:cmd@reconnected-listener549 retry input'
      ));
      libE.subscribe('ws:cmd@reconnected-listener549', () => {});
    }
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryE = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryE) retryE.fn();
  const staleE2 = FakeWS.last;
  if (staleE2 && staleE2 !== staleE1) staleE2.openNow();
  reconnectListenerSendCount = staleE2
    ? staleE2.sent.filter((item) => item === 'ws:cmd@reconnected-listener549').length : 0;
  libE.close();

  timers = [];
  const libF = loadLibrary(FakeWS);
  libF.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleF1 = FakeWS.last;
  staleF1.openNow();
  libF.subscribe('ws:cmd@resubscribe-listener549', () => {});
  libF.onstate((state) => {
    if (state === 'stale') libF.resubscribe('ws:cmd@resubscribe-listener549', () => {});
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryF = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryF) retryF.fn();
  const staleF2 = FakeWS.last;
  if (staleF2 && staleF2 !== staleF1) staleF2.openNow();
  staleResubscribeOldSocketSendCount = staleF1.sent.filter((item) => item === 'ws:cmd@resubscribe-listener549').length;
  staleResubscribeSendCount = staleF2
    ? staleF2.sent.filter((item) => item === 'ws:cmd@resubscribe-listener549').length : 0;
  timers = [];
  const libG = loadLibrary(FakeWS);
  libG.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleG1 = FakeWS.last;
  staleG1.openNow();
  libG.subscribe('ws:cmd@already-standing549', () => {});
  libG.onstate((state) => {
    if (state === 'stale') {
      libG.subscribe('ws:cmd@already-standing549', () => {});
      staleExistingInputAccepted = libG.send('ws:cmd@already-standing549', 'early input');
    }
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryG = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryG) retryG.fn();
  const staleG2 = FakeWS.last;
  if (staleG2 && staleG2 !== staleG1) staleG2.openNow();
  staleExistingOldSocketSendCount = staleG1.sent.filter((item) => item === 'ws:cmd@already-standing549').length;
  staleExistingInputOldSocketCount = staleG1.sent.filter((item) => item === 'send ws:cmd@already-standing549 early input').length;
  staleExistingSubscribeSendCount = staleG2
    ? staleG2.sent.filter((item) => item === 'ws:cmd@already-standing549').length : 0;
  libG.close();

  timers = [];
  const libI = loadLibrary(FakeWS);
  libI.connect({ url: 'ws://127.0.0.1:9/ws' });
  const explicitI1 = FakeWS.last;
  explicitI1.openNow();
  libI.subscribe('ws:collector:explicit-reconnect549', () => {});
  libI.close();
  libI.connect({ url: 'ws://127.0.0.1:9/ws' });
  const explicitI2 = FakeWS.last;
  if (explicitI2 && explicitI2 !== explicitI1) explicitI2.openNow();
  explicitReconnectReplayCount = explicitI2 && explicitI2 !== explicitI1
    ? explicitI2.sent.filter((item) => item === 'ws:collector:explicit-reconnect549').length : 0;
  libI.close();

  timers = [];
  const libL = loadLibrary(FakeWS);
  const deduplicatedFirst = 'ws:cmd:deduplicated549:wsfixture.echoargs?first';
  const deduplicatedSibling = 'ws:cmd:deduplicated549:wsfixture.echoargs?second';
  libL.connect({ url: 'ws://127.0.0.1:9/ws' });
  const deduplicatedL1 = FakeWS.last;
  deduplicatedL1.openNow();
  libL.subscribe(deduplicatedFirst, () => {});
  libL.subscribe(deduplicatedSibling, () => {});
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryL = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryL) retryL.fn();
  const deduplicatedL2 = FakeWS.last;
  if (deduplicatedL2 && deduplicatedL2 !== deduplicatedL1) deduplicatedL2.openNow();
  const deduplicatedAttach = 'ws:attach:deduplicated549:wsfixture.echoargs';
  deduplicatedAttachCount = deduplicatedL2
    ? deduplicatedL2.sent.filter((item) => item === deduplicatedAttach).length : 0;
  deduplicatedInputAccepted = libL.send(deduplicatedSibling, 'after shared attach');
  const deduplicatedInput = 'send ' + deduplicatedSibling + ' after shared attach';
  const deduplicatedAttachIndex = deduplicatedL2 ? deduplicatedL2.sent.indexOf(deduplicatedAttach) : -1;
  const deduplicatedInputIndex = deduplicatedL2 ? deduplicatedL2.sent.indexOf(deduplicatedInput) : -1;
  deduplicatedInputAfterAttach = deduplicatedAttachIndex >= 0 && deduplicatedInputIndex > deduplicatedAttachIndex;
  libL.unsubscribe(deduplicatedSibling);
  libL.onstate((state) => {
    if (state === 'stale') libL.subscribe(deduplicatedSibling, () => {});
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryL3 = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryL3) retryL3.fn();
  const deduplicatedL3 = FakeWS.last;
  if (deduplicatedL3 && deduplicatedL3 !== deduplicatedL2) deduplicatedL3.openNow();
  deduplicatedRevivalDeclarationCount = deduplicatedL3
    ? deduplicatedL3.sent.filter((item) => item === deduplicatedSibling).length : 0;
  deduplicatedRevivalAttachCount = deduplicatedL3
    ? deduplicatedL3.sent.filter((item) => item === deduplicatedAttach).length : 0;
  timers = [];
  libL.close();

  timers = [];
  const libJ = loadLibrary(FakeWS);
  const namedResubscribe = 'ws:cmd:resubscribe549:wsfixture.echoargs?more';
  libJ.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleJ1 = FakeWS.last;
  staleJ1.openNow();
  libJ.subscribe(namedResubscribe, () => {});
  libJ.onstate((state) => {
    if (state === 'stale') libJ.resubscribe(namedResubscribe);
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryJ = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryJ) retryJ.fn();
  const staleJ2 = FakeWS.last;
  if (staleJ2 && staleJ2 !== staleJ1) staleJ2.openNow();
  staleNamedOldIdentityCount = staleJ2
    ? staleJ2.sent.filter((item) => item === namedResubscribe).length : 0;
  staleNamedAttachCount = staleJ2
    ? staleJ2.sent.filter((item) => item === 'ws:attach:resubscribe549:wsfixture.echoargs').length : 0;
  staleNamedOldUnsubscribeCount = staleJ1.sent
    .filter((item) => item === 'unsubscribe ' + namedResubscribe).length;
  staleNamedOldSent = staleJ1.sent.slice();
  staleNamedSuccessorSent = staleJ2 ? staleJ2.sent.slice() : [];
  staleNamedResubscribePreservesIntent = staleJ1.sent.includes('unsubscribe ' + namedResubscribe)
    && staleNamedOldIdentityCount === 1 && staleNamedAttachCount === 0;
  libJ.close();

  timers = [];
  const libM = loadLibrary(FakeWS);
  const staleRestart = 'ws:cmd:stale-restart549:wsfixture.echoargs?restart';
  libM.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleM1 = FakeWS.last;
  staleM1.openNow();
  libM.subscribe(staleRestart, () => {});
  let staleRestartCount = 0;
  libM.onstate((state) => {
    if (state === 'stale' && ++staleRestartCount === 2) {
      libM.resubscribe(staleRestart);
      libM.close();
      libM.connect({ url: 'ws://127.0.0.1:9/ws' });
    }
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const retryM2 = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (retryM2) retryM2.fn();
  const staleM2 = FakeWS.last;
  if (staleM2 && staleM2 !== staleM1) staleM2.openNow();
  const staleRestartOldSocketBefore = staleM2
    ? staleM2.sent.filter((item) => item === staleRestart).length : 0;
  staleM2.close = function () { this.readyState = 3; };
  timers = [];
  fakeNow += 46000;
  if (staleTick) staleTick();
  const staleM3 = FakeWS.last;
  if (staleM3 && staleM3 !== staleM2) staleM3.openNow();
  const staleRestartDeclarationCount = staleM3
    ? staleM3.sent.filter((item) => item === staleRestart).length : 0;
  const staleRestartAttachCount = staleM3
    ? staleM3.sent.filter((item) => item === 'ws:attach:stale-restart549:wsfixture.echoargs').length : 0;
  const staleRestartOldSocketDeclarationCount = staleM2
    ? staleM2.sent.filter((item) => item === staleRestart).length - staleRestartOldSocketBefore : 0;
  libM.close();

  timers = [];
  const libK = loadLibrary(FakeWS);
  let reentrantCloseHandled = false;
  const nativeWebSocket = globalThis.WebSocket;
  libK.onstate((state) => {
    if (state !== 'close' || reentrantCloseHandled) return;
    reentrantCloseHandled = true;
    globalThis.WebSocket = class ReentrantConstructorFailureWS {
      constructor() { throw new Error('staged reentrant successor construction failure'); }
    };
    libK.close();
    libK.connect({ url: 'ws://127.0.0.1:9/ws' });
  });
  libK.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleK1 = FakeWS.last;
  staleK1.openNow();
  staleK1._fire('close', {});
  reentrantCloseRetryArmed = timers.some((timer) => !timer.cleared && timer.delay === 1000);
  globalThis.WebSocket = nativeWebSocket;
  libK.close();

  timers = [];
  const libO = loadLibrary(FakeWS);
  const synchronousOpenCloseIdentity = 'ws:collector:open-close549';
  libO.subscribe(synchronousOpenCloseIdentity, () => {});
  let synchronousOpenCloseHandled = false;
  libO.onstate((state) => {
    if (state !== 'open' || synchronousOpenCloseHandled) return;
    synchronousOpenCloseHandled = true;
    libO.close();
    libO.connect({ url: 'ws://127.0.0.1:9/ws' });
  });
  libO.connect({ url: 'ws://127.0.0.1:9/ws' });
  const synchronousOpenCloseOld = FakeWS.last;
  synchronousOpenCloseOld.openNow();
  const synchronousOpenCloseSuccessor = FakeWS.last;
  if (synchronousOpenCloseSuccessor && synchronousOpenCloseSuccessor !== synchronousOpenCloseOld) {
    synchronousOpenCloseSuccessor.openNow();
  }
  synchronousOpenCloseOldDeclarationCount = synchronousOpenCloseOld
    ? synchronousOpenCloseOld.sent.filter((item) => item === synchronousOpenCloseIdentity).length : 0;
  synchronousOpenCloseSuccessorDeclarationCount = synchronousOpenCloseSuccessor
    ? synchronousOpenCloseSuccessor.sent.filter((item) => item === synchronousOpenCloseIdentity).length : 0;
  libO.close();

  // A replacement sent before a socket close is uncertain
  // until a server frame confirms it. Offline withdrawal
  // reattaches the preceding live spelling and declares it
  // only if the attach is refused for lack of a standing run.
  timers = [];
  const libP = loadLibrary(FakeWS);
  const replacementOld = 'ws:cmd:replacement549:wsfixture.echoargs?alpha';
  const replacementNew = 'ws:cmd:replacement549:wsfixture.echoargs?beta';
  libP.connect({ url: 'ws://127.0.0.1:9/ws' });
  const replacementFirst = FakeWS.last;
  replacementFirst.openNow();
  libP.subscribe(replacementOld, () => {});
  replacementFirst.deliver(JSON.stringify({
    identity: replacementOld, payload: 'old run started', kind: 'output'
  }));
  libP.subscribe(replacementNew, () => {});
  libP.close();

  // When the page revives two previously known spellings in
  // a different order during stale recovery, the successor
  // must preserve that new declaration order. Subscription
  // object insertion order is not the server's last-writer
  // order for this group.
  timers = [];
  const libQ = loadLibrary(FakeWS);
  const recoveryFirst = 'ws:cmd:recovery-order549:wsfixture.echoargs?alpha';
  const recoverySecond = 'ws:cmd:recovery-order549:wsfixture.echoargs?beta';
  libQ.connect({ url: 'ws://127.0.0.1:9/ws' });
  const recoveryQ1 = FakeWS.last;
  recoveryQ1.openNow();
  libQ.subscribe(recoveryFirst, () => {});
  libQ.subscribe(recoverySecond, () => {});
  libQ.unsubscribe(recoveryFirst);
  libQ.unsubscribe(recoverySecond);
  libQ.onstate((state) => {
    if (state !== 'stale') return;
    libQ.resubscribe(recoverySecond);
    libQ.resubscribe(recoveryFirst);
  });
  fakeNow += 46000;
  if (staleTick) staleTick();
  const recoveryRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (recoveryRetry) recoveryRetry.fn();
  const recoveryQ2 = FakeWS.last;
  if (recoveryQ2 && recoveryQ2 !== recoveryQ1) recoveryQ2.openNow();
  const recoverySecondAt = recoveryQ2 ? recoveryQ2.sent.indexOf(recoverySecond) : -1;
  const recoveryFirstAt = recoveryQ2 ? recoveryQ2.sent.indexOf(recoveryFirst) : -1;
  staleNamedRecoveryUsesDeclarationOrder = recoverySecondAt >= 0
    && recoveryFirstAt > recoverySecondAt;
  libQ.close();

  // A declaration made by a reconnected-state callback must join
  // the same ordered replay as declarations already waiting for
  // the successor. Otherwise the callback can become the last
  // writer before an older declaration is replayed.
  timers = [];
  const libR = loadLibrary(FakeWS);
  const openOlder = 'ws:cmd:open-order549:wsfixture.echoargs?older';
  const openNewer = 'ws:cmd:open-order549:wsfixture.echoargs?newer';
  libR.connect({ url: 'ws://127.0.0.1:9/ws' });
  const openR1 = FakeWS.last;
  openR1.openNow();
  openR1.close();
  const openRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (openRetry) openRetry.fn();
  const openR2 = FakeWS.last;
  libR.subscribe(openOlder, () => {});
  libR.onstate((state) => {
    if (state === 'reconnected') libR.subscribe(openNewer, () => {});
  });
  openR2.openNow();
  const openOlderAt = openR2.sent.indexOf(openOlder);
  const openNewerAt = openR2.sent.indexOf(openNewer);
  openCallbackPreservesDeclarationOrder = openOlderAt >= 0
    && openNewerAt > openOlderAt;
  libR.close();

  // Withdrawing an unconfirmed replacement after a shared attach
  // must leave the newly restored previous spelling live for output.
  timers = [];
  const libS = loadLibrary(FakeWS);
  const sharedA = 'ws:cmd:shared-withdraw549:wsfixture.echoargs?alpha';
  const sharedB = 'ws:cmd:shared-withdraw549:wsfixture.echoargs?beta';
  libS.connect({ url: 'ws://127.0.0.1:9/ws' });
  const sharedS1 = FakeWS.last;
  sharedS1.openNow();
  const sharedAFrames = [];
  libS.subscribe(sharedA, (frame) => sharedAFrames.push(String(frame.raw || '')));
  libS.subscribe(sharedB, () => {});
  sharedS1.close();
  const sharedRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (sharedRetry) sharedRetry.fn();
  const sharedS2 = FakeWS.last;
  sharedS2.openNow();
  libS.unsubscribe(sharedB);
  sharedS2.deliver(JSON.stringify({ identity: sharedA, payload: 'restored A output',
    kind: 'output', run_id: 'shared-withdraw549-2' }));
  sharedHoldWithdrawalRevivesSibling = sharedS2.sent.includes('ws:attach:shared-withdraw549:wsfixture.echoargs')
    && sharedAFrames.some((line) => line.indexOf('restored A output') >= 0);
  libS.close();

  // An explicit named resubscribe from the reconnected callback
  // is a new declaration, even when the previous socket's close
  // snapshot says the identity stood there. It must not turn into
  // an attach on the successor.
  timers = [];
  const libT = loadLibrary(FakeWS);
  const resubscribeNamed = 'ws:cmd:open-resubscribe549:wsfixture.echoargs?restart';
  libT.connect({ url: 'ws://127.0.0.1:9/ws' });
  const resubscribeT1 = FakeWS.last;
  resubscribeT1.openNow();
  libT.subscribe(resubscribeNamed, () => {});
  let resubscribeOpenHandled = false;
  libT.onstate((state) => {
    if (state !== 'reconnected' || resubscribeOpenHandled) return;
    resubscribeOpenHandled = true;
    libT.resubscribe(resubscribeNamed);
  });
  resubscribeT1.close();
  const resubscribeRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (resubscribeRetry) resubscribeRetry.fn();
  const resubscribeT2 = FakeWS.last;
  resubscribeT2.openNow();
  reconnectedNamedResubscribePreservesIntent = resubscribeT2.sent.filter((item) => item === resubscribeNamed).length === 1
    && !resubscribeT2.sent.includes('ws:attach:open-resubscribe549:wsfixture.echoargs')
    && !resubscribeT2.sent.includes('unsubscribe ' + resubscribeNamed);
  libT.close();

  // A declaration staged by an open callback can be withdrawn and
  // revived before replay. Since the successor never held it, neither
  // withdrawal may send a leave which the server would refuse.
  timers = [];
  const libU = loadLibrary(FakeWS);
  const stagedWithdrawal = 'ws:cmd:opening-withdraw549:wsfixture.echoargs?restart';
  libU.connect({ url: 'ws://127.0.0.1:9/ws' });
  const stagedU1 = FakeWS.last;
  stagedU1.openNow();
  libU.onstate((state) => {
    if (state !== 'reconnected') return;
    libU.subscribe(stagedWithdrawal, () => {});
    libU.unsubscribe(stagedWithdrawal);
    libU.subscribe(stagedWithdrawal, () => {});
  });
  stagedU1.close();
  const stagedRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (stagedRetry) stagedRetry.fn();
  const stagedU2 = FakeWS.last;
  stagedU2.openNow();
  openingReplayWithdrawalAvoidsLeave = stagedU2.sent.filter((item) => item === stagedWithdrawal).length === 1
    && !stagedU2.sent.includes('unsubscribe ' + stagedWithdrawal);
  libU.close();

  libP.unsubscribe(replacementNew);
  libP.connect({ url: 'ws://127.0.0.1:9/ws' });
  const replacementSuccessor = FakeWS.last;
  if (replacementSuccessor !== replacementFirst) replacementSuccessor.openNow();
  const replacementAttach = 'ws:attach:replacement549:wsfixture.echoargs';
  replacementSuccessor.deliver(JSON.stringify({
    identity: replacementAttach,
    payload: "Subscription refused: the attach for 'replacement549' found no standing run",
    kind: 'refusal'
  }));
  const withdrawnReplacementUncertainRestoresPrevious = !!replacementSuccessor
    && replacementSuccessor.sent.filter((item) => item === replacementAttach).length === 1
    && sentDeclarationCount(replacementSuccessor.sent, replacementOld) === 1
    && replacementSuccessor.sent.filter((item) => item === replacementNew).length === 0;
  libP.close();

  timers = [];
  const libW = loadLibrary(FakeWS);
  const openReplacementOld = 'ws:cmd:open-replacement549:wsfixture.echoargs?alpha';
  const openReplacementNew = 'ws:cmd:open-replacement549:wsfixture.echoargs?beta';
  libW.connect({ url: 'ws://127.0.0.1:9/ws' });
  const openReplacementSocket = FakeWS.last;
  openReplacementSocket.openNow();
  libW.subscribe(openReplacementOld, () => {});
  openReplacementSocket.deliver(JSON.stringify({
    identity: openReplacementOld, payload: 'old run started', kind: 'output'
  }));
  libW.subscribe(openReplacementNew, () => {});
  libW.unsubscribe(openReplacementNew);
  const openReplacementAttach = 'ws:attach:open-replacement549:wsfixture.echoargs';
  const openReplacementLeaveAt = openReplacementSocket.sent.indexOf('unsubscribe ' + openReplacementNew);
  const openReplacementAttachAt = openReplacementSocket.sent.indexOf(openReplacementAttach);
  openReplacementSocket.deliver(JSON.stringify({
    identity: openReplacementAttach,
    payload: "Subscription refused: the attach for 'open-replacement549' found no standing run",
    kind: 'refusal'
  }));
  const openReplacementRestoresPrevious = openReplacementLeaveAt >= 0
    && openReplacementAttachAt > openReplacementLeaveAt
    && sentDeclarationIndex(openReplacementSocket.sent, openReplacementOld) > openReplacementAttachAt;
  libW.close();

  timers = [];
  const libLegacyRefusal = loadLibrary(FakeWS);
  const legacyRefusalOld = 'ws:cmd:legacy-refusal549:wsfixture.echoargs?alpha';
  const legacyRefusalNew = 'ws:cmd:legacy-refusal549:wsfixture.echoargs?beta';
  libLegacyRefusal.connect({ url: 'ws://127.0.0.1:9/ws' });
  const legacyRefusalSocket = FakeWS.last;
  legacyRefusalSocket.openNow();
  libLegacyRefusal.subscribe(legacyRefusalOld, () => {});
  legacyRefusalSocket.deliver(JSON.stringify({
    identity: legacyRefusalOld, payload: 'old run started', kind: 'output'
  }));
  libLegacyRefusal.subscribe(legacyRefusalNew, () => {});
  libLegacyRefusal.unsubscribe(legacyRefusalNew);
  const legacyRefusalAttach = legacyRefusalSocket.sent
    .find((item) => item.indexOf('ws:attach:legacy-refusal549:wsfixture.echoargs') === 0);
  legacyRefusalSocket.deliver(JSON.stringify({
    identity: legacyRefusalAttach,
    payload: "Subscription refused: the attach for 'legacy-refusal549' found no standing run"
  }));
  const legacyRefusalRestoresPrevious = !!legacyRefusalAttach
    && sentDeclarationIndex(legacyRefusalSocket.sent, legacyRefusalOld)
      > legacyRefusalSocket.sent.indexOf(legacyRefusalAttach);
  libLegacyRefusal.close();

  // An ordinary reconnect attach refusal is not permission to
  // start the command again. It must reach the subscriber and
  // end that local subscription without declaring its spelling.
  timers = [];
  const libOrdinaryAttach = loadLibrary(FakeWS);
  const ordinaryAttachIdentity = 'ws:cmd:ordinary-attach549:wsfixture.echoargs?alpha';
  const ordinaryAttachRefusals = [];
  libOrdinaryAttach.connect({ url: 'ws://127.0.0.1:9/ws' });
  const ordinaryAttachFirst = FakeWS.last;
  ordinaryAttachFirst.openNow();
  libOrdinaryAttach.subscribe(ordinaryAttachIdentity, (frame) => {
    ordinaryAttachRefusals.push(String(frame.raw || ''));
  });
  ordinaryAttachFirst.deliver(JSON.stringify({
    identity: ordinaryAttachIdentity, payload: 'old run started', kind: 'output'
  }));
  ordinaryAttachFirst.close();
  const ordinaryAttachRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (ordinaryAttachRetry) ordinaryAttachRetry.fn();
  const ordinaryAttachSuccessor = FakeWS.last;
  if (ordinaryAttachSuccessor && ordinaryAttachSuccessor !== ordinaryAttachFirst) ordinaryAttachSuccessor.openNow();
  const ordinaryAttachForm = 'ws:attach:ordinary-attach549:wsfixture.echoargs';
  ordinaryAttachSuccessor.deliver(JSON.stringify({
    identity: ordinaryAttachForm,
    payload: "Subscription refused: the attach for 'ordinary-attach549' found no standing run",
    kind: 'refusal'
  }));
  const ordinaryAttachRefusalPreservesEndedState = !!ordinaryAttachSuccessor
    && ordinaryAttachSuccessor.sent.includes(ordinaryAttachForm)
    && !ordinaryAttachSuccessor.sent.includes(ordinaryAttachIdentity)
    && ordinaryAttachRefusals.some((line) => line.indexOf('found no standing run') >= 0);
  libOrdinaryAttach.close();

  // A delayed frame from A's earlier run cannot confirm A's new
  // declaration. Withdrawing that uncertain declaration must keep
  // B alive for reconnect replay.
  timers = [];
  FakeWS.autoAckDeclarations = false;
  const libOldRunConfirmation = loadLibrary(FakeWS);
  const oldRunA = 'ws:cmd:old-run-confirm549:wsfixture.echoargs?alpha';
  const oldRunB = 'ws:cmd:old-run-confirm549:wsfixture.echoargs?beta';
  const oldRunAFrames = [];
  libOldRunConfirmation.connect({ url: 'ws://127.0.0.1:9/ws' });
  const oldRunSocket1 = FakeWS.last;
  oldRunSocket1.openNow();
  libOldRunConfirmation.subscribe(oldRunA, (frame) => oldRunAFrames.push(String(frame.raw || '')));
  oldRunSocket1.deliver(JSON.stringify({ identity: oldRunA, payload: 'A old run', kind: 'output', run_id: 'a-old' }));
  libOldRunConfirmation.subscribe(oldRunB, () => {});
  oldRunSocket1.deliver(JSON.stringify({ identity: oldRunB, payload: 'B current run', kind: 'output', run_id: 'b-current' }));
  libOldRunConfirmation.unsubscribe(oldRunA);
  libOldRunConfirmation.subscribe(oldRunA, (frame) => oldRunAFrames.push(String(frame.raw || '')));
  const oldRunFreshDeclarationCount = sentDeclarationCount(oldRunSocket1.sent, oldRunA);
  oldRunSocket1.deliver(JSON.stringify({ identity: oldRunA, payload: 'delayed A old run', kind: 'output', run_id: 'a-old' }));
  const oldRunDelayedDidNotConfirm = oldRunFreshDeclarationCount === 2
    && oldRunAFrames.some((line) => line.indexOf('delayed A old run') >= 0);
  libOldRunConfirmation.unsubscribe(oldRunA);
  oldRunSocket1.close();
  const oldRunRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (oldRunRetry) oldRunRetry.fn();
  const oldRunSocket2 = FakeWS.last;
  if (oldRunSocket2 && oldRunSocket2 !== oldRunSocket1) oldRunSocket2.openNow();
  const oldRunBRemainsAfterAWithdrawal = oldRunDelayedDidNotConfirm && !!oldRunSocket2
    && (oldRunSocket2.sent.includes(oldRunB)
      || oldRunSocket2.sent.includes('ws:attach:old-run-confirm549:wsfixture.echoargs'));
  libOldRunConfirmation.close();
  FakeWS.autoAckDeclarations = true;

  // A delayed A frame may be the first run frame seen for the group.
  // It must not confirm a fresh A declaration before the server has
  // acknowledged which producer the new declaration joined or created.
  timers = [];
  FakeWS.autoAckDeclarations = false;
  const libUnseenOldRun = loadLibrary(FakeWS);
  const unseenOldRunA = 'ws:cmd:unseen-old-run549:wsfixture.echoargs?alpha';
  const unseenOldRunB = 'ws:cmd:unseen-old-run549:wsfixture.echoargs?beta';
  libUnseenOldRun.connect({ url: 'ws://127.0.0.1:9/ws' });
  const unseenOldRunSocket1 = FakeWS.last;
  unseenOldRunSocket1.openNow();
  libUnseenOldRun.subscribe(unseenOldRunA, () => {});
  libUnseenOldRun.subscribe(unseenOldRunB, () => {});
  libUnseenOldRun.unsubscribe(unseenOldRunA);
  libUnseenOldRun.subscribe(unseenOldRunA, () => {});
  const unseenOldRunDeclaration = unseenOldRunSocket1.wireSent.find((item) =>
    item.indexOf('d2-declare ') === 0 && item.indexOf(unseenOldRunA) >= 0);
  unseenOldRunSocket1.deliver(JSON.stringify({
    identity: unseenOldRunA, payload: 'delayed A unseen old run', kind: 'output', run_id: 'unseen-series-123-1'
  }));
  libUnseenOldRun.unsubscribe(unseenOldRunA);
  if (unseenOldRunDeclaration) {
    const declarationId = unseenOldRunDeclaration.split(' ')[1];
    unseenOldRunSocket1.deliver(JSON.stringify({
      identity: unseenOldRunA, payload: '', kind: 'declaration',
      declaration_id: declarationId, run_id: 'unseen-series-123-3'
    }));
  }
  unseenOldRunSocket1.close();
  const unseenOldRunRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (unseenOldRunRetry) unseenOldRunRetry.fn();
  const unseenOldRunSocket2 = FakeWS.last;
  if (unseenOldRunSocket2 && unseenOldRunSocket2 !== unseenOldRunSocket1) unseenOldRunSocket2.openNow();
  const unseenOldRunKeepsB = !!unseenOldRunDeclaration && !!unseenOldRunSocket2
    && (unseenOldRunSocket2.sent.includes(unseenOldRunB)
      || unseenOldRunSocket2.sent.includes('ws:attach:unseen-old-run549:wsfixture.echoargs'));
  libUnseenOldRun.close();
  FakeWS.autoAckDeclarations = true;

  // When two spellings share an id, an attach refusal must resolve
  // to the restored live entry recorded for that attach, not the
  // withdrawn entry that happens to appear first in the table.
  timers = [];
  const libRestoreTarget = loadLibrary(FakeWS);
  const restoreTargetA = 'ws:cmd:restore-target549:wsfixture.echoargs?alpha';
  const restoreTargetB = 'ws:cmd:restore-target549:wsfixture.echoargs?beta';
  const restoreTargetAFrames = [];
  const restoreTargetBFrames = [];
  libRestoreTarget.connect({ url: 'ws://127.0.0.1:9/ws' });
  const restoreTargetSocket1 = FakeWS.last;
  restoreTargetSocket1.openNow();
  libRestoreTarget.subscribe(restoreTargetA, (frame) => restoreTargetAFrames.push(String(frame.raw || '')));
  restoreTargetSocket1.deliver(JSON.stringify({ identity: restoreTargetA, payload: 'A standing', kind: 'output' }));
  libRestoreTarget.subscribe(restoreTargetB, (frame) => restoreTargetBFrames.push(String(frame.raw || '')));
  restoreTargetSocket1.deliver(JSON.stringify({ identity: restoreTargetB, payload: 'B standing', kind: 'output' }));
  restoreTargetSocket1.close();
  libRestoreTarget.unsubscribe(restoreTargetA);
  const restoreTargetRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (restoreTargetRetry) restoreTargetRetry.fn();
  const restoreTargetSocket2 = FakeWS.last;
  if (restoreTargetSocket2 && restoreTargetSocket2 !== restoreTargetSocket1) restoreTargetSocket2.openNow();
  const restoreTargetAttach = 'ws:attach:restore-target549:wsfixture.echoargs';
  restoreTargetSocket2.deliver(JSON.stringify({
    identity: restoreTargetAttach,
    payload: "Subscription refused: the attach for 'restore-target549' found no standing run",
    kind: 'refusal'
  }));
  const restoreRefusalTargetsLiveEntry = !!restoreTargetSocket2
    && restoreTargetBFrames.some((line) => line.indexOf('found no standing run') >= 0)
    && !restoreTargetAFrames.some((line) => line.indexOf('found no standing run') >= 0);
  const restoreRefusalTargetDebug = JSON.stringify({ sent: restoreTargetSocket2 && restoreTargetSocket2.sent,
    a: restoreTargetAFrames, b: restoreTargetBFrames });
  libRestoreTarget.close();

  // An open-socket restoration attach stays a recipient even after
  // its old close snapshot is cleared. Cross-spelling output and
  // closing frames must still reach the restored handler.
  timers = [];
  const libRestoreFanout = loadLibrary(FakeWS);
  const restoreFanoutA = 'ws:cmd:restore-fanout549:wsfixture.echoargs?alpha';
  const restoreFanoutB = 'ws:cmd:restore-fanout549:wsfixture.echoargs?beta';
  const restoreFanoutFrames = [];
  libRestoreFanout.connect({ url: 'ws://127.0.0.1:9/ws' });
  const restoreFanoutSocket = FakeWS.last;
  restoreFanoutSocket.openNow();
  libRestoreFanout.subscribe(restoreFanoutA, (frame) => restoreFanoutFrames.push(String(frame.raw || '') + '|' + String(frame.kind || '')));
  restoreFanoutSocket.deliver(JSON.stringify({ identity: restoreFanoutA, payload: 'A standing', kind: 'output' }));
  libRestoreFanout.subscribe(restoreFanoutB, () => {});
  libRestoreFanout.unsubscribe(restoreFanoutB);
  restoreFanoutSocket.deliver(JSON.stringify({
    identity: 'ws:cmd:restore-fanout549:wsfixture.echoargs?gamma', payload: 'restored output', kind: 'output'
  }));
  restoreFanoutSocket.deliver(JSON.stringify({
    identity: 'ws:cmd:restore-fanout549:wsfixture.echoargs?gamma', payload: 'done', kind: 'closing'
  }));
  const restoredAttachReceivesOutputAndClose = restoreFanoutFrames.some((line) => line.indexOf('restored output|output') >= 0)
    && restoreFanoutFrames.some((line) => line.indexOf('done|closing') >= 0);
  const restoredAttachFanoutDebug = JSON.stringify({ sent: restoreFanoutSocket.sent, frames: restoreFanoutFrames });
  libRestoreFanout.close();

  // A frame can use a spelling that is itself still live while
  // the same run also has entries restored by an attach. The
  // direct spelling and the attached recipients must all see it.
  timers = [];
  const libLiveSpellingFanout = loadLibrary(FakeWS);
  const liveFanoutA = 'ws:cmd:live-fanout549:wsfixture.echoargs?alpha';
  const liveFanoutB = 'ws:cmd:live-fanout549:wsfixture.echoargs?beta';
  const liveFanoutAFrames = [];
  const liveFanoutBFrames = [];
  libLiveSpellingFanout.connect({ url: 'ws://127.0.0.1:9/ws' });
  const liveFanoutSocket1 = FakeWS.last;
  liveFanoutSocket1.openNow();
  libLiveSpellingFanout.subscribe(liveFanoutA, (frame) => liveFanoutAFrames.push(String(frame.raw || '')));
  liveFanoutSocket1.close();
  const liveFanoutRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (liveFanoutRetry) liveFanoutRetry.fn();
  const liveFanoutSocket2 = FakeWS.last;
  if (liveFanoutSocket2 && liveFanoutSocket2 !== liveFanoutSocket1) liveFanoutSocket2.openNow();
  libLiveSpellingFanout.subscribe(liveFanoutB, (frame) => liveFanoutBFrames.push(String(frame.raw || '')));
  liveFanoutSocket2.deliver(JSON.stringify({
    identity: liveFanoutB, payload: 'live spelling output', kind: 'output'
  }));
  const attachedFanoutIncludesLiveSpelling = !!liveFanoutSocket2
    && liveFanoutSocket2.sent.includes('ws:attach:live-fanout549:wsfixture.echoargs')
    && liveFanoutAFrames.some((line) => line.indexOf('live spelling output') >= 0)
    && liveFanoutBFrames.some((line) => line.indexOf('live spelling output') >= 0);
  const attachedFanoutDebug = JSON.stringify({ sent: liveFanoutSocket2 && liveFanoutSocket2.sent,
    a: liveFanoutAFrames, b: liveFanoutBFrames });
  libLiveSpellingFanout.close();

  // Fan-out must preserve both page handlers without feeding the
  // same source frame twice into one runCommand collector. The
  // pending call starts on A after replay and watches the group's
  // latest B spelling; one attached frame reaches both entries.
  timers = [];
  const libRunCommandFanout = loadLibrary(FakeWS);
  const runFanoutA = 'ws:cmd:run-fanout549:wsfixture.echoargs?alpha';
  const runFanoutB = 'ws:cmd:run-fanout549:wsfixture.echoargs?beta';
  const runFanoutAFrames = [];
  const runFanoutBFrames = [];
  libRunCommandFanout.connect({ url: 'ws://127.0.0.1:9/ws' });
  const runFanoutSocket1 = FakeWS.last;
  runFanoutSocket1.openNow();
  libRunCommandFanout.subscribe(runFanoutA, (frame) => runFanoutAFrames.push(String(frame.raw || '')));
  libRunCommandFanout.subscribe(runFanoutB, (frame) => runFanoutBFrames.push(String(frame.raw || '')));
  runFanoutSocket1.close();
  const runFanoutRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (runFanoutRetry) runFanoutRetry.fn();
  const runFanoutSocket2 = FakeWS.last;
  if (runFanoutSocket2 && runFanoutSocket2 !== runFanoutSocket1) runFanoutSocket2.openNow();
  const runFanoutResult = libRunCommandFanout.runCommand('wsfixture.echoargs alpha', { identity: 'run-fanout549' });
  runFanoutSocket2.deliver(JSON.stringify({
    identity: runFanoutB, payload: 'one source frame', kind: 'output', run_id: 'run-fanout549-2'
  }));
  runFanoutSocket2.deliver(JSON.stringify({
    identity: runFanoutB, payload: "Command 'wsfixture.echoargs' finished - stream ended",
    kind: 'closing', run_id: 'run-fanout549-2'
  }));
  const runFanoutCollected = await runFanoutResult;
  const runCommandFanoutDeduplicatesCollection = !!runFanoutSocket2
    && runFanoutSocket2.sent.includes('ws:attach:run-fanout549:wsfixture.echoargs')
    && runFanoutCollected === 'one source frame'
    && runFanoutAFrames.filter((line) => line === 'one source frame').length === 1
    && runFanoutBFrames.filter((line) => line === 'one source frame').length === 1;
  const runCommandFanoutDebug = JSON.stringify({ sent: runFanoutSocket2 && runFanoutSocket2.sent,
    collected: runFanoutCollected, a: runFanoutAFrames, b: runFanoutBFrames });
  libRunCommandFanout.close();

  // A literal hash in a valid command name must survive the attach
  // used on reconnect. Attempt correlation moves to query metadata
  // for this spelling so the server does not mistake #42 for an id.
  timers = [];
  const libLiteralHashAttach = loadLibrary(FakeWS);
  const literalHashIdentity = 'ws:cmd:literal-hash549:wsfixture.echoargs#42?alpha';
  libLiteralHashAttach.connect({ url: 'ws://127.0.0.1:9/ws' });
  const literalHashSocket1 = FakeWS.last;
  literalHashSocket1.openNow();
  libLiteralHashAttach.subscribe(literalHashIdentity, () => {});
  literalHashSocket1.deliver(JSON.stringify({
    identity: literalHashIdentity, payload: 'literal hash run', kind: 'output', run_id: 'literal-hash549-1'
  }));
  literalHashSocket1.close();
  const literalHashRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (literalHashRetry) literalHashRetry.fn();
  const literalHashSocket2 = FakeWS.last;
  if (literalHashSocket2 && literalHashSocket2 !== literalHashSocket1) literalHashSocket2.openNow();
  const literalHashAttachForms = literalHashSocket2
    ? literalHashSocket2.sent.filter((item) => item.indexOf('ws:attach:literal-hash549:wsfixture.echoargs#42') === 0)
    : [];
  const literalHashAttachPreserved = literalHashAttachForms.length === 1
    && /^ws:attach:literal-hash549:wsfixture\.echoargs#42\?attach_attempt_id=[0-9]+$/.test(literalHashAttachForms[0]);
  const literalHashAttachDebug = JSON.stringify({ sent: literalHashSocket2 && literalHashSocket2.sent });
  libLiteralHashAttach.close();

  // Attempt parsing must preserve names containing line breaks too.
  timers = [];
  const libMultilineAttach = loadLibrary(FakeWS);
  const multilineIdentity = 'ws:cmd:multiline549:wsfixture.echoargs#literal\ncontinued?alpha';
  const multilineFrames = [];
  libMultilineAttach.connect({ url: 'ws://127.0.0.1:9/ws' });
  const multilineSocket1 = FakeWS.last;
  multilineSocket1.openNow();
  libMultilineAttach.subscribe(multilineIdentity,
    (frame) => multilineFrames.push(String(frame.raw || '')));
  multilineSocket1.deliver(JSON.stringify({ identity: multilineIdentity,
    payload: 'multiline standing', kind: 'output', run_id: 'multiline-1' }));
  multilineSocket1.close();
  const multilineRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (multilineRetry) multilineRetry.fn();
  const multilineSocket2 = FakeWS.last;
  if (multilineSocket2 && multilineSocket2 !== multilineSocket1) multilineSocket2.openNow();
  const multilineAttach = multilineSocket2 && multilineSocket2.sent.find((item) =>
    item.indexOf('ws:attach:multiline549:wsfixture.echoargs#literal\ncontinued?attach_attempt_id=') === 0);
  if (multilineAttach) multilineSocket2.deliver(JSON.stringify({ identity: multilineAttach,
    payload: 'Subscription refused: denied', kind: 'refusal' }));
  const multilineAttachRefusalRouted = !!multilineAttach
    && multilineFrames.some((line) => line.indexOf('Subscription refused: denied') >= 0);
  const multilineAttachDebug = JSON.stringify({ sent: multilineSocket2 && multilineSocket2.sent,
    frames: multilineFrames });
  libMultilineAttach.close();

  // Successful attaches have no acknowledgement, so repeated
  // restorations on one socket must replace their per-identity
  // refusal record instead of retaining every wire attempt.
  timers = [];
  const boundedAttachLoad = loadLibrary(FakeWS, true);
  const libBoundedAttachAttempts = boundedAttachLoad.library;
  const boundedAttachIdentity = 'ws:cmd:bounded-attempts549:wsfixture.echoargs?alpha';
  libBoundedAttachAttempts.connect({ url: 'ws://127.0.0.1:9/ws' });
  const boundedAttachSocket1 = FakeWS.last;
  boundedAttachSocket1.openNow();
  libBoundedAttachAttempts.subscribe(boundedAttachIdentity, () => {});
  boundedAttachSocket1.deliver(JSON.stringify({
    identity: boundedAttachIdentity, payload: 'standing run', kind: 'output', run_id: 'bounded-attempts549-1'
  }));
  boundedAttachSocket1.close();
  const boundedAttachRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (boundedAttachRetry) boundedAttachRetry.fn();
  const boundedAttachSocket2 = FakeWS.last;
  if (boundedAttachSocket2 && boundedAttachSocket2 !== boundedAttachSocket1) boundedAttachSocket2.openNow();
  for (let i = 0; i < 24; i++) {
    const replacement = 'ws:cmd:bounded-attempts549:wsfixture.echoargs?replacement' + i;
    libBoundedAttachAttempts.subscribe(replacement, () => {});
    libBoundedAttachAttempts.unsubscribe(replacement);
  }
  const boundedAttemptMap = boundedAttachLoad.nullMaps.find((candidate) =>
    Object.keys(candidate).some((key) => key.indexOf('ws:attach:bounded-attempts549:wsfixture.echoargs') === 0));
  const boundedAttachRecordCount = boundedAttemptMap ? Object.keys(boundedAttemptMap).length : -1;
  const attachAttemptRecordsBounded = !!boundedAttachSocket2 && boundedAttachRecordCount === 1;
  const attachAttemptRecordsBoundedDebug = JSON.stringify({
    count: boundedAttachRecordCount,
    sent: boundedAttachSocket2 && boundedAttachSocket2.sent.filter((item) =>
      item.indexOf('ws:attach:bounded-attempts549:wsfixture.echoargs') === 0)
  });
  libBoundedAttachAttempts.close();
  boundedAttachLoad.restoreCreate();

  // A successful ordinary attach has no acknowledgement. A later
  // restoration attach to the same id must own its refusal record.
  timers = [];
  const libAttachAttemptReplacement = loadLibrary(FakeWS);
  const attemptPrevious = 'ws:cmd:attempt-record549:wsfixture.echoargs?alpha';
  const attemptReplacement = 'ws:cmd:attempt-record549:wsfixture.echoargs?beta';
  libAttachAttemptReplacement.connect({ url: 'ws://127.0.0.1:9/ws' });
  const attemptSocket1 = FakeWS.last;
  attemptSocket1.openNow();
  libAttachAttemptReplacement.subscribe(attemptPrevious, () => {});
  attemptSocket1.deliver(JSON.stringify({ identity: attemptPrevious, payload: 'old run', kind: 'output' }));
  attemptSocket1.close();
  const attemptRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (attemptRetry) attemptRetry.fn();
  const attemptSocket2 = FakeWS.last;
  if (attemptSocket2 && attemptSocket2 !== attemptSocket1) attemptSocket2.openNow();
  libAttachAttemptReplacement.subscribe(attemptReplacement, () => {});
  libAttachAttemptReplacement.unsubscribe(attemptReplacement);
  const attemptAttach = 'ws:attach:attempt-record549:wsfixture.echoargs';
  const attemptForms = attemptSocket2.sent.filter((item) => item.indexOf(attemptAttach) === 0);
  const restorationAttempt = attemptForms[1];
  attemptSocket2.deliver(JSON.stringify({ identity: attemptForms[0],
    payload: "Subscription refused: the attach for 'attempt-record549' found no standing run",
    kind: 'refusal' }));
  attemptSocket2.deliver(JSON.stringify({ identity: restorationAttempt,
    payload: "Subscription refused: the attach for 'attempt-record549' found no standing run",
    kind: 'refusal' }));
  const laterAttachOwnsRefusal = !!attemptSocket2
    && attemptForms.length === 2 && attemptForms[0] !== attemptForms[1]
    && sentDeclarationCount(attemptSocket2.sent, attemptPrevious) === 1;
  const laterAttachDebug = JSON.stringify({ sent: attemptSocket2 && attemptSocket2.sent });
  libAttachAttemptReplacement.close();

  // Once the fallback target is withdrawn and declared afresh,
  // a delayed refusal for its old restoration attach cannot grant
  // that new declaration fallback authority.
  timers = [];
  const libWithdrawnAttachTarget = loadLibrary(FakeWS);
  const withdrawnAttachTarget = 'ws:cmd:withdrawn-attach549:wsfixture.echoargs?alpha';
  const withdrawnAttachReplacement = 'ws:cmd:withdrawn-attach549:wsfixture.echoargs?beta';
  const withdrawnAttachTargetFrames = [];
  libWithdrawnAttachTarget.connect({ url: 'ws://127.0.0.1:9/ws' });
  const withdrawnAttachSocket = FakeWS.last;
  withdrawnAttachSocket.openNow();
  libWithdrawnAttachTarget.subscribe(withdrawnAttachTarget,
    (frame) => withdrawnAttachTargetFrames.push(String(frame.raw || '')));
  withdrawnAttachSocket.deliver(JSON.stringify({ identity: withdrawnAttachTarget, payload: 'old run', kind: 'output' }));
  libWithdrawnAttachTarget.subscribe(withdrawnAttachReplacement, () => {});
  libWithdrawnAttachTarget.unsubscribe(withdrawnAttachReplacement);
  const withdrawnAttachIdentity = 'ws:attach:withdrawn-attach549:wsfixture.echoargs';
  libWithdrawnAttachTarget.unsubscribe(withdrawnAttachTarget);
  libWithdrawnAttachTarget.subscribe(withdrawnAttachTarget, () => {});
  const withdrawnTargetDeclarationsBeforeRefusal = withdrawnAttachSocket.sent
    .filter((item) => item === withdrawnAttachTarget).length;
  withdrawnAttachSocket.deliver(JSON.stringify({ identity: withdrawnAttachIdentity,
    payload: "Subscription refused: the attach for 'withdrawn-attach549' found no standing run",
    kind: 'refusal' }));
  const withdrawnTargetDeclarationsAfterRefusal = withdrawnAttachSocket.sent
    .filter((item) => item === withdrawnAttachTarget).length;
  const withdrawnTargetLosesOldFallbackAuthority = withdrawnTargetDeclarationsAfterRefusal
    === withdrawnTargetDeclarationsBeforeRefusal;
  withdrawnAttachSocket.deliver(JSON.stringify({ identity: withdrawnAttachTarget,
    payload: 'fresh declaration output', kind: 'output', run_id: 'fresh-attach-target-run' }));
  const withdrawnTargetReceivesAfterOldRefusal = withdrawnAttachTargetFrames
    .some((line) => line.indexOf('fresh declaration output') >= 0);
  const withdrawnTargetDebug = JSON.stringify({ sent: withdrawnAttachSocket.sent });
  libWithdrawnAttachTarget.close();

  // An attach refusal can arrive after a newer spelling has
  // already been sent on the successor. It must not use the
  // older attached spelling to replace that newer request.
  timers = [];
  const libAttachRace = loadLibrary(FakeWS);
  const attachRaceOld = 'ws:cmd:attach-race549:wsfixture.echoargs?alpha';
  const attachRaceWithdrawn = 'ws:cmd:attach-race549:wsfixture.echoargs?beta';
  const attachRaceNewer = 'ws:cmd:attach-race549:wsfixture.echoargs?gamma';
  libAttachRace.connect({ url: 'ws://127.0.0.1:9/ws' });
  const attachRaceFirst = FakeWS.last;
  attachRaceFirst.openNow();
  libAttachRace.subscribe(attachRaceOld, () => {});
  attachRaceFirst.deliver(JSON.stringify({
    identity: attachRaceOld, payload: 'old run started', kind: 'output'
  }));
  libAttachRace.subscribe(attachRaceWithdrawn, () => {});
  attachRaceFirst.close();
  libAttachRace.unsubscribe(attachRaceWithdrawn);
  const attachRaceRetry = timers.find((timer) => !timer.cleared && timer.delay === 1000);
  if (attachRaceRetry) attachRaceRetry.fn();
  const attachRaceSuccessor = FakeWS.last;
  if (attachRaceSuccessor && attachRaceSuccessor !== attachRaceFirst) attachRaceSuccessor.openNow();
  const attachRaceAttach = 'ws:attach:attach-race549:wsfixture.echoargs';
  libAttachRace.subscribe(attachRaceNewer, () => {});
  const attachRaceNewerAt = attachRaceSuccessor.sent.indexOf(attachRaceNewer);
  attachRaceSuccessor.deliver(JSON.stringify({
    identity: attachRaceAttach,
    payload: "Subscription refused: the attach for 'attach-race549' found no standing run",
    kind: 'refusal'
  }));
  const attachRefusalDoesNotRestoreOlderOverNewer = !!attachRaceSuccessor
    && attachRaceSuccessor.sent.includes(attachRaceAttach)
    && attachRaceNewerAt >= 0
    && attachRaceSuccessor.sent.filter((item) => item === attachRaceOld).length === 0;
  libAttachRace.close();

  timers = [];
  const libV = loadLibrary(FakeWS);
  const acceptedReplacementOld = 'ws:cmd:accepted-replacement549:wsfixture.echoargs?alpha';
  const acceptedReplacementNew = 'ws:cmd:accepted-replacement549:wsfixture.echoargs?beta';
  libV.connect({ url: 'ws://127.0.0.1:9/ws' });
  const acceptedReplacementFirst = FakeWS.last;
  acceptedReplacementFirst.openNow();
  libV.subscribe(acceptedReplacementOld, () => {});
  acceptedReplacementFirst.deliver(JSON.stringify({
    identity: acceptedReplacementOld, payload: 'old run started', kind: 'output'
  }));
  libV.subscribe(acceptedReplacementNew, () => {});
  acceptedReplacementFirst.deliver(JSON.stringify({
    identity: acceptedReplacementNew, payload: 'new run started', kind: 'output'
  }));
  libV.close();
  libV.unsubscribe(acceptedReplacementNew);
  libV.connect({ url: 'ws://127.0.0.1:9/ws' });
  const acceptedReplacementSuccessor = FakeWS.last;
  if (acceptedReplacementSuccessor !== acceptedReplacementFirst) acceptedReplacementSuccessor.openNow();
  const withdrawnReplacementConfirmedPreservesRetirement = !!acceptedReplacementSuccessor
    && acceptedReplacementSuccessor.sent.filter((item) => item === acceptedReplacementOld).length === 0
    && acceptedReplacementSuccessor.sent.filter((item) => item === acceptedReplacementNew).length === 0;
  libV.close();

  timers = [];
  const libH = loadLibrary(FakeWS);
  const lateCloseStates = [];
  libH.onstate((state) => lateCloseStates.push(state));
  libH.connect({ url: 'ws://127.0.0.1:9/ws' });
  const staleH1 = FakeWS.last;
  staleH1.openNow();
  const originalFakeClose = FakeWS.prototype.close;
  FakeWS.prototype.close = function () { this.readyState = 3; };
  staleH1._fire('error', new Error('staged close without terminal event'));
  libH.close();
  globalThis.WebSocket = class ConstructorFailureWS {
    constructor() { throw new Error('staged successor construction failure'); }
  };
  libH.connect({ url: 'ws://127.0.0.1:9/ws' });
  staleH1._fire('close', {});
  lateCloseReconnectArmed = timers.some((timer) => !timer.cleared && timer.delay === 1000);
  const lateCloseTimerDelays = timers.filter((timer) => !timer.cleared).map((timer) => timer.delay);
  FakeWS.prototype.close = originalFakeClose;
  globalThis.WebSocket = FakeWS;
  libH.close();
  obs('phaseD', { staleListenerSendCount, reconnectListenerSendCount, staleResubscribeSendCount,
    reconnectListenerInputAccepted, reconnectListenerInputSentBeforeReplay,
    staleExistingSubscribeSendCount, staleListenerOldSocketSendCount, staleResubscribeOldSocketSendCount,
    staleListenerInputAccepted, staleListenerInputOldSocketCount,
    staleListenerRetryAccepted, staleListenerRetrySentCount,
    staleExistingInputAccepted, staleExistingInputOldSocketCount,
    staleExistingOldSocketSendCount, explicitReconnectReplayCount, staleNamedResubscribePreservesIntent,
    deduplicatedAttachCount, deduplicatedInputAccepted, deduplicatedInputAfterAttach,
    deduplicatedRevivalDeclarationCount, deduplicatedRevivalAttachCount,
    staleRestartDeclarationCount, staleRestartAttachCount, staleRestartOldSocketDeclarationCount,
    staleNamedOldIdentityCount, staleNamedAttachCount, staleNamedOldUnsubscribeCount,
    staleNamedOldSent, staleNamedSuccessorSent,
    synchronousOpenCloseOldDeclarationCount, synchronousOpenCloseSuccessorDeclarationCount,
    withdrawnReplacementUncertainRestoresPrevious,
    openReplacementWithdrawalRestoresPrevious: openReplacementRestoresPrevious,
    legacyRefusalRestoresPrevious,
    ordinaryAttachRefusalPreservesEndedState,
    oldRunDelayedDidNotConfirm,
    oldRunBRemainsAfterAWithdrawal,
    unseenOldRunKeepsB,
    restoreRefusalTargetsLiveEntry,
    restoreRefusalTargetDebug,
    restoredAttachReceivesOutputAndClose,
    restoredAttachFanoutDebug,
    attachedFanoutIncludesLiveSpelling,
    attachedFanoutDebug,
    runCommandFanoutDeduplicatesCollection,
    runCommandFanoutDebug,
    literalHashAttachPreserved,
    literalHashAttachDebug,
    multilineAttachRefusalRouted,
    multilineAttachDebug,
    attachAttemptRecordsBounded,
    attachAttemptRecordsBoundedDebug,
    laterAttachOwnsRefusal,
    laterAttachDebug,
    withdrawnTargetLosesOldFallbackAuthority,
    withdrawnTargetReceivesAfterOldRefusal,
    withdrawnTargetDebug,
    attachRefusalDoesNotRestoreOlderOverNewer,
    withdrawnReplacementConfirmedPreservesRetirement,
    staleNamedRecoveryUsesDeclarationOrder,
    openCallbackPreservesDeclarationOrder,
    sharedHoldWithdrawalRevivesSibling,
    reconnectedNamedResubscribePreservesIntent,
    openingReplayWithdrawalAvoidsLeave,
    reentrantCloseRetryArmed, lateCloseReconnectArmed, lateCloseTimerDelays, lateCloseStates });
  libF.close();
  Date.now = realNow;
  globalThis.setInterval = realSetInterval;
  globalThis.clearInterval = realClearInterval;
  globalThis.setTimeout = realSetTimeout;
  globalThis.clearTimeout = realClearTimeout;
  process.exit(0);
})().catch((err) => {
  process.stderr.write('driver error: ' + String(err && err.stack || err) + '\n');
  process.exitCode = 1;
});
