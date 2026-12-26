// ws-dom-driver.js - issue 547 pins driver.
// Runs the real dashboard page, as the product rendered it,
// in jsdom with the real bridge library in place of its
// script tag and a scripted WebSocket under it. The socket
// fails, the disconnected surface is read from the DOM
// itself; the reconnect timer fires, the next socket opens,
// and the surface is read again. No source is judged here:
// every observation is the page's own document.
// Usage: node ws-dom-driver.js <page.html> <websocket.js>
// Exit 2 when jsdom is not staged (DD_JSDOM_NODE_MODULES
// through NODE_PATH, the t/1124 pattern).
'use strict';
const fs = require('fs');

let JSDOM, VirtualConsole;
try {
  ({ JSDOM, VirtualConsole } = require('jsdom'));
} catch (err) {
  process.stderr.write('ws-dom-driver: jsdom is not available: ' + err.message + '\n');
  process.exit(2);
}

let html = fs.readFileSync(process.argv[2], 'utf8');
const library = fs.readFileSync(process.argv[3], 'utf8');
// The page names the bridge by its served road; the driver
// stands the same file in that place, since jsdom here
// loads no network resources.
const tag = /<script src="\/js\/websocket\.js"><\/script>/;
const tagStanding = tag.test(html);
html = html.replace(tag,
  () => '<script>\n' + library.replace(/<\/script>/g, '<\\/script>') + '\n</script>');

const sockets = [];
const timers = new Map();
let nextTimer = 1;

const virtualConsole = new VirtualConsole();
const dom = new JSDOM(html, {
  runScripts: 'dangerously',
  virtualConsole,
  url: 'https://127.0.0.1:7890/',
  beforeParse(window) {
    class ScriptedWS {
      constructor(url) {
        this.url = url;
        this.readyState = 0;
        this.sent = [];
        sockets.push(this);
      }
      send(data) { this.sent.push(String(data)); }
      close() { this.readyState = 3; }
    }
    window.WebSocket = ScriptedWS;
    window.setTimeout = function (fn, ms) {
      const id = nextTimer++;
      timers.set(id, { fn, ms });
      return id;
    };
    window.clearTimeout = function (id) { timers.delete(id); };
    window.setInterval = function () { return nextTimer++; };
    window.clearInterval = function () {};
    if (!window.fetch) {
      window.fetch = function () {
        return Promise.resolve({
          ok: true, status: 200,
          json: () => Promise.resolve({}),
          text: () => Promise.resolve(''),
        });
      };
    }
  },
});

const { window } = dom;
const { document } = window;

function surface() {
  const el = document.getElementById('bridge-disconnected');
  if (!el) return { exists: false };
  const style = window.getComputedStyle(el);
  return {
    exists: true,
    hidden: !!el.hidden,
    display: style.display,
    visibility: style.visibility,
    text: (el.textContent || '').trim(),
  };
}
function visible(s) {
  return !!(s.exists && !s.hidden && s.display !== 'none'
    && s.visibility !== 'hidden' && s.text);
}

// Page scripts run at parse; give load handlers their turn,
// then drive the socket the page itself constructed.
setTimeout(() => {
  const obs = {
    tagStanding,
    socketsAtLoad: sockets.length,
    endpoint: sockets.length ? sockets[0].url : null,
    atLoad: surface(),
  };
  const first = sockets[sockets.length - 1];
  if (first) {
    first.readyState = 3;
    if (first.onerror) first.onerror(new Error('scripted failure'));
    if (first.onclose) first.onclose();
  }
  obs.afterFailure = surface();
  obs.visibleAfterFailure = visible(obs.afterFailure);

  // Fire every armed timer once, in order: the reconnect
  // among them constructs the next socket.
  const armed = Array.from(timers.entries());
  timers.clear();
  for (const [, timer] of armed) {
    try { timer.fn(); } catch (e) { /* page timer noise */ }
  }
  obs.socketsAfterTimers = sockets.length;
  const next = sockets[sockets.length - 1];
  if (next && next !== first) {
    next.readyState = 1;
    if (next.onopen) next.onopen();
  }
  obs.afterOpen = surface();
  obs.visibleAfterOpen = visible(obs.afterOpen);
  const closing = sockets[sockets.length - 1];
  if (closing) {
    closing.readyState = 3;
    if (closing.onerror) closing.onerror(new Error('scripted second failure'));
    if (closing.onclose) closing.onclose();
  }
  window.D2WS.close();
  obs.afterClosed = surface();
  obs.visibleAfterClosed = visible(obs.afterClosed);
  process.stdout.write('OBS ' + JSON.stringify(obs) + '\n');
  window.close();
}, 300);
