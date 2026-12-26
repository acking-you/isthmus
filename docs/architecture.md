# Architecture

This page maps the code. The rules for changing it are in
[AGENTS.md](../AGENTS.md) and apply to every task; what the keyboard and
mouse features do is in [keyboard-and-mouse.md](keyboard-and-mouse.md), and
file sharing in [file-sharing.md](file-sharing.md), and the translator in
[translator.md](translator.md).

## Project structure

```text
isthmus/
├── AGENTS.md                  # the rules; CLAUDE.md is a symlink to it
├── README.md, README.zh-CN.md
├── CHANGELOG.md
├── Makefile                   # build the FFI library, the app and the CLI
├── crates/                    # the Rust workspace, one job per crate (listed below)
├── ui/                        # the Flutter app
│   ├── native/isthmus_ffi/    # the C ABI the app calls, and nothing else
│   ├── macos/                 # the Runner: menu-bar agent, quit hook, single instance
│   └── windows/               # the Windows runner: Isthmus.exe beside isthmus_ffi.dll; packaging/ for the installer
├── docs/                      # these pages; docs/README.md indexes them
└── scripts/
    ├── build/                 # stage the FFI library for Xcode and for Windows
    └── release/               # the DMG, the update manifest and its key (docs/updates.md)
```

### Crates

Each crate has one job, and its `lib.rs` says what it decides and what it
leaves to others. A family's root crate (`isthmus-input`, `isthmus-link`,
`isthmus-translate`, `isthmus-clipboard`) owns the state and the threads and
re-exports the parts under it, so callers above need only the root.

**Shared**

| Crate | Job |
| --- | --- |
| `isthmus-core` | the data directory, atomic file replacement, the instance lock, the boot session, an error printed with its causes |
| `isthmus-state-file` | reading and replacing one JSON state file |

**Keyboard and mouse**

| Crate | Job |
| --- | --- |
| `isthmus-input-keys` | Mac keycodes, modifier flags and HID usages |
| `isthmus-input-settings` | `settings.json`, the presets, normalization |
| `isthmus-input-apps` | the class and traits of the app in front, the built-in lists |
| `isthmus-input-device` | HID services grouped into devices, stable ids, layout detection |
| `isthmus-input-hidmap` | `UserKeyMapping` per layout and profile, side-bit decoding |
| `isthmus-input-pointer` | Windows pointer speed as a HID gain |
| `isthmus-input-journal` | `journal.json`, recording a change before it is made, deciding what may be put back |
| `isthmus-input-engine` | the event tap's decisions for keys, wheel and buttons, and the snapshot they read |
| `isthmus-input-hid-plan` | which HID properties to write, restore or leave, in which order |
| `isthmus-input-status` | what the UI shows and what the service reports failing |
| `isthmus-macos-hid` | the HID event-system thread, which carries the plan out |
| `isthmus-macos-tap` | the event-tap thread, posted events and slow actions |
| `isthmus-macos-session` | permissions, the app in front, sleep and user switches, Secure Input, the login item |
| `isthmus-macos-prefs` | the system's hotkeys, input sources and display scale |
| `isthmus-input` | `InputService`: settings in, system changes out |

**Other computers**

| Crate | Job |
| --- | --- |
| `isthmus-link-protocol` | the messages, their limits and the protocol version, a device's public key and id, as plain data |
| `isthmus-link-identity` | this device's own Noise key and its file |
| `isthmus-link-wire` | the preamble, the Noise XX handshake and encrypted frames |
| `isthmus-link-pairing` | codes and nonces, SPAKE2 and key confirmation |
| `isthmus-link-path` | direct cable or LAN, and the order to try addresses in |
| `isthmus-link-platform` | the interfaces, socket pinning, the computer's name, Downloads, showing a file |
| `isthmus-link-store` | `link.json` and `peers.json` |
| `isthmus-link-files` | collecting a send, safe names, staging and placing what arrives |
| `isthmus-link-discovery` | announcing and browsing with mDNS |
| `isthmus-link` | `LinkService`: the connect race, sessions, pairings and transfers |

**Clipboard and translator**

| Crate | Job |
| --- | --- |
| `isthmus-pasteboard` | reading and writing the system clipboard, and what may be read |
| `isthmus-clipboard` | the change-counter watcher, and lending the clipboard for a copy or a paste |
| `isthmus-language` | reading a text's language offline and choosing the direction |
| `isthmus-responses` | addresses, the API key's type and one Responses API request |
| `isthmus-liftgate` | finding the `lg` gateway and starting it |
| `isthmus-key-vault` | the API key in the Keychain or the Credential Manager |
| `isthmus-keystroke` | pressing copy and paste |
| `isthmus-translate-shortcut` | the shortcut's key by place, for both systems |
| `isthmus-translate-settings` | `translate.json` |
| `isthmus-translate-apps` | running apps that could keep the shortcut |
| `isthmus-translate` | `TranslateService`: the choices, the key, a text turned into a request |

**The app and the command**

| Crate | Job |
| --- | --- |
| `isthmus-awake` | keeping the computer awake while the screen sleeps: `awake.json`, one power request |
| `isthmus-update-signature` | the Ed25519 check of a release's manifest |
| `isthmus-app` | the services' life in one process, the JSON ops, error codes and sentences |
| `isthmus-ffi` | in `ui/native`: the six C symbols, the handle, the port to Dart, logging |
| `isthmus-cli` | the `isthmus` command: devices, status, settings, preset, run, restore, inspect |

### Dependencies

Dependencies point one way. The families know nothing of each other, and
`isthmus-app` is where they meet: it joins the clipboard to file sharing and
to the translator.

```text
isthmus-ffi ─► isthmus-app ─┬─► isthmus-input ────► input-* ─► isthmus-state-file ─► isthmus-core
                            │        └─ on a Mac ─► macos-*
isthmus-cli ────────────────┼─► isthmus-input
                            ├─► isthmus-link ─────► link-* ──► isthmus-state-file
                            ├─► isthmus-translate ► language, responses, liftgate, key-vault, keystroke, translate-*, isthmus-state-file
                            ├─► isthmus-clipboard ► pasteboard
                            ├─► isthmus-awake ────► isthmus-state-file
                            └─► isthmus-update-signature
```

Inside a family the same rule holds, from data to threads. The main edges:

```text
keys ─┬─► hidmap ─┬─► engine ───► macos-tap ─┐
settings ─► apps ─┘                          ├─► isthmus-input
device, journal, pointer ─► hid-plan ─► macos-hid ─┘

protocol ─┬─► identity ─► wire ────────────┐
          ├─► pairing, store, discovery ───┼─► isthmus-link
          ├─► files ───────────────────────┤
          └─► platform ◄── path ───────────┘
```

A `isthmus-macos-*` crate is empty on every other system. The rest builds
and tests anywhere, so a rule about keys or HID properties is checked on
Windows and Linux too. `isthmus-link-platform`, `isthmus-pasteboard`,
`isthmus-key-vault`, `isthmus-keystroke`, `isthmus-translate-apps` and
`isthmus-awake` hold the calls that both desktops need. `isthmus-core` reads
the Mac's boot session, and the CLI runs AppKit's main loop and catches
signals for `isthmus run`.

Later features (display alignment, keyboard and mouse across devices)
become families of their own on top of `isthmus-core`, and further `op`s of
the same FFI export ([roadmap.md](roadmap.md)).

## Compatibility contracts

### Input and recovery

- `instance.lock` gives one process control of the Mac, including across
  release, `-local` and CLI builds. Other processes leave the system alone.
  `link.lock` separately decides who can listen and advertise the device.
- Journal each HID property in `journal.json` before writing it. On pause,
  quit, user switch or startup after a crash, `journal::recover` restores
  only values Isthmus still owns. Discard journals from another boot.
  `hidmap::merge` preserves every non-modifier entry in `UserKeyMapping`.
  `hidmap::profile_for` requires a running keyboard tap for the Windows
  mapping so Ctrl+Q cannot accidentally quit an app.
- Leave trackpads and Magic Mouse alone. Rewrite only notched wheel events
  and apply pointer properties only to mouse services. Put each shortcut in
  the portable input engine with a test and a row in both
  [English](keyboard-and-mouse.md) and [Chinese](keyboard-and-mouse.zh-CN.md).
- Bound every tap callback. Clone the snapshot `Arc` under the lock, then
  release it. Replace snapshots whole. Pass-through allocates nothing.
  Keep blocking work, Objective-C, AX and file calls off the tap. Send slow
  actions to `isthmus-actions`. Tag synthetic events with `ISTHMUS_TAG` so the
  tap passes them through. Release all held synthetic keys if the tap is
  disabled and re-enable it on `kCGEventTapDisabledByTimeout`.

### Data and protocols

- Use atomic state replacement and report unreadable files. Preserve
  unknown fields on rewrite with a `#[serde(flatten)] unknown` map. In
  `settings.json` this applies at the root, in both input sections, in each
  device entry and in each app rule. Add defaulted fields only to types
  with this map. Keep the `Copy` types `ShortcutGroups` and `MouseProfile`
  closed. Unknown settings variants must leave behavior unchanged.
- Keep each FFI error code and change kind stable. Dart treats unknown
  codes as `INTERNAL` and unknown changes as a request to refresh everything.
  New operations use the [JSON ABI](#how-the-ui-talks-to-rust).
  `isthmus_shutdown` is reserved for the Swift quit hook.
- Peers on different versions must interoperate. Accept unknown fields,
  messages and enum values with an inert fallback. Bump the preamble version
  in `isthmus-link-wire` for incompatible changes. Report unreadable
  `peers.json` or `link-identity.json` and never silently regenerate keys.
- Check every offered path with `files::safe_relative`. Stage the complete
  transfer before making it visible. Send clipboard text only between
  paired v2 peers with sharing enabled at both ends. Exclude concealed and
  transient content. macOS also requires persistent permission before reading.
- The translator borrows the clipboard only through the watcher that shares
  it, so its copies never reach a peer, and puts back what was there. It
  leaves alone a clipboard it cannot put back. Its API key belongs to one
  server: `TranslateService::update` forgets it when the address moves. The
  key and the user's text stay out of `translate.json`, logs and errors.
  Only a translation that came to its end may replace the original.

### App and packaging

Keep input pages, the restore and System Settings cards and the Windows
habits menu item behind `hasInputPages` on macOS. The other platforms
return `Unsupported` for input. Sharing, clipboard, keep-awake and the
translator support both macOS and Windows.

Keep the binary, library and bundle names stable across the Dart loader,
xcconfigs, Xcode embed phase, Windows CMake files, build scripts, Makefile
and ignore rules. Accessibility grants depend on `dev.acking.isthmus` and
its `-local` variant. Windows places `isthmus_ffi.dll` from
`ui/native/windows/x64` beside `Isthmus.exe`. See [updates](updates.md)
for package names, installer identity and signing.

## Threads

| Thread | Owns | Talks to others by |
| --- | --- | --- |
| Tap (`isthmus-tap`) | the active `CGEventTap`, its `CFRunLoop`, the keyboard and mouse engines | reads an `Arc` snapshot (settings, app profile, HID profile, mouse profiles by sender, hotkeys) under a `RwLock` held only to clone the `Arc`; posts actions to the worker |
| HID (`isthmus-hid`) | the HID event-system client, device matching and removal, power notifications, every property write and the journal | commands queued with `CFRunLoopPerformBlock` |
| Main (AppKit) | the `NSWorkspace` observers: app activation, sleep and wake, session switches | publishes the front app and wakes the HID thread |
| Worker (`isthmus-actions`) | blocking side effects: opening apps and Finder windows | a bounded channel |
| Link runtime (`isthmus-link`, two tokio workers) | the listeners, the connector, sessions, pairings, transfers | `LinkService`'s state under one mutex, never held across an `.await`; a change sink |
| Discovery (`isthmus-discovery`, plus mdns-sd's own) | the mDNS browse and its 30-second refresh | an unbounded channel into the link runtime |
| Coordinator (`isthmus-utility`) | what the tap and HID threads report, polling Accessibility, Secure Event Input and the system hotkeys | takes the input service's lock, which the tap and HID threads never do |
| Clipboard (`isthmus-clipboard`) | four looks a second at the clipboard's change counter, and reading what changed | `LinkService::share_clipboard`, which queues the text on each session; text from a session comes back through the watcher's `put` |

The tap callback does no Objective-C, AX, file or lock-holding work; it
reads the snapshot, runs the engine and posts what the engine asks for.

## How the UI talks to Rust

1. `ui/native/isthmus_ffi` exports six C symbols: `isthmus_create`,
   `isthmus_destroy`, `isthmus_call_json`, `isthmus_free_string` and
   `isthmus_set_change_port` for Dart, and `isthmus_shutdown` for the
   Swift quit hook.
2. `isthmus_call_json(handle, request)` takes `{"op": "...", ...args}` and
   returns an envelope: `{"success": true, "data": ...}`,
   `{"success": true, "message": "..."}` or
   `{"success": false, "message": "...", "code": "SCREAMING_SNAKE"}`. Every
   returned string is freed with `isthmus_free_string`.
3. Dart calls it on a worker isolate (`compute`), so the UI never waits on
   Rust. Change hints are
   `{"kind": "status" | "devices" | "settings" | "frontApp" | "link" | "translate", "seq": n}`
   strings that Rust posts to a Dart `ReceivePort`: Dart hands
   `isthmus_set_change_port` the VM's `NativeApi.postCObject` and the
   port's `nativePort`, and the app re-reads through the normal ops. Rust
   never calls into an isolate: a hot restart kills the old isolate
   without `dispose`, and a post to its port is refused, where a call to
   its callback would abort the app.
4. The service is one per process (a global inside the FFI library). A
   handle is a view of it; Dart's hot restart makes a new handle and finds
   the same service.

**When adding a call**, change these in step: the Rust op, the Dart client
interface, its implementation, the test fake and the table below.

### Ops

| op | args | data |
| --- | --- | --- |
| `start` | – | `Status` (starts the service once; later calls return the status) |
| `status` | – | `Status` |
| `settings_get` | – | `Settings` |
| `settings_set` | `settings` | `Settings` as saved |
| `preset_apply` | `preset`: `windows`/`mac`, `target`: `all`/`keyboard`/`mouse` | `Settings` |
| `devices` | – | `[DeviceEntry]` |
| `running_apps` | – | `[FrontApp]` |
| `permission_request` | `kind`: `accessibility` | `Status` |
| `open_settings_pane` | `pane`: `accessibility`/`loginItems`/`keyboard`/`mouse`/`trackpad` | message |
| `restore` | – | `Settings` (switched off, everything put back) |
| `layout_probe_begin` | `deviceId` | message (that keyboard unmapped for at most 20 s, to read its Mac/Windows mode) |
| `layout_probe_end` | – | message (mapped again) |
| `login_item_get` | – | `{"state": LoginItem}` |
| `login_item_set` | `enabled` | `{"state": LoginItem}` |
| `shutdown` | – | message |
| `link_status` | – | `LinkStatus`, with `clipboardAccess` (`supported`, `access`: `allowed`/`ask`/`denied`, `blocked`) |
| `link_pair` | `peerId` | message (both devices show a code; the other accepts) |
| `link_pair_address` | `address`: IPv4, optional port | message (asks whichever device answers there to pair) |
| `link_pair_code` | `code` | message (pairing with a version 1 device) |
| `link_pair_accept` | – | message (accepts the pairing another device asked for, or confirms the digits of one asked by address) |
| `link_pair_cancel` | – | message (cancels, or closes a finished pairing) |
| `link_unpair` | `peerId` | message |
| `link_send` | `peerId`, `paths` | `{"id": transfer id}` |
| `link_transfer_cancel` | `id` | message |
| `link_transfers_clear` | – | message (finished transfers dropped) |
| `link_rename` | `name` | `LinkStatus`, as `link_status` |
| `link_reveal` | `id`? | message (the transfer's files, or the receive folder, in Finder or Explorer) |
| `link_receive_dir_set` | `path`? | `LinkStatus` (received files go to that folder, or without `path` back to Downloads; `IO` when it cannot be written) |
| `link_clipboard_set` | `enabled` | `LinkStatus` (sharing the clipboard with paired devices on or off) |
| `clipboard_request_access` | – | message (raises macOS's "Paste from Other Apps" prompt once) |
| `awake_status` | – | `AwakeStatus` (`enabled`, `active`, `supported`, `error`?) |
| `awake_set` | `enabled` | `AwakeStatus` |
| `translate_status` | – | `TranslateStatus`: `supported`, `settings`, `shortcutCode`, `keptBy`, `codeEditors`, `liftgate` (or null), `keySaved`, `keyError` |
| `translate_settings_set` | `settings` | `TranslateStatus` |
| `translate_key_set` | `key` (null forgets it) | `TranslateStatus` |
| `translate_prepare` | `text`?, `target`? | `request` (`url`, `key`, `body`), `direction`, `service`; without `text`, a test of the service |
| `translate_liftgate_start` | – | message (ran `lg up`, for up to a minute) |
| `translate_apps` | – | `[{"id", "name"}]` (running apps that could keep the shortcut) |
| `translate_copy` | – | `{"text", "concealed", "access"}` (the selection of the app in front, copied; the clipboard is put back) |
| `translate_clipboard` | `ask`? | the same for the clipboard; macOS may ask the user only with `ask` |
| `translate_own_copy` | – | message (the next copy is the user's, not a late answer to `translate_copy`) |
| `translate_paste` | `text` | `{"pasted": bool}` (over the selection of the app in front; the clipboard is put back) |
| `update_verify` | `message`, `signature`, `publicKey` (base64) | `{"valid": bool}` (Ed25519, strict; needs no running service) |

The JSON shapes are the serde forms of the Rust types in
[`isthmus-input-settings`](../crates/isthmus-input-settings/src/lib.rs),
[`isthmus-input-status`](../crates/isthmus-input-status/src/lib.rs),
[`isthmus-input-apps`](../crates/isthmus-input-apps/src/lib.rs),
[`isthmus-input-device`](../crates/isthmus-input-device/src/lib.rs) and
[`isthmus-link/src/status.rs`](../crates/isthmus-link/src/status.rs), and of
[`isthmus-translate/src/service.rs`](../crates/isthmus-translate/src/service.rs),
all camelCase. File sharing, keep-awake and the translator start with the
service; if one cannot (another copy holds `link.lock`, an unreadable
`awake.json` or `translate.json`), the
keyboard and mouse run on and its ops answer with that failure.

Error codes: `INVALID_ARGUMENT`, `NOT_RUNNING`, `ANOTHER_INSTANCE`,
`PERMISSION_MISSING`, `UNSUPPORTED`, `IO`, `BUSY` (another pairing is in
progress), `UNAVAILABLE` (the network or the other device cannot be
reached), `NOT_CONFIGURED` (no translation service is set up), `INTERNAL`. Dart treats an unknown code as `INTERNAL`.

## The app

The Dart code in `ui/lib/src` is in one-way [layers](../ui/README.md#the-layers). One store
(`AppStore`) feeds every page. The popup is an app of its own in a second
Flutter engine ([translator.md](translator.md)), and `updates/` holds the
update check and each platform's installer ([updates.md](updates.md)).
`state/link_store.dart` holds file sharing's snapshot and the files waiting
to be sent. The Runner (`ui/macos/Runner`)
makes the app a menu-bar agent (`LSUIElement`), keeps a single instance,
routes SIGTERM to AppKit, and calls `isthmus_shutdown` from
`applicationWillTerminate`; its Info.plist declares the Local Network use
and the `_isthmus._tcp` service. A second launch sends a wakeup to the
running process over a local `CFMessagePort`. The main run loop handles the
request and confirms whether the window is visible. Distributed notifications
remain available for older copies. Only the main window returns on reopen.
The Windows app shows Devices, Translate and Settings and draws its own caption
buttons. Its runner owns the notification-area icon, consumes `WM_CLOSE`
before Flutter's exit path and restores the existing window on a second
launch. Both runners handle `isthmus/window`, `isthmus/notifier` and
`isthmus/drop_corner` on the platform thread. The `isthmus/files` channel
opens native pickers and reads local previews on workers. Drops and picker
results share an in-memory Dart draft. Only Send invokes `link_send`.
`isthmus/permission_helper` shows the card to drag into System Settings on a
Mac.
See the [app contracts](../ui/README.md).
`ui/windows/packaging` and `ui/distribute_options.yaml` make the installer
with fastforge and Inno Setup.

## Development workflow

Run the checks for each layer you change. Report which platform behavior
you exercised and what remains untested.

```bash
cargo fmt --all
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace --all-features
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
make check-windows
```

`make check-windows` needs the `x86_64-pc-windows-msvc` target. Run the tests
on Windows too, as [CI](../.github/workflows/ci.yml) does. File and power
APIs behave differently there. Follow the [app checks](../ui/README.md#checks)
from `ui/` for Flutter changes. Use `AppIcons` throughout.

The runners need their respective desktops. The macOS tap needs Accessibility
for the process running it. Cross-machine discovery needs Local Network
access. If every LAN packet fails with `No route to host` from an agent's
shell, verify discovery in the app or Terminal. Keep automated peer tests on
loopback.

### Local builds

```bash
make build-isthmus-ffi-macos        # build and stage libisthmus_ffi.dylib
(cd ui && flutter run -d macos)     # permissions then belong to the terminal
make build-ui-macos-local           # Isthmus-local.app, its own TCC identity
make build-isthmus-cli              # target/release/isthmus
cargo run -p isthmus-link --example peer -- "Test peer"   # a second device to pair with
```
