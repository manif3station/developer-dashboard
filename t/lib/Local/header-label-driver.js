// header-label-driver.js - issue 256 behaviour driver.
//
// Loads the real share/public/js/websocket.js and the dashboard
// page's own header script (extracted from the rendered page by
// t/1091) into one vm context, over a scripted fake WebSocket
// and a fake DOM whose elements are the rendered page's own ids.
// The driver opens the socket, lets the page's subscription go
// out, then delivers a collectors snapshot frame and a single
// status row frame, and reports what the page did: the frames
// sent, the final top-status markup, every DOM write and every
// element lookup. The assertions live in
// t/1091-header-ws-label-driver.t.
//
// Usage: node header-label-driver.js <websocket.js> <header script> <spec.json>
// Spec: { "ids": [ ... ], "snapshot": { ... }, "row": { ... } }

'use strict';

const fs = require('fs');
const vm = require('vm');

const librarySource = fs.readFileSync(process.argv[2], 'utf8');
const headerSource = fs.readFileSync(process.argv[3], 'utf8');
const spec = JSON.parse(fs.readFileSync(process.argv[4], 'utf8'));

const facts = {
  sent: [],
  writes: [],
  lookups: [],
  errors: [],
  top_html: null,
};

class FakeWebSocket {
  constructor(url) {
    this.url = url;
    this.readyState = 0;
    FakeWebSocket.instances.push(this);
  }
  send(text) { facts.sent.push(String(text)); }
  close() { this.readyState = 3; }
  open() {
    this.readyState = 1;
    if (this.onopen) this.onopen();
  }
  receive(payload) {
    if (this.onmessage) this.onmessage({ data: JSON.stringify(payload) });
  }
}
FakeWebSocket.instances = [];

function makeElement(id) {
  const el = { id, _text: '', _html: '', attrs: {} };
  Object.defineProperty(el, 'textContent', {
    get() { return this._text; },
    set(value) {
      this._text = String(value);
      facts.writes.push({ id, prop: 'textContent', value: String(value) });
    },
  });
  Object.defineProperty(el, 'innerHTML', {
    get() { return this._html; },
    set(value) {
      this._html = String(value);
      facts.writes.push({ id, prop: 'innerHTML', value: String(value) });
    },
  });
  el.setAttribute = (name, value) => {
    el.attrs[name] = String(value);
    facts.writes.push({ id, prop: 'attr:' + name, value: String(value) });
  };
  return el;
}

const elements = {};
for (const id of spec.ids) elements[id] = makeElement(id);

const sandbox = {
  WebSocket: FakeWebSocket,
  location: { protocol: 'http:', hostname: '127.0.0.1' },
  document: {
    getElementById(id) {
      facts.lookups.push(id);
      return elements[id] || null;
    },
  },
  console: {
    error: (...args) => facts.errors.push(args.map(String).join(' ')),
    log: () => {},
    warn: () => {},
  },
  setTimeout,
  clearTimeout,
  setInterval: () => 1,
  clearInterval: () => {},
};
vm.createContext(sandbox);
vm.runInContext(librarySource, sandbox);
vm.runInContext(headerSource, sandbox);

const socket = FakeWebSocket.instances[0];
if (socket) {
  socket.open();
  if (spec.snapshot) socket.receive(spec.snapshot);
  if (spec.row) socket.receive(spec.row);
}

const top = elements['status-on-top'];
facts.top_html = top ? top.innerHTML : null;

process.stdout.write(JSON.stringify(facts) + '\n');
