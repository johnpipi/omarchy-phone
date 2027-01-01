# Bar-widget harness

These scripts load the real widget (`BarWidget.qml` and `PhonePanel.qml` at the top
of the repository) in a quickshell instance and drive it against a stub
`phone` command. The stub never touches Bluetooth or the telephony service.

    tests/plugin/run.sh              # all five harnesses
    tests/plugin/run.sh keys.qml     # just one
    tests/run.sh --plugin            # the CLI suites, then all five harnesses

## What it needs

- A running Hyprland session. Each harness starts with
  `hyprctl dispatch hl.dsp.exec_cmd(..., { float = true, no_initial_focus = true })`
  and opens a **visible floating window** on the current workspace for about
  10 to 60 seconds. It is not offscreen or headless. Expect a window to pop
  up, and don't type into it while it runs. (`FOCUS=` in the environment
  gives the window focus, which real key events need. The harnesses send
  synthetic key events and don't need focus.)
- `quickshell`, `hyprctl`, `jq`.
- The Omarchy shell QML kit at `$OMARCHY_PATH/shell` (default
  `/usr/share/omarchy/shell`). Its folders (`Commons`, `Ui`, ...) are
  symlinked into a temporary quickshell config, so `import qs.Commons` works
  as it does in the real bar.

If any of these is missing, `run.sh` prints `SKIP: ...` and exits 0.

## What it does

For each harness, `run.sh`:

1. makes a temp dir and copies `stub/` into it (the stub logs to `argv.log`
   beside itself, and some scenarios edit their favorites JSON);
2. builds a quickshell config from the Omarchy shell kit plus the harness
   file, with `@PLUGIN@` (the repository root, or `$PLUGIN_DIR`), `@STUB@` (the stub copy)
   and `@OUT@` (the screenshot dir) substituted;
3. waits for `HARNESS_DONE` in the log, up to about two minutes;
4. prints every `HARNESS ...` line and saves a PNG per step to `$OUT` (a
   temp dir unless set).

It exits non-zero if a harness never finished or logged `HARNESS ERROR`, which
is what happens if the QML doesn't load. Most checks are values printed
for a person to read, together with the screenshots: queued commands, the
text of the dial field, whether a key was accepted, and so on. They are not
assertions. Read the output against the comments in each harness file.

| file         | covers                                                                        |
|--------------|-------------------------------------------------------------------------------|
| `shell.qml`  | panel states (no phone, service down, incoming, active, waiting), markup in caller names, `favorites` failing or hanging, typing a number, naming/adding/removing a favorite, double dial, failed dial, hangup and ringing while a command is slow |
| `keys.qml`   | real key events (`keyClick`) vs. synthesized ones: top-row digit, keypad digit and `*`, Backspace, Enter, Esc in the name field and on the pad |
| `round3.qml` | the urgent (answer/hangup) queue with a held call, a ringing call switching callers, a slow dial, Enter-to-answer guard (first second, while naming), add with replace prompt, duplicate favorites, held and waiting screens, second dial blocked, `watch` restarting |
| `round4.qml` | a call whose number arrives late, hangup `--expect-number` with and without a number, urgent queue after a restart, held + waiting blocks hangup, naming a favorite during a call, dial failure message, favorite-name cleaning compared with expected values taken from the CLI, 25 favorites, call-path validation |
| `round5.qml` | the add-favorite form (name and number fields): shown with no phone, Tab between fields, invalid/empty/duplicate input, a call ringing while it is open, number formatting in the panel |

The widget was still being changed when these were copied in. In particular
`BarWidget.addFavorite` now takes `(name, number[, replace])`, but `shell.qml`,
`round3.qml` and `round4.qml` predate that and still call it with a name only.
With the current widget those favorite-adding steps print an "Enter a valid
phone number" error rather than adding anything. `round5.qml` covers the
current form.

## The stub

`stub/phone` imitates the CLI. `watch --json` prints a scenario picked
with `PHONE_STUB_SCENARIO`. Other `PHONE_STUB_*` variables (listed at the
top of the script) make actions fail, hang or run slowly. Each
`stub/phone-<name>` wrapper is one preset. A harness creates a fresh widget
with `phoneCommand` set to a wrapper. The favorites fixtures (`*.json`) use
only 555 numbers and made-up names.
