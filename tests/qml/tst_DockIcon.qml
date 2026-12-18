import QtQuick
import QtTest
import "../.." as Dock

TestCase {
  id: testCase
  name: "DockIcon"
  when: windowShown
  visible: true
  width: 200
  height: 200

  Component { id: itemComponent; Dock.DockItem { reduceMotion: true } }

  function square(size) {
    return { icon: String(Qt.resolvedUrl("../fixtures/icon-" + size + ".svg")) }
  }

  function init() {
    failOnWarning(/TypeError|invalid context|ReferenceError/)
  }

  function test_scaleTracksArtwork() {
    const item = createTemporaryObject(itemComponent, testCase)
    verify(item)
    const image = findChild(item, "dockIcon")
    verify(image)
    for (const size of [48, 64, 48]) {
      item.itemData = square(size)
      tryCompare(image, "status", Image.Ready)
      tryCompare(image, "scale", 60 / size)
    }
  }

  function test_rapidChangesKeepLastSource() {
    const item = createTemporaryObject(itemComponent, testCase, { itemData: square(48) })
    const image = findChild(item, "dockIcon")
    tryCompare(image, "scale", 1.25)
    for (let i = 0; i < 21; ++i)
      item.itemData = square(i % 2 ? 48 : 64)
    tryCompare(image, "scale", 60 / 64)
    // A delayed callback or retry for the previous URL must not win.
    wait(550)
    compare(image.scale, 60 / 64)
  }

  function test_readyIconDoesNotReuseOtherArtworkScale() {
    const item = createTemporaryObject(itemComponent, testCase, { itemData: square(48) })
    const image = findChild(item, "dockIcon")
    tryCompare(image, "scale", 1.25)
    // Switch to a cached image synchronously, before any queued work runs.
    image.asynchronous = false
    item.itemData = square(64)
    compare(image.status, Image.Ready)
    verify(image.scale !== 1.25)
    tryCompare(image, "scale", 60 / 64)
  }

  function test_removeWhileLoading() {
    for (let i = 0; i < 20; ++i) {
      const items = []
      for (let j = 0; j < 10; ++j)
        items.push(itemComponent.createObject(testCase, { itemData: square(48) }))
      wait(5)
      for (const item of items) item.destroy()
    }
    wait(50)
  }
}
