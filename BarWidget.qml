import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PhoneModel.js" as Model

// Phone widget: shows the state of a Bluetooth-connected phone and opens a
// dial pad with favorites. All telephony goes through the `phone` CLI, always
// run with an argument array (never through a shell); every argument list is
// checked by Model.validAction, and every number against ^\+?[0-9*#]{1,31}$.
BarWidget {
  id: root
  moduleName: "johnpipi.omarchy-phone"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // The CLI. Resolved through the shell's PATH, which includes ~/.local/bin;
  // point it at a stub to test without touching the real phone.
  property string phoneCommand: "phone"
  // Off, nothing is watched; used to look at a state set by hand.
  property bool watchEnabled: true
  // Show who the call is with beside the glyph on a horizontal bar.
  property bool showCallerInBar: true

  // Last status object from `phone watch --json` (Model.parseStatus form),
  // null until the first one arrives or after the watcher dies.
  property var phoneStatus: null
  property var favorites: []
  property bool favoritesLoaded: false
  property string favoritesError: ""
  property string dialed: ""
  property string tonesSent: ""
  property string errorText: ""
  property bool popupOpen: false
  // The name entry for adding the typed number to favorites is showing.
  property bool namingFavorite: false

  // Panel lifecycle, the shape the bar's popout coordinator and
  // findPanelWidget expect on a widget root.
  readonly property bool opened: popupOpen
  function open() { popupOpen = true }
  function close() { popupOpen = false }
  function toggle() { popupOpen = !popupOpen }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- derived state ------------------------------------------------------

  readonly property bool serviceUp: !!phoneStatus && phoneStatus.service === true
  readonly property bool connected: serviceUp && phoneStatus.phones.length > 0
  readonly property var calls: phoneStatus ? phoneStatus.calls : []
  readonly property var incomingCall: Model.firstCallIn(calls, ["incoming", "waiting"])
  readonly property var currentCall: Model.firstCallIn(calls, ["active", "dialing", "alerting", "held"])
  readonly property bool ringing: incomingCall !== null
  readonly property bool inCall: currentCall !== null
  readonly property bool callActive: inCall && currentCall.state === "active"

  readonly property string dialedNumber: Model.dialable(dialed)
  readonly property var dialedFavorite: favoriteFor(dialedNumber)

  function favoriteFor(number) {
    if (!number) return null
    for (var i = 0; i < favorites.length; i++)
      if (Model.sameNumber(favorites[i].dial, number)) return favorites[i]
    return null
  }

  function callerOf(call) {
    if (!call) return ""
    return call.name || Model.formatNumber(call.number) || strings.t("caller.unknown")
  }

  function stateLabel(call) {
    return call ? strings.t("state." + call.state) : ""
  }

  readonly property string glyph: !connected ? "\u{F0DEF}"          // md-phone_off
    : ringing ? "\u{F11AB}"                                         // md-phone_ring
    : !inCall ? "\u{F03F2}"                                         // md-phone
    : currentCall.state === "held" ? "\u{F03FC}"                    // md-phone_paused
    : currentCall.state === "active" ? "\u{F03F6}"                  // md-phone_in_talk
    : "\u{F03FB}"                                                   // md-phone_outgoing

  readonly property string barCaller: ringing ? callerOf(incomingCall) : inCall ? callerOf(currentCall) : ""

  readonly property string tooltip: !serviceUp ? strings.t("tooltip.serviceDown")
    : !connected ? strings.t("tooltip.noPhone")
    : ringing ? strings.t("tooltip.incoming").arg(Model.ellipsize(callerOf(incomingCall), 40))
    : inCall ? Model.fill(strings.t("tooltip.call"), stateLabel(currentCall), Model.ellipsize(callerOf(currentCall), 40))
    : strings.t("tooltip.idle")

  // When the incoming call now showing started ringing, so Enter can't
  // answer a call that appeared just as a key was pressed.
  property string ringingPath: ""
  property real ringingSince: 0
  onIncomingCallChanged: {
    var path = incomingCall ? incomingCall.path : ""
    if (path !== ringingPath) { ringingPath = path; ringingSince = Date.now() }
  }

  onInCallChanged: {
    if (inCall) {
      // The call we placed has turned up: whatever is in the display (the
      // number, digits typed while it dialed) has done its job.
      if (dialGuardUntil > 0 || dialPending()) {
        dialed = ""
        if (actionRunner.busy && actionRunner.args[0] === "dial") placedCallPath = currentCall.path
      }
      dialGuardUntil = 0
      noCallCheck.stop()
    } else {
      tonesSent = ""
      dialed = ""
    }
  }
  onConnectedChanged: if (!connected) dialed = ""
  onNamingFavoriteChanged: replacePrompt = null
  onPopupOpenChanged: {
    if (popupOpen) refreshFavorites()
    else namingFavorite = false
  }
  onPhoneStatusChanged: { pumpUrgent(); pumpActions() }

  // The calls in the status right now, read straight from it: inside a
  // change handler the bound `calls` may not have caught up yet.
  function liveCalls() { return phoneStatus ? phoneStatus.calls : [] }

  // ---- input --------------------------------------------------------------

  function pressKey(key) {
    var k = String(key)
    if (k.length !== 1 || "0123456789*#+".indexOf(k) === -1) return
    // During a call the name entry is set aside (its text kept) and the
    // pad sends tones.
    if (inCall) {
      if (k !== "+") sendTones(k)
      return
    }
    if (namingFavorite) return
    if (!connected || ringing) return
    // + only starts a number.
    if (k === "+" && dialed !== "") return
    if (dialed.length < Model.MAX_DIGITS) dialed += k
  }

  function backspace() {
    if (namingFavorite || inCall) return
    if (dialed.length > 0) dialed = dialed.slice(0, -1)
  }

  // Enter on the pad (the name field handles its own). Answers only a lone
  // ringing call, with nothing typed and no name being entered, that has
  // been showing for a second; with digits in the display while a call
  // rings it does nothing, since dialing is refused then and answering
  // isn't what the typing was for. With a call going it does nothing:
  // answering a waiting call is button-only.
  function enterPressed() {
    if (ringing) {
      if (!inCall && dialed === "" && !namingFavorite && Date.now() - ringingSince >= 1000)
        answer(incomingCall)
      return
    }
    if (inCall || namingFavorite) return
    dialTyped()
  }

  // ---- actions ------------------------------------------------------------

  function showError(text) {
    errorText = Model.capString(String(text || ""), Model.MAX_ERROR)
    if (errorText) errorTimer.restart()
  }

  // From the moment a dial is queued until its call is seen, or for five
  // seconds after it last made progress, no second dial is accepted.
  property real dialGuardUntil: 0
  // For the dial now running: the path of the call it placed, once seen,
  // and whether that call (or anything, while it ran) was hung up. Reset
  // when each dial starts, so a dial after a hang up reports its failure.
  property string placedCallPath: ""
  property bool placedCallHungUp: false

  // A dial that succeeded but whose call never showed up says so after
  // five seconds, rather than Call presses being quietly ignored. Checked
  // without the dial guard, which expires at the same moment.
  Timer {
    id: noCallCheck
    interval: 5000
    onTriggered: if (!root.inCall && root.connected && !root.dialRunningOrQueued()) root.showError(strings.t("error.noCall"))
  }

  function dialRunningOrQueued() {
    if (actionRunner.busy && actionRunner.args[0] === "dial") return true
    for (var i = 0; i < actionQueue.length; i++) if (actionQueue[i][0] === "dial") return true
    return false
  }

  function dialPending() {
    return dialRunningOrQueued() || (!inCall && Date.now() < dialGuardUntil)
  }

  function dial(number) {
    var n = Model.dialable(typeof number === "string" ? number : "")
    if (!n) { showError(strings.t("error.invalidNumber")); return false }
    if (!connected || inCall || ringing || dialPending()) return false
    if (!runAction(["dial", n])) return false
    dialGuardUntil = Date.now() + 5000
    return true
  }

  // The typed digits stay in the display until the dial succeeds (or the
  // call shows up), so a failed dial can be retried.
  function dialTyped() {
    if (namingFavorite) return
    dial(dialed)
  }

  function dialFavorite(index) {
    var fav = favorites[index]
    if (!fav) return
    // The dialable form was computed when the file was read; check it again
    // here so nothing that bypassed parsing can reach the command.
    if (!Model.isDialable(fav.dial)) { showError(strings.t("error.invalidNumber")); return }
    dial(fav.dial)
  }

  function sendTones(digits) {
    var d = String(digits || "")
    if (!Model.isTones(d)) { showError(strings.t("error.invalidNumber")); return }
    if (!callActive) return
    tonesSent = Model.truncateCodePoints((tonesSent + d).slice(-Model.MAX_DIGITS), Model.MAX_DIGITS)
    runAction(["tones", d])
  }

  // Call actions name the call the user was looking at, so a late press
  // can't land on a different one: --call PATH, and for answer and decline
  // the number it was ringing from (--expect-number=VALUE).
  function isRingingCall(call) { return !!call && (call.state === "incoming" || call.state === "waiting") }

  function ringingArgs(verb, call) {
    var args = [verb, "--call", call.path]
    var expect = Model.expectNumberArg(call)
    if (expect !== null) args.push(expect)
    return args
  }

  function answer(call) {
    if (!isRingingCall(call)) return false
    return runAction(ringingArgs("answer", call))
  }

  function decline(call) {
    if (!isRingingCall(call)) return false
    return runUrgent(ringingArgs("decline", call), Model.dialable(call.number))
  }

  // `phone hangup --call` takes --expect-number (per `phone hangup --help`);
  // sent when the call shows a number, left out when it has none yet.
  property bool hangupExpectsNumber: true

  // A held call can't be hung up while another call is waiting: the CLI
  // refuses, and the way forward is to answer or decline the waiting one.
  readonly property bool hangupBlocked: inCall && currentCall.state === "held"
    && incomingCall !== null && incomingCall.state === "waiting"

  function hangup(call) {
    if (!call || isRingingCall(call)) return false
    if (hangupBlocked && call.path === currentCall.path) return false
    var args = ["hangup", "--call", call.path]
    var expect = hangupExpectsNumber ? Model.expectNumberArg(call) : null
    if (expect !== null) args.push(expect)
    // Hanging up while a dial runs (its call, or the one it is placing)
    // means that dial's failure is expected.
    if ((actionRunner.busy && actionRunner.args[0] === "dial") || (placedCallPath !== "" && call.path === placedCallPath))
      placedCallHungUp = true
    return runUrgent(args, Model.dialable(call.number))
  }

  // Whether a call action still has its call, in the state it expects.
  // The number the call had when the action was asked for travels with it
  // (in its --expect-number, or alongside for a queued hang up / decline);
  // a call whose number has since changed to a different one is another
  // call. A number arriving for a call that had none is the same call.
  function callStillThere(args, expected) {
    var call = Model.findCall(liveCalls(), args[2])
    if (!call) return false
    if ((args[0] === "hangup") === isRingingCall(call)) return false
    var number = expected !== undefined && expected !== "" ? expected : Model.expectedNumber(args[3])
    return !Model.numberChanged(number, call)
  }

  // ---- favorites editing ----

  // The add-favorite form (name and number fields) is open. It needs no
  // phone, only no call: a call sets it aside with its fields kept.
  // `namingFavorite` is that flag; the field values live in the panel.
  //
  // Set when the name typed matches an existing favorite (ignoring case,
  // as the CLI does, which would replace it):
  // { name, number, existingName, existingNumber }.
  property var replacePrompt: null

  function startNamingFavorite() {
    if (inCall || ringing) return
    errorText = ""
    namingFavorite = true
  }

  function cancelNamingFavorite() { namingFavorite = false; errorText = "" }

  // Saves the form. The number is free-form ("(801) 555-0100") and is
  // normalised the way the pad's number is, then must be dialable. A
  // number that is already a favorite is refused, naming the favorite;
  // a name already taken asks before replacing. Returns whether it ran.
  function addFavorite(name, rawNumber, replace) {
    var clean = Model.favoriteName(name)
    if (clean === "") { showError(strings.t("error.emptyName")); return false }
    var raw = typeof rawNumber === "string" ? rawNumber : ""
    // Too long to be a number someone meant: refused, never cut down.
    var number = raw.length <= 40 ? Model.dialable(raw) : ""
    if (!Model.isDialable(number)) { showError(strings.t("error.favoriteNumber")); return false }
    var key = Model.favoriteKey(clean)
    for (var j = 0; j < favorites.length; j++) {
      if (Model.sameNumber(favorites[j].dial, number) && favorites[j].key !== key) {
        showError(strings.t("favorites.already").arg(favorites[j].name || favorites[j].number))
        return false
      }
    }
    if (replace !== true) {
      for (var i = 0; i < favorites.length; i++) {
        if (favorites[i].key === key) {
          replacePrompt = { name: clean, number: number, existingName: favorites[i].name, existingNumber: favorites[i].number }
          errorText = ""
          return false
        }
      }
    }
    replacePrompt = null
    errorText = ""
    return runAction(["favorites", "add", "--", clean, number])
  }

  function confirmReplace() {
    if (!replacePrompt) return
    addFavorite(replacePrompt.name, replacePrompt.number, true)
  }

  function cancelReplace() { replacePrompt = null }

  function removeFavorite(index) {
    var fav = favorites[index]
    if (!fav || fav.removeName === "") return false
    return runAction(["favorites", "remove", "--", fav.removeName])
  }

  // ---- action queue ----
  //
  // One command at a time, in order, so a burst of tones arrives in order.
  // A repeat of the action just before it is dropped (tones excepted, since
  // 5 then 5 is a real sequence), and each action is checked again when it
  // reaches the front, dropped if there's nothing left for it to do.
  property var actionQueue: []

  function runAction(args) {
    if (!Model.validAction(args, liveCalls())) return false
    if (args[0] !== "tones") {
      var neighbour = actionQueue.length > 0 ? actionQueue[actionQueue.length - 1]
        : (actionRunner.busy ? actionRunner.args : null)
      if (neighbour && Model.sameArgs(neighbour, args)) return true
    }
    if (actionQueue.length >= 16) { showError(strings.t("error.busy")); return false }
    actionQueue = actionQueue.concat([args])
    pumpActions()
    return true
  }

  function stillWanted(args) {
    switch (args[0]) {
    case "answer": return callStillThere(args)
    case "tones": return callActive
    case "dial": return connected && !inCall && !ringing
    default: return true
    }
  }

  function pumpActions() {
    while (!actionRunner.busy && actionQueue.length > 0) {
      var next = actionQueue[0]
      // An answer waits while the watcher restarts rather than being dropped.
      if (next[0] === "answer" && phoneStatus === null) return
      actionQueue = actionQueue.slice(1)
      if (!stillWanted(next) || !Model.validAction(next, liveCalls())) continue
      if (next[0] === "dial") { placedCallPath = ""; placedCallHungUp = false }
      actionRunner.run(next)
    }
  }

  function actionFinished(args, ok, message) {
    var verb = args[0]
    if (verb === "dial") {
      // A dial that fails because its call was hung up while it waited on
      // the phone isn't an error the user needs to see.
      var hungUp = placedCallHungUp
      placedCallHungUp = false
      if (ok) {
        if (dialed === args[1]) dialed = ""
        if (!inCall) {
          dialGuardUntil = Date.now() + 5000
          noCallCheck.restart()
        }
      } else {
        dialGuardUntil = 0
        if (hungUp) {
          if (dialed === args[1]) dialed = ""
          pumpActions()
          return
        }
      }
    } else if (verb === "favorites") {
      if (ok && args[1] === "add") { namingFavorite = false; errorText = "" }
      refreshFavorites()
    }
    if (!ok) showError(message)
    pumpActions()
  }

  // ---- hang up and decline ----
  //
  // On their own process, so they never wait behind a slow command (a dial
  // still waiting on the phone). One per call in flight or waiting; each
  // is checked against the current status before it runs, and waits while
  // the watcher restarts rather than being dropped.
  property var urgentQueue: []

  function runUrgent(args, expected) {
    if (!Model.validAction(args, liveCalls())) return false
    if (urgentRunner.busy && urgentRunner.args[2] === args[2]) return true
    for (var i = 0; i < urgentQueue.length; i++) if (urgentQueue[i].args[2] === args[2]) return true
    // Ending the call makes any tones still waiting pointless.
    if (args[0] === "hangup") actionQueue = actionQueue.filter(function(a) { return a[0] !== "tones" })
    urgentQueue = urgentQueue.concat([{ args: args, expected: expected || "" }])
    pumpUrgent()
    return true
  }

  function pumpUrgent() {
    while (!urgentRunner.busy && urgentQueue.length > 0) {
      if (phoneStatus === null) return
      var next = urgentQueue[0]
      urgentQueue = urgentQueue.slice(1)
      if (!callStillThere(next.args, next.expected) || !Model.validAction(next.args, liveCalls())) continue
      urgentRunner.run(next.args)
    }
  }

  function commandMessage(args, exitCode, stderrLine, missing) {
    if (missing) return strings.t("error.notFound").arg(Model.capString(root.phoneCommand, 80))
    return stderrLine || Model.fill(strings.t("error.failed"), args[0] || "", String(exitCode))
  }

  // Runs one `phone` command at a time and reports how it went. A binary
  // that can't be found never starts and never exits; the start check
  // notices that.
  component CommandRunner: Item {
    id: runner
    property string program: "phone"
    property var args: []
    property bool busy: false
    property bool started: false
    property string stderrLine: ""
    signal finished(var args, int exitCode, string stderrLine, bool missing)

    function run(argv) {
      args = argv
      stderrLine = ""
      started = false
      busy = true
      proc.command = [runner.program].concat(argv)
      proc.running = true
      startCheck.restart()
    }

    Process {
      id: proc
      running: false
      onStarted: runner.started = true
      stderr: SplitParser {
        onRead: function(line) {
          if (runner.stderrLine === "") runner.stderrLine = Model.firstErrorLine(line)
        }
      }
      onExited: function(exitCode) {
        startCheck.stop()
        var a = runner.args
        // Let the last stderr line land before reading it.
        Qt.callLater(function() {
          runner.busy = false
          runner.finished(a, exitCode, runner.stderrLine, false)
        })
      }
    }

    Timer {
      id: startCheck
      interval: 1500
      onTriggered: {
        if (runner.started || proc.running) return
        runner.busy = false
        runner.finished(runner.args, -1, "", true)
      }
    }
  }

  CommandRunner {
    id: actionRunner
    objectName: "actionRunner"
    program: root.phoneCommand
    onFinished: function(args, exitCode, stderrLine, missing) {
      root.actionFinished(args, exitCode === 0 && !missing, root.commandMessage(args, exitCode, stderrLine, missing))
    }
  }

  CommandRunner {
    id: urgentRunner
    objectName: "urgentRunner"
    program: root.phoneCommand
    onFinished: function(args, exitCode, stderrLine, missing) {
      if (exitCode !== 0 || missing) root.showError(root.commandMessage(args, exitCode, stderrLine, missing))
      root.pumpUrgent()
    }
  }

  Timer {
    id: errorTimer
    // A message on screen, not motion: a plain interval, so it still shows
    // with animations turned off.
    interval: 6000
    onTriggered: root.errorText = ""
  }

  // ---- favorites list -----------------------------------------------------

  property string favoritesStdout: ""
  property string favoritesStderr: ""
  property int favoritesExit: -1
  property int favoritesParts: 0
  property bool favoritesRefreshAgain: false

  function refreshFavorites() {
    if (favoritesTimeout.running) { favoritesRefreshAgain = true; return }
    favoritesRefreshAgain = false
    favoritesStdout = ""
    favoritesStderr = ""
    favoritesExit = -1
    favoritesParts = 0
    favoritesProc.command = [root.phoneCommand, "favorites", "--json"]
    favoritesProc.running = true
    favoritesTimeout.restart()
  }

  // Exit code and output arrive separately; act once both are in.
  function favoritesPart() {
    favoritesParts++
    if (favoritesParts < 2) return
    favoritesTimeout.stop()
    if (favoritesExit === 0) {
      favorites = Model.parseFavorites(favoritesStdout)
      favoritesError = ""
      favoritesLoaded = true
    } else {
      favoritesError = favoritesStderr
        || Model.fill(strings.t("error.failed"), "favorites", String(favoritesExit))
    }
    if (favoritesRefreshAgain) Qt.callLater(refreshFavorites)
  }

  // A hung or missing command can't block later refreshes.
  Timer {
    id: favoritesTimeout
    interval: 5000
    onTriggered: {
      var started = favoritesProc.running
      root.favoritesParts = 2
      favoritesProc.running = false
      root.favoritesError = started ? strings.t("error.favoritesTimeout")
        : strings.t("error.notFound").arg(Model.capString(root.phoneCommand, 80))
      // The next open of the panel tries again.
      root.favoritesRefreshAgain = false
    }
  }

  Process {
    id: favoritesProc
    running: false
    stdout: StdioCollector {
      id: favoritesOut
      waitForEnd: true
      onStreamFinished: {
        if (root.favoritesParts >= 2) return
        root.favoritesStdout = favoritesOut.text
        root.favoritesPart()
      }
    }
    stderr: SplitParser {
      onRead: function(line) {
        if (root.favoritesStderr === "") root.favoritesStderr = Model.firstErrorLine(line)
      }
    }
    onExited: function(exitCode) {
      if (root.favoritesParts >= 2) return
      root.favoritesExit = exitCode
      // Let stderr land first.
      Qt.callLater(root.favoritesPart)
    }
  }

  // ---- status watcher -----------------------------------------------------

  // One long-lived `phone watch --json`, read line by line. Whenever it exits
  // (or can't start: the CLI may not be installed, the telephony service may
  // restart) it is started again after a delay that doubles from 1s to 60s
  // with each quick failure; a run that lasted a minute resets the delay.
  property int watchFailures: 0
  property real watchStartedAt: 0
  property bool watchStarted: false

  function startWatch() {
    if (!root.watchEnabled || watchProc.running || restartTimer.running) return
    watchStarted = false
    watchStartedAt = Date.now()
    watchProc.command = [root.phoneCommand, "watch", "--json"]
    watchProc.running = true
    watchStartCheck.restart()
  }

  function scheduleWatchRestart() {
    if (!root.watchEnabled) return
    root.phoneStatus = null
    if (Date.now() - root.watchStartedAt >= 60000) root.watchFailures = 0
    else root.watchFailures = Math.min(root.watchFailures + 1, 7)
    restartTimer.interval = Math.min(60000, 1000 * Math.pow(2, Math.max(0, root.watchFailures - 1)))
    restartTimer.restart()
  }

  function restartWatch() {
    restartTimer.stop()
    watchStartCheck.stop()
    watchFailures = 0
    if (watchProc.running) {
      watchProc.running = false   // onExited schedules the next run
    } else {
      Qt.callLater(startWatch)
    }
  }

  function handleWatchLine(line) {
    var status = Model.parseStatus(line)
    if (status) phoneStatus = status
  }

  onPhoneCommandChanged: restartWatch()
  onWatchEnabledChanged: {
    if (watchEnabled) restartWatch()
    else { restartTimer.stop(); watchStartCheck.stop(); watchProc.running = false }
  }
  // Deferred so properties set right after creation (a stub command) apply
  // before the first run.
  Component.onCompleted: Qt.callLater(startWatch)

  Process {
    id: watchProc
    running: false
    onStarted: root.watchStarted = true
    stdout: SplitParser {
      onRead: function(line) { root.handleWatchLine(line) }
    }
    onExited: function(exitCode) {
      watchStartCheck.stop()
      root.scheduleWatchRestart()
    }
  }

  Timer {
    id: watchStartCheck
    interval: 1500
    onTriggered: if (!root.watchStarted && !watchProc.running) root.scheduleWatchRestart()
  }

  Timer {
    id: restartTimer
    // A retry delay, not motion: a plain interval.
    interval: 1000
    onTriggered: root.startWatch()
  }

  // ---- bar button ---------------------------------------------------------

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barCaller !== "" && root.showCallerInBar && !root.vertical
      ? root.glyph + "  " + Model.ellipsize(root.barCaller, 18)
      : root.glyph
    active: root.ringing || root.inCall
    dimmed: !root.connected
    tooltipText: root.tooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.toggle()
    }
  }

  // A layer-shell panel rather than a PopupCard: bar popups never get the
  // keyboard, and the dial pad takes typed digits.
  KeyboardPanel {
    id: panelWindow
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.popupOpen
    centerOnBar: false
    focusTarget: panel
    contentWidth: panelWindow.fittedContentWidth(Style.space(280))
    contentHeight: panelWindow.fittedContentHeight(panel.implicitHeight)

    PhonePanel {
      id: panel
      width: parent.width
      phone: root
      strings: strings
      foreground: root.bar ? root.bar.foreground : Commons.Color.popups.text
      fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
      shown: root.popupOpen
    }
  }
}
