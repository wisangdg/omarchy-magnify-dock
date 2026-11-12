// DockSearch.js - ranking for the dock's keyboard search (tap Super).
//
// Order: running windows first (most recently focused first, the window that
// already has focus last, so an empty query behaves like Alt-Tab), then pinned
// apps that are not running, then any other installed app matching the query.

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
  var knownIds = {};

  for (var i = 0; i < items.length; i++) {
    var item = items[i];
    if (!item) continue;
    var entry = item.desktopEntry || null;
    if (entry && entry.id) knownIds[lower(entry.id).replace(/\.desktop$/, "")] = true;
    if (item.id) knownIds[lower(item.id).replace(/\.desktop$/, "")] = true;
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
    if (a.active !== b.active) return a.active ? 1 : -1;
    if (query && a.score !== b.score) return b.score - a.score;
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
      var id = lower(de.id).replace(/\.desktop$/, "");
      if (!id || knownIds[id]) continue;
      var s = bestScore(query, entryFields(de, de.name, de.id));
      if (s === 0) continue;
      knownIds[id] = true;
      others.push({ kind: "entry", key: "", item: null, entry: de, window: null,
        name: String(de.name || de.id), subtitle: String(de.genericName || "Application"),
        icon: de.icon || "", score: s });
    }
    others.sort(function(a, b) {
      return b.score !== a.score ? b.score - a.score : lower(a.name) < lower(b.name) ? -1 : 1;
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
