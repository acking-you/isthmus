/// The translator (`crates/isthmus-translate`, camelCase).
library;

import 'package:isthmus_ui/src/ffi/models/clipboard.dart';
import 'package:isthmus_ui/src/ffi/models/json.dart';

/// A language the translator can name (`Language`). The first six can be
/// translated into; the rest are only recognized.
enum Language {
  zh,
  en,
  ja,
  ko,
  fr,
  de,
  es,
  it,
  pt,
  ru,
  uk,
  ar,
  he,
  el,
  th,
  hi,
  unknown;

  static const targets = [zh, en, ja, ko, fr, de];

  /// Null stays null: no language, rather than one nobody knows.
  static Language? parse(Object? raw) =>
      raw == null ? null : (values.asNameMap()[raw] ?? unknown);
}

/// Which service translates (`Provider`). Unknown reads as [liftgate].
enum TranslateProvider {
  liftgate,
  custom;

  static TranslateProvider parse(Object? raw) =>
      raw == 'custom' ? TranslateProvider.custom : TranslateProvider.liftgate;
}

/// A shortcut by the key's place and its modifiers (`Shortcut`). [key] is a
/// W3C code: `Backquote`, `KeyD`, `F4`.
class Shortcut {
  const Shortcut({
    required this.key,
    this.control = false,
    this.option = false,
    this.shift = false,
    this.command = false,
  });

  factory Shortcut.fromJson(Map<String, Object?> json) => Shortcut(
    key: jsonString(json['key'], standard.key),
    control: jsonBool(json['control'], false),
    option: jsonBool(json['option'], false),
    shift: jsonBool(json['shift'], false),
    command: jsonBool(json['command'], false),
  );

  static const standard = Shortcut(key: 'Backquote', control: true);

  final String key;
  final bool control;
  final bool option;
  final bool shift;
  final bool command;

  /// A function key works alone; any other key would be lost for typing.
  bool get valid =>
      control || option || command || RegExp(r'^F\d+$').hasMatch(key);

  /// The keycaps: a Mac's symbols in its menus' order, or a PC's words.
  List<String> labels({required bool mac}) => [
    if (control) mac ? '⌃' : 'Ctrl',
    if (option) mac ? '⌥' : 'Alt',
    if (shift) mac ? '⇧' : 'Shift',
    if (command) mac ? '⌘' : 'Win',
    _marks[key] ?? key.replaceFirst(RegExp('^(Key|Digit)'), ''),
  ];

  /// The shortcut as one word: `⌃``, `Ctrl+``.
  String label({required bool mac}) => labels(mac: mac).join(mac ? '' : '+');

  static const _marks = {
    'Backquote': '`',
    'Minus': '-',
    'Equal': '=',
    'BracketLeft': '[',
    'BracketRight': ']',
    'Backslash': r'\',
    'Semicolon': ';',
    'Quote': "'",
    'Comma': ',',
    'Period': '.',
    'Slash': '/',
  };

  @override
  bool operator ==(Object other) =>
      other is Shortcut &&
      other.key == key &&
      other.control == control &&
      other.option == option &&
      other.shift == shift &&
      other.command == command;

  @override
  int get hashCode => Object.hash(key, control, option, shift, command);
}

/// An app that keeps the shortcut (`AppException`), or one that could.
typedef TranslateApp = ({String id, String name});

/// The translator's choices (`TranslateSettings`). Like [Settings], it keeps
/// the JSON it was read from and edits copies of it.
class TranslateSettings {
  TranslateSettings(Map<String, Object?> json)
    : json = Map.unmodifiable(jsonCopy(json) as Map<String, Object?>);

  final Map<String, Object?> json;

  Map<String, Object?> get _liftgate => jsonMap(json['liftgate']);
  Map<String, Object?> get _custom => jsonMap(json['custom']);

  bool get enabled => jsonBool(json['enabled'], true);
  Shortcut get shortcut => json['shortcut'] is Map
      ? Shortcut.fromJson(jsonMap(json['shortcut']))
      : Shortcut.standard;
  TranslateProvider get provider => TranslateProvider.parse(json['provider']);

  /// Empty follows Liftgate's own fast model.
  String get liftgateModel => jsonString(_liftgate['model']);
  bool get autoStart => jsonBool(_liftgate['autoStart'], true);
  String get customUrl => jsonString(_custom['url']);
  String get customModel => jsonString(_custom['model']);

  /// The language the user keeps, or null for Chinese and English into
  /// each other.
  Language? get target => Language.parse(json['target']);
  Language get otherTarget => Language.parse(json['otherTarget']) ?? .zh;

  /// Without a selection the clipboard is translated at once.
  bool get useClipboard => json['withoutSelection'] == 'clipboard';
  bool get remoteDesktops => jsonBool(json['remoteDesktops'], true);
  bool get vscodeAsked => jsonBool(json['vscodeAsked'], false);
  List<TranslateApp> get exceptions => [
    for (final app in jsonList(json['exceptions']))
      (
        id: jsonString(jsonMap(app)['id']),
        name: jsonString(jsonMap(app)['name']),
      ),
  ];

  TranslateSettings _with(String key, Object? value) =>
      TranslateSettings({...json, key: value});

  TranslateSettings withEnabled(bool on) => _with('enabled', on);
  TranslateSettings withShortcut(Shortcut next) => _with('shortcut', {
    ...jsonMap(json['shortcut']),
    'key': next.key,
    'control': next.control,
    'option': next.option,
    'shift': next.shift,
    'command': next.command,
  });
  TranslateSettings withProvider(TranslateProvider next) =>
      _with('provider', next.name);
  TranslateSettings withLiftgate({String? model, bool? autoStart}) => _with(
    'liftgate',
    {..._liftgate, 'model': ?model, 'autoStart': ?autoStart},
  );
  TranslateSettings withCustom({String? url, String? model}) =>
      _with('custom', {..._custom, 'url': ?url, 'model': ?model});
  TranslateSettings withTarget(Language? next) => _with('target', next?.name);
  TranslateSettings withOtherTarget(Language next) =>
      _with('otherTarget', next.name);
  TranslateSettings withUseClipboard(bool on) =>
      _with('withoutSelection', on ? 'clipboard' : 'ask');
  TranslateSettings withRemoteDesktops(bool on) => _with('remoteDesktops', on);
  TranslateSettings withVscodeAsked() => _with('vscodeAsked', true);

  /// Excepts [apps] too. Rust drops one that is there already.
  TranslateSettings withExceptions(Iterable<TranslateApp> apps) =>
      _with('exceptions', [
        ...jsonList(json['exceptions']),
        for (final app in apps) {'id': app.id, 'name': app.name},
      ]);

  /// Drops every app shown as [name].
  TranslateSettings withoutException(String name) => _with('exceptions', [
    for (final app in jsonList(json['exceptions']))
      if (exceptionLabel((
            id: jsonString(jsonMap(app)['id']),
            name: jsonString(jsonMap(app)['name']),
          )) !=
          name)
        app,
  ]);

  /// What an excepted app is called.
  static String exceptionLabel(TranslateApp app) =>
      app.name.isEmpty ? app.id : app.name;

  @override
  bool operator ==(Object other) =>
      other is TranslateSettings && jsonEquals(other.json, json);

  @override
  int get hashCode => json.length;
}

/// Liftgate as it was found on this computer (`LiftgateView`).
typedef LiftgateInfo = ({String url, bool remote, String model, bool canStart});

/// The translator's snapshot (`TranslateStatus`). It says whether a key is
/// saved, never the key.
class TranslateStatus {
  TranslateStatus({
    required this.settings,
    this.supported = false,
    this.shortcutCode,
    this.keptBy = const [],
    this.codeEditors = const [],
    this.liftgate,
    this.keySaved = false,
    this.keyError,
  });

  factory TranslateStatus.fromJson(Map<String, Object?> json) {
    final found = json['liftgate'];
    final code = json['shortcutCode'];
    final keyError = json['keyError'];
    return TranslateStatus(
      settings: TranslateSettings(jsonMap(json['settings'])),
      supported: jsonBool(json['supported'], false),
      shortcutCode: code is num ? code.toInt() : null,
      keptBy: [for (final id in jsonList(json['keptBy'])) jsonString(id)],
      codeEditors: [
        for (final id in jsonList(json['codeEditors'])) jsonString(id),
      ],
      liftgate: found is Map
          ? (
              url: jsonString(found['url']),
              remote: jsonBool(found['remote'], false),
              model: jsonString(found['model']),
              canStart: jsonBool(found['canStart'], false),
            )
          : null,
      keySaved: jsonBool(json['keySaved'], false),
      keyError: keyError is String ? keyError : null,
    );
  }

  final TranslateSettings settings;
  final bool supported;

  /// The number the runner registers the shortcut's key by.
  final int? shortcutCode;

  /// The apps that keep the shortcut now; `*` ends a prefix.
  final List<String> keptBy;

  /// VS Code and its relatives, whose terminal opens with Ctrl+`.
  final List<String> codeEditors;
  final LiftgateInfo? liftgate;
  final bool keySaved;

  /// Why the system could not say whether a key is saved.
  final String? keyError;

  TranslateStatus withSettings(TranslateSettings next) => TranslateStatus(
    settings: next,
    supported: supported,
    shortcutCode: shortcutCode,
    keptBy: keptBy,
    codeEditors: codeEditors,
    liftgate: liftgate,
    keySaved: keySaved,
    keyError: keyError,
  );
}

/// One request to a translation service (`Request`), ready to be sent. The
/// key is in here, so it has no `toString`.
class TranslateRequest {
  const TranslateRequest({required this.url, required this.body, this.key});

  final Uri url;
  final Object? body;
  final String? key;
}

/// Which way a text goes (`Direction`).
class TranslateDirection {
  const TranslateDirection({
    required this.source,
    required this.target,
    this.mixed = false,
    this.automatic = true,
  });

  final Language source;
  final Language target;

  /// Another language takes up a noticeable part of the text.
  final bool mixed;

  /// The automatic rule chose the target, rather than the user.
  final bool automatic;
}

/// A text ready to be sent, and the service it goes to (`Translation`).
class Translation {
  const Translation({
    required this.request,
    required this.provider,
    required this.base,
    required this.model,
    this.direction,
    this.health,
    this.autoStart = false,
  });

  factory Translation.fromJson(Map<String, Object?> json) {
    final request = jsonMap(json['request']);
    final service = jsonMap(json['service']);
    final direction = json['direction'];
    final source = direction is Map ? jsonMap(direction['source']) : null;
    final key = request['key'];
    final health = service['health'];
    return Translation(
      request: TranslateRequest(
        url: Uri.parse(jsonString(request['url'])),
        body: request['body'],
        key: key is String ? key : null,
      ),
      provider: TranslateProvider.parse(service['provider']),
      base: Uri.parse(jsonString(service['base'])),
      model: jsonString(service['model']),
      health: health is String ? Uri.parse(health) : null,
      autoStart: jsonBool(service['autoStart'], false),
      direction: direction is Map && source != null
          ? TranslateDirection(
              source: Language.parse(source['language']) ?? Language.unknown,
              mixed: jsonBool(source['mixed'], false),
              target: Language.parse(direction['target']) ?? Language.unknown,
              automatic: jsonBool(direction['automatic'], true),
            )
          : null,
    );
  }

  final TranslateRequest request;
  final TranslateProvider provider;

  /// The API's base address; its models are listed at `/models`.
  final Uri base;
  final String model;

  /// Null for a check of the service.
  final TranslateDirection? direction;

  /// Answers at once when a Liftgate gateway is up.
  final Uri? health;

  /// A stopped gateway may be started without asking.
  final bool autoStart;
}

/// Text taken off the clipboard (`Taken`).
class TakenText {
  const TakenText({this.text, this.access, this.concealed = false});

  factory TakenText.fromJson(Map<String, Object?> json) {
    final text = json['text'];
    final access = json['access'];
    return TakenText(
      text: text is String ? text : null,
      access: access == null ? null : ClipboardAccess.parse(access),
      concealed: jsonBool(json['concealed'], false),
    );
  }

  final String? text;

  /// Whether macOS lets the clipboard be read without asking the user.
  final ClipboardAccess? access;

  /// A password manager put it there: it is never offered.
  final bool concealed;
}
