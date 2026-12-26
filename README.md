<div align="center">

<img src="docs/assets/poster.png" alt="Isthmus: two systems, one pair of hands. The Isthmus logo beside the app's overview, with Windows habits on for keyboard and mouse, and its Devices page sending files to a PC over the direct cable" width="800" />

<h1>Isthmus</h1>

<p><em>Two systems, one pair of hands.</em></p>

<p>
  <a href="https://www.rust-lang.org/"><img alt="Rust 2024" src="https://img.shields.io/badge/Rust-2024-000000?logo=rust&logoColor=white"></a>
  <a href="https://flutter.dev/"><img alt="Flutter" src="https://img.shields.io/badge/UI-Flutter-02569B?logo=flutter&logoColor=white"></a>
  <a href="https://www.apple.com/macos/"><img alt="macOS 13+" src="https://img.shields.io/badge/Platform-macOS%2013%2B-000000?logo=apple&logoColor=white"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-blue.svg"></a>
</p>

<p>
  <a href="README.md"><b>English</b></a> ·
  <a href="README.zh-CN.md">中文</a>
</p>

</div>

---

**Isthmus** makes a Mac's keyboard and mouse behave the way Windows taught
your hands. Ctrl+C copies, Home goes to the start of the line, Alt+Tab
switches apps, and the mouse wheel scrolls three lines a notch in the
Windows direction while the trackpad keeps natural scrolling. The keyboard
and the mouse switch on separately, each keyboard and each mouse has its own
settings, and one click turns all of it on. Isthmus lives in the menu bar,
and every change it makes to macOS is put back when it stops.

```text
 keyboard ──► HID mapping ─────────► event tap ────────────────► apps
              Ctrl acts as Command   Home/End, Ctrl+arrows,
              Win and Alt in place   Alt+Tab, Win+D, ...;
              (per keyboard)         Ctrl+Q is not Quit
 mouse ─────► pointer speed ───────► event tap ────────────────► apps
              Windows 1–20 scale     Windows wheel direction,
              (per mouse)            3 lines a notch, side buttons
 trackpad ─────────────────────────────────────────────────────► apps, untouched
```

## What it does

- **Windows keys on any keyboard** — Ctrl acts as Command, and Win and Alt
  sit where Windows puts them. The mapping is made in the keyboard's own HID
  service, so every app sees a real Command key, password fields included.
  A PC keyboard and a Mac keyboard are told apart, and a Mac keyboard can
  stay exactly as it is
  ([keyboard](docs/keyboard-and-mouse.md#keyboard)).
- **The shortcuts one key cannot express** — Home/End by line, Ctrl+arrows
  and Ctrl+Backspace by word, Alt+Tab, Alt+F4, Win+D, Win+E, Win+L,
  Win+arrows, PrintScreen, Ctrl+Shift+Esc and more, in eight groups that
  switch separately. Ctrl+Q, Ctrl+H and Ctrl+Tab are kept from becoming
  Quit, Hide and the app switcher
  ([shortcut table](docs/keyboard-and-mouse.md#shortcut-table)).
- **Apps that need Ctrl** — terminals keep Ctrl as Ctrl (Ctrl+C
  interrupts) and copy and paste with Ctrl+Shift+C/V; JetBrains IDEs, Emacs
  and Vim keep Ctrl; virtual machines and remote desktops get every key by
  position, with nothing translated, so the Windows inside sees Ctrl, Win
  and Alt. Rules of your own win over the built-in lists
  ([app classes](docs/keyboard-and-mouse.md#app-classes)).
- **A Windows mouse wheel** — rolling toward you scrolls down, each notch
  scrolls three lines without acceleration, buttons 4 and 5 go back and
  forward, and Ctrl+wheel zooms. Only notched wheels change: the trackpad
  and the Magic Mouse keep natural scrolling
  ([mouse](docs/keyboard-and-mouse.md#mouse)).
- **Windows pointer speed** — Windows' 1–20 scale with "Enhance pointer
  precision" off, set per mouse
  ([mouse](docs/keyboard-and-mouse.md#mouse)).
- **Separately or all at once** — the keyboard and the mouse each have their
  own switch, each device its own settings, and the Windows and Mac presets
  apply to both or either in one click
  ([settings](docs/keyboard-and-mouse.md#settings-and-one-click)).
- **Everything put back** — every change Isthmus makes to macOS is written
  down before it is made, and put back on quit, on pause, when another user
  takes the screen and, after a crash, at the next start. A KVM switch looks
  like a replug, and Isthmus applies the settings again
  ([putting it back](docs/keyboard-and-mouse.md#system-changes-and-putting-them-back)).
- **Files between your computers** — Isthmus on another Mac or PC shows up
  by itself; pair once with a click on the other computer and the two
  reconnect on their own from then on. Drop files or folders on the window
  or drag them onto the prompt at the top right of any display. Release
  over the expanded target to preview **Files to send**, check the receiving
  computer and click **Send**. A cable straight between the two (a USB Ethernet adapter on your
  KVM, say) is used first and the shared network second, and a transfer
  that loses one carries on over the other within seconds
  ([file sharing](docs/file-sharing.md)).
- **One clipboard** — copy text on one computer, paste it on the other,
  both ways, with a notice each time; what a password manager copies stays
  put ([clipboard](docs/file-sharing.md#using-it)).
- **Translation where you read** — select text in any app and press
  Ctrl+\`: a popup beside it turns Chinese into English and English into
  Chinese, and can paste the result over the original. It connects to a
  [Liftgate](https://github.com/acking-you/liftgate) gateway by itself, or
  to any service with the Responses API. On a Mac and on a PC
  ([translator](docs/translator.md)).
- **Awake with the screen off** — one switch, in Settings or the menu bar,
  keeps the computer from sleeping on its own while the screen still turns
  off on its schedule: downloads, builds, remote sessions and file sharing
  keep running, and the display saves power. On a Mac and on a PC.
- **Updates in one click** — Settings › About checks for a newer release,
  and on its own about twice a day unless you turn that off. Update
  downloads it, checks it against the release's signed manifest, and puts
  it in place: Isthmus closes and opens again on the new version, keeping
  its Accessibility permission ([updates](docs/updates.md)). In the same
  card, [Update proxy](docs/updates.md#update-proxy) lets you follow the
  environment, connect directly or use a separate HTTP proxy for updates.

## How it works

Two layers do the keyboard. A HID mapping on each Windows-style keyboard's
own HID services makes its Ctrl a Command key before any app sees it, so it
works where nothing else reaches, such as a password field. One event tap
then translates what a single key cannot: a Home that stops at the line, an
Alt+Tab that keeps the switcher open while Alt is held, a Win+D that shows
the desktop. The mapping follows the app in front: in a terminal Ctrl is
Ctrl again, and in a virtual machine every key reaches Windows by position.
The mapped keys arrive marked as right-hand modifiers, so the tap tells a
Windows-style keyboard's Ctrl from a MacBook's own Command and leaves the
MacBook's keys alone.

The mouse needs the tap for the wheel and the side buttons, and HID
properties for pointer speed. Each wheel event names the device that sent
it, so each mouse gets its own settings; trackpad and smooth-scrolling
events pass untouched.

Worth knowing:

- **Accessibility is required for the tap.** macOS refuses an event tap
  that changes events to an app without it. Without it, keyboards get only
  the Windows key positions and mice only pointer speed. On macOS 27 the
  pane is called Device Control and Data Access.
- **Secure Input pauses the tap.** In password fields Ctrl+V still pastes,
  but nothing is translated or guarded: Home/End and Alt+Tab stop, and
  Ctrl+Q is Quit. In a terminal with Secure Keyboard Entry on, the terminal
  translations stop too: copy and paste with Win+C/V there, since
  Ctrl+Shift+C acts as Ctrl+C and interrupts the running command.
- **Keys are matched by position.** Rules follow US key positions, so on a
  German keyboard Ctrl+Z is the key labelled Y.
- **macOS 13 or later.** Linear pointer speed needs macOS 14 (on 13,
  acceleration is switched off instead), and the Win+arrow tiling shortcuts
  need macOS 15.
- **One Isthmus per Mac.** Key mappings and pointer settings belong to the
  whole machine, so a second copy, such as another build or `isthmus run`,
  runs but changes nothing.
- **Karabiner-Elements takes keyboards whole.** A keyboard it has seized
  never sees Isthmus's mapping; the app says so.

## Get started

**1. Get the app.** Download `Isthmus-macos-arm64.dmg` (Apple silicon) or
`Isthmus-macos-x86_64.dmg` (Intel) from
[Releases](https://github.com/acking-you/isthmus/releases), open it and drag
Isthmus to Applications. It is signed with Developer ID and notarized, and
updates itself from Settings › About. Or build it on a Mac with Xcode, Rust
and Flutter:

```bash
make build-ui-macos-release   # builds the Rust library, then Isthmus.app
open ui/build/macos/Build/Products/Release/Isthmus.app
```

Isthmus appears in the menu bar, switched off. Closing the window keeps
the app running. Choose Open from the menu bar or reopen the app to return
to the same window.

**2. Allow Accessibility** when Isthmus asks, in System Settings › Privacy &
Security. macOS sometimes applies a new grant only after the app restarts;
the app says when.

**3. Choose Windows habits** for the keyboard, the mouse or both, then
adjust each device on its page. Choosing Mac, or switching Isthmus off, puts
the Mac back.

The `isthmus` command works without the app:

```bash
make build-isthmus-cli          # target/release/isthmus
isthmus devices                 # keyboards, mice and trackpads, with each keyboard's layout
isthmus status                  # what is applied now, and what is missing
isthmus preset windows          # Windows habits for keyboard and mouse; `mac` puts the Mac back
isthmus inspect                 # what each device sends; key events need Input Monitoring
```

`isthmus settings` prints the settings, `isthmus run` runs without the app,
and `isthmus restore` puts back what a crashed run left.

If something goes wrong:

```bash
tccutil reset Accessibility dev.acking.isthmus   # a grant that stopped working after a rebuild
hidutil property --set '{"UserKeyMapping":[]}'   # clear every key mapping by hand, yours included
```

Unplugging and replugging a keyboard or mouse, or restarting the Mac, also
clears everything Isthmus set.

**On a PC**, the Windows app has the file sharing and keeps the computer
awake: run `Isthmus-windows-x86_64-setup.exe` from
[Releases](https://github.com/acking-you/isthmus/releases), which installs it
and keeps it up to date, or unzip the portable `Isthmus-windows-x86_64.zip`.
Closing the window keeps Isthmus running. Click its notification-area icon
to bring it back, or launch the same copy again. Right-click the icon to
open the menu or quit. If Windows cannot show the icon, the window minimizes
to the taskbar. If you disconnect a display, reopening brings a window left
offscreen back to an available display.

Build it in PowerShell with Rust, Flutter and Visual Studio's C++ tools. The
Flutter version matters: see [ui/README.md](ui/README.md#building).

```bash
make build-ui-windows-release   # builds isthmus_ffi.dll, then Isthmus.exe
make release-ui-windows         # the installer and the zip in ui/dist (needs Inno Setup 6)
```

Every setting and shortcut: [keyboard and mouse](docs/keyboard-and-mouse.md)
· pairing and sending files: [file sharing](docs/file-sharing.md)
· building and running the app: [ui/README.md](ui/README.md) · what changed:
[changelog](CHANGELOG.md).

## What comes next

The keyboard, the mouse and file sharing are built. Next: aligning how a
display looks on both systems, and one keyboard and mouse across two
computers side by side; [the roadmap](docs/roadmap.md) describes each step
and what it needs.

## Documentation

| | |
| --- | --- |
| **Use** | [Keyboard and mouse](docs/keyboard-and-mouse.md) · [File sharing](docs/file-sharing.md) · [Translator](docs/translator.md) · [Changelog](CHANGELOG.md) |
| **App** | [Building and running it](ui/README.md) |
| **Project** | [Architecture](docs/architecture.md) · [Roadmap](docs/roadmap.md) · [Rust engineering guide](docs/rust-engineering-guide.md) |

All pages: [docs index](docs/README.md).

## Development

`crates/` holds the Rust workspace, [one job per crate](docs/architecture.md#crates):
`isthmus-input` and its parts for the keyboard and mouse, `isthmus-link` for
finding, pairing and sending files, `isthmus-translate` for the translator,
`isthmus-app` for what the app calls and `isthmus-cli` for the `isthmus`
command. `ui/` is the Flutter app with its C ABI and its macOS and Windows
runners, and `scripts/` the build steps. The rules a change must keep are in
[AGENTS.md](AGENTS.md).

```bash
make build-ui-macos-local   # Isthmus-local.app, with its own Accessibility grant
cargo test --workspace --all-features
```

## License

[MIT](LICENSE)
