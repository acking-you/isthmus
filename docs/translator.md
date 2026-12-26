# Translator

[中文](translator.zh-CN.md)

Select text in any app and press **Ctrl+\`**. A popup beside the selection
translates it. Chinese becomes English and English becomes Chinese, and the
popup says which way it went. It works on macOS and Windows, with a
[Liftgate](https://github.com/acking-you/liftgate) gateway on this computer
or with a service of your own that speaks the OpenAI Responses API.

## Using it

- **Something is selected**: the translation starts at once and appears as
  it is written. **Copy** (⌘C or Ctrl+C) copies it, or the part you
  selected. **Replace** (⌘Return or Ctrl+Enter) pastes it over the original,
  when the original can be edited.
- **Nothing is selected**: an input box opens. Enter sends it, and
  Shift+Enter starts a line. The clipboard is offered under the box and is
  sent only when you click it, or press Enter with the box empty. On the
  Translate page you can have the clipboard translated at once instead.
- **Another language, this time**: click the direction at the top left. The
  choice is for this text alone. Click **This time** to turn it into
  **Always**, and again to turn it back.
- Esc, a click elsewhere or the shortcut again closes the popup. The pin
  keeps it open.
- More than 8,000 characters are not sent before you agree. You can also
  send only the first 2,000.

### Which language

The language is recognized on this computer, without a network.

| The text is | It becomes |
| --- | --- |
| Chinese | English |
| English | Chinese |
| both | by its main language: Chinese when Chinese characters are at least three tenths of its Chinese characters and Latin words together |
| anything else, such as Japanese or French | Chinese, or the language chosen on the Translate page |

A language you keep replaces this rule. A text already in it goes the
automatic way.

## The shortcut

The Translate page records another shortcut. It needs Ctrl, Alt or Command,
unless it is a function key. The key is remembered by its place, so a
different layout keeps it. On Windows a layout switched inside an app counts
from the next time another window comes to the front.

- **VS Code** and its relatives open their terminal with Ctrl+\`. The popup
  asks once whether they should keep it.
- **Remote desktops and virtual machines** keep the shortcut, because a key
  pressed there belongs to the computer on screen. Remove them from the list
  on the Translate page to use it there too, or add other apps.
- When another program holds the shortcut, Windows refuses it and the page
  says so. macOS cannot tell, and both programs may answer. Some input
  methods, Rime among them, use Ctrl+\` too.
- Alt+D is not a good choice on a Mac with Windows shortcuts on: Isthmus
  turns it into “focus the address bar” in browsers.

## The service

### Liftgate

Isthmus looks for `lg` in its install folders and on `PATH`, and for the
gateway's state in `~/.liftgate` (or `LIFTGATE_HOME`). It then uses the
gateway that `lg` itself would, a remote one included, with nothing to fill
in. The model is Liftgate's title model unless you pick another. A stopped
gateway is started with `lg up`, which you can turn off.

Liftgate keeps the content of requests with few cache hits in its own
folder. That is most translations. Its dashboard can turn this off.

### A service of your own

Enter the address, the API key and the model. Requests go to
`<address>/responses` with streaming, and with `store: false`. A service
that only has Chat Completions does not work, and **Test connection** says
so. A service in your home or office network is asked directly. Any other
goes through the [proxy](updates.md#update-proxy) set in Settings › About.

## Permissions

On a Mac, reading a selection and replacing it need Accessibility, which
Isthmus has already when it handles your keyboard. Without it the popup
opens with the input box. An app that does not describe its selection also
needs **Paste from Other Apps** set to Always Allow for Isthmus (macOS 15.4
and later), since its text comes through the clipboard. Windows needs
nothing, but a program running as administrator does not let Isthmus read or
paste.

## Privacy

- Only the text you translate is sent, and only to the service you chose.
  A redirect to another server is refused.
- The API key is in the Keychain or the Windows Credential Manager, never in
  a file or a log. Changing the address to another server forgets it.
- What a password manager copies is never offered or sent. Nothing is read
  while a password field has the keyboard.
- An app that does not describe its selection is asked to copy it. The
  clipboard is put back right after, and the copy is not shared with paired
  devices. While file sharing runs, a copy that comes up to about two seconds
  late is undone as well, unless the popup is closed first. A clipboard that holds something
  which cannot be put back is left alone.
- **Replace** pastes through the clipboard and puts it back too. Where that
  is not possible, as on a Mac that does not let Isthmus read the clipboard
  on its own, the translation stays on it.
- Isthmus keeps no history. The text is gone when the popup closes.

## How it is built

| Part | Where |
| --- | --- |
| languages, settings, the key, finding Liftgate, the request | [`isthmus-translate`](../crates/isthmus-translate/src/lib.rs), which joins [a crate for each](architecture.md#crates) |
| borrowing the clipboard for a copy or a paste | [`isthmus-clipboard/src/borrow.rs`](../crates/isthmus-clipboard/src/borrow.rs) |
| the shortcut, the selection and the popup's window | [`Translator.swift`](../ui/macos/Runner/Translator.swift), [`translator*.cpp`](../ui/windows/runner/translator.cpp) |
| the request on the wire, the popup, the Translate page | [`ui/lib/src/translate`](../ui/lib/src/translate/popup_controller.dart), [`pages/translate`](../ui/lib/src/pages/translate/translate_page.dart) |

The popup is a second Flutter engine in the same process. It starts with the
first translation and stays, so later ones open at once. The runners start
it with `--translator-popup`. It registers no plugins and takes no change
hints, because both belong to the main window's engine. The language and the
proxy come with every text.

Rust prepares each request and never opens a connection. Dart sends it, as
it does for updates, and a translation counts as whole only after the
service's closing event. Only a whole one can replace the original.

### Channels

`isthmus/translator`, on the main engine:

| Call | Carries |
| --- | --- |
| `configure` | `code`, the modifiers, `keptBy` and `context`; answers `on`, `taken` or `off` |
| `pause` | whether a new shortcut is being recorded; answers the same |
| `open` | – ; opens the popup without a selection, answers once it shows |
| `openSettings` | from the runner: show the Translate page |

`isthmus/translator_popup`, on the popup's engine:

| Call | Carries |
| --- | --- |
| `open` | from the runner: `text`?, `knownEmpty`, `secure`, `editable`, `trusted`, `appId`, `appName`, `context` |
| `closed` | from the runner: the window is gone |
| `ready` | the Dart side listens |
| `show` | `selection`, `pointer` or `screen`; answers the height there is room for |
| `resize` | the content's height; the first one reveals the window |
| `close`, `pin`, `drag`, `openSettings` | – |
| `giveBack` | hides the popup; answers whether the app has the keyboard again |

### `translate.json`

In the data directory, beside `settings.json`. Unknown keys survive a
rewrite at every level. A file that cannot be read is reported and left
alone.

| Key | Holds |
| --- | --- |
| `enabled` | whether the shortcut is taken; on when unset |
| `shortcut` | `key` (a W3C code such as `Backquote`), `control`, `option`, `shift`, `command` |
| `provider` | `liftgate` or `custom` |
| `liftgate` | `model` (empty for the title model), `autoStart` |
| `custom` | `url`, `model` |
| `target` | the kept language, or null for the automatic rule |
| `otherTarget` | where any other language goes; `zh` when unset |
| `withoutSelection` | `ask` or `clipboard` |
| `remoteDesktops` | whether they keep the shortcut |
| `exceptions` | other apps that keep it: `id`, `name` |
| `vscodeAsked` | the question about VS Code has been answered |

## Limits

- Only the Responses API. Text only, and no history or glossary.
- The popup translates into Chinese, English, Japanese, Korean, French and
  German. It recognizes more.
- In a terminal, text is read only where the terminal describes its
  selection, or answers its copy keys.
