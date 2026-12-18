import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "DockModel.js" as DockModel

Item {
  id: root

  property var itemData: null
  property int itemIndex: 0
  property real targetScale: 1.0
  property real targetOffsetX: 0
  // Flat mode: no pointer wave, only the hovered icon grows (stock Omarchy dock).
  property bool flatMode: false
  readonly property real flatHoverFactor: (root.flatMode && root.isHovered
    && !root.isBeingDragged) ? DockModel.flatHoverScale : 1.0
  property real baseSize: 42
  property real iconSize: 34
  property int magnificationDuration: 55
  property bool isDockHovered: false
  property bool isHovered: false
  property bool reduceMotion: false
  property bool isLaunching: false
  property int badgeCount: 0
  // 0..1 while the app reports progress over LauncherEntry, -1 otherwise.
  property real progress: -1
  property real bounceY: 0
  property real pressScale: (mouseArea.pressed && !root.isBeingDragged) ? 0.94 : 1.0

  // Drag & drop reorder state
  readonly property bool isPinned: root.itemData ? (root.itemData.isPinned === true) : false
  property bool isBeingDragged: false
  property bool isReordering: false
  property real dragVisualX: 0
  property real dragVisualY: 0
  // Keep gesture coordinates in the window scene. The icon itself is scaled
  // and translated while dragging, so item-local coordinates form a feedback
  // loop and make the pointer appear to stutter.
  property real pressSceneX: 0
  property real pressSceneY: 0
  property bool isPressed: false
  property real dragLiftScale: (root.isBeingDragged && !root.reduceMotion) ? 1.16 : 1.0

  Behavior on dragLiftScale {
    NumberAnimation {
      duration: root.reduceMotion ? 0 : 180
      easing.type: Easing.OutCubic
    }
  }

  readonly property bool isRunning: root.itemData ? (root.itemData.isRunning === true) : false
  readonly property bool isFocused: root.itemData ? (root.itemData.isFocused === true) : false
  readonly property string appName: root.itemData ? String(root.itemData.name || "") : ""
  readonly property string appIcon: root.itemData ? String(root.itemData.icon || "") : ""
  readonly property int windowCount: {
    if (!root.itemData) return 0
    if (typeof root.itemData.windowCount === "number") return root.itemData.windowCount
    if (Array.isArray(root.itemData.windows)) return root.itemData.windows.length
    return root.isRunning ? 1 : 0
  }
  readonly property int dotCount: root.isRunning ? Math.min(Math.max(1, root.windowCount), 5) : 0

  // When the primary icon is a bundled asset that fails to load, callers may
  // hand a themed icon name here to fall back to instead of the letter glyph.
  property string fallbackIcon: ""
  property bool iconLoadFailed: false
  onAppIconChanged: root.iconLoadFailed = false

  function resolveIcon(raw) {
    var str = String(raw || "").trim()
    if (!str) return Quickshell.iconPath("application-x-executable", true)
    if (str.indexOf("file://") === 0 || str.indexOf("image://") === 0) return str
    if (str.charAt(0) === "/") return Util.fileUrl(str)
    var themed = Quickshell.iconPath(str, true)
    if (themed && themed.length > 0) return themed
    return Quickshell.iconPath("application-x-executable", true)
  }

  signal clicked(var item)
  signal pinToggleRequested(var item)
  signal closeRequested(var item)
  signal contextMenuRequested(var item, var sourceItem)
  signal hovered(var item, var sourceItem)
  signal unhovered(var sourceItem)
  signal dragStarted(int index, var item, real sceneX, real sceneY)
  signal dragMoved(int index, var item, real sceneX, real sceneY)
  signal dragEnded(int index, var item, var sourceItem)

  function beginLaunchAnimation() {
    // Flat mode keeps the dock still; only the hovered icon grows.
    if (root.reduceMotion || root.flatMode) return
    launchTimeout.restart()
    launchAnimation.restart()
  }

  function settleLaunchAnimation() {
    launchTimeout.stop()
    launchAnimation.stop()
    launchSettle.restart()
  }

  onIsRunningChanged: if (root.isRunning) root.settleLaunchAnimation()
  onIsLaunchingChanged: {
    if (root.isLaunching && !root.isRunning) root.beginLaunchAnimation()
    else root.settleLaunchAnimation()
  }
  Component.onCompleted: if (root.isLaunching && !root.isRunning) root.beginLaunchAnimation()

  // SmoothedAnimation is designed to follow a continuously changing target.
  // Unlike a new NumberAnimation per pointer event, it preserves velocity.
  property real animatedScale: targetScale
  Behavior on animatedScale {
    SmoothedAnimation {
      velocity: -1
      duration: root.reduceMotion ? 0 : root.magnificationDuration
      maximumEasingTime: root.reduceMotion ? 0 : 28
    }
  }

  property real animatedOffsetX: targetOffsetX
  Behavior on animatedOffsetX {
    SmoothedAnimation {
      velocity: -1
      duration: root.reduceMotion ? 0 : (root.isReordering ? 220 : root.magnificationDuration)
      maximumEasingTime: root.reduceMotion ? 0 : (root.isReordering ? 65 : 28)
    }
  }

  property real hoverBump: root.flatHoverFactor
  Behavior on hoverBump {
    NumberAnimation {
      duration: root.reduceMotion ? 0 : 120
      easing.type: Easing.OutCubic
    }
  }

  Behavior on pressScale {
    NumberAnimation {
      duration: root.reduceMotion ? 0 : 80
      easing.type: Easing.OutCubic
    }
  }

  // Fixed slots keep the Row out of the pointer hot path. All magnification
  // displacement is rendered as a transform below.
  width: root.baseSize
  height: root.baseSize
  z: (root.isBeingDragged || root.dragLiftScale > 1.01) ? 999 : (root.isHovered ? 10 : root.animatedScale)

  // Bounce while an app is launching, then settle from the current position
  // once a toplevel appears (or after the safety timeout).
  SequentialAnimation {
    id: launchAnimation
    loops: Animation.Infinite
    NumberAnimation {
      target: root
      property: "bounceY"
      to: -13
      duration: 135
      easing.type: Easing.OutCubic
    }
    NumberAnimation {
      target: root
      property: "bounceY"
      to: 0
      duration: 165
      easing.type: Easing.InCubic
    }
  }

  NumberAnimation {
    id: launchSettle
    target: root
    property: "bounceY"
    to: 0
    duration: root.reduceMotion ? 0 : 120
    easing.type: Easing.OutCubic
  }

  Timer {
    id: launchTimeout
    interval: 8000
    onTriggered: root.settleLaunchAnimation()
  }

  Item {
    id: iconContainer
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 5
    width: root.iconSize
    height: root.iconSize
    transformOrigin: Item.Bottom
    scale: root.animatedScale * root.pressScale * root.dragLiftScale * root.hoverBump
    transform: Translate {
      x: (root.isBeingDragged || root.dragVisualX !== 0) ? root.dragVisualX : root.animatedOffsetX
      y: (root.isBeingDragged || root.dragVisualY !== 0) ? root.dragVisualY : root.bounceY
    }

    // Subtle elevation shadow when dragged
    Rectangle {
      visible: root.dragLiftScale > 1.02
      opacity: Math.min(1.0, (root.dragLiftScale - 1.0) / 0.16)
      anchors.centerIn: parent
      anchors.verticalCenterOffset: 6
      width: parent.width * 0.9
      height: parent.height * 0.9
      radius: 12
      color: Util.alpha("#000000", 0.35)
      z: -1
    }

    // Keep the last good measurement across reloads of the same artwork.
    // The full URL includes Omarchy's theme revision.
    Canvas {
      id: boundsProbe
      width: 64
      height: 64
      opacity: 0
      readonly property string sourceKey: available && iconImage.status === Image.Ready
        ? String(iconImage.source) : ""
      property string measuredKey: ""
      property real factor: 1
      property bool retried: false
      property string pending: ""

      onSourceKeyChanged: {
        retry.stop()
        if (pending) unloadImage(pending)
        pending = ""
        retried = false
        if (sourceKey && sourceKey !== measuredKey)
          boundsProbe.startMeasurement()
      }

      function startMeasurement() {
        pending = sourceKey
        if (!retried) retry.start()
        loadImage(pending, Qt.size(width, height))
        // A cached image can be ready without an imageLoaded signal.
        if (pending && isImageLoaded(pending)) boundsProbe.readBounds()
      }

      // The timer belongs to this delegate, so removing an app also cancels
      // any outstanding retry. Never keep retrying an unreadable icon.
      Timer {
        id: retry
        interval: 500
        onTriggered: {
          if (!boundsProbe.pending || boundsProbe.retried) return
          boundsProbe.retried = true
          boundsProbe.unloadImage(boundsProbe.pending)
          boundsProbe.startMeasurement()
        }
      }

      onImageLoaded: boundsProbe.readBounds()
      function readBounds() {
        if (!pending || pending !== sourceKey || !isImageLoaded(pending)) return
        const ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        ctx.drawImage(pending, 0, 0, width, height)
        const pixels = ctx.getImageData(0, 0, width, height).data
        let left = width, right = -1, top = height, bottom = -1
        for (let y = 0; y < height; ++y) {
          for (let x = 0; x < width; ++x) {
            if (pixels[4 * (y * width + x) + 3] < 96) continue
            left = Math.min(left, x)
            right = Math.max(right, x)
            top = Math.min(top, y)
            bottom = Math.max(bottom, y)
          }
        }
        // Aim for 60 of 64 pixels, ignoring soft shadows and limiting zoom.
        const span = Math.max(right - left + 1, bottom - top + 1)
        if (span === 0 && !retried) return
        retry.stop()
        if (span) {
          factor = Math.min(1.4, 60 / span)
          measuredKey = pending
        }
        unloadImage(pending)
        pending = ""
      }
    }

    Image {
      id: iconImage
      objectName: "dockIcon"
      scale: status === Image.Ready && String(source) === boundsProbe.measuredKey ? boundsProbe.factor : 1
      anchors.fill: parent
      fillMode: Image.PreserveAspectFit
      source: (root.iconLoadFailed && root.fallbackIcon)
        ? root.resolveIcon(root.fallbackIcon)
        : root.resolveIcon(root.appIcon)
      onStatusChanged: {
        // A missing bundled asset drops through to the themed icon once; an
        // error on that fallback just leaves the letter glyph in place.
        if (status === Image.Error && !root.iconLoadFailed && root.fallbackIcon)
          root.iconLoadFailed = true
      }
      sourceSize.width: Math.round(root.iconSize * 2 * Screen.devicePixelRatio)
      sourceSize.height: Math.round(root.iconSize * 2 * Screen.devicePixelRatio)
      asynchronous: true
      smooth: true
      mipmap: true

      // Fallback placeholder if icon missing
      Text {
        visible: iconImage.status !== Image.Ready
        anchors.centerIn: parent
        text: root.appName.length > 0 ? root.appName.charAt(0).toUpperCase() : "★"
        textFormat: Text.PlainText
        font.pixelSize: 16
        font.bold: true
        color: Commons.Color.foreground
      }
    }

    // Keep hit-testing aligned with the transformed icon. Opening the context
    // menu on press also prevents a hide/hover transition from swallowing the
    // right-button release.
    MouseArea {
      id: mouseArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: root.isBeingDragged ? Qt.ClosedHandCursor : Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

      onEntered: {
        if (root.isBeingDragged) return
        root.isHovered = true
        root.hovered(root.itemData, root)
      }

      onExited: {
        root.isHovered = false
        root.unhovered(root)
      }

      onPressed: function(mouse) {
        if (mouse.button === Qt.RightButton) {
          root.contextMenuRequested(root.itemData, root)
          mouse.accepted = true
          return
        }
        if (mouse.button === Qt.LeftButton) {
          var scenePoint = mouseArea.mapToItem(null, mouse.x, mouse.y)
          root.pressSceneX = scenePoint.x
          root.pressSceneY = scenePoint.y
          root.isPressed = true
          root.isBeingDragged = false
        }
      }

      onPositionChanged: function(mouse) {
        if (root.isPressed && (mouse.buttons & Qt.LeftButton) && root.isPinned) {
          var scenePoint = mouseArea.mapToItem(null, mouse.x, mouse.y)
          var dx = scenePoint.x - root.pressSceneX
          var dy = scenePoint.y - root.pressSceneY
          if (!root.isBeingDragged && (Math.abs(dx) > 6 || Math.abs(dy) > 6)) {
            root.isBeingDragged = true
            root.dragStarted(root.itemIndex, root.itemData, scenePoint.x, scenePoint.y)
          }
          if (root.isBeingDragged) {
            root.dragMoved(root.itemIndex, root.itemData, scenePoint.x, scenePoint.y)
          }
        }
      }

      onReleased: function(mouse) {
        if (mouse.button === Qt.LeftButton) {
          if (root.isBeingDragged) {
            root.isBeingDragged = false
            root.isPressed = false
            root.dragEnded(root.itemIndex, root.itemData, root)
            mouse.accepted = true
            return
          }
          if (root.isPressed) {
            root.isPressed = false
            root.clicked(root.itemData)
          }
        }
      }

      onCanceled: {
        if (root.isBeingDragged) {
          root.isBeingDragged = false
          root.dragEnded(root.itemIndex, root.itemData, root)
        }
        root.isPressed = false
      }

      onClicked: function(mouse) {
        if (mouse.button === Qt.MiddleButton) {
          if (root.isRunning) root.closeRequested(root.itemData)
          else root.pinToggleRequested(root.itemData)
        }
      }
    }

    // macOS-style progress bar across the lower part of the icon, inside the
    // icon box so it magnifies with the wave.
    Rectangle {
      id: progressTrack
      objectName: "progressBar"
      visible: opacity > 0.01
      opacity: root.progress >= 0 ? 1 : 0
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.round(parent.height * 0.08)
      width: Math.round(parent.width * 0.8)
      height: Math.max(4, Math.round(parent.height * 0.14))
      radius: height / 2
      color: Util.alpha("#000000", 0.55)
      border.color: Util.alpha("#ffffff", 0.35)
      border.width: 1

      Behavior on opacity {
        NumberAnimation { duration: root.reduceMotion ? 0 : 140; easing.type: Easing.OutCubic }
      }

      Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.margins: 1
        width: Math.max(height, (parent.width - 2) * Math.max(0, root.progress))
        radius: height / 2
        color: "#ffffff"

        Behavior on width {
          NumberAnimation { duration: root.reduceMotion ? 0 : 160; easing.type: Easing.OutCubic }
        }
      }
    }

    // macOS-style unread notification badge, pinned to the icon's top-right so
    // it magnifies and rides along with the icon during the wave.
    Rectangle {
      id: badge
      visible: opacity > 0.01
      opacity: root.badgeCount > 0 ? 1 : 0
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.rightMargin: -4
      anchors.topMargin: -4
      width: Math.max(15, badgeLabel.implicitWidth + 8)
      height: 15
      radius: height / 2
      color: "#ff3b30"
      border.color: Util.alpha("#000000", 0.28)
      border.width: 1

      Behavior on opacity {
        NumberAnimation { duration: root.reduceMotion ? 0 : 140; easing.type: Easing.OutCubic }
      }

      Text {
        id: badgeLabel
        anchors.centerIn: parent
        text: root.badgeCount > 99 ? "99+" : String(root.badgeCount)
        color: "#ffffff"
        font.pixelSize: 9
        font.bold: true
      }
    }
  }

  // macOS-style running indicator: unobtrusive dots below every open app.
  // One dot per open window (up to 5), matching multi-window state.
  Item {
    id: indicatorContainer
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 1
    width: Math.max(6, indicatorRow.implicitWidth)
    height: 4
    transform: Translate {
      // Follow the icon's displacement while retaining the fixed-size running indicator
      x: root.isBeingDragged ? root.dragVisualX : root.animatedOffsetX
    }

    Row {
      id: indicatorRow
      anchors.centerIn: parent
      spacing: 3
      visible: opacity > 0.01
      opacity: root.isRunning ? 1 : 0
      scale: root.isRunning ? 1 : 0.6

      Behavior on opacity {
        NumberAnimation { duration: root.reduceMotion ? 0 : 140; easing.type: Easing.OutCubic }
      }

      Behavior on scale {
        NumberAnimation { duration: root.reduceMotion ? 0 : 160; easing.type: Easing.OutCubic }
      }

      Repeater {
        id: indicatorRepeater
        model: root.dotCount

        Rectangle {
          id: runningIndicator
          objectName: "runningIndicator"
          width: 4
          height: 4
          radius: 2
          color: root.isFocused
            ? Util.alpha(Commons.Color.foreground, 0.95)
            : Util.alpha(Commons.Color.foreground, 0.72)

          Behavior on color {
            ColorAnimation { duration: root.reduceMotion ? 0 : 140 }
          }
        }
      }
    }
  }

}
