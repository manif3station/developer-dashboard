// ws-error-settle-driver.js - issue 458 pins driver.
// Drives the served bridge library in Node over a scripted
// fake transport whose event signature each phase chooses:
// a refused connect that delivers its error event and never
// its close event, the healthy error-then-close, a late
// close after the error, a close followed by a late error,
// a mid-call error with no close, and a live endpoint.
// Each phase loads a fresh copy of the library, records the
// transport's own event deliveries as the premise, and
// reports how a pending runCommand call settles.
// Usage: node ws-error-settle-driver.js <library-file>
'use strict';
const fs = require('fs');
const source = fs.readFileSync(process.argv[2], 'utf8');
function obs(name, value) { process.stdout.write('OBS ' + name + ' ' + JSON.stringify(value) + '\n'); }
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }
// A bounded wait for an expected condition, polled: the
// phases that observe chained events (a settlement, a
// reconnect construction) wait for the event itself, not
// for a fixed interval after which it is assumed - a
// stalled event loop delays the event and the wait
// together, where a fixed sleep would record too early
// and fail on correct behaviour.
async function waitFor(cond, bound) {
  const t0 = Date.now();
  while (!cond()) {
    if (Date.now() - t0 > bound) return false;
    await sleep(10);
  }
  return true;
}

const HTTP_PAGE = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1:7890', href: 'http://127.0.0.1:7890/' };

// A scripted transport. The script is a list of per-
// construction behaviours; construction n runs behaviour
// min(n, last). A behaviour is a list of steps:
//   ['open', ms]        deliver onopen after ms
//   ['error', ms]       deliver onerror after ms
//   ['close', ms]       deliver onclose after ms
//   ['answer', ms]      after ms, answer the first sent
//                       frame with one output frame and
//                       one closing frame on its identity
//   ['answerError', ms] after ms, answer the first sent
//                       frame with one output frame, then
//                       deliver onerror 40 ms later
// close() is the library's own call: it is recorded, and
// delivers onclose only when the behaviour says
// ['closeOnCall', ms].
function makeTransport(behaviours) {
  const stats = { constructions: 0, errorDelivered: 0, closeDelivered: 0, closeCalled: 0 };
  class ScriptedWS {
    constructor(url) {
      const idx = Math.min(stats.constructions, behaviours.length - 1);
      stats.constructions += 1;
      ScriptedWS.last = this;
      this.readyState = 0;
      this.sent = [];
      const steps = behaviours[idx];
      for (const [kind, ms] of steps) {
        if (kind === 'closeOnCall') { this._closeOnCall = ms; continue; }
        setTimeout(() => this._step(kind), ms);
      }
    }
    _step(kind) {
      if (kind === 'open') {
        this.readyState = 1;
        if (this.onopen) this.onopen();
      } else if (kind === 'error') {
        stats.errorDelivered += 1;
        if (this.onerror) this.onerror(new Error('connect refused'));
      } else if (kind === 'close') {
        this.readyState = 3;
        stats.closeDelivered += 1;
        if (this.onclose) this.onclose();
      } else if (kind === 'answer' || kind === 'answerError' || kind === 'answerOutput') {
        const identity = this.sent[0];
        if (identity == null) return;
        const frame = (k, payload) => JSON.stringify({ identity, kind: k, payload });
        if (this.onmessage) {
          this.onmessage({ data: frame('output', 'alpha one') });
          if (kind === 'answer') {
            this.onmessage({ data: frame('closing', "Command 'runfix.live' finished - stream ended") });
          }
        }
        if (kind === 'answerError') {
          setTimeout(() => this._step('error'), 40);
        }
      }
    }
    send(data) { this.sent.push(String(data)); }
    deliverFrame(obj) {
      if (this.onmessage) this.onmessage({ data: JSON.stringify(obj) });
    }
    deliverClosing() {
      const identity = this.sent[0];
      if (identity == null || !this.onmessage) return;
      this.onmessage({ data: JSON.stringify({ identity, kind: 'closing', payload: "Command 'runfix.live' finished - stream ended" }) });
    }
    close() {
      stats.closeCalled += 1;
      if (this._closeOnCall != null) {
        const ms = this._closeOnCall;
        setTimeout(() => this._step('close'), ms);
      }
    }
  }
  return { ScriptedWS, stats };
}

// Phases share one process and one global transport slot,
// so the standing instance is explicitly closed before the
// next loads (issue 549): its reconnect timer and five
// second close watchdog would otherwise fire inside a
// later phase and construct through that phase's transport,
// polluting its construction counts. An explicit close
// cancels the reconnect and invalidates the watchdog
// session; every phase has already reported by then.
let standingLib = null;
function loadLibrary(transport) {
  if (standingLib) { try { standingLib.close(); } catch (err) {} }
  globalThis.window = globalThis;
  globalThis.location = HTTP_PAGE;
  globalThis.WebSocket = transport;
  delete globalThis.D2WS;
  (0, eval)(source);
  standingLib = globalThis.D2WS;
  return standingLib;
}

function watch(lib, command, options) {
  const rec = { settleCount: 0, kind: null, output: null, resolved: false };
  const p = lib.runCommand(command, options || {});
  p.then(
    (value) => { rec.settleCount += 1; rec.resolved = true; rec.output = value; },
    (err) => {
      rec.settleCount += 1;
      rec.kind = err && err.kind;
      rec.output = err && err.output;
    }
  );
  return rec;
}

(async () => {
  // Phase A (pin 1): a refused connect delivers its error
  // and never its close. Premise: the transport's own
  // counters show the error delivered and no close inside
  // the whole window.
  {
    const { ScriptedWS, stats } = makeTransport([[['error', 30]]]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    const rec = watch(lib, 'runfix.dead');
    await waitFor(() => rec.settleCount >= 1, 2500);
    await sleep(150);
    obs('phaseA', {
      premiseError: stats.errorDelivered === 1,
      premiseNoClose: stats.closeDelivered === 0,
      closeCalledByLibrary: stats.closeCalled >= 1,
      settled: rec.settleCount >= 1,
      settleCount: rec.settleCount,
      kind: rec.kind,
      output: rec.output,
      closeStates: states.filter((s) => s === 'close').length,
      reconnectingStates: states.filter((s) => s === 'reconnecting').length,
    });
  }

  // Phase E (pin 5): on the SAME instance as phase A, a
  // fresh call whose endpoint is live completes normally.
  // The transport class is per-phase here, so this phase
  // loads its own library on a two-construction script:
  // the first construction is phase A's dead endpoint,
  // the second is live. The no-wedge claim is that the
  // instance is left in a state where a later call runs.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['error', 30]],
      [['open', 20], ['answer', 60]],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const first = watch(lib, 'runfix.dead');
    await waitFor(() => first.settleCount >= 1, 2000);
    const firstSettled = first.settleCount >= 1;
    const second = watch(lib, 'runfix.live');
    await waitFor(() => second.settleCount >= 1, 2500);
    await sleep(100);
    obs('phaseE', {
      firstSettled,
      firstKind: first.kind,
      secondResolved: second.resolved === true,
      secondOutput: second.output,
      constructions: stats.constructions,
    });
  }

  // Phase B (pin 2): the healthy signature - error, then
  // the close the library's own close() call delivers.
  // The reconnect the close arms constructs a second
  // socket, which this script leaves hanging, so the
  // arming is observed as a construction and nothing else.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['error', 30], ['closeOnCall', 10]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    const rec = watch(lib, 'runfix.dead');
    await waitFor(() => stats.constructions >= 2, 3000);
    await sleep(150);
    obs('phaseB', {
      premiseError: stats.errorDelivered === 1,
      premiseClose: stats.closeDelivered === 1,
      settled: rec.settleCount >= 1,
      settleCount: rec.settleCount,
      kind: rec.kind,
      output: rec.output,
      closeStates: states.filter((s) => s === 'close').length,
      reconnectingStates: states.filter((s) => s === 'reconnecting').length,
      constructions: stats.constructions,
    });
  }

  // Phase C (pin 3, error then a late close): the error
  // delivers first; the driver then delivers a close of
  // its own at 400 ms, recording the settlement count in
  // the same callback an instant before the close is
  // delivered - the order of events is judged directly,
  // never by elapsed time, so a stalled event loop
  // cannot fail the assertion on correct behaviour. The
  // delivery must not repeat; the close still arms the
  // reconnect (a second, hanging construction).
  {
    const { ScriptedWS, stats } = makeTransport([
      [['error', 30]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    const rec = watch(lib, 'runfix.dead');
    const first = ScriptedWS.last;
    let settleCountAtClose = 0;
    setTimeout(() => {
      settleCountAtClose = rec.settleCount;
      first._step('close');
    }, 400);
    await waitFor(() => stats.constructions >= 2, 3500);
    await sleep(150);
    obs('phaseC', {
      premiseError: stats.errorDelivered === 1,
      premiseClose: stats.closeDelivered === 1,
      settleCount: rec.settleCount,
      kind: rec.kind,
      settledBeforeClose: settleCountAtClose >= 1,
      closeStates: states.filter((s) => s === 'close').length,
      constructions: stats.constructions,
    });
  }

  // Phase D (pin 3, close then a late error): the close
  // delivers first and settles the call; the error that
  // follows on the same socket must deliver nothing.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['close', 30], ['error', 300]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    const rec = watch(lib, 'runfix.dead');
    await waitFor(() => stats.constructions >= 2, 3000);
    await sleep(150);
    obs('phaseD', {
      premiseClose: stats.closeDelivered === 1,
      premiseError: stats.errorDelivered === 1,
      settleCount: rec.settleCount,
      kind: rec.kind,
      closeStates: states.filter((s) => s === 'close').length,
      constructions: stats.constructions,
    });
  }

  // Phase F (pin 4): a call that collected output, then
  // the socket errors mid-call and no close ever comes.
  // The rejection carries the output collected before the
  // failure.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['open', 20], ['answerError', 60]],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const rec = watch(lib, 'runfix.live');
    await waitFor(() => rec.settleCount >= 1, 2500);
    await sleep(100);
    obs('phaseF', {
      premiseError: stats.errorDelivered === 1,
      premiseNoClose: stats.closeDelivered === 0,
      settled: rec.settleCount >= 1,
      settleCount: rec.settleCount,
      kind: rec.kind,
      output: rec.output,
    });
  }

  // Phase G (the stale-socket close): socket A errors and
  // its error arm detaches it; a fresh connect constructs
  // socket B, which opens; only then does A's own close
  // event arrive. The close belongs to an obsolete socket:
  // it must publish nothing - in particular no
  // 'reconnecting' while B stands open - and a state
  // handler registering afterwards must be replayed the
  // standing state, 'open', not the stale socket's.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['error', 30]],
      [['open', 20]],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    const rec = watch(lib, 'runfix.dead');
    const socketA = ScriptedWS.last;
    await sleep(150);
    const settledByErrorArm = rec.settleCount === 1 && rec.kind === 'connection';
    lib.connect({});
    const socketB = ScriptedWS.last;
    await sleep(150);
    const statesBeforeStaleClose = states.slice();
    socketA._step('close');
    await sleep(80);
    let replayed = null;
    lib.onstate((s) => { if (replayed == null) replayed = String(s); });
    await sleep(30);
    obs('phaseG', {
      premiseTwoSockets: stats.constructions === 2 && socketA !== socketB,
      settledByErrorArm,
      statesBeforeStaleClose,
      statesAfterStaleClose: states.slice(),
      reconnectingFromStaleClose:
        states.filter((s) => s === 'reconnecting').length >
        statesBeforeStaleClose.filter((s) => s === 'reconnecting').length,
      replayedAfterStaleClose: replayed,
      constructions: stats.constructions,
    });
  }

  // Phase H (the retired socket's first error): socket A
  // opens; the page closes the library, retiring A with
  // its transport's close never answered; the page
  // reconnects and socket B opens; a call on B collects
  // output and stands pending; only then does A deliver
  // its first terminal event, an error. The retired
  // socket's error must settle nothing on B: the call
  // stays pending, no close state is published against
  // B's standing connection, and B's own closing frame
  // then completes the call with its output.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['open', 20]],
      [['open', 20], ['answerOutput', 400]],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    lib.connect({});
    const socketA = ScriptedWS.last;
    await sleep(120);
    lib.close();
    lib.connect({});
    const socketB = ScriptedWS.last;
    await sleep(120);
    const rec = watch(lib, 'runfix.live');
    await sleep(500); // B's output has arrived; no closing yet.
    const pendingBefore = rec.settleCount === 0;
    const closeStatesBefore = states.filter((s) => s === 'close').length;
    socketA._step('error');
    await sleep(250);
    const settledByRetiredError = rec.settleCount >= 1;
    const closeStatesAfter = states.filter((s) => s === 'close').length;
    if (rec.settleCount === 0) socketB.deliverClosing();
    await waitFor(() => rec.settleCount >= 1, 1500);
    obs('phaseH', {
      premiseTwoSockets: stats.constructions === 2 && socketA !== socketB,
      pendingBefore,
      settledByRetiredError,
      closeStatesBefore,
      closeStatesAfter,
      resolvedAfter: rec.resolved === true,
      outputAfter: rec.output,
      constructions: stats.constructions,
    });
  }

  // Phase I (the obsolete close and the successor's own
  // recovery): socket A errors and detaches; socket B is
  // constructed, and B's own close arrives - publishing
  // reconnecting once and arming the reconnect. A's late
  // close then arrives with the slot empty again. It
  // must not publish reconnecting a second time: the
  // recovery decision belongs to B. Exactly one
  // reconnect construction follows.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['error', 30]],
      [['close', 40]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    lib.runCommand('runfix.dead', {}).then(() => {}, () => {});
    const socketA = ScriptedWS.last;
    await sleep(150);
    lib.connect({});
    await sleep(200); // B's close has published and armed.
    const reconnectingBefore = states.filter((s) => s === 'reconnecting').length;
    socketA._step('close');
    await sleep(200);
    const reconnectingAfter = states.filter((s) => s === 'reconnecting').length;
    await waitFor(() => stats.constructions >= 3, 2500);
    obs('phaseI', {
      premiseTwoSockets: stats.constructions >= 2,
      reconnectingBefore,
      reconnectingAfter,
      constructions: stats.constructions,
    });
  }

  // Phase J (the stale close arms nothing): as phase G,
  // the first socket's close arrives while its successor
  // stands open - then the successor itself errors and
  // detaches, arming nothing, leaving the slot empty well
  // before any timer the stale close armed would fire.
  // If the stale close armed a reconnect timer, a third
  // construction appears when it fires; if it armed
  // nothing, the count stands at two. The timer state is
  // judged by its only possible effect, not inferred
  // from the publication assertions.
  {
    const { ScriptedWS, stats } = makeTransport([
      [['error', 30]],
      [['open', 20], ['error', 650]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    const states = [];
    lib.onstate((s) => states.push(String(s)));
    const rec = watch(lib, 'runfix.dead');
    const socketA = ScriptedWS.last;
    await sleep(150);
    lib.connect({});
    await sleep(150); // The successor stands open.
    socketA._step('close');
    await sleep(1700); // The successor errors at 650 and
    // detaches; a timer armed by the stale close at the
    // 1,000 ms interval would have fired into the empty
    // slot by now.
    obs('phaseJ', {
      premiseTwoSockets: stats.constructions >= 2,
      premiseSettledByErrorArm: rec.settleCount === 1 && rec.kind === 'connection',
      reconnectingStates: states.filter((s) => s === 'reconnecting').length,
      constructions: stats.constructions,
    });
  }

  // Phase K (close during CONNECTING): the page closes
  // the library while the first socket's handshake is
  // still pending; the retired socket then terminates
  // without opening. A later connect must construct a
  // fresh socket and serve a call: the retirement must
  // release the in-progress connection state, or the
  // shared connecting flag stands forever and every
  // later connect returns without constructing.
  {
    const { ScriptedWS, stats } = makeTransport([
      [], // The handshake never completes.
      [['open', 20], ['answer', 60]],
    ]);
    const lib = loadLibrary(ScriptedWS);
    lib.connect({});
    const socketA = ScriptedWS.last;
    await sleep(60);
    lib.close();
    socketA._step('error');
    socketA._step('close');
    await sleep(80);
    const constructionsBeforeReconnect = stats.constructions;
    lib.connect({});
    const rec = watch(lib, 'runfix.live');
    await waitFor(() => rec.settleCount >= 1, 2000);
    obs('phaseK', {
      premiseOneSocket: constructionsBeforeReconnect === 1,
      constructions: stats.constructions,
      resolved: rec.resolved === true,
      output: rec.output,
    });
  }

  // Phase L (the retirement and the subscription flags):
  // a standing command subscription ends on socket A; a
  // resubscribe arms the stale-unsubscribe exception and
  // redeclares; the page closes before the unsubscribe
  // refusal arrives, and socket B replays the entry. B
  // then genuinely refuses the replay. That refusal is
  // B's own: it must clear the entry's liveness, so a
  // fresh subscribe transmits the identity again. If the
  // armed exception survives the retirement, B's refusal
  // is consumed as the stale unsubscribe's answer and
  // the entry stands live and wedged.
  {
    const IDENTITY = 'ws:cmd:standing:runfix.live';
    const { ScriptedWS, stats } = makeTransport([
      [['open', 20]],
      [['open', 20]],
    ]);
    const lib = loadLibrary(ScriptedWS);
    lib.subscribe(IDENTITY, () => {});
    const socketA = ScriptedWS.last;
    await sleep(120);
    socketA.deliverFrame({ identity: IDENTITY, kind: 'closing', payload: 'run ended' });
    await sleep(60);
    lib.resubscribe(IDENTITY);
    await sleep(60);
    const sendsOnA = socketA.sent.filter((s) => s === IDENTITY).length;
    const unsubOnA = socketA.sent.filter((s) => s === 'unsubscribe ' + IDENTITY).length;
    lib.close();
    lib.connect({});
    const socketB = ScriptedWS.last;
    await sleep(150);
    const replayedOnB = socketB.sent.filter((s) => s === IDENTITY).length;
    socketB.deliverFrame({ identity: IDENTITY, kind: 'refusal', refusal_kind: 'subscription', payload: 'unknown command' });
    await sleep(80);
    lib.subscribe(IDENTITY, () => {});
    await sleep(80);
    const sendsOnB = socketB.sent.filter((s) => s === IDENTITY).length;
    obs('phaseL', {
      premiseRedeclaredOnA: sendsOnA === 2 && unsubOnA === 1,
      replayedOnB,
      sendsOnB,
      retransmittedAfterRefusal: sendsOnB === replayedOnB + 1,
    });
  }

  // Phase M (the surviving reconnect callback): socket
  // A closes and arms a retry; the page connects B
  // manually; B closes and arms a second retry, and the
  // newer handle replaces the older in the shared timer
  // variable, orphaning the first timer without
  // cancelling it. An explicit close then cancels only
  // the newer timer. The page connects C in a new
  // session; C errors only, freeing the slot. The first
  // socket's timer must not fire into the later session:
  // an explicit close is a session boundary, and a
  // callback whose authorization predates it constructs
  // nothing after it.
  {
    const IDENTITY = 'ws:cmd:standing:runfix.live';
    const { ScriptedWS, stats } = makeTransport([
      [['open', 20]],
      [['open', 20]],
      [['open', 20]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    lib.subscribe(IDENTITY, () => {});
    const socketA = ScriptedWS.last;
    await sleep(150);
    socketA._step('close'); // Arms the first retry.
    await sleep(100);
    lib.connect({});
    const socketB = ScriptedWS.last;
    await sleep(120);
    socketB._step('close'); // Arms the second; the handle is replaced.
    await sleep(100);
    lib.close(); // Cancels only the newer timer.
    await sleep(80);
    lib.connect({});
    const socketC = ScriptedWS.last;
    await sleep(150);
    const replayedOnC = socketC.sent.filter((s) => s === IDENTITY).length;
    socketC._step('error'); // Frees the slot, arms nothing.
    await sleep(550); // Past the first timer's interval.
    const constructionsAfterFirstTimer = stats.constructions;
    await sleep(450); // Past the second timer's interval too.
    obs('phaseM', {
      premiseThreeSockets: constructionsAfterFirstTimer >= 3 && socketA !== socketB && socketB !== socketC,
      replayedOnC,
      constructionsAfterFirstTimer,
      constructionsFinal: stats.constructions,
    });
  }

  // Phase N (the arming order): a state listener that
  // answers 'reconnecting' by closing the library,
  // synchronously, during the publication itself. The
  // explicit close must cancel the closing socket's
  // recovery outright: if the retry timer is installed
  // only after the publication returns, the close
  // cancels a handle that is not the one that ends up
  // armed, and the post-close timer constructs a socket
  // in the next session after that session's socket
  // errors. The page then connects B; B errors only.
  {
    const IDENTITY = 'ws:cmd:standing:runfix.live';
    const { ScriptedWS, stats } = makeTransport([
      [['open', 20]],
      [['open', 20]],
      [],
    ]);
    const lib = loadLibrary(ScriptedWS);
    let closedDuringPublication = false;
    lib.onstate((s) => {
      if (String(s) === 'reconnecting' && !closedDuringPublication) {
        closedDuringPublication = true;
        lib.close();
      }
    });
    lib.subscribe(IDENTITY, () => {});
    const socketA = ScriptedWS.last;
    await sleep(150);
    socketA._step('close');
    await sleep(80);
    lib.connect({});
    const socketB = ScriptedWS.last;
    await sleep(150);
    // The rejoin is counted in either spelling (issue 486):
    // a colon-form entry that stood at the drop rejoins
    // with the attach form (issue 437), never its raw
    // spelling, so the raw form alone would read a real
    // rejoin as absent. What this premise establishes is
    // that B carried the standing subscription before it
    // errored, which either spelling proves.
    const attachSpelling = 'ws:attach:' + IDENTITY.split('?')[0].slice('ws:cmd:'.length);
    const replayedOnB = socketB.sent.filter((s) => s === IDENTITY || s === attachSpelling).length;
    socketB._step('error');
    await sleep(1100); // Past the closing socket's retry interval.
    obs('phaseN', {
      premiseClosedDuringPublication: closedDuringPublication,
      premiseTwoSockets: stats.constructions >= 2 && socketA !== socketB,
      replayedOnB,
      constructions: stats.constructions,
    });
  }

  obs('done', { ok: true });
  process.exit(0);
})().catch((err) => {
  obs('driverError', { message: String(err && err.message || err) });
  process.exit(0);
});
