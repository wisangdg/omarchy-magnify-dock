// DockSearch.js - ranking for the dock's keyboard search (tap Super).
//
// Running windows first, ranked by query match or by recent focus for an
// empty query. Then show pinned apps and other matching installed apps.

var maxOtherApps = 6;
var maxResults = 9;

function lower(value) {
  return String(value || "").toLowerCase();
}

// 0 = no match. Higher is better.
function textScore(query, text) {
  var q = lower(query).trim();
  var t = lower(text);
  if (!q) return 1;
  if (!t) return 0;
  if (t === q) return 100;
  if (t.indexOf(q) === 0) return 80;
  var at = t.indexOf(q);
  if (at > 0) return /[\s\-_.\/:·|]/.test(t.charAt(at - 1)) ? 60 : 40;
  // Word initials ("vsc" -> "Visual Studio Code", "lw" -> "LibreOffice Writer").
  // A loose letter-by-letter subsequence matched nearly everything.
  if (q.length >= 2 && q.indexOf(" ") === -1) {
    var initials = String(text || "")
      .replace(/([a-z])([A-Z])/g, "$1 $2")
      .split(/[\s\-_.\/:·|]+/)
      .map(function(word) { return word.charAt(0).toLowerCase(); })
      .join("");
    // Starts on the first word; later words may be skipped ("lw" -> l(o)w).
    var n = 0;
    for (var k = 0; k < initials.length && n < q.length; k++) {
      if (initials.charAt(k) === q.charAt(n)) n++;
      else if (k === 0) break;
    }
    if (n === q.length) return 30;
  }
  return 0;
}

function bestScore(query, fields) {
  var best = 0;
  for (var i = 0; i < fields.length; i++) {
    var f = fields[i];
    if (!f || !f.text) continue;
    var s = textScore(query, f.text) * f.weight;
    if (s > best) best = s;
  }
  return best;
}

function entryFields(entry, name, id) {
  var fields = [
    { text: name, weight: 1 },
    { text: id ? String(id).replace(/\.desktop$/i, "") : "", weight: 0.9 }
  ];
  if (entry) {
    fields.push({ text: entry.genericName, weight: 0.6 });
    var keywords = entry.keywords;
    if (keywords && typeof keywords.length === "number") {
      for (var i = 0; i < keywords.length; i++) fields.push({ text: keywords[i], weight: 0.5 });
    }
  }
  return fields;
}

function mruRank(mru, win) {
  var idx = mru ? mru.indexOf(win) : -1;
  return idx === -1 ? 100000 : idx;
}

// opts: {
//   query, items: [dock items built over every window], mru: [toplevels],
//   entries: [desktop entries], locationFor(win) -> string
// }
function buildResults(opts) {
  var query = String(opts.query || "").trim();
  var items = opts.items || [];
  var mru = opts.mru || [];
  var windows = [];
  var apps = [];
  var knownIds = Object.create(null);

  for (var i = 0; i < items.length; i++) {
    var item = items[i];
    if (!item) continue;
    var entry = item.desktopEntry || null;
    if (entry && entry.id) knownIds[lower(entry.id)] = true;
    else if (item.id) knownIds[lower(item.id).replace(/\.desktop$/, "")] = true;
    var appScore = bestScore(query, entryFields(entry, item.name, item.id));
    var wins = item.windows || [];

    if (wins.length === 0) {
      if (!item.isPinned || (query && appScore === 0)) continue;
      apps.push({ kind: "app", key: item.key, item: item, window: null,
        name: item.name, subtitle: "Pinned", icon: item.icon,
        score: appScore, order: i });
      continue;
    }

    for (var w = 0; w < wins.length; w++) {
      var win = wins[w];
      if (!win) continue;
      var title = String(win.title || "");
      var score = Math.max(appScore, textScore(query, title) * 0.8);
      if (query && score === 0) continue;
      var location = opts.locationFor ? opts.locationFor(win) : "";
      windows.push({ kind: "window", key: item.key, item: item, window: win,
        name: item.name, subtitle: title + (location ? "  ·  " + location : ""),
        icon: item.icon, score: score, active: !!win.activated,
        rank: mruRank(mru, win) });
    }
  }

  windows.sort(function(a, b) {
    if (query && a.score !== b.score) return b.score - a.score;
    if (a.active !== b.active) return a.active ? 1 : -1;
    return a.rank - b.rank;
  });
  apps.sort(function(a, b) {
    if (query && a.score !== b.score) return b.score - a.score;
    return a.order - b.order;
  });

  var others = [];
  if (query) {
    var entries = opts.entries || [];
    for (var e = 0; e < entries.length; e++) {
      var de = entries[e];
      if (!de || de.noDisplay) continue;
      var id = lower(de.id);
      if (!id || knownIds[id]) continue;
      var s = bestScore(query, entryFields(de, de.name, de.id));
      if (s === 0) continue;
      knownIds[id] = true;
      others.push({ kind: "entry", key: "", item: null, entry: de, window: null,
        name: String(de.name || de.id), subtitle: String(de.genericName || "Application"),
        icon: de.icon || "", score: s });
    }
    others.sort(function(a, b) {
      if (a.score !== b.score) return b.score - a.score;
      var left = lower(a.name);
      var right = lower(b.name);
      return left < right ? -1 : left > right ? 1 : 0;
    });
    others = others.slice(0, maxOtherApps);
  }

  return windows.concat(apps).concat(others).slice(0, maxResults);
}

// Dock item keys that have at least one result, for dimming the rest.
function matchedKeys(results) {
  var keys = {};
  for (var i = 0; i < results.length; i++) {
    if (results[i] && results[i].key) keys[results[i].key] = true;
  }
  return keys;
}

function mode(query) {
  return query[0] === "/" ? "files" : query[0] === "=" ? "calc" : "apps";
}

function fileCommand(term, home) {
  var args = ["timeout", "5", "fd", "-0", "-i", "-F", "-t", "f", "-t", "d",
              "-j", "3", "--max-results", "300", "--color", "never"];
  if (term.includes("/")) args.push("--full-path");
  return args.concat(["--", term, home]);
}

function fileResults(output, term, home) {
  var matches = [];
  for (var raw of output.split("\0")) {
    if (!raw.startsWith(home + "/")) continue;
    var folder = raw.endsWith("/");
    var path = folder ? raw.slice(0, -1) : raw;
    var slash = path.lastIndexOf("/");
    var name = path.slice(slash + 1);
    matches.push({ kind: "file", name: name, path: path,
      subtitle: "~" + path.slice(home.length, slash),
      icon: folder ? "folder" : "text-x-generic",
      score: textScore(term, name) });
  }
  matches.sort(function(a, b) {
    return b.score - a.score || a.path.length - b.path.length || a.path.localeCompare(b.path);
  });
  return matches.slice(0, maxResults);
}

// Adapted from Xpond/wheely 0.8.0, plugins/xpo.wheel/Calc.js (MIT, see LICENSE.wheely).

// PEMDAS over + - * / ^ and parentheses. A stray, missing or foreign token means no
// answer yet, so a half-typed sum shows nothing rather than a wrong number.
function evaluate(text) {
  var tokens = String(text).match(/\d+\.?\d*|\.\d+|\S/g) || []
  var i = 0, ok = true
  function sum() {
    var v = product()
    while (tokens[i] === "+" || tokens[i] === "-")
      v = tokens[i++] === "+" ? v + product() : v - product()
    return v
  }
  function product() {
    var v = power()
    while (tokens[i] === "*" || tokens[i] === "/")
      v = tokens[i++] === "*" ? v * power() : v / power()
    return v
  }
  // As on paper: -2^2 is -4, and 2^3^2 is 2^9.
  function power() {
    if (tokens[i] === "-" || tokens[i] === "+") return tokens[i++] === "-" ? -power() : power()
    var v = atom()
    if (tokens[i] !== "^") return v
    i++
    return Math.pow(v, power())
  }
  // A flag rather than NaN: Math.pow(NaN, 0) is 1.
  function atom() {
    var t = tokens[i++]
    if (t !== "(") {
      ok = ok && /\d/.test(t)
      return parseFloat(t)
    }
    var v = sum()
    ok = ok && tokens[i++] === ")"
    return v
  }
  var v = sum()
  return ok && i === tokens.length ? v : NaN
}

// Fifteen significant digits also drop float noise: 0.1+0.2 is 0.3.
function calculatorResults(text) {
  // Keep pasted expressions within a safe recursion depth for the shell.
  if (text.length > 256) return []
  text = text.replace(/,/g, ".").replace(/×/g, "*").replace(/÷/g, "/").replace(/−/g, "-")
  var v = evaluate(text)
  if (!isFinite(v)) return []
  var answer = String(Number(v.toPrecision(15)))
  return [{ kind: "calc", name: answer, icon: "accessories-calculator" }]
}
