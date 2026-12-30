const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const pluginPath = path.join(__dirname, "..");
const search = {};
vm.createContext(search);
vm.runInContext(fs.readFileSync(path.join(pluginPath, "DockSearch.js"), "utf8"), search);
const qml = fs.readFileSync(path.join(pluginPath, "DockInstance.qml"), "utf8");
function searchHandler(name, parameters) {
  const body = qml.split(`  function ${name}(`)[1].split("\n  }")[0];
  return new Function(...parameters, body.slice(body.indexOf("{") + 1));
}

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

// While typing, an exact match outranks a weaker match in another window.
results = search.buildResults({ query: "vivaldi", items: items.concat({
  key: "run_notes", id: "notes", name: "Notes", windows: [{ title: "Vivaldi notes" }],
}), mru: [term2, browser], entries });
assert.equal(results[0].window, browser);

// DesktopEntries.id has already removed the filename suffix. A literal
// ".desktop" in the remaining ID still distinguishes two installed apps.
const unusualEntries = [
  { id: "example", name: "Example" },
  { id: "example.desktop", name: "Example" },
  { id: "constructor", name: "Example" },
];
results = search.buildResults({ query: "example", entries: unusualEntries });
assert.equal(results.map(r => r.entry.id).join(","), "example,example.desktop,constructor");
results = search.buildResults({ query: "example", entries: unusualEntries, items: [{
  id: "example.desktop", key: "pin_example", name: "Example", isPinned: true,
  desktopEntry: unusualEntries[1], windows: [],
}] });
assert.equal(results.map(r => r.entry ? r.entry.id : r.item.id).join(","),
  "example.desktop,example,constructor");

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

const root = {
  searchQuery: "",
  searchItems: items,
  launcher: { focusHistory: [term, term2], searchScreen: "DP-1" },
  searchResults: search.buildResults({ items, mru: [term, term2] }),
  searchIndex: 1,
  updateMagnification() {},
  acknowledgeNotifications() {},
  closeSearch() {
    this.launcher.searchScreen = "";
    this.searchResults = [];
    this.searchIndex = 0;
  },
};
const overlay = { backingWindowVisible: true };
const scheduled = [];
const activationCalls = [];
const topLevels = { activeToplevel: browser };
const model = {
  activateWindow(window) { activationCalls.push(window); },
  toArray(values) { return values; },
};
const retry = { restart() { activationCalls.push("arm retry"); } };
const activate = searchHandler("activateSearch", ["root", "ToplevelManager", "Qt", "index", "newInstance"]);
const finish = searchHandler("finishSearchActivation", [
  "root", "searchOverlay", "DockModel", "Hyprland", "searchFocusRetry",
]);
root.finishSearchActivation = () => finish(root, overlay, model, {}, retry);
activate(root, topLevels, { callLater(callback) { scheduled.push(callback); } }, 1, false);
scheduled.shift()();
assert.deepEqual(activationCalls, [], "focus waits until the overlay has unmapped");
overlay.backingWindowVisible = false;
root.finishSearchActivation();
root.finishSearchActivation();
assert.deepEqual(activationCalls, [term2, "arm retry"], "activation retains the selected window through close");
assert.equal(retry.previousWindow, browser);

const refresh = searchHandler("refreshSearch", ["root", "DockSearch", "DockModel", "DesktopEntries", "keepSelection"]);
root.searchResults = search.buildResults({ items, mru: [term, term2] });
root.searchIndex = 1;
root.searchItems = [items[0], items[1], { ...items[2], windows: [term] }];
refresh(root, search, model, { applications: { values: [] } }, true);
assert.equal(root.searchIndex, 1, "removing the selected window stays on the nearest row");
assert.equal(root.searchResults[root.searchIndex].window, browser);

console.log("PASS: search ranking, desktop IDs, selection after removal, and focus handoff.");

// Prefix modes share the existing activation path but never fall back to the app grid.
assert.equal(search.mode("app/name"), "apps");
assert.equal(search.mode("/"), "files");
assert.equal(search.mode("="), "calc");
for (const [input, answer] of [["(12 + 3) * 4", "60"], ["0,1+0.2", "0.3"],
    ["2^3^2", "512"], ["-2^2", "-4"], ["6×9÷2", "27"]]) {
  assert.equal(search.calculatorResults(input)[0].name, answer);
}
for (const input of ["", "2+", "1/0", "4^", "bad()", "(".repeat(1000)]) {
  assert.equal(search.calculatorResults(input).length, 0);
}
const home = "/home/test";
const files = search.fileResults([
  home + "/notes/report.txt", home + "/reports/", home + "/report",
  home + "/<b>report</b>\n$(name).txt", ""
].join("\0"), "report", home);
assert.equal(files[0].name, "report");
assert.equal(files[1].icon, "folder");
assert.equal(files[2].subtitle, "~/notes");
assert.equal(files[3].path, home + "/<b>report</b>\n$(name).txt");
assert.deepEqual(Array.from(search.fileCommand("--help", home).slice(-3)), ["--", "--help", home]);
assert(search.fileCommand("folder/file", home).includes("--full-path"));
assert.equal(search.fileResults("", "report", home).length, 0);

const commands = [];
const finishTool = searchHandler("finishSearchActivation", ["root", "searchOverlay", "Quickshell"]);
for (const [result, command] of [[files[3], ["xdg-open", files[3].path]],
    [search.calculatorResults("-3")[0], ["wl-copy", "--", "-3"]]]) {
  root.searchMode = result.kind === "calc" ? "calc" : "files";
  root.searchQuery = result.kind === "calc" ? "=-3" : "/report";
  root.launcher.searchScreen = "DP-1";
  root.pendingSearchActivation = null;
  root.searchResults = [];
  activate(root, topLevels, {}, -1, false);
  assert.equal(root.launcher.searchScreen, "DP-1");
  assert.equal(root.pendingSearchActivation, null);
  root.searchResults = [result];
  refresh(root, search, model, {}, true);
  assert.equal(root.searchResults[0], result, "window updates leave tools alone");
  root.finishSearchActivation = () => finishTool(root, overlay, { execDetached(cmd) { commands.push(cmd); } });
  activate(root, topLevels, { callLater(fn) { fn(); } }, 0, true);
  assert.deepEqual(commands.shift(), command);
}
console.log("PASS: dock prefix modes, calculator, file ranking, and tool activation.");
