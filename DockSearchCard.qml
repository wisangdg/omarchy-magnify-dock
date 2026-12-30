pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "DockSearch.js" as DockSearch

// Results card for the dock's keyboard search. Key input is handled by the
// dock surface (this popup never holds keyboard focus); the card only mirrors
// the query and reports pointer picks.
Rectangle {
  id: root
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  property string query: ""
  readonly property string mode: DockSearch.mode(root.query)
  property bool filePending: false
  property bool fileFailed: false
  property var results: []
  property int currentIndex: 0
  property real maxHeight: 520
  readonly property bool containsPointer: hover.hovered
  readonly property real rowHeight: 50
  signal activated(int index, bool newInstance)
  signal highlighted(int index)

  width: 480
  // header (12 + 40) + divider (3) + list or empty row (+ 12 margins) + footer (22 + 20)
  height: Math.min(root.maxHeight, 55
    + (root.results.length > 0 ? list.contentHeight : root.rowHeight) + 12
    + 42)
  radius: 14
  color: Util.alpha(Commons.Color.background, 0.98)
  border.color: Util.alpha(Commons.Color.foreground, 0.2)
  border.width: 1
  clip: true

  HoverHandler {
    id: hover
    property point lastScenePosition: Qt.point(-1, -1)

    onPointChanged: {
      // Scrolling can move a different row under a stationary pointer.
      var scenePosition = point.scenePosition
      if (!hovered || scenePosition === lastScenePosition) return
      lastScenePosition = scenePosition

      if (!list.visible || !list.contains(list.mapFromItem(root, point.position))) return
      var position = list.contentItem.mapFromItem(root, point.position)
      var index = list.indexAt(position.x, position.y)
      if (index >= 0 && index !== root.currentIndex) root.highlighted(index)
    }
  }

  // Keep clicks on the card's empty space from reaching the overlay's
  // click-outside-to-close area underneath.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
  }

  function iconUrl(raw) {
    var str = String(raw || "").trim()
    if (!str) return Quickshell.iconPath("application-x-executable", true)
    if (str.indexOf("file://") === 0 || str.indexOf("image://") === 0) return str
    if (str.charAt(0) === "/") return "file://" + str
    return Quickshell.iconPath(str, "application-x-executable")
  }

  RowLayout {
    id: header
    anchors { top: parent.top; left: parent.left; right: parent.right }
    anchors.margins: 12
    height: 40
    spacing: 10

    Text {
      text: root.mode === "files" ? "󰉋" : root.mode === "calc" ? "󰃬" : "󰍉"
      color: Commons.Color.accent
      font.family: Style.font.family
      font.pixelSize: 18
    }

    Item {
      Layout.fillWidth: true
      Layout.fillHeight: true

      Text {
        id: queryLabel
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, parent.width - 4)
        text: root.query.length > 0 ? root.query : strings.t("search.hint")
        textFormat: Text.PlainText
        elide: Text.ElideLeft
        color: root.query.length > 0 ? Commons.Color.foreground : Util.alpha(Commons.Color.foreground, 0.45)
        font.family: Style.font.family
        font.pixelSize: Style.font.title
      }

      // Caret: the real TextInput lives on the dock surface, which owns focus.
      Rectangle {
        x: root.query.length > 0 ? queryLabel.width + 1 : 0
        anchors.verticalCenter: parent.verticalCenter
        width: 2
        height: queryLabel.font.pixelSize + 4
        color: Commons.Color.accent
        SequentialAnimation on opacity {
          loops: Animation.Infinite
          running: root.visible
          NumberAnimation { to: 1; duration: 0 }
          PauseAnimation { duration: 530 }
          NumberAnimation { to: 0; duration: 0 }
          PauseAnimation { duration: 530 }
        }
      }
    }
  }

  Rectangle {
    id: divider
    anchors { top: header.bottom; left: parent.left; right: parent.right }
    anchors.topMargin: 2
    height: 1
    color: Util.alpha(Commons.Color.foreground, 0.12)
  }

  ListView {
    id: list
    anchors { top: divider.bottom; left: parent.left; right: parent.right; bottom: footer.top }
    anchors.margins: 6
    visible: root.results.length > 0
    clip: true
    interactive: contentHeight > height
    model: root.results
    currentIndex: root.currentIndex
    spacing: 2
    highlightMoveDuration: 0
    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

    delegate: Rectangle {
      id: row
      required property var modelData
      required property int index
      readonly property bool selected: row.index === root.currentIndex
      width: ListView.view.width
      height: root.rowHeight
      radius: 9
      color: row.selected ? Util.alpha(Commons.Color.accent, 0.22) : "transparent"

      RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 12
        spacing: 12

        Image {
          Layout.preferredWidth: 30
          Layout.preferredHeight: 30
          sourceSize: Qt.size(60, 60)
          source: root.iconUrl(row.modelData.icon)
          fillMode: Image.PreserveAspectFit
          asynchronous: true
          smooth: true
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: 1

          Text {
            Layout.fillWidth: true
            text: String(row.modelData.name || "")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
          }
          Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: String(row.modelData.subtitle || "")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Util.alpha(Commons.Color.foreground, 0.6)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        Text {
          text: row.modelData.kind === "window"
            ? (row.modelData.active ? "Focused" : "Running")
            : row.modelData.kind === "calc" ? strings.t("calc.copy")
            : row.modelData.kind === "app" ? "Pinned" : "Open"
          textFormat: Text.PlainText
          color: row.modelData.kind === "window" ? Commons.Color.accent : Util.alpha(Commons.Color.foreground, 0.5)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: function(mouse) {
          root.activated(row.index, mouse.button === Qt.MiddleButton
            || (mouse.modifiers & Qt.ShiftModifier) !== 0)
        }
      }
    }
  }

  Rectangle {
    id: emptyRow
    anchors { top: divider.bottom; left: parent.left; right: parent.right }
    anchors.margins: 6
    visible: root.results.length === 0
    height: root.rowHeight
    radius: 9
    color: Util.alpha(Commons.Color.accent, 0.22)

    Text {
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.leftMargin: 14
      anchors.right: parent.right
      anchors.rightMargin: 14
      elide: Text.ElideRight
      text: root.mode === "calc"
        ? strings.t(root.query.slice(1).trim() ? "calc.invalid" : "calc.example")
        : root.mode === "files"
          ? strings.t(!root.query.slice(1).trim() ? "files.hint" : root.filePending
            ? "files.pending" : root.fileFailed ? "files.failed" : "files.none")
          : "No match. Enter opens the app launcher."
      textFormat: Text.PlainText
      color: Util.alpha(Commons.Color.foreground, 0.7)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      enabled: root.mode === "apps"
      onClicked: root.activated(-1, false)
    }
  }

  Text {
    id: footer
    anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
    anchors.margins: 10
    height: 22
    verticalAlignment: Text.AlignVCenter
    horizontalAlignment: Text.AlignHCenter
    text: root.mode === "calc" ? strings.t("calc.keys")
      : root.mode === "files" ? strings.t("files.keys")
      : "↵ open  ⇧↵ new  ↑↓/Tab select  "
      + (root.query.length === 0 ? "Del/⌫" : "Del") + " close window  Esc dismiss"
    textFormat: Text.PlainText
    color: Util.alpha(Commons.Color.foreground, 0.45)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }
}
