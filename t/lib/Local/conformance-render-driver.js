'use strict';
/*
 * conformance-render-driver.js - the script-executing read for the
 * issue 349 conformance harness (t/1124).
 *
 * Usage: node conformance-render-driver.js <page.html>
 *
 * Reads the served page from the file named on the command line, runs
 * its scripts in jsdom (the page's own inline script builds the
 * present-block cards in the centre column), waits until the blocks
 * container holds a built block card and is stable, and writes the
 * rendered document (documentElement.outerHTML) to stdout.
 *
 * jsdom is resolved through node's ordinary module lookup: stage it
 * in a node_modules directory on NODE_PATH (the harness passes
 * DD_JSDOM_NODE_MODULES through as NODE_PATH) or beside the repo.
 * Exit codes: 0 rendered page on stdout; 2 jsdom unavailable;
 * 3 the blocks never built within the wait; 4 usage or read error.
 * Diagnostics go to stderr; stdout carries the page and nothing else.
 */

// The driver's clock starts here, before any load: its
// deadline below is reckoned from the process start, so a
// slowed jsdom load spends from the same budget the caller
// bounds, and the driver's own timeout - not a caller kill -
// ends a page that never builds (issue 431, review
// 6347178488).
const startedAt = Date.now();

const fs = require('fs');

let JSDOM;
try {
  ({ JSDOM } = require('jsdom'));
} catch (err) {
  process.stderr.write('conformance-render-driver: jsdom is not available: ' + err.message + '\n');
  process.exit(2);
}

const file = process.argv[2];
if (!file) {
  process.stderr.write('usage: node conformance-render-driver.js <page.html>\n');
  process.exit(4);
}

let html;
try {
  html = fs.readFileSync(file, 'utf8');
} catch (err) {
  process.stderr.write('conformance-render-driver: cannot read ' + file + ': ' + err.message + '\n');
  process.exit(4);
}

const { VirtualConsole } = require('jsdom');
const virtualConsole = new VirtualConsole(); // swallow page console noise

const dom = new JSDOM(html, {
  runScripts: 'dangerously',
  virtualConsole,
  url: 'http://127.0.0.1/',
});
const document = dom.window.document;

// The wait is on the build itself: a built card, stable across
// three polls. The deadline is only the loud failure bound for
// a build that never comes, reckoned from the process start
// above (startedAt) and sized to sit inside the harness's
// standing 30s render deadline, so the condition, not a flat
// clock, judges slower instrumented builds (issue 431): a card
// that builds at twelve seconds is a built card.
const deadline = startedAt + 25000;
let lastCount = -1;
let stablePolls = 0;
// One branch finishes the operation: once the write starts,
// the deadline branch must not also fire, and once the
// deadline fires, no write starts.
let finished = false;

const timer = setInterval(() => {
  const container = document.getElementById('instruction-blocks');
  const blocks = container ? container.querySelectorAll('.editor-block') : [];
  // Readiness requires a built card: the served placeholders
  // carry .editor-block-missing and must not satisfy the wait on
  // their own if the page script never builds the present cards.
  const built = container
    ? container.querySelectorAll('.editor-block:not(.editor-block-missing)')
    : [];
  const count = blocks.length;
  if (built.length > 0 && count === lastCount) {
    stablePolls += 1;
  } else {
    stablePolls = 0;
  }
  lastCount = count;
  if (built.length > 0 && stablePolls >= 3) {
    if (finished) { return; }
    finished = true;
    clearInterval(timer);
    // Serialise the live field values into the document: the
    // page script sets them as properties (input.value), which
    // outerHTML does not carry, and the conformance read judges
    // the field values the reader actually has.
    document.querySelectorAll('input').forEach((el) => {
      el.setAttribute('value', el.value);
    });
    document.querySelectorAll('textarea').forEach((el) => {
      el.textContent = el.value;
    });
    const out = '<!DOCTYPE html>\n' + document.documentElement.outerHTML + '\n';
    // Flush before exiting: writes to a pipe are asynchronous
    // and process.exit can discard a pending large write. A
    // failed write is a failure, reported with its own status.
    process.stdout.write(out, (err) => {
      if (err) {
        process.stderr.write(
          'conformance-render-driver: the rendered page could not be written: '
          + err.message + '\n');
        process.exit(5);
      }
      process.exit(0);
    });
  }
  if (Date.now() > deadline) {
    if (finished) { return; }
    finished = true;
    clearInterval(timer);
    process.stderr.write(
      'conformance-render-driver: the blocks container never built a block card within 25s\n');
    process.exit(3);
  }
}, 50);
