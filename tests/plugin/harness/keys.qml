import QtQuick
import QtTest
import Quickshell
import qs.Commons
import qs.Commons as Commons

ShellRoot {
  id: root
  property var widget: null
  property var panelItem: null
  property int index: 0
  property string stub: "@STUB@"

  function log(msg) { console.log("HARNESS " + msg) }

  function make(cmd) {
    if (panelItem) { panelItem.destroy(); panelItem = null }
    if (widget) { widget.destroy(); widget = null }
    var c = Qt.createComponent("@PLUGIN@/BarWidget.qml")
    if (c.status !== Component.Ready) { log("ERROR " + c.errorString()); Qt.quit(); return }
    widget = c.createObject(barHost, { phoneCommand: stub + "/" + cmd })
    var pc = Qt.createComponent("@PLUGIN@/PhonePanel.qml")
    if (pc.status !== Component.Ready) { log("ERROR " + pc.errorString()); Qt.quit(); return }
    panelItem = pc.createObject(card, { phone: widget, strings: stringsProxy, width: 280, shown: true })
    panelItem.y = 14; panelItem.x = 14
  }

  Commons.Translations { id: stringsProxy; directory: "@PLUGIN@/i18n" }

  // A fake key event for handleKey, the same fields Keys.onPressed gets.
  function fake(key, text, mods) { return { key: key, text: text || "", modifiers: mods || 0, accepted: false } }
  function typeFake(key, text, mods) { var e = fake(key, text, mods); panelItem.handleKey(e); return e.accepted }

  property var steps: [
    [300, function() { make("phone-idle") }],
    [1500, function() {
      panelItem.forceActiveFocus()
      log("panel activeFocus=" + panelItem.activeFocus)
      log("keyClick 8 returned " + tc.qtest_events.keyClick(Qt.Key_8, Qt.NoModifier, -1))
      log("keyClickChar 0 returned " + tc.qtest_events.keyClickChar("0", Qt.NoModifier, -1))
      log("keypad 1 returned " + tc.qtest_events.keyClick(Qt.Key_1, Qt.KeypadModifier, -1))
      log("keypad * returned " + tc.qtest_events.keyClick(Qt.Key_Asterisk, Qt.KeypadModifier, -1))
      log("keypad Enter-less Backspace returned " + tc.qtest_events.keyClick(Qt.Key_Backspace, Qt.NoModifier, -1))
      Qt.callLater(function() { log("after synthesized keys (next tick) dialed='" + widget.dialed + "'") })
      tc.qtest_events.keyClick(Qt.Key_Enter, Qt.KeypadModifier, -1)
    }],
    [900, function() { log("after keypad Enter dialed='" + widget.dialed + "' panel focus=" + panelItem.activeFocus); widget.dialed = "5550000"; widget.startNamingFavorite() }],
    [500, function() {
      tc.qtest_events.keyClickChar("9", Qt.NoModifier, -1); tc.qtest_events.keyClickChar("x", Qt.NoModifier, -1)
    }],
    [400, function() {
      log("name field text='" + panelItem.nameText + "' naming=" + widget.namingFavorite + " panel focus=" + panelItem.activeFocus + " dialed='" + widget.dialed + "'")
      tc.qtest_events.keyClick(Qt.Key_Escape, Qt.NoModifier, -1)
    }],
    [10, function() {}],
    [300, function() { log("probe: naming=" + widget.namingFavorite + " panel focus=" + panelItem.activeFocus + " focusItem=" + win.contentItem.Window.activeFocusItem); panelItem.forceActiveFocus(); log("probe after force: " + panelItem.activeFocus) }],
    [400, function() { log("after Escape in field naming=" + widget.namingFavorite + " open-close untouched; panel focus=" + panelItem.activeFocus); widget.popupOpen = true; tc.qtest_events.keyClick(Qt.Key_Escape, Qt.NoModifier, -1); log("Escape on pad -> popupOpen=" + widget.popupOpen) }],
    [300, function() { log("later: popupOpen=" + widget.popupOpen) }],
    [500, function() { log("HARNESS_DONE"); Qt.quit() }]
  ]

  function shot(name) {
    var n = name
    card.grabToImage(function(result) {
      result.saveToFile("@OUT@/" + n + ".png")
      log("saved " + n)
    })
  }

  FloatingWindow {
    id: win
    implicitWidth: 340
    implicitHeight: 820
    color: Commons.Color.background
    Item { id: barHost; width: 200; height: Style.bar.sizeHorizontal; visible: false }
    Rectangle {
      id: card
      width: 308
      height: (root.panelItem ? root.panelItem.implicitHeight : 100) + 28
      color: Commons.Color.popups.background
      border.color: Commons.Color.popups.border
      border.width: 2
    }
    TestCase { id: tc; when: false; name: "keys" }
  }

  Timer {
    id: stepper
    interval: 100
    running: true
    onTriggered: {
      if (root.index >= root.steps.length) return
      var step = root.steps[root.index]
      root.index++
      try { step[1]() } catch (e) { root.log("STEP ERROR " + e) }
      if (root.index < root.steps.length) { interval = root.steps[root.index][0]; restart() }
    }
  }
}
