// ws-typed-frames-driver.js - issue 389 client-half driver.
// Loads the served websocket.js over a fake WebSocket
// transport and feeds crafted envelopes straight to route().
// Usage: node ws-typed-frames-driver.js <library-file>
// Output: lines of "OBS <phase> <json>".
'use strict';
const fs = require('fs');
const libFile = process.argv[2];
const source = fs.readFileSync(libFile, 'utf8');
function obs(name, value) { process.stdout.write('OBS ' + name + ' ' + JSON.stringify(value) + '\n'); }
function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }
class FakeWebSocket {
  constructor(url) {
    FakeWebSocket.last = this;
    this.readyState = 0;
    this.sent = [];
    setTimeout(() => { if (this.readyState === 3) return; this.readyState = 1; if (this.onopen) this.onopen(); }, 5);
  }
  send(data) { this.sent.push(String(data)); }
  close() { this.readyState = 3; }
  receive(text) { if (this.onmessage) this.onmessage({ data: text }); }
}
globalThis.window = globalThis;
globalThis.location = { protocol: 'http:', hostname: '127.0.0.1', host: '127.0.0.1', href: 'http://127.0.0.1/' };
globalThis.WebSocket = FakeWebSocket;
(0, eval)(source);
const D2WS = globalThis.D2WS;
function env(identity, payload, extra) {
  const e = { identity: identity, payload: payload };
  if (extra) for (const k of Object.keys(extra)) e[k] = extra[k];
  return JSON.stringify(e);
}
function recorder(bucket) {
  return function (frame) {
    bucket.push({
      raw: frame && frame.raw != null ? String(frame.raw) : '',
      kind: frame && frame.json && typeof frame.json === 'object' ? (frame.json.kind || null) : null,
      refusal_kind: frame && frame.json && typeof frame.json === 'object' ? (frame.json.refusal_kind || null) : null
    });
  };
}
(async () => {
  D2WS.connect({ url: 'ws://127.0.0.1:9/ws' });
  await sleep(50);
  const ws = FakeWebSocket.last;
  // Phase A: output that looks like protocol, then the
  // genuine closing frame.
  const a = [];
  D2WS.subscribe('ws:cmd@ws389.tricky', recorder(a));
  await sleep(20);
  ws.receive(env('ws:cmd@ws389.tricky', 'Subscription refused: just output, not a refusal', { kind: 'output' }));
  ws.receive(env('ws:cmd@ws389.tricky', 'Send refused: just output, not a refusal', { kind: 'output' }));
  ws.receive(env('ws:cmd@ws389.tricky', "Command 'ws389.tricky' finished - stream ended", { kind: 'output' }));
  ws.receive(env('ws:cmd@ws389.tricky', 'trailing plain line after the marker', { kind: 'output' }));
  ws.receive(env('ws:cmd@ws389.tricky', "Command 'ws389.tricky' finished - stream ended", { kind: 'closing' }));
  obs('phaseA', { count: a.length, raws: a.map((e) => e.raw), lastKind: a.length ? a[a.length - 1].kind : null });
  // Phase B: a send refusal on a live subscription must not
  // mark it not live - output after it still arrives.
  const b = [];
  D2WS.subscribe('ws:cmd@ws389.holder', recorder(b));
  await sleep(20);
  ws.receive(env('ws:cmd@ws389.holder', 'holder ready', { kind: 'output' }));
  ws.receive(env('ws:cmd@ws389.holder', "Send refused: the input queue for 'ws:cmd@ws389.holder' is full", { kind: 'refusal', refusal_kind: 'send' }));
  ws.receive(env('ws:cmd@ws389.holder', 'still flowing', { kind: 'output' }));
  obs('phaseB', { count: b.length, raws: b.map((e) => e.raw), refusalKind: b.length > 1 ? b[1].refusal_kind : null });
  // Phase C: a genuine subscription refusal still marks the
  // subscription not live - a later frame is not delivered.
  const c = [];
  D2WS.subscribe('ws:cmd@ws389.nope', recorder(c));
  await sleep(20);
  ws.receive(env('ws:cmd@ws389.nope', "Subscription refused: unknown command 'ws389.nope'", { kind: 'refusal', refusal_kind: 'subscription' }));
  ws.receive(env('ws:cmd@ws389.nope', 'should not arrive', { kind: 'output' }));
  obs('phaseC', { count: c.length, kind: c.length ? c[0].kind : null, refusalKind: c.length ? c[0].refusal_kind : null });
  // Phase D: the ended-command restart sequence (PR 398
  // CodeRabbit Minor, staged and accepted). The command
  // ends (closing), a send after completion draws the
  // ended send refusal, the caller resubscribes, the
  // server refuses the leading unsubscribe (the server
  // holds no subscription) and the restarted command's
  // output must still reach the handler.
  const d = [];
  const restartId = 'ws:cmd@ws389.restart';
  D2WS.subscribe(restartId, recorder(d));
  await sleep(20);
  ws.receive(env(restartId, 'first run line', { kind: 'output' }));
  ws.receive(env(restartId, "Command 'ws389.restart' finished - stream ended", { kind: 'closing' }));
  ws.receive(env(restartId, "Send refused: the command for '" + restartId + "' has ended", { kind: 'refusal', refusal_kind: 'send' }));
  ws.sent.length = 0;
  D2WS.resubscribe(restartId);
  const sentOnResubscribe = ws.sent.slice();
  ws.receive(env(restartId, "Subscription refused: this connection is not subscribed to '" + restartId + "'", { kind: 'refusal', refusal_kind: 'subscription' }));
  ws.receive(env(restartId, 'restarted line', { kind: 'output' }));
  obs('phaseD', { count: d.length, raws: d.map((e) => e.raw), sentOnResubscribe: sentOnResubscribe, restartedDelivered: d.some((e) => e.raw === 'restarted line') });
  // Phase E: a genuine subscription refusal after a
  // silently accepted unsubscribe (PR 398 CodeRabbit
  // comment 4912482738, staged and accepted). The held
  // subscription is resubscribed; the server accepts the
  // unsubscribe without a reply, then refuses the NEW
  // subscribe on the session check. That refusal is
  // genuine: it must clear liveness, measured by a later
  // subscribe() sending the subscription again.
  const SESSION_REFUSAL = 'Subscription refused: the helper login is required before this subscription is accepted';
  const SEND_REFUSAL = 'Send refused: the input queue for this subscription is full';
  const e = [];
  const heldId = 'ws:cmd@ws389.held';
  const heldRecorder = recorder(e);
  D2WS.subscribe(heldId, heldRecorder);
  await sleep(20);
  ws.receive(env(heldId, 'held line', { kind: 'output' }));
  D2WS.resubscribe(heldId);
  ws.receive(env(heldId, SESSION_REFUSAL, { kind: 'refusal', refusal_kind: 'subscription' }));
  ws.sent.length = 0;
  D2WS.subscribe(heldId, heldRecorder);
  obs('phaseE', { refusalDelivered: e.some((x) => x.raw === SESSION_REFUSAL), sentOnLaterSubscribe: ws.sent.slice(), livenessCleared: ws.sent.length > 0 });
  // Phase F: the same genuine refusal after a resubscribe
  // that ran while the socket was down, so its leading
  // unsubscribe was never sent. The new socket re-sends
  // the live subscriptions on open; the genuine refusal
  // that follows must still clear liveness.
  const f = [];
  const dropId = 'ws:cmd@ws389.dropped';
  const dropRecorder = recorder(f);
  D2WS.subscribe(dropId, dropRecorder);
  await sleep(20);
  ws.receive(env(dropId, 'held line two', { kind: 'output' }));
  ws.close();
  if (ws.onclose) ws.onclose();
  await sleep(20);
  D2WS.resubscribe(dropId);
  await sleep(60);
  const ws2 = FakeWebSocket.last;
  ws2.receive(env(dropId, SESSION_REFUSAL, { kind: 'refusal', refusal_kind: 'subscription' }));
  ws2.sent.length = 0;
  D2WS.subscribe(dropId, dropRecorder);
  obs('phaseF', { refusalDelivered: f.some((x) => x.raw === SESSION_REFUSAL), sentOnLaterSubscribe: ws2.sent.slice(), livenessCleared: ws2.sent.length > 0 });
  // Phase G: the stopped-collector shape (PR 398
  // CodeRabbit comment 7699783474, staged and adjudicated
  // in). A collector stops: the server sends the closing
  // frame but keeps the subscription held, unlike a
  // command's finalise. A resubscribe's leading
  // unsubscribe is therefore accepted silently, and the
  // genuine refusal of the new subscribe must clear
  // liveness - the stale exception must not spend itself
  // on it, because no refusal answered the unsubscribe.
  const g = [];
  const collId = 'ws:collector:ws389coll';
  const collRecorder = recorder(g);
  const wsG = FakeWebSocket.last;
  D2WS.subscribe(collId, collRecorder);
  await sleep(20);
  wsG.receive(env(collId, 'collector line', { kind: 'output' }));
  wsG.receive(env(collId, "Collector 'ws389coll' stopped - stream ended", { kind: 'closing' }));
  D2WS.resubscribe(collId);
  wsG.receive(env(collId, SESSION_REFUSAL, { kind: 'refusal', refusal_kind: 'subscription' }));
  wsG.sent.length = 0;
  D2WS.subscribe(collId, collRecorder);
  obs('phaseG', { refusalDelivered: g.some((x) => x.raw === SESSION_REFUSAL), sentOnLaterSubscribe: wsG.sent.slice(), livenessCleared: wsG.sent.length > 0 });
  // Phase H: the socket-loss shape (architecture review
  // 6331444379, staged and adjudicated in). A command
  // subscription ends, a resubscribe arms the stale
  // exception, and the socket drops before the expected
  // refusal arrives. The marker and the ended state
  // belong to the dead connection: on the new connection
  // a genuine refusal must clear liveness as usual.
  const h = [];
  const sockId = 'ws:cmd:ws389sock:demo.lines';
  const sockRecorder = recorder(h);
  const wsH0 = FakeWebSocket.last;
  D2WS.subscribe(sockId, sockRecorder);
  await sleep(20);
  wsH0.receive(env(sockId, 'a line', { kind: 'output' }));
  wsH0.receive(env(sockId, 'demo.lines: run complete', { kind: 'closing' }));
  D2WS.resubscribe(sockId);
  wsH0.readyState = 3;
  if (wsH0.onclose) wsH0.onclose();
  await sleep(1400);
  const wsH = FakeWebSocket.last;
  wsH.receive(env(sockId, SESSION_REFUSAL, { kind: 'refusal', refusal_kind: 'subscription' }));
  wsH.sent.length = 0;
  D2WS.subscribe(sockId, sockRecorder);
  obs('phaseH', { refusalDelivered: h.some((x) => x.raw === SESSION_REFUSAL), sentOnLaterSubscribe: wsH.sent.slice(), livenessCleared: wsH.sent.length > 0 });
  // Phase I: the queue-full replay shape (architecture
  // review 6331444379, staged and adjudicated in). A send
  // refusal is delivered and the named subscription
  // stays held and live - this branch's preservation.
  // On reconnect its replay must attach to the standing
  // run without reasserting the original arguments the
  // identity carries: reasserting them is a
  // differing-arguments subscription, which replaces
  // the standing run and terminates it.
  const i2 = [];
  const argId = 'ws:cmd:demo:wsfixture.lines?alpha';
  const argRecorder = recorder(i2);
  D2WS.subscribe(argId, argRecorder);
  await sleep(20);
  wsH.receive(env(argId, SEND_REFUSAL, { kind: 'refusal', refusal_kind: 'send' }));
  // A second subscriber replaces the run with different
  // arguments while this page is connected, so the new
  // spelling is observable on this page's wire: the
  // standing run's next output arrives under the beta
  // identity, as the server carries a connected
  // subscriber over to the replacement run. The server's
  // replacement rule (WebSocket.pm _replace_id_run,
  // pinned server-side by the issue 317 and 362 suites)
  // is modelled here so the replay can be read against
  // it: a subscription frame for the name whose argument
  // part - empty arguments included - differs from the
  // standing run's arguments displaces that run; only a
  // frame spelling the standing arguments joins it. A
  // replacement inside the disconnect window, whose
  // spelling no client frame observed, is not staged
  // here: no client frame can cover it.
  const model = { standingArgs: 'alpha', displacedBy: null };
  function modelApply(frame) {
    const m = /^ws:cmd:demo:wsfixture\.lines(?:\?(.*))?$/.exec(frame);
    if (!m) return;
    const args = m[1] || '';
    if (args !== model.standingArgs) { model.standingArgs = args; model.displacedBy = frame; }
  }
  modelApply('ws:cmd:demo:wsfixture.lines?beta');
  model.displacedBy = null; // page two's replacement is the staged premise
  wsH.receive(env('ws:cmd:demo:wsfixture.lines?beta', 'beta run line', { kind: 'output' }));
  wsH.readyState = 3;
  if (wsH.onclose) wsH.onclose();
  await sleep(1400);
  const wsI = FakeWebSocket.last;
  wsI.sent.forEach(modelApply);
  const iReplay = wsI.sent.filter((f) => f.indexOf('wsfixture.lines') >= 0 && (f.indexOf('demo') >= 0 || f.indexOf('ws:attach:demo') === 0));
  obs('phaseI', { sendRefusalDelivered: i2.some((x) => x.raw === SEND_REFUSAL), replayFrames: wsI.sent.slice(), attachSent: iReplay.indexOf('ws:attach:demo:wsfixture.lines') >= 0, cmdSpellingSent: iReplay.some((f) => f.indexOf('ws:cmd:demo:') === 0), reassertsOriginalArgs: wsI.sent.some((f) => f.indexOf('?alpha') >= 0 || f === argId), standingArgsAfterReplay: model.standingArgs, standingRunSurvives: model.displacedBy === null && model.standingArgs === 'beta' });
  // Phase J: the refusal-recording shape (CodeRabbit
  // review 6332656070, staged and adjudicated in). After
  // a replacement is observed on the wire, a refusal
  // envelope arrives under the superseded spelling (a
  // send raced the replacement). A refusal names an
  // attempt that did not stand; it must not move the
  // recorded spelling, and the reconnect replay must
  // send the standing spelling.
  const j = [];
  const refId = 'ws:cmd:ws389ref:wsfixture.lines?alpha';
  const refBeta = 'ws:cmd:ws389ref:wsfixture.lines?beta';
  const refRecorder = recorder(j);
  const wsJ0 = FakeWebSocket.last;
  D2WS.subscribe(refId, refRecorder);
  await sleep(20);
  wsJ0.receive(env(refBeta, 'beta run line', { kind: 'output' }));
  wsJ0.receive(env(refId, SEND_REFUSAL, { kind: 'refusal', refusal_kind: 'send' }));
  wsJ0.readyState = 3;
  if (wsJ0.onclose) wsJ0.onclose();
  await sleep(1400);
  const wsJ = FakeWebSocket.last;
  const jReplay = wsJ.sent.filter((f) => f.indexOf('ws389ref') >= 0);
  obs('phaseJ', { sendRefusalDelivered: j.some((x) => x.raw === SEND_REFUSAL), replayFrames: jReplay, attachSent: wsJ.sent.indexOf('ws:attach:ws389ref:wsfixture.lines') >= 0, standingSpellingSent: jReplay.indexOf(refBeta) >= 0, supersededSpellingSent: jReplay.indexOf(refId) >= 0 });
  // Phase K: typed output must not complete a declaration
  // (CodeRabbit review 6360655877 Major, staged and
  // adjudicated in). Alpha is declared, then beta, under
  // one name; beta is the group's standing replacement.
  // Beta emits an output frame whose text is the closing
  // line. Ordinary output leaves beta's declaration
  // standing - resubscribing the superseded alpha sends
  // nothing (the control arm, and the phase's premise).
  // The closing-text output must leave it standing too:
  // a declaration completes on a closing frame's kind,
  // never on an output frame's text.
  const kAlpha = 'ws:cmd:ws389decl:wsfixture.lines';
  const kBeta = 'ws:cmd:ws389decl:wsfixture.lines?wait';
  const kEnd = "Command 'wsfixture.lines' finished - stream ended";
  const ka = []; const kb = [];
  const wsK = FakeWebSocket.last;
  D2WS.subscribe(kAlpha, recorder(ka));
  await sleep(20);
  D2WS.subscribe(kBeta, recorder(kb));
  await sleep(20);
  wsK.receive(env(kBeta, 'beta ordinary output', { kind: 'output' }));
  let kMark = wsK.sent.length;
  D2WS.resubscribe(kAlpha);
  await sleep(20);
  const kControlVerbs = wsK.sent.slice(kMark).filter((f) => f.indexOf('ws389decl') >= 0);
  wsK.receive(env(kBeta, kEnd, { kind: 'output' }));
  kMark = wsK.sent.length;
  D2WS.resubscribe(kAlpha);
  await sleep(20);
  const kStagedVerbs = wsK.sent.slice(kMark).filter((f) => f.indexOf('ws389decl') >= 0);
  obs('phaseK', { betaGotOrdinary: kb.some((x) => x.raw === 'beta ordinary output'), betaGotClosingText: kb.some((x) => x.raw === kEnd), controlVerbs: kControlVerbs, stagedVerbs: kStagedVerbs });
  // Phase L: argument-specific short-form identities must
  // not merge (CodeRabbit review 6360655877 Minor, staged
  // and adjudicated in). The short form is the at-sign
  // spelling, ws:cmd@<command>?<args>: its identity is the
  // command and its arguments together, and different
  // arguments run side by side (Guide/WebSocket.pod). Only
  // the short-form ?alpha is held. A frame addressed to
  // the ?beta variant is a different run's frame: its
  // output must not reach alpha's handler, and its
  // subscription refusal must neither reach alpha nor mark
  // it not live. The premise is asserted first: an
  // alpha-addressed output frame IS delivered. The named
  // form (ws:cmd:<name>:<command>?<args>) keeps its
  // replacement fallback: a frame arriving under the
  // spelling a named run was replaced by still resolves
  // to the held key. (Construction corrected under review
  // 6361255453: the first build spelled the exactness pair
  // in the malformed one-segment colon form the server
  // refuses outright, and the control in the short form
  // itself; both findings upheld against the guide.)
  const lAlpha = 'ws:cmd@wsfixture.other?alpha';
  const lBeta = 'ws:cmd@wsfixture.other?beta';
  const lc = [];
  D2WS.subscribe(lAlpha, recorder(lc));
  await sleep(20);
  wsK.receive(env(lAlpha, 'alpha own line', { kind: 'output' }));
  const lPremise = lc.some((x) => x.raw === 'alpha own line');
  wsK.receive(env(lBeta, 'beta run output line', { kind: 'output' }));
  const lBetaOutputAtAlpha = lc.some((x) => x.raw === 'beta run output line');
  wsK.receive(env(lBeta, "Subscription refused: unknown command 'wsfixture.other'", { kind: 'refusal', refusal_kind: 'subscription' }));
  const lBetaRefusalAtAlpha = lc.some((x) => x.raw.indexOf('Subscription refused:') === 0);
  wsK.receive(env(lAlpha, 'alpha still flowing', { kind: 'output' }));
  const lAlphaAfterRefusal = lc.some((x) => x.raw === 'alpha still flowing');
  const lNamed = 'ws:cmd:ws389mig:wsfixture.mig?alpha';
  const lNamedNew = 'ws:cmd:ws389mig:wsfixture.mig?beta';
  const ln = [];
  D2WS.subscribe(lNamed, recorder(ln));
  await sleep(20);
  wsK.receive(env(lNamedNew, 'migrated run line', { kind: 'output' }));
  const lNamedFallback = ln.some((x) => x.raw === 'migrated run line');
  obs('phaseL', { premiseDelivered: lPremise, betaOutputAtAlpha: lBetaOutputAtAlpha, betaRefusalAtAlpha: lBetaRefusalAtAlpha, alphaAfterRefusal: lAlphaAfterRefusal, namedFallbackDelivered: lNamedFallback });
  // Issue 545 supersedes the outcome below: a send refusal
  // answers an input, not the call, buffered or not. The
  // staging stands; assertions judge completed output.
  // Phase M: a refusal keeps its classification inside
  // the shield buffer (review 6361528292, staged and
  // adjudicated in). A runCommand call that inherits a
  // stale-leave count holds its frames undecided in the
  // shield buffer until the count resolves. A typed send
  // refusal arriving in that window is a refusal, not
  // output: when the closing frame retires the shield,
  // the call must fail as refused, never resolve with the
  // refusal text among its lines. The control arm runs
  // the same refusal with no shield inherited - it
  // rejects as refused at once. The preservation arm
  // holds an ordinary output line in the same buffer:
  // it still flushes ahead of the closing and the call
  // resolves with it, so the shield's designed collection
  // survives the classification.
  const mA = 'ws:cmd:demo:wsfixture.lines?alpha';
  const mB = 'ws:cmd:demo:wsfixture.lines?beta';
  const mC = 'ws:cmd:demo:wsfixture.lines?gamma';
  const mEnd = "Command 'wsfixture.lines' finished - stream ended";
  const mRefusal = 'Send refused: input queue is full';
  const mNoop = () => {};
  let mControl = null;
  const pControl = D2WS.runCommand('wsfixture.lines alpha', { identity: 'democtl' });
  pControl.then((v) => { mControl = { resolved: v }; }, (e) => { mControl = { rejected: e && e.kind }; });
  await sleep(30);
  wsK.receive(env('ws:cmd:democtl:wsfixture.lines?alpha', mRefusal, { kind: 'refusal', refusal_kind: 'send' }));
  await sleep(20);
  // Issue 545: a send refusal answers an input, not the call.
  wsK.receive(env('ws:cmd:democtl:wsfixture.lines?alpha', 'control genuine line', { kind: 'output' }));
  wsK.receive(env('ws:cmd:democtl:wsfixture.lines?alpha', mEnd, { kind: 'closing' }));
  await sleep(30);
  D2WS.subscribe(mA, mNoop);
  await sleep(20);
  D2WS.subscribe(mB, mNoop);
  await sleep(20);
  D2WS.unsubscribe(mB);
  await sleep(20);
  D2WS.subscribe(mC, mNoop);
  await sleep(20);
  D2WS.resubscribe(mA);
  await sleep(20);
  let mStaged = null;
  const pStaged = D2WS.runCommand('wsfixture.lines alpha', { identity: 'demo' });
  pStaged.then((v) => { mStaged = { resolved: v }; }, (e) => { mStaged = { rejected: e && e.kind }; });
  await sleep(30);
  wsK.receive(env(mA, mRefusal, { kind: 'refusal', refusal_kind: 'send' }));
  await sleep(20);
  wsK.receive(env(mA, 'staged genuine line', { kind: 'output' }));
  wsK.receive(env(mA, mEnd, { kind: 'closing' }));
  await sleep(50);
  // The preservation arm recreates the displacement
  // before its call: beta is subscribed again so its
  // unsubscribe withdraws against alpha, and the
  // resubscribe arms the stale-leave count the call
  // inherits. (Corrected under review 6361814694: as
  // first built, beta was already withdrawn, the second
  // unsubscribe displaced nothing, no count stood, and
  // the arm's line was delivered directly - the flush
  // was never exercised. Staged with a settlement-timing
  // probe: as built the probe refusal rejected at once;
  // with the displacement recreated it stayed buffered
  // until the closing.)
  D2WS.subscribe(mA, mNoop);
  await sleep(20);
  D2WS.subscribe(mB, mNoop);
  await sleep(20);
  D2WS.unsubscribe(mB);
  await sleep(20);
  D2WS.resubscribe(mA);
  await sleep(20);
  let mPreserve = null;
  const pPreserve = D2WS.runCommand('wsfixture.lines alpha', { identity: 'demo' });
  pPreserve.then((v) => { mPreserve = { resolved: v }; }, (e) => { mPreserve = { rejected: e && e.kind }; });
  await sleep(30);
  wsK.receive(env(mA, 'buffered genuine line', { kind: 'output' }));
  await sleep(20);
  wsK.receive(env(mA, mEnd, { kind: 'closing' }));
  await sleep(50);
  obs('phaseM', { controlResolved: mControl && mControl.resolved, controlRejected: mControl && mControl.rejected, stagedResolved: mStaged && mStaged.resolved, stagedRejected: mStaged && mStaged.rejected, preserveResolved: mPreserve && mPreserve.resolved });
  // Phase N: every shield holder is notified (review
  // 6362137561, staged and adjudicated in). Two
  // runCommand calls join the alpha identity under one
  // inherited shield and both buffer a typed send
  // refusal. When the closing retires the shield, the
  // notifier walks the pending calls: the first call's
  // flush fails it as refused, and its settlement must
  // not cost the second call its own notification - the
  // second call rejects as refused too, never resolves
  // with its buffered refusal unprocessed. The
  // preservation arm shares the shield between two calls
  // again with a genuine line buffered: both calls are
  // flushed and both resolve with the line.
  const nA = 'ws:cmd:demo2:wsfixture.lines?alpha';
  const nB = 'ws:cmd:demo2:wsfixture.lines?beta';
  const nC = 'ws:cmd:demo2:wsfixture.lines?gamma';
  const nEnd = "Command 'wsfixture.lines' finished - stream ended";
  const nRefusal = 'Send refused: input queue is full';
  D2WS.subscribe(nA, mNoop);
  await sleep(20);
  D2WS.subscribe(nB, mNoop);
  await sleep(20);
  D2WS.unsubscribe(nB);
  await sleep(20);
  D2WS.subscribe(nC, mNoop);
  await sleep(20);
  D2WS.resubscribe(nA);
  await sleep(20);
  let nFirst = null; let nSecond = null;
  const pN1 = D2WS.runCommand('wsfixture.lines alpha', { identity: 'demo2' });
  pN1.then((v) => { nFirst = { resolved: v }; }, (e) => { nFirst = { rejected: e && e.kind }; });
  const pN2 = D2WS.runCommand('wsfixture.lines alpha', { identity: 'demo2' });
  pN2.then((v) => { nSecond = { resolved: v }; }, (e) => { nSecond = { rejected: e && e.kind }; });
  await sleep(30);
  wsK.receive(env(nA, nRefusal, { kind: 'refusal', refusal_kind: 'send' }));
  await sleep(20);
  wsK.receive(env(nA, 'shared staged line', { kind: 'output' }));
  wsK.receive(env(nA, nEnd, { kind: 'closing' }));
  await sleep(60);
  D2WS.subscribe(nA, mNoop);
  await sleep(20);
  D2WS.subscribe(nB, mNoop);
  await sleep(20);
  D2WS.unsubscribe(nB);
  await sleep(20);
  D2WS.resubscribe(nA);
  await sleep(20);
  let nPFirst = null; let nPSecond = null;
  const pNP1 = D2WS.runCommand('wsfixture.lines alpha', { identity: 'demo2' });
  pNP1.then((v) => { nPFirst = { resolved: v }; }, (e) => { nPFirst = { rejected: e && e.kind }; });
  const pNP2 = D2WS.runCommand('wsfixture.lines alpha', { identity: 'demo2' });
  pNP2.then((v) => { nPSecond = { resolved: v }; }, (e) => { nPSecond = { rejected: e && e.kind }; });
  await sleep(30);
  wsK.receive(env(nA, 'shared genuine line', { kind: 'output' }));
  await sleep(20);
  wsK.receive(env(nA, nEnd, { kind: 'closing' }));
  await sleep(60);
  obs('phaseN', { firstResolved: nFirst && nFirst.resolved, firstRejected: nFirst && nFirst.rejected, secondRejected: nSecond && nSecond.rejected, secondResolved: nSecond && nSecond.resolved, preserveFirst: nPFirst && nPFirst.resolved, preserveSecond: nPSecond && nPSecond.resolved });
  // Phase O: the issue 437 attach replay. A named
  // subscription stands under alpha; inside the
  // disconnect window another actor replaces the run
  // with beta, a spelling no frame on this page ever
  // observed - the shape phase I's own comment names as
  // uncoverable by a spelling replay. The replay must
  // send the attach form for the id, claiming no
  // arguments, so it joins the run that stands and can
  // never displace it. The server replacement rule is
  // modelled as in phase I, extended with the attach
  // form, which the model reads as a join.
  const o = [];
  const oId = 'ws:cmd:win:wsfixture.lines?alpha';
  const oAttach = 'ws:attach:win:wsfixture.lines';
  const oRecorder = recorder(o);
  const wsO0 = FakeWebSocket.last;
  D2WS.subscribe(oId, oRecorder);
  await sleep(20);
  wsO0.receive(env(oId, 'alpha run line', { kind: 'output' }));
  wsO0.readyState = 3;
  if (wsO0.onclose) wsO0.onclose();
  const oModel = { standingArgs: 'beta', displacedBy: null };
  function oApply(frame) {
    if (frame === oAttach) return;
    const m = /^ws:cmd:win:wsfixture\.lines(?:\?(.*))?$/.exec(frame);
    if (!m) return;
    const args = m[1] || '';
    if (args !== oModel.standingArgs) { oModel.standingArgs = args; oModel.displacedBy = frame; }
  }
  await sleep(1400);
  const wsO = FakeWebSocket.last;
  const oReplay = wsO.sent.slice();
  oReplay.forEach(oApply);
  wsO.receive(env('ws:cmd:win:wsfixture.lines?beta', 'beta run line', { kind: 'output' }));
  await sleep(20);
  obs('phaseO', { replayFrames: oReplay, attachSent: oReplay.indexOf(oAttach) >= 0, cmdSpellingSent: oReplay.some((f) => f.indexOf('ws:cmd:win:') === 0), standingRunSurvives: oModel.displacedBy === null && oModel.standingArgs === 'beta', betaDelivered: o.some((x) => x.raw === 'beta run line') });
  // Phase P: the refused attach marks the subscription
  // not live (issue 437, decided behaviour one). The
  // replay attaches for an id under which nothing
  // stands on the new connection; the server refuses
  // the attach by name through the typed channel; the
  // refusal must reach the handler and clear liveness,
  // so the next reconnect sends nothing for the id.
  const p = [];
  const pId = 'ws:cmd:gone:wsfixture.lines?alpha';
  const pAttach = 'ws:attach:gone:wsfixture.lines';
  const pRecorder = recorder(p);
  const wsP0 = FakeWebSocket.last;
  D2WS.subscribe(pId, pRecorder);
  await sleep(20);
  wsP0.readyState = 3;
  if (wsP0.onclose) wsP0.onclose();
  await sleep(1400);
  const wsP = FakeWebSocket.last;
  const pRefusalText = "Subscription refused: the attach for 'gone' found no standing run";
  wsP.receive(env(pAttach, pRefusalText, { kind: 'refusal', refusal_kind: 'subscription' }));
  await sleep(20);
  wsP.readyState = 3;
  if (wsP.onclose) wsP.onclose();
  await sleep(1400);
  const wsP2 = FakeWebSocket.last;
  const pResent = wsP2.sent.filter((f) => f.indexOf('gone') >= 0);
  obs('phaseP', { refusalDelivered: p.some((x) => x.raw === pRefusalText), resentAfterRefusal: pResent.length > 0, resentFrames: pResent });
  // Phase Q: a replacement issued inside the window
  // travels as its own explicit subscribe (issue 437,
  // decided behaviour two). The page declares beta for
  // the id while the socket is down. On reconnect the
  // replay must attach for the id first - the replay
  // never carries the replacement - and the beta
  // declaration follows as its own subscribe, replacing
  // in the open.
  const q = [];
  const qAlpha = 'ws:cmd:swap:wsfixture.lines?alpha';
  const qBeta = 'ws:cmd:swap:wsfixture.lines?beta';
  const qAttach = 'ws:attach:swap:wsfixture.lines';
  const qRecorder = recorder(q);
  const wsQ0 = FakeWebSocket.last;
  D2WS.subscribe(qAlpha, qRecorder);
  await sleep(20);
  wsQ0.receive(env(qAlpha, 'alpha run line', { kind: 'output' }));
  wsQ0.readyState = 3;
  if (wsQ0.onclose) wsQ0.onclose();
  D2WS.subscribe(qBeta, qRecorder);
  await sleep(1700);
  const wsQ = FakeWebSocket.last;
  const qFrames = wsQ.sent.filter((f) => f.indexOf('swap') >= 0);
  obs('phaseQ', { frames: qFrames, attachSent: qFrames.indexOf(qAttach) >= 0, attachBeforeBeta: qFrames.indexOf(qAttach) >= 0 && qFrames.indexOf(qBeta) > qFrames.indexOf(qAttach), alphaSpellingSent: qFrames.indexOf(qAlpha) >= 0 });
  // Phase R: the observed case with a quiet window (the
  // hostile read on the 437 implementation, restaged).
  // A replacement to beta was observed on the wire
  // before the drop and nothing replaces it inside the
  // window. The rejoin must still be the attach form:
  // the observed spelling is a witness to what stood
  // before the drop, never to what stands after it, so
  // no rejoin may send it. The model is phase I's,
  // extended as in phase O: the attach joins, only a
  // command spelling with differing arguments displaces.
  const r = [];
  const rAlpha = 'ws:cmd:discctl:wsfixture.lines?alpha';
  const rBeta = 'ws:cmd:discctl:wsfixture.lines?beta';
  const rAttach = 'ws:attach:discctl:wsfixture.lines';
  const rRecorder = recorder(r);
  const wsR0 = FakeWebSocket.last;
  D2WS.subscribe(rAlpha, rRecorder);
  await sleep(20);
  wsR0.receive(env(rBeta, 'beta run line', { kind: 'output' }));
  wsR0.readyState = 3;
  if (wsR0.onclose) wsR0.onclose();
  await sleep(1400);
  const wsR = FakeWebSocket.last;
  const rFrames = wsR.sent.filter((f) => f.indexOf('discctl') >= 0);
  const rModel = { standingArgs: 'beta', displacedBy: null };
  rFrames.forEach((frame) => {
    if (frame === rAttach) return;
    const m = /^ws:cmd:discctl:wsfixture\.lines(?:\?(.*))?$/.exec(frame);
    if (!m) return;
    const args = m[1] || '';
    if (args !== rModel.standingArgs) { rModel.standingArgs = args; rModel.displacedBy = frame; }
  });
  obs('phaseR', { frames: rFrames, attachSent: rFrames.indexOf(rAttach) >= 0, cmdSpellingSent: rFrames.some((f) => f.indexOf('ws:cmd:discctl:') === 0), standingRunSurvives: rModel.displacedBy === null && rModel.standingArgs === 'beta' });
  // Phase S: the observed case with an in-window
  // replacement - the discriminator's failing shape,
  // staged by the hostile read and now pinned. Beta was
  // observed before the drop; inside the window another
  // actor replaces beta with gamma, which no frame here
  // can observe. A rejoin on the observed beta spelling
  // would displace the standing gamma run - the harm
  // the ticket exists to close. The rejoin must be the
  // attach form, and gamma must survive it.
  const s = [];
  const sAlpha = 'ws:cmd:discatk:wsfixture.lines?alpha';
  const sBeta = 'ws:cmd:discatk:wsfixture.lines?beta';
  const sAttach = 'ws:attach:discatk:wsfixture.lines';
  const sRecorder = recorder(s);
  const wsS0 = FakeWebSocket.last;
  D2WS.subscribe(sAlpha, sRecorder);
  await sleep(20);
  wsS0.receive(env(sBeta, 'beta run line', { kind: 'output' }));
  wsS0.readyState = 3;
  if (wsS0.onclose) wsS0.onclose();
  await sleep(1400);
  const wsS = FakeWebSocket.last;
  const sFrames = wsS.sent.filter((f) => f.indexOf('discatk') >= 0);
  const sModel = { standingArgs: 'gamma', displacedBy: null };
  sFrames.forEach((frame) => {
    if (frame === sAttach) return;
    const m = /^ws:cmd:discatk:wsfixture\.lines(?:\?(.*))?$/.exec(frame);
    if (!m) return;
    const args = m[1] || '';
    if (args !== sModel.standingArgs) { sModel.standingArgs = args; sModel.displacedBy = frame; }
  });
  obs('phaseS', { frames: sFrames, attachSent: sFrames.indexOf(sAttach) >= 0, cmdSpellingSent: sFrames.some((f) => f.indexOf('ws:cmd:discatk:') === 0), standingRunSurvives: sModel.displacedBy === null && sModel.standingArgs === 'gamma' });
  // Phase T: the deduplicated entry's leave accounting
  // (Q's finding on PR 466, staged and upheld). Two
  // spellings of one id stand at the drop; the rejoin
  // sends one attach for the id, so the second spelling
  // sent nothing on the new socket and its transmitted
  // mark is unearned. Withdrawing that entry must
  // therefore retire nothing: the sibling stands
  // undisplaced, its resubscribe sends no stale leave,
  // and no refusal count arms - judged by consequence:
  // a refusal arriving for the sibling after its
  // resubscribe reads as genuine and clears liveness,
  // so the next reconnect sends nothing for the id.
  const t = [];
  const tAlpha = 'ws:cmd:dup:wsfixture.lines?alpha';
  const tBeta = 'ws:cmd:dup:wsfixture.lines?beta';
  const tRecorder = recorder(t);
  const wsT0 = FakeWebSocket.last;
  D2WS.subscribe(tAlpha, tRecorder);
  await sleep(20);
  D2WS.subscribe(tBeta, tRecorder);
  await sleep(20);
  wsT0.receive(env(tBeta, 'beta run line', { kind: 'output' }));
  wsT0.readyState = 3;
  if (wsT0.onclose) wsT0.onclose();
  await sleep(1400);
  const wsT = FakeWebSocket.last;
  const tRejoin = wsT.sent.filter((f) => f.indexOf('dup') >= 0 || f.indexOf('ws:attach:dup') === 0);
  wsT.sent.length = 0;
  D2WS.unsubscribe(tBeta);
  await sleep(20);
  const tLeave = wsT.sent.slice();
  wsT.readyState = 3;
  if (wsT.onclose) wsT.onclose();
  await sleep(1400);
  const wsT2 = FakeWebSocket.last;
  const tAfterWithdrawal = wsT2.sent.filter((f) => f.indexOf('dup') >= 0 || f.indexOf('ws:attach:dup') === 0);
  wsT2.sent.length = 0;
  D2WS.resubscribe(tAlpha);
  await sleep(20);
  const tResub = wsT2.sent.slice();
  wsT2.receive(env(tAlpha, 'alpha revived run line', { kind: 'output' }));
  await sleep(20);
  wsT2.receive(env(tAlpha, "Subscription refused: this connection is not subscribed to '" + tAlpha + "'", { kind: 'refusal', refusal_kind: 'subscription' }));
  await sleep(20);
  wsT2.readyState = 3;
  if (wsT2.onclose) wsT2.onclose();
  await sleep(1400);
  const wsT3 = FakeWebSocket.last;
  const tResent = wsT3.sent.filter((f) => f.indexOf('dup') >= 0 || f.indexOf('ws:attach:dup') === 0);
  obs('phaseT', { rejoinFrames: tRejoin, rejoinAttachOnly: tRejoin.length === 1 && tRejoin[0] === 'ws:attach:dup:wsfixture.lines', leaveWentOut: tLeave.indexOf('unsubscribe ' + tBeta) >= 0, resentAfterWithdrawal: tAfterWithdrawal.length > 0, afterWithdrawalFrames: tAfterWithdrawal, resubFrames: tResub, resubSpellingOnly: tResub.length === 1 && tResub[0] === tAlpha, alphaOutputDelivered: t.some((x) => x.raw === 'alpha revived run line'), resentAfterRefusal: tResent.length > 0, resentFrames: tResent });
  // Phase U: the attach refusal settles the entries the
  // attach covered (CodeRabbit 4942171816 on PR 466,
  // staged and upheld). Alpha stood at the drop and its
  // run expires in the window; beta, declared in the
  // window, is the group's latest and its explicit
  // subscribe creates a run on the reconnect. The attach
  // refusal that follows answers alpha's rejoin - it
  // must settle alpha, never beta: beta stays live and
  // its run's output is delivered.
  const uA = [], uB = [];
  const uAlpha = 'ws:cmd:rtg:wsfixture.lines?alpha';
  const uBeta = 'ws:cmd:rtg:wsfixture.lines?beta';
  const uAttach = 'ws:attach:rtg:wsfixture.lines';
  const wsU0 = FakeWebSocket.last;
  D2WS.subscribe(uAlpha, recorder(uA));
  await sleep(20);
  wsU0.receive(env(uAlpha, 'alpha run line', { kind: 'output' }));
  wsU0.readyState = 3;
  if (wsU0.onclose) wsU0.onclose();
  await sleep(100);
  D2WS.subscribe(uBeta, recorder(uB));
  await sleep(300);
  const wsU = FakeWebSocket.last;
  const uReplay = wsU.sent.filter((f) => f.indexOf('rtg') >= 0 || f.indexOf('ws:attach:rtg') === 0);
  wsU.receive(env(uAttach, "Subscription refused: the attach for 'rtg' found no standing run", { kind: 'refusal', refusal_kind: 'subscription' }));
  await sleep(20);
  wsU.receive(env(uBeta, 'beta run line', { kind: 'output' }));
  await sleep(20);
  obs('phaseU', { replay: uReplay, replayAttachThenBeta: uReplay.length === 2 && uReplay[0] === uAttach && uReplay[1] === uBeta, alphaGotRefusal: uA.some((x) => x.raw.indexOf('found no standing run') >= 0), betaGotRefusal: uB.some((x) => x.raw.indexOf('found no standing run') >= 0), betaOutputDelivered: uB.some((x) => x.raw === 'beta run line') });
  // Phase V: standing is judged on transmitted evidence
  // (CodeRabbit 4942171827). A declaration made while
  // the socket is still connecting, the socket closing
  // before it opens, was never sent: the next connection
  // must start its command with its own spelling, never
  // attach for a run that was never started.
  const vAlpha = 'ws:cmd:unsent:wsfixture.lines?alpha';
  const wsV0 = FakeWebSocket.last;
  wsV0.readyState = 3;
  if (wsV0.onclose) wsV0.onclose();
  await sleep(100);
  D2WS.subscribe(vAlpha, function () {});
  const wsVConnecting = FakeWebSocket.last;
  wsVConnecting.readyState = 3;
  if (wsVConnecting.onclose) wsVConnecting.onclose();
  let vFrames = [];
  for (let i = 0; i < 40 && vFrames.length === 0; i++) {
    await sleep(50);
    const cand = FakeWebSocket.last;
    if (cand !== wsVConnecting) vFrames = cand.sent.filter((f) => f.indexOf('unsent') >= 0 || f.indexOf('ws:attach:unsent') === 0);
  }
  obs('phaseV', { frames: vFrames, spellingSent: vFrames.indexOf(vAlpha) >= 0, attachSent: vFrames.indexOf('ws:attach:unsent:wsfixture.lines') >= 0 });
  // Phase W: the stamp is cleared when an entry is
  // declared again (CodeRabbit 4942171822, the same
  // family as phase V). Two arms: an unsubscribe and
  // subscribe while down (arm one), and an unsubscribe
  // and resubscribe while down (arm two). Each revived
  // entry is a new declaration: on the next connection
  // its own spelling goes out and no attach is sent.
  async function reviveArm(idName, revive) {
    const alpha = 'ws:cmd:' + idName + ':wsfixture.lines?alpha';
    const store = [];
    const wsA = FakeWebSocket.last;
    D2WS.subscribe(alpha, recorder(store));
    await sleep(20);
    wsA.receive(env(alpha, 'run line', { kind: 'output' }));
    const stoodWitness = wsA.sent.indexOf(alpha) >= 0;
    wsA.readyState = 3;
    if (wsA.onclose) wsA.onclose();
    await sleep(100);
    D2WS.unsubscribe(alpha);
    if (revive === 'subscribe') D2WS.subscribe(alpha, recorder(store));
    else D2WS.resubscribe(alpha);
    await sleep(400);
    const wsB = FakeWebSocket.last;
    const frames = wsB.sent.filter((f) => f.indexOf(idName) >= 0 || f.indexOf('ws:attach:' + idName) === 0);
    return { frames: frames, stoodWitness: stoodWitness, spellingSent: frames.indexOf(alpha) >= 0, attachSent: frames.indexOf('ws:attach:' + idName + ':wsfixture.lines') >= 0 };
  }
  obs('phaseW1', await reviveArm('revsub', 'subscribe'));
  obs('phaseW2', await reviveArm('revres', 'resubscribe'));
  // Phase X: a connection attempt that never opens does
  // not rewrite the standing snapshot (CodeRabbit Major
  // on PR 466 at ed2f4747f, staged and upheld). Alpha
  // stands on socket A; A drops and the snapshot records
  // it, the per-connection marks clearing. Attempt B
  // closes before it opens - nothing was earned on it,
  // and its close must leave A's snapshot untouched, so
  // socket C rejoins alpha by the attach. If B's close
  // recomputes the stamp from the cleared marks, C
  // sends alpha's own spelling instead - an explicit
  // subscribe that can replace a run another client
  // started under the id during the disconnect.
  const xAlpha = 'ws:cmd:snap:wsfixture.lines?alpha';
  const wsXA = FakeWebSocket.last;
  D2WS.subscribe(xAlpha, function () {});
  await sleep(20);
  wsXA.receive(env(xAlpha, 'alpha run line', { kind: 'output' }));
  const xStood = wsXA.sent.indexOf(xAlpha) >= 0;
  wsXA.readyState = 3;
  if (wsXA.onclose) wsXA.onclose();
  await sleep(100);
  D2WS.subscribe('ws:cmd:other:wsfixture.lines?x', function () {});
  const wsXB = FakeWebSocket.last;
  wsXB.readyState = 3;
  if (wsXB.onclose) wsXB.onclose();
  let xFrames = [];
  for (let i = 0; i < 40; i++) {
    await sleep(50);
    const cand = FakeWebSocket.last;
    if (cand !== wsXB && cand !== wsXA) {
      const f = cand.sent.filter((x) => x.indexOf('snap') >= 0 || x.indexOf('ws:attach:snap') === 0);
      if (f.length) { xFrames = f; break; }
      if (cand.readyState === 1 && i > 10) { xFrames = f; break; }
    }
  }
  obs('phaseX', { stoodWitness: xStood, frames: xFrames, attachSent: xFrames.indexOf('ws:attach:snap:wsfixture.lines') >= 0, spellingSent: xFrames.indexOf(xAlpha) >= 0 });
  // Phase Y: frames from the attached run reach the
  // entries the attach covered (review 6367145163,
  // architecture finding 3 and the inline Major, staged
  // and upheld). The page holds two spellings of one id;
  // another actor replaces the run in the window with
  // gamma, whose spelling the page has never held; the
  // attach rejoins the id to gamma's run, whose frames
  // travel under gamma's spelling. With two bare-form
  // candidates and no exact match, those frames must
  // still reach the covered entries - output and
  // closing alike - not fall to an unheld identity.
  const yA = [], yB = [];
  const yAlpha = 'ws:cmd:route:wsfixture.lines?alpha';
  const yBeta = 'ws:cmd:route:wsfixture.lines?beta';
  const yGamma = 'ws:cmd:route:wsfixture.lines?gamma';
  const wsY0 = FakeWebSocket.last;
  D2WS.subscribe(yAlpha, recorder(yA));
  await sleep(20);
  D2WS.subscribe(yBeta, recorder(yB));
  await sleep(20);
  wsY0.receive(env(yBeta, 'beta run line', { kind: 'output' }));
  wsY0.readyState = 3;
  if (wsY0.onclose) wsY0.onclose();
  await sleep(1400);
  const wsY = FakeWebSocket.last;
  const yRejoin = wsY.sent.filter((f) => f.indexOf('route') >= 0 || f.indexOf('ws:attach:route') === 0);
  wsY.receive(env(yGamma, 'gamma run line', { kind: 'output' }));
  await sleep(20);
  wsY.receive(env(yGamma, 'gamma closing', { kind: 'closing' }));
  await sleep(20);
  wsY.receive(env(yBeta, 'beta addressed line', { kind: 'output' }));
  await sleep(20);
  obs('phaseY', { rejoin: yRejoin, attachSent: yRejoin.indexOf('ws:attach:route:wsfixture.lines') >= 0, betaControlDelivered: yB.some((x) => x.raw === 'beta addressed line'), gammaOutputReached: yA.concat(yB).some((x) => x.raw === 'gamma run line'), gammaClosingReached: yA.concat(yB).some((x) => x.raw === 'gamma closing') });
  // Phase Z: the input handle after an attach rejoin
  // (review 6367145163, architecture finding 4, staged
  // and upheld). One held spelling; another actor's
  // gamma run stands after the window and its output
  // reaches the entry. A send through the page's
  // argument-qualified handle must name a spelling the
  // server accepts for the run the connection holds -
  // the bare id or the standing spelling - never the
  // superseded spelling, which the server refuses, so
  // the input reaches the run the output came from.
  const zA = [];
  const zAlpha = 'ws:cmd:snd:wsfixture.lines?alpha';
  const zGamma = 'ws:cmd:snd:wsfixture.lines?gamma';
  const zBare = 'ws:cmd:snd:wsfixture.lines';
  const wsZ0 = FakeWebSocket.last;
  D2WS.subscribe(zAlpha, recorder(zA));
  await sleep(20);
  wsZ0.receive(env(zAlpha, 'alpha run line', { kind: 'output' }));
  wsZ0.sent.length = 0;
  D2WS.send(zAlpha, 'early input');
  await sleep(20);
  const zEarly = wsZ0.sent.slice();
  wsZ0.readyState = 3;
  if (wsZ0.onclose) wsZ0.onclose();
  await sleep(1400);
  const wsZ = FakeWebSocket.last;
  const zRejoin = wsZ.sent.filter((f) => f.indexOf('snd') >= 0 || f.indexOf('ws:attach:snd') === 0);
  wsZ.receive(env(zGamma, 'gamma run line', { kind: 'output' }));
  await sleep(20);
  wsZ.sent.length = 0;
  D2WS.send(zAlpha, 'late input');
  await sleep(20);
  const zLate = wsZ.sent.slice();
  obs('phaseZ', { rejoin: zRejoin, attachSent: zRejoin.indexOf('ws:attach:snd:wsfixture.lines') >= 0, gammaOutputDelivered: zA.some((x) => x.raw === 'gamma run line'), earlySendNamesAlpha: zEarly.indexOf('send ' + zAlpha + ' early input') >= 0, lateSendFrame: zLate.length ? zLate[0] : null, lateSendAcceptable: zLate.indexOf('send ' + zBare + ' late input') >= 0 || zLate.indexOf('send ' + zGamma + ' late input') >= 0, lateSendSuperseded: zLate.indexOf('send ' + zAlpha + ' late input') >= 0 });
  // Phase AA: an explicit resubscribe re-declares the
  // entry's own spelling, so the recorded standing
  // spelling from before it is spent (comment
  // 4943896277 on PR 466, staged and upheld). While
  // gamma stands observed, a send addresses gamma -
  // phase Z's ground. The resubscribe then emits the
  // entry's own spelling, live restart and inactive
  // revival alike, and from that emission the entry's
  // own spelling is the standing one: a send after it
  // names the entry's own spelling, never the recorded
  // one the resubscribe superseded, which the server
  // now refuses because the connection holds the entry.
  const aaAlpha = 'ws:cmd:inv:wsfixture.lines?alpha';
  const aaGamma = 'ws:cmd:inv:wsfixture.lines?gamma';
  const wsAA = FakeWebSocket.last;
  D2WS.subscribe(aaAlpha, function () {});
  await sleep(20);
  wsAA.receive(env(aaAlpha, 'alpha run line', { kind: 'output' }));
  wsAA.receive(env(aaGamma, 'gamma run line', { kind: 'output' }));
  await sleep(20);
  wsAA.sent.length = 0;
  D2WS.send(aaAlpha, 'before');
  await sleep(20);
  const aaBefore = wsAA.sent.slice();
  wsAA.sent.length = 0;
  D2WS.resubscribe(aaAlpha);
  await sleep(20);
  const aaResub = wsAA.sent.slice();
  wsAA.sent.length = 0;
  D2WS.send(aaAlpha, 'after');
  await sleep(20);
  const aaAfter = wsAA.sent.slice();
  const abAlpha = 'ws:cmd:rinv:wsfixture.lines?alpha';
  const abGamma = 'ws:cmd:rinv:wsfixture.lines?gamma';
  D2WS.subscribe(abAlpha, function () {});
  await sleep(20);
  wsAA.receive(env(abAlpha, 'alpha run line', { kind: 'output' }));
  wsAA.receive(env(abGamma, 'gamma run line', { kind: 'output' }));
  await sleep(20);
  D2WS.unsubscribe(abAlpha);
  await sleep(20);
  wsAA.sent.length = 0;
  D2WS.resubscribe(abAlpha);
  await sleep(20);
  const abRev = wsAA.sent.slice();
  wsAA.sent.length = 0;
  D2WS.send(abAlpha, 'revived');
  await sleep(20);
  const abAfter = wsAA.sent.slice();
  obs('phaseAA', { beforeNamesGamma: aaBefore.indexOf('send ' + aaGamma + ' before') >= 0, resubPair: aaResub.length === 2 && aaResub[0] === 'unsubscribe ' + aaAlpha && aaResub[1] === aaAlpha, afterNamesAlpha: aaAfter.indexOf('send ' + aaAlpha + ' after') >= 0, revEmitted: abRev.indexOf(abAlpha) >= 0, revAfterNamesAlpha: abAfter.indexOf('send ' + abAlpha + ' revived') >= 0 });
  // Phase AB: a revival while disconnected must replay
  // the entry's own spelling (issue 480). The entry
  // lapses while the replacement's spelling stands
  // recorded against it (phase AA's revival shape),
  // the socket drops, and the resubscribe lands while
  // no socket is open: the offline branch opens the
  // socket and the replay carries the entry. The
  // recorded spelling must be spent by that revival,
  // exactly as the emission path spends it, or the
  // replay's second pass sends the replacement's
  // spelling and the revived run carries the other
  // actor's arguments. A control entry with no foreign
  // spelling recorded rides the same drop and revival
  // and must replay its own spelling on either code.
  const ab2Alpha = 'ws:cmd:off:wsfixture.lines?alpha';
  const ab2Gamma = 'ws:cmd:off:wsfixture.lines?gamma';
  const ctlAlpha = 'ws:cmd:ctl:wsfixture.lines?alpha';
  const wsAB0 = FakeWebSocket.last;
  D2WS.subscribe(ab2Alpha, function () {});
  D2WS.subscribe(ctlAlpha, function () {});
  await sleep(20);
  wsAB0.receive(env(ab2Alpha, 'alpha run line', { kind: 'output' }));
  wsAB0.receive(env(ab2Gamma, 'gamma run line', { kind: 'output' }));
  wsAB0.receive(env(ctlAlpha, 'control run line', { kind: 'output' }));
  await sleep(20);
  wsAB0.sent.length = 0;
  D2WS.send(ab2Alpha, 'before');
  await sleep(20);
  const ab2Before = wsAB0.sent.slice();
  D2WS.unsubscribe(ab2Alpha);
  D2WS.unsubscribe(ctlAlpha);
  await sleep(20);
  wsAB0.readyState = 3;
  if (wsAB0.onclose) wsAB0.onclose();
  await sleep(20);
  D2WS.resubscribe(ab2Alpha);
  D2WS.resubscribe(ctlAlpha);
  await sleep(400);
  const wsAB1 = FakeWebSocket.last;
  const ab2Replay = wsAB1 === wsAB0 ? [] : wsAB1.sent.filter((f) => f.indexOf('off') >= 0);
  const ctlReplay = wsAB1 === wsAB0 ? [] : wsAB1.sent.filter((f) => f.indexOf('ctl') >= 0);
  obs('phaseAB', { beforeNamesGamma: ab2Before.indexOf('send ' + ab2Gamma + ' before') >= 0, replayFrames: ab2Replay, replayNamesAlpha: ab2Replay.indexOf(ab2Alpha) >= 0, replayNamesGamma: ab2Replay.indexOf(ab2Gamma) >= 0, controlReplay: ctlReplay, controlNamesOwn: ctlReplay.indexOf(ctlAlpha) >= 0 });
  // Phase AB, attach arm: a LIVE entry, stood at the
  // drop with the replacement's spelling recorded, is
  // resubscribed while the socket is down (CodeRabbit
  // comment 4947037898 on PR 482, staged and upheld).
  // Its stamps survive the resubscribe, so the replay
  // only attaches - it declares nothing - and the
  // recorded spelling is still the standing one the
  // connection holds the run under: the revival must
  // keep it, or a send after the rejoin addresses the
  // entry's own superseded spelling, which the server
  // refuses. The spend belongs only to revivals whose
  // replay declares, as the lapsed arm above.
  const atAlpha = 'ws:cmd:att:wsfixture.lines?alpha';
  const atGamma = 'ws:cmd:att:wsfixture.lines?gamma';
  const wsAT0 = FakeWebSocket.last;
  D2WS.subscribe(atAlpha, function () {});
  await sleep(20);
  wsAT0.receive(env(atAlpha, 'alpha run line', { kind: 'output' }));
  wsAT0.receive(env(atGamma, 'gamma run line', { kind: 'output' }));
  await sleep(20);
  wsAT0.sent.length = 0;
  D2WS.send(atAlpha, 'before');
  await sleep(20);
  const atBefore = wsAT0.sent.slice();
  wsAT0.readyState = 3;
  if (wsAT0.onclose) wsAT0.onclose();
  await sleep(20);
  D2WS.resubscribe(atAlpha);
  await sleep(400);
  const wsAT1 = FakeWebSocket.last;
  const atReplay = wsAT1 === wsAT0 ? [] : wsAT1.sent.filter((f) => f === 'ws:attach:att:wsfixture.lines' || f.indexOf('ws:cmd:att:') === 0);
  wsAT1.sent.length = 0;
  D2WS.send(atAlpha, 'after');
  await sleep(20);
  const atAfter = wsAT1.sent.slice();
  obs('phaseABattach', { beforeNamesGamma: atBefore.indexOf('send ' + atGamma + ' before') >= 0, replayFrames: atReplay, attachOnly: atReplay.length === 1 && atReplay[0] === 'ws:attach:att:wsfixture.lines', afterNamesGamma: atAfter.indexOf('send ' + atGamma + ' after') >= 0, afterNamesAlpha: atAfter.indexOf('send ' + atAlpha + ' after') >= 0 });
  // Phase AB, closing arm: the resubscribe lands while
  // the socket is CLOSING, before the close snapshot
  // finalizes the standing stamp (CodeRabbit comment
  // 4947761992 on PR 482, staged and upheld). The entry
  // was declared on this very socket, so its stamp
  // still describes the previous connection and reads
  // clear - but it holds transmission on the socket
  // now closing and will stand at the snapshot, so its
  // replay attaches and the recorded spelling is still
  // the standing one: the spend must not judge the
  // unfinished stamp alone.
  const clAlpha = 'ws:cmd:cls:wsfixture.lines?alpha';
  const clGamma = 'ws:cmd:cls:wsfixture.lines?gamma';
  const wsCL0 = FakeWebSocket.last;
  D2WS.subscribe(clAlpha, function () {});
  await sleep(20);
  wsCL0.receive(env(clAlpha, 'alpha run line', { kind: 'output' }));
  wsCL0.receive(env(clGamma, 'gamma run line', { kind: 'output' }));
  await sleep(20);
  wsCL0.sent.length = 0;
  D2WS.send(clAlpha, 'before');
  await sleep(20);
  const clBefore = wsCL0.sent.slice();
  wsCL0.readyState = 2;
  await sleep(20);
  D2WS.resubscribe(clAlpha);
  await sleep(20);
  wsCL0.readyState = 3;
  if (wsCL0.onclose) wsCL0.onclose();
  await sleep(1400);
  const wsCL1 = FakeWebSocket.last;
  const clReplay = wsCL1 === wsCL0 ? [] : wsCL1.sent.filter((f) => f === 'ws:attach:cls:wsfixture.lines' || f.indexOf('ws:cmd:cls:') === 0);
  wsCL1.sent.length = 0;
  D2WS.send(clAlpha, 'after');
  await sleep(20);
  const clAfter = wsCL1.sent.slice();
  obs('phaseABclosing', { beforeNamesGamma: clBefore.indexOf('send ' + clGamma + ' before') >= 0, replayFrames: clReplay, attachOnly: clReplay.length === 1 && clReplay[0] === 'ws:attach:cls:wsfixture.lines', afterNamesGamma: clAfter.indexOf('send ' + clGamma + ' after') >= 0, afterNamesAlpha: clAfter.indexOf('send ' + clAlpha + ' after') >= 0 });
  // Phase AB, rejoined arm: a deduplicated sibling,
  // marked rejoined by an attach rejoin, lapses on the
  // new socket and is resubscribed while that socket
  // is closing - after the lapse, before the close
  // snapshot (CodeRabbit comment 4948692578 on PR 482,
  // staged and upheld). The revival clears its
  // transmitted and standing stamps but must clear the
  // rejoined mark with them: the snapshot judges
  // standing as live and (transmitted or rejoined),
  // and a stale rejoined mark would name the revived
  // entry stood, so its replay attaches for the id
  // instead of declaring the entry's own spelling -
  // the revival is a new declaration and the next
  // connection must start it with its own spelling,
  // never an attach.
  const rjAlpha = 'ws:cmd:rjc:wsfixture.lines?alpha';
  const rjBeta = 'ws:cmd:rjc:wsfixture.lines?beta';
  const rjAttach = 'ws:attach:rjc:wsfixture.lines';
  const wsRJ0 = FakeWebSocket.last;
  D2WS.subscribe(rjAlpha, function () {});
  await sleep(20);
  D2WS.subscribe(rjBeta, function () {});
  await sleep(20);
  wsRJ0.receive(env(rjBeta, 'beta run line', { kind: 'output' }));
  wsRJ0.readyState = 3;
  if (wsRJ0.onclose) wsRJ0.onclose();
  await sleep(1400);
  const wsRJ1 = FakeWebSocket.last;
  const rjRejoin = wsRJ1.sent.filter((f) => f === rjAttach || f.indexOf('ws:cmd:rjc:') === 0);
  D2WS.unsubscribe(rjBeta);
  await sleep(20);
  // Beta's leave ends every entry held under the id
  // (437's phase T dual, merged and standing), alpha
  // included - so the sibling's standing is
  // established afresh after the leave, on its own
  // holding: alpha re-declares on the rejoin socket
  // before the closing window opens.
  wsRJ1.sent.length = 0;
  D2WS.resubscribe(rjAlpha);
  await sleep(20);
  const rjAlphaRedeclared = wsRJ1.sent.indexOf(rjAlpha) >= 0;
  wsRJ1.readyState = 2;
  await sleep(20);
  D2WS.resubscribe(rjBeta);
  await sleep(20);
  wsRJ1.readyState = 3;
  if (wsRJ1.onclose) wsRJ1.onclose();
  await sleep(1400);
  const wsRJ2 = FakeWebSocket.last;
  const rjReplay = wsRJ2 === wsRJ1 ? [] : wsRJ2.sent.filter((f) => f === rjAttach || f.indexOf('ws:cmd:rjc:') === 0);
  obs('phaseABrejoined', { rejoinFrames: rjRejoin, rejoinAttachOnly: rjRejoin.length === 1 && rjRejoin[0] === rjAttach, alphaRedeclared: rjAlphaRedeclared, replayFrames: rjReplay, betaDeclared: rjReplay.indexOf(rjBeta) >= 0, replayAttachAndBeta: rjReplay.length === 2 && rjReplay[0] === rjAttach && rjReplay[1] === rjBeta });
  // Phase AC, issue 545 PR 558 review 6399668608: command
  // output that is JSON carrying refusal_kind send is output,
  // told by the envelope kind, never by its own fields. The
  // whole line must reach runCommand beside its neighbours.
  const wsAC = FakeWebSocket.last;
  let ac = null;
  const pAC = D2WS.runCommand('wsfixture.lines ac', { identity: 'demoac' });
  pAC.then((v) => { ac = { resolved: v }; }, (e) => { ac = { rejected: e && e.kind }; });
  await sleep(30);
  const acId = 'ws:cmd:demoac:wsfixture.lines?ac';
  wsAC.receive(env(acId, 'before json', { kind: 'output' }));
  wsAC.receive(env(acId, '{"refusal_kind":"send","note":"genuine output"}', { kind: 'output' }));
  wsAC.receive(env(acId, '{"kind":"refusal","refusal_kind":"send"}', { kind: 'output' }));
  wsAC.receive(env(acId, 'after json', { kind: 'output' }));
  wsAC.receive(env(acId, "Command 'wsfixture.lines' finished - stream ended", { kind: 'closing' }));
  await sleep(50);
  obs('phaseAC', { resolved: ac && ac.resolved, rejected: ac && ac.rejected });
  // Phase AD, issue 545, Ryan's ruling 18 Dec 2026: a
  // session_ended refusal retires the whole group
  // client-side. The server can refuse only the held
  // identity (beta); the superseded sibling alpha must not
  // replay an attach for the id on reconnect, or a fresh
  // session standing by then rejoins a detached run.
  const adAlpha = 'ws:cmd:adc:wsfixture.lines?alpha';
  const adBeta = 'ws:cmd:adc:wsfixture.lines?beta';
  const wsAD0 = FakeWebSocket.last;
  D2WS.subscribe(adAlpha, function () {});
  await sleep(20);
  wsAD0.receive(env(adAlpha, 'alpha line', { kind: 'output' }));
  D2WS.subscribe(adBeta, function () {});
  D2WS.subscribe('ws:cmd@ws545.live', function () {});
  await sleep(20);
  wsAD0.receive(env(adBeta, 'beta line', { kind: 'output' }));
  wsAD0.receive(env('ws:cmd@ws545.live', 'live line', { kind: 'output' }));
  const adStood = wsAD0.sent.indexOf(adAlpha) >= 0 && wsAD0.sent.indexOf(adBeta) >= 0;
  wsAD0.receive(env(adBeta, 'Subscription refused: the helper login session has ended', { kind: 'refusal', refusal_kind: 'subscription', session_ended: 1 }));
  await sleep(20);
  wsAD0.readyState = 3;
  if (wsAD0.onclose) wsAD0.onclose();
  await sleep(1400);
  const wsAD1 = FakeWebSocket.last;
  const adReplay = wsAD1 === wsAD0 ? [] : wsAD1.sent.filter((f) => f.indexOf('adc:wsfixture') >= 0);
  const adControl = wsAD1 !== wsAD0 && wsAD1.sent.indexOf('ws:cmd@ws545.live') >= 0;
  obs('phaseAD', { stood: adStood, groupReplay: adReplay, controlReplayed: adControl });
  D2WS.close();
  process.exit(0);
})().catch((err) => { obs('driverError', String(err && err.message || err)); process.exit(0); });
