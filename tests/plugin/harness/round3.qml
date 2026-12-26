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

  property var steps: [
    // 1. double-click Hang up with active A + held B
    [300, function() { make("phone-activeheld") }],
    [1200, function() {
      shot("r3-activeheld")
      widget.hangup(widget.currentCall); widget.hangup(widget.currentCall)
      log("1 urgent queue=" + JSON.stringify(widget.urgentQueue))
    }],
    [1500, function() {}],

    // 2. answer for X dropped once Y replaces X
    [300, function() { make("phone-xtoy") }],
    [500, function() {
      root.savedX = widget.incomingCall
      log("2 ringing=" + JSON.stringify(widget.incomingCall))
      widget.runAction(["favorites", "add", "--", "Zed", "123"])   // slow: keeps the queue busy
      widget.answer(widget.incomingCall)
      log("2 queue=" + JSON.stringify(widget.actionQueue))
    }],
    [1500, function() {
      log("2 now ringing=" + (widget.incomingCall ? widget.incomingCall.path : "none"))
      log("2 late answer(X) accepted=" + widget.answer(root.savedX) + " late decline(X) accepted=" + widget.decline(root.savedX))
    }],
    [1500, function() {
      widget.decline(widget.incomingCall)
    }],
    [800, function() {}],

    // 3. hang up while a dial sleeps 10 s
    [300, function() { make("phone-dialslow") }],
    [1200, function() { root.t0 = Date.now(); widget.dialed = "8015550100"; widget.dialTyped() }],
    [600, function() {
      widget.phoneStatus = { service: true, phones: widget.phoneStatus.phones,
        calls: [{ path: "/org/pipewire/Telephony/ag1/callD", phone: "/p", state: "dialing", number: "+18015550100", name: "" }] }
      log("3 dialed after call appeared='" + widget.dialed + "' hangup issued at " + at())
      widget.hangup(widget.currentCall)
    }],
    [500, function() { log("3 urgent busy=" + urgentBusy() + " main busy(dial)=" + mainBusy()) }],

    // 4. Enter and ringing
    [300, function() { make("phone-lateincoming") }],
    [800, function() { widget.pressKey("5"); widget.pressKey("5") }],
    [1500, function() {
      log("4 ringing=" + widget.ringing + " dialed='" + widget.dialed + "'")
      widget.enterPressed()    // digits typed: nothing
      widget.dialed = ""
      widget.enterPressed()    // within 1 s of ringing: nothing
      log("4 queue after early Enters=" + JSON.stringify(widget.actionQueue) + " busy=" + mainBusy())
    }],
    [1300, function() { widget.enterPressed(); log("4 Enter after 1 s: queue/busy " + JSON.stringify(widget.actionQueue) + " " + JSON.stringify(mainArgs())) }],
    [600, function() {}],
    // naming survives a call that starts ringing
    [300, function() { make("phone-lateincoming") }],
    [800, function() { widget.dialed = "5550001"; widget.startNamingFavorite() }],
    [300, function() { tc.qtest_events.keyClickChar("Z", Qt.NoModifier, -1) }],
    [2000, function() {
      log("4b ringing=" + widget.ringing + " naming=" + widget.namingFavorite + " name='" + panelItem.nameText + "'")
      tc.qtest_events.keyClick(Qt.Key_Return, Qt.NoModifier, -1)
    }],
    [400, function() { log("4b Enter while naming+ringing: queue=" + JSON.stringify(widget.actionQueue) + " busy=" + mainBusy()); shot("r3-naming-ringing") }],

    // 5. add with a colliding name
    [300, function() { make("phone-edit") }],
    [1200, function() { widget.refreshFavorites() }],
    [600, function() {
      widget.dialed = "5551212"; widget.startNamingFavorite()
    }],
    [300, function() {
      log("5 add MOM accepted=" + widget.addFavorite("MOM") + " prompt=" + JSON.stringify(widget.replacePrompt))
    }],
    [300, function() { shot("r3-replace-prompt"); }],
    [300, function() { widget.cancelReplace(); log("5 after Cancel prompt=" + widget.replacePrompt + " busy=" + mainBusy()) }],
    [300, function() { widget.addFavorite("  mom "); widget.confirmReplace() }],
    [800, function() { log("5 favorites=" + JSON.stringify(widget.favorites)) }],

    // 6. case-duplicate names
    [300, function() { make("phone-dupes") }],
    [1200, function() { widget.refreshFavorites() }],
    [800, function() {
      log("6 removable=" + JSON.stringify(widget.favorites.map(function(f) { return [f.name, f.removeName] })) + " unicodeClasses=" + Model.UNICODE_CLASSES)
      log("6 cleaning: " + JSON.stringify([Model.favoriteName("A\u00a0B"), Model.favoriteName("zero\u200bwidth"), Model.favoriteName("soft\u00adhyphen"), Model.favoriteName("emoji \ud83d\ude00 ok"), Model.favoriteName("#hash")]))
      shot("r3-dupes")
    }],

    // 7. held hint, waiting header/body
    [300, function() { make("phone-held") }],
    [1200, function() { shot("r3-held") }],
    [300, function() { make("phone-waiting") }],
    [1200, function() { shot("r3-waiting") }],

    // 8. pending-dial guard after a quick successful dial
    [300, function() { make("phone-edit") }],
    [1200, function() { widget.refreshFavorites() }],
    [600, function() { widget.dialFavorite(0) }],
    [600, function() { log("8 second dial accepted=" + widget.dial("+18015550100") + " busy=" + mainBusy()) }],
    // 9. a queued hangup waits out a watcher restart
    [300, function() { make("phone-activeheld") }],
    [1200, function() {
      var a = widget.currentCall, b = widget.calls[1]
      widget.hangup(a); widget.hangup(b)
      root.savedX = widget.phoneStatus
      widget.phoneStatus = null
      log("9 status null; urgent queue=" + JSON.stringify(widget.urgentQueue))
    }],
    [1200, function() { log("9 after A finished, still queued=" + JSON.stringify(widget.urgentQueue)); widget.phoneStatus = root.savedX }],
    [900, function() { log("9 after status back queue=" + JSON.stringify(widget.urgentQueue)) }],
    [500, function() { log("HARNESS_DONE"); Qt.quit() }]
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
