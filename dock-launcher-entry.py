#!/usr/bin/python3
"""Unity LauncherEntry state (badge counts, progress, urgency) for the dock.

Telegram, Thunderbird, Firefox, Electron apps and others broadcast
com.canonical.Unity.LauncherEntry.Update(app_uri, properties) on the session
bus. This listens for those signals and streams the merged state per desktop
id as JSON lines. An app's entry is dropped when it leaves the bus, so a badge
never outlives its app.

Runs under the system Python because it needs PyGObject (python-gobject).

Usage:
  dock-launcher-entry.py watch
"""

import json
import sys

try:
    import gi
    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib
except (ImportError, ValueError) as error:
    print(json.dumps({"error": "PyGObject unavailable: %s" % error}), flush=True)
    sys.exit(3)

INTERFACE = "com.canonical.Unity.LauncherEntry"
FIELDS = {
    "count": ("count", int),
    "count-visible": ("countVisible", bool),
    "progress": ("progress", float),
    "progress-visible": ("progressVisible", bool),
    "urgent": ("urgent", bool),
}


def desktop_id(app_uri):
    value = str(app_uri or "")
    if value.startswith("application://"):
        value = value[len("application://"):]
    if value.endswith(".desktop"):
        value = value[:-len(".desktop")]
    return value


def apply_update(state, sender, app_uri, properties):
    """Merge one Update signal into state; return True when it changed."""
    app = desktop_id(app_uri)
    if not app:
        return False
    previous = state.get(app)
    entry = dict(previous or {"count": 0, "countVisible": False,
                              "progress": 0.0, "progressVisible": False,
                              "urgent": False, "hasCount": False})
    entry["sender"] = sender
    for key, value in (properties or {}).items():
        if key not in FIELDS:
            continue
        # A progress-only reporter (a browser download) has not taken over its
        # badge; only an app that sends a count has.
        if key in ("count", "count-visible"):
            entry["hasCount"] = True
        name, kind = FIELDS[key]
        try:
            entry[name] = kind(value)
        except (TypeError, ValueError):
            continue
    entry["progress"] = min(1.0, max(0.0, entry["progress"]))
    if entry == previous:
        return False
    state[app] = entry
    return True


def drop_sender(state, sender):
    gone = [app for app, entry in state.items() if entry.get("sender") == sender]
    for app in gone:
        del state[app]
    return bool(gone)


def snapshot(state):
    return {app: {k: v for k, v in entry.items() if k != "sender"}
            for app, entry in state.items()}


def watch():
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    loop = GLib.MainLoop()
    state = {}
    pending = {"source": 0}

    def flush():
        pending["source"] = 0
        print(json.dumps({"entries": snapshot(state)}), flush=True)
        return False

    # Download progress can update many times a second; coalesce into one line
    # per 100 ms so the shell parses a bounded stream.
    def schedule():
        if not pending["source"]:
            pending["source"] = GLib.timeout_add(100, flush)

    def on_update(_conn, sender, _path, _iface, _member, params):
        app_uri, properties = params.unpack()
        if apply_update(state, sender, app_uri, properties):
            schedule()

    def on_owner_changed(_conn, _sender, _path, _iface, _member, params):
        name, _old, new = params.unpack()
        if not new and drop_sender(state, name):
            schedule()

    bus.signal_subscribe(None, INTERFACE, "Update", None, None,
                         Gio.DBusSignalFlags.NONE, on_update)
    bus.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus",
                         "NameOwnerChanged", "/org/freedesktop/DBus", None,
                         Gio.DBusSignalFlags.NONE, on_owner_changed)
    flush()
    loop.run()


def main(argv):
    if len(argv) < 2 or argv[1] != "watch":
        print(json.dumps({"error": "usage: dock-launcher-entry.py watch"}))
        return 2
    watch()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
