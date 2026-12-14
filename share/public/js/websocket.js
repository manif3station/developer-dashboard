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
//   D2WS.send('ws:cmd@d2.ws.echo', 'ping');
//
// A state handler registered with onstate after the connection
// already has a state is told the current state immediately, so
// a late subscriber is never left guessing; a handler registered
// before the first state fires hears the states as they come.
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
// so it is delivered without clearing the new liveness. The frame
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
// through onstate until the next frame clears it.
(function (global) {
  'use strict';

  var LIVENESS_IDENTITY = 'ws:liveness';
  var STALE_AFTER_MS = 45000;

  var subscriptions = {};    // identity -> { handlers: [], live: bool }
  var stateHandlers = [];
  var currentState = null;   // the last state fired, for late onstate replay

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

  // The held key a frame's identity answers to: the exact
  // key when held, otherwise the one held key sharing the
  // frame's bare identity, otherwise the identity itself
  // (held nowhere, and the frame is delivered nowhere).
  function resolveKey(identity) {
    if (subscriptions[identity]) return identity;
    var bare = bareForm(identity);
    var matches = Object.keys(subscriptions).filter(function (key) {
      return bareForm(key) === bare;
    });
    return matches.length === 1 ? matches[0] : identity;
  }
  var socket = null;
  var connecting = false;
  var closedByUser = false;
  var reconnectTimer = null;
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
        global.console.error('D2WS: a connection state handler threw for state ' + state + ':', err);
      }
    }
  }

  function fireState(state) {
    currentState = state;
    stateHandlers.slice().forEach(function (fn) { deliverState(fn, state); });
  }

  function deliver(identity, frame) {
    var sub = subscriptions[identity];
    if (!sub || !sub.live) return;
    sub.handlers.slice().forEach(function (fn) {
      try { fn(frame); } catch (err) {
        if (global.console && typeof global.console.error === 'function') {
          global.console.error('D2WS: a subscription handler threw for ' + identity + ':', err);
        }
      }
    });
  }

  function noteFrame() {
    lastFrameAt = Date.now();
    if (stale) {
      stale = false;
      fireState('open');
    }
  }

  function checkStale() {
    if (!socket || socket.readyState !== 1 || stale || !lastFrameAt) return;
    if (Date.now() - lastFrameAt >= STALE_AFTER_MS) {
      stale = true;
      fireState('stale');
    }
  }

  function deliverRefusal(identity, frame) {
    var sub = subscriptions[identity];
    if (sub && sub.staleUnsubRefusal) {
      // This refusal answers the leading unsubscribe a
      // resubscribe sent for the previous subscription, not
      // the subscription the resubscribe has just opened:
      // the server refused the unsubscribe because it no
      // longer held that subscription (the ended case), and
      // the new subscription stands. Deliver the refusal and
      // leave the new subscription live.
      sub.staleUnsubRefusal = false;
      deliver(identity, frame);
      return;
    }
    deliver(identity, frame);
    if (sub) { sub.live = false; sub.serverEnded = false; }
  }

  function route(data) {
    var raw = typeof data === 'string' ? data : String(data);
    noteFrame();
    var env = null;
    try { env = JSON.parse(raw); } catch (err) { env = null; }
    if (!env || typeof env !== 'object' || typeof env.identity !== 'string'
        || !Object.prototype.hasOwnProperty.call(env, 'payload')) {
      // Not an envelope: the connection-level protocol error. It
      // answers to no identity, so it is delivered nowhere; it
      // still proved the connection alive (noteFrame above).
      return;
    }
    // The liveness identity carries two payload shapes: the
    // heartbeat (an object payload) is consumed here as a beat
    // and nothing more, while a string payload is an answer to a
    // subscribe attempt on the reserved identity and takes the
    // ordinary path below, refusal handling included.
    if (env.identity === LIVENESS_IDENTITY && typeof env.payload !== 'string') return;
    var identity = resolveKey(canonicalIdentity(env.identity));
    var payload = env.payload;
    // The last spelling seen on the wire for this subscription:
    // it names the run actually standing under the identity,
    // with that run's arguments, and it is the spelling the
    // reconnect replay joins on. Only a frame that evidences
    // a standing run may record it - the run's own output and
    // closing frames. A refusal names an attempt that did not
    // stand and can arrive under a superseded spelling (a send
    // raced a replacement); it is delivered as before but
    // never moves the recorded spelling.
    var routedSub = subscriptions[identity];
    var isRefusal = env.kind === 'refusal'
      || (typeof payload === 'string' && env.kind === undefined
          && /^(Subscription|Send) refused:/.test(payload));
    if (routedSub && !isRefusal) routedSub.wireSpelling = env.identity;
    if (typeof payload === 'string') {
      // Issue 389: classification is on the envelope kind field
      // only, never on the payload text. A refusal is delivered
      // with the envelope as the frame's json; only a
      // subscription refusal marks the subscription not live -
      // a send refusal leaves it live. A closing frame is
      // delivered the same way, so a consumer settles on the
      // field. Output is delivered untouched, whatever its text.
      if (env.kind === 'refusal') {
        if (env.refusal_kind === 'send') deliver(identity, { raw: payload, json: env });
        else deliverRefusal(identity, { raw: payload, json: env });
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
        deliver(identity, { raw: payload, json: env });
        return;
      }
      if (env.kind === undefined && /^(Subscription|Send) refused:/.test(payload)) {
        // An envelope from before the kind field existed: the
        // text test is kept for that shape only.
        deliverRefusal(identity, { raw: payload, json: env });
        return;
      }
      var json = null;
      try { json = JSON.parse(payload); } catch (err) { json = null; }
      deliver(identity, {
        raw: payload,
        json: json && typeof json === 'object' ? json : null
      });
      return;
    }
    deliver(identity, { raw: JSON.stringify(payload), json: payload });
  }

  function sendRaw(text) {
    if (socket && socket.readyState === 1) socket.send(text);
  }

  function openSocket() {
    if (socket || connecting || closedByUser) return;
    connecting = true;
    var ws = new global.WebSocket(endpoint());
    socket = ws;
    ws.onopen = function () {
      connecting = false;
      lastFrameAt = Date.now();
      stale = false;
      if (!staleTimer && setIntervalFn) staleTimer = setIntervalFn(checkStale, 1000);
      fireState(hasConnected ? 'reconnected' : 'open');
      hasConnected = true;
      Object.keys(subscriptions).forEach(function (identity) {
        var sub = subscriptions[identity];
        if (!sub.live) return;
        // The replay joins on the last spelling seen on the
        // wire: under the server's replacement rule a frame
        // whose argument part differs from the standing
        // run's - the original arguments, or none - displaces
        // that run and terminates it, while the observed
        // spelling names the standing run's own arguments
        // and joins it undisplaced.
        ws.send(sub.wireSpelling || identity);
      });
    };
    ws.onmessage = function (event) { route(event.data); };
    ws.onclose = function () {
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
      });
      if (staleTimer) { if (clearIntervalFn) clearIntervalFn(staleTimer); staleTimer = null; }
      if (closedByUser) return;
      fireState('close');
      fireState('reconnecting');
      reconnectTimer = global.setTimeout(openSocket, 1000);
    };
    ws.onerror = function () {
      try { ws.close(); } catch (err) {}
    };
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
      if (!sub.live) {
        sub.live = true;
        sub.serverEnded = false;
        sub.wireSpelling = identity;
        if (socket && socket.readyState === 1) socket.send(identity);
        else openSocket();
      }
    },
    unsubscribe: function (identity) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity];
      if (!sub || !sub.live) return;
      sub.live = false;
      sub.serverEnded = false;
      sub.staleUnsubRefusal = false;
      sendRaw('unsubscribe ' + identity);
    },
    resubscribe: function (identity) {
      identity = canonicalIdentity(identity);
      var sub = subscriptions[identity];
      if (!sub) return;
      if (sub.live) {
        // The stale-refusal exception is armed only for the
        // one case it exists for: the subscription has ended
        // server-side (its closing frame arrived), so the
        // server no longer holds it, and this unsubscribe is
        // actually sent on an open socket, so the server
        // will answer it with a subscription refusal. That
        // refusal belongs to the old subscription, not the
        // one opened below, so route() must not let it clear
        // the new liveness. In every other case - the server
        // still holds the subscription and accepts the
        // unsubscribe silently, or the socket is down and the
        // unsubscribe is never sent - no such refusal is
        // coming, and the next subscription refusal is a
        // genuine answer to the new subscribe: it must clear
        // liveness as usual.
        if (sub.serverEnded && socket && socket.readyState === 1) {
          sub.staleUnsubRefusal = true;
        }
        sendRaw('unsubscribe ' + identity);
      }
      sub.serverEnded = false;
      sub.live = true;
      if (socket && socket.readyState === 1) socket.send(identity);
      else openSocket();
    },
    send: function (identity, text) {
      if (socket && socket.readyState === 1) {
        socket.send('send ' + canonicalIdentity(identity) + ' ' + text);
        return true;
      }
      return false;
    },
    onstate: function (fn) {
      if (!fn) return;
      if (stateHandlers.indexOf(fn) < 0) stateHandlers.push(fn);
      if (currentState !== null) deliverState(fn, currentState);
    },
    unsubscribeAll: function () {
      Object.keys(subscriptions).forEach(function (identity) { D2WS.unsubscribe(identity); });
    },
    close: function () {
      closedByUser = true;
      currentState = null;
      stale = false;
      if (staleTimer) { if (clearIntervalFn) clearIntervalFn(staleTimer); staleTimer = null; }
      if (reconnectTimer) { global.clearTimeout(reconnectTimer); reconnectTimer = null; }
      if (socket) {
        var ws = socket;
        socket = null;
        try { ws.close(); } catch (err) {}
      }
    }
  };

  global.D2WS = D2WS;
})(typeof window !== 'undefined' ? window : globalThis);
