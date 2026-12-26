# Isthmus app

The Flutter app: a menu bar agent with one window of six pages (Overview,
Keyboard, Mouse, Devices, Translate, Settings); on Windows, Devices,
Translate and Settings. The translator's popup is a second engine with a
window of its own. The app calls Rust through the C ABI in
`native/isthmus_ffi`, one JSON `op` at a time on a worker isolate; the ops,
their JSON and the error codes are in
[docs/architecture.md](../docs/architecture.md).

## The layers

Each folder imports only the ones above it in this list, and `l10n/`. Nothing imports
`app.dart` but `main.dart`.

```text
lib/
├── main.dart              # font licences, the hidden window, change hints, runApp; or the translator's popup
├── l10n/                  # app_en.arb and app_zh.arb (every key in both)
└── src/
    ├── theme/             # colours, type, radii, motion, glass, AppIcons (Lucide only)
    ├── ffi/               # loader, isolate service, typed client; models/ holds the JSON models by subject
    ├── common/            # small values and helpers without widgets: l10n, locale, sizes, labels, the update proxy
    ├── widgets/           # surfaces, status chips, keycaps, setting rows, device headers, toasts, brand mark
    ├── translate/         # the popup's controller and channels, the service's stream; popup/ holds its widgets (docs/translator.md)
    ├── state/             # AppStore (reads, hints, serialized optimistic writes), LinkStore, TranslateStore, preferences
    ├── updates/           # the update check, its dialog, each platform's installer (docs/updates.md)
    ├── shell/             # rail, page frame, window chrome
    ├── desktop/           # what the runners own: tray, drops on the window and the corner, file pickers, notices, the permission card
    ├── pages/             # one folder per page: the page and its cards
    └── app.dart           # the store, the tray, showing and hiding the window, quitting
```

How the code is laid out:

- **One job per file.** A page file lays out its cards, and each card, dialog
  or menu has its own file beside it. Split a file that passes about 600
  lines. Use imports between files, never `part`.
- **State flows one way.** Stores and controllers hold state and talk to
  Rust and the runners. Widgets listen, draw and call a method. A widget
  that keeps text, focus or an animation keeps only that.
- **Put a decision in a plain function** that takes values and returns one,
  so a test needs no widget.
- **Rebuild and allocate little.** Use `const` constructors and listen to
  the smallest thing that changes. Keep work out of `build`, and cache a
  painter's shaders and pictures by the inputs that change them.
- **Close your own enums.** Give a wire enum an `unknown` or inert case and
  switch over it without `default`, so a new value shows up in analysis.
- **The runners stay thin.** Swift and C++ do what only the OS allows and
  report it over a channel, whose name and methods stand in one place on
  each side.

What the app must keep:

- The settings model keeps the raw JSON and edits a copy of it, so keys a
  newer library writes survive this app.
- macOS starts hidden and opens on first run, missing Accessibility or a
  service error. The menu, a second launch, the Dock and notification clicks
  present only `MainFlutterWindow`. A second launch asks the running process
  to show its window over a `CFMessagePort` named for the bundle and process.
  Its source runs in the main run loop's common modes, even when a hidden
  window leaves the main dispatch queue waiting. The second process waits
  up to 1.5 seconds for confirmation after sending the request. Older copies
  can still use the distributed notification. Quit goes through AppKit so
  `applicationWillTerminate` restores the keyboard.
- Windows shows the first frame. Its runner owns the tray icon and handles
  close before Flutter asks to exit. If Explorer cannot display the icon,
  close minimizes instead. Only Quit and the updater shut down the service.
  A second launch of the same executable with the same data directory
  reopens the existing window.
- The `isthmus/window` channel presents the main window on both platforms.
  macOS also handles `hide` and reports `visibility` when restoring a window
  so polling resumes even if AppKit skips a focus or minimize event.
  On Windows, `setTrayMenu` supplies localized labels, state and the line
  for transfers under way. The runner sends `toggleAwake` and `quit` back
  to Dart.
- Window drops and the screen corner require `windowReady`. The corner also
  needs a working file-sharing service and the `dropCorner` preference.
  On `isthmus/drop_corner`, Dart sends `configure` with localized 2× PNGs
  (`hint` and `panel`), or null to disable. AppKit and OLE cache the artwork
  so the corner can expand during a file copy while Flutter is hidden.
  A completed `drop` returns paths to Dart and opens Files to send.
- The `isthmus/files` channel supports `pick` (a boolean selects folders),
  `pickFolder` (one folder to receive in, or null when canceled) and
  `preview` (one path, returning folder status, optional file size and
  optional thumbnail). Previews run off the UI thread and never enumerate
  folders. All entry points share the in-memory `LinkStore.staged` draft.
  Only Send passes the current snapshot and recipient ID to Rust.
- The runners start the popup's engine with `--translator-popup`, so `main`
  runs in both engines. The popup registers no plugins and never sets the
  change port. Its controller drops every step of a press once a newer one
  or a close comes in. Channels are in
  [docs/translator.md](../docs/translator.md#channels).
- Display changing, selectable text with `CopyableText`. A read-only text
  field can trigger an invalid editor call in the macOS accessibility bridge.
- Icons come from `AppIcons`, never Material `Icons.*`.
- `tool/gen_tray_icon.dart` draws `assets/tray/tray_icon*.png` from the same
  geometry as the brand mark. `test/brand_render_test.dart` renders the rest
  of the brand from `BrandIconPainter` and the real pages: the macOS app
  icon set, the Windows `.ico` files, `docs/assets/logo.png` and the README
  posters (`ISTHMUS_RENDER_BRAND=1`, plus `ISTHMUS_UI_PREVIEW_CJK` for the
  Chinese one).

## Checks

From `ui/`:

```bash
flutter pub get
flutter gen-l10n                 # l10n_untranslated.json must stay {}
dart format --output=none --set-exit-if-changed lib test tool integration_test
flutter analyze --no-fatal-infos
flutter test
grep -rnE '\bIcons\.' lib        # must find nothing
```

Run the desktop regression on the matching host. It uses fake services,
in-memory preferences and the real window, including a second launch. On
macOS stage the library for Xcode and use a separate local bundle.

```bash
# macOS
make -C .. build-isthmus-ffi-macos-debug
FLUTTER_XCODE_ISTHMUS_LOCAL_SUFFIX=-local flutter test integration_test/tray_test.dart -d macos
# Optional stress run for both minimized and hidden-window relaunches.
FLUTTER_XCODE_ISTHMUS_LOCAL_SUFFIX=-local flutter test integration_test/tray_test.dart -d macos \
  --dart-define=ISTHMUS_MAC_REOPEN_ROUNDS=150
swiftc macos/Runner/DropCorner.swift integration_test/drop_corner_macos.swift -o build/drop-test
./build/drop-test
FLUTTER_XCODE_ISTHMUS_LOCAL_SUFFIX=-local pwsh -NoProfile -File integration_test/translator_popup.ps1

# Windows
flutter test integration_test/tray_test.dart -d windows
cmake --build build/windows/x64 --config Debug --target drop_corner_test
./build/windows/x64/runner/Debug/drop_corner_test.exe
pwsh -NoProfile -File integration_test/windows_exit.ps1  # checks the process exit code
pwsh -NoProfile -File integration_test/translator_popup.ps1  # the popup opens beside a drawing or hidden main window, and quits cleanly
```

`ISTHMUS_UI_PREVIEW_DIR=/tmp/isthmus flutter test test/preview_test.dart`
renders every page to PNG with the real faces. Add
`ISTHMUS_UI_PREVIEW_CJK=<a .ttf with Chinese>` for the Chinese ones.
The two file-sharing guides use `grid-en.png` and `grid-zh.png` as
`docs/assets/files-to-send.png` and `docs/assets/files-to-send.zh-CN.png`.

## Building

```bash
PROFILE=debug bash ../scripts/build/isthmus-ffi-macos.sh   # stage libisthmus_ffi.dylib
flutter build macos --debug
```

`flutter run -d macos` makes the terminal the app's responsible process, so
macOS grants Accessibility (and Local Network access) to the terminal, not
to Isthmus; test permissions with the app opened from Finder or `open`.

On Windows, use the Flutter version that `FLUTTER_VERSION_WINDOWS` names in
`.github/workflows/ci.yml`. With Flutter 3.50 the app crashes when the
translator's popup opens while the main window draws. From the repository
root in PowerShell:

```bash
pwsh -File scripts/build/isthmus-ffi-windows.ps1   # stage ui/native/windows/x64/isthmus_ffi.dll
cd ui && flutter run -d windows
```

`windows/CMakeLists.txt` installs the staged DLL beside `Isthmus.exe`, where
the Dart loader opens it by name.
