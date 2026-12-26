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

  property var names: ["nerd \udb80\udff2 glyph", "tag\udb40\udc41x", "music\ud834\udd73y", "nonchar\ufdd0z", "nonchar2\udbff\udfffq", "plane15 \udb80\udc00", "ok  name", "A\u00a0B", "zero\u200bwidth", "soft\u00adhyphen", "emoji \ud83d\ude00 ok", "#hash", "x\u202ey", "\ud83c\uddfa\ud83c\uddf8 flag", "lone \ud800 surrogate", "fff0\ufff0end", "e0001\udb40\udc01end", "Mom", "  Big   Bob "]
  property var pyNames: ["nerd glyph", "tag x", "music y", "nonchar z", "nonchar2 q", "plane15", "ok name", "A B", "zero width", "soft hyphen", "emoji \ud83d\ude00 ok", "", "x y", "\ud83c\uddfa\ud83c\uddf8 flag", "lone surrogate", "fff0 end", "e0001 end", "Mom", "Big Bob"]
  function statusWith(calls) { return { service: true, phones: widget.phoneStatus.phones, calls: calls } }

  property var steps: [
    // 1. answer before caller ID arrives
    [300, function() { make("phone-emptynum") }],
    [500, function() {
      log("1 ringing=" + JSON.stringify(widget.incomingCall))
      widget.runAction(["favorites", "add", "--", "Zed", "123"])   // slow: keeps the queue busy
      widget.answer(widget.incomingCall)
      log("1 queued=" + JSON.stringify(widget.actionQueue))
    }],
    [1200, function() { log("1 number now=" + widget.incomingCall.number) }],
    [1500, function() {}],

    // 2. hangup argv with and without a number, and with --expect-number on
    [300, function() { make("phone-active") }],
    [1200, function() { widget.hangup(widget.currentCall) }],
    [400, function() { widget.hangupExpectsNumber = false; widget.hangup(widget.currentCall) }],
    [400, function() { make("phone-activenonum") }],
    [1200, function() { widget.hangup(widget.currentCall) }],
    [400, function() {
      // a queued hangup whose call changes number during a watcher restart is dropped
      make("phone-slowactive")
    }],
    [1200, function() {
      var c = widget.currentCall
      widget.runUrgent(["decline", "--call", c.path], "")   // invalid on purpose: not ringing → refused by stale check
      widget.hangup(c)                                       // runs (slow 0.4 s)
      log("2 queue=" + JSON.stringify(widget.urgentQueue))
    }],
    [600, function() {}],
    // a hangup that waits through a watcher restart is dropped if its call
    // comes back with a different number
    [300, function() { make("phone-activeheld") }],
    [1200, function() {
      var a = widget.currentCall, b = widget.calls[1]
      widget.hangup(a); widget.hangup(b)            // A runs (slow 0.5 s), B waits
      root.savedX = widget.phoneStatus
      widget.phoneStatus = null
    }],
    [900, function() {
      var calls = root.savedX.calls.map(function(c) { return c.path.indexOf("callB") !== -1 ? Object.assign({}, c, { number: "+19995550000" }) : c })
      widget.phoneStatus = { service: true, phones: root.savedX.phones, calls: calls }
    }],
    [600, function() { log("2b urgent queue after restart=" + JSON.stringify(widget.urgentQueue)) }],

    // 3. held + waiting
    [300, function() { make("phone-heldwaiting") }],
    [1200, function() {
      log("3 hangupBlocked=" + widget.hangupBlocked + " hangup accepted=" + widget.hangup(widget.currentCall))
      shot("r4-heldwaiting")
      widget.answer(widget.incomingCall)
    }],
    [500, function() { widget.decline(widget.incomingCall) }],
    [600, function() {}],

    // 4. naming, then a call: the pad sends tones, the name waits
    [300, function() { make("phone-idle") }],
    [1200, function() { widget.dialed = "5550002"; widget.startNamingFavorite() }],
    [300, function() { tc.qtest_events.keyClickChar("Q", Qt.NoModifier, -1) }],
    [300, function() {
      widget.phoneStatus = statusWith([{ path: "/org/pipewire/Telephony/ag1/call9", phone: "/p", state: "active", number: "+18015550100", name: "Mom" }])
    }],
    [300, function() {
      tc.qtest_events.keyClick(Qt.Key_4, Qt.NoModifier, -1)
      widget.pressKey("2")
    }],
    [300, function() {
      log("4 inCall=" + widget.inCall + " naming=" + widget.namingFavorite + " name='" + panelItem.nameText + "' tonesSent=" + widget.tonesSent)
      shot("r4-naming-incall")
    }],
    [400, function() { widget.phoneStatus = statusWith([]) }],
    [300, function() { shot("r4-naming-after-call") }],
    [400, function() { log("4 after call: naming=" + widget.namingFavorite + " name='" + panelItem.nameText + "' dialed='" + widget.dialed + "'") }],

    // 5. hang up a call that is still dialing: no error
    [300, function() { make("phone-dialhang") }],
    [1200, function() { widget.dialed = "8015550123"; widget.dialTyped() }],
    [300, function() {
      widget.phoneStatus = statusWith([{ path: "/org/pipewire/Telephony/ag1/callD", phone: "/p", state: "dialing", number: "+18015550123", name: "" }])
    }],
    [200, function() { widget.hangup(widget.currentCall) }],
    [300, function() { widget.phoneStatus = statusWith([]) }],
    [2500, function() { log("5 after dial failed: err='" + widget.errorText + "' dialed='" + widget.dialed + "'") }],

    // 6. name cleaning in the Qt engine vs the CLI
    [300, function() {
      var diffs = []
      for (var i = 0; i < root.names.length; i++) {
        var w = Model.favoriteName(root.names[i])
        if (w !== root.pyNames[i]) diffs.push([root.names[i], w, root.pyNames[i]])
      }
      log("6 compared " + root.names.length + " names, differences=" + JSON.stringify(diffs))
    }],

    // 7. collision with favorite 25
    [300, function() { make("phone-many25") }],
    [1200, function() { widget.refreshFavorites() }],
    [800, function() {
      log("7 loaded=" + widget.favorites.length)
      widget.dialed = "5553333"; widget.startNamingFavorite()
    }],
    [300, function() { log("7 add 'friend 24' accepted=" + widget.addFavorite("friend 24") + " prompt=" + JSON.stringify(widget.replacePrompt)); widget.cancelReplace() }],

    // 8. call paths
    [300, function() {
      var calls = [{ path: "/a//b" }, { path: "/a/" }, { path: "/a/b" }]
      log("8 /a//b=" + Model.validAction(["hangup", "--call", "/a//b"], calls) + " /a/=" + Model.validAction(["hangup", "--call", "/a/"], calls)
        + " /a/b=" + Model.validAction(["hangup", "--call", "/a/b"], calls) + " expect-empty=" + Model.validAction(["answer", "--call", "/a/b", "--expect-number="], calls))
    }],

    // 9. dial exits 0 but no call shows up
    [300, function() { make("phone-idle") }],
    [1200, function() { widget.dialed = "8015550199"; widget.dialTyped() }],
    [5800, function() { log("9 err='" + widget.errorText + "'") }],
    [300, function() { log("HARNESS_DONE"); Qt.quit() }]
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
