import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Hyprland
import QtQml.Models
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DockModel.js" as DockModel
import "DockSearch.js" as DockSearch

Item {
  id: root

  // Injected by Omarchy Shell
  property var shell: null
  property var manifest: null
  property var dockScreen: null
  property var launcher: null
  // Omarchy only hands `appLibrary` to plugins declaring kind "menu", so this
  // panel receives null. Icons would then depend solely on Qt's themed lookup,
  // whose theme listing is built once at shell start: an app installed after
  // that renders as the generic executable gear until the shell restarts.
  // Dock.qml scans the XDG icon directories once so app icons stay correct.
  property var appLibrary: shell ? shell.appLibrary : null
  property var iconIndex: root.launcher ? root.launcher.iconIndex : ({})
  onIconIndexChanged: root.rebuildDock()
  readonly property var iconLibrary: root.appLibrary ? root.appLibrary : localIconLibrary

  // Advanced when Omarchy redraws its icon set for a new theme. The revision
  // rides on the icon URLs so Qt drops its cached copy of the old drawing.
  property int iconThemeRevision: 0
  onIconThemeRevisionChanged: root.rebuildDock()
  readonly property string userIconsPath: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/icons/"

  QtObject {
    id: localIconLibrary
    property var iconIndex: root.iconIndex
  }

  // Sleek macOS Dock Dimensions & Spacing
  property var preferences: DockModel.normalizeSettings(null)
  // "flat" keeps icons at their resting size with a small per-icon hover bump
  // like the stock Omarchy dock; "magnify" runs the full macOS wave.
  readonly property bool flatDock: root.preferences.hoverEffect === "flat"
  property real baseIconSize: root.iconPixelSize + 8
  property real iconPixelSize: root.preferences.iconSize
  property real maxMagnification: root.flatDock ? 1.0 : root.preferences.magnification
  property real magnifyRadius: 140
  property real dockPadding: 8
  property real itemSpacing: root.preferences.spacing
  property real capsuleHeight: root.baseIconSize + root.dockPadding * 2
  property real layoutExpansionRatio: 0.82
  property int magnificationDuration: 55
  property int autoHideSlideDuration: 250

  readonly property bool environmentReduceMotion: {
    var value = String(Quickshell.env("OMARCHY_REDUCE_MOTION") || "").toLowerCase()
    return value === "1" || value === "true" || value === "yes"
  }
  property bool systemReduceMotion: false
  readonly property bool reduceMotion: root.environmentReduceMotion || root.systemReduceMotion

  // Always visible macOS Mode
  property bool autoHide: false
  property bool reserveSpace: true
  // Keep the panel unmapped until the saved mode is known: a panel created
  // with these defaults reserves bottom space, and when it maps before the
  // config is read its exclusive zone can stay behind after auto-hide is
  // restored from disk.
  property bool configLoaded: false
  property bool isDockHovered: false
  property bool edgeHovered: false
  property bool dockPresented: true
  property real hoverCursorX: -1
  property bool settingsOpen: false
  property bool pickerOpen: false
  property string pickerKey: ""
  property string pendingPickerKey: ""
  property string pickerTitle: ""
  property var pickerItem: null
  property var windowMetadata: []
  property var windowRows: []
  property real pickerAnchorX: 0
  property real pickerAnchorY: 0
  readonly property var hyprMonitor: root.dockScreen ? Hyprland.monitorFor(root.dockScreen) : null
  readonly property var activeWorkspace: root.hyprMonitor ? root.hyprMonitor.activeWorkspace : null
  property var forceCloseTarget: null
  property bool emptyTrashConfirmOpen: false
  readonly property bool popupOpen: root.contextMenuOpen || root.pickerOpen || root.settingsOpen || root.forceCloseTarget !== null || root.emptyTrashConfirmOpen || root.searchOpen

  // Keyboard search (tap Super). Dock.qml owns which monitor has it open.
  readonly property bool searchOpen: !!root.launcher && !!root.dockScreen
    && root.launcher.searchScreen === root.dockScreen.name
  property string searchQuery: ""
  readonly property string searchMode: DockSearch.mode(root.searchQuery)
  readonly property string fileTerm: root.searchOpen && root.searchMode === "files"
    ? root.searchQuery.slice(1) : ""
  property bool filePending: false
  property bool fileFailed: false
  property var searchItems: []
  property var searchResults: []
  property int searchIndex: 0
  property var searchMatchKeys: ({})
  property var pendingSearchActivation: null
  readonly property bool searchDimming: root.searchOpen && root.searchQuery.trim() !== ""

  onSearchOpenChanged: {
    root.searchQuery = ""
    root.searchIndex = 0
    searchInput.clear()
    if (root.searchOpen) {
      root.pendingSearchActivation = null
      searchFocusRetry.stop()
      searchFocusRetry.targetWindow = null
      searchFocusRetry.previousWindow = null
      root.closeContextMenu()
      root.closePicker()
      root.clearTooltip()
      root.settingsOpen = false
      root.buildSearchItems()
      root.refreshSearch(false)
      root.revealDock()
    } else {
      root.searchResults = []
      root.searchMatchKeys = ({})
      root.updateMagnification()
      root.scheduleDockHide()
    }
  }

  function closeSearch() {
    if (root.launcher) root.launcher.closeSearch()
  }

  // Wait for typing to pause. Never publish the previous query after an edit.
  onFileTermChanged: {
    fileDelay.stop()
    fileFailed = false
    filePending = root.fileTerm.trim() !== ""
    if (fileScan.running) fileScan.running = false
    if (filePending) fileDelay.restart()
  }

  Timer {
    id: fileDelay
    interval: 120
    onTriggered: {
      if (!root.fileTerm) return
      if (fileScan.running) { restart(); return }
      fileScan.term = root.fileTerm
      fileScan.exec(DockSearch.fileCommand(fileScan.term.trim(), fileScan.home))
    }
  }

  Process {
    id: fileScan
    readonly property string home: Quickshell.env("HOME")
    property string term: ""
    stdout: StdioCollector { id: fileOutput }
    onExited: function(exitCode, exitStatus) {
      if (fileDelay.running || !root.fileTerm || term !== root.fileTerm) return
      root.filePending = false
      root.fileFailed = exitCode !== 0
      root.searchResults = root.fileFailed ? [] : DockSearch.fileResults(fileOutput.text, term.trim(), home)
      root.searchIndex = 0
    }
  }

  // Search covers every window, whatever the dock's window scope shows.
  function buildSearchItems() {
    var all = []
    try { all = ToplevelManager.toplevels.values } catch (e) {}
    var data = DockModel.buildDockItems(all, DesktopEntries, root.iconLibrary, Quickshell,
      root.customPinnedApps, root.windowMetadata, root.iconThemeRevision, root.userIconsPath)
    root.searchItems = data.pinned.concat(data.unpinned)
  }

  function searchLocation(win) {
    var info = DockModel.windowMetadata(win, root.windowMetadata)
    return info && info.workspaceName ? "Workspace " + info.workspaceName : ""
  }

  // keepSelection: the list changed under the user (a retitle, a new window),
  // so keep the same result, or the nearest row if it disappeared.
  function refreshSearch(keepSelection) {
    var mode = DockSearch.mode(root.searchQuery)
    if (mode !== "apps") {
      if (keepSelection) return // A window changed while using another mode.
      root.searchResults = mode === "calc" ? DockSearch.calculatorResults(root.searchQuery.slice(1)) : []
      root.searchMatchKeys = ({})
      root.searchIndex = 0
      root.updateMagnification()
      return
    }
    var previous = keepSelection ? root.searchResults[root.searchIndex] : null
    var results = DockSearch.buildResults({
      query: root.searchQuery,
      items: root.searchItems,
      mru: root.launcher ? root.launcher.focusHistory : [],
      entries: DockModel.toArray(DesktopEntries.applications.values),
      locationFor: root.searchLocation
    })
    for (var i = 0; i < results.length; i++) {
      if (results[i].kind === "entry") {
        results[i].icon = DockModel.resolveIcon(results[i].icon, root.iconLibrary, Quickshell, [results[i].entry.id], root.iconThemeRevision, root.userIconsPath)
      }
    }
    var index = keepSelection ? Math.max(0, Math.min(root.searchIndex, results.length - 1)) : 0
    if (previous) {
      for (var j = 0; j < results.length; j++) {
        var r = results[j]
        if (r.kind === previous.kind && r.window === previous.window
            && r.key === previous.key && r.entry === previous.entry) { index = j; break }
      }
    }
    root.searchResults = results
    root.searchMatchKeys = DockSearch.matchedKeys(results)
    root.searchIndex = index
    root.updateMagnification()
  }

  function moveSearch(delta) {
    var count = root.searchResults.length
    if (count === 0) return
    root.searchIndex = (root.searchIndex + delta + count) % count
    root.updateMagnification()
  }

  function closeWindow(win) {
    DockModel.closeAppWindow({ windows: [win] }, Hyprland)
  }

  function activateSearch(index, newInstance) {
    if (!root.searchResults[index] && (root.searchMode === "files" || root.searchMode === "calc")) return
    root.pendingSearchActivation = {
      result: index >= 0 ? root.searchResults[index] : null,
      newInstance: newInstance,
      previousWindow: ToplevelManager.activeToplevel
    }
    root.closeSearch()
    Qt.callLater(root.finishSearchActivation)
  }

  function finishSearchActivation() {
    if (searchOverlay.backingWindowVisible || !root.pendingSearchActivation) return
    var request = root.pendingSearchActivation
    root.pendingSearchActivation = null
    if (!root.launcher || root.launcher.searchScreen !== "") return

    var result = request.result
    if (!result) {
      Util.execDetached("omarchy-menu toggle apps")
      return
    }
    if (result.kind === "file") {
      Quickshell.execDetached(["xdg-open", result.path])
      return
    }
    if (result.kind === "calc") {
      Quickshell.execDetached(["wl-copy", "--", result.name])
      return
    }
    var item = result.item || {
      id: result.entry.id, name: result.name, desktopEntry: result.entry,
      isPinned: false, isRunning: false, windows: []
    }
    if (request.newInstance) {
      var launchId = DockModel.resolveLaunchId(item, DesktopEntries)
      if (!launchId || !root.launcher) return
      var entry = item.desktopEntry || DockModel.findDesktopEntry(DesktopEntries, launchId)
      root.launcher.requestLaunch(launchId, item.name || launchId,
        DockModel.toArray(item.windows).slice(), DockModel.launchCommand(launchId, entry))
      return
    }
    if (result.kind === "window" && !result.window) return
    root.acknowledgeNotifications(item)
    if (result.window) {
      DockModel.activateWindow(result.window, Hyprland)
      searchFocusRetry.targetWindow = result.window
      searchFocusRetry.previousWindow = request.previousWindow
      searchFocusRetry.restart()
    } else {
      DockModel.handleItemClick(item, Util, root.appLibrary, DesktopEntries, root.launcher, Hyprland)
    }
  }

  Timer {
    id: searchFocusRetry
    interval: 120
    property var targetWindow: null
    property var previousWindow: null
    onTriggered: {
      var win = targetWindow
      var previous = previousWindow
      targetWindow = null
      previousWindow = null
      var active = ToplevelManager.activeToplevel
      // Retry the same live window once if closing the overlay restored the
      // previous focus. Leave a newly focused window alone.
      if (root.launcher && root.launcher.searchScreen === "" && win && win !== active
          && (!active || active === previous)
          && DockModel.toArray(ToplevelManager.toplevels.values).indexOf(win) !== -1)
        DockModel.activateWindow(win, Hyprland)
    }
  }

  // Resting X of the selected result's dock icon, or -1 when it has none here.
  function searchCursorX() {
    if (!root.searchOpen) return -1
    var result = root.searchResults[root.searchIndex]
    var geo = root.baselineGeometry
    if (!result || !result.key || !geo) return -1
    var pinned = root.dockData.pinned || []
    for (var i = 0; i < pinned.length; i++) {
      if (pinned[i].key === result.key) return i < geo.pinned.length ? geo.pinned[i] : -1
    }
    var unpinned = root.dockData.unpinned || []
    for (var j = 0; j < unpinned.length; j++) {
      if (unpinned[j].key === result.key) return j < geo.unpinned.length ? geo.unpinned[j] : -1
    }
    return -1
  }

  function requestForceClose(item) {
    root.forceCloseTarget = DockModel.forceCloseTarget(item, Hyprland)
    if (root.forceCloseTarget) root.revealDock()
  }

  // macOS asks before permanently erasing the Trash, so the dock does too.
  // Only offered while the trash holds something.
  function requestEmptyTrash() {
    if (!root.trashFull) return
    root.emptyTrashConfirmOpen = true
    root.revealDock()
  }

  function finishEmptyTrash(confirmed) {
    root.emptyTrashConfirmOpen = false
    if (confirmed) {
      // The trash watcher in Dock.qml re-probes once the files are gone.
      Quickshell.execDetached(["gio", "trash", "--empty"])
    }
    root.scheduleDockHide()
  }

  function finishForceClose(confirmed) {
    var target = root.forceCloseTarget
    root.forceCloseTarget = null
    if (confirmed && !DockModel.forceCloseWindow(target, true, Hyprland)) {
      console.warn("Dock: Force Close canceled; selected window is no longer available")
    }
    root.scheduleDockHide()
  }

  onActiveWorkspaceChanged: Qt.callLater(root.rebuildDock)
  onHyprMonitorChanged: Qt.callLater(root.rebuildDock)

  function badgeCountFor(item) {
    if (!root.preferences.showNotificationBadges) return 0
    var entries = root.launcher ? root.launcher.launcherEntries : null
    var counts = root.launcher ? root.launcher.notificationCounts : null
    return DockModel.badgeCountFor(entries, counts, item)
  }

  function progressFor(item) {
    return DockModel.progressFor(root.launcher ? root.launcher.launcherEntries : null, item)
  }

  function acknowledgeNotifications(item) {
    if (root.launcher) root.launcher.acknowledgeNotifications(item)
  }

  function changePreference(key, value) {
    var next = Object.assign({}, root.preferences)
    next[key] = value
    root.preferences = DockModel.normalizeSettings(next)
    root.rebuildDock()
    settingsSaveTimer.restart()
  }

  function openSettings() {
    root.closeContextMenu()
    root.clearTooltip()
    root.closePicker()
    root.settingsOpen = true
    root.revealDock()
  }

  function closeSettings() {
    root.settingsOpen = false
    root.scheduleDockHide()
  }

  function dismissAppPopups() {
    // Focus updates rebuild the repeaters while the compositor may warp the
    // pointer. Ignore synthetic hover enters from those replacement delegates.
    appHoverCooldown.restart()
    root.clearTooltip()
    root.closePicker()
  }

  function requestAppTooltip(item, target) {
    if (appHoverCooldown.running) return
    if (root.settingsOpen || root.contextMenuOpen || root.draggingPinnedIndex >= 0) return
    if (!item || !item.windows || item.windows.length === 0) {
      root.closePicker()
      root.requestTooltip(target, item ? item.name : "")
      return
    }
    root.clearTooltip()
    pickerHideTimer.stop()
    var targetOffset = Number(target.animatedOffsetX || 0)
    var scale = Number(target.animatedScale || 1.0)
    var iconSize = Number(target.iconSize || root.iconPixelSize)
    var bounceY = Number(target.bounceY || 0)
    var magnifyOffsetY = DockModel.popupVerticalOffset(scale, iconSize, bounceY)
    var point = dockPanel.contentItem.mapFromItem(target,
      target.width / 2 + targetOffset, -8 - magnifyOffsetY)
    root.pickerAnchorX = point.x
    root.pickerAnchorY = point.y
    root.pendingPickerKey = item.key
    if (root.pickerOpen) root.showPicker()
    else pickerShowTimer.restart()
  }

  function releaseAppTooltip(target) {
    root.releaseTooltip(target)
    pickerShowTimer.stop()
    root.pendingPickerKey = ""
    if (root.pickerOpen) pickerHideTimer.restart()
  }

  function showPicker() {
    root.pickerKey = root.pendingPickerKey
    root.pendingPickerKey = ""
    root.refreshPicker()
    root.pickerOpen = root.windowRows.length > 0
    if (root.pickerOpen) root.revealDock()
  }

  function refreshPicker() {
    var items = root.dockData.pinned.concat(root.dockData.unpinned)
    var item = items.find(function(value) { return value.key === root.pickerKey })
    root.pickerItem = item || null
    root.pickerTitle = item ? item.name : ""
    root.windowRows = DockModel.pickerRows(item, root.windowMetadata)
    if (root.windowRows.length === 0) root.closePicker()
  }

  function closePicker() {
    pickerShowTimer.stop()
    pickerHideTimer.stop()
    root.pendingPickerKey = ""
    root.pickerKey = ""
    root.pickerOpen = false
    root.scheduleDockHide()
  }

  Timer { id: appHoverCooldown; interval: 700 }
  Timer { id: pickerShowTimer; interval: 380; onTriggered: root.showPicker() }
  Timer {
    id: pickerHideTimer
    interval: 320
    onTriggered: if (!windowPicker.containsPointer) root.closePicker()
  }
  Timer { id: settingsSaveTimer; interval: 300; onTriggered: root.saveConfig() }


  // Fixed invariant baseline geometry to eliminate jitter/shaking
  property var baselineGeometry: null

  // Magnification scales state
  property real launcherScale: 1.0
  property real animatedLauncherScale: root.launcherScale
  property real launcherOffsetX: 0
  property real animatedLauncherOffsetX: root.launcherOffsetX
  property var pinnedScales: []
  property var unpinnedScales: []
  property var pinnedOffsets: []
  property var unpinnedOffsets: []
  // macOS never magnifies the Trash: it holds its size while the app icons
  // around it surge, so trashScale stays pinned at 1.0. Its slot still rides
  // the layout through trashOffsetX.
  property real trashScale: 1.0
  property real trashOffsetX: 0
  property real extraCapsuleWidth: 0
  property real animatedExtraCapsuleWidth: root.extraCapsuleWidth

  // Track fast pointer updates without restarting a discrete animation for
  // every event. This keeps the velocity continuous while entering, moving
  // across, and leaving the dock.
  Behavior on animatedLauncherScale {
    SmoothedAnimation {
      velocity: -1
      duration: root.reduceMotion ? 0 : root.magnificationDuration
      maximumEasingTime: root.reduceMotion ? 0 : 28
    }
  }

  Behavior on animatedLauncherOffsetX {
    SmoothedAnimation {
      velocity: -1
      duration: root.reduceMotion ? 0 : root.magnificationDuration
      maximumEasingTime: root.reduceMotion ? 0 : 28
    }
  }

  Behavior on animatedExtraCapsuleWidth {
    SmoothedAnimation {
      velocity: -1
      duration: root.reduceMotion ? 0 : root.magnificationDuration
      maximumEasingTime: root.reduceMotion ? 0 : 28
    }
  }

  // Dock items and pinned apps state
  // null means no saved preference; [] means explicitly no pinned apps.
  property var customPinnedApps: null
  property var dockData: ({ pinned: [], unpinned: [], totalItems: 0 })

  // macOS Trash: always the rightmost item, in the running-app group, with no
  // running dot, no badge and no drag handle. `isPinned: false` keeps it out of
  // the reorder logic, and the icon pair switches on the trash's real state.
  property bool trashFull: root.launcher ? root.launcher.trashFull : false
  property real trashBytes: root.launcher ? root.launcher.trashBytes : -1
  // macOS-style Trash artwork bundled with the plugin (authored, not Apple art)
  // so the icon matches the real Dock regardless of the desktop icon theme. If
  // an asset is ever missing, DockItem falls back to the freedesktop theme names.
  readonly property string trashEmptyIcon: String(Qt.resolvedUrl("assets/trash-empty.svg"))
  readonly property string trashFullIcon: String(Qt.resolvedUrl("assets/trash-full.svg"))
  property var trashItem: ({
    key: "trash",
    id: "trash",
    name: DockModel.trashLabel(root.trashFull, root.trashBytes),
    icon: root.trashFull ? root.trashFullIcon : root.trashEmptyIcon,
    desktopEntry: null,
    isPinned: false,
    isRunning: false,
    isFocused: false,
    windowCount: 0,
    windows: []
  })

  // Drag & drop reorder state
  property int draggingPinnedIndex: -1
  property int dragTargetIndex: -1
  property real dragGrabOffsetX: 0
  property real dragGrabOffsetY: 0
  property real dragVisualX: 0
  property real dragVisualY: 0
  property bool isDropSettling: false
  property real dropSettleStartX: 0
  property real dropSettleStartY: 0
  property real dropSettleTargetX: 0
  property real dropSettleProgress: 0.0

  NumberAnimation {
    id: dropSettleAnimation
    target: root
    property: "dropSettleProgress"
    from: 0.0
    to: 1.0
    duration: root.reduceMotion ? 0 : 180
    easing.type: Easing.OutCubic

    onRunningChanged: {
      if (!running && root.isDropSettling) {
        root.finishDropReorder()
      }
    }
  }

  onDropSettleProgressChanged: {
    if (root.isDropSettling) {
      root.dragVisualX = root.dropSettleStartX + (root.dropSettleTargetX - root.dropSettleStartX) * root.dropSettleProgress
      root.dragVisualY = root.dropSettleStartY * (1.0 - root.dropSettleProgress)
    }
  }

  // Hover Tooltip State
  property string tooltipText: ""
  property bool tooltipVisible: false
  property var tooltipTarget: null
  property var pendingTooltipTarget: null
  property string pendingTooltipText: ""

  // Context menu state is held by the dock so auto-hide remains suspended
  // while the menu is open.
  property bool contextMenuOpen: false
  property var contextTarget: null
  property var contextAnchor: null
  property double contextMenuOpenedAt: 0

  function requestTooltip(target, text) {
    if (root.draggingPinnedIndex >= 0 || root.settingsOpen || root.contextMenuOpen) return
    root.closePicker()
    tooltipHideTimer.stop()
    root.pendingTooltipTarget = target
    root.pendingTooltipText = String(text || "")

    if (root.tooltipVisible) {
      root.tooltipTarget = target
      root.tooltipText = root.pendingTooltipText
      root.pendingTooltipTarget = null
      root.pendingTooltipText = ""
      Qt.callLater(function() { tooltipWindow.anchor.updateAnchor() })
      return
    }
    tooltipShowTimer.restart()
  }

  function releaseTooltip(target) {
    if (root.pendingTooltipTarget === target) {
      tooltipShowTimer.stop()
      root.pendingTooltipTarget = null
      root.pendingTooltipText = ""
    }
    if (root.tooltipTarget === target) tooltipHideTimer.restart()
  }

  function clearTooltip() {
    tooltipShowTimer.stop()
    tooltipHideTimer.stop()
    root.tooltipVisible = false
    root.tooltipTarget = null
    root.pendingTooltipTarget = null
    root.pendingTooltipText = ""
  }

  function revealDock() {
    edgeRevealTimer.stop()
    hideDockTimer.stop()
    root.dockPresented = true
  }

  function scheduleDockHide() {
    // The edge is only a reveal trigger. Keeping it in this condition can
    // leave the dock permanently open after the first reveal because a
    // compositor does not always emit an exit while the input mask changes.
    if (root.autoHide && !root.isDockHovered && !root.popupOpen) {
      hideDockTimer.restart()
    }
  }

  function openContextMenu(item, target) {
    root.closePicker()
    root.clearTooltip()
    // Recreate the popup lifecycle for every request. Layer-shell geometry can
    // change after toggling reserve space; reusing an already-true visible
    // state may otherwise leave the compositor with a stale input surface.
    root.contextMenuOpen = false
    root.contextTarget = item
    root.contextAnchor = target
    root.contextMenuOpenedAt = Date.now()
    root.revealDock()
    Qt.callLater(function() {
      if (root.contextAnchor !== target) return
      root.contextMenuOpen = true
      Qt.callLater(function() {
        if (contextWindow && contextWindow.anchor && typeof contextWindow.anchor.updateAnchor === "function") {
          contextWindow.anchor.updateAnchor()
        }
      })
    })
  }

  function closeContextMenu() {
    root.contextMenuOpen = false
    root.contextTarget = null
    root.contextAnchor = null
    root.scheduleDockHide()
  }

  onAutoHideChanged: {
    if (root.autoHide) root.scheduleDockHide()
    else root.revealDock()
  }

  Timer {
    id: tooltipShowTimer
    interval: 380
    onTriggered: {
      if (!root.pendingTooltipTarget || root.pendingTooltipText === "") return
      root.tooltipTarget = root.pendingTooltipTarget
      root.tooltipText = root.pendingTooltipText
      root.pendingTooltipTarget = null
      root.pendingTooltipText = ""
      root.tooltipVisible = true
    }
  }

  Timer {
    id: tooltipHideTimer
    interval: 70
    onTriggered: root.clearTooltip()
  }

  Timer {
    id: edgeRevealTimer
    interval: root.preferences.revealDelay
    onTriggered: root.revealDock()
  }

  Timer {
    id: hideDockTimer
    interval: root.preferences.hideDelay
    onTriggered: {
      if (root.autoHide && !root.isDockHovered && !root.edgeHovered && !root.popupOpen) {
        root.clearTooltip()
        root.hoverCursorX = -1
        root.updateMagnification()
        root.dockPresented = false
      }
    }
  }

  // A popup normally closes through one of its actions or when the pointer
  // leaves it. This watchdog also recovers from a lost popup/input event so a
  // stale contextMenuOpen value can never disable auto-hide indefinitely.
  Timer {
    id: contextMenuDismissTimer
    interval: 180
    repeat: true
    running: root.contextMenuOpen
    onTriggered: {
      var graceElapsed = Date.now() - root.contextMenuOpenedAt > 900
      if (graceElapsed && !root.isDockHovered && !dockContextMenu.containsPointer) {
        root.closeContextMenu()
      }
    }
  }

  Process {
    id: reducedMotionProbe
    running: true
    command: ["gsettings", "get", "org.gnome.desktop.interface", "enable-animations"]
    stdout: SplitParser {
      onRead: function(line) {
        root.systemReduceMotion = String(line || "").trim() === "false"
      }
    }
  }

  // Mute state lives in Dock.qml so one sync loop serves every monitor.
  function isAppAudioMuted(item) {
    return root.launcher ? root.launcher.isAppAudioMuted(item) : false
  }

  function toggleAppAudio(item) {
    if (root.launcher) root.launcher.toggleAppAudio(item)
  }

  // Settings File Persistence
  readonly property string configPath: Quickshell.env("HOME") + "/.config/omarchy/dock-pinned-macos.json"

  FileView {
    id: configFileView
    path: root.configPath
    watchChanges: true
    onFileChanged: reload()
    printErrors: false
    onLoaded: root.loadConfig(text())
    onLoadFailed: root.loadConfig("")
  }

  function loadConfig(rawText) {
    try {
      if (rawText && rawText.trim().length > 0) {
        var parsed = JSON.parse(rawText)
        if (parsed.settings && !settingsSaveTimer.running) {
          root.preferences = DockModel.normalizeSettings(parsed.settings)
        }
        if (Array.isArray(parsed.pinned)) {
          root.customPinnedApps = parsed.pinned.filter(function(pin) {
            var id = typeof pin === "string" ? pin : pin && pin.id
            return typeof id === "string" && id.trim() !== ""
          })
        }
        if (typeof parsed.autoHide === "boolean") {
          root.autoHide = parsed.autoHide
        }
        if (typeof parsed.reserveSpace === "boolean") {
          root.reserveSpace = parsed.reserveSpace
        }
        if (root.autoHide && root.reserveSpace) {
          root.reserveSpace = false
        }
      }
    } catch (e) {}
    root.configLoaded = true
    root.rebuildDock()
  }

  function saveConfig() {
    var payload = {
      version: 1,
      settings: root.preferences,
      autoHide: root.autoHide,
      reserveSpace: root.reserveSpace,
      pinned: Array.isArray(root.customPinnedApps) ? root.customPinnedApps : DockModel.defaultPinnedApps
    }
    var jsonStr = JSON.stringify(payload, null, 2)
    if (Util && typeof Util.execDetached === "function") {
      var tmpPath = root.configPath + ".tmp." + Date.now()
      var cmd = "printf '%s\\n' " + Util.shellQuote(jsonStr) + " > " + Util.shellQuote(tmpPath) + " && mv " + Util.shellQuote(tmpPath) + " " + Util.shellQuote(root.configPath)
      Util.execDetached(cmd)
    }
  }

  function togglePinApp(appId) {
    if (!appId) return
    var currentList = Array.isArray(root.customPinnedApps)
      ? root.customPinnedApps
      : DockModel.defaultPinnedApps
    var list = currentList.slice()
    var idx = -1
    for (var i = 0; i < list.length; i++) {
      var p = typeof list[i] === "string" ? list[i] : (list[i].id || "")
      if (p === appId || DockModel.matchApp(p, appId)) {
        idx = i
        break
      }
    }

    if (idx >= 0) {
      list.splice(idx, 1)
    } else {
      list.push(appId)
    }
    root.customPinnedApps = list
    root.saveConfig()
    root.rebuildDock()
  }

  function rebuildDock() {
    var toplevels = []
    try {
      toplevels = ToplevelManager.toplevels.values
    } catch (e) {
      toplevels = []
    }

    root.windowMetadata = DockModel.toArray(Hyprland.toplevels.values).map(function(win) {
      var ipc = win.lastIpcObject || win;
      return {
        window: win.wayland,
        appId: (win.wayland && win.wayland.appId) ? win.wayland.appId : "",
        windowClass: ipc.class || win.class || "",
        initialClass: ipc.initialClass || win.initialClass || "",
        title: ipc.title || win.title || "",
        monitorName: win.monitor ? win.monitor.name : "",
        workspaceId: win.workspace ? win.workspace.id : null,
        workspaceName: win.workspace ? win.workspace.name : ""
      }
    })
    if (root.launcher) root.launcher.completeLaunchedWindows(toplevels, DesktopEntries, root.windowMetadata)
    var visibleWindows = DockModel.filterWindows(toplevels, root.windowMetadata,
      root.preferences.windowScope, root.dockScreen ? root.dockScreen.name : "",
      root.activeWorkspace ? root.activeWorkspace.id : null)
    var data = DockModel.buildDockItems(
      visibleWindows,
      DesktopEntries,
      root.iconLibrary,
      Quickshell,
      root.customPinnedApps,
      root.windowMetadata,
      root.iconThemeRevision,
      root.userIconsPath
    )
    root.dockData = data
    if (root.pickerOpen) root.refreshPicker()
    if (root.searchOpen) {
      root.buildSearchItems()
      root.refreshSearch(true)
    }

    var pCount = data.pinned ? data.pinned.length : 0
    var uCount = data.unpinned ? data.unpinned.length : 0
    root.baselineGeometry = DockModel.computeBaselineCenters(
      root.baseIconSize,
      root.itemSpacing,
      root.dockPadding,
      pCount,
      uCount,
      1 // the Trash always holds the last slot
    )

    updateMagnification()
  }

  function handleItemDragStarted(index, itemData, sceneX, sceneY) {
    if (dropSettleAnimation.running) {
      dropSettleAnimation.stop()
      root.finishDropReorder()
    }
    root.clearTooltip()
    root.closePicker()
    root.isDropSettling = false
    root.draggingPinnedIndex = index
    root.dragTargetIndex = index

    var geo = root.baselineGeometry
    if (!geo || !geo.pinned || index >= geo.pinned.length) return

    var pt = dockCapsule.mapFromItem(null, sceneX, sceneY)
    var slotCenterX = geo.pinned[index]
    var slotCenterY = root.capsuleHeight - 5 - (root.iconPixelSize / 2)
    root.dragGrabOffsetX = pt.x - slotCenterX
    root.dragGrabOffsetY = pt.y - slotCenterY
    root.dragVisualX = 0
    root.dragVisualY = 0

    // Magnification is suspended for the complete drag. Clearing these once
    // avoids rebuilding arrays on every high-frequency pointer event.
    root.launcherScale = 1.0
    root.launcherOffsetX = 0
    root.pinnedScales = []
    root.unpinnedScales = []
    root.pinnedOffsets = []
    root.unpinnedOffsets = []
    root.trashScale = 1.0
    root.trashOffsetX = 0
    root.extraCapsuleWidth = 0

    root.updateDragState(pt.x - root.dragGrabOffsetX)
  }

  function handleItemDragMoved(index, itemData, sceneX, sceneY) {
    if (root.isDropSettling) return
    var geo = root.baselineGeometry
    if (!geo || !geo.pinned || index >= geo.pinned.length) return

    var pt = dockCapsule.mapFromItem(null, sceneX, sceneY)
    var slotCenterX = geo.pinned[index]
    var slotCenterY = root.capsuleHeight - 5 - (root.iconPixelSize / 2)
    root.dragVisualX = pt.x - slotCenterX - root.dragGrabOffsetX
    root.dragVisualY = Math.max(-20, Math.min(8, pt.y - slotCenterY - root.dragGrabOffsetY))

    root.updateDragState(pt.x - root.dragGrabOffsetX)
  }

  function updateDragState(currentCenterX) {
    var geo = root.baselineGeometry
    if (!geo || !geo.pinned || geo.pinned.length === 0) return

    var fromIdx = root.draggingPinnedIndex
    var pCenters = geo.pinned
    var pCount = pCenters.length

    var currentTarget = root.dragTargetIndex >= 0 ? root.dragTargetIndex : fromIdx
    var slotWidth = root.baseIconSize + root.itemSpacing
    var hysteresisMargin = slotWidth * 0.22 // ~10.5px directional deadzone to eliminate boundary jitter

    var bestIdx = currentTarget
    var bestDist = Math.abs(currentCenterX - pCenters[currentTarget]) - hysteresisMargin

    for (var i = 0; i < pCount; i++) {
      if (i === currentTarget) continue
      var dist = Math.abs(currentCenterX - pCenters[i])
      if (dist < bestDist) {
        bestDist = dist
        bestIdx = i
      }
    }
    // The dragged icon follows the pointer every frame, but neighbor layout
    // only changes when a slot boundary is crossed. Avoiding identical array
    // assignments keeps the QML animation scheduler off the pointer hot path.
    if (bestIdx === currentTarget && root.pinnedOffsets.length === pCount) return
    root.dragTargetIndex = bestIdx

    // Shift neighbor slots to preview the new layout
    var pOffsets = []
    var toIdx = root.dragTargetIndex

    for (var j = 0; j < pCount; j++) {
      if (j === fromIdx) {
        pOffsets.push(0)
      } else if (toIdx > fromIdx && j > fromIdx && j <= toIdx) {
        pOffsets.push(-slotWidth)
      } else if (toIdx < fromIdx && j >= toIdx && j < fromIdx) {
        pOffsets.push(slotWidth)
      } else {
        pOffsets.push(0)
      }
    }
    root.pinnedOffsets = pOffsets
  }

  function handleItemDragEnded(index, itemData, sourceItem) {
    var fromIdx = root.draggingPinnedIndex
    var toIdx = root.dragTargetIndex
    var geo = root.baselineGeometry

    if (fromIdx < 0 || !geo || !geo.pinned || fromIdx >= geo.pinned.length) {
      root.draggingPinnedIndex = -1
      root.dragTargetIndex = -1
      root.dragVisualX = 0
      root.dragVisualY = 0
      root.dragGrabOffsetX = 0
      root.dragGrabOffsetY = 0
      root.pinnedOffsets = []
      root.updateMagnification()
      return
    }

    var targetIdx = (toIdx >= 0 && toIdx < geo.pinned.length) ? toIdx : fromIdx
    root.dropSettleStartX = root.dragVisualX
    root.dropSettleStartY = root.dragVisualY
    // Distance from the starting slot center to the target slot center
    root.dropSettleTargetX = geo.pinned[targetIdx] - geo.pinned[fromIdx]
    root.dropSettleProgress = 0.0
    root.isDropSettling = true
    dropSettleAnimation.restart()
  }

  function finishDropReorder() {
    root.isDropSettling = false
    var fromIdx = root.draggingPinnedIndex
    var toIdx = root.dragTargetIndex

    root.draggingPinnedIndex = -1
    root.dragTargetIndex = -1
    root.dragVisualX = 0
    root.dragVisualY = 0
    root.dragGrabOffsetX = 0
    root.dragGrabOffsetY = 0

    if (fromIdx >= 0 && toIdx >= 0 && fromIdx !== toIdx) {
      root.reorderPinnedApps(fromIdx, toIdx)
    } else {
      root.pinnedOffsets = []
      root.updateMagnification()
    }
  }

  function reorderPinnedApps(fromIndex, toIndex) {
    var currentList = Array.isArray(root.customPinnedApps)
      ? root.customPinnedApps.slice()
      : DockModel.defaultPinnedApps.slice()

    if (fromIndex < 0 || fromIndex >= currentList.length || toIndex < 0 || toIndex >= currentList.length) {
      root.pinnedOffsets = []
      root.updateMagnification()
      return
    }

    var moved = currentList.splice(fromIndex, 1)[0]
    currentList.splice(toIndex, 0, moved)

    root.customPinnedApps = currentList
    root.saveConfig()
    root.rebuildDock()
  }

  function updateMagnification() {
    if (root.draggingPinnedIndex >= 0) return
    // Flat mode has no wave: every slot keeps its resting size and each icon
    // grows only while the pointer is over it (handled in DockItem).
    if (root.flatDock) {
      root.launcherScale = 1.0
      root.launcherOffsetX = 0
      root.pinnedScales = []
      root.unpinnedScales = []
      root.pinnedOffsets = []
      root.unpinnedOffsets = []
      root.trashScale = 1.0
      root.trashOffsetX = 0
      root.extraCapsuleWidth = 0
      return
    }
    var pointerActive = root.isDockHovered && root.hoverCursorX >= 0
    var searchX = pointerActive ? -1 : root.searchCursorX()
    if (!pointerActive && searchX < 0) {
      root.launcherScale = 1.0
      root.launcherOffsetX = 0
      root.pinnedScales = []
      root.unpinnedScales = []
      root.pinnedOffsets = []
      root.unpinnedOffsets = []
      root.trashScale = 1.0
      root.trashOffsetX = 0
      root.extraCapsuleWidth = 0
      return
    }

    var geo = root.baselineGeometry
    if (!geo) return

    // Capsule width and item slots stay fixed, so pointer coordinates already
    // map to the invariant resting geometry without feedback compensation.
    var baseCursorX = pointerActive ? root.hoverCursorX : searchX

    // Applications launcher scale
    root.launcherScale = DockModel.scaleFromDistance(
      Math.abs(baseCursorX - geo.launcher),
      root.maxMagnification,
      root.magnifyRadius
    )

    // Pinned items scales
    var pScales = []
    for (var p = 0; p < geo.pinned.length; p++) {
      pScales.push(DockModel.scaleFromDistance(
        Math.abs(baseCursorX - geo.pinned[p]),
        root.maxMagnification,
        root.magnifyRadius
      ))
    }
    root.pinnedScales = pScales

    // Unpinned items scales
    var uScales = []
    for (var u = 0; u < geo.unpinned.length; u++) {
      uScales.push(DockModel.scaleFromDistance(
        Math.abs(baseCursorX - geo.unpinned[u]),
        root.maxMagnification,
        root.magnifyRadius
      ))
    }
    root.unpinnedScales = uScales

    // The Trash holds its size during the wave (macOS does not magnify it). Its
    // slot still feeds the offset solver at 1.0 so the layout and the capsule
    // width account for it while the app icons around it surge.
    root.trashScale = 1.0

    var allScales = [root.launcherScale].concat(pScales).concat(uScales).concat([root.trashScale])
    var offsets = DockModel.computeMagnifiedOffsets(
      allScales,
      root.baseIconSize,
      root.layoutExpansionRatio
    )
    root.launcherOffsetX = offsets.length > 0 ? offsets[0] : 0
    root.pinnedOffsets = offsets.slice(1, 1 + pScales.length)
    root.unpinnedOffsets = offsets.slice(1 + pScales.length, 1 + pScales.length + uScales.length)
    root.trashOffsetX = offsets.length > 1 + pScales.length + uScales.length
      ? offsets[1 + pScales.length + uScales.length] : 0
    root.extraCapsuleWidth = (typeof offsets.totalExtra === "number") ? offsets.totalExtra : 0
  }

  // Observe each window, including moves that do not change the global list.
  Instantiator {
    model: Hyprland.toplevels
    delegate: Connections {
      required property var modelData
      target: modelData
      function onWorkspaceChanged() { Qt.callLater(root.rebuildDock) }
      function onMonitorChanged() { Qt.callLater(root.rebuildDock) }
      // Browsers, terminals and players retitle many times a second; coalesce
      // those into at most one rebuild per throttle interval.
      function onTitleChanged() { if (!titleRebuildThrottle.running) titleRebuildThrottle.start() }
      function onWaylandHandleChanged() { Qt.callLater(root.rebuildDock) }
      // Hyprland IPC data (class, pid, stable_id) can arrive after the window
      // first appears, so rebuild once it lands and windowMetadata picks it up.
      function onLastIpcObjectChanged() { Qt.callLater(root.rebuildDock) }
    }
  }
  Timer {
    id: titleRebuildThrottle
    interval: 250
    onTriggered: root.rebuildDock()
  }
  Connections {
    target: Hyprland.toplevels
    function onValuesChanged() {
      ipcSyncTimer.attempts = 0
      ipcSyncTimer.restart()
      Qt.callLater(root.rebuildDock)
    }
  }
  // Hyprland does not push pid/stable_id/class for a window that opens while the
  // shell is already running, so its toplevel keeps an empty lastIpcObject and
  // Force Close stays hidden until the shell restarts. Poll the client list until
  // every toplevel has its full object. refreshToplevels() is stock Quickshell
  // API, so this does not depend on a patched shell build. Polling rather than a
  // single call because a request already in flight makes refreshToplevels() a
  // no-op, which is what leaves the newest window behind.
  Timer {
    id: ipcSyncTimer
    interval: 300
    repeat: true
    property int attempts: 0
    onTriggered: {
      var toplevels = DockModel.toArray(Hyprland.toplevels.values)
      var missing = false
      for (var i = 0; i < toplevels.length; i++) {
        var ipc = toplevels[i] ? toplevels[i].lastIpcObject : null
        if (!ipc || !ipc.stableId) {
          missing = true
          break
        }
      }
      if (!missing || attempts >= 10) {
        stop()
        attempts = 0
        return
      }
      attempts++
      Hyprland.refreshToplevels()
    }
  }

  // Reactive listeners for window and app changes
  Connections {
    target: ToplevelManager.toplevels
    function onValuesChanged() { root.rebuildDock() }
  }

  Connections {
    target: ToplevelManager
    function onActiveToplevelChanged() {
      root.dismissAppPopups()
      root.rebuildDock()
    }
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() {
      root.rebuildDock()
    }
  }

  Connections {
    target: root.appLibrary
    function onAppsChanged() { root.rebuildDock() }
  }

  Component.onCompleted: {
    console.log("macOS dock instance ready", root.dockScreen ? root.dockScreen.name : "no-screen")
    if (root.appLibrary) root.appLibrary.refreshIcons()
    root.rebuildDock()
  }

  // macOS Dock Panel Window
  PanelWindow {
    id: dockPanel
    visible: root.configLoaded
    screen: root.dockScreen

    // Only the bottom edge is anchored, so the compositor centers a surface
    // as wide as the dock and its widest magnification wave. A screen-wide
    // surface made Hyprland re-blur a screen-wide strip on every animation
    // frame, which stuttered with blur enabled.
    anchors {
      bottom: true
    }

    margins {
      bottom: 0
    }

    implicitWidth: Math.min(
      root.dockScreen ? root.dockScreen.width : Number.MAX_VALUE,
      Math.ceil(contentRow.width + root.dockPadding * 2
        + DockModel.maxMagnifiedExtra(root.baseIconSize, root.itemSpacing,
          root.maxMagnification, root.magnifyRadius, root.layoutExpansionRatio)
        + Math.max(Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0) * 2) + 8, 160)))
    implicitHeight: root.capsuleHeight
      + Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0))
      + 16
    color: "transparent"

    WlrLayershell.namespace: "omarchy-dock"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    
    // Reserve bottom space so Hyprland windows stop cleanly above the dock
    exclusionMode: (root.reserveSpace && !root.autoHide)
      ? ExclusionMode.Normal
      : ExclusionMode.Ignore
    exclusiveZone: (root.reserveSpace && !root.autoHide)
      ? (root.capsuleHeight + 10)
      : 0

    // Single dynamic hit area bound directly to mask so Quickshell updates
    // the Wayland input region on geometry changes without nested region issues.
    Item {
      id: dockHitArea
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      width: (!root.autoHide || root.dockPresented)
        ? (dockCapsule.width + Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0) * 2) + 8)
        : (root.autoHide ? (dockCapsule.width + 160) : 0)
      height: (!root.autoHide || root.dockPresented)
        ? (root.capsuleHeight + Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0)) + 14)
        : (root.autoHide ? 4 : 0)
    }

    mask: Region {
      item: dockHitArea
    }

    // A separate popup surface can rise above the layer window without being
    // clipped by its compact exclusive-zone height.
    PopupWindow {
      id: tooltipWindow
      visible: root.tooltipVisible
        && root.tooltipTarget !== null
        && root.tooltipText !== ""
      color: "transparent"
      implicitWidth: Math.ceil(tooltipBubble.implicitWidth)
      implicitHeight: Math.ceil(tooltipBubble.implicitHeight)

      anchor {
        window: dockPanel
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.width: 1
        rect.height: 1

        onAnchoring: {
          var target = root.tooltipTarget
          if (!target) return
          try {
            var targetOffset = Number(target.animatedOffsetX || 0)
            var scale = Number(target.animatedScale || 1.0) * Number(target.hoverBump || 1.0)
            var iconSize = Number(target.iconSize || root.iconPixelSize)
            var bounceY = Number(target.bounceY || 0)
            var magnifyOffsetY = DockModel.popupVerticalOffset(scale, iconSize, bounceY)
            var localX = target.width / 2 - tooltipWindow.implicitWidth / 2 + targetOffset
            var localY = -tooltipWindow.implicitHeight - 10 - magnifyOffsetY
            var point = dockPanel.contentItem.mapFromItem(target, localX, localY)
            tooltipWindow.anchor.rect.x = Math.round(point.x)
            tooltipWindow.anchor.rect.y = Math.round(point.y)
          } catch (e) {}
        }
      }

      Connections {
        target: root.tooltipTarget
        ignoreUnknownSignals: true
        function onAnimatedScaleChanged() {
          if (root.tooltipVisible && tooltipWindow.anchor && typeof tooltipWindow.anchor.updateAnchor === "function") {
            tooltipWindow.anchor.updateAnchor()
          }
        }
        function onAnimatedOffsetXChanged() {
          if (root.tooltipVisible && tooltipWindow.anchor && typeof tooltipWindow.anchor.updateAnchor === "function") {
            tooltipWindow.anchor.updateAnchor()
          }
        }
        function onBounceYChanged() {
          if (root.tooltipVisible && tooltipWindow.anchor && typeof tooltipWindow.anchor.updateAnchor === "function") {
            tooltipWindow.anchor.updateAnchor()
          }
        }
        function onHoverBumpChanged() {
          if (root.tooltipVisible && tooltipWindow.anchor && typeof tooltipWindow.anchor.updateAnchor === "function") {
            tooltipWindow.anchor.updateAnchor()
          }
        }
      }

      Rectangle {
        id: tooltipBubble
        implicitWidth: tooltipLabel.implicitWidth + 18
        implicitHeight: tooltipLabel.implicitHeight + 10
        radius: 7
        color: Util.alpha(Commons.Color.background, 0.94)
        border.color: Util.alpha(Commons.Color.foreground, 0.2)
        border.width: 1

        Text {
          id: tooltipLabel
          anchors.centerIn: parent
          text: root.tooltipText
          textFormat: Text.PlainText
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          color: Commons.Color.foreground
        }
      }
    }


    PopupWindow {
      id: pickerWindow
      visible: root.pickerOpen
      color: "transparent"
      implicitWidth: windowPicker.width
      implicitHeight: windowPicker.height
      anchor {
        window: dockPanel
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.x: Math.round(root.pickerAnchorX - pickerWindow.implicitWidth / 2)
        rect.y: Math.round(root.pickerAnchorY - pickerWindow.implicitHeight)
        rect.width: 1
        rect.height: 1
      }
      DockWindowPicker {
        id: windowPicker
        title: root.pickerTitle
        rows: root.windowRows
        showPreviews: root.preferences.showWindowPreviews
        maxHeight: Math.max(120, (root.dockScreen ? root.dockScreen.height : 720) - dockPanel.height - 32)
        onContainsPointerChanged: {
          if (containsPointer) pickerHideTimer.stop()
          else if (root.pickerOpen) pickerHideTimer.restart()
        }
        onWindowActivated: function(win) {
          root.dismissAppPopups()
          root.acknowledgeNotifications(root.pickerItem)
          DockModel.activateWindow(win, Hyprland)
        }
        onWindowClosed: function(win) { root.closeWindow(win) }
        onDismissed: root.closePicker()
      }
    }

    PopupWindow {
      id: forceCloseWindow
      visible: root.forceCloseTarget !== null
      color: "transparent"
      implicitWidth: forceCloseCard.width
      implicitHeight: forceCloseCard.height
      anchor {
        window: dockPanel
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.x: Math.round((dockPanel.width - forceCloseWindow.implicitWidth) / 2)
        rect.y: Math.round(dockPanel.height - root.capsuleHeight - forceCloseWindow.implicitHeight - 16)
        rect.width: 1
        rect.height: 1
      }

      Rectangle {
        id: forceCloseCard
        width: 360
        height: forceCloseCol.implicitHeight + 28
        radius: 12
        color: Util.alpha(Commons.Color.background, 0.98)
        border.color: Util.alpha(Commons.Color.urgent, 0.6)
        border.width: 1

        Column {
          id: forceCloseCol
          anchors.fill: parent
          anchors.margins: 14
          spacing: 12

          Text {
            width: parent.width
            text: "Force Close Window?"
            color: Commons.Color.urgent
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            width: parent.width
            text: root.forceCloseTarget
              ? "Force close “" + root.forceCloseTarget.title + "”?\nUnsaved data will be lost. Other windows in the same process may also close."
              : ""
            textFormat: Text.PlainText
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          Row {
            anchors.right: parent.right
            spacing: 8

            Rectangle {
              width: 80
              height: 28
              radius: 6
              color: cancelMouse.containsMouse ? Util.alpha(Commons.Color.foreground, 0.12) : "transparent"
              border.color: Util.alpha(Commons.Color.foreground, 0.25)
              border.width: 1

              Text {
                anchors.centerIn: parent
                text: "Cancel"
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }

              MouseArea {
                id: cancelMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.finishForceClose(false)
              }
            }

            Rectangle {
              width: 100
              height: 28
              radius: 6
              color: confirmMouse.containsMouse ? Util.alpha(Commons.Color.urgent, 0.3) : Util.alpha(Commons.Color.urgent, 0.18)
              border.color: Commons.Color.urgent
              border.width: 1

              Text {
                anchors.centerIn: parent
                text: "Force Close"
                color: Commons.Color.urgent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              MouseArea {
                id: confirmMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.finishForceClose(true)
              }
            }
          }
        }
      }
    }

    PopupWindow {
      id: emptyTrashWindow
      visible: root.emptyTrashConfirmOpen
      color: "transparent"
      implicitWidth: emptyTrashCard.width
      implicitHeight: emptyTrashCard.height
      anchor {
        window: dockPanel
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.x: Math.round((dockPanel.width - emptyTrashWindow.implicitWidth) / 2)
        rect.y: Math.round(dockPanel.height - root.capsuleHeight - emptyTrashWindow.implicitHeight - 16)
        rect.width: 1
        rect.height: 1
      }

      Rectangle {
        id: emptyTrashCard
        width: 360
        height: emptyTrashCol.implicitHeight + 28
        radius: 12
        color: Util.alpha(Commons.Color.background, 0.98)
        border.color: Util.alpha(Commons.Color.urgent, 0.6)
        border.width: 1

        Column {
          id: emptyTrashCol
          anchors.fill: parent
          anchors.margins: 14
          spacing: 12

          Text {
            width: parent.width
            text: "Empty Trash?"
            color: Commons.Color.urgent
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            width: parent.width
            text: "Are you sure you want to permanently erase the items in the Trash? This cannot be undone."
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          Row {
            anchors.right: parent.right
            spacing: 8

            Rectangle {
              width: 80
              height: 28
              radius: 6
              color: trashCancelMouse.containsMouse ? Util.alpha(Commons.Color.foreground, 0.12) : "transparent"
              border.color: Util.alpha(Commons.Color.foreground, 0.25)
              border.width: 1

              Text {
                anchors.centerIn: parent
                text: "Cancel"
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }

              MouseArea {
                id: trashCancelMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.finishEmptyTrash(false)
              }
            }

            Rectangle {
              width: 100
              height: 28
              radius: 6
              color: trashConfirmMouse.containsMouse ? Util.alpha(Commons.Color.urgent, 0.3) : Util.alpha(Commons.Color.urgent, 0.18)
              border.color: Commons.Color.urgent
              border.width: 1

              Text {
                anchors.centerIn: parent
                text: "Empty Trash"
                color: Commons.Color.urgent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              MouseArea {
                id: trashConfirmMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.finishEmptyTrash(true)
              }
            }
          }
        }
      }
    }

    PopupWindow {
      id: settingsWindow
      visible: root.settingsOpen
      color: "transparent"
      implicitWidth: settingsPanel.width
      implicitHeight: settingsPanel.height
      anchor {
        window: dockPanel
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.x: Math.round((dockPanel.width - settingsWindow.implicitWidth) / 2)
        rect.y: Math.round(dockPanel.height - root.capsuleHeight - settingsWindow.implicitHeight - 12)
        rect.width: 1
        rect.height: 1
      }
      DockSettings {
        id: settingsPanel
        settings: root.preferences
        maxHeight: Math.max(180, (root.dockScreen ? root.dockScreen.height : 720) - dockPanel.height - 32)
        onPreferenceChanged: function(key, value) { root.changePreference(key, value) }
        onDismissed: root.closeSettings()
      }
    }

    PopupWindow {
      id: contextWindow
      visible: root.contextMenuOpen && root.contextAnchor !== null
      color: "transparent"
      implicitWidth: dockContextMenu.width
      implicitHeight: dockContextMenu.height

      anchor {
        window: dockPanel
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.width: 1
        rect.height: 1

        onAnchoring: {
          var target = root.contextAnchor
          if (!target) return
          try {
            var targetOffset = Number(target.animatedOffsetX || 0)
            var scale = Number(target.animatedScale || 1.0) * Number(target.hoverBump || 1.0)
            var iconSize = Number(target.iconSize || root.iconPixelSize)
            var bounceY = Number(target.bounceY || 0)
            var magnifyOffsetY = DockModel.popupVerticalOffset(scale, iconSize, bounceY)
            var localX = target.width / 2 - contextWindow.implicitWidth / 2 + targetOffset
            var localY = -contextWindow.implicitHeight - 10 - magnifyOffsetY
            var point = dockPanel.contentItem.mapFromItem(target, localX, localY)
            contextWindow.anchor.rect.x = Math.round(point.x)
            contextWindow.anchor.rect.y = Math.round(point.y)
          } catch (e) {}
        }

      }

      DockContextMenu {
        id: dockContextMenu
        targetItem: root.contextTarget
        isOpen: root.contextMenuOpen
        isAutoHide: root.autoHide
        isReserveSpace: root.reserveSpace
        isAudioMuted: root.isAppAudioMuted(root.contextTarget)
        isTrash: root.contextTarget !== null && root.contextTarget.key === "trash"
        isTrashEmpty: !root.trashFull

        onLaunchClicked: function(item) {
          DockModel.handleItemClick(item, Util, root.appLibrary, DesktopEntries, root.launcher, Hyprland)
        }
        onPinToggled: function(item) {
          if (item && item.id) root.togglePinApp(item.id)
        }
        // Re-evaluate whenever Hyprland.toplevels updates so newly opened windows
        // (e.g. Proton games) immediately get their Force Close option instead of
        // requiring a shell restart.
        canForceClose: {
          var _tl = Hyprland.toplevels.values
          return root.contextTarget !== null && _tl && DockModel.forceCloseTarget(root.contextTarget, Hyprland) !== null
        }
        onForceCloseClicked: function(item) { root.requestForceClose(item) }
        onQuitClicked: function(item) {
          DockModel.closeAppWindow(item, Hyprland)
        }
        onMuteAudioToggled: function(item) {
          root.toggleAppAudio(item)
        }
        onEmptyTrashRequested: root.requestEmptyTrash()
        onAutoHideToggled: {
          root.autoHide = !root.autoHide
          if (root.autoHide && root.reserveSpace) {
            root.reserveSpace = false
          }
          root.saveConfig()
        }
        onReserveSpaceToggled: {
          root.reserveSpace = !root.reserveSpace
          if (root.reserveSpace && root.autoHide) {
            root.autoHide = false
          }
          root.saveConfig()
        }
        onSettingsRequested: root.openSettings()
        onMenuClosed: root.closeContextMenu()
      }
    }

    Item {
      id: edgeRevealArea
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      width: dockCapsule.width + 160
      height: root.autoHide ? 4 : 0

      HoverHandler {
        onHoveredChanged: {
          root.edgeHovered = hovered
          if (hovered) {
            if (!root.dockPresented) edgeRevealTimer.restart()
          } else {
            edgeRevealTimer.stop()
            root.scheduleDockHide()
          }
        }
        onPointChanged: {
          if (hovered && root.autoHide && !root.dockPresented && !edgeRevealTimer.running) {
            edgeRevealTimer.start()
          }
        }
      }
    }

    Item {
      id: dockInteractionRegion
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      width: dockCapsule.width
        + Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0) * 2)
        + 8
      height: root.capsuleHeight
        + Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0))
        + 14

      Item {
        id: dockInputRegion
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: (!root.autoHide || root.dockPresented) ? parent.width : 0
        height: (!root.autoHide || root.dockPresented) ? parent.height : 0
        visible: !root.autoHide || root.dockPresented
      }

      // The capsule and its hit envelope share this parent. When reveal swaps
      // input from the thin edge to the dock, hover ownership transfers inside
      // one subtree instead of briefly exiting the panel.
      HoverHandler {
        id: dockHover
        enabled: !root.autoHide || root.dockPresented
        onHoveredChanged: {
          root.isDockHovered = hovered
          if (hovered) {
            root.revealDock()
          } else {
            root.hoverCursorX = -1
            root.clearTooltip()
            root.updateMagnification()
            root.scheduleDockHide()
          }
        }
        onPointChanged: {
          if (hovered) {
            var centerDelta = point.position.x - (dockInteractionRegion.width / 2)
            var baseWidth = root.baselineGeometry ? root.baselineGeometry.totalBaseWidth : dockCapsule.width
            root.isDockHovered = true
            root.hoverCursorX = (baseWidth / 2) + centerDelta
            root.updateMagnification()
          }
        }
      }

      // macOS Frosted Glass Dock Capsule
      Rectangle {
        id: dockCapsule
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 4

      height: root.capsuleHeight
      width: contentRow.width + root.dockPadding * 2 + root.animatedExtraCapsuleWidth
      radius: 18
      transform: Translate {
        y: root.autoHide && !root.dockPresented ? root.capsuleHeight + 8 : 0
        Behavior on y {
          NumberAnimation {
            duration: root.reduceMotion ? 0 : root.autoHideSlideDuration
            easing.type: Easing.OutCubic
          }
        }
      }

      // Frosted Glass Appearance matching Omarchy theme
      color: Util.alpha(Commons.Color.background, root.preferences.opacity)
      border.color: Util.alpha(Commons.Color.foreground, 0.16)
      border.width: 1

      // Right-click on empty dock capsule space opens Dock Settings (macOS behavior)
      MouseArea {
        anchors.fill: parent
        z: -1
        acceptedButtons: Qt.RightButton
        cursorShape: Qt.ArrowCursor
        onClicked: function(mouse) {
          if (mouse.button === Qt.RightButton) {
            root.openContextMenu(null, dockCapsule)
          }
        }
      }

      // Main Items Content Row
      Row {
        id: contentRow
        anchors.centerIn: parent
        spacing: root.itemSpacing

        // Application launcher (same action as SUPER + ALT + SPACE)
        Item {
          id: launcherItem
          width: root.baseIconSize
          height: root.baseIconSize
          z: root.animatedLauncherScale
          property real animatedScale: root.animatedLauncherScale
          property real animatedOffsetX: root.animatedLauncherOffsetX
          property real iconSize: root.iconPixelSize
          property real bounceY: 0

          // Flat mode: the launcher grows on hover instead of riding the wave.
          property real hoverBump: (root.flatDock && launcherMouse.containsMouse)
            ? DockModel.flatHoverScale : 1.0
          Behavior on hoverBump {
            NumberAnimation { duration: root.reduceMotion ? 0 : 120; easing.type: Easing.OutCubic }
          }

          Item {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 5
            width: root.iconPixelSize
            height: root.iconPixelSize
            transformOrigin: Item.Bottom
            scale: root.animatedLauncherScale * launcherItem.hoverBump
            transform: Translate { x: root.animatedLauncherOffsetX }

            Rectangle {
              anchors.fill: parent
              radius: 10
              color: launcherMouse.containsMouse
                ? Util.alpha(Commons.Color.accent, 0.25)
                : Util.alpha(Commons.Color.foreground, 0.08)

              Text {
                anchors.centerIn: parent
                text: "󰀻"
                font.family: Style.font.family
                font.pixelSize: 20
                color: Commons.Color.accent
              }
            }

            MouseArea {
              id: launcherMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              acceptedButtons: Qt.LeftButton | Qt.RightButton

              onEntered: root.requestTooltip(launcherItem, "Applications")
              onExited: root.releaseTooltip(launcherItem)
              onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton) root.openSettings()
                else Util.execDetached("omarchy-menu toggle apps")
              }
            }
          }
        }

        Rectangle {
          id: launcherSeparator
          anchors.verticalCenter: parent.verticalCenter
          width: 1
          height: root.iconPixelSize * 0.65
          color: Util.alpha(Commons.Color.foreground, 0.16)

          MouseArea {
            anchors.centerIn: parent
            width: root.itemSpacing + 8
            height: root.baseIconSize
            acceptedButtons: Qt.RightButton
            cursorShape: Qt.ArrowCursor
            onClicked: function(mouse) {
              if (mouse.button === Qt.RightButton) {
                root.openContextMenu(null, launcherSeparator)
              }
            }
          }
        }

        // Pinned Apps
        Repeater {
          id: pinnedRepeater
          model: root.dockData.pinned

          delegate: DockItem {
            required property var modelData
            required property int index

            itemData: modelData
            opacity: root.searchDimming && !root.searchMatchKeys[modelData.key] ? 0.3 : 1.0
            isLaunching: !!(root.launcher && root.launcher.pendingLaunches["$" + DockModel.resolveLaunchId(modelData, DesktopEntries)])
            itemIndex: index
            baseSize: root.baseIconSize
            iconSize: root.iconPixelSize
            isDockHovered: root.isDockHovered
            flatMode: root.flatDock
            magnificationDuration: root.magnificationDuration
            reduceMotion: root.reduceMotion
            isBeingDragged: root.draggingPinnedIndex === index
            isReordering: root.draggingPinnedIndex >= 0
            dragVisualX: root.draggingPinnedIndex === index ? root.dragVisualX : 0
            dragVisualY: root.draggingPinnedIndex === index ? root.dragVisualY : 0
            badgeCount: root.badgeCountFor(modelData)
            progress: root.progressFor(modelData)
            targetScale: (Array.isArray(root.pinnedScales) && index < root.pinnedScales.length) ? root.pinnedScales[index] : 1.0
            targetOffsetX: (Array.isArray(root.pinnedOffsets) && index < root.pinnedOffsets.length) ? root.pinnedOffsets[index] : 0

            onClicked: function(item) {
              root.dismissAppPopups()
              if (root.searchOpen) root.closeSearch()
              root.acknowledgeNotifications(item)
              DockModel.handleItemClick(item, Util, root.appLibrary, DesktopEntries, root.launcher, Hyprland)
            }

            onPinToggleRequested: function(item) {
              if (item && item.id) {
                root.togglePinApp(item.id)
              }
            }

            onCloseRequested: function(item) {
              DockModel.closeAppWindow(item, Hyprland)
            }

            onContextMenuRequested: function(item, srcItem) {
              root.openContextMenu(item, srcItem)
            }

            onHovered: function(item, srcItem) {
              if (root.draggingPinnedIndex >= 0) return
              root.requestAppTooltip(item, srcItem)
            }

            onUnhovered: function(srcItem) {
              root.releaseAppTooltip(srcItem)
            }

            onDragStarted: function(idx, item, sceneX, sceneY) {
              root.handleItemDragStarted(idx, item, sceneX, sceneY)
            }

            onDragMoved: function(idx, item, sceneX, sceneY) {
              root.handleItemDragMoved(idx, item, sceneX, sceneY)
            }

            onDragEnded: function(idx, item, srcItem) {
              root.handleItemDragEnded(idx, item, srcItem)
            }
          }
        }

        // Separator between pinned and unpinned running apps
        Rectangle {
          id: dockSeparator
          visible: (root.dockData.pinned && root.dockData.pinned.length > 0)
            && (root.dockData.unpinned && root.dockData.unpinned.length > 0)
          anchors.verticalCenter: parent.verticalCenter
          width: 1
          height: root.iconPixelSize * 0.65
          color: Util.alpha(Commons.Color.foreground, 0.16)

          MouseArea {
            anchors.centerIn: parent
            width: root.itemSpacing + 8
            height: root.baseIconSize
            acceptedButtons: Qt.RightButton
            cursorShape: Qt.ArrowCursor
            onClicked: function(mouse) {
              if (mouse.button === Qt.RightButton) {
                root.openContextMenu(null, dockSeparator)
              }
            }
          }
        }

        // Unpinned Running Apps
        Repeater {
          id: unpinnedRepeater
          model: root.dockData.unpinned

          delegate: DockItem {
            required property var modelData
            required property int index

            itemData: modelData
            opacity: root.searchDimming && !root.searchMatchKeys[modelData.key] ? 0.3 : 1.0
            isLaunching: !!(root.launcher && root.launcher.pendingLaunches["$" + DockModel.resolveLaunchId(modelData, DesktopEntries)])
            itemIndex: (root.dockData.pinned ? root.dockData.pinned.length : 0) + index
            baseSize: root.baseIconSize
            iconSize: root.iconPixelSize
            isDockHovered: root.isDockHovered
            flatMode: root.flatDock
            magnificationDuration: root.magnificationDuration
            reduceMotion: root.reduceMotion
            badgeCount: root.badgeCountFor(modelData)
            progress: root.progressFor(modelData)
            targetScale: (Array.isArray(root.unpinnedScales) && index < root.unpinnedScales.length) ? root.unpinnedScales[index] : 1.0
            targetOffsetX: (Array.isArray(root.unpinnedOffsets) && index < root.unpinnedOffsets.length) ? root.unpinnedOffsets[index] : 0

            onClicked: function(item) {
              root.dismissAppPopups()
              if (root.searchOpen) root.closeSearch()
              root.acknowledgeNotifications(item)
              DockModel.handleItemClick(item, Util, root.appLibrary, DesktopEntries, root.launcher, Hyprland)
            }

            onPinToggleRequested: function(item) {
              if (item && item.id) {
                root.togglePinApp(item.id)
              }
            }

            onCloseRequested: function(item) {
              DockModel.closeAppWindow(item, Hyprland)
            }

            onContextMenuRequested: function(item, srcItem) {
              root.openContextMenu(item, srcItem)
            }

            onHovered: function(item, srcItem) {
              root.requestAppTooltip(item, srcItem)
            }

            onUnhovered: function(srcItem) {
              root.releaseAppTooltip(srcItem)
            }
          }
        }

        // macOS separates the Trash from the app icons with the same divider it
        // draws between favorites and running apps. Hidden when nothing but the
        // launcher precedes the trash, whose own divider already splits them.
        Rectangle {
          id: trashSeparator
          visible: (root.dockData.pinned && root.dockData.pinned.length > 0)
            || (root.dockData.unpinned && root.dockData.unpinned.length > 0)
          anchors.verticalCenter: parent.verticalCenter
          width: 1
          height: root.iconPixelSize * 0.65
          color: Util.alpha(Commons.Color.foreground, 0.16)

          MouseArea {
            anchors.centerIn: parent
            width: root.itemSpacing + 8
            height: root.baseIconSize
            acceptedButtons: Qt.RightButton
            cursorShape: Qt.ArrowCursor
            onClicked: function(mouse) {
              if (mouse.button === Qt.RightButton) {
                root.openContextMenu(null, trashSeparator)
              }
            }
          }
        }

        // Trash: the last item of the running-app group, exactly like macOS.
        // No running dot (isRunning is false), no badge (badgeCount stays 0),
        // and no drag handle (isPinned is false, so DockItem never starts one).
        DockItem {
          itemData: root.trashItem
          opacity: root.searchDimming ? 0.3 : 1.0
          baseSize: root.baseIconSize
          iconSize: root.iconPixelSize
          isDockHovered: root.isDockHovered
          flatMode: root.flatDock
          magnificationDuration: root.magnificationDuration
          reduceMotion: root.reduceMotion
          targetScale: root.trashScale
          targetOffsetX: root.trashOffsetX
          // Themed trash icon used only if the bundled artwork cannot load.
          fallbackIcon: DockModel.trashIconName(root.trashFull)

          // gio resolves the desktop's default trash handler, so the dock opens
          // whatever file manager the user actually runs, not a hardcoded one.
          onClicked: Quickshell.execDetached(["gio", "open", "trash:///"])
          onContextMenuRequested: function(item, srcItem) {
            root.openContextMenu(item, srcItem)
          }
          onHovered: function(item, srcItem) {
            if (root.draggingPinnedIndex >= 0) return
            root.requestAppTooltip(item, srcItem)
          }
          onUnhovered: function(srcItem) {
            root.releaseAppTooltip(srcItem)
          }
        }
      }

      }
    }
  }

  // Search overlay: transparent and full screen on the focused monitor. It owns
  // keyboard focus while open; a click anywhere except the card or the dock
  // closes it.
  OverlayWindow {
    id: searchOverlay
    screen: root.dockScreen
    shown: root.searchOpen
    shownKeyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "omarchy-dock-search"
    onBackingWindowVisibleChanged: {
      if (backingWindowVisible) {
        Qt.callLater(function() {
          if (searchOverlay.shown) searchInput.forceActiveFocus()
        })
      } else if (root.pendingSearchActivation) {
        Qt.callLater(root.finishSearchActivation)
      }
    }

    // The dock stays clickable through a hole in the overlay's input region.
    Item { id: searchOverlayInput; anchors.fill: parent }
    Item {
      id: searchDockHole
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      width: dockHitArea.width
      height: dockHitArea.height
    }
    mask: Region {
      item: searchOverlayInput
      Region { item: searchDockHole; intersection: Intersection.Subtract }
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onClicked: root.closeSearch()
    }

    // The card only mirrors the query; this invisible input does the typing.
    TextInput {
      id: searchInput
      width: 1
      height: 1
      opacity: 0
      focus: true
      onTextEdited: {
        root.searchQuery = text
        root.refreshSearch(false)
      }
      Keys.onPressed: function(event) {
        var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        var shift = (event.modifiers & Qt.ShiftModifier) !== 0
        switch (event.key) {
        case Qt.Key_Escape:
          if (searchInput.text.length > 0) {
            searchInput.clear()
            root.searchQuery = ""
            root.refreshSearch(false)
          } else {
            root.closeSearch()
          }
          break
        case Qt.Key_Return:
        case Qt.Key_Enter:
          root.activateSearch(root.searchResults.length > 0 ? root.searchIndex : -1, shift)
          break
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
          if (event.modifiers & (Qt.ControlModifier | Qt.ShiftModifier | Qt.AltModifier | Qt.MetaModifier)) return
          if (event.key === Qt.Key_Backspace && searchInput.text.length > 0) return
          // Holding Backspace to erase the query must not close a window.
          var result = root.searchResults[root.searchIndex]
          if (!event.isAutoRepeat && result && result.window) root.closeWindow(result.window)
          break
        case Qt.Key_Down:
        case Qt.Key_Tab:
          root.moveSearch(1)
          break
        case Qt.Key_Up:
        case Qt.Key_Backtab:
          root.moveSearch(-1)
          break
        case Qt.Key_N:
        case Qt.Key_J:
          if (!ctrl) return
          root.moveSearch(1)
          break
        case Qt.Key_P:
        case Qt.Key_K:
          if (!ctrl) return
          root.moveSearch(-1)
          break
        default:
          return
        }
        event.accepted = true
      }
    }

    DockSearchCard {
      id: searchCard
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      // Just above the tallest magnified icon.
      anchors.bottomMargin: root.capsuleHeight + Math.ceil(root.iconPixelSize * (root.maxMagnification - 1.0)) + 20
      query: root.searchQuery
      filePending: root.filePending
      fileFailed: root.fileFailed
      results: root.searchResults
      currentIndex: root.searchIndex
      maxHeight: Math.max(200, searchOverlay.height - dockPanel.height - 80)
      onHighlighted: function(index) {
        root.searchIndex = index
        root.updateMagnification()
      }
      onActivated: function(index, newInstance) { root.activateSearch(index, newInstance) }
    }
  }
}
