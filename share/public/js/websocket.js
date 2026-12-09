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
//
// Handlers receive one frame object per frame: { raw, json },
// where raw is the frame text and json is the parsed JSON value
// when the frame parses as JSON, otherwise null.
//
// Routing: the server's streams carry no identity tag, so JSON
// frames are routed by their shape (the all-collectors snapshot
// and its row pushes to the ws:collectors handlers, the status
// command's summary and rows to its handlers) and text frames go
// to the handlers of the live text-stream identities (collector
// and command streams). A page holding one text subscription -
// the normal case - therefore routes exactly; a page holding
// several text streams sees their lines together and tells them
// apart by their content, as the streams themselves carry it.
// Refusal frames are delivered to every live handler, so a
// refused action is visible wherever the page listens.
(function (global) {
  'use strict';

  var STATUS_IDENTITY = 'ws:cmd@d2.ws.status';
  var COLLECTORS_IDENTITY = 'ws:collectors';

  var subscriptions = {};    // identity -> { handlers: [], live: bool }
  var stateHandlers = [];
  var socket = null;
  var connecting = false;
  var closedByUser = false;
  var reconnectTimer = null;
  var connectOptions = {};
  var hasConnected = false;

  function scheme() {
    return global.location && global.location.protocol === 'https:' ? 'wss:' : 'ws:';
  }

  function endpoint() {
    if (connectOptions.url) return connectOptions.url;
    var host = global.location && global.location.hostname ? global.location.hostname : '127.0.0.1';
    var port = connectOptions.port || 7531;
    return scheme() + '//' + host + ':' + port;
  }

  function fireState(state) {
    stateHandlers.slice().forEach(function (fn) {
      try { fn(state); } catch (err) {}
    });
  }

  function deliver(identity, frame) {
    var sub = subscriptions[identity];
    if (!sub || !sub.live) return;
    sub.handlers.slice().forEach(function (fn) {
      try { fn(frame); } catch (err) {}
    });
  }

  function routeLine(line) {
    var json = null;
    try { json = JSON.parse(line); } catch (err) { json = null; }
    var frame = { raw: line, json: json };
    if (json && typeof json === 'object') {
      if (Array.isArray(json.array) && json.hash) { deliver(COLLECTORS_IDENTITY, frame); return; }
      if (typeof json.prog === 'string' && typeof json.status === 'string') { deliver(COLLECTORS_IDENTITY, frame); return; }
      if (typeof json.identity === 'string' || typeof json.server_uptime_seconds === 'number') { deliver(STATUS_IDENTITY, frame); return; }
      deliver(COLLECTORS_IDENTITY, frame);
      deliver(STATUS_IDENTITY, frame);
      return;
    }
    if (/refused/i.test(line)) {
      Object.keys(subscriptions).forEach(function (identity) { deliver(identity, frame); });
      return;
    }
    Object.keys(subscriptions).forEach(function (identity) {
      if (identity === COLLECTORS_IDENTITY || identity === STATUS_IDENTITY) return;
      deliver(identity, frame);
    });
  }

  function route(data) {
    var raw = typeof data === 'string' ? data : String(data);
    // A frame is the unit: most frames are one value (a text line
    // or one JSON document, possibly pretty-printed across
    // lines), so route the frame whole first. The status
    // command's snapshot is the one multi-value frame - newline-
    // joined compact JSON lines - and it is routed line by line
    // when the whole frame does not parse as one JSON document.
    var json = null;
    try { json = JSON.parse(raw); } catch (err) { json = null; }
    if (json && typeof json === 'object') { routeLine(raw); return; }
    if (raw.indexOf('\n') >= 0) {
      raw.split('\n').forEach(function (line) {
        if (line.length) routeLine(line);
      });
      return;
    }
    routeLine(raw);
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
      fireState(hasConnected ? 'reconnected' : 'open');
      hasConnected = true;
      Object.keys(subscriptions).forEach(function (identity) {
        if (subscriptions[identity].live) ws.send(identity);
      });
    };
    ws.onmessage = function (event) { route(event.data); };
    ws.onclose = function () {
      if (socket === ws) socket = null;
      connecting = false;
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
      var sub = subscriptions[identity] || (subscriptions[identity] = { handlers: [], live: false });
      if (handler && sub.handlers.indexOf(handler) < 0) sub.handlers.push(handler);
      if (!sub.live) {
        sub.live = true;
        if (socket && socket.readyState === 1) socket.send(identity);
        else openSocket();
      }
    },
    unsubscribe: function (identity) {
      var sub = subscriptions[identity];
      if (!sub || !sub.live) return;
      sub.live = false;
      sendRaw('unsubscribe ' + identity);
    },
    resubscribe: function (identity) {
      var sub = subscriptions[identity];
      if (!sub) return;
      if (sub.live) sendRaw('unsubscribe ' + identity);
      sub.live = true;
      if (socket && socket.readyState === 1) socket.send(identity);
      else openSocket();
    },
    send: function (identity, text) {
      sendRaw('send ' + identity + ' ' + text);
    },
    onstate: function (fn) {
      if (fn && stateHandlers.indexOf(fn) < 0) stateHandlers.push(fn);
    },
    unsubscribeAll: function () {
      Object.keys(subscriptions).forEach(function (identity) { D2WS.unsubscribe(identity); });
    },
    close: function () {
      closedByUser = true;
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
