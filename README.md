# omarchy-phone

Make and take calls on your phone from an Omarchy desktop. The phone stays in
your pocket; the computer acts as a Bluetooth hands-free headset, so call
audio goes through its speakers and microphone.

- **Bar widget:** a phone icon that shows the call state. Click it for a dial
  pad, favorites and call controls.
- **Notifications:** incoming calls show an Omarchy notification with Answer
  and Decline buttons.
- **`phone` command:** dial, answer and hang up from the terminal.

| Dial pad and favorites | Incoming call | On a call |
|---|---|---|
| ![Dial pad with favorites](docs/images/dial-pad.png) | ![Incoming call with Answer and Decline](docs/images/incoming-call.png) | ![On a call, with keypad tones](docs/images/on-call.png) |

The icon on the bar: ![Phone icon on the bar](docs/images/bar-icon.png)

## Requirements

- Omarchy with the Omarchy shell
- PipeWire 1.6 or newer with WirePlumber (for `org.pipewire.Telephony`)
- `python-dbus` and `python-gobject`
- `gum`, only for the interactive picker
- A phone paired and connected over Bluetooth (Omarchy's Bluetooth menu, or
  `bluetoothctl`)

## Install

    omarchy plugin add https://github.com/johnpipi/omarchy-phone.git
    ~/.config/omarchy/plugins/johnpipi.omarchy-phone/install.sh --enable

The first command adds the widget. The second installs the `phone` command
and the notification service, which the widget needs, and puts the widget on
the bar.

Check that it works:

    phone status

To update:

    omarchy plugin update johnpipi.omarchy-phone
    systemctl --user restart phone-monitor.service

## Usage

    phone                              pick a favorite, recent or contact
    phone dial <number|name>           dial a number, favorite or contact
    phone answer                       answer the ringing call
    phone decline                      reject the ringing call
    phone hangup                       end the current call
    phone tones <digits>               send keypad tones during a call
    phone status                       show the connected phone and calls
    phone favorites add <name> <number>
    phone favorites remove <name>

Run `phone --help` for the rest.

Optional key for the dial pad, in `~/.config/hypr/bindings.lua`:

    o.bind("SUPER + ALT + P", "Phone", { panel = "johnpipi.omarchy-phone" })

Favorites and contacts live in `~/.config/phone/`. Contacts are optional: drop
in a `contacts.vcf` (for example an iCloud export) to dial by name. Nothing is
read from the phone or sent anywhere.

## Uninstall

    systemctl --user disable --now phone-monitor.service
    ~/.config/omarchy/plugins/johnpipi.omarchy-phone/uninstall.sh
    omarchy plugin remove johnpipi.omarchy-phone

Your favorites and contacts are kept.

## Limits

- Tested with one iPhone. Other phones that support Bluetooth hands-free
  should work but haven't been tried.
- Call waiting and hold are untested on real hardware.
- One phone at a time.

## More

[docs/details.md](docs/details.md) covers pairing, every command option, the
widget and notifications in full, development setup, and running the tests.
