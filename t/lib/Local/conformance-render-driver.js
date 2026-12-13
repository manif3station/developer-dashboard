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

const deadline = Date.now() + 8000;
let lastCount = -1;
let stablePolls = 0;

const timer = setInterval(() => {
  const container = document.getElementById('instruction-blocks');
  const blocks = container ? container.querySelectorAll('.editor-block') : [];
  const count = blocks.length;
  if (count > 0 && count === lastCount) {
    stablePolls += 1;
  } else {
    stablePolls = 0;
  }
  lastCount = count;
  if (count > 0 && stablePolls >= 3) {
    clearInterval(timer);
    process.stdout.write('<!DOCTYPE html>\n' + document.documentElement.outerHTML + '\n');
    process.exit(0);
  }
  if (Date.now() > deadline) {
    clearInterval(timer);
    process.stderr.write(
      'conformance-render-driver: the blocks container never built a block card within 8s\n');
    process.exit(3);
  }
}, 50);
