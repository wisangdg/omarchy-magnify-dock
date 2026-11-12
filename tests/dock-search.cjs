const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const search = {};
vm.createContext(search);
vm.runInContext(fs.readFileSync(path.join(__dirname, "..", "DockSearch.js"), "utf8"), search);

// Matching
assert.equal(search.textScore("fire", "Firefox"), 80);
assert.equal(search.textScore("code", "Visual Studio Code"), 60);
assert.equal(search.textScore("vsc", "Visual Studio Code"), 30);
assert.equal(search.textScore("lw", "LibreOffice Writer"), 30);
assert.equal(search.textScore("fire", "LibreOffice Impress"), 0, "no loose subsequence matches");
assert.equal(search.textScore("", "anything"), 1);

const term = { title: "~/Work", activated: false };
const term2 = { title: "server logs", activated: false };
const browser = { title: "YouTube - Vivaldi", activated: true };
const items = [
  { key: "pin_vivaldi", id: "vivaldi", name: "Vivaldi", isPinned: true, windows: [browser] },
  { key: "pin_zed", id: "dev.zed.Zed", name: "Zed", isPinned: true, windows: [] },
  { key: "run_foot", id: "foot", name: "Foot", isPinned: false, windows: [term, term2] },
];
const entries = [
  { id: "foot", name: "Foot" },
  { id: "firefox", name: "Firefox", genericName: "Web Browser" },
  { id: "hidden", name: "Fire Hidden", noDisplay: true },
];

// Empty query behaves like Alt-Tab: most recent first, focused window last,
// then pinned apps that are not running, and no unrelated installed apps.
let results = search.buildResults({ query: "", items, mru: [browser, term2, term], entries });
// (vm results come from another realm, so compare by identity, not structure)
const order = results.map((r) => r.window || r.key);
assert.equal(order.length, 4);
[term2, term, browser, "pin_zed"].forEach((want, i) => assert.equal(order[i], want));
assert.equal(results[2].active, true);

// A window title match finds that window of the app.
results = search.buildResults({ query: "logs", items, mru: [], entries });
assert.equal(results.length, 1);
assert.equal(results[0].window, term2);

// Running windows outrank installed apps; apps already in the dock are not
// repeated; NoDisplay entries never show.
results = search.buildResults({ query: "f", items, mru: [], entries });
assert.equal(results.map((r) => r.kind).join(","), "window,window,entry");
assert.equal(results[2].entry.id, "firefox");

results = search.buildResults({ query: "zed", items, mru: [], entries });
assert.equal(results[0].kind, "app");

assert.equal(Object.keys(search.matchedKeys(
  search.buildResults({ query: "foot", items, mru: [], entries }))).join(","), "run_foot");

console.log("PASS: dock search matching, Alt-Tab ordering, title search, app fallback.");
