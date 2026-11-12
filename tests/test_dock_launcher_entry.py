"""State merging for dock-launcher-entry.py. Run by dock-regressions.cjs."""
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "dock-launcher-entry.py")

spec = importlib.util.spec_from_file_location("dock_launcher_entry", SCRIPT)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

assert m.desktop_id("application://org.telegram.desktop.desktop") == "org.telegram.desktop"
assert m.desktop_id("firefox.desktop") == "firefox"

state = {}
assert m.apply_update(state, ":1.5", "application://telegram.desktop", {"count": 4, "count-visible": True})
assert m.apply_update(state, ":1.5", "application://telegram.desktop", {"progress": 1.7, "progress-visible": True})
entry = m.snapshot(state)["telegram"]
assert entry["count"] == 4 and entry["countVisible"] and entry["hasCount"], "partial updates merge"
assert entry["progress"] == 1.0 and entry["progressVisible"], "progress is clamped to 0..1"
assert not m.apply_update(state, ":1.5", "application://telegram.desktop", {"count": 4}), "no-op update is not re-emitted"

assert m.apply_update(state, ":1.9", "application://firefox.desktop", {"progress": 0.3, "progress-visible": True})
assert not m.snapshot(state)["firefox"]["hasCount"], "a progress-only reporter keeps notification badges"
assert not m.apply_update(state, ":1.9", "", {"count": 1}), "an update without an app id is ignored"
assert "sender" not in m.snapshot(state)["firefox"]

assert m.drop_sender(state, ":1.5")
assert "telegram" not in state and "firefox" in state, "an app leaving the bus drops only its own entry"
assert not m.drop_sender(state, ":1.5")

print("PASS: dock-launcher-entry.py merges partial updates, clamps progress, drops departed apps.")
sys.exit(0)
