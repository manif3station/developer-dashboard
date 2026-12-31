// websocket.js - D2WS, the Developer Dashboard WebSocket bridge.
//
// One shared socket per page, however many subscriptions the page
// holds. A page loads this library, calls D2WS.connect once, and
// then subscribes to stream identities (a collector log, the
// all-collectors status stream, a dotted command) with a handler
// per identity. The library owns the connection: it derives the
// socket scheme from the page's own protocol, reconnects on its
// own when the socket drops, and re-subscribes every live
// subscription on the new socket.
//
//   D2WS.connect({ port: 7531 });
//   D2WS.subscribe('ws:collectors', function (frame) { ... });
//   D2WS.subscribe('ws:collector:build', function (frame) { ... });
//   D2WS.unsubscribe('ws:collector:build');
//   D2WS.resubscribe('ws:collector:build');
//   D2WS.onstate(function (state) { ... });
//   D2WS.send('ws:cmd@skill.command', 'ping');
//   D2WS.runCommand('skill.command').then(function (output) { ... });
//
// D2WS.runCommand(command, options) is the one-shot form of a
// command subscription: it subscribes to the command under a
// name (options.identity, or a generated unique name) - the
// command written as a command line, its first word the
// dotted command and the rest its argument text - collects
// the output lines as they arrive, and settles a promise when
// the documented closing line ends the stream - resolving with
// the complete output as one string, the closing line itself
// excluded, a final line without a newline included like any
// other. It rejects with an Error whose kind a caller can
// switch on - refused (the subscription was refused),
// connection (the socket closed while the call was pending -
// including the close the library itself makes when 45 seconds
// of silence marks the connection stale, so a call still
// silent at the stale mark rejects this way, carrying the
// output collected before the silence; a close event that
// has not arrived within five seconds is completed by the
// library's own bounded watchdog, below), timeout
// (options.timeoutMs
// elapsed; absent, the helper sets no timeout of its own),
// cancelled (options.signal, an AbortSignal, aborted; an
// already-aborted signal rejects before anything is
// subscribed), failed (the command itself failed: the
// closing envelope's structural exit_code / signal fields,
// numeric or null, never the closing text, name a non-zero
// code or a signal death; the rejection carries exitCode
// and signal, one of them null, beside the output - only
// exit_code 0 resolves), error (the stream closed with the
// output-could-not-be-read closing line, or the closing
// envelope declares the exit status unknown, no code
// invented; unknown is never a success. The server's own
// unknown closing carries both fields null, and the bridge
// reads unknown at that breadth and wider: either status
// field present with no numeric code and no numeric signal,
// a status field standing neither null nor a number, or the
// unknown-status closing line itself. Only a closing with
// no status fields at all, the older protocol, resolves on
// its finished line) or invalid (the call
// itself was malformed - no command string - and nothing was
// subscribed) - and every rejection carries the output
// collected before the outcome on its output property, an
// empty string when nothing arrived. A call under a supplied
// name follows the replacement run a later subscription under
// that name declares for the same command with different
// arguments, receiving the replacement's output in full once
// the replacement stands; a refused replacement leaves the
// call on its own run, untouched. On
// every outcome the call cleans up after itself: its handler
// and its state handler are removed, the call leaves the
// identity (by the unsubscribe verb where the server still
// holds the subscription and no other one-shot call is still
// pending on it and no handler of the page's own stands on
// the identity or its group - the page's independently owned
// interest is never the call's to leave, so a shared entry
// stays live and a reconnect replay still carries it; the
// server's own ending of a completed or refused subscription
// needs no verb and answers one with a refusal), and the
// subscription entry it created is deleted once nothing
// remains registered on it, while a handler of the page's
// own on a shared identity is left registered and
// untouched. The cleanup detaches the subscription only: it
// does not stop the run, which continues for any remaining
// listener and, with none, ends under the server's idle rule.
// An explicit D2WS.close() settles every pending call as a
// connection failure.
//
// A state handler registered with onstate after the connection
// already has a state is told the current state immediately, so
// a late subscriber is never left guessing; a handler registered
// before the first state fires hears the states as they come.
// While the bridge is down the disconnected condition stands
// beside the last state, and a late handler is told
// disconnected first, then the standing state - never
// reconnecting alone.
// D2WS.send reports its outcome in its return value: true when
// the frame went on the wire, false when the socket was not open
// and nothing was sent. A failed send is never dropped silently
// and never queued for later - the caller decides what to do
// with the false.
//
// Handlers receive one frame object per frame: { raw, json },
// where raw is the frame text and json is the parsed JSON value
// when the frame parses as JSON, otherwise null.
//
// Routing: every frame the server sends on a subscription
// travels in a JSON envelope carrying the subscription's
// identity and its payload, the payload keeping its nature (a
// text line stays a string, a JSON snapshot stays a value). The
// library routes on the envelope identity alone and delivers
// the payload unwrapped, so each handler hears only its own
// subscription. One identity has two spellings: a command
// subscription whose name is the command itself can be written
// in the long form (ws:cmd:<command>:<command>) or the short
// form (ws:cmd@<command>), and the server treats the two as one
// subscription whose frames travel under the short form. The
// library canonicalises that pair the same way wherever an
// identity enters or leaves it, so a page may subscribe with
// either spelling and hear the stream. A refusal travels in an envelope naming the
// identity it answers and carrying kind "refusal" with a
// refusal_kind of "subscription" or "send" (issue 389): it is
// delivered to that subscription's handlers (with the envelope
// itself as the frame's json, so the caller can see which
// identity was refused); a subscription refusal marks the
// subscription not-live, so a reconnect does not re-send it,
// while a send refusal leaves the subscription live. One
// exception: a resubscribe first unsubscribes the previous
// subscription, and when the server no longer holds it (the
// ended case) the refusal that answers that unsubscribe is
// stale for the subscription the resubscribe has just opened,
// so it is delivered without clearing the new liveness.
// On a reconnect, a colon-form command subscription rejoins
// its id rather than re-sending a spelling (issue 437): the
// replay sends the attach form
// (ws:attach:<name>:<command>), which names the id, claims
// no arguments, and joins whatever run stands - a run
// replaced inside the disconnect window under arguments no
// frame here observed survives it, and so does a run whose
// replacement was observed before the drop, which the
// window may have replaced again since. The server refuses an
// attach that finds nothing standing, by name through the
// refusal channel, and that refusal marks the subscription
// not-live like any subscription refusal. A replacement the
// page declares while the socket is down is never carried
// by the replay: it follows the rejoin as its own explicit
// subscribe, replacing in the open. The frame
// that ends a run carries kind "closing" and is delivered the
// same way, so consumers settle on the field, never on the
// closing text. Classification is on the kind field only:
// output whose text begins with a refusal prefix, or carries
// the closing line, is delivered as the output it is.
// The one frame that is not an envelope is the connection-level
// protocol error, which answers to no identity and is delivered
// nowhere. The server also sends a liveness envelope under the
// reserved ws:liveness identity when a connection has been
// quiet for 15 seconds; any frame at all resets this library's
// clock, and 45 seconds of silence marks the connection stale
// through onstate and closes it (issue 549), so the standing
// reconnect replaces it instead of a half-open socket standing
// for ever. A transport can also stand in CLOSING and deliver
// its close event very late, or never - measured on Windows,
// where a raw close was answered in 2 ms and the built-in
// client's close event took about 28.8 seconds, the run's
// output lost meanwhile. So every close this library asks
// for, every error whose close has not followed, and every
// socket found standing in CLOSING carries a five second
// watchdog: if the close event has not arrived by then, the
// library runs the close event's own path itself, once -
// pending calls settle as a connection failure carrying what
// they collected, the disconnected state is surfaced and the
// reconnect delay follows the bounded exponential backoff,
// and the subscriptions replay. A close event inside the
// bound is untouched, a late one publishes and arms nothing,
// and an explicit D2WS.close() is never completed this way:
// the page that closed the library stays closed. One form is
// never replayed after a stale close (issue 549): the short
// form has no attach, so re-sending it is an ordinary
// subscription, and where its run finished during the
// silence that starts a fresh run and repeats its side
// effects unasked. A short-form entry standing at the stale
// close ends there, its handlers kept; only a fresh page
// declaration - in the window or after the reconnect -
// sends it again. A server liveness eviction, close code
// 4001 with reason d2-liveness, ends it the same way, and so
// does a server output overflow, 4002 d2-overflow, where the
// stream was discarded rather than silent: the code is what
// distinguishes either from an ordinary drop. The
// read-only ws:cmd@d2.ws.status alone replays either way.
// Named attach and collector replay, and a normal drop, are
// untouched.
(function (global) {
  'use strict';

  var LIVENESS_IDENTITY = 'ws:liveness';
  var STALE_AFTER_MS = 45000;
  var CLOSE_WATCHDOG_MS = 5000;

  // Identity dictionaries are null-prototype (issue 728):
  // a bare inherited-member identity (__proto__, constructor,
  // toString, any Object.prototype member) is an ordinary own
  // entry or plainly absent, never an inherited member a
  // frame could stamp wireSpelling, live or serverEnded onto.
  // The prefixed and newline-keyed dictionaries below hold
  // the same shape as belt and braces.
  var subscriptions = Object.create(null);    // identity -> { handlers: [], live: bool }
  var stateHandlers = [];
  var pendingRunCalls = [];  // D2WS.runCommand calls still pending
  // Set only while a one-shot call makes its own subscribe,
  // so the entry can tell the call's handler from a handler
  // of the page's own (issue 549). The library's other
  // internal handlers - watches, deferred tracks, the
  // re-stand watcher - never travel through subscribe, so
  // pageHandlers holds the page's interest alone, never a
  // count of everything registered.
  var callSubscribing = false;

  function pageInterestOn(identity) {
    var sub = subscriptions[identity];
    return !!(sub && sub.pageHandlers && sub.pageHandlers.length);
  }
  var currentState = null;   // the last state fired, for late onstate replay
  // Issue 547: disconnected is a standing condition, not only
  // a transition. It fires beside reconnecting, which then
  // stands as the last state fired, so the condition is held
  // apart from currentState: a handler registered late, while
  // the bridge is down, is replayed disconnected first and
  // the standing state after it, never reconnecting alone.
  // An open clears it; a user close clears it with the rest.
  var bridgeDown = false;
  var stateDispatch = 0;

  // The canonical form of a subscription identity: the long
  // form of a command subscription whose name is the command
  // itself (ws:cmd:<command>:<command>, with any arguments
  // suffix kept) canonicalises to the short form
  // (ws:cmd@<command>), the spelling the server sends that
  // producer's frames under. Every other identity is its own
  // canonical form.
  function canonicalIdentity(identity) {
    if (typeof identity !== 'string') return identity;
    var m = /^ws:cmd:([^:]+):([^?]+)(?:\?([\s\S]*))?$/.exec(identity);
    if (!m || m[1] !== m[2]) return identity;
    return 'ws:cmd@' + m[2] + (m[3] ? '?' + m[3] : '');
  }

  // The identity without its argument part. Two spellings
  // that agree here address the same standing run: the
  // server carries a connected subscriber over when a run
  // is replaced under different arguments, so later frames
  // for one subscription can arrive under a spelling whose
  // arguments differ from the spelling subscribed with.
  function bareForm(identity) {
    var q = identity.indexOf('?');
    return q < 0 ? identity : identity.slice(0, q);
  }

  // The attach form of a colon-form command identity
  // (issue 437): ws:attach:<name>:<command> - the id named
  // with no arguments claimed, so a reconnect replay can
  // join the run standing under the id without any chance
  // of replacing it. Only the colon form has an attach
  // form; the short form's runs are keyed by their full
  // spelling and stand outside the id rule.
  // Input: canonical command identity and optional attempt number.
  // Output: attach identity, using query metadata when its name has '#'.
  function attachForm(identity, attemptId) {
    var form = 'ws:attach:' + bareForm(identity).slice('ws:cmd:'.length);
    if (attemptId === undefined || attemptId === null) return form;
    return form.indexOf('#') >= 0
      ? form + '?attach_attempt_id=' + attemptId
      : form + '#' + attemptId;
  }

  // An attach attempt owns the refusal it can receive and the
  // entries it may carry. Keep these records separate from the
  // previous-close snapshot: an open-socket restoration is still
  // attached after that snapshot is cleared. Retain at most the latest
  // refusal record for each base identity; the wire identity distinguishes
  // late replies from an earlier attempt.
  var attachAttempts = Object.create(null);
  var attachedRecipients = Object.create(null);
  var attachAttemptSeq = 0;
  // rememberAttach(identity, target, recipients, fallbackAllowed)
  // Registers one attach refusal record for a base command identity.
  // Input: canonical identity, fallback target, recipient identities, and
  //        whether a no-run refusal may redeclare the target.
  // Output: the latest socket-scoped record for that base identity.
  function rememberAttach(identity, target, recipients, fallbackAllowed) {
    var baseIdentity = attachForm(identity);
    var priorAttempt = attachAttempts[baseIdentity];
    var hasOutstanding = !!(priorAttempt && priorAttempt.socket === socket);
    var attemptNumber = ++attachAttemptSeq;
    var needsLiteralHashMetadata = identity.indexOf('#') >= 0;
    var wireIdentity = hasOutstanding || needsLiteralHashMetadata
      ? attachForm(identity, attemptNumber) : baseIdentity;
    var record = { socket: socket, target: target, recipients: recipients.slice(),
      fallbackAllowed: !!fallbackAllowed, baseIdentity: baseIdentity,
      wireIdentity: wireIdentity, sequence: attemptNumber, cancelled: false };
    attachAttempts[baseIdentity] = record;
    record.recipients.forEach(function (key) { attachedRecipients[key] = socket; });
    return record;
  }
  // forgetAttachTarget(identity)
  // Removes one subscription from attach fallback and recipient state.
  // Input: the exact canonical subscription identity being withdrawn or
  //        freshly declared.
  // Output: nothing; a shared refusal record is retained for its remaining
  //         live recipients, without fallback authority for the old target.
  function forgetAttachTarget(identity) {
    delete attachedRecipients[identity];
    Object.keys(attachAttempts).forEach(function (attachIdentity) {
      var attempt = attachAttempts[attachIdentity];
      if (attempt.target === identity) {
          attempt.target = null;
          attempt.fallbackAllowed = false;
      }
      attempt.recipients = attempt.recipients.filter(function (recipient) {
        return recipient !== identity;
      });
      if (!attempt.target && attempt.recipients.length) {
        attempt.target = attempt.recipients[0];
      }
      if (!attempt.target || !attempt.recipients.length) {
        attempt.target = null;
        attempt.fallbackAllowed = false;
        attempt.cancelled = true;
      }
    });
  }
  // takeAttach(identity, source)
  // Claims the latest refusal record that matches the exact wire attempt.
  // Input: echoed attach identity and the socket that received its refusal.
  // Output: current record, stale marker, or null when no bridge record exists.
  function takeAttach(identity, source) {
    var metadataMatch = /^([\s\S]*)\?attach_attempt_id=([0-9]{1,20})$/.exec(identity);
    var suffixMatch = metadataMatch ? null : /^([\s\S]*)#([0-9]{1,20})$/.exec(identity);
    var baseIdentity = metadataMatch ? metadataMatch[1]
      : (suffixMatch ? suffixMatch[1] : identity);
    var record = attachAttempts[baseIdentity];
    if (!record) return null;
    if (record.socket !== source || record.wireIdentity !== identity || record.consumed) {
      return { stale: true };
    }
    record.consumed = true;
    return record;
  }
  function clearAttachState() {
    attachAttempts = Object.create(null);
    attachedRecipients = Object.create(null);
  }

  function isColonCmd(identity) {
    return identity.indexOf('ws:cmd:') === 0;
  }

  // The held key a frame's identity answers to: the exact
  // key when held, otherwise the one held key sharing the
  // frame's bare identity, otherwise the identity itself
  // (held nowhere, and the frame is delivered nowhere).
  // The bare fallback is for named identities only
  // (ws:cmd:<name>:<command>), whose runs the server
  // replaces under one name, carrying the subscribers
  // over. The short form (ws:cmd@<command>) names its run
  // by the command and its arguments together, and
  // different arguments run side by side: a frame under
  // different arguments is a different run's frame and
  // resolves nowhere here.
  function resolveKey(identity) {
    if (subscriptions[identity]) return identity;
    if (identity.indexOf('ws:attach:') === 0) {
      // A frame answering an attach (its refusal) names the
      // attach spelling, which no entry is held under: it
      // answers to the entries the attach covered - the
      // held entries of the id it names that stood at the
      // drop, whose rejoin the attach was. Where exactly
      // one stood, it is that entry. The group's latest
      // declaration is never the answer on its own: a
      // declaration made inside the window is the group's
      // latest and the attach did not cover it - it
      // travelled as its own explicit subscribe and stands
      // or falls by its own answer.
      var target = 'ws:cmd:' + identity.slice('ws:attach:'.length);
      var cands = Object.keys(subscriptions).filter(function (key) {
        return bareForm(key) === target;
      });
      if (cands.length === 1) return cands[0];
      if (cands.length > 1) {
        var stood = cands.filter(function (key) {
          return subscriptions[key].live && subscriptions[key].stoodAtClose;
        });
        if (stood.length) return stood[0];
        var latest = latestByGroup[target.split(':')[2] + '\n'
          + identityBaseCommand(target)];
        if (latest && cands.indexOf(latest) >= 0) return latest;
      }
      return identity;
    }
    var bare = bareForm(identity);
    if (bare.indexOf('ws:cmd@') === 0) {
      return identity;
    }
    var matches = Object.keys(subscriptions).filter(function (key) {
      return bareForm(key) === bare;
    });
    return matches.length === 1 ? matches[0] : identity;
  }
  var socket = null;
  var connecting = false;
  var closedByUser = false;
  var reconnectTimer = null;
  // Issue 547: the reconnect delay doubles on consecutive
  // failures, from one second to a thirty second cap, and a
  // successful open resets it. A bridge that cannot connect -
  // a refused wss certificate is the staged case - must never
  // retry flat every second for ever.
  var reconnectDelay = 1000;
  // The count of close paths run, in order: a socket
  // whose close path is no longer the latest has no
  // recovery decision left to publish or arm.
  var closePathGeneration = 0;
  // Bumped by an explicit D2WS.close(), so a close
  // watchdog armed before it - including one whose socket
  // the close path already detached, out of the explicit
  // close's reach - can never complete a close in a later
  // session (issue 549).
  var watchdogSession = 0;
  var connectOptions = {};
  var hasConnected = false;
  var lastFrameAt = 0;
  var stale = false;
  var staleTimer = null;

  // The stale clock needs an interval timer. A browser window
  // always has one; a harness window may not, so fall back to
  // the ambient global timer when the window lacks its own -
  // and if neither exists the clock simply never starts.
  var setIntervalFn = typeof global.setInterval === 'function'
    ? global.setInterval
    : (typeof setInterval === 'function' ? setInterval : null);
  var clearIntervalFn = typeof global.clearInterval === 'function'
    ? global.clearInterval
    : (typeof clearInterval === 'function' ? clearInterval : null);

  function scheme() {
    return global.location && global.location.protocol === 'https:' ? 'wss:' : 'ws:';
  }

  function endpoint() {
    if (connectOptions.url) return connectOptions.url;
    var host = global.location && global.location.hostname ? global.location.hostname : '127.0.0.1';
    var port = connectOptions.port || 7531;
    return scheme() + '//' + host + ':' + port;
  }

  function deliverState(fn, state) {
    try { fn(state); } catch (err) {
      if (global.console && typeof global.console.error === 'function') {
        global.console.error('D2WS: a connection state handler threw for state', state, err);
      }
    }
  }

  // A state callback can synchronously close the bridge or fire a
  // newer state. Stop the superseded snapshot before it reaches the
  // handlers that follow the callback.
  function dispatchState(state) {
    var dispatch = ++stateDispatch;
    var handlers = stateHandlers.slice();
    for (var i = 0; i < handlers.length; i++) {
      if (dispatch !== stateDispatch) return;
      deliverState(handlers[i], state);
    }
  }

  function fireState(state) {
    if (state === 'disconnected') bridgeDown = true;
    else if (state === 'open' || state === 'reconnected') bridgeDown = false;
    currentState = state;
    dispatchState(state);
  }

  function deliver(identity, frame, envelope, sourceToken) {
    var sub = subscriptions[identity];
    if (!sub || !sub.live) return;
    // The stale-leave counts are retired only by a
    // frame of the current declaration. A frame of an
    // earlier run can be written ahead of the leave's
    // refusal in the connection's queue, and retiring
    // on it would leave the refusal to reach the
    // accepted call; but the current run's closing
    // line is its own by construction - an earlier
    // run's closing line never arrives under the
    // identity once the subscription has moved - and
    // it is generated after the verb that followed the
    // leave, so the leave's response, if one was owed,
    // has already arrived ahead of it in wire order.
    // The closing line therefore retires the counts:
    // nothing a leave could answer can still arrive,
    // and a later refusal on this identity is genuine.
    // Classification here is on the frame's kind, stamped by
    // route() from the envelope: the retirement below is
    // judged on the retiring frame's kind, and the
    // confirmation guard asks only that the frame is not a
    // refusal (route() diverts subscription refusals to
    // deliverRefusal, so what reaches deliver() as a refusal
    // is a send refusal or a refusal deliverRefusal itself
    // passes on). The text tests stand only for a frame
    // whose envelope carried no kind, the pre-kind shape.
    if (sub.staleLeaveRefusals) {
      var closing = closingTexts(identity);
      if (frame.kind === 'closing'
        || (frame.kind === undefined
          && (frame.raw === closing.end || frame.raw === closing.error))) {
        delete sub.staleLeaveRefusals;
        notifyShieldHolders(identity, 'silent', false);
      }
    }
    var runId = envelope && envelope.run_id;
    var envelopeIdentity = envelope && envelope.identity;
    var groupRunIsOlder = false;
    if (typeof runId === 'string' && runId !== ''
      && identity.indexOf('ws:cmd:') === 0) {
      var runSequenceMatch = /^(.*)-([0-9]+)$/.exec(runId);
      if (runSequenceMatch) {
        var runGroup = identity.split(':')[2] + '\n' + identityBaseCommand(identity);
        var runSeries = runSequenceMatch[1];
        var runSequence = Number(runSequenceMatch[2]);
        var latestGroupRun = latestGroupRuns[runGroup];
        if (latestGroupRun && latestGroupRun.series === runSeries
          && runSequence < latestGroupRun.sequence) {
          groupRunIsOlder = true;
        } else if (!latestGroupRun || latestGroupRun.series !== runSeries
          || runSequence > latestGroupRun.sequence) {
          latestGroupRuns[runGroup] = { series: runSeries, sequence: runSequence };
        }
      }
    }
    var frameNamesIdentity = !envelopeIdentity || envelopeIdentity === identity
      || (identity.indexOf('ws:cmd:') === 0
        && envelopeIdentity.indexOf('ws:cmd:') === 0
        && bareForm(envelopeIdentity) === bareForm(identity));
    var correlatedRunId = correlatedDeclarationRunIds[identity];
    if (identity.indexOf('ws:cmd:') === 0
      && frameNamesIdentity
      && !pendingDeclarationIds[identity]
      && (!correlatedRunId || correlatedRunId === runId)
      && frame.kind !== 'refusal'
      && (frame.kind !== undefined
        || !/^(Subscription|Send) refused:/.test(frame.raw))
      && (typeof runId === 'string' && runId !== ''
        ? (!groupRunIsOlder && (!declaredRunIds[identity] || declaredRunIds[identity] !== runId))
        : !knownRunIds[identity])) {
      confirmedDeclarations[identity] = true;
      if (typeof runId === 'string' && runId !== '') knownRunIds[identity] = runId;
    }
    sub.handlers.slice().forEach(function (fn) {
      try { fn(frame, sourceToken); } catch (err) {
        if (global.console && typeof global.console.error === 'function') {
          global.console.error('D2WS: a subscription handler threw for', identity, err);
        }
      }
    });
  }

  function noteFrame(source) {
    // Only the standing socket proves itself alive (issue
    // 549): onmessage is never detached, so a frame already
    // in flight on an old socket can land after its successor
    // stands open and silent. It may still reach its handler,
    // but it advances no clock and publishes no state here -
    // the successor's stale bound is judged on frames the
    // successor itself received.
    if (source !== socket) return;
    lastFrameAt = Date.now();
    // Only a socket standing open recovers (issue 549): a
    // frame already in flight landing on a socket closing
    // under the watchdog may still reach its handler, but
    // it publishes no open - that connection is ending, and
    // open would tell the page it recovered, with no close
    // or reconnect state until the watchdog completes it.
    if (stale && socket && socket.readyState === 1) {
      stale = false;
      fireState('open');
    }
  }

  function checkStale() {
    // A socket found standing in CLOSING, whoever asked
    // for that close, carries the bounded watchdog
    // (issue 549): this interval is what sees a close the
    // library never asked for. Arming is idempotent, so
    // the socket a stale or error close already armed
    // keeps its first bound.
    if (socket && socket.readyState === 2) {
      if (socket._d2ArmCloseWatchdog) socket._d2ArmCloseWatchdog();
      return;
    }
    if (!socket || socket.readyState !== 1 || stale || !lastFrameAt) return;
    if (Date.now() - lastFrameAt >= STALE_AFTER_MS) {
      stale = true;
      var staleSocket = socket;
      // Mark the exact socket before listeners run: a stale
      // listener may declare a fresh short form synchronously,
      // and its subscription must survive this close.
      if (staleSocket && staleSocket.readyState === 1) {
        staleSocket._d2StaleClose = true;
      }
      fireState('stale');
      // Issue 549: a stale socket is closed, never left
      // permanent. The close runs the standing close path,
      // so the library surfaces disconnected and reconnects
      // with bounded exponential backoff, the subscriptions
      // replay, and the states run stale, close, disconnected,
      // reconnecting, reconnected. A handler that
      // answered the stale state by closing the library
      // leaves no socket standing here.
      if (socket === staleSocket && staleSocket.readyState === 1) {
        var closing = staleSocket;
        try { closing.close(); } catch (err) {}
        // The close event may already have run, in which
        // case the arming is a no-op; if the transport
        // stands in CLOSING withholding it, the watchdog
        // completes the close at the bound.
        if (closing._d2ArmCloseWatchdog) closing._d2ArmCloseWatchdog();
      }
    }
  }

  // The outcome of a stale-leave count lives on each
  // call holding buffered frames for the identity, not
  // on the shared entry: the resolvers push it to every
  // such call at the moment the count resolves - a
  // consumed refusal discards each holder's buffer
  // there and then, and the closing line's retirement
  // flushes each holder's buffer into its own lines
  // ahead of the closing frame.
  function notifyShieldHolders(identity, kind, countsRemain) {
    // Iterate a snapshot: a holder's resolution can
    // settle the call, and settlement's cleanup splices
    // its record out of pendingRunCalls - stepping an
    // index over the live array would pass over the
    // next holder and leave its buffer unprocessed.
    var holders = pendingRunCalls.slice();
    for (var i = 0; i < holders.length; i++) {
      var rec = holders[i];
      if (rec.inheritedShield && rec.identity === identity
        && typeof rec.resolveShield === 'function') {
        rec.resolveShield(kind, countsRemain);
      }
    }
  }

  function deliverRefusal(identity, frame, attachRecord, sourceToken) {
    var shielded = subscriptions[identity];
    if (shielded && shielded.staleLeaveRefusals) {
      var shield = shielded.staleLeaveRefusals;
      // The correlation is the response's own shape, so
      // it cannot be flipped by anything the group does
      // after the leave was sent: the answer to a leave
      // for a run this connection does not hold is the
      // not-subscribed refusal naming the identity the
      // leave named, and no subscription verb draws that
      // answer - a declaration's own refusal carries its
      // own reason. A refusal of that shape, while
      // counts stand on this socket, answers one of the
      // outstanding leaves and consumes one count.
      var answersLeave = shield.socket === socket && shield.count > 0
        && frame.raw.indexOf(
          "Subscription refused: this connection is not subscribed to '"
            + identity + "'") === 0;
      if (answersLeave) {
        shield.count -= 1;
        if (shield.count <= 0) delete shielded.staleLeaveRefusals;
        notifyShieldHolders(identity, 'refusal',
          !!shielded.staleLeaveRefusals);
        return;
      }
      // This refusal is the standing declaration's own:
      // it answers the declaration the counts were staged
      // against, so the staging is spent - a leave that
      // resolved silently to a held run has no response
      // left to come, and its counts lapse with the
      // declaration they belonged to.
      delete shielded.staleLeaveRefusals;
      notifyShieldHolders(identity, 'refusal', false);
    }
    var sub = subscriptions[identity];
    if (sub && sub.staleUnsubRefusal) {
      // This refusal answers the leading unsubscribe a
      // resubscribe sent for the previous subscription, not
      // the subscription the resubscribe has just opened:
      // the server refused the unsubscribe because it no
      // longer held that subscription (the ended case), and
      // the new subscription stands. It is consumed here,
      // ahead of the declaration rollback below: the refusal
      // is not the new declaration's own, so the declaration
      // stands and the new subscription stays live. Deliver
      // the refusal and leave the new subscription live.
      sub.staleUnsubRefusal = false;
      deliver(identity, frame, null, sourceToken);
      return;
    }
    var attachFoundNoRun = frame && frame.json
      && typeof frame.json.identity === 'string'
      && frame.json.identity.indexOf('ws:attach:') === 0
      && /^Subscription refused: the attach for '.*' found no standing run$/.test(frame.raw);
    var attachGroupKey = identity.indexOf('ws:cmd:') === 0
      ? identity.split(':')[2] + '\n' + identityBaseCommand(identity) : '';
    var latestIdentityForAttach = attachGroupKey
      ? latestByGroup[attachGroupKey] : null;
    var newerLiveDeclaration = latestIdentityForAttach
      && latestIdentityForAttach !== identity
      && subscriptions[latestIdentityForAttach]
      && subscriptions[latestIdentityForAttach].live;
    if (attachFoundNoRun && attachRecord && attachRecord.fallbackAllowed
        && sub && sub.live
        && socket && socket.readyState === 1 && !newerLiveDeclaration) {
      // Attach is deliberately non-replacing. If its refusal
      // proves no run stands under the id, retry the retained
      // page spelling as a fresh declaration on this socket,
      // unless the page has since sent a newer spelling.
      // Do not roll back the declaration group for a refusal
      // that answered the attach rather than the spelling.
      sub.stoodAtClose = false;
      sub.transmitted = false;
      sub.rejoined = false;
      sub.wireSpelling = identity;
      sub.declarationOrder = ++declarationOrderSeq;
      markSpelling(identity, 'rebased');
      declareReplacement(identity);
      sendRaw(subscriptionWireForm(identity));
      sub.transmitted = true;
      if (isColonCmd(identity)) sub.replacementTransmitted = true;
      return;
    }
    // A refusal delivered on an identity rolls its
    // declaration back at the point of delivery, whoever
    // declared it: the declaring call's own refusal reaches
    // no watch or track observer, so without this the
    // rollback in noteDeclarationRefused would never run
    // for it and the refused declaration would go on
    // standing as the group's latest.
    noteDeclarationRefused(identity);
    deliver(identity, frame, null, sourceToken);
    if (sub) { sub.live = false; sub.serverEnded = false; }
  }

  function route(data, source) {
    var raw = typeof data === 'string' ? data : String(data);
    noteFrame(source);
    var env = null;
    try { env = JSON.parse(raw); } catch (err) { env = null; }
    if (!env || typeof env !== 'object' || typeof env.identity !== 'string'
        || !Object.prototype.hasOwnProperty.call(env, 'payload')) {
      // Not an envelope: the connection-level protocol error. It
      // answers to no identity, so it is delivered nowhere; it
      // still proved the standing socket alive, when it
      // arrived on that socket (noteFrame above).
      return;
    }
    if (env.kind === 'declaration') {
      var declarationIdentity = canonicalIdentity(env.identity);
      var declarationSub = subscriptions[declarationIdentity];
      var declarationId = pendingDeclarationIds[declarationIdentity];
      if (source === socket && declarationSub && declarationSub.live
          && declarationId && declarationId === String(env.declaration_id)
          && typeof env.run_id === 'string' && env.run_id !== '') {
        delete pendingDeclarationIds[declarationIdentity];
        correlatedDeclarationRunIds[declarationIdentity] = env.run_id;
        declaredRunIds[declarationIdentity] = env.run_id;
        knownRunIds[declarationIdentity] = env.run_id;
        confirmedDeclarations[declarationIdentity] = true;
      }
      return;
    }
    // The liveness identity carries two payload shapes: the
    // heartbeat (an object payload) is consumed here as a beat
    // and nothing more, while a string payload is an answer to a
    // subscribe attempt on the reserved identity and takes the
    // ordinary path below, refusal handling included.
    if (env.identity === LIVENESS_IDENTITY && typeof env.payload !== 'string') return;
    frameSeq += 1;
    var sourceToken = { seenRunCommandRecords: [] };
    var payload = env.payload;
    var isRefusal = env.kind === 'refusal'
      || (typeof payload === 'string' && env.kind === undefined
          && /^(Subscription|Send) refused:/.test(payload));
    var attachRecord = isRefusal && env.identity.indexOf('ws:attach:') === 0
      ? takeAttach(env.identity, source) : null;
    if (attachRecord && attachRecord.stale) return;
    if (attachRecord) {
      var newerAttachPending = Object.keys(attachAttempts).some(function (wireIdentity) {
        var attempt = attachAttempts[wireIdentity];
        return attempt.socket === source
          && attempt.baseIdentity === attachRecord.baseIdentity
          && attempt.sequence > attachRecord.sequence;
      });
      if (newerAttachPending) return;
      attachRecord.recipients.forEach(function (key) {
        if (attachedRecipients[key] === source) delete attachedRecipients[key];
      });
      if (attachRecord.cancelled) return;
    }
    var identity = attachRecord && subscriptions[attachRecord.target]
      ? attachRecord.target : resolveKey(canonicalIdentity(env.identity));
    // The last spelling seen on the wire for this subscription:
    // it names the run actually standing under the identity,
    // with that run's arguments, as of the frame that carried
    // it. The reconnect replay does not join on it - a
    // colon-form rejoin attaches instead (issue 437), since
    // the window may have replaced the observed run again -
    // but the recording still stands for the shapes that read
    // it. Only a frame that evidences
    // a standing run may record it - the run's own output and
    // closing frames. A refusal names an attempt that did not
    // stand and can arrive under a superseded spelling (a send
    // raced a replacement); it is delivered as before but
    // never moves the recorded spelling.
    var routedSub = subscriptions[identity];
    if (routedSub && !isRefusal) routedSub.wireSpelling = env.identity;
    // The attached run's frames (issue 437): every live entry
    // replayed through this socket's attach is a recipient, even
    // when the server uses another still-live spelling for the
    // same run. Deliver to all recorded recipients so a direct
    // match cannot hide an attached sibling's stream. Identities
    // the page does not hold stay discarded, and refusals are not
    // fanned out: they answer one attempt and resolve through its
    // recorded target above.
    var fanout = null;
    if (!isRefusal
        && env.identity.indexOf('ws:cmd:') === 0) {
      var fbare = bareForm(env.identity);
      var covered = Object.keys(subscriptions).filter(function (key) {
        var sub = subscriptions[key];
        return sub.live && attachedRecipients[key] === source && bareForm(key) === fbare;
      });
      if (routedSub && routedSub.live && bareForm(identity) === fbare
          && covered.indexOf(identity) < 0) covered.push(identity);
      if (covered.length) {
        fanout = covered;
        covered.forEach(function (key) {
          subscriptions[key].wireSpelling = env.identity;
        });
      }
    }
    if (typeof payload === 'string') {
      // Issue 389: classification is on the envelope kind field
      // only, never on the payload text. A refusal is delivered
      // with the envelope as the frame's json; only a
      // subscription refusal marks the subscription not live -
      // a send refusal leaves it live. A closing frame is
      // delivered the same way, so a consumer settles on the
      // field. Output is delivered untouched, whatever its text.
      if (env.kind === 'refusal') {
        if (env.refusal_kind === 'send') deliver(identity, { raw: payload, json: env, kind: env.kind }, env, sourceToken);
        else deliverRefusal(identity, { raw: payload, json: env, kind: env.kind }, attachRecord, sourceToken);
        return;
      }
      if (env.kind === 'closing') {
        // A closing frame carries two different meanings,
        // told apart by the identity it answers. A command's
        // closing is its finalise: the server detaches every
        // subscriber and frees the identity, so the
        // subscription has ended and is no longer held
        // server-side. A collector's closing is only a stop:
        // the producer stands, its subscribers stay attached
        // and the subscription is still held, ready to
        // reattach when the collector restarts. The ended
        // state is therefore remembered for a command closing
        // only: it is what makes a later resubscribe's
        // leading unsubscribe draw a refusal that belongs to
        // the old subscription, not the new one. After a
        // collector stop no such refusal is coming - the
        // unsubscribe is accepted silently - so no stale
        // exception may be armed against the next refusal.
        var closingSub = subscriptions[identity];
        if (closingSub && identity !== 'ws:collectors'
            && identity.indexOf('ws:collector:') !== 0) {
          closingSub.serverEnded = true;
        }
        if (fanout) {
          // The attached run's closing reaches every
          // entry the attach covered, with the same
          // per-entry effects as the resolved path: the
          // ended state is remembered for each, the frame
          // is delivered to each, and each covered
          // declaration completes.
          fanout.forEach(function (key) {
            var sub = subscriptions[key];
            if (sub && key !== 'ws:collectors'
                && key.indexOf('ws:collector:') !== 0) {
              sub.serverEnded = true;
            }
            deliver(key, { raw: payload, json: env, kind: env.kind }, env, sourceToken);
            if (key.indexOf('ws:cmd:') === 0) {
              noteDeclarationCompleted(key);
            }
          });
          return;
        }
        deliver(identity, { raw: payload, json: env, kind: env.kind }, env, sourceToken);
        // A command's closing line completes its declaration,
        // the same completion the untyped path below records
        // on the closing texts: the typed frame is identified
        // by its kind here, so the completion is recorded on
        // the kind, not on a text comparison.
        if (identity.indexOf('ws:cmd:') === 0) {
          noteDeclarationCompleted(identity);
        }
        return;
      }
      if (env.kind === undefined && /^(Subscription|Send) refused:/.test(payload)) {
        // An envelope from before the kind field existed: the
        // text test is kept for that shape only.
        deliverRefusal(identity, { raw: payload, json: env, kind: 'refusal' }, attachRecord, sourceToken);
        return;
      }
      var json = null;
      try { json = JSON.parse(payload); } catch (err) { json = null; }
      if (fanout) {
        // The attached run's output reaches every entry
        // the attach covered, on the same terms as the
        // closing fan-out above.
        fanout.forEach(function (key) {
          deliver(key, {
            raw: payload,
            json: json && typeof json === 'object' ? json : null,
            kind: env.kind
          }, env, sourceToken);
          if (env.kind === undefined && key.indexOf('ws:cmd:') === 0) {
            var ftexts = closingTexts(key);
            if (payload === ftexts.end || payload === ftexts.error) {
              noteDeclarationCompleted(key);
            }
          }
        });
        return;
      }
      deliver(identity, {
        raw: payload,
        json: json && typeof json === 'object' ? json : null,
        kind: env.kind
      }, env, sourceToken);
      // The declaration completion on the closing texts is
      // the pre-kind shape's trigger only: a typed frame's
      // completion is recorded in the closing branch above
      // on its kind, and an output frame that happens to
      // carry the closing text completes nothing.
      if (env.kind === undefined && identity.indexOf('ws:cmd:') === 0) {
        var texts = closingTexts(identity);
        if (payload === texts.end || payload === texts.error) {
          noteDeclarationCompleted(identity);
        }
      }
      return;
    }
    if (fanout) {
      fanout.forEach(function (key) {
        deliver(key, { raw: JSON.stringify(payload), json: payload, kind: env.kind }, env, sourceToken);
      });
      return;
    }
    deliver(identity, { raw: JSON.stringify(payload), json: payload, kind: env.kind }, env, sourceToken);
  }

  function sendRaw(text) {
    if (socket && socket.readyState === 1) socket.send(text);
  }

  // The one-shot helper's rejection shape: an Error a caller
  // can switch on, carrying the outcome's kind and the output
  // collected before the outcome.
  function outcomeError(kind, message, output) {
    var err = new Error(message);
    err.kind = kind;
    err.output = output;
    return err;
  }

  var oneshotSeq = 0;

  // A generated stream name for a one-shot call that supplies
  // none: unique within the page, and free of the characters
  // the identity grammar reserves.
  function generatedOneshotName() {
    oneshotSeq += 1;
    return 'oneshot-' + oneshotSeq + '-' + Math.random().toString(36).slice(2, 8);
  }

  // The command segment of a command identity: the part after
  // ws:cmd:<name>:, with any arguments suffix removed. It is
  // the string the server names in that run's closing lines.
  function identityCommandSegment(identity) {
    var rest;
    if (identity.indexOf('ws:cmd@') === 0) {
      rest = identity.slice('ws:cmd@'.length);
    } else {
      rest = identity.split(':').slice(3).join(':');
    }
    var q = rest.indexOf('?');
    return q >= 0 ? rest.slice(0, q) : rest;
  }

  // The base command of an identity: its command segment's
  // first word. Two subscriptions under one name whose base
  // commands agree are runs of the one command, however their
  // argument text differs.
  function identityBaseCommand(identity) {
    return identityCommandSegment(identity).split(/\s+/)[0];
  }

  // The group name an identity belongs to: the supplied
  // name of the colon form, and for the short form - where
  // the supplied name equalled the command and
  // canonicalisation folded the two together - the base
  // command itself.
  function identityGroupName(identity) {
    if (identity.indexOf('ws:cmd:') === 0) return identity.split(':')[2];
    return identityBaseCommand(identity);
  }

  // The closing lines a run of the identity's command can
  // end with whose words alone carry an outcome, spelled
  // exactly as the server writes them. A failure or signal
  // line names its number in the words, so no fixed line
  // stands for it here; its structural fields decide it.
  function closingTexts(identity) {
    var segment = identityCommandSegment(identity);
    return {
      end: "Command '" + segment + "' finished - stream ended",
      error: "Command '" + segment + "' finished - output could not be read, stream ended",
      unknown: "Command '" + segment + "' finished - exit status could not be read, stream ended"
    };
  }

  // How many pending one-shot calls besides the given record
  // still stand on an identity. A joined call's cleanup leaves
  // the shared subscription standing while the count is
  // non-zero.
  function pendingCallsOn(identity, except) {
    var n = 0;
    for (var i = 0; i < pendingRunCalls.length; i++) {
      var rec = pendingRunCalls[i];
      if (rec !== except && rec.identities.indexOf(identity) >= 0) n += 1;
    }
    return n;
  }

  // How many pending one-shot calls besides the given record
  // share its replacement group - the same supplied name and
  // base command. The server resolves an unsubscribe naming
  // an earlier spelling of the group to the run the group
  // currently holds, so a cleanup leaves the group's
  // subscription standing while the count is non-zero.
  function pendingInGroup(except) {
    var n = 0;
    for (var i = 0; i < pendingRunCalls.length; i++) {
      var rec = pendingRunCalls[i];
      if (rec !== except && rec.name === except.name && rec.base === except.base) n += 1;
    }
    return n;
  }

  // Whether a handler of the page's own stands on a call's
  // identity or anywhere in its replacement group. The
  // connection holds one run for the whole group, so the
  // page's interest under any spelling of it is interest
  // in the held run, and a one-shot cleanup leaves none of
  // it (issue 549).
  function pageInterestInGroup(record) {
    if (pageInterestOn(record.identity)) return true;
    var order = groupDeclarations[record.name + '\n' + record.base] || [];
    for (var i = 0; i < order.length; i++) {
      if (pageInterestOn(order[i])) return true;
    }
    return false;
  }

  // The latest replacement declared in each group, by group
  // key (supplied name and base command). A declaration is a
  // subscription sent for a colon-form command identity -
  // through runCommand or through an ordinary subscribe
  // alike, the verb being the same - and it does two things
  // here: it becomes the group's latest, which a call joining
  // an already-replaced spelling consults, and it sets every
  // pending one-shot call in the group watching it.
  var latestByGroup = Object.create(null);
  var groupDeclarations = Object.create(null);
  // Identities whose declaration was refused and rolled
  // back (noteDeclarationRefused): the server kept nothing
  // under the identity, so when it is declared again the
  // declaration is a birth, not a replacement: it fans no
  // watch out to the group's pending calls, and the calls
  // its run displaced stand their own subscriptions again
  // when it closes. A completed identity is not here: its
  // revival is a replacement like any other (its
  // completion only took it off the order,
  // noteDeclarationCompleted).
  var refusedDeclarations = Object.create(null);
  // How many declarations each group has had rolled
  // back. A rollback breaks the group's replacement
  // chain: whether the refused subscription displaced
  // the standing run before the refusal came back is not
  // observable from the refusal frame. The break binds
  // the calls that joined the group after it - a call
  // declares with the count as it stands then (its
  // declaredRollbackCount), and while that count is
  // still the group's latest, a new declaration is a
  // birth for that call: it fans no watch out to it, and
  // the call re-stands when the new run closes. A call
  // standing from before the break is not bound by it:
  // the next declaration the server keeps is a
  // replacement it follows like any other.
  var groupRollbackCount = Object.create(null);
  // Declarations whose run has produced a frame: the
  // declaration stood and the server kept it. A watch
  // superseded by a declaration not yet confirmed is not
  // spent on that account alone - the declaration may
  // still be refused, and its rollback restores the
  // pointer to the watched identity.
  var confirmedDeclarations = Object.create(null);
  // The last server run id observed under each spelling. A delayed
  // frame from that run cannot confirm a later declaration of the
  // same spelling; server run ids are carried by every producer
  // envelope and survive a reconnect long enough to judge recovery.
  var knownRunIds = Object.create(null);
  var declaredRunIds = Object.create(null);
  // A redeclared spelling waits for an acknowledgement tied to that
  // declaration before producer output can confirm it.
  var pendingDeclarationIds = Object.create(null);
  var correlatedDeclarationRunIds = Object.create(null);
  var declarationAttemptSeq = 0;
  // The server run counter is monotonic within one server
  // generation and producer process. Remember the latest run
  // seen for each id/command group so a never-before-seen old
  // spelling cannot confirm a later spelling after the newer
  // run has already been observed.
  var latestGroupRuns = Object.create(null);
  // The frame sequence declarations are stamped with:
  // route counts the frames it delivers, and a declaration
  // made during a frame's own delivery carries that
  // frame's number, so a watch meeting the frame can tell
  // a pointer that moved during the delivery from one
  // that had already moved before the frame arrived.
  var frameSeq = 0;
  var declarationFrame = Object.create(null);

  function declareReplacement(identity) {
    forgetAttachTarget(identity);
    var declarationSub = subscriptions[identity];
    if (declarationSub) {
      declarationSub.attachFallbackAllowed = false;
      if (declarationSub.declarationCount) {
        pendingDeclarationIds[identity] = String(++declarationAttemptSeq);
        delete correlatedDeclarationRunIds[identity];
      }
      declarationSub.declarationCount = (declarationSub.declarationCount || 0) + 1;
    }
    var name = identity.split(':')[2];
    var base = identityBaseCommand(identity);
    var key = name + '\n' + base;
    // Declarations stand in order for a group, and a
    // declaration is the birth or rebirth of a
    // subscription - a verb sent for an entry that was
    // not live - never the re-send of a standing one:
    // the socket-open replay and a resubscribe of a live
    // entry register nothing (their callers do not call
    // this at all). A re-declared spelling takes the top
    // of the order again; a refused declaration is
    // rolled back off it (noteDeclarationRefused), so
    // the latest standing declaration is always the one
    // the server kept.
    var order = groupDeclarations[key]
      || (groupDeclarations[key] = []);
    var at = order.indexOf(identity);
    if (at >= 0) order.splice(at, 1);
    order.push(identity);
    latestByGroup[key] = identity;
    declarationFrame[identity] = frameSeq;
    declaredRunIds[identity] = knownRunIds[identity] || '';
    // A fresh declaration of this spelling starts
    // unconfirmed: a frame the spelling's earlier run
    // produced says nothing about this declaration,
    // which the server may yet refuse.
    delete confirmedDeclarations[identity];
    var revival = !!refusedDeclarations[identity];
    if (revival) delete refusedDeclarations[identity];
    var displaced = [];
    var rollbacks = groupRollbackCount[key] || 0;
    for (var i = 0; i < pendingRunCalls.length; i++) {
      var rec = pendingRunCalls[i];
      if (rec.name !== name || rec.base !== base) continue;
      if (rec.identity === identity) continue;
      if (rec.identity.indexOf('ws:cmd@') === 0) continue;
      // A revival is a birth for every pending call. Any
      // other declaration is a birth only for a call that
      // joined the group after its latest rollback, while
      // that rollback is still the latest; a call standing
      // from before the break follows the declaration.
      if (revival || (rollbacks > 0
        && rec.declaredRollbackCount === rollbacks)) {
        displaced.push(rec);
      } else {
        rec.watchReplacement(identity);
      }
    }
    if (displaced.length) watchForRestand(identity, displaced);
    // A deferred retirement in the group is carried onto
    // the new declaration as well: the run it was registered
    // against has been replaced by this one, and the
    // retirement's answer - a first frame, or a refusal -
    // now comes from here.
    for (var d = 0; d < deferredRetirements.length; d++) {
      var de = deferredRetirements[d];
      if (de.vacated.indexOf('ws:cmd:') !== 0) continue;
      if (de.vacated.split(':')[2] !== name) continue;
      if (identityBaseCommand(de.vacated) !== base) continue;
      addDeferredTrack(de, identity);
    }
  }

  // The re-send of a subscription verb for an entry
  // already live, the socket-open replay's own step.
  function sendSubscriptionVerb(identity) {
    if (socket && socket.readyState === 1) socket.send(subscriptionWireForm(identity));
    else openSocket();
  }

  // subscriptionWireForm(identity)
  // Adds the pending correlation token to a redeclaration.
  // Input: canonical subscription identity.
  // Output: wire text for a normal subscription or correlated declaration.
  function subscriptionWireForm(identity) {
    var token = pendingDeclarationIds[identity];
    return token ? 'd2-declare ' + token + ' ' + identity : identity;
  }

  // A revival's run displaces the group's pending calls
  // server-side all the same - the held subscription is
  // rewritten to the revived identity and their producers
  // are terminated - so this watch stands on the revived
  // identity for its closing line: when the run closes,
  // each displaced call still pending re-sends its own
  // subscription and completes on its own run. A refusal
  // of the revived identity means its run never stood and
  // displaced nothing, so the watch just ends.
  function watchForRestand(identity, displaced) {
    var sub = subscriptions[identity];
    if (!sub) return;
    var texts = closingTexts(identity);
    var watcher = function (frame) {
      // The classification is the router's own, on the
      // frame's kind: a refusal is a frame of kind
      // 'refusal' and the run's end is a frame of kind
      // 'closing', and a predicate testing anything else
      // never fires, leaving this watcher standing on a
      // run that never stood. The text tests stand only
      // for a frame whose envelope carried no kind.
      var refused = frame.kind === 'refusal'
        || (frame.kind === undefined && typeof frame.raw === 'string'
          && /^(Subscription|Send) refused:/.test(frame.raw));
      var closing = frame.kind === 'closing'
        || (frame.kind === undefined
          && (frame.raw === texts.end || frame.raw === texts.error));
      if (!refused && !closing) return;
      var at = sub.handlers.indexOf(watcher);
      if (at >= 0) sub.handlers.splice(at, 1);
      if (!sub.handlers.length && pendingCallsOn(identity, null) === 0) {
        sub.live = false;
        delete subscriptions[identity];
      }
      if (refused) return;
      for (var i = 0; i < displaced.length; i++) {
        var rec = displaced[i];
        if (pendingRunCalls.indexOf(rec) < 0) continue;
        sendSubscriptionVerb(rec.identity);
      }
    };
    sub.handlers.push(watcher);
  }

  // A refused declaration never stood: it comes off the
  // group's order whatever its position - left on, a
  // later rollback would restore it as latest though the
  // server refused it. The latest pointer moves only
  // when the refused declaration was the latest, falling
  // back to the declaration before it, so a watch on that
  // earlier replacement can still promote and a later
  // call consults the identity the server actually kept.
  // The rollback also breaks the group's replacement
  // chain for the calls that join it afterwards: the
  // group's rollback count moves, and a call declares
  // with the count as it stands then (declareReplacement).
  function noteDeclarationRefused(identity) {
    delete pendingDeclarationIds[identity];
    delete correlatedDeclarationRunIds[identity];
    // A refusal invalidates the saved replacement evidence as
    // well as this group's current standing declaration.
    if (subscriptions[identity]) {
      subscriptions[identity].replacementTransmitted = false;
    }
    var name = identity.split(':')[2];
    if (!name) return;
    var key = name + '\n' + identityBaseCommand(identity);
    var order = groupDeclarations[key] || [];
    var at = order.indexOf(identity);
    if (at < 0) return;
    var wasLatest = latestByGroup[key] === identity;
    order.splice(at, 1);
    if (wasLatest) {
      if (order.length) latestByGroup[key] = order[order.length - 1];
      else delete latestByGroup[key];
    }
    refusedDeclarations[identity] = true;
    groupRollbackCount[key] = (groupRollbackCount[key] || 0) + 1;
  }

  // A declaration stops standing: the identity comes
  // off its group's order and the latest pointer falls
  // back to the declaration before it. A run's closing
  // line ends its declaration this way, and so does the
  // page withdrawing the subscription (D2WS.unsubscribe).
  function withdrawDeclaration(identity) {
    var name = identity.split(':')[2];
    if (!name) return;
    var key = name + '\n' + identityBaseCommand(identity);
    var order = groupDeclarations[key] || [];
    var at = order.indexOf(identity);
    if (at < 0) return;
    order.splice(at, 1);
    if (latestByGroup[key] === identity) {
      if (order.length) latestByGroup[key] = order[order.length - 1];
      else delete latestByGroup[key];
    }
  }

  // A completed declaration stops standing at its run's
  // closing line, so a later refusal in the group has no
  // completed identity to roll back to. Nothing else is
  // recorded against the identity: if it is declared
  // again, the declaration is a replacement like any
  // other, and a call it displaces follows it.
  function noteDeclarationCompleted(identity) {
    withdrawDeclaration(identity);
  }

  // The entries a withdrawn accepted replacement
  // displaced: their runs ended on the server when the
  // replacement took the group's held subscription, so
  // they stop reporting live, and the displaced mark
  // tells their resubscribe to restart them under the
  // stale-leave shield.
  function retireDisplacedEntries(withdrawn) {
    var name = withdrawn.split(':')[2];
    if (!name) return;
    var key = name + '\n' + identityBaseCommand(withdrawn);
    var order = groupDeclarations[key] || [];
    for (var i = 0; i < order.length; i++) {
      if (order[i] === withdrawn) continue;
      var entry = subscriptions[order[i]];
      if (entry && entry.live) {
        entry.live = false;
        entry.displaced = true;
      }
    }
  }

  // Retirements owed for an entry a call vacated by settling
  // while a replacement it watched was still unconfirmed.
  // The group guard rightly suppressed the call's
  // unsubscribe, and its promotion - the retirement's usual
  // home - never ran, so the retirement is registered
  // against the declared identity itself, as one handler per
  // tracked declaration: a tracked run's first frame retires
  // the vacated entry (a page's own handlers standing there
  // are preserved), a refusal drops only that track, and
  // when the last track is refused the deferred leave is
  // finished once no one-shot call still needs the vacated
  // subscription. A later declaration in the group carries
  // the retirement onto itself, and two moments settle it
  // without a frame: the vacated identity's last pending
  // helper detaching retires the entry at once, and the
  // declared identity's last detach - its unsubscribe -
  // settles every retirement tracking it.
  var deferredRetirements = [];
  // Deferred replay uses the page's latest declaration order,
  // not the subscription table's insertion order.
  var declarationOrderSeq = 0;

  // A vacated spelling can be re-based: a fresh subscription
  // under it, after the deferral was registered, gives the
  // spelling a run of its own, and the deferred retirement
  // must not touch the entry then - its subscribers are
  // entitled to its delivery. Retirements and rebases are
  // sequenced here, outside the entries themselves, so the
  // order survives an entry's deletion and recreation.
  var spellingMarks = Object.create(null);
  var spellingSeq = 0;

  function markSpelling(vacated, kind) {
    var m = spellingMarks[vacated] || (spellingMarks[vacated] = {});
    m[kind] = ++spellingSeq;
  }

  function spellingRebasedSince(vacated, seq) {
    var m = spellingMarks[vacated];
    return !!(m && m.rebased && m.rebased > seq);
  }

  function retireVacatedEntry(vacated) {
    var v = subscriptions[vacated];
    if (v) {
      v.live = false;
      if (v.handlers.length === 0) delete subscriptions[vacated];
    }
    markSpelling(vacated, 'retired');
  }

  function addDeferredTrack(entry, declared) {
    if (entry.tracks[declared]) return;
    var handler = function (frame) {
      if (!frame || typeof frame.raw !== 'string') return;
      if (frame.kind === 'refusal'
        || (frame.kind === undefined
          && /^(Subscription|Send) refused:/.test(frame.raw))) {
        removeDeferredTrack(entry, declared);
        noteDeclarationRefused(declared);
        if (!Object.keys(entry.tracks).length) {
          var rebased = spellingRebasedSince(entry.vacated, entry.seq);
          removeDeferred(entry);
          if (!rebased) finishDeferred(entry.vacated);
        }
        return;
      }
      confirmDeferred(entry);
    };
    entry.tracks[declared] = handler;
    var sub = subscriptions[declared];
    if (sub && sub.handlers.indexOf(handler) < 0) {
      sub.handlers.push(handler);
    }
  }

  function removeDeferredTrack(entry, declared) {
    var handler = entry.tracks[declared];
    if (!handler) return;
    var sub = subscriptions[declared];
    if (sub) {
      var i = sub.handlers.indexOf(handler);
      if (i >= 0) sub.handlers.splice(i, 1);
    }
    delete entry.tracks[declared];
  }

  function deferRetirement(vacated, declared) {
    var entry = { vacated: vacated, tracks: {}, seq: spellingSeq };
    deferredRetirements.push(entry);
    addDeferredTrack(entry, declared);
  }

  function removeDeferred(entry) {
    var declaredList = Object.keys(entry.tracks);
    for (var i = 0; i < declaredList.length; i++) {
      removeDeferredTrack(entry, declaredList[i]);
    }
    var j = deferredRetirements.indexOf(entry);
    if (j >= 0) deferredRetirements.splice(j, 1);
  }

  function confirmDeferred(entry) {
    if (!spellingRebasedSince(entry.vacated, entry.seq)) {
      retireVacatedEntry(entry.vacated);
    }
    var siblings = deferredRetirements.filter(function (e) {
      return e.vacated === entry.vacated;
    });
    for (var i = 0; i < siblings.length; i++) removeDeferred(siblings[i]);
  }

  function settleDeferredOn(declared) {
    var tracking = deferredRetirements.filter(function (e) {
      return !!e.tracks[declared];
    });
    for (var i = 0; i < tracking.length; i++) confirmDeferred(tracking[i]);
  }

  function finishDeferred(vacated) {
    for (var i = 0; i < deferredRetirements.length; i++) {
      if (deferredRetirements[i].vacated === vacated) return;
    }
    if (pendingCallsOn(vacated, null) !== 0) return;
    // The deferred leave is a one-shot call's leave still:
    // a handler of the page's own on the vacated identity
    // keeps the subscription (issue 549).
    if (pageInterestOn(vacated)) return;
    var sub = subscriptions[vacated];
    if (sub && sub.live) {
      D2WS.unsubscribe(vacated);
      return;
    }
    // The entry was retired locally before the refusal
    // landed, so the unsubscribe call above cannot speak
    // for it - but the refusal means the server never
    // moved this connection, and the leave is still owed
    // at the wire whatever the local entry's state.
    sendRaw('unsubscribe ' + vacated);
    if (sub) sub.live = false;
  }

  function openSocket() {
    if (socket || connecting || closedByUser) return;
    // Every close recovery belongs to the explicit-close
    // session in which this socket was created. An error
    // can detach a socket before D2WS.close() sees it, so
    // the retirement hook alone cannot fence its delayed
    // terminal event after a later connect starts.
    var socketSession = watchdogSession;
    connecting = true;
    var ws;
    try {
      ws = new global.WebSocket(endpoint());
    } catch (err) {
      // A construction that throws - a malformed endpoint
      // is the staged case - is a connection failure, not
      // an exception that escapes the library: the flag
      // clears so a later attempt can construct again, and
      // the close state carries the failure to the calls
      // pending on it, which reject as connection.
      connecting = false;
      fireState('close');
      return;
    }
    socket = ws;
    // Whether this socket ever opened. A connection
    // attempt that never opens carries no standing
    // evidence of its own, and its close must not rewrite
    // the standing snapshot the last opened socket left
    // (issue 437, phase X).
    var opened = false;
    ws.onopen = function () {
      opened = true;
      reconnectDelay = 1000;
      connecting = false;
      lastFrameAt = Date.now();
      stale = false;
      if (!staleTimer && setIntervalFn) staleTimer = setIntervalFn(checkStale, 1000);
      var state = hasConnected ? 'reconnected' : 'open';
      hasConnected = true;
      // Subscriptions made by this state callback must join
      // the ordered replay below. Sending one immediately
      // would let a newer callback declaration go out before
      // an older pending declaration and reverse the server's
      // last-writer order (issue 549).
      ws._d2OpeningReplay = true;
      fireState(state);
      // An open-state callback may explicitly close this
      // connection and immediately start its successor. Do
      // not let this retired onopen handler resume replay:
      // it could send on the old socket and mark the entry
      // transmitted before the successor gets its own pass.
      if (socket !== ws || closedByUser || ws.readyState !== 1) return;
      var entryKeys = Object.keys(subscriptions);
      // The replay's first pass rejoins what stood on the
      // socket that dropped. A colon-form command entry
      // rejoins its id with the attach form (issue 437),
      // never with a spelling: a spelling observed on the
      // wire before the drop proves a replacement stood
      // then, but the window is exactly the period in which
      // it may have been replaced again, under arguments no
      // frame here ever carried - and re-sending any
      // spelling whose arguments differ from the run now
      // standing displaces that run. The attach names the
      // id, claims no arguments, and joins whatever stands
      // under its own identity. One rejoin frame goes out
      // per id, however many of its spellings stood. Every
      // other stood entry rejoins on its recorded spelling,
      // as before.
      var rejoinedIds = Object.create(null);
      entryKeys.forEach(function (identity) {
        var sub = subscriptions[identity];
        if (!sub.live || !sub.stoodAtClose) return;
        if (isColonCmd(identity)) {
          var bare = bareForm(identity);
          if (rejoinedIds[bare]) {
            // The id's attach went out on this entry's
            // behalf too: it stands on this socket, and
            // the drop snapshot reads this mark beside
            // the transmitted one.
            sub.rejoined = true;
            return;
          }
          rejoinedIds[bare] = true;
          sub.transmitted = true;
          var attachRecipients = Object.keys(subscriptions).filter(function (key) {
            return subscriptions[key].live && subscriptions[key].stoodAtClose
              && bareForm(key) === bare;
          });
          if (attachRecipients.indexOf(identity) < 0) attachRecipients.push(identity);
          var attachRecord = rememberAttach(identity, identity, attachRecipients, !!sub.attachFallbackAllowed);
          sub.attachFallbackAllowed = false;
          ws.send(attachRecord.wireIdentity);
          return;
        }
        ws.send(sub.wireSpelling || identity);
        sub.transmitted = true;
      });
      // The second pass: an entry declared while no socket
      // stood - a replacement issued inside the window is
      // the staged case - travels as its own explicit
      // subscribe, after the rejoin for its id, so the
      // replay itself never carries it (issue 437). On the
      // first connect nothing stood, so every live entry
      // takes this pass with its own spelling, as the
      // replay has always sent them.
      // A page can revive old group spellings in an order
      // different from subscription-table insertion order.
      // Send these fresh declarations in their latest page
      // order so the server's last-writer rule matches it.
      entryKeys.slice().sort(function (left, right) {
        var leftOrder = subscriptions[left].declarationOrder || 0;
        var rightOrder = subscriptions[right].declarationOrder || 0;
        return leftOrder - rightOrder;
      }).forEach(function (identity) {
        var sub = subscriptions[identity];
        if (!sub.live || sub.stoodAtClose || sub.transmitted) return;
        ws.send(sub.wireSpelling || identity);
        sub.transmitted = true;
        if (isColonCmd(identity)) sub.replacementTransmitted = true;
      });
      ws._d2OpeningReplay = false;
    };
    ws.onmessage = function (event) { route(event.data, ws); };
    // The close path, shared by the close event and the
    // error arm. A transport can deliver the error event
    // and never the close event - the refused connect on
    // the legs whose client withholds it - and a call
    // pending on that socket must still settle, so the
    // error arm delivers the same routine the close event
    // delivers: the connection-scoped cleanup and the
    // close state the pending calls settle on. The
    // routine runs once per socket, under this guard: the
    // second of the two events delivers nothing. The
    // reconnect stays the close event's own - the error
    // arms no reconnect itself, only the bounded watchdog
    // that completes the close if its event never lands
    // (issue 549).
    var closePathRan = false;
    var ownClosePathGeneration = 0;
    var watchdogTimer = null;
    var closeRecoveryRan = false;
    function cancelCloseWatchdog() {
      if (watchdogTimer) { global.clearTimeout(watchdogTimer); watchdogTimer = null; }
    }
    function runClosePath() {
      if (closePathRan) return false;
      closePathRan = true;
      ownClosePathGeneration = ++closePathGeneration;
      if (socket === ws) socket = null;
      connecting = false;
      stale = false;
      // The stale-refusal marker and the ended state are
      // scoped to the connection that armed them: the
      // refusal they wait for can only arrive on that
      // connection, and on any later connection every
      // refusal is genuine until a closing frame there arms
      // a new expectation. Neither outlives its socket.
      Object.keys(subscriptions).forEach(function (identity) {
        subscriptions[identity].staleUnsubRefusal = false;
        subscriptions[identity].serverEnded = false;
        // Issue 437: which entries stood on the socket that
        // just dropped, judged on transmitted evidence: an
        // entry stood when its verb went out on this
        // socket, or when this socket's attach rejoined
        // its id on its behalf (the deduplicated sibling).
        // An entry declared while the socket was still
        // connecting - live, but its verb never went out -
        // never stood: the next connection starts its
        // command with its own spelling, as a fresh
        // declaration. The next socket's replay rejoins
        // exactly the entries this snapshot names; an entry
        // declared while no socket stands is no rejoin -
        // it travels as its own explicit subscribe, after
        // any rejoin for its id. The snapshot is taken
        // before the per-connection marks below clear.
        // The snapshot is rewritten only by a socket that
        // opened: an attempt that never opens leaves the
        // standing snapshot of the last opened socket as
        // it stands, since nothing on the attempt could
        // have earned or lost any entry's standing.
        if (opened) {
          subscriptions[identity].stoodAtClose
            = !!subscriptions[identity].live
              && !!(subscriptions[identity].transmitted
                || subscriptions[identity].rejoined);
          // The stale close ends a short-form entry standing
          // at it (issue 549): it has no attach, so replaying
          // it would be an ordinary subscription starting a
          // fresh run, side effects and all, where the old
          // one finished during the silence. Not-live is the
          // whole mechanism - the replay skips it, and a
          // fresh page declaration, in the window or after
          // the reconnect, takes the ordinary new-declaration
          // path and sends it again. An entry the page itself
          // declared after the stale mark, while this socket
          // stood closing, is that fresh declaration already:
          // it stays live, stood nowhere, and travels in the
          // replay's second pass. A server liveness
          // eviction (close 4001) or output overflow (4002),
          // marked on the socket before this path, ends the
          // same entries: what the page missed is the same,
          // only the cause the server named differs. The
          // read-only status stream is the
          // one exception, exact identity only. A normal
          // drop retires nothing here.
          if ((ws._d2StaleClose || ws._d2LoudClose)
              && identity.indexOf('ws:cmd@') === 0
              && identity !== 'ws:cmd@d2.ws.status') {
            if (subscriptions[identity].declaredAfterStale) {
              subscriptions[identity].declaredAfterStale = false;
              subscriptions[identity].stoodAtClose = false;
            }
            else if (subscriptions[identity].stoodAtClose) {
              subscriptions[identity].live = false;
              subscriptions[identity].stoodAtClose = false;
            }
          }
        }
        // The transmitted mark is scoped to the connection
        // that earned it, like the two marks above: it
        // records that the entry's verb went out on a
        // socket the server still holds, and the withdrawal
        // rule reads it for exactly that. It dies with the
        // socket; the next socket's replay or a fresh send
        // earns it again - and under the attach rejoin
        // (issue 437) only the entry whose attach went out
        // earns it, so a deduplicated sibling stands
        // untransmitted on the new socket however its
        // earlier declarations went out. The rejoined mark
        // dies with the socket on the same terms.
        subscriptions[identity].transmitted = false;
        subscriptions[identity].rejoined = false;
      });
      clearAttachState();
      if (staleTimer) { if (clearIntervalFn) clearIntervalFn(staleTimer); staleTimer = null; }
      if (closedByUser) return;
      fireState('close');
      return true;
    }
    // The retirement hook D2WS.close() calls: an explicit
    // close settles this socket's once-guard itself, so a
    // terminal event arriving for the retired socket
    // after the page has reconnected runs no close path
    // against its successor. The retirement also leaves
    // the shared state as the close path would have left
    // it: the connecting flag clears - a close during the
    // handshake otherwise wedges every later connect on
    // the standing flag - and the connection-scoped
    // subscription flags clear, since the marks armed on
    // this connection are not the successor's to answer.
    // The declared-after-stale mark is one of them (issue
    // 549): a short form freshly declared while this
    // socket stood closing under the watchdog earned it
    // for this socket's close path alone, and an explicit
    // close inside that window means that path never runs.
    // Left standing, the mark would read the old
    // declaration as fresh at a later stale close too,
    // leave the entry live, and replay the short form
    // unasked. The entry itself stays live here, so a
    // reconnect still sends the declaration the page made;
    // only its freshness for a close that never ran dies
    // with the socket.
    ws._d2Retire = function () {
      cancelCloseWatchdog();
      closePathRan = true;
      closeRecoveryRan = true;
      connecting = false;
      Object.keys(subscriptions).forEach(function (identity) {
        subscriptions[identity].staleUnsubRefusal = false;
        subscriptions[identity].serverEnded = false;
        subscriptions[identity].declaredAfterStale = false;
        subscriptions[identity].transmitted = false;
        subscriptions[identity].rejoined = false;
      });
      clearAttachState();
    };
    // The close event's whole recovery, run by the event
    // itself or, at the five second bound, by the watchdog
    // in its place (issue 549) - one routine, so a completed
    // close settles, publishes and arms exactly as a
    // delivered one does. Once per socket: a late real event
    // after the watchdog, even inside the reconnect window
    // before a successor stands, publishes and arms nothing
    // a second time.
    function completeClose() {
      if (closeRecoveryRan) return;
      closeRecoveryRan = true;
      // D2WS.close() advances the session even when an
      // error already detached this socket. Its later
      // close event must not recover or arm a retry for
      // the successor session.
      if (socketSession !== watchdogSession) return;
      runClosePath();
      // runClosePath publishes close synchronously. A state
      // listener can close this session, reconnect, and have
      // the replacement constructor throw before this old
      // completion resumes. That callback advanced the
      // session; its replacement must never inherit this
      // socket's retry.
      if (socketSession !== watchdogSession) return;
      if (closedByUser) return;
      // A close that arrives after a successor socket has
      // taken this socket's place is stale: the error arm
      // freed the slot, the successor stands in it, and
      // this close publishes nothing and arms nothing -
      // the standing state and the reconnect belong to
      // the successor, not to the socket that left.
      if (socket) return;
      // The same staleness one step on: the successor has
      // itself detached and its own close path has run
      // since this socket's, so the recovery decision -
      // the publication and the arming - belongs to the
      // successor's close, not to this late one. Only the
      // socket whose close path is the latest to run for
      // the connection publishes and arms.
      if (ownClosePathGeneration === 0 || ownClosePathGeneration !== closePathGeneration) return;
      // One armed retry at a time: a standing handle is
      // cancelled before the new one replaces it, so no
      // superseded timer is orphaned beyond the shared
      // variable's reach - an explicit close, which
      // cancels the handle it can see, then leaves no
      // armed retry behind it, and no callback whose
      // authorization predates that close can construct
      // a socket in a later session. The retry is
      // installed before the state is published: a
      // listener may answer the publication by closing
      // the library, synchronously, and the close must
      // cancel the very timer the publication announces,
      // not a handle the arming then replaces.
      if (reconnectTimer) { global.clearTimeout(reconnectTimer); reconnectTimer = null; }
      // One failure steps the delay once: the arming stands
      // here, on the close event alone, so an error followed
      // by its close arms one timer and takes one step, never
      // two. The named disconnected state fires beside the
      // standing reconnecting one, so a page can show the
      // bridge down without reading the retry machinery.
      reconnectTimer = global.setTimeout(openSocket, reconnectDelay);
      reconnectDelay = Math.min(reconnectDelay * 2, 30000);
      fireState('disconnected');
      // A disconnected handler may have closed or reconnected the
      // session; its old close completion must not publish reconnecting.
      if (socketSession !== watchdogSession || closedByUser) return;
      fireState('reconnecting');
    }
    // The bounded close watchdog (issue 549). Armed when a
    // close is asked for, when an error's close has not
    // followed, or when the stale interval finds the socket
    // standing in CLOSING; the first arming stands, so the
    // bound runs from the close, never from a later look.
    // A socket whose recovery already ran arms nothing, and
    // the session mark leaves an explicit close final even
    // for a watchdog whose socket was already detached.
    ws._d2ArmCloseWatchdog = function () {
      if (watchdogTimer || closeRecoveryRan || closedByUser) return;
      if (typeof global.setTimeout !== 'function') return;
      var session = watchdogSession;
      watchdogTimer = global.setTimeout(function () {
        watchdogTimer = null;
        if (closedByUser || session !== watchdogSession) return;
        completeClose();
      }, CLOSE_WATCHDOG_MS);
    };
    ws.onclose = function (event) {
      // The server's loud closes carry their own
      // application codes (issue 549): 4001 liveness
      // eviction and 4002 output overflow. Marked before
      // the close path, so the snapshot ends short-form
      // entries standing at either. Any other code, 1006
      // included, is an ordinary drop.
      if (event && (event.code === 4001 || event.code === 4002)) {
        ws._d2LoudClose = true;
      }
      cancelCloseWatchdog();
      completeClose();
    };
    ws.onerror = function () {
      runClosePath();
      try { ws.close(); } catch (err) {}
      // The close path cleared the stale interval, so no
      // poll will ever see this socket standing in CLOSING:
      // the watchdog is armed here, explicitly, or an error
      // whose close event never lands stands for ever.
      ws._d2ArmCloseWatchdog();
    };
  }

  // Setting the page's handlers apart never empties what
  // an earlier leave saved (issue 549): a second
  // unsubscribe, or a reviving helper's cleanup, finds no
  // page handlers active, and overwriting the saved list
  // with that empty one lost the ownership the page's
  // resubscribe must restore. The saved list only grows
  // here; resubscribe is what clears it.
  function retainPageHandlers(sub) {
    if (!sub.retainedPageHandlers) sub.retainedPageHandlers = [];
    (sub.pageHandlers || []).forEach(function (handler) {
      if (sub.retainedPageHandlers.indexOf(handler) < 0) {
        sub.retainedPageHandlers.push(handler);
      }
    });
  }

  var D2WS = {
    connect: function (options) {
      connectOptions = options || {};
      closedByUser = false;
      openSocket();
    },
    subscribe: function (identity, handler) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity] || (subscriptions[identity] = { handlers: [], live: false, wireSpelling: identity });
      if (handler && sub.handlers.indexOf(handler) < 0) sub.handlers.push(handler);
      if (handler && !callSubscribing) {
        if (!sub.pageHandlers) sub.pageHandlers = [];
        if (sub.pageHandlers.indexOf(handler) < 0) sub.pageHandlers.push(handler);
      }
      // A page declaration of a short form while the stale
      // socket stands closing is fresh, not the entry that
      // stood at the stale close (issue 549); the close path
      // reads the mark and leaves it live for the successor.
      if (!callSubscribing && socket && socket._d2StaleClose
          && identity.indexOf('ws:cmd@') === 0) {
        sub.declaredAfterStale = true;
      }
      if (!sub.live) {
        sub.live = true;
        sub.declarationOrder = ++declarationOrderSeq;
        sub.serverEnded = false;
        sub.wireSpelling = identity;
        sub.unsubscribed = false;
        sub.displaced = false;
        // Stale-leave counts staged on this socket stand
        // across the retry: their refusals may still be
        // queued, and they answer the leaves, not this
        // declaration. Only counts staged on a replaced
        // socket have lapsed, and only those clear here.
        if (sub.staleLeaveRefusals
            && sub.staleLeaveRefusals.socket !== socket) {
          delete sub.staleLeaveRefusals;
        }
        // A new declaration starts untransmitted, however
        // the entry's earlier subscriptions went out: the
        // mark is this declaration's to earn, at its send
        // below or at the socket-open replay, and a stale
        // mark would let a later withdrawal retire
        // displaced entries this declaration never
        // displaced. The standing stamp clears on the same
        // terms (issue 437): a declaration made again is a
        // new declaration, and the next connection starts
        // it with its own spelling, never an attach for a
        // run this declaration has not started.
        sub.transmitted = false;
        sub.stoodAtClose = false;
        sub.replacementTransmitted = false;
        // A shared attach may have marked this entry as
        // rejoined beside its sibling. Reviving the entry
        // starts a new declaration, so that old mark must
        // not make the successor attach to the old run.
        sub.rejoined = false;
        if (identity.indexOf('ws:cmd:') === 0) {
          markSpelling(identity, 'rebased');
          declareReplacement(identity);
        }
        if (socket && socket.readyState === 1) {
          // A stale socket is waiting for close recovery. Keep a
          // fresh declaration for that successor instead of
          // executing it once here and again during replay.
          if (!socket._d2StaleClose && !socket._d2OpeningReplay) {
            socket.send(subscriptionWireForm(identity));
            sub.transmitted = true;
            if (isColonCmd(identity)) sub.replacementTransmitted = true;
          }
        }
        else openSocket();
      }
    },
    unsubscribe: function (identity) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity];
      if (!sub) return;
      forgetAttachTarget(identity);
      sub.attachFallbackAllowed = false;
      var heldByCurrentSocket = !!(sub.transmitted || sub.rejoined);
      // An ended entry owes no verb, but the leave still
      // ends the page's interest (issue 549): a helper
      // reviving the identity must not read the stale
      // handler as interest standing and keep its leave.
      if (!sub.live) {
        retainPageHandlers(sub);
        sub.pageHandlers = [];
        return;
      }
      sub.live = false;
      delete pendingDeclarationIds[identity];
      // The leave ends the page's interest in the entry as
      // it ends the subscription: a later one-shot call
      // reviving the identity must not read a stale page
      // handler as interest still standing (issue 549).
      // A call's own cleanup reaches here only where no
      // page handler stood, so nothing of the page's is
      // cleared by it. The handlers themselves stay
      // registered, and which of them were the page's is
      // remembered apart (issue 549): it counts as no
      // interest standing - a helper reviving the identity
      // still leaves it - but the page's own resubscribe
      // revives the subscription for those same handlers,
      // and must restore their ownership, or the next
      // helper timeout leaves a subscription the page is
      // listening to.
      retainPageHandlers(sub);
      sub.pageHandlers = [];
      // An entry the server has already ended is no longer
      // held there, so the leave below, when it actually
      // goes out on an open socket, draws the server's
      // not-subscribed refusal (issue 744). That refusal
      // answers this leave, not any fresh subscription
      // opened for the entry before it lands, so this
      // entry's own stale-refusal exception is armed for
      // it, exactly as a resubscribe arms it for its
      // leading unsubscribe: per entry, spent by the one
      // refusal it waits for, and cleared with the socket
      // by the close paths. A collector never stands
      // ended, so no exception is armed there, and a leave
      // never sent owes no refusal. An exception already
      // armed is preserved, never cleared here: in the
      // ended cycle - leave, subscribe, leave, subscribe,
      // all before the first leave's refusal lands - the
      // second leave is for a subscription the server
      // holds, so it draws no refusal of its own, and the
      // one refusal still owed is the first leave's. The
      // mark stays a boolean, not a count: counting this
      // leave too would shield a genuine refusal standing
      // behind the stale one.
      sub.staleUnsubRefusal = sub.staleUnsubRefusal
        || !!(sub.serverEnded && heldByCurrentSocket
          && socket && socket.readyState === 1);
      sub.serverEnded = false;
      // The entry's leave has gone out under this call:
      // a helper settling on the entry afterwards owes
      // no second leave of its own (its cleanup reads
      // this mark), where an entry the helper retired
      // locally still owes the server its leave.
      sub.unsubscribed = heldByCurrentSocket;
      if (heldByCurrentSocket) sendRaw('unsubscribe ' + identity);
      // The withdrawal ends the identity's standing as a
      // declaration too: it comes off its group's order,
      // and the latest pointer falls back to the
      // declaration before it, so a withdrawn replacement
      // no longer stands between the group's standing
      // entry and its resubscribe.
      if (identity.indexOf('ws:cmd:') === 0) {
        var groupKey = identity.split(':')[2] + '\n'
          + identityBaseCommand(identity);
        var wasLatest = latestByGroup[groupKey] === identity;
        // The socket-scoped mark is cleared on close. Keep
        // replacement transmission history independently so an
        // offline withdrawal can resolve the uncertain send.
        var wasTransmittedReplacement = !!sub.replacementTransmitted;
        var replacementConfirmed = !!confirmedDeclarations[identity];
        var transmittedOnCurrentSocket = !!sub.transmitted;
        var currentSocketOpen = !!(socket && socket.readyState === 1);
        var restoredIdentity = null;
        withdrawDeclaration(identity);
        // A run frame confirms that the server stood the new
        // spelling. A send without such a frame is uncertain even
        // if it was made on an open socket: the connection may end
        // before the server processes it. Restore the preceding
        // live spelling without replacing a run that may still
        // stand under the id.
        if (wasLatest && wasTransmittedReplacement) {
          if (replacementConfirmed) {
            retireDisplacedEntries(identity);
          } else {
            var previousIdentity = latestByGroup[groupKey];
            var previousSub = subscriptions[previousIdentity];
            if (previousSub && previousSub.live) {
              previousSub.stoodAtClose = !currentSocketOpen;
              previousSub.transmitted = false;
              previousSub.rejoined = false;
              previousSub.replacementTransmitted = false;
              previousSub.wireSpelling = previousIdentity;
              delete confirmedDeclarations[previousIdentity];
              if (currentSocketOpen) {
                restoredIdentity = previousIdentity;
                previousSub.stoodAtClose = false;
                previousSub.declarationOrder = ++declarationOrderSeq;
                // The id may still name a run started by the
                // uncertain replacement. Rejoin without claiming
                // arguments first; an attach refusal proves that
                // no run stands and permits a fresh declaration.
                if (isColonCmd(previousIdentity)) {
                  var attachRecord = rememberAttach(previousIdentity, previousIdentity,
                    [previousIdentity], true);
                  sendRaw(attachRecord.wireIdentity);
                } else {
                  sendRaw(previousIdentity);
                }
                previousSub.transmitted = true;
                previousSub.stoodAtClose = false;
              } else {
                previousSub.attachFallbackAllowed = isColonCmd(previousIdentity);
              }
            }
          }
        }
        // The ruled dual (issue 437): withdrawing an entry
        // whose verb never went out on this socket - the
        // deduplicated sibling of the attach rejoin is the
        // staged case - still sends its leave, and the
        // leave resolves to the run this connection holds
        // under the id, detaching the connection from it.
        // The hold is single for the whole id, so it is
        // gone for every entry of the id: the other held
        // entries end their liveness here, plainly,
        // without the displaced mark - nothing displaced
        // them, no leave is owed for them, and their
        // resubscribe is a clean revival. The transmitted
        // withdrawals above keep their own ground, the
        // 317 displacement, untouched by this.
        if (!transmittedOnCurrentSocket && sub.rejoined
            && socket && socket.readyState === 1) {
          // A's replacement attach above starts a fresh shared
          // hold; keep that restored entry live when retiring the
          // withdrawn hold shared with B.
          var bare = bareForm(identity);
          Object.keys(subscriptions).forEach(function (other) {
            if (other !== identity && other !== restoredIdentity && bareForm(other) === bare) {
              subscriptions[other].live = false;
            }
          });
        }
      }
    },
    resubscribe: function (identity) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity];
      if (!sub) return;
      var heldByCurrentSocket = !!(sub.transmitted || sub.rejoined);
      var openingNamedResubscribe = !!(socket && socket._d2OpeningReplay
        && sub.live && identity.indexOf('ws:cmd:') === 0);
      // A live entry whose spelling a later declaration
      // in its group has superseded is ordinarily left
      // untouched: the connection holds the replacement
      // run under this identity, and the re-send churn -
      // an unsubscribe that resolves to the held run,
      // then a subscribe that replaces it - would
      // terminate the replacement's producer. During
      // opening replay, an explicit named resubscribe from
      // the reconnected callback is the exception: it
      // stages the requested spelling as a new declaration.
      // Otherwise a reconnect replays live entries on open,
      // which is the re-send a standing subscription needs.
      if (sub.live && !openingNamedResubscribe
          && identity.indexOf('ws:cmd:') === 0) {
        var groupKey = identity.split(':')[2] + '\n'
          + identityBaseCommand(identity);
        if (latestByGroup[groupKey]
          && latestByGroup[groupKey] !== identity) {
          if (!socket || socket.readyState !== 1) openSocket();
          return;
        }
      }
      // A named resubscribe made by the reconnected callback
      // explicitly asks for a new run. The successor has not
      // replayed this identity yet, so discard the old socket's
      // standing and spelling evidence and stage this declaration
      // in callback order for the opening replay.
      if (openingNamedResubscribe) {
        sub.declarationOrder = ++declarationOrderSeq;
        sub.transmitted = false;
        sub.rejoined = false;
        sub.stoodAtClose = false;
        sub.replacementTransmitted = false;
        sub.wireSpelling = null;
        declareReplacement(identity);
      }
      // The page's own resubscribe restores the ownership
      // its unsubscribe set apart (issue 549), for the
      // handlers still registered; a short form re-declared
      // while the stale socket stands closing is a fresh
      // declaration on the subscribe path's terms.
      if (sub.retainedPageHandlers) {
        if (!sub.pageHandlers) sub.pageHandlers = [];
        sub.retainedPageHandlers.forEach(function (handler) {
          if (sub.handlers.indexOf(handler) >= 0
              && sub.pageHandlers.indexOf(handler) < 0) {
            sub.pageHandlers.push(handler);
          }
        });
        sub.retainedPageHandlers = [];
      }
      // A live long-form command can be explicitly
      // redeclared from a stale-state listener. Its old
      // transmission proves only that the retiring socket
      // held the previous run; preserving that mark would
      // make replay attach to the old id instead of sending
      // the requested spelling to start the requested run.
      if (socket && socket._d2StaleClose
          && identity.indexOf('ws:cmd:') === 0) {
        sub.transmitted = false;
        sub.replacementTransmitted = false;
        sub.rejoined = false;
        // This is a fresh declaration too. An explicit
        // retirement may skip the stale socket's close
        // snapshot, so do not carry its previous standing
        // stamp into the successor's replay.
        sub.stoodAtClose = false;
        sub.wireSpelling = null;
      }
      if (socket && socket._d2StaleClose
          && identity.indexOf('ws:cmd@') === 0) {
        sub.declaredAfterStale = true;
      }
      var wasLive = sub.live;
      var displaced = !!sub.displaced;
      // A revival is a new declaration: it starts
      // untransmitted, like a fresh subscribe, until its
      // own send below or the replay earns the mark. The
      // standing stamp clears on the same terms (issue
      // 437): the revived entry is a new declaration, and
      // the next connection starts it with its own
      // spelling, never an attach.
      if (!wasLive) {
        sub.declarationOrder = ++declarationOrderSeq;
        sub.transmitted = false;
        sub.stoodAtClose = false;
        sub.replacementTransmitted = false;
        // The rejoined mark is taken in the same block
        // (issue 480): the close snapshot judges standing
        // as live and (transmitted or rejoined), so a
        // stale rejoined mark from an earlier attach
        // rejoin would name the revived entry stood at
        // the snapshot, and its next replay would attach
        // for the id instead of declaring - the revival
        // is a new declaration and starts with the
        // entry's own spelling, never an attach.
        sub.rejoined = false;
        if (identity.indexOf('ws:cmd:') === 0) {
          markSpelling(identity, 'rebased');
          declareReplacement(identity);
        }
      }
      var staleLeaveSent = displaced
        && !!(socket && socket.readyState === 1);
      // The stale-refusal exception is armed only for the
      // one case it exists for: the subscription has ended
      // server-side (its closing frame arrived), so the
      // server no longer holds it, and the unsubscribe
      // below is actually sent on an open socket, so the
      // server will answer it with a subscription refusal.
      // That refusal belongs to the old subscription, not
      // the one opened below, so deliverRefusal must not
      // let it clear the new liveness. In every other case
      // - the server still holds the subscription and
      // accepts the unsubscribe silently, or the socket is
      // down and the unsubscribe is never sent - no such
      // refusal is coming, and the next subscription
      // refusal is a genuine answer to the new subscribe:
      // it must clear liveness as usual.
      if (sub.live && sub.serverEnded && heldByCurrentSocket
          && socket && socket.readyState === 1) {
        sub.staleUnsubRefusal = true;
      }
      if ((sub.live && heldByCurrentSocket) || displaced) {
        sendRaw('unsubscribe ' + identity);
      }
      sub.serverEnded = false;
      if (displaced) {
        sub.displaced = false;
        // Each transmitted stale leave counts one
        // outstanding refusal on this socket, so two
        // stale leaves in one turn are both answered for.
        // Whether a given leave's refusal is in fact owed
        // cannot be judged here: the leave may resolve
        // silently to a held run, or be refused. The
        // refusal path correlates the outstanding leave
        // with its response by the response's own shape
        // when it arrives, independently of anything the
        // group does in between. A leave never
        // transmitted owes nothing and counts nothing.
        if (staleLeaveSent) {
          if (sub.staleLeaveRefusals
            && sub.staleLeaveRefusals.socket === socket) {
            sub.staleLeaveRefusals.count += 1;
          }
          else {
            sub.staleLeaveRefusals = { socket: socket, count: 1 };
          }
        }
      }
      sub.live = true;
      if (socket && socket.readyState === 1 && !socket._d2StaleClose
          && !socket._d2OpeningReplay) {
        socket.send(subscriptionWireForm(identity));
        sub.transmitted = true;
        if (isColonCmd(identity)) sub.replacementTransmitted = true;
        // The emission above re-declares the entry's own
        // spelling, on the live restart and the inactive
        // revival alike: the recorded standing spelling
        // is spent from this point, since the connection
        // now holds the entry under its own spelling and
        // the server refuses the recorded one. Invalidate
        // it; the new run's frames record the standing
        // spelling afresh as they arrive (issue 437).
        // The superseded entry's no-op above returns
        // before any emission and keeps its recording, as
        // nothing was re-declared there.
        sub.wireSpelling = null;
      }
      else {
        // The offline branch mirrors the emission path
        // (issue 480), conditioned on the revival
        // declaring, judged on two limbs: the entry
        // neither stood at the close - its stoodAtClose
        // stamp clear as this resubscribe leaves it,
        // lapsed revivals and live entries that never
        // stood alike - nor holds transmission on the
        // socket now closing. The second limb covers the
        // resubscribe that lands while the socket is
        // closing, before the close snapshot finalizes
        // the stamp: an entry declared on this very
        // socket still reads clear on the unfinished
        // stamp, but its transmission here stands it at
        // the snapshot, so its replay attaches. Where
        // either limb holds, the replay only attaches
        // and declares nothing: the recorded spelling is
        // still the standing one the connection holds
        // the run under, and it is kept. Where neither
        // holds, the replay declares in the second pass,
        // so the recorded spelling is spent here, or
        // that pass sends the recorded replacement
        // spelling and the revived run carries the other
        // actor's arguments.
        if (!sub.stoodAtClose && !sub.transmitted) {
          sub.wireSpelling = null;
        }
        openSocket();
      }
    },
    send: function (identity, text) {
      if (socket && socket.readyState === 1) {
        var target = canonicalIdentity(identity);
        var sub = subscriptions[target];
        // A command declaration made or re-declared by a stale
        // listener is held for the successor socket, so this
        // transport cannot yet own input for that command.
        // Returning false lets the caller retry after reconnect
        // instead of sending input to the retiring run (issue 549).
        // A shared attach marks its deduplicated sibling as
        // rejoined, which is current-socket evidence too; both
        // marks clear when that socket closes.
        if (sub && (!(sub.transmitted || sub.rejoined)
            || (socket._d2StaleClose && sub.declaredAfterStale))) return false;
        // Where the run stands under another spelling -
        // a replacement observed on the wire, or the run
        // an attach rejoined under another actor's
        // spelling - the server holds this connection
        // under the standing spelling, and a send
        // addressed to the entry's own superseded
        // spelling is refused, the input lost. Address
        // the standing spelling instead: it is the
        // identity the attach rejoined to, the one the
        // run's own frames arrive under (issue 437).
        if (sub && sub.wireSpelling && sub.wireSpelling !== target) {
          target = sub.wireSpelling;
        }
        socket.send('send ' + target + ' ' + text);
        return true;
      }
      return false;
    },
    runCommand: function (command, options) {
      options = options || {};
      return new Promise(function (resolve, reject) {
        if (typeof command !== 'string' || command === '') {
          reject(outcomeError('invalid', 'D2WS.runCommand: a command string is required', ''));
          return;
        }
        var signal = options.signal || null;
        if (signal && signal.aborted) {
          reject(outcomeError('cancelled', 'D2WS.runCommand: the call was cancelled before it subscribed', ''));
          return;
        }
        var name = options.identity != null ? String(options.identity) : generatedOneshotName();
        // The command is written as a command line: its first
        // word is the dotted command and the rest, when any,
        // is the argument text, which the identity grammar
        // carries after the '?'.
        var cmdParts = /^(\S+)(?:\s+([\s\S]*))?$/.exec(command);
        if (!cmdParts) {
          reject(outcomeError('invalid', 'D2WS.runCommand: a command string is required', ''));
          return;
        }
        var cmdArgs = cmdParts[2] ? cmdParts[2].replace(/^\s+|\s+$/g, '') : '';
        var identity = canonicalIdentity(
          'ws:cmd:' + name + ':' + cmdParts[1] + (cmdArgs ? '?' + cmdArgs : '')
        );
        var lines = [];
        var settled = false;
        var timer = null;
        var expected = closingTexts(identity);
        var record = {
          name: name,
          base: identityBaseCommand(identity),
          identity: identity,
          identities: [identity],
          settleConnection: null,
          watches: [],
          watchReplacement: null,
          inheritedShield: false,
          shieldBuffer: [],
          resolveShield: function (kind, countsRemain) {
            // The count this call inherited has resolved,
            // and the outcome is this call's own: consumed
            // by the leave's refusal, the frames held so
            // far were written ahead of the response and
            // are discarded; retired by the current run's
            // closing line with no refusal - the leave
            // succeeded silently - they are the current
            // run's, collected in order. The inheritance
            // stands while further counts remain.
            if (kind === 'refusal') {
              record.shieldBuffer = [];
            }
            else {
              // A buffered frame keeps the classification
              // it arrived with: an ordinary line joins the
              // collection, and a refusal held in the buffer
              // takes the refusal road here, failing the
              // call as refused rather than flushing into
              // its lines as successful output.
              for (var bi = 0; bi < record.shieldBuffer.length; bi++) {
                var entry = record.shieldBuffer[bi];
                if (entry.kind === 'refusal'
                  || (entry.kind === undefined
                    && /^(Subscription|Send) refused:/.test(entry.raw))) {
                  record.shieldBuffer = [];
                  fail('refused', 'D2WS.runCommand: ' + entry.raw, true);
                  break;
                }
                lines.push(entry.raw);
              }
              record.shieldBuffer = [];
            }
            if (!countsRemain) record.inheritedShield = false;
          },
          generatedName: options.identity == null
        };

        function collected() { return lines.join('\n'); }
        function fail(kind, message, serverEnded) {
          settle(reject, outcomeError(kind, message, collected()), serverEnded);
        }
        function onAbort() {
          fail('cancelled', 'D2WS.runCommand: the call was cancelled');
        }
        record.settleConnection = function () {
          fail('connection', 'D2WS.runCommand: the page closed the connection while the command was pending');
        };
        // A later subscription under this call's name for the
        // same command with different arguments declares the
        // replacement run (the 317 rule), but the declaration
        // is not the replacement: the server creates the new
        // producer first and replaces only on success, and on
        // failure it preserves this call's run and this
        // connection's subscription to it. So the call keeps
        // its original binding and watches each declared
        // identity, retaining every watch until its outcome
        // is known: a refusal withdraws only that watch,
        // leaving the call bound wherever it stood, and a
        // declared run's first frame promotes the call onto
        // that run - standing in its entry, judging its
        // closing lines, and retiring the vacated entry,
        // which the server has already moved this connection
        // off. Watches declared before the promoting one can
        // never fire once it has - their runs were replaced
        // by it - so promotion drops them; watches declared
        // after it stay outstanding, and the call follows the
        // group onward if a later replacement stands. The
        // output collected from the first run stays
        // collected.
        function dropWatch(watch) {
          var wEntry = subscriptions[watch.identity];
          if (wEntry) {
            var wi = wEntry.handlers.indexOf(watch.handler);
            if (wi >= 0) wEntry.handlers.splice(wi, 1);
          }
          if (watch.identity !== record.identity) {
            var ii = record.identities.indexOf(watch.identity);
            if (ii >= 0) record.identities.splice(ii, 1);
          }
          var ri = record.watches.indexOf(watch);
          if (ri >= 0) record.watches.splice(ri, 1);
        }
        function clearWatches() {
          while (record.watches.length) {
            dropWatch(record.watches[record.watches.length - 1]);
          }
        }
        // Settling early with watches outstanding: the
        // entry this call stands on was vacated in fact when
        // the replacement was declared, and the retirement
        // its promotion would have done is owed independently
        // of this call's promise, so each watch becomes a
        // deferred retirement registered against the
        // declared identity.
        function deferWatches() {
          var outstanding = record.watches.slice();
          for (var i = 0; i < outstanding.length; i++) {
            var declared = outstanding[i].identity;
            dropWatch(outstanding[i]);
            deferRetirement(record.identity, declared);
          }
          return outstanding.length > 0;
        }
        function promote(newIdentity) {
          var oldIdentity = record.identity;
          var oldEntry = subscriptions[oldIdentity];
          if (oldEntry) {
            var oi = oldEntry.handlers.indexOf(handler);
            if (oi >= 0) oldEntry.handlers.splice(oi, 1);
            oldEntry.live = false;
            if (oldEntry.handlers.length === 0) {
              delete subscriptions[oldIdentity];
            }
          }
          var staleIdx = record.identities.indexOf(oldIdentity);
          if (staleIdx >= 0) record.identities.splice(staleIdx, 1);
          record.identity = newIdentity;
          expected = closingTexts(newIdentity);
        }
        record.watchReplacement = function (newIdentity) {
          // One watch per declared identity, however many
          // calls join the declaration that carried it.
          for (var w = 0; w < record.watches.length; w++) {
            if (record.watches[w].identity === newIdentity) return;
          }
          var watch = { identity: newIdentity, handler: null };
          watch.handler = function (frame, sourceToken) {
            if (settled || !frame || typeof frame.raw !== 'string') return;
            // A watch already spent or dropped is inert,
            // even when a handler snapshot taken before its
            // removal still reaches it.
            if (record.watches.indexOf(watch) < 0) return;
            if (frame.kind === 'refusal'
              || (frame.kind === undefined
                && /^(Subscription|Send) refused:/.test(frame.raw))) {
              dropWatch(watch);
              noteDeclarationRefused(newIdentity);
              return;
            }
            // A watch superseded by a later declaration is
            // spent without promoting only once that
            // declaration has been confirmed by a frame, or
            // when the watched run itself closes under it:
            // an unconfirmed declaration may still be
            // refused, and its rollback restores the pointer
            // to this identity, where the standing watch
            // then carries the call as usual. While the
            // outcome is open the watch stands and this
            // frame is not its to act on.
            var groupKey = record.name + '\n' + record.base;
            if (latestByGroup[groupKey] !== newIdentity) {
              var superseder = latestByGroup[groupKey];
              // A declaration made during this frame's own
              // delivery has not moved the pointer for this
              // frame: the frame belongs to the watched run
              // as it stood when its delivery began, and the
              // new declaration's standing is decided by its
              // own outcome - so the watch acts on the frame
              // as if the pointer had not moved, and the
              // promotion below runs.
              var movedDuringThisFrame = !!superseder
                && declarationFrame[superseder] === frameSeq;
              if (!movedDuringThisFrame) {
                var ownTexts = closingTexts(newIdentity);
                var ownClosing = frame.kind === 'closing'
                  || (frame.kind === undefined
                    && (frame.raw === ownTexts.end
                      || frame.raw === ownTexts.error));
                if (superseder && confirmedDeclarations[superseder]) {
                  // The superseding declaration stood: the
                  // watch is spent, and the call follows the
                  // superseder through its own watch on it.
                  dropWatch(watch);
                  return;
                }
                if (!ownClosing) {
                  // The superseding declaration is still
                  // unconfirmed - it may yet be refused, and
                  // its rollback restores this identity - so
                  // the watched run's frames are the call's
                  // to collect while the outcome is open.
                  // The watch stands; only the promotion
                  // waits.
                  handler(frame, sourceToken);
                  return;
                }
                if (superseder) {
                  // The watched run closes under a
                  // declaration whose outcome is still open:
                  // fall through and promote on the closing
                  // line - the call settles on the run it
                  // watched, whatever the open declaration
                  // comes to.
                }
              }
            }
            // The promoting watch and every watch declared
            // before it are spent; later watches stay.
            // Promotion switches the current identity first,
            // so dropping the spent watches keeps the
            // promoted identity on the record.
            var at = record.watches.indexOf(watch);
            var spent = record.watches.slice(0, at + 1);
            promote(newIdentity);
            for (var s = 0; s < spent.length; s++) dropWatch(spent[s]);
            var wEntry = subscriptions[newIdentity];
            if (wEntry && wEntry.handlers.indexOf(handler) < 0) {
              wEntry.handlers.push(handler);
            }
            handler(frame, sourceToken);
          };
          record.watches.push(watch);
          var entry = subscriptions[newIdentity];
          if (entry && entry.handlers.indexOf(watch.handler) < 0) {
            entry.handlers.push(watch.handler);
          }
          if (record.identities.indexOf(newIdentity) < 0) {
            record.identities.push(newIdentity);
          }
        };
        // The cleanup removes everything the call registered:
        // its timer, its abort listener, its state handler and
        // its frame handler, and leaves the identity. Where
        // the server still holds the subscription (timeout,
        // cancellation, connection loss) the unsubscribe verb
        // is what leaves - unless another one-shot call is
        // still pending on the same entry, or anywhere in
        // this call's replacement group (the server resolves
        // an unsubscribe naming an earlier spelling of the
        // group to the run the group currently holds, which
        // may be a group member's), in which case only this
        // call's handler goes and the subscription stands for
        // the call that remains. Where the server
        // already ended it - the closing line detaches every
        // subscriber as the producer is forgotten, and a
        // refusal never stood - the verb would draw a not-held
        // refusal under this identity, whose delivery marks
        // the identity not-live here and would silently drop
        // the frames of the identity's next subscription, so
        // the leaving is done locally instead.
        function cleanup(serverEnded) {
          if (timer !== null) {
            if (typeof global.clearTimeout === 'function') global.clearTimeout(timer);
            timer = null;
          }
          if (signal && typeof signal.removeEventListener === 'function') {
            signal.removeEventListener('abort', onAbort);
          }
          // The invariant this fallback stands on:
          // stateRegistration is assigned by the onstate
          // call itself, so a cleanup that runs before
          // that assignment - setup settling the call
          // synchronously - runs when onState was never
          // registered at all, and removing it here is a
          // no-op that leaves nothing behind. Registration
          // and the assignment must stay the one step: a
          // registration made separately ahead of it would
          // leave this fallback removing a reference that
          // was never the registered one.
          var registered = stateRegistration || onState;
          var sIdx = stateHandlers.indexOf(registered);
          if (sIdx >= 0) stateHandlers.splice(sIdx, 1);
          var pIdx = pendingRunCalls.indexOf(record);
          if (pIdx >= 0) pendingRunCalls.splice(pIdx, 1);
          var deferredAny = false;
          if (!serverEnded) deferredAny = deferWatches();
          else clearWatches();
          for (var i = 0; i < record.identities.length; i++) {
            var stood = subscriptions[record.identities[i]];
            if (stood) {
              var hIdx = stood.handlers.indexOf(handler);
              if (hIdx >= 0) stood.handlers.splice(hIdx, 1);
            }
          }
          // The last pending helper off an identity this
          // call vacated by settling early: its entry stops
          // reporting live at once - no helper stands on it
          // any longer, and the deferred retirements keep
          // only their refused-branch leave outstanding.
          // A handler of the page's own never vacated it
          // (issue 549): the entry stays live while the
          // replacement is unconfirmed, a confirmed
          // replacement retires it through the deferred
          // track, and a refused one leaves the page's
          // entry delivering, as the server kept it.
          if (deferredAny
            && pendingCallsOn(record.identity, record) === 0
            && !pageInterestOn(record.identity)) {
            retireVacatedEntry(record.identity);
          }
          var current = subscriptions[record.identity];
          if (serverEnded) {
            if (current) current.live = false;
          } else if (record.identity.indexOf('ws:cmd@') === 0
            && pendingCallsOn(record.identity, record) === 0
            && !pageInterestOn(record.identity)) {
            // A short-form identity is its own server run:
            // the identity is the command and its arguments
            // together, different arguments run side by
            // side, and the named form's replacement never
            // reaches it. Another call of the group pending
            // on different arguments therefore does not hold
            // this call's leave back - the verb names this
            // call's exact identity and detaches its run
            // alone, at its own settle. An exact-identity
            // join still holds the leave back, through the
            // pending count on the identity itself. An
            // entry the page itself has already
            // unsubscribed owes no second leave: the verb
            // went out under the page's own call, and a
            // second one would land on the run a retry of
            // this identity stands next.
            if (current && current.live) D2WS.unsubscribe(record.identity);
            else if (current && current.unsubscribed) { /* leave already sent */ }
            else sendRaw('unsubscribe ' + record.identity);
            if (current) current.live = false;
          } else if (pendingCallsOn(record.identity, record) === 0
            && pendingInGroup(record) === 0
            && !pageInterestInGroup(record)) {
            // The leave is the group's, not only this
            // call's: the server resolves an unsubscribe
            // naming any spelling of the group to the run
            // the group currently holds, so the one verb
            // detaches the held replacement, and every
            // declared entry in the group is retired with
            // it - a later call on any of those identities
            // subscribes afresh instead of joining an entry
            // this connection has left. Where this call's
            // own entry was already retired locally (the
            // early retire above), the unsubscribe call
            // cannot speak for it and the verb goes out
            // verbatim, as the deferred leave's own
            // fallback sends it. An entry the page itself
            // has already unsubscribed owes no second
            // leave either, the short-form branch's own
            // check: the verb went out under the page's
            // call, and a second one would land on the
            // run a retry of this identity stands next.
            // The leave is owned by the identity whose run
            // the connection still holds, which is not
            // always this call's: where this call's entry
            // was left earlier and a later declaration of
            // the group took the held subscription, the
            // owed leave is the later identity's, and this
            // call's earlier leave does not discharge it.
            var order = groupDeclarations[record.name + '\n' + record.base] || [];
            var owed = record.identity;
            if (!(current && current.live)) {
              for (var o = order.length - 1; o >= 0; o--) {
                var owedEntry = subscriptions[order[o]];
                if (owedEntry && owedEntry.live) { owed = order[o]; break; }
              }
            }
            var owedSub = subscriptions[owed];
            if (owedSub && owedSub.live) D2WS.unsubscribe(owed);
            else if (owedSub && owedSub.unsubscribed) { /* the owed leave already went out */ }
            else sendRaw('unsubscribe ' + owed);
            // The declared identity's last detach settles
            // the retirements tracking it: no frame can
            // reach their handlers once this connection has
            // left the run.
            settleDeferredOn(record.identity);
            for (var g = 0; g < order.length; g++) {
              var member = order[g];
              if (member === record.identity) continue;
              settleDeferredOn(member);
              var memberEntry = subscriptions[member];
              if (memberEntry
                && pendingCallsOn(member, record) === 0) {
                memberEntry.live = false;
                if (memberEntry.handlers.length === 0) {
                  delete subscriptions[member];
                }
              }
            }
          }
          // The last pending call out of the group retires
          // the entries the group guard left standing: an
          // entry a settled call vacated - above all a
          // short-form entry, which no watch or deferred
          // path ever touches - otherwise stands live for a
          // later call on that identity to join silently,
          // while the run it names is gone. Only entries no
          // one stands on are retired: no handlers, and no
          // pending call.
          if (pendingInGroup(record) === 0) {
            Object.keys(subscriptions).forEach(function (id) {
              if (id === record.identity) return;
              if (id.indexOf('ws:cmd:') !== 0
                && id.indexOf('ws:cmd@') !== 0) return;
              if (identityGroupName(id) !== record.name) return;
              if (identityBaseCommand(id) !== record.base) return;
              if (pendingCallsOn(id, null) !== 0) return;
              var entry = subscriptions[id];
              if (!entry || entry.handlers.length !== 0) return;
              entry.live = false;
              delete subscriptions[id];
            });
          }
          for (var j = 0; j < record.identities.length; j++) {
            var after = subscriptions[record.identities[j]];
            if (after && !after.live && after.handlers.length === 0) {
              delete subscriptions[record.identities[j]];
            }
          }
          // A settled call's declaration tracking is
          // pruned with it, on the shape the completion
          // path set for latestByGroup, so settled calls
          // leave no residue in the tracking maps on a
          // long-lived page. The per-identity entries -
          // the declaration's frame stamp and its
          // confirmation - go when no other pending call
          // stands on the identity. The group-shared
          // entries are narrower: the group key, its
          // rollback count, the refused record and the
          // spelling marks are the group's history,
          // which the next call in the group inherits
          // when it declares, so they are a call's own
          // residue only where the call's name was
          // generated for it - a generated name is
          // unique to the call and no later declaration
          // can reuse it - and only when the group
          // stands idle with its order empty.
          if (pendingCallsOn(record.identity, null) === 0) {
            delete declarationFrame[record.identity];
            delete confirmedDeclarations[record.identity];
            if (record.generatedName
              && record.identity.indexOf('ws:cmd:') === 0
              && pendingInGroup(record) === 0) {
              var trackKey = record.name + '\n' + record.base;
              withdrawDeclaration(record.identity);
              delete refusedDeclarations[record.identity];
              delete spellingMarks[record.identity];
              var trackOrder = groupDeclarations[trackKey];
              if (trackOrder && trackOrder.length === 0) {
                delete groupDeclarations[trackKey];
                delete groupRollbackCount[trackKey];
              }
            }
          }
        }
        function settle(fn, value, serverEnded) {
          if (settled) return;
          settled = true;
          cleanup(serverEnded);
          fn(value);
        }
        function handler(frame, sourceToken) {
          if (settled || !frame || typeof frame.raw !== 'string') return;
          if (sourceToken && sourceToken.seenRunCommandRecords) {
            if (sourceToken.seenRunCommandRecords.indexOf(record) >= 0) return;
            sourceToken.seenRunCommandRecords.push(record);
          }
          if (record.inheritedShield) {
            var shieldEntry = subscriptions[record.identity];
            if (shieldEntry && shieldEntry.staleLeaveRefusals) {
              // The leave's response is still
              // outstanding: hold the frame undecided.
              // The buffer owns the call's collection
              // order until the count resolves - every
              // line the handler serves is held in
              // arrival order, a watched replacement's
              // lines included, so the resolution's
              // flush keeps the buffered prefix ahead of
              // the lines that followed it. Ownership is
              // decided on this call alone when the
              // count resolves, by the resolver's push
              // to resolveShield. The frame is held with
              // its kind, so a refusal buffered here keeps
              // its classification for the flush.
              record.shieldBuffer.push({ raw: frame.raw, kind: frame.kind });
              return;
            }
            record.inheritedShield = false;
          }
          var line = frame.raw;
          // Classification is on the frame's kind, as
          // everywhere in this bridge: a refusal is a frame
          // of kind 'refusal' and the run's end is a frame
          // of kind 'closing', never a reading of the output
          // text. The text tests stand only for a frame
          // whose envelope carried no kind.
          if (frame.kind === 'refusal'
            || (frame.kind === undefined
              && /^(Subscription|Send) refused:/.test(line))) {
            fail('refused', 'D2WS.runCommand: ' + line, true);
            return;
          }
          if (frame.kind === 'closing'
            || (frame.kind === undefined
              && (line === expected.end || line === expected.error
                || line === expected.unknown))) {
            // The frame stands identified as the run's
            // closing by its kind. The unreadable closing
            // keeps precedence, read from the closing line
            // itself, the one text read that classifies no
            // output. Every other outcome is the envelope's
            // structural fields alone (issue 548): a signal
            // or a non-zero exit_code rejects failed, with
            // exitCode and signal carried on the error, one
            // of them null, and the output preserved; only
            // exit_code 0 alone resolves. Unknown is read
            // at its real breadth (issue 548): the server
            // sends both fields null under its unknown line,
            // and a closing is unknown likewise when either
            // status field stands present with no numeric
            // code and no numeric signal, when a status
            // field stands neither null nor a number, or
            // when the line itself is the unknown line,
            // fields or none. Unknown is an error, never a
            // success, and no code is invented for it. An
            // envelope carrying no status fields at all
            // under the ordinary finished line is the older
            // protocol, whose finished line was its whole
            // contract, and resolves as before.
            if (line === expected.error) {
              fail('error', 'D2WS.runCommand: ' + line, true);
              return;
            }
            var env = frame.json && typeof frame.json === 'object'
              ? frame.json : {};
            var exitCode = typeof env.exit_code === 'number'
              ? env.exit_code : null;
            var deathSignal = typeof env.signal === 'number'
              ? env.signal : null;
            var malformedStatus =
              ('exit_code' in env && env.exit_code !== null
                && typeof env.exit_code !== 'number')
              || ('signal' in env && env.signal !== null
                && typeof env.signal !== 'number');
            // Unknown and malformed beat the numeric
            // reading: a closing whose line says the status
            // could not be read, or whose status fields do
            // not parse, carries no trustworthy code even
            // when a number rides beside the fault, so it
            // rejects error and never failed. The remaining
            // unknown shape - fields present, no numeric
            // code or signal - is read after failure, so a
            // signal death, whose exit_code stands null,
            // still rejects failed.
            if (line === expected.unknown || malformedStatus) {
              fail('error', 'D2WS.runCommand: ' + line, true);
            }
            else if (deathSignal !== null
              || (exitCode !== null && exitCode !== 0)) {
              var failure = outcomeError('failed',
                'D2WS.runCommand: ' + line, collected());
              failure.exitCode = exitCode;
              failure.signal = deathSignal;
              settle(reject, failure, true);
            }
            else if (exitCode === null
              && ('exit_code' in env || 'signal' in env)) {
              fail('error', 'D2WS.runCommand: ' + line, true);
            }
            else if (exitCode === null && line !== expected.end) {
              // A fieldless closing is the older protocol
              // only under the ordinary finished line, whose
              // text was its whole contract. Any other typed
              // closing text with no status fields - a
              // failure line above all - names an outcome
              // the fields cannot confirm, so it is an
              // error, never a success read from silence.
              fail('error', 'D2WS.runCommand: ' + line, true);
            }
            else {
              settle(resolve, collected(), true);
            }
            return;
          }
          lines.push(line);
        }
        // A state replayed at registration describes the past,
        // not this call: only a close that fires while the call
        // is pending is its connection failure. The stale state
        // itself never settles the call; the close the stale mark
        // makes in the same tick does.
        var registering = true;
        function onState(state) {
          if (settled || registering) return;
          if (state === 'close') {
            fail('connection', 'D2WS.runCommand: the connection closed while the command was pending');
          }
        }
        var stateRegistration = D2WS.onstate(onState);
        registering = false;
        if (signal && typeof signal.addEventListener === 'function') {
          signal.addEventListener('abort', onAbort);
        }
        if (options.timeoutMs != null && typeof global.setTimeout === 'function') {
          var timeoutMs = Number(options.timeoutMs);
          if (isFinite(timeoutMs) && timeoutMs >= 0) {
            timer = global.setTimeout(function () {
              // A timeout expiring after the stale mark,
              // inside the watchdog window, must not
              // replace the documented outcome (issue
              // 549): the stale close, delivered or
              // watchdog-completed, settles the call as
              // connection carrying what it collected.
              if (socket && socket._d2StaleClose) return;
              fail('timeout', 'D2WS.runCommand: no closing line within ' + timeoutMs + ' ms');
            }, timeoutMs);
          }
        }
        // The record registers before the subscription is
        // made: setup can settle the call synchronously -
        // a construction throw fires the close state inside
        // the subscribe - and the cleanup that runs then
        // must find the record standing to take it out
        // again. A record pushed after the subscribe would
        // stand in the registry already settled, and a
        // later call on the identity would count it as
        // pending and hold its own leave back for it.
        pendingRunCalls.push(record);
        callSubscribing = true;
        try { D2WS.subscribe(identity, handler); }
        finally { callSubscribing = false; }
        // A call that joins an entry with a stale-leave
        // count outstanding joined the declaration that
        // followed the leave. The count tracks the
        // leave's response alone; the call's output is a
        // separate ownership, decided as that response
        // is accounted for: frames delivered while the
        // count stands are held undecided - if the
        // leave's refusal accounts for the count, they
        // were written ahead of it and belong to the
        // earlier run; if the count lapses with no
        // refusal (the leave succeeded silently), they
        // are the current run's own and are collected
        // when the count resolves.
        var joinedEntry = subscriptions[identity];
        record.inheritedShield = !!(joinedEntry
          && joinedEntry.staleLeaveRefusals);
        record.shieldBuffer = [];
        // The call joins its group as the group stands:
        // the rollback count it declares under is the one
        // later declarations judge it by - a call standing
        // from before a rollback follows the next kept
        // declaration, and a call that joined after one
        // takes a birth's treatment until a newer rollback
        // moves the count past it.
        record.declaredRollbackCount =
          groupRollbackCount[name + '\n' + record.base] || 0;
        // The subscription above declared this call's run at
        // the shared declaration point, which set the calls
        // pending before it watching. What remains is the
        // mirror case: this call joined an identity the
        // group has already replaced - its entry still live
        // locally, its run gone - so it watches the group's
        // latest declaration like a call that was pending
        // when the declaration was made. A call the setup
        // itself settled does none of this work.
        if (!settled) {
          var latest = latestByGroup[name + '\n' + record.base];
          if (latest && latest !== identity) {
            record.watchReplacement(latest);
          }
        }
      });
    },
    onstate: function (fn) {
      if (!fn) return;
      if (stateHandlers.indexOf(fn) < 0) stateHandlers.push(fn);
      if (bridgeDown && currentState !== 'disconnected') deliverState(fn, 'disconnected');
      if (currentState !== null) deliverState(fn, currentState);
      return fn;
    },
    unsubscribeAll: function () {
      Object.keys(subscriptions).forEach(function (identity) { D2WS.unsubscribe(identity); });
    },
    close: function () {
      // A repeated close changes no session, but it still
      // settles one-shot calls registered since the first close.
      if (closedByUser) {
        var repeatedPending = pendingRunCalls.slice();
        for (var repeatedIndex = 0; repeatedIndex < repeatedPending.length; repeatedIndex++) {
          repeatedPending[repeatedIndex].settleConnection();
        }
        return;
      }
      // An explicit close settles every pending one-shot call
      // as a connection failure through the call's own
      // cleanup; the state handlers see nothing of it, so the
      // replay rules for ordinary subscribers are untouched.
      // The close is marked and the socket detached before
      // the settles run: a settling call's cleanup leaves its
      // identity over the wire when a socket stands attached,
      // and a close owes the server nothing - with the socket
      // detached, the settles run entirely locally. The
      // detached socket is closed through its own close()
      // once the settles are done.
      var wasDown = bridgeDown;
      closedByUser = true;
      stateDispatch++;
      watchdogSession++;
      var ws = socket;
      socket = null;
      // The retirement settles the socket's once-guard:
      // its terminal events, whenever they arrive, run
      // no close path - the closedByUser shield drops on
      // the next connect, and the guard is what stands
      // after it.
      if (ws && ws._d2Retire) ws._d2Retire();
      var pending = pendingRunCalls.slice();
      for (var i = 0; i < pending.length; i++) pending[i].settleConnection();
      currentState = null;
      bridgeDown = false;
      // The backoff is this session's, not the next one's:
      // a close at the 30 second cap must not hand a later
      // connect() the stale cap as its first reconnect step.
      reconnectDelay = 1000;
      stale = false;
      if (staleTimer) { if (clearIntervalFn) clearIntervalFn(staleTimer); staleTimer = null; }
      if (reconnectTimer) { global.clearTimeout(reconnectTimer); reconnectTimer = null; }
      if (ws) {
        try { ws.close(); } catch (err) {}
      }
      if (wasDown) dispatchState('closed');
    }
  };

  global.D2WS = D2WS;
})(typeof window !== 'undefined' ? window : globalThis);
