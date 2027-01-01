import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PhoneModel.js" as Model

// The panel's content: offline message, incoming call, call in progress,
// dial pad (digits, or DTMF tones during a call), add-to-favorites, and the
// favorites list. All state and actions live on `phone` (the bar widget).
Item {
  id: panel

  required property var phone
  required property var strings
  property color foreground: Commons.Color.popups.text
  property string fontFamily: Style.font.family
  property bool shown: false

  readonly property color dimForeground: Qt.darker(foreground, 1.5)
  readonly property bool offline: !phone.connected
  readonly property bool padVisible: phone.connected && (!phone.ringing || phone.inCall)
  readonly property bool tonesMode: phone.inCall
  readonly property bool favoritesVisible: phone.connected && !phone.ringing && !phone.inCall
  // The add-favorite star is there whenever no call is (a phone isn't
  // needed to add one); the form shows under the same condition.
  readonly property bool canAddFavorite: !phone.ringing && !phone.inCall
  readonly property bool formShown: phone.namingFavorite && canAddFavorite
  // The header's live line; PanelHero sets it in capitals. With a call
  // going it names that call's state, and the body names a waiting one.
  readonly property string heroMeta: phone.inCall ? phone.stateLabel(phone.currentCall)
    : phone.ringing ? strings.t("state." + phone.incomingCall.state)
    : formShown ? strings.t("hero.naming")
    : !phone.serviceUp ? strings.t("hero.serviceDown")
    : !phone.connected ? strings.t("hero.noPhone")
    : strings.t("hero.connected")
  // Index of the favorite whose remove button has been pressed once.
  property int armedRemove: -1
  // For the test harness.
  readonly property alias nameText: nameField.text
  readonly property alias numberText: numberField.text
  readonly property alias numberFieldItem: numberField
  readonly property bool nameFocused: nameField.activeFocus
  readonly property bool numberFocused: numberField.activeFocus

  implicitHeight: column.implicitHeight
  focus: true

  onShownChanged: {
    armedRemove = -1
    if (shown) Qt.callLater(function() { panel.forceActiveFocus() })
  }

  // The name field took the keyboard; give it back to the pad when it goes.
  Connections {
    target: panel.phone
    function onFavoritesChanged() { panel.armedRemove = -1 }
    function onNamingFavoriteChanged() {
      if (panel.phone.namingFavorite) {
        // A fresh form: the number starts as whatever the pad shows.
        nameField.text = ""
        numberField.text = panel.phone.dialed
        Qt.callLater(function() { nameField.forceActiveFocus() })
      } else {
        Qt.callLater(function() { if (panel.shown) panel.forceActiveFocus() })
      }
    }
  }

  // A call that rings while the form is open hides it but keeps both
  // fields; it comes back with the keyboard when the call goes.
  onFormShownChanged: {
    if (formShown)
      Qt.callLater(function() { nameField.forceActiveFocus() })
    else if (nameField.activeFocus || numberField.activeFocus)
      panel.forceActiveFocus()
  }

  function formKey(event) {
    if (event.key === Qt.Key_Escape) {
      if (phone.replacePrompt) phone.cancelReplace()
      else phone.cancelNamingFavorite()
      event.accepted = true
    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      // Replacing an existing favorite is button-only.
      if (!phone.replacePrompt) phone.addFavorite(nameField.text, numberField.text)
      event.accepted = true
    } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      if (nameField.activeFocus) numberField.forceActiveFocus()
      else nameField.forceActiveFocus()
      event.accepted = true
    }
  }

  // Numpad keys with Num Lock off arrive as navigation keys; map them back.
  readonly property var keypadKeys: ({
    [Qt.Key_Insert]: "0", [Qt.Key_End]: "1", [Qt.Key_Down]: "2", [Qt.Key_PageDown]: "3",
    [Qt.Key_Left]: "4", [Qt.Key_Clear]: "5", [Qt.Key_Right]: "6", [Qt.Key_Home]: "7",
    [Qt.Key_Up]: "8", [Qt.Key_PageUp]: "9"
  })

  // The character a key stands for on the pad, or "". Matches on the text
  // first, so the top row and a Num Lock keypad both work whatever the
  // KeypadModifier says.
  function padCharacter(event) {
    if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return ""
    var t = event.text
    if (t.length === 1 && "0123456789*#+".indexOf(t) !== -1) return t
    if (event.key >= Qt.Key_0 && event.key <= Qt.Key_9) return String(event.key - Qt.Key_0)
    if (event.key === Qt.Key_Asterisk) return "*"
    if (event.key === Qt.Key_NumberSign) return "#"
    if (event.key === Qt.Key_Plus) return "+"
    if ((event.modifiers & Qt.KeypadModifier) && keypadKeys[event.key] !== undefined) return keypadKeys[event.key]
    return ""
  }

  // Exposed for the test harness.
  function handleKey(event) {
    if (nameField.activeFocus || numberField.activeFocus) return
    if (event.key === Qt.Key_Escape) {
      if (panel.armedRemove !== -1) panel.armedRemove = -1
      else phone.close()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) {
      phone.backspace(); event.accepted = true; return
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      phone.enterPressed()
      event.accepted = true
      return
    }
    var c = padCharacter(event)
    if (c !== "") {
      phone.pressKey(c)
      event.accepted = true
    }
  }

  Keys.onPressed: function(event) { panel.handleKey(event) }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: panel.foreground
    font.family: panel.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  Column {
    id: column
    width: parent.width
    spacing: Style.space(12)

    // ---- header: phone glyph, title, live state, add-to-favorites ----
    PanelHero {
      id: hero
      width: parent.width
      title: panel.strings.t("hero.title")
      meta: panel.heroMeta
      foreground: panel.foreground
      fontFamily: panel.fontFamily

      iconComponent: Component {
        Text {
          textFormat: Text.PlainText
          text: panel.phone.glyph
          color: panel.foreground
          font.family: panel.fontFamily
          font.pixelSize: Style.font.display
        }
      }

      trailingControl: Component {
        HeroButton {
          visible: panel.canAddFavorite
          fontFamily: panel.fontFamily
          readonly property bool naming: panel.phone.namingFavorite
          glyph: naming ? "\u{F0156}" : "\u{F1563}"   // md-close / md-star_plus
          tooltip: panel.strings.t(naming ? "favorites.cancel" : "favorites.addTooltip")
          onClicked: naming ? panel.phone.cancelNamingFavorite() : panel.phone.startNamingFavorite()
        }
      }
    }

    PanelSeparator { foreground: panel.foreground }

    // ---- offline ----
    Column {
      width: parent.width
      spacing: Style.space(4)
      visible: panel.offline

      PlainText {
        width: parent.width
        text: panel.strings.t(panel.phone.serviceUp ? "offline.body" : "offline.serviceBody")
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
      }
    }

    // ---- incoming call ----
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: panel.phone.connected && panel.phone.ringing

      // The header names the state of a lone ringing call; with a call
      // going the header names that one, so the waiting call says so here.
      PlainText {
        width: parent.width
        visible: panel.phone.inCall
        text: panel.strings.t("state." + (panel.phone.incomingCall ? panel.phone.incomingCall.state : "incoming"))
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
      }
      PlainText {
        width: parent.width
        text: panel.phone.callerOf(panel.phone.incomingCall)
        font.pixelSize: Style.font.heading
        font.bold: true
      }
      PlainText {
        width: parent.width
        visible: !!panel.phone.incomingCall && panel.phone.incomingCall.name !== "" && panel.phone.incomingCall.number !== ""
        text: panel.phone.incomingCall ? Model.formatNumber(panel.phone.incomingCall.number) : ""
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
      }
      Row {
        spacing: Style.space(8)
        Button {
          iconText: "\u{F03F2}"
          text: panel.strings.t("call.answer")
          foreground: panel.foreground
          fontFamily: panel.fontFamily
          bordered: true
          onClicked: panel.phone.answer(panel.phone.incomingCall)
        }
        Button {
          iconText: "\u{F03F5}"
          text: panel.strings.t("call.decline")
          foreground: panel.foreground
          fontFamily: panel.fontFamily
          bordered: true
          onClicked: panel.phone.decline(panel.phone.incomingCall)
        }
      }
    }

    // ---- call in progress ----
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: panel.phone.connected && panel.phone.inCall

      PlainText {
        width: parent.width
        text: panel.phone.callerOf(panel.phone.currentCall)
        font.pixelSize: Style.font.heading
        font.bold: true
      }
      PlainText {
        width: parent.width
        visible: !!panel.phone.currentCall && panel.phone.currentCall.name !== "" && panel.phone.currentCall.number !== ""
        text: panel.phone.currentCall ? Model.formatNumber(panel.phone.currentCall.number) : ""
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
      }
      Button {
        iconText: "\u{F03F5}"
        text: panel.strings.t("call.hangup")
        foreground: panel.foreground
        fontFamily: panel.fontFamily
        bordered: true
        enabled: !panel.phone.hangupBlocked
        opacity: enabled ? 1 : 0.5
        onClicked: panel.phone.hangup(panel.phone.currentCall)
      }
      PlainText {
        width: parent.width
        visible: panel.phone.hangupBlocked
        text: panel.strings.t("call.hangupBlocked")
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
      }
    }

    // ---- display line ----
    BorderSurface {
      width: parent.width
      // Sized for digits, so the placeholder and the number are the same height.
      height: Math.round(Style.font.heading * 1.5) + Style.space(12)
      visible: panel.padVisible && !panel.formShown
      radius: Style.cornerRadius
      color: "transparent"
      borderSpec: Border.controlSpec("normal", panel.foreground, Commons.Color.accent)

      PlainText {
        id: displayText
        readonly property string value: panel.tonesMode ? panel.phone.tonesSent : panel.phone.dialed
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        horizontalAlignment: Text.AlignHCenter
        // Long numbers keep their last digits in view.
        elide: Text.ElideLeft
        text: value !== "" ? value
          : panel.strings.t(panel.tonesMode
            ? (panel.phone.callActive ? "dial.tonesPlaceholder"
              : panel.phone.currentCall && panel.phone.currentCall.state === "held" ? "dial.tonesHeld"
              : "dial.tonesWaiting")
            : "dial.placeholder")
        color: value !== "" ? panel.foreground : panel.dimForeground
        font.pixelSize: value !== "" ? Style.font.heading : Style.font.body
        // Digits read left to right in every language.
        LayoutMirroring.enabled: false
      }
    }

    // ---- add to favorites ----
    PlainText {
      width: parent.width
      visible: panel.favoritesVisible && !panel.formShown && !!panel.phone.dialedFavorite
      horizontalAlignment: Text.AlignHCenter
      text: "\u{F04CE}  " + panel.strings.t("favorites.already")
        .arg(panel.phone.dialedFavorite ? (panel.phone.dialedFavorite.name || panel.phone.dialedFavorite.number) : "")
      color: panel.dimForeground
      font.pixelSize: Style.font.bodySmall
    }

    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: panel.formShown

      PlainText {
        width: parent.width
        text: panel.strings.t("favorites.formName")
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
      }
      TextField {
        id: nameField
        width: parent.width
        maximumLength: Model.MAX_FAVORITE_NAME
        onTextChanged: if (panel.phone.replacePrompt) panel.phone.cancelReplace()
        placeholderText: panel.strings.t("favorites.namePlaceholder")
        foreground: panel.foreground
        font.family: panel.fontFamily
        Keys.onPressed: function(event) { panel.formKey(event) }
      }
      PlainText {
        width: parent.width
        text: panel.strings.t("favorites.formNumber")
        color: panel.dimForeground
        font.pixelSize: Style.font.bodySmall
      }
      // Free-form: spaces, dashes, parentheses, dots and a leading + are
      // fine (a pasted "(801) 555-0100"); Save normalises and checks it.
      TextField {
        id: numberField
        width: parent.width
        // Generous, so a long paste is refused on Save rather than cut
        // down into some other number.
        maximumLength: 64
        inputMethodHints: Qt.ImhDialableCharactersOnly
        onTextChanged: if (panel.phone.replacePrompt) panel.phone.cancelReplace()
        placeholderText: panel.strings.t("favorites.numberPlaceholder")
        foreground: panel.foreground
        font.family: panel.fontFamily
        LayoutMirroring.enabled: false
        Keys.onPressed: function(event) { panel.formKey(event) }
      }
      // The name matches an existing favorite: ask before replacing it.
      PlainText {
        width: parent.width
        visible: !!panel.phone.replacePrompt
        text: panel.phone.replacePrompt
          ? Model.fill(panel.strings.t("favorites.exists"), panel.phone.replacePrompt.existingName,
            Model.formatNumber(panel.phone.replacePrompt.existingNumber))
          : ""
        color: Commons.Color.urgent
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
        maximumLineCount: 3
      }
      Row {
        spacing: Style.space(8)
        visible: !!panel.phone.replacePrompt
        Button {
          text: panel.strings.t("favorites.replace")
          foreground: Commons.Color.urgent
          fontFamily: panel.fontFamily
          bordered: true
          onClicked: panel.phone.confirmReplace()
        }
        Button {
          text: panel.strings.t("favorites.cancel")
          foreground: panel.foreground
          fontFamily: panel.fontFamily
          bordered: true
          onClicked: panel.phone.cancelReplace()
        }
      }
      Row {
        spacing: Style.space(8)
        visible: !panel.phone.replacePrompt
        Button {
          iconText: "\u{F04CE}"
          text: panel.strings.t("favorites.save")
          foreground: panel.foreground
          fontFamily: panel.fontFamily
          bordered: true
          onClicked: panel.phone.addFavorite(nameField.text, numberField.text)
        }
        Button {
          text: panel.strings.t("favorites.cancel")
          foreground: panel.foreground
          fontFamily: panel.fontFamily
          bordered: true
          onClicked: panel.phone.cancelNamingFavorite()
        }
      }
    }

    // ---- dial pad ----
    Grid {
      id: pad
      // Naming a favorite takes the pad's place, except during a call,
      // when the pad is needed for tones and the name waits.
      visible: panel.padVisible && !panel.formShown
      columns: 3
      spacing: Style.space(6)
      anchors.horizontalCenter: parent.horizontalCenter
      // A phone keypad keeps its layout in every language.
      LayoutMirroring.enabled: false
      LayoutMirroring.childrenInherit: true
      readonly property real keyWidth: Math.floor((column.width - spacing * 2) / 3)

      Repeater {
        model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
        Button {
          required property string modelData
          width: pad.keyWidth
          text: modelData
          foreground: panel.foreground
          fontFamily: panel.fontFamily
          fontSize: Style.font.title
          bordered: true
          enabled: !panel.tonesMode || panel.phone.callActive
          opacity: enabled ? 1 : 0.5
          // Right-click on 0 types +, as a long press does on a phone.
          tooltipText: modelData === "0" && !panel.tonesMode ? panel.strings.t("dial.plusHint") : ""
          onClicked: panel.phone.pressKey(modelData)
          onRightClicked: if (modelData === "0" && !panel.tonesMode) panel.phone.pressKey("+")
        }
      }

      // Bottom row: + | Call | backspace when dialing; hidden while in a call.
      Button {
        visible: !panel.tonesMode
        width: pad.keyWidth
        text: "+"
        foreground: panel.foreground
        fontFamily: panel.fontFamily
        fontSize: Style.font.title
        bordered: true
        onClicked: panel.phone.pressKey("+")
      }
      Button {
        visible: !panel.tonesMode
        width: pad.keyWidth
        iconText: "\u{F03F2}"
        text: panel.strings.t("dial.call")
        foreground: panel.foreground
        fontFamily: panel.fontFamily
        bordered: true
        selected: panel.phone.dialedNumber !== ""
        enabled: panel.phone.dialedNumber !== ""
        opacity: enabled ? 1 : 0.5
        onClicked: panel.phone.dialTyped()
      }
      Button {
        visible: !panel.tonesMode
        width: pad.keyWidth
        iconText: "\u{F006E}"
        tooltipText: panel.strings.t("dial.backspace")
        foreground: panel.foreground
        fontFamily: panel.fontFamily
        bordered: true
        enabled: panel.phone.dialed !== ""
        opacity: enabled ? 1 : 0.5
        onClicked: panel.phone.backspace()
        onRightClicked: panel.phone.dialed = ""
      }
    }

    // ---- error line ----
    PlainText {
      width: parent.width
      visible: panel.phone.errorText !== ""
      text: panel.phone.errorText
      color: Commons.Color.urgent
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
      maximumLineCount: 3
    }

    // ---- favorites ----
    PanelSeparator {
      visible: panel.favoritesVisible
      foreground: panel.foreground
    }

    PanelSectionHeader {
      visible: panel.favoritesVisible
      text: panel.strings.t("favorites.title")
      foreground: panel.foreground
      fontFamily: panel.fontFamily
    }

    PlainText {
      width: parent.width
      visible: panel.favoritesVisible && panel.phone.favoritesError !== ""
      text: panel.strings.t("favorites.loadFailed").arg(panel.phone.favoritesError)
      color: Commons.Color.urgent
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
      maximumLineCount: 3
    }

    PlainText {
      width: parent.width
      visible: panel.favoritesVisible && panel.phone.favoritesError === ""
        && panel.phone.favoritesLoaded && panel.phone.favorites.length === 0
      text: panel.strings.t("favorites.empty")
      color: panel.dimForeground
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
    }

    Column {
      id: favList
      width: parent.width
      spacing: Style.space(2)
      visible: panel.favoritesVisible && panel.phone.favorites.length > 0

      Repeater {
        model: panel.phone.favorites.slice(0, Model.MAX_FAVORITES)

        Row {
          id: favRow
          required property var modelData
          required property int index
          readonly property bool usable: Model.isDialable(modelData.dial)
          readonly property bool armed: panel.armedRemove === index
          width: favList.width
          spacing: Style.space(4)

          Button {
            id: favButton
            width: favRow.width - (removeButton.visible ? removeButton.width + favRow.spacing : 0)
            leftAlign: true
            foreground: panel.foreground
            fontFamily: panel.fontFamily
            opacity: favRow.usable ? 1 : 0.5
            implicitHeight: favInner.implicitHeight + Style.space(10)
            tooltipText: favRow.usable ? "" : panel.strings.t("favorites.invalid")
            onClicked: { panel.armedRemove = -1; panel.phone.dialFavorite(favRow.index) }

            Row {
              id: favInner
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(8)

              // The number keeps its width (up to most of the row) and the
              // name elides into what's left.
              PlainText {
                id: favName
                width: Math.max(0, parent.width - favNumber.width - parent.spacing)
                text: favRow.modelData.name || Model.formatNumber(favRow.modelData.number)
                anchors.verticalCenter: parent.verticalCenter
              }
              PlainText {
                id: favNumber
                width: Math.min(implicitWidth, parent.width * 0.65)
                horizontalAlignment: Text.AlignRight
                text: favRow.modelData.name ? Model.formatNumber(favRow.modelData.number) : ""
                color: panel.dimForeground
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
                LayoutMirroring.enabled: false
              }
            }
          }

          // Two presses to remove: the first arms it (it turns red and says
          // so), the second within a few seconds removes.
          Button {
            id: removeButton
            visible: favRow.modelData.removeName !== ""
            height: favButton.height
            iconText: "\u{F0A7A}"   // md-trash_can_outline
            text: favRow.armed ? panel.strings.t("favorites.remove") : ""
            foreground: favRow.armed ? Commons.Color.urgent : panel.dimForeground
            fontFamily: panel.fontFamily
            iconSize: Style.font.body
            tooltipText: favRow.armed ? "" : panel.strings.t("favorites.removeHint")
            onClicked: {
              if (favRow.armed) {
                panel.armedRemove = -1
                panel.phone.removeFavorite(favRow.index)
              } else {
                panel.armedRemove = favRow.index
                disarmTimer.restart()
              }
            }
          }
        }
      }
    }
  }

  Timer {
    id: disarmTimer
    // How long a pressed remove button waits for its second press.
    interval: 4000
    onTriggered: panel.armedRemove = -1
  }
}
