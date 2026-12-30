import QtQuick
import QtTest
import "../.." as Dock

TestCase {
  id: testCase
  name: "DockSearchCard"
  when: windowShown
  visible: true
  width: 600
  height: 600

  Component {
    id: searchComponent
    Dock.DockSearchCard {
      anchors.bottom: parent.bottom
      focus: true
      Keys.onUpPressed: currentIndex = (currentIndex + results.length - 1) % results.length
      onHighlighted: function(index) { currentIndex = index }
    }
  }
  SignalSpy { id: activationSpy; signalName: "activated" }

  function results(count) {
    return Array.from({ length: count }, function(_, index) {
      return { name: "App " + index, kind: "window" }
    })
  }

  function test_keyboardSelectionSurvivesRefresh() {
    var card = createTemporaryObject(searchComponent, testCase, { results: results(4) })
    verify(card)
    waitForRendering(card)
    card.forceActiveFocus()
    mouseMove(card, 50, 137)
    tryCompare(card, "currentIndex", 1)

    keyClick(Qt.Key_Up)
    compare(card.currentIndex, 0)
    var image = grabImage(card)
    compare(image.pixel(240, 137), image.pixel(240, 189))
    verify(image.pixel(240, 85).toString() !== image.pixel(240, 137).toString())

    card.results = results(4)
    wait(350)
    compare(card.currentIndex, 0)

    mouseMove(card, 50, 189)
    tryCompare(card, "currentIndex", 2)

    activationSpy.target = card
    mouseClick(card, 50, 189)
    compare(activationSpy.count, 1)
    compare(activationSpy.signalArguments[0][0], 2)
  }

  function test_keyboardSelectionSurvivesScrolling() {
    var card = createTemporaryObject(searchComponent, testCase, { results: results(9), maxHeight: 240 })
    verify(card)
    waitForRendering(card)
    card.forceActiveFocus()
    mouseMove(card, 50, 85)
    tryCompare(card, "currentIndex", 0)

    keyClick(Qt.Key_Up)
    wait(350)
    compare(card.currentIndex, 8)

    mouseMove(card, 50, 137)
    tryCompare(card, "currentIndex", 7)
  }

  function test_prefixModes() {
    var card = createTemporaryObject(searchComponent, testCase)
    verify(card)
    activationSpy.target = card
    activationSpy.clear()
    for (var prefix of ["/", "="]) {
      card.query = prefix
      compare(card.mode, prefix === "/" ? "files" : "calc")
      waitForRendering(card)
      mouseClick(card, 50, 85)
      compare(activationSpy.count, 0)
    }
    card.query = ""
    compare(card.mode, "apps")
    mouseClick(card, 50, 85)
    compare(activationSpy.count, 1)
  }
}
