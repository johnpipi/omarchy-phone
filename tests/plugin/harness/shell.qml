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
    // ---- states ----
    [300, function() { make("phone-nophone") }],
    [1200, function() { shot("popup-nophone") }],
    [300, function() { make("phone-down") }],
    [1200, function() { shot("popup-down") }],
    [300, function() { make("phone-incoming") }],
    [1200, function() { shot("popup-incoming") }],
    [300, function() { make("phone-active") }],
    [1200, function() { shot("popup-active") }],
    [300, function() { make("phone-waiting") }],
    [1200, function() { shot("popup-waiting") }],
    [300, function() { make("phone-markup") }],
    [1200, function() { shot("popup-markup") }],
    [300, function() { make("phone-favfail") }],
    [1200, function() { widget.refreshFavorites() }],
    [900, function() { log("favfail error=" + widget.favoritesError + " loaded=" + widget.favoritesLoaded); shot("popup-favorites-error") }],
    [300, function() { make("phone-favhang") }],
    [1200, function() { widget.refreshFavorites(); widget.refreshFavorites() }],
    [5800, function() { log("favhang error=" + widget.favoritesError + " running-after-timeout=" + widget.favoritesParts) }],
    [300, function() { widget.refreshFavorites(); log("refresh after timeout started=" + root.widget.favoritesParts) }],
    [600, function() {}],

    // ---- keyboard: real key events through the window, then handleKey ----
    [300, function() { make("phone-edit") }],
    [1200, function() {
      widget.refreshFavorites()
      panelItem.forceActiveFocus()
      log("panel activeFocus=" + panelItem.activeFocus + " window active=" + win.active)
      tc.keyClick(Qt.Key_8); tc.keyClick("0"); tc.keyClick(Qt.Key_1, Qt.KeypadModifier)
      log("after synthesized keys dialed='" + widget.dialed + "'")
    }],
    [400, function() {
      widget.dialed = ""
      var r = []
      r.push(typeFake(Qt.Key_Plus, "+", Qt.ShiftModifier))
      r.push(typeFake(Qt.Key_1, "1"))
      r.push(typeFake(Qt.Key_8, "8", Qt.KeypadModifier))          // numpad, Num Lock on
      r.push(typeFake(Qt.Key_Insert, "", Qt.KeypadModifier))      // numpad 0, Num Lock off
      r.push(typeFake(Qt.Key_End, "", Qt.KeypadModifier))         // numpad 1, Num Lock off
      r.push(typeFake(Qt.Key_5, "5"))
      r.push(typeFake(Qt.Key_A, "a"))                              // ignored
      r.push(typeFake(Qt.Key_5, "5", Qt.ControlModifier))          // ignored
      r.push(typeFake(Qt.Key_End, ""))                             // plain End: ignored
      r.push(typeFake(Qt.Key_9, "9")); r.push(typeFake(Qt.Key_9, "9"))
      r.push(typeFake(Qt.Key_Backspace, ""))
      log("fake keys accepted=" + JSON.stringify(r) + " dialed='" + widget.dialed + "'")
    }],
    [600, function() { shot("popup-typed") }],

    // ---- add to favorites ----
    [300, function() {
      widget.startNamingFavorite()
    }],
    [400, function() {
      log("naming=" + widget.namingFavorite + " nameField focused=" + !panelItem.activeFocus)
      // digits while naming go to the field, not the display
      var before = widget.dialed
      typeFake(Qt.Key_7, "7")
      log("dialed unchanged while naming: " + (widget.dialed === before))
      shot("popup-naming")
      log("empty name accepted=" + widget.addFavorite("   ") + " err=" + widget.errorText)
      widget.addFavorite("-x")
    }],
    [900, function() {
      log("after add naming=" + widget.namingFavorite + " dialed='" + widget.dialed + "' favs=" + JSON.stringify(widget.favorites))
      shot("popup-already-favorite")
    }],
    [600, function() {
      widget.dialed = "123"; widget.startNamingFavorite(); widget.addFavorite("--json")
    }],
    [900, function() { widget.dialed = "456"; widget.startNamingFavorite(); widget.addFavorite("<b>bold</b>") }],
    [900, function() { widget.dialed = "789"; widget.startNamingFavorite(); widget.cancelNamingFavorite(); log("cancel keeps dialed='" + widget.dialed + "' naming=" + widget.namingFavorite) }],
    [400, function() {
      log("favorites now=" + JSON.stringify(widget.favorites))
      var idx = -1
      for (var i = 0; i < widget.favorites.length; i++) if (widget.favorites[i].name === "--json") idx = i
      widget.removeFavorite(idx)
    }],
    [900, function() { log("after remove=" + JSON.stringify(widget.favorites)); shot("popup-idle-favorites") }],

    // ---- double dial ----
    [300, function() { make("phone-idle") }],
    [1200, function() { widget.refreshFavorites() }],
    [800, function() {
      widget.dialFavorite(0); widget.dialFavorite(0)          // double click
      widget.dialed = "5551234"; widget.dialTyped()           // Call right after
      log("double dial: dialed kept='" + widget.dialed + "'")
    }],
    [800, function() { log("dial done: dialed='" + widget.dialed + "'"); widget.dialed = "5551234"; widget.dialTyped() }],
    [800, function() { log("successful typed dial clears: dialed='" + widget.dialed + "'") }],

    // ---- failed dial keeps the number ----
    [300, function() { make("phone-faildial") }],
    [1200, function() { widget.dialed = "8015550100"; widget.dialTyped() }],
    [900, function() { log("failed dial: dialed='" + widget.dialed + "' err=" + widget.errorText) }],

    // ---- queue: hangup jumps, stale answer dropped ----
    [300, function() { make("phone-slowactive") }],
    [1200, function() {
      widget.sendTones("1"); widget.sendTones("2"); widget.sendTones("3"); widget.hangup(); widget.hangup()
      log("queue after hangup=" + JSON.stringify(widget.actionQueue) + " running=" + JSON.stringify(widget.runningArgs))
    }],
    [2500, function() { make("phone-slowincoming") }],
    [1200, function() {
      // Answer queued behind a slow decline, then the call stops ringing.
      widget.runAction(["tones", "9"])   // dropped: no active call
      widget.decline(); widget.answer()
      widget.phoneStatus = { service: true, phones: widget.phoneStatus.phones, calls: [] }
      log("ringing now=" + widget.ringing)
    }],
    [1500, function() { log("HARNESS_DONE"); Qt.quit() }]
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
