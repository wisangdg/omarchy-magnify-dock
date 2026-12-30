# macOS Magnify Dock for Omarchy

<div align="center">

[![Omarchy Plugin](https://img.shields.io/badge/Omarchy-Plugin-blue.svg?style=for-the-badge&logo=archlinux)](https://omarchy.org)
[![Quickshell Native](https://img.shields.io/badge/Quickshell-QML-violet.svg?style=for-the-badge&logo=qt)](https://quickshell.outfoxxed.me/)
[![Hyprland](https://img.shields.io/badge/Hyprland-Wayland-teal.svg?style=for-the-badge)](https://hyprland.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg?style=for-the-badge)](./LICENSE)

<br/>

**The authentic, fluid, and pointer-coupled macOS floating dock for Omarchy Quattro & Hyprland.**

<br/>

![macOS Magnify Dock Preview](./preview.png)

</div>

---

## 🍎 The Authentic macOS Experience on Linux

While most Wayland docks use static, fixed-size icon slots, **macOS Magnify Dock** is built from the ground up to recreate the signature feel, physics, and fluid aesthetics of the genuine Apple macOS Dock.

Every animation runs at your monitor's native refresh rate (144Hz, 180Hz, 200Hz+) with GPU-accelerated Wayland layer-shell rendering, zero cursor stutter, and seamless Omarchy theme sync.

---

## ✨ Key Features

* 🌊 **Pointer-Coupled Magnification Wave** — Experience the iconic macOS parabolic zoom wave. As your cursor glides across the dock, icons smoothly magnify up to 1.6× using a raised-cosine curve while neighboring icons seamlessly slide aside with fluid physical momentum.
* 🏀 **Launch Bounce Physics** — Just like on macOS, clicking to open an application sets the icon playfully bouncing in place until its Wayland window appears and settles smoothly into focus.
* 🪟 **Frosted Glass Floating Capsule** — Beautiful translucent glassmorphism with 3D top specular highlights, subtle borders, and smooth rounded corners ($18\text{px}$) that adapt to your Omarchy theme palette.
* 🔀 **Fluid Drag-and-Drop Reordering** — Long-click and drag pinned apps along the rail to reorder your favorites. Neighboring icons smoothly part ways in real time, settling with cubic easing upon release.
* 💡 **Live Running Indicators** — Unobtrusive running dots beneath open applications with real-time active window focus synchronization via Hyprland & Wayland `ToplevelManager`.
* 🖼️ **Window Preview Thumbnails** — Hover a running app to see each window's title, workspace label, and a static thumbnail captured from the compositor via `hyprland-toplevel-export-v1` (falls back to a glyph where unsupported).
* 🔔 **Unread Badges & Progress Bars** — Apps that publish their state over the Unity `LauncherEntry` D-Bus API (Telegram, Thunderbird, and others) show their own unread count and a progress bar across the icon. Other apps fall back to badges mirrored from the Omarchy notification history; opening an app from the dock clears that badge, macOS-style.
* ⏱️ **Intelligent Auto-Hide & Edge Reveal** — Keep the dock persistently visible with exclusive tiling space, or enable smooth edge-reveal auto-hide that glides into view when your pointer approaches the bottom edge.
* 🖱️ **Right-Click Context Menu** — Right-click any icon to bring windows to front, pin/unpin favorites ("Keep in Dock"), close active windows, or toggle dock preferences on the fly.
* 🗑️ **macOS Trash, Empty and Full** — The Trash holds the last slot of the dock behind its own divider, staying fixed as the app icons magnify, and swaps between the empty basket and the overflowing one as the desktop trash fills and empties. Its icon is macOS-style artwork bundled with the plugin (`assets/trash-empty.svg`, `assets/trash-full.svg`), so it matches the real Dock regardless of the active icon theme and only falls back to the themed `user-trash` names if an asset is missing. Left-click opens the trash in the default file manager; right-click offers **Empty Trash** (greyed out while empty), which asks for confirmation before erasing, exactly like macOS.
* 🖥️ **Native Multi-Monitor Support** — Automatically initializes independent, output-local dock instances across all connected displays without flickering or desync.
* ⚡ **Zero-Flicker Architecture** — Built natively on Quickshell and Wayland Layer Shell (`wlr-layer-shell`) with optimized input masks for flicker-free hover transitions.

---

## 📦 Installation

Install and enable the dock directly through the Omarchy CLI:

```bash
omarchy plugin add https://github.com/wisangdg/omarchy-magnify-dock.git --enable
```

To update to the latest version at any time:

```bash
omarchy plugin update wdg.dock --yes
```

To remove the dock and its saved state:

```bash
omarchy plugin remove wdg.dock --yes
```

### Requirements

- **Omarchy / Quickshell** — the shell host that loads the `panel` plugin.
- **Hyprland** (`hyprctl`) — window tracking, focus, close, and descendant PID lookup.
- **GLib `gio`** — reads the trash state for the empty/full icon and runs **Empty Trash**. The same backend the file manager uses, so the dock agrees with it.
- **PipeWire or PulseAudio** (`pactl`) and **Python 3** — used by `dock-audio.py` for the per-application "Mute Audio" action. Mute state is stored in `~/.config/omarchy/dock-muted-apps.json`.
- **PyGObject** (`python-gobject`, for the system `/usr/bin/python3`) — `dock-launcher-entry.py` listens for `com.canonical.Unity.LauncherEntry` signals. Without it the dock still runs and badges come from notifications only.
- **notify-send** (optional) — desktop notification when an app is muted or restored.

---

## 🎮 Controls & Interaction

| Gesture / Action | Control | Description |
| :--- | :--- | :--- |
| **Open / Focus Window** | `Left-Click` | Opens the application (with launch bounce) or brings the running window to front. |
| **Context Menu** | `Right-Click` | Displays macOS-style context menu (Keep in Dock, Bring to Front, Close, Options). |
| **Quick Close / Unpin** | `Middle-Click` | Closes the running window, or toggles the application's pinned state. |
| **Reorder Favorites** | `Click & Drag` | Drag any pinned app along the dock rail to reorder. |
| **App Drawer / Launcher** | `Click 󰀻 Icon` | Toggles the native Omarchy application launcher (leftmost button). |
| **Open Trash** | `Click 🗑️ Icon` | Opens the desktop trash in the file manager. |
| **Empty Trash** | `Right-Click 🗑️ Icon` | Trash menu with **Empty Trash** (greyed out when empty); asks for confirmation before permanently erasing. |
| **Reveal Dock** | `Cursor to Edge` | Instantly reveals the dock when in Auto-hide mode. |
| **Choose a Window** | `Hover Running App` | Shows window titles and workspace/monitor labels. Click a row to focus that window or its close button to close only that window. |
| **Dock Settings** | `Right-Click Launcher` | Opens live appearance and window-filter settings. Also available in any app's context menu. |
| **Search Apps & Windows** | `Tap Super` | Opens a search card above the dock. See below. |

### ⌨️ Keyboard Search

- Type `/report` to find files and folders by name under your home directory.
  Use `/Downloads/report` to match part of a path. Press Enter to open the
  selection with the default app. Requires `fd` (respects hidden and ignored
  files) and `xdg-open`.
- Type `=(12 + 3) * 4` to calculate. Press Enter to copy the answer with
  `wl-copy`. Supports `+ - * / ^`, parentheses and decimal points or commas.
  The calculator is adapted from [Wheely](https://github.com/Xpond/wheely)
  under the [MIT license](LICENSE.wheely). No Wheely installation is required.
- Press Esc to clear either mode and return to apps and windows.

Tap Super on its own (or press `SUPER + CTRL + /`) to open the search on the
focused monitor. Results are ordered for switching first:

1. **Running windows**, ranked by how closely they match what you type.
   With an empty query, the most recently focused windows come first and
   the current window comes last, so `Enter` works like Alt-Tab.
2. **Pinned apps** that are not running.
3. **Other installed apps** matching the query (up to six).

Matching is by name, desktop id, generic name, keywords and word initials
(`vsc` finds Visual Studio Code). The matching dock icon magnifies and the rest
dim while you type.

| Key | Action |
| :--- | :--- |
| `Enter` | Focus the window, or open the app |
| `Shift+Enter` / middle-click | Open a new window of the app |
| `↑` `↓` / `Tab` / `Ctrl+N` `Ctrl+P` | Move the selection |
| `Delete` | Close the selected running window |
| `Backspace` | Delete text, or close the selected running window when the query is empty |
| `Esc` | Clear the query, then close |
| `Tap Super` / click outside | Close |

The plugin registers the Hyprland global shortcut `wdg:dock-search` and the IPC
target `wdgdock` (`omarchy-shell wdgdock search`). Hyprland 0.56 fires binds on
`SUPER_L` even when Super is held as a modifier, so the tap is detected from raw
key events in `~/.config/hypr/bindings.lua`:

```lua
local dock_search = hl.dsp.global("wdg:dock-search")
local dock_super_down, dock_super_chord = nil, false
hl.on("input.keyboard.key", function(keycode, time, state)
  if keycode == 133 or keycode == 134 then          -- Super_L / Super_R
    if state == 1 then
      if not dock_super_down then dock_super_down, dock_super_chord = time, false end
    elseif state == 0 then
      local down = dock_super_down
      dock_super_down = nil
      if down and not dock_super_chord and time - down <= 300 then hl.dispatch(dock_search) end
    end
  elseif dock_super_down and state == 1 then
    dock_super_chord = true                         -- Super was a modifier
  end
end)
o.bind("SUPER + CTRL + SLASH", "Dock search", dock_search)
```

---

## ⚙️ Configuration

Your preferences are automatically saved to `~/.config/omarchy/dock-pinned-macos.json`:

Open **Dock Settings…** from an app's context menu, or right-click the application
launcher. Icon size, magnification, spacing, background opacity, and auto-hide
delays update immediately and save automatically. Settings are shared across
monitors; other dock instances reload saved changes. Existing configurations
without a `settings` object continue to use the original appearance.

```json
{
  "version": 1,
  "autoHide": false,
  "reserveSpace": true,
  "settings": {
    "iconSize": 34,
    "magnification": 1.6,
    "spacing": 6,
    "opacity": 0.76,
    "revealDelay": 0,
    "hideDelay": 220,
    "windowScope": "all",
    "hoverEffect": "magnify"
  },
  "pinned": [
    "vivaldi-stable",
    "elecwhat",
    "org.gnome.Nautilus",
    "org.mozilla.Thunderbird",
    "chromium",
    "antigravity-ide",
    "dev.zed.Zed",
    "io.github.troyeguo.koodo-reader"
  ]
}
```

* **`autoHide`** (`true` / `false`): Automatically slides the dock off-screen when inactive and reveals it upon touching the bottom screen edge.
* **`reserveSpace`** (`true` / `false`): Tells Hyprland to reserve exclusive screen space at the bottom so tiled windows stop cleanly above the dock capsule.
* **`pinned`** (array): The ordered list of desktop application IDs pinned to your dock favorites.

The `settings.hoverEffect` option picks how the dock responds to the pointer:

* **`magnify`** (default): The classic macOS wave — icons near the cursor rise along a raised-cosine curve, neighbours slide aside, and launching apps bounce.
* **`flat`**: Every icon keeps its resting size; only the hovered icon (and the launcher) grows to 1.15×, matching the stock Omarchy dock. The magnification slider is inert in this mode.

The `settings.windowScope` filter supports:

* **`all`**: Running windows across all monitors and workspaces (default).
* **`monitor`**: Running windows on the monitor containing this dock.
* **`workspace`**: Running windows on this monitor's active workspace. Each monitor follows its own active workspace, independently of keyboard focus.

Pinned shortcuts remain visible in every mode. Running dots, window counts,
click-to-focus targets, and the hover window picker use the selected scope.
An app with no windows in that scope behaves as a launcher. Windows whose
Hyprland metadata is not available yet appear in `all` mode; filtered modes
include them once their monitor and workspace are known.

Browser web apps opened with `--app=` run under a `<browser>-<host>__-<profile>`
window id that names the site rather than the launcher. The dock matches those
windows to their pinned entry through the site host in its `Exec` URL, so a
pinned web app keeps one icon and clicking it focuses the open window instead of
launching a duplicate.

Hovering a running app opens a scrollable window picker after 380 ms. It remains
open while the pointer moves into the picker, and suspends auto-hide until it
closes. Each row shows the window title, workspace label, and a static thumbnail
captured from the compositor (`hyprland-toplevel-export-v1`); where that protocol
is unavailable the row falls back to an icon. Thumbnails and badges can each be
turned off in **Dock Settings** (`showWindowPreviews`, `showNotificationBadges`).

When an app sends a count over `com.canonical.Unity.LauncherEntry`, its badge
shows that count, which is the application's own unread number, and hides when
the app hides it. A progress value it sends draws a bar across the icon. Its
state is dropped when the app leaves the session bus. Whether an app sends
these signals is up to the app: some Chromium and Electron builds only do so
under desktops they recognise.

For other apps, notification badges count Omarchy notifications since the app
was last opened from the dock (or otherwise acknowledged) — they are not the
application's own unread count. Marked-as-seen state is stored in
`~/.config/omarchy/dock-notifications-seen.json`.

---

## 🛠️ Verification & Testing

This plugin includes an automated regression test suite ensuring zero regressions across window matching, pinned app persistence, and baseline geometry:

```bash
node tests/dock-regressions.cjs
node tests/dock-search.cjs
node tests/picker-dismissal.cjs
omarchy plugin validate .
```

UI interaction tests require **Qt 6** (the unqualified `qmltestrunner` binary may
belong to Qt 5). They use a small test theme instead of loading the live shell:

```bash
QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORMTHEME=generic QT_QUICK_CONTROLS_STYLE=Basic \
  /usr/lib/qt6/bin/qmltestrunner -input tests/qml -import tests/imports -o -,txt
```

---

## 📄 License

Distributed under the [MIT License](./LICENSE).  
Copyright © 2026 Wisang Drillian Geni ([@wisangdg](https://github.com/wisangdg)).
