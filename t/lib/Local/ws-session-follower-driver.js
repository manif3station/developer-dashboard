// ws-session-follower-driver.js - issue 545 replacement
// follower driver (t/1172).
//
// Loads the served /js/websocket.js library into Node and
// drives D2WS.runCommand against the real WebSocket server the
// Perl wrapper started - real server, real bridge, real
// frames, so the pins judge behaviour and name no protocol
// field a fix might add. Each scenario stands on its own
// session, presented with a forwarded-for claim so the gate
// admits it on loopback, and ends that session by removing
// its store file exactly as logout leaves the store.
// Observations print as OBS {json} lines; the wrapper asserts.
//
// Usage: node ws-session-follower-driver.js <config-json-file>
'use strict';

const fs = require('fs');
const net = require('net');
const crypto = require('crypto');
const path = require('path');

const cfg = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const source = fs.readFileSync(cfg.lib, 'utf8');

function obs(obj) {
  process.stdout.write('OBS ' + JSON.stringify(obj) + '\n');
}
function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
async function waitFor(condition, boundMs) {
  const deadline = Date.now() + boundMs;
  while (Date.now() < deadline) {
    if (condition()) return true;
    await sleep(100);
  }
  return !!condition();
}
function marker(name) {
  return path.join(cfg.markers, name);
}
function settle(promise) {
  const rec = { settles: 0, resolved: null, rejected: null };
  const done = Promise.resolve(promise).then(
    (v) => { rec.settles += 1; rec.resolved = v; },
    (e) => {
      rec.settles += 1;
      rec.rejected = {
        kind: e && e.kind != null ? String(e.kind) : null,
        message: e && e.message ? String(e.message) : String(e),
      };
    }
  );
  return { rec, done };
}
async function awaitSettle(call, boundMs) {
  await Promise.race([call.done, sleep(boundMs)]);
  return call.rec.settles > 0;
}

// A minimal RFC 6455 client carrying one scenario's cookie and
// a forwarded-for claim at the handshake, recording every text
// frame the server sends before the library reads it.
function transportFor(scenario, frames) {
  return class SessionWS {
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
          'X-Forwarded-For: 203.0.113.7\r\n' +
          'Cookie: ' + scenario.cookie + '\r\n\r\n'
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
            if (this.onerror) this.onerror(new Error('handshake refused'));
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
        if (opcode === 8) { this.close(); return; }
        if (opcode === 9 || opcode === 10) continue;
        this._frag.push(payload);
        if (fin) {
          const whole = Buffer.concat(this._frag).toString('utf8');
          this._frag = [];
          frames.push(whole);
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
  };
}

const PAGE = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };
function freshLib(scenario, frames) {
  globalThis.window = globalThis;
  globalThis.location = PAGE;
  globalThis.WebSocket = transportFor(scenario, frames);
  delete globalThis.D2WS;
  (0, eval)(source);
  const lib = globalThis.D2WS;
  lib.connect({ url: cfg.url });
  return lib;
}
function endSession(scenario) {
  try { fs.unlinkSync(scenario.sessionFile); } catch (err) {}
  return !fs.existsSync(scenario.sessionFile);
}

async function main() {
  // The defect: a silent replacement. The first call watches
  // the replacement, the server moves its subscription to the
  // replacement run, no output ever promotes it, and logout
  // then refuses only the replacement identity.
  {
    const sc = cfg.scenarios.silent;
    const frames = [];
    const lib = freshLib(sc, frames);
    const a = settle(lib.runCommand('wsfixture.hold firstsilent', { identity: 'follower1' }));
    const firstStood = await waitFor(() => fs.existsSync(marker('started-firstsilent')), 10000);
    const b = settle(lib.runCommand('wsfixture.hold silentsecond', { identity: 'follower1' }));
    const secondStood = await waitFor(() => fs.existsSync(marker('started-silentsecond')), 10000);
    // The route that spawned the replacement moves the held
    // subscription in the same synchronous pass; a short
    // settle keeps the logout clear of that pass.
    await sleep(600);
    const silent = !frames.some((f) => f.indexOf('silentsecond') >= 0);
    const ended = endSession(sc);
    const bSettled = await awaitSettle(b, 10000);
    const aSettled = await awaitSettle(a, 4000);
    obs({ check: 'silent_follower', firstStood, secondStood, silent, ended,
      aSettled, aRejected: a.rec.rejected, aResolved: a.rec.resolved,
      bSettled, bRejected: b.rec.rejected });
    lib.close();
  }

  // Control: a replacement that emits output promotes the
  // first call onto it, and logout rejects both.
  {
    const sc = cfg.scenarios.promoted;
    const frames = [];
    const lib = freshLib(sc, frames);
    const a = settle(lib.runCommand('wsfixture.hold firstloud', { identity: 'follower2' }));
    await waitFor(() => fs.existsSync(marker('started-firstloud')), 10000);
    const b = settle(lib.runCommand('wsfixture.hold loudsecond', { identity: 'follower2' }));
    const promoted = await waitFor(
      () => frames.some((f) => f.indexOf('ready loudsecond') >= 0), 10000);
    const ended = endSession(sc);
    const bSettled = await awaitSettle(b, 10000);
    const aSettled = await awaitSettle(a, 4000);
    obs({ check: 'promoted_follower', promoted, ended,
      aSettled, aRejected: a.rec.rejected,
      bSettled, bRejected: b.rec.rejected });
    lib.close();
  }

  // Control: an ordinary declaration refusal is non-terminal.
  // Removing the fixture executable after the first producer
  // stands makes the replacement creation refuse while the
  // server preserves the first run, which then completes.
  {
    const sc = cfg.scenarios.declaration;
    const frames = [];
    const lib = freshLib(sc, frames);
    const a = settle(lib.runCommand('wsfixture.refusehold firstref', { identity: 'follower3' }));
    const stood = await waitFor(
      () => frames.some((f) => f.indexOf('ready firstref') >= 0), 10000);
    let removed = false;
    if (stood) {
      try { fs.unlinkSync(cfg.refuseFixture); } catch (err) {}
      removed = !fs.existsSync(cfg.refuseFixture);
    }
    const b = settle(lib.runCommand('wsfixture.refusehold secondref', { identity: 'follower3' }));
    const bSettled = await awaitSettle(b, 10000);
    const aPendingAfterRefusal = a.rec.settles === 0;
    fs.writeFileSync(marker('release-firstref'), 'go\n');
    const aSettled = await awaitSettle(a, 15000);
    obs({ check: 'declaration_refusal', stood, removed,
      aPendingAfterRefusal, aSettled, aResolved: a.rec.resolved,
      aRejected: a.rec.rejected, bSettled, bRejected: b.rec.rejected });
    lib.close();
  }

  // CodeRabbit architecture finding: a send refusal must not
  // adjudicate whether a replacement declaration succeeded.
  // The silent replacement is accepted while the session stands;
  // the session then ends and a send to that replacement is
  // refused at the send, before the revocation sweep. That
  // refusal carries refusal_kind send and no session-ended
  // marker today, and the watch treats any refusal as a
  // declaration failure: it drops itself and rolls the pointer
  // back, so the later sweep notice naming the replacement
  // never reaches the follower. Attempts repeat only where the
  // sweep wins the race, judged from the wire order itself, so
  // the pin never passes on the other ordering.
  {
    let record = null;
    for (let attempt = 1; attempt <= 5 && !record; attempt++) {
      const sc = cfg.scenarios['rollback' + attempt];
      const frames = [];
      const lib = freshLib(sc, frames);
      const identity = 'follower5' + attempt;
      const first = 'firstrollback' + attempt;
      const second = 'silentrollback' + attempt;
      const a = settle(lib.runCommand('wsfixture.hold ' + first, { identity }));
      const firstStood = await waitFor(() => fs.existsSync(marker('started-' + first)), 10000);
      const b = settle(lib.runCommand('wsfixture.hold ' + second, { identity }));
      const secondStood = await waitFor(() => fs.existsSync(marker('started-' + second)), 10000);
      await sleep(600);
      const silent = !frames.some((f) => f.indexOf(second) >= 0);
      const ended = endSession(sc);
      const sent = lib.send(
        'ws:cmd:' + identity + ':wsfixture.hold?' + second, 'hello');
      const bSettled = await awaitSettle(b, 10000);
      const aSettled = await awaitSettle(a, 4000);
      const envelopes = frames.map((f) => {
        try { return JSON.parse(f); } catch (err) { return null; }
      }).filter(Boolean);
      const sendAt = envelopes.findIndex(
        (e) => e.kind === 'refusal' && e.refusal_kind === 'send');
      const sweepAt = envelopes.findIndex((e) => e.session_ended);
      const sendBeforeSweep = sent && sendAt >= 0
        && (sweepAt < 0 || sendAt < sweepAt);
      if (sendBeforeSweep || attempt === 5) {
        record = { check: 'send_refusal_rollback', attempt, firstStood,
          secondStood, silent, ended, sent, sendAt, sweepAt,
          sendBeforeSweep, aSettled, aRejected: a.rec.rejected,
          aResolved: a.rec.resolved, bSettled, bRejected: b.rec.rejected };
      }
      lib.close();
    }
    obs(record);
  }

  // Control: a call carrying its own timeout still settles on
  // it, so the follower pins judge the no-timeout road only.
  {
    const sc = cfg.scenarios.timeout;
    const frames = [];
    const lib = freshLib(sc, frames);
    const a = settle(lib.runCommand('wsfixture.hold timeouttag',
      { identity: 'follower4', timeoutMs: 1200 }));
    const aSettled = await awaitSettle(a, 10000);
    obs({ check: 'timeout_call', aSettled, aRejected: a.rec.rejected });
    lib.close();
  }

  // PR 558 trivial: the invalid-session send branch must
  // address the held identity whole, spaces included, as
  // the normal held-send resolver does - not its first token.
  // Held is the claim, so the send refusal must land before
  // the revocation sweep detaches the subscription: after the
  // sweep the call is already settled by the terminal refusal
  // and a send denial is ignored by design. Attempts repeat
  // only where the sweep wins, judged from the wire order
  // (build 1108: Windows sweep won, first token; 1095 passed).
  {
    let record = null;
    for (let attempt = 1; attempt <= 5 && !record; attempt++) {
      const sc = cfg.scenarios['spaced' + attempt];
      const frames = [];
      const lib = freshLib(sc, frames);
      const tag = 'spacestag' + attempt;
      const full = 'ws:cmd:spaced' + attempt
        + ':wsfixture.hold?' + tag + ' extra words';
      settle(lib.runCommand('wsfixture.hold ' + tag + ' extra words',
        { identity: 'spaced' + attempt }));
      const stood = await waitFor(() => fs.existsSync(marker('started-' + tag)), 10000);
      await sleep(300);
      const ended = endSession(sc);
      const sent = lib.send(full, 'hello');
      await sleep(1500);
      const envelopes = frames.map((f) => {
        try { return JSON.parse(f); } catch (err) { return null; }
      }).filter(Boolean);
      const sendAt = envelopes.findIndex(
        (e) => e.kind === 'refusal' && e.refusal_kind === 'send');
      const sweepAt = envelopes.findIndex((e) => e.session_ended);
      const sendBeforeSweep = sent && sendAt >= 0
        && (sweepAt < 0 || sendAt < sweepAt);
      if (sendBeforeSweep || attempt === 5) {
        const refusal = sendAt >= 0 ? envelopes[sendAt] : null;
        record = { check: 'spaced_identity', attempt, stood, ended, sent,
          full, sendAt, sweepAt, sendBeforeSweep,
          refusalIdentity: refusal ? refusal.identity : null,
          refusalPayload: refusal ? refusal.payload : null };
      }
      lib.close();
    }
    obs(record);
  }

  obs({ check: 'done' });
}

main().then(() => process.exit(0), (err) => {
  process.stderr.write(String(err && err.stack || err) + '\n');
  process.exit(1);
});
