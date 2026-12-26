import QtQuick
import QtTest
import "@PLUGIN@/PhoneModel.js" as Model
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

  function at(t) { return "+" + (Date.now() - root.t0) + "ms" }
  property real t0: 0
  property var savedX: null

  function statusWith(calls) { return { service: true, phones: widget.phoneStatus.phones, calls: calls } }
  function st(label) { log(label + ": naming=" + widget.namingFavorite + " name='" + panelItem.nameText + "' number='" + panelItem.numberText + "' dialed='" + widget.dialed + "' err='" + widget.errorText + "'") }

  property var steps: [
    // A. star with an empty display
    [300, function() { make("phone-edit") }],
    [1200, function() { widget.refreshFavorites(); log("A canAddFavorite=" + panelItem.canAddFavorite + " dialed='" + widget.dialed + "'") }],
    [600, function() { shot("r5-star-empty") }],
    // B. form with no number
    [300, function() { widget.startNamingFavorite() }],
    [300, function() { st("B empty form"); log("B name focused=" + panelItem.nameFocused); shot("r5-form-empty") }],
    [300, function() { widget.cancelNamingFavorite() }],
    // C. prefilled from the pad, and the pad restored after Cancel
    [300, function() { var d = "8015550100"; for (var i = 0; i < d.length; i++) widget.pressKey(d[i]); widget.startNamingFavorite() }],
    [300, function() { st("C prefilled"); shot("r5-form-prefilled") }],
    [300, function() { widget.cancelNamingFavorite(); st("C after cancel") }],
    // D/E. free-form numbers save normalised
    [300, function() { widget.startNamingFavorite() }],
    [300, function() { log("D accepted=" + widget.addFavorite("Paren", "(801) 555-0123")) }],
    [800, function() { st("D after save") }],
    [300, function() { widget.startNamingFavorite() }],
    [300, function() { log("E accepted=" + widget.addFavorite("Intl", "+1 801 555 0199")) }],
    [800, function() { st("E after save") }],
    // F. invalid numbers
    [300, function() { widget.startNamingFavorite() }],
    [300, function() {
      var bad = ["abc", "", "1234567890123456789012345678901234567890", "12;rm"]
      var r = bad.map(function(n) { var ok = widget.addFavorite("Bad", n); return [n, ok, widget.errorText] })
      log("F invalid=" + JSON.stringify(r))
      log("F empty name=" + widget.addFavorite("  ", "8015550000") + " " + widget.errorText)
      widget.addFavorite("Bad", "12;rm")
    }],
    [300, function() { shot("r5-form-error") }],
    // G. duplicate number / duplicate name
    [300, function() { log("G dup number accepted=" + widget.addFavorite("Other", "+1 (801) 555-0100") + " err=" + widget.errorText) }],
    [300, function() { log("G dup name accepted=" + widget.addFavorite("MOM", "555 9999") + " prompt=" + JSON.stringify(widget.replacePrompt)) }],
    [300, function() { shot("r5-replace-prompt") }],
    [300, function() { widget.cancelReplace(); widget.cancelNamingFavorite(); st("G after cancel") }],

    // H. real key events: Tab order, Enter, Escape, paste
    [300, function() { widget.dialed = ""; widget.startNamingFavorite() }],
    [300, function() { tc.qtest_events.keyClickChar("A", Qt.NoModifier, -1); tc.qtest_events.keyClickChar("l", Qt.NoModifier, -1) }],
    [200, function() { tc.qtest_events.keyClick(Qt.Key_Tab, Qt.NoModifier, -1) }],
    [200, function() { log("H after Tab numberFocused=" + panelItem.numberFocused); tc.qtest_events.keyClickChar("5", Qt.NoModifier, -1); tc.qtest_events.keyClick(Qt.Key_5, Qt.KeypadModifier, -1); tc.qtest_events.keyClickChar("5", Qt.NoModifier, -1) }],
    [200, function() { tc.qtest_events.keyClick(Qt.Key_Backtab, Qt.ShiftModifier, -1) }],
    [200, function() { log("H after Shift+Tab nameFocused=" + panelItem.nameFocused); tc.qtest_events.keyClickChar("x", Qt.NoModifier, -1); tc.qtest_events.keyClickChar("7", Qt.NoModifier, -1) }],
    [300, function() { st("H typed"); tc.qtest_events.keyClick(Qt.Key_Enter, Qt.KeypadModifier, -1) }],
    [800, function() { st("H after Enter") }],
    [300, function() { widget.popupOpen = true; widget.startNamingFavorite() }],
    [300, function() {
      clipSrc.text = "(801) 555-0144"; clipSrc.selectAll(); clipSrc.copy()
      panelItem.numberFieldItem.forceActiveFocus()
      tc.qtest_events.keyClick(Qt.Key_V, Qt.ControlModifier, -1)
    }],
    [300, function() { st("H after paste"); tc.qtest_events.keyClick(Qt.Key_Escape, Qt.NoModifier, -1) }],
    [300, function() { st("H after Escape"); log("H popupOpen still=" + widget.popupOpen) }],

    // I. ringing while the form is open keeps both fields
    [300, function() { make("phone-lateincoming") }],
    [700, function() { widget.startNamingFavorite() }],
    [200, function() { tc.qtest_events.keyClickChar("R", Qt.NoModifier, -1); tc.qtest_events.keyClick(Qt.Key_Tab, Qt.NoModifier, -1); tc.qtest_events.keyClickChar("1", Qt.NoModifier, -1); tc.qtest_events.keyClickChar("2", Qt.NoModifier, -1) }],
    [2000, function() { log("I ringing=" + widget.ringing + " formShown=" + panelItem.formShown); st("I during ring"); widget.phoneStatus = statusWith([]) }],
    [400, function() { log("I after ring formShown=" + panelItem.formShown + " nameFocused=" + panelItem.nameFocused); st("I after ring") }],

    // J. number formatting in the Qt engine
    [300, function() {
      var inputs = ["8015550199", "+18015550199", "18015550199", "5550199", "+442079460958", "*67", "*678015550199", "911", "#31#8015550199", "", "801-555-0199", "(801) 555-0199", "12345678901234567890123456789012"]
      log("J " + JSON.stringify(inputs.map(function(x) { return [x, Model.formatNumber(x)] })))
    }],

    // K. formatted favorites, and a click dials the raw number
    [300, function() { make("phone-fmt") }],
    [1200, function() { widget.refreshFavorites() }],
    [800, function() { shot("r5-favorites-formatted"); widget.dialFavorite(0) }],
    [600, function() {}],

    // L. --expect-number carries the raw number
    [300, function() { make("phone-incoming") }],
    [1200, function() { log("L shown caller number='" + Model.formatNumber(widget.incomingCall.number) + "'"); shot("r5-incoming-formatted"); widget.answer(widget.incomingCall) }],
    [500, function() { make("phone-active") }],
    [1200, function() { widget.hangup(widget.currentCall) }],
    [600, function() {}],
    // offline: star and form without a phone
    [300, function() { make("phone-nophone-edit") }],
    [1200, function() { log("M offline canAddFavorite=" + panelItem.canAddFavorite); widget.startNamingFavorite() }],
    [300, function() { shot("r5-form-offline") }],
    [600, function() { log("HARNESS_DONE"); Qt.quit() }]
  ]

  function mainBusy() { return widget.actionQueue.length > 0 || mainArgs().length > 0 }
  function mainArgs() { return widget.dialPending !== undefined ? (widget.children ? runnerArgs("actionRunner") : []) : [] }
  function runnerArgs(name) { for (var i = 0; i < widget.data.length; i++) { var r = widget.data[i]; if (r && r.objectName === name) return r.busy ? r.args : [] } return [] }
  function urgentBusy() { return JSON.stringify(runnerArgs("urgentRunner")) }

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
    TextInput { id: clipSrc; visible: false }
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
