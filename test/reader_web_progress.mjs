import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {runInNewContext} from "node:vm";

const dart = readFileSync(new URL("../lib/core/reader_web_progress.dart", import.meta.url), "utf8");
const script = dart.split("'''")[1].replace("$ratio", "0.6").replace("$generation", "3");
const frames = [], reports = [], listeners = new Map();
const images = [];
let trailing;
const mock = {
  location: {origin: "https://example.test", pathname: "/chapter"},
  requestAnimationFrame: (callback) => frames.push(callback),
  setTimeout: (callback) => { trailing = callback; return 1; },
  clearTimeout: () => { trailing = undefined; },
  window: {
    scrollY: 0,
    innerHeight: 600,
    scrollTo(x, y) { this.scrollY = y; },
    addEventListener: (name, callback) => listeners.set(name, callback),
    MangaBridge: {postMessage: message => reports.push(JSON.parse(message))},
  },
  document: {
    addEventListener: (name, callback) => listeners.set(name, callback),
    documentElement: {scrollHeight: 600},
    body: {scrollHeight: 600},
    querySelectorAll: () => images,
  },
};
function update() { while (frames.length) frames.shift()(); }
function inject() {
  runInNewContext("(function() {" + script + "})();", mock);
  update();
}
function addImage() {
  const image = {naturalWidth: 720, naturalHeight: 1000, offsetHeight: 1000, matches: () => true};
  mock.document.body.scrollHeight += image.offsetHeight;
  images.push(image);
  listeners.get("load")({target: image});
  update();
}

// Empty documents and placeholders must never replace a saved position.
inject();
assert.equal(reports.length, 0);
addImage();
assert.equal(mock.window.scrollY, 600);
addImage();
assert.equal(mock.window.scrollY, 1200);
assert.equal(reports.at(-1).generation, 3);
assert.equal(reports.at(-1).chapter, "https://example.test/chapter");

// A short gesture inside the throttle interval still produces a trailing report.
listeners.get("touchmove")();
mock.window.scrollY = 1500;
listeners.get("scroll")();
trailing();
assert.equal(reports.at(-1).ratio, .75);

// Subsequent image loads and delayed injections cannot jump back to the saved ratio.
addImage();
inject();
assert.equal(mock.window.scrollY, 1500);
assert.equal(reports.at(-1).ratio, .5);
mock.window.scrollY = 2999;
listeners.get("scroll")();
trailing();
assert.equal(reports.at(-1).bottom, true);
// Manual seeking stays on this document and invalidates any delayed restore.
mock.window.__readerSeek("https://example.test/chapter", 2, .2);
mock.window.__readerSeek("https://example.test/previous", 3, .2);
update();
assert.equal(mock.window.scrollY, 2999);
mock.window.__readerSeek("https://example.test/chapter", 3, .2);
update();
assert.equal(mock.window.scrollY, 600);
assert.equal(reports.at(-1).ratio, .2);
assert.equal(reports.at(-1).bottom, false);
mock.window.__readerSeek("https://example.test/chapter", 3, 3);
update();
assert.equal(mock.window.scrollY, 3000);
console.log("Web reader position checks passed");
