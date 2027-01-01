# omarchy-phone

Make and take calls on your phone from an Omarchy (Hyprland) desktop. The phone
stays in your pocket; the computer acts as a Bluetooth hands-free headset
(HFP), so call audio goes through the computer's speakers and microphone.

It has three parts:

- `bin/phone`: a command-line tool to dial, answer, decline and hang up, send
  keypad tones, show status, and keep a list of favorites. With no arguments
  it opens an interactive picker.
- `systemd/phone-monitor.service`: a user service that runs `phone monitor`.
  When a call comes in it shows an Omarchy notification with Ignore / Answer /
  Decline buttons, and a "Missed call" notification if you don't pick up.
- `manifest.json`, `BarWidget.qml`, `PhonePanel.qml`, `PhoneModel.js` and
  `i18n/`: an Omarchy bar widget. It shows a phone icon that changes with the call state. Clicking it opens a dial pad with
  your favorites and call controls. The widget does everything by running the
  `phone` command.

All the telephony is done by PipeWire's built-in Bluetooth telephony service
(`org.pipewire.Telephony` on the session bus). This project only talks to that
service; it has no Bluetooth code of its own.

## Requirements

- Omarchy on Hyprland, with the Omarchy shell (bar, notifications,
  `omarchy-notification-send`).
- PipeWire 1.6 or newer, with WirePlumber providing the
  `org.pipewire.Telephony` D-Bus service (its Bluetooth HFP telephony
  support). You can check that the service is there with:

      busctl --user introspect org.pipewire.Telephony /org/pipewire/Telephony

- BlueZ, with a working Bluetooth adapter.
- `python-dbus` and `python-gobject` (the `phone` script is Python 3).
- `gum`, for the interactive picker only.

Developed with PipeWire 1.6.12, WirePlumber 0.5.19 and BlueZ 5.88 on Arch
Linux / Omarchy.

## Pairing the phone

Pair once, then connect whenever you want to use it (most phones reconnect
on their own afterwards).

1. On the phone, open the Bluetooth settings so it is discoverable.
2. On the computer:

       bluetoothctl
       power on
       scan on                        # wait for the phone to show up
       pair AA:BB:CC:DD:EE:FF         # your phone's address
       trust AA:BB:CC:DD:EE:FF
       connect AA:BB:CC:DD:EE:FF
       quit

   (Or use Omarchy's Bluetooth menu.)
3. Confirm the pairing code on both sides.
4. Check it:

       phone status

   should print `Phone AA:BB:CC:DD:EE:FF ...` and exit 0. If it says no phone
   is connected, reconnect with `bluetoothctl connect <address>`.

## Install

The repository is an Omarchy shell plugin with the command-line tool and the
service alongside. Add the plugin, then run `install.sh` from the folder it
was put in:

    omarchy plugin add https://github.com/johnpipi/omarchy-phone.git
    cd ~/.config/omarchy/plugins/johnpipi.omarchy-phone
    ./install.sh

`omarchy plugin add` clones the repository to that folder and can put the
widget on the bar. It does not install the CLI or the service, and the widget
needs the CLI, so `install.sh` is not optional. Run there, it links these two
into place, checks the folder with `omarchy plugin validate`, and copies
nothing:

| repository file                    | installed as                                           | how     |
|------------------------------------|--------------------------------------------------------|---------|
| `bin/phone`                        | `~/.local/bin/phone`                                   | symlink |
| `systemd/phone-monitor.service`    | `~/.config/systemd/user/phone-monitor.service`         | symlink |

Then run the follow-up steps it prints, or rerun with `--enable` to run them
for you:

    systemctl --user daemon-reload
    systemctl --user enable --now phone-monitor.service
    omarchy bar put johnpipi.omarchy-phone --section right

(The last one isn't needed if `omarchy plugin add` already put the widget on
the bar.) If you want a key to open the dial pad, add this line to
`~/.config/hypr/bindings.lua`:

    o.bind("SUPER + ALT + P", "Phone", { panel = "johnpipi.omarchy-phone" })

`~/.local/bin` must be on your `PATH` (it is on Omarchy), because the widget
runs `phone` from `PATH`. The service unit runs `%h/.local/bin/phone`. If you
install with a different `PREFIX`, adjust both.

To update, run `omarchy plugin update johnpipi.omarchy-phone`. The CLI and
the unit are links into the same folder, so they are updated with it; restart
the service afterwards with
`systemctl --user restart phone-monitor.service`.

### Development setup

To work on it, clone the repository somewhere else and run `install.sh` from
the clone:

    git clone https://github.com/johnpipi/omarchy-phone.git
    cd omarchy-phone
    ./install.sh

The CLI and the unit are linked as above, into the clone. The widget's own
files are copied to the plugins folder:

| repository file                                                              | installed in                                         | how     |
|------------------------------------------------------------------------------|------------------------------------------------------|---------|
| `manifest.json`, `BarWidget.qml`, `PhonePanel.qml`, `PhoneModel.js`, `i18n/` | `~/.config/omarchy/plugins/johnpipi.omarchy-phone`   | copy    |

Only those five are copied or compared; anything else in the clone is ignored.
The list is `PAYLOAD` in `lib/plugin_tool.py`: a new widget file at the top of
the repository has to be added there. New files inside `i18n/` don't.

They are copied rather than linked because Omarchy's plugin validator
(`omarchy plugin validate`) rejects a plugin folder that is a symlink. After
copying, `install.sh` runs that validator on the installed folder and fails
loudly if it doesn't pass.

If something already exists at one of those paths:

- **CLI or unit path:** a symlink pointing elsewhere is replaced. Anything
  else is left alone and `install.sh` exits non-zero. With `--force` the
  existing file is moved aside to `<name>.bak.<timestamp>` first.
- **Plugin folder** (development setup only):
  - identical to the repo copy: reported as up to date.
  - differs: refused, with a short list of the files that differ. With
    `--force` the folder is moved to `.johnpipi.omarchy-phone.bak.<timestamp>`
    and replaced. The leading dot stops the Omarchy shell from loading the
    backup as a second copy of the plugin.
  - a symlink into this repository (left by an older install): replaced by a
    copy.
  - a symlink pointing anywhere else: refused. With `--force` the link
    itself is removed (never what it points to; the message names the
    target) and a copy is installed.
  - a full copy of this project without `.git` that the `phone` or unit link
    points into: refused, and with `--force` handled like a git checkout.
  - a git checkout of its own (from `omarchy plugin add`): refused. Update it
    with `omarchy plugin update`, and run `install.sh` from inside it for the
    CLI and the service. With `--force` it is moved to a backup and replaced
    by a copy.

Junk files are not copied, in either direction, and don't make the folders
"differ" when deciding whether there is anything to do. That way a file open
in an editor in the installed folder doesn't make `install.sh` refuse.

- Junk means *files* matched by name: `*.pyc`, `*.pyo`, editor files
  (`*.swp`, `*.swo`, `*~`), `.DS_Store`, and dot-prefixed `.*.bak.*` /
  `.*.new.*`.
- Folders are never skipped because of their name. The one exception is a
  `__pycache__` folder that holds only `*.pyc` / `*.pyo` files.
- Empty folders count.

Junk is never lost: a folder that gets replaced is always moved to a backup
first, junk included.

The copy is staged in a hidden `.johnpipi.omarchy-phone.new.<pid>` folder
beside the target, validated, then swapped in. The backup path is printed
before the old folder is moved.

- **Locking:** copying and swapping happen under a lock
  (`.johnpipi.omarchy-phone.lock` beside the folder), so a second install,
  sync or uninstall started at the same time stops at once with a message.
- **Interruption:** Ctrl-C, `kill` or a closed terminal removes the staging
  folder. If the interruption lands between moving the old folder aside and
  moving the new one in, the old folder is put back. If moving the new copy
  in fails, the old folder is moved back and the script says so.
- **Leftovers:** only `kill -9` or a crash can leave a staging folder
  behind. The next install or sync removes it, if it has the exact
  `.johnpipi.omarchy-phone.new.<digits>` name and is more than an hour old.

`--dry-run` shows what would happen without changing anything.

`install.sh` honours `HOME` and `PREFIX` (default `$HOME/.local`), so you can
try it against a scratch directory: `HOME=$(mktemp -d) ./install.sh` (`sync-plugin.sh` and
`uninstall.sh` honour them too). More variables exist for testing; see
`lib/plugin.sh`:

- `OMARCHY_PHONE_VALIDATE`: the validator, as a shell command line run with
  `bash -c` (the folder is appended), or `skip`.
- `OMARCHY_PHONE_STATUS`: the command that prints `phone status --json`,
  also run with `bash -c`, or `skip`.
- `OMARCHY_PHONE_STAMP`: the timestamp used in backup names.

Quote paths containing spaces inside the two command lines.

## Uninstall

    systemctl --user disable --now phone-monitor.service
    cd ~/.config/omarchy/plugins/johnpipi.omarchy-phone
    ./uninstall.sh
    omarchy plugin remove johnpipi.omarchy-phone

In that order: `uninstall.sh` removes the `phone` and unit links but never
the folder it is in, and `omarchy plugin remove` then deletes the folder.

With the development setup, run `./uninstall.sh` from the clone instead. It
removes the installed copy too, so `omarchy plugin remove` isn't needed.

`uninstall.sh` removes:

- the `phone` and unit symlinks, but only if they point into this
  repository. Anything else at those paths is reported and left in place.
- the installed plugin folder, if it is a copy of the widget. A git checkout
  from `omarchy plugin add`, or a full copy of this project that the links
  point into, is left alone; run from another clone, `--force` moves
  it to a backup and removes the `phone` and unit links that point into it
  (disable the service first). Otherwise nothing is deleted unless it is proven
  identical to the widget files in the repo:
  - **exactly identical** (every file and folder, nothing ignored): deleted.
  - **identical apart from junk files** (for example vim's
    `.PhonePanel.qml.swp` recovery file, or `PhonePanel.qml~`): moved to
    `.johnpipi.omarchy-phone.bak.<timestamp>` in the plugins folder, and the
    extra files are listed.
  - **anything else** (edited in place, extra folders, or a part that can't
    be read): left alone, with the differences listed. With `--force` it is
    moved to the backup name instead. `./sync-plugin.sh --from-live` keeps
    the edits instead.

If the `phone` link or the plugin would be removed while `phone status --json`
shows a call, `uninstall.sh` removes nothing and exits 1. The widget's buttons
run `phone`, and removing the plugin unloads the widget mid-call. `--force`
overrides this, and `--dry-run` only reports it. Uninstall also takes the
lock, so it can't run in the middle of an install or sync.

While the real service is still enabled, `uninstall.sh` keeps the unit link,
because systemd can't disable a unit whose file is gone. It prints the
remaining manual steps:

- Remove the `johnpipi.omarchy-phone` entry from `.bar.layout` in
  `~/.config/omarchy/shell.json`, or from the bar settings.
- Delete the keybinding line, if you added it.

Your favorites, contacts and call history are kept.

## Developing

This describes the development setup, a clone outside the plugins folder. In
a folder installed with `omarchy plugin add` the widget's files are the live
ones, so there is nothing to sync and `sync-plugin.sh` only says so.

The CLI and the service unit are symlinked into the repository, so edits to
`bin/phone` or `systemd/phone-monitor.service` take effect immediately:

- The next `phone` command, and the next bar watcher the widget starts, use
  the new script.
- The running monitor keeps the old code until you run
  `systemctl --user restart phone-monitor.service`.
- Unit edits also need `systemctl --user daemon-reload`.

The bar widget is a copy, because Omarchy's validator rejects symlinked
plugin folders, so it has to be synced:

    ./sync-plugin.sh               # repo -> installed copy (the shell reloads the widget)
    ./sync-plugin.sh --from-live   # installed copy -> repo, after editing the widget in place;
                                   # then shows `git status --short` for it
    ./sync-plugin.sh --dry-run     # show what would change

Either direction:

- does nothing if both sides are already identical.
- lists the differing files, then moves what is being replaced to
  `.johnpipi.omarchy-phone.bak.<timestamp>` before copying: the whole folder
  on the installed side, only the replaced files and folders on the repo side
  (at the top of the repo, git-ignored).
- validates the result.
- refuses to run while `phone status --json` shows a call, because it
  reloads the widget mid-call. The call itself isn't affected, but the
  panel's view of it starts over. `--force` overrides this. With
  `--dry-run` it only reports that a real run would refuse, and exits 0.
- refuses if the installed folder is a git checkout, or a full copy of this
  project that the `phone` or unit link points into, with `--force` too,
  because replacing it would break those links. `./install.sh --force`
  moves the links, then backs the checkout up and replaces it.

`--from-live` writes to the top of the repository, and only ever replaces,
adds or removes widget files there; `.git`, `bin/`, `lib/`, `tests/` and the
rest are never touched. If it is interrupted or a move fails, what was
already replaced is put back. It also:

- refuses, naming them, if the top of the installed folder has anything that
  is not in `PAYLOAD` (junk files aside). Add the name there if it is a real
  widget file. `--force` doesn't override this.
- refuses, naming the files, if git tracks a widget file whose name matches a
  junk pattern, because the copy would silently drop it from the repo.
- lists the widget files and backups git ignores, so nothing lands there
  unnoticed.

To validate the repository directly, from its top folder:
`omarchy plugin validate .`

## The `phone` command

    phone                         interactive picker (gum): favorites, recents, contacts;
                                  type a number or a name and press Enter
    phone dial <number|name>      dial a number, or a favorite/contact by (part of) its name
    phone answer                  answer the ringing call; with a call waiting, puts the
                                  current call on hold and answers the new one
    phone decline                 reject the ringing (or waiting) call only; never touches
                                  a call you are on
    phone hangup                  end the current call: active > dialing > alerting > held.
                                  If the only call is ringing, declines it. Refuses when a
                                  held call and a waiting call are both present (answer or
                                  decline the waiting call first)
    phone hangup --all            end every call
    phone tones <digits>          send keypad tones (0-9 * #) during a call, e.g. for menus
    phone status [--json]         connected phone(s) and calls. Exit 0 if a phone is
                                  connected, 1 if not. --json always exits 0 when the
                                  session bus is reachable
    phone watch [--json]          print the status now and again on every change;
                                  --json prints one JSON object per line (used by the widget)
    phone monitor                 incoming-call notifications (what the service runs)
    phone favorites [--json]      list favorites
    phone favorites add <name> <number>
    phone favorites remove <name>

`answer`, `decline` and `hangup` also take:

- `--call PATH`: act on that call object only.
- `--expect-number=NUMBER`: with `--call`, refuse unless that call is still
  from that number. For `answer` and `decline`, it must also still be
  ringing. Use the `=` form; an empty value means a withheld number. The
  notification buttons and the widget use this so a stale button can't act on
  a different call.
- `--notify-errors`: also report a failure as a desktop notification.

Use `--` before arguments that start with a dash, e.g.
`phone favorites add -- "-Work-" 8015550100`.

Full `phone --help` output:

    usage: phone [-h] COMMAND ...

    Place and answer phone calls over Bluetooth (PipeWire telephony).

    positional arguments:
      COMMAND
        dial       dial a number, contact or favorite name
        answer     answer the ringing call (waiting: hold current and answer)
        decline    reject the ringing call only
        hangup     end the current call (active > dialing > alerting > held);
                   declines if the only call is ringing
        tones      send DTMF tones (phone menus)
        status     show connected phones and calls
        watch      print status now and on every change (long-running)
        monitor    incoming-call notifications (long-running)
        favorites  list/add/remove quick-dial favorites

    options:
      -h, --help   show this help message and exit

    With no command, starts the interactive picker (uses gum).

    Favorites: ~/.config/phone/favorites.tsv (name<TAB>number, file order).
    Contacts:  ~/.config/phone/contacts.vcf (vCard, e.g. iCloud export) and/or
               ~/.config/phone/contacts.tsv (name<TAB>number per line).
    Recents:   ~/.local/state/phone/recents.tsv

    Environment: PHONE_BUS_NAME, PHONE_ROOT_PATH, PHONE_CONFIG_DIR,
                 PHONE_STATE_DIR, PHONE_NOTIFY_CMD (replaces omarchy-notification-send),
                 PHONE_DISMISS_CMD (replaces omarchy-notification-dismiss).

    'status' exits 0 when a phone is connected, 1 otherwise ('status --json'
    always exits 0 if the session bus is reachable).

(`phone --help` prints the real paths for your home directory.)

## The bar widget

The icon shows the state:

| icon              | meaning                                                   |
|-------------------|-----------------------------------------------------------|
| phone, crossed    | no phone connected, or the telephony service isn't running |
| phone             | connected, idle (click to dial)                           |
| ringing phone     | incoming call (the caller is shown next to the icon)      |
| outgoing phone    | dialing / ringing at the other end                        |
| phone in talk     | on a call (the other party is shown next to the icon)     |
| paused phone      | call on hold                                              |

The tooltip spells out the same state. In the panel, North American numbers
are shown grouped, e.g. `(801) 555-0100`; what is stored and dialed is
unchanged.

Clicking the icon opens the panel:

- **Idle:** a dial pad, a Call button, a delete key and your favorites. Click
  a favorite to call it.
- **Incoming call:** the caller, with Answer and Decline.
- **On a call:** the other party, the call state and Hang up. The pad sends
  keypad tones (once the call is connected; not while on hold). If a second
  call is waiting while another is on hold, Hang up is disabled until you
  answer or decline the waiting call.
- **No phone / service down:** an explanation instead of the pad.

Keyboard, while the panel is open:

- digits on the top row or the numeric keypad, `*`, `#` and `+` type the
  number (or send tones during a call). The keypad works with Num Lock off
  too.
- Backspace or Delete removes the last digit.
- Enter calls the typed number. While a call is ringing and nothing is typed,
  Enter answers it (ignored for the first second, so a keypress already in
  progress doesn't pick up by accident).
- Esc closes the panel, or cancels a pending favorite removal.
- While the add-favorite form has focus, keys go to its text fields instead.

Favorites:

- **Add:** click the star-plus button at the top of the panel. It is there
  whenever no call is ringing or in progress, even with no phone connected.
  A form opens with a Name field and a Number field; the Number field starts
  with whatever is on the dial pad. The number can be typed loosely (spaces,
  dashes, parentheses, a leading `+`). Tab moves between the fields, Enter
  or Save adds the favorite, and Esc or the close button cancels. A number
  that is already a favorite is refused, with the favorite's name shown. A
  name that already exists asks whether to replace it (click Replace).
- **Remove:** click the remove button on a favorite twice (the first click
  arms it; it disarms after four seconds, or with Esc).
- The panel shows up to 20 favorites, in file order. They are the same list
  as `phone favorites`, so you can also edit them from the command line or
  in the file.

There is no settings page. The widget runs one `phone watch --json` process
per bar (one per monitor).

## Notifications

`phone monitor` (the service) sends notifications through Omarchy's own
`omarchy-notification-send`, so they look like every other Omarchy
notification.

- **Incoming call:** "Incoming call" with the caller's name (from favorites
  or contacts) or number. It has three buttons:
  - **Ignore:** dismisses the card and lets the phone keep ringing.
  - **Answer:** answers on the computer.
  - **Decline:** rejects the call.

  Clicking the card body does the same as Ignore. The card shows even with
  Do Not Disturb on or a fullscreen window, because it is sent as an Omarchy
  action notification. It stays up until the call is answered, declined or
  ends, and then it disappears. If caller ID arrives a moment after the call
  starts, the card is updated in place. A second call while you're on one
  shows "Call waiting"; Answer then puts the current call on hold.
- **Missed call:** if a call stops ringing without being answered (on the
  computer or on the phone) and you didn't decline it, a normal "Missed
  call" notification is left behind. It follows your Do Not Disturb setting.
- **Errors:** if a button's action fails (for example the call already
  ended), you get a short error notification.

Caller names and numbers are shown as plain text: markup and option-like text
in them are neutralised.

## Where data lives

- `~/.config/phone/favorites.tsv`: favorites, one `name<TAB>number` per line,
  in display order. Written atomically and under a lock, mode 0600.
- `~/.config/phone/contacts.vcf`: optional contacts for name lookup and
  dialing by name, as a vCard file (for example an iCloud export).
- `~/.config/phone/contacts.tsv`: optional contacts as `name<TAB>number` lines.
- `~/.local/state/phone/recents.tsv`: the last 50 numbers called or
  answered, for the interactive picker.
- `~/.local/state/phone/declined.tsv`: calls you declined in the last ten
  minutes, so a declined call isn't reported as missed.

Nothing is sent anywhere. Contacts are never read from the phone.

## Environment overrides

| variable            | default                          | purpose                                                    |
|---------------------|----------------------------------|------------------------------------------------------------|
| `PHONE_BUS_NAME`    | `org.pipewire.Telephony`         | D-Bus name of the telephony service                        |
| `PHONE_ROOT_PATH`   | the bus name with `.` -> `/`     | the service's root object path (`/org/pipewire/Telephony`) |
| `PHONE_CONFIG_DIR`  | `~/.config/phone`                | favorites and contacts                                     |
| `PHONE_STATE_DIR`   | `~/.local/state/phone`           | recents and declined records                               |
| `PHONE_NOTIFY_CMD`  | `omarchy-notification-send`      | notification command (split like a shell command line)     |
| `PHONE_DISMISS_CMD` | `omarchy-notification-dismiss`   | command used to remove a notification card                 |

The tests use these to run everything against a mock service and a stub
notifier.

## Running the tests

    tests/run.sh              # all CLI suites
    tests/run.sh integration  # one or more named suites (see the table below)
    tests/run.sh --plugin     # also the bar-widget harness (see below)

Needs `python3`, `python-dbus`, `python-gobject` and `dbus-run-session`. The
`pty` suite also needs `gum`. The `injection` suite uses the real
`omarchy-notification-send`, with a fake `busctl` in front of it, and
reports a skip if that command isn't installed; `pty` likewise skips
without `gum`.

The CLI suites never touch Bluetooth, the real telephony service or your
notifications. They start a mock telephony service
(`tests/mock_telephony.py`) on a private session bus via `dbus-run-session`,
replace the notifier with a stub that logs its arguments, and keep all state
in a temporary directory that is deleted afterwards. The script under test is
`bin/phone`; set `PHONE_BIN` to test another copy. A full run takes about
four minutes, mostly spent waiting on real timeouts (D-Bus call timeouts,
the watcher's retry back-off). `run.sh` prints a per-suite summary and exits
non-zero if any suite fails.

| suite         | covers                                                                       |
|---------------|------------------------------------------------------------------------------|
| `units`       | number normalising/matching, vCard/TSV parsing, contact lookup, recents       |
| `injection`   | hostile caller names/numbers through the real notification command           |
| `favorites`   | add/remove/list, `--`, name cleaning, locking, file modes, read-only dirs     |
| `install`     | install.sh, sync-plugin.sh and uninstall.sh against a temporary HOME and a throwaway copy of the repo (the call check uses a stub; the validator only reads the copied folder) |
| `integration` | every command against the mock: dial, answer, decline, hangup, waiting/held, status/watch JSON, service loss and hangs, the monitor's notifications and buttons |
| `integration-reuse` | the same, with call ids reused the way PipeWire does (lowest free id) |
| `regressions` | reused call paths, late caller ID, monitor restart mid-ring, held + waiting   |
| `pty`         | the interactive picker, driven through a pseudo-terminal                     |

`tests/plugin/` holds the widget harness, which loads the real widget against
a stub `phone`. It opens a **visible** floating window in your running
Hyprland session (it is not headless) and needs `quickshell` and the Omarchy
shell QML kit under `/usr/share/omarchy/shell` (`$OMARCHY_PATH/shell`). It
prints what it observed and saves screenshots for a person to look at; it
doesn't assert much on its own. See `../tests/plugin/README.md`.

## Status and known limits

- Developed and tested against one iPhone. It should work with any phone
  that supports the Bluetooth Hands-Free Profile, Android included, because
  PipeWire speaks standard HFP. It hasn't been tried with an Android phone.
- One outgoing and one incoming call have been placed through it on real
  hardware (an iPhone): dialing, the incoming-call
  notification, answering and hanging up went through, and PipeWire linked
  the call audio to the default speakers and microphone on its own.
  Everything else (declining, call waiting, hold, tones, error paths) has
  been tested only against the mock service.
- Call waiting and hold are unverified on real hardware. That includes
  answering a waiting call (HoldAndAnswer) and declining a waiting call
  while you stay on the first one. Their behaviour depends on the phone and
  network.
- One phone at a time. With several connected, dialing uses the first one
  the service lists.
- Favorites are local to the computer. The phone's own favorites and
  contacts are not synced; contacts come only from the optional files above.
- The bar runs one `phone watch` process per monitor.
- Call audio routing (speakers/microphone) is whatever PipeWire picks for
  the Bluetooth HFP device. This tool doesn't change audio settings.
