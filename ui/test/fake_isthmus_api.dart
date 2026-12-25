import 'dart:async';

import 'package:isthmus_ui/src/ffi/isthmus_api.dart';

/// A status as Rust would send it, with the fields a test cares about.
Map<String, Object?> statusJson({
  String accessibility = 'granted',
  bool enabled = false,
  bool anotherInstance = false,
  String keyboardTap = 'running',
  String mouseTap = 'running',
  bool secureInput = false,
  Map<String, Object?>? frontApp,
  List<Map<String, Object?>> issues = const [],
  String backend = 'full',
  int keyboardsMapped = 1,
  int miceTuned = 1,
}) => {
  'version': '0.1.0',
  'enabled': enabled,
  'running': enabled,
  'anotherInstance': anotherInstance,
  'permissions': {'accessibility': accessibility},
  'keyboardTap': keyboardTap,
  'mouseTap': mouseTap,
  'secureInput': secureInput,
  'hid': {
    'backend': backend,
    'keyboardsMapped': keyboardsMapped,
    'miceTuned': miceTuned,
  },
  'frontApp': frontApp,
  'hidProfile': 'windows',
  'issues': issues,
};

/// A front app as Rust would send it.
Map<String, Object?> appJson(
  String bundleId,
  String name, {
  String appClass = 'standard',
}) => {
  'bundleId': bundleId,
  'name': name,
  'pid': 42,
  'profile': {'class': appClass, 'traits': <String, Object?>{}},
};

/// A device entry as Rust would send it.
Map<String, Object?> deviceJson(
  String id,
  String kind, {
  String name = 'Device',
  String manufacturer = 'Maker',
  bool connected = true,
  bool viaKvm = false,
  String detectedLayout = 'pc',
  String confidence = 'medium',
  bool hasModeSwitch = false,
}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'manufacturer': manufacturer,
  'vendorId': 1,
  'productId': 2,
  'transport': 'USB',
  'builtIn': false,
  'services': [1],
  'detectedLayout': detectedLayout,
  'layoutConfidence': confidence,
  'viaKvm': viaKvm,
  'hasModeSwitch': hasModeSwitch,
  'connected': connected,
  'layout': detectedLayout,
  'applied': true,
};

/// File sharing's snapshot as Rust would send it.
Map<String, Object?> linkJson({
  String name = 'Studio Mac',
  List<Map<String, Object?>> peers = const [],
  Map<String, Object?>? pairing,
  List<Map<String, Object?>> transfers = const [],
  Map<String, Object?> clipboard = const {'enabled': true, 'last': null},
  String clipboardAccess = 'allowed',
}) => {
  'me': {
    'id': 'fedcba9876543210',
    'name': name,
    'os': 'macos',
    'port': 47821,
    'paths': [
      {'interface': 'en8', 'address': '169.254.149.93', 'kind': 'direct'},
      {'interface': 'en1', 'address': '192.168.21.37', 'kind': 'lan'},
    ],
  },
  'receiveDir': '/Users/someone/Downloads',
  'receiveDirChosen': false,
  'peers': peers,
  'pairing': pairing,
  'transfers': transfers,
  'clipboard': clipboard,
  'clipboardAccess': {
    'supported': true,
    'access': clipboardAccess,
    'blocked': 0,
  },
};

/// Another device as Rust would send it.
Map<String, Object?> peerJson(
  String id,
  String name, {
  bool paired = true,
  bool online = true,
  String os = 'windows',
  String? connection = 'direct',
  List<String> routes = const ['direct', 'lan'],
}) => {
  'id': id,
  'name': name,
  'os': os,
  'paired': paired,
  'online': online,
  'connection': paired && online && connection != null
      ? {'kind': connection, 'interface': 'en8', 'address': '169.254.1.2'}
      : null,
  'routes': routes,
};

/// A transfer as Rust would send it.
Map<String, Object?> transferJson(
  String id, {
  String direction = 'send',
  String state = 'running',
  String name = 'Project',
  int total = 2000000,
  int done = 500000,
  String? failure,
  String? savedTo,
  Map<String, Object?>? retry,
}) => {
  'id': id,
  'peerId': '0123456789abcdef',
  'peerName': 'Desk PC',
  'direction': direction,
  'name': name,
  'files': 3,
  'totalBytes': total,
  'doneBytes': done,
  'bytesPerSecond': 1500000,
  'state': state,
  'path': 'direct',
  'failure': failure,
  'retry': retry,
  'savedTo': savedTo,
  'startedAt': 0,
};

/// The translator's snapshot as Rust would send it.
Map<String, Object?> translateJson({
  Map<String, Object?> settings = const {},
  Map<String, Object?>? liftgate = const {
    'url': 'http://127.0.0.1:8787',
    'remote': false,
    'model': 'quick-model',
    'canStart': true,
  },
  bool keySaved = false,
}) => {
  'supported': true,
  'settings': settings,
  'shortcutCode': 41,
  'keptBy': <String>['com.example.remote'],
  'codeEditors': <String>['com.microsoft.VSCode', 'com.vscodium*'],
  'liftgate': liftgate,
  'keySaved': keySaved,
  'keyError': null,
};

/// An [IsthmusApiClient] that answers from memory instead of over FFI.
/// Every method is implemented: the interface makes a forgotten one a
/// compile error rather than a call that escapes to the FFI.
class FakeIsthmusApi implements IsthmusApiClient {
  FakeIsthmusApi({
    Map<String, Object?>? status,
    Map<String, Object?> settings = const {},
    List<Map<String, Object?>> devices = const [],
    List<Map<String, Object?>> runningApps = const [],
    this.login = LoginItem.disabled,
    Map<String, Object?>? link,
    Map<String, Object?>? translate,
  }) : link = link ?? linkJson(),
       translate = translate ?? translateJson(),
       current = Status(status ?? statusJson()),
       stored = Settings(settings),
       devicesNow = [for (final d in devices) DeviceEntry.fromJson(d)],
       apps = [for (final a in runningApps) FrontApp.fromJson(a)];

  /// What `status` answers.
  Status current;

  /// The settings as "saved".
  Settings stored;

  /// What `devices` answers.
  List<DeviceEntry> devicesNow;

  /// What `running_apps` answers.
  List<FrontApp> apps;
  LoginItem login;

  /// What `link_status` answers, as JSON a test may edit.
  Map<String, Object?> link;

  /// What `translate_status` answers, as JSON a test may edit.
  Map<String, Object?> translate;

  /// What `translate_copy` and `translate_clipboard` take.
  TakenText selection = const TakenText();
  TakenText clipboard = const TakenText(access: ClipboardAccess.allowed);

  /// Whether `translate_paste` reaches the app.
  bool pastes = true;

  /// What `translate_apps` answers.
  List<TranslateApp> translatable = const [];

  /// Every call, in order, so a test asserts what the view asked for rather
  /// than only what it drew. Ops with arguments carry them: `preset_apply
  /// windows all`, `permission_request accessibility`.
  final List<String> calls = [];

  /// The settings each `settings_set` was sent, in order.
  final List<Map<String, Object?>> saved = [];

  /// Ops that fail, with the code they fail with, until removed.
  final Map<String, String> failing = {};

  /// When set, every write waits for it, so a test can see the optimistic
  /// state and queue writes behind each other.
  Completer<void>? writeGate;

  /// When set, `start` waits for it, so a test can act while the service is
  /// still starting, as the tray lets the user do.
  Completer<void>? startGate;

  /// What `permission_request` turns the permission into.
  String grantsTo = 'granted';

  void _check(String op) {
    calls.add(op);
    final code = failing[op.split(' ').first];
    if (code != null) throw IsthmusCallException('$op refused', code: code);
  }

  Future<void> _gate() async {
    final gate = writeGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<Status> start() async {
    final gate = startGate;
    if (gate != null) await gate.future;
    _check('start');
    return current;
  }

  @override
  Future<Status> status() async {
    _check('status');
    return current;
  }

  @override
  Future<Settings> settings() async {
    _check('settings_get');
    return stored;
  }

  @override
  Future<Settings> saveSettings(Settings next) async {
    await _gate();
    _check('settings_set');
    saved.add(next.json);
    stored = Settings(next.json);
    return stored;
  }

  @override
  Future<Settings> applyPreset(Preset preset, PresetTarget target) async {
    await _gate();
    _check('preset_apply ${preset.name} ${target.name}');
    stored = stored.withPreset(preset, target);
    return stored;
  }

  @override
  Future<List<DeviceEntry>> devices() async {
    _check('devices');
    return devicesNow;
  }

  @override
  Future<List<FrontApp>> runningApps() async {
    _check('running_apps');
    return apps;
  }

  @override
  Future<Status> requestPermission(PermissionKind kind) async {
    _check('permission_request ${kind.name}');
    current = Status({
      ...current.json,
      'permissions': {'accessibility': grantsTo},
    });
    return current;
  }

  @override
  Future<void> openSettingsPane(SettingsPane pane) async {
    _check('open_settings_pane ${pane.name}');
  }

  @override
  Future<Settings> restore() async {
    await _gate();
    _check('restore');
    stored = stored.withEnabled(false);
    return stored;
  }

  /// The keyboard whose mapping is lifted now, if any.
  String? probing;

  @override
  Future<void> beginLayoutProbe(String deviceId) async {
    _check('layout_probe_begin $deviceId');
    probing = deviceId;
  }

  @override
  Future<void> endLayoutProbe() async {
    _check('layout_probe_end');
    probing = null;
  }

  @override
  Future<LoginItem> loginItem() async {
    _check('login_item_get');
    return login;
  }

  @override
  Future<LoginItem> setLoginItem(bool enabled) async {
    _check('login_item_set $enabled');
    login = enabled ? LoginItem.enabled : LoginItem.disabled;
    return login;
  }

  @override
  Future<void> shutdown() async {
    _check('shutdown');
  }

  @override
  Future<LinkStatus> linkStatus() async {
    _check('link_status');
    return LinkStatus.fromJson(link);
  }

  @override
  Future<void> linkPair(String peerId) async => _check('link_pair $peerId');

  @override
  Future<void> linkPairAddress(String address) async =>
      _check('link_pair_address $address');

  @override
  Future<void> linkPairCode(String code) async =>
      _check('link_pair_code $code');

  @override
  Future<void> linkPairCancel() async => _check('link_pair_cancel');

  @override
  Future<void> linkPairAccept() async => _check('link_pair_accept');

  @override
  Future<void> linkUnpair(String peerId) async => _check('link_unpair $peerId');

  @override
  Future<String> linkSend(String peerId, List<String> paths) async {
    _check('link_send $peerId ${paths.join('|')}');
    await _gate();
    return 'sent-1';
  }

  @override
  Future<void> linkTransferCancel(String id) async =>
      _check('link_transfer_cancel $id');

  @override
  Future<void> linkTransfersClear() async => _check('link_transfers_clear');

  @override
  Future<LinkStatus> linkRename(String name) async {
    _check('link_rename $name');
    link = {
      ...link,
      'me': {...(link['me'] as Map<String, Object?>), 'name': name},
    };
    return LinkStatus.fromJson(link);
  }

  @override
  Future<void> linkReveal([String? id]) async =>
      _check('link_reveal ${id ?? '-'}');

  @override
  Future<LinkStatus> linkReceiveDirSet([String? path]) async {
    _check('link_receive_dir_set ${path ?? '-'}');
    link = {
      ...link,
      'receiveDir': path ?? '/Users/someone/Downloads',
      'receiveDirChosen': path != null,
    };
    return LinkStatus.fromJson(link);
  }

  @override
  Future<LinkStatus> linkClipboardSet(bool enabled) async {
    _check('link_clipboard_set $enabled');
    link = {
      ...link,
      'clipboard': {'enabled': enabled, 'last': null},
    };
    return LinkStatus.fromJson(link);
  }

  @override
  Future<void> clipboardRequestAccess() async =>
      _check('clipboard_request_access');

  /// Keep-awake as the library reports it.
  AwakeStatus awake = const AwakeStatus(
    enabled: false,
    active: false,
    supported: true,
  );

  @override
  Future<AwakeStatus> awakeStatus() async {
    _check('awake_status');
    return awake;
  }

  @override
  Future<AwakeStatus> setAwake(bool enabled) async {
    _check('awake_set $enabled');
    return awake = AwakeStatus(
      enabled: enabled,
      active: enabled,
      supported: true,
    );
  }

  @override
  Future<TranslateStatus> translateStatus() async {
    _check('translate_status');
    return TranslateStatus.fromJson(translate);
  }

  @override
  Future<TranslateStatus> translateSave(TranslateSettings settings) async {
    await _gate();
    _check('translate_settings_set');
    translate = {...translate, 'settings': settings.json};
    return TranslateStatus.fromJson(translate);
  }

  /// The key is not in [calls]: whether there is one is all a view knows.
  @override
  Future<TranslateStatus> translateSetKey(String? key) async {
    _check('translate_key_set ${key == null ? '-' : 'saved'}');
    translate = {...translate, 'keySaved': key != null};
    return TranslateStatus.fromJson(translate);
  }

  /// The rule for a language, as short as a test needs it: Chinese when it
  /// starts with a Chinese character.
  @override
  Future<Translation> translatePrepare({String? text, Language? target}) async {
    _check('translate_prepare ${text ?? '-'} ${target?.name ?? '-'}');
    final settings = TranslateStatus.fromJson(translate).settings;
    final custom = settings.provider == TranslateProvider.custom;
    final base = custom ? settings.customUrl : 'http://127.0.0.1:8787/v1';
    final chinese = (text ?? '').startsWith(RegExp('[\u4e00-\u9fff]'));
    final chosen = target ?? settings.target;
    return Translation.fromJson({
      'request': {
        'url': '$base/responses',
        'key': null,
        'body': {'text': text},
      },
      'direction': text == null
          ? null
          : {
              'source': {'language': chinese ? 'zh' : 'en', 'mixed': false},
              'target': (chosen ?? (chinese ? Language.en : Language.zh)).name,
              'automatic': chosen == null,
            },
      'service': {
        'provider': settings.provider.name,
        'base': base,
        'model': custom ? settings.customModel : 'quick-model',
        'health': custom ? null : 'http://127.0.0.1:8787/healthz',
        'autoStart': !custom && settings.autoStart,
      },
    });
  }

  @override
  Future<void> translateStartLiftgate() async =>
      _check('translate_liftgate_start');

  @override
  Future<List<TranslateApp>> translateApps() async {
    _check('translate_apps');
    return translatable;
  }

  @override
  Future<TakenText> translateCopy() async {
    _check('translate_copy');
    return selection;
  }

  @override
  Future<TakenText> translateClipboard({bool ask = false}) async {
    _check('translate_clipboard ${ask ? 'ask' : '-'}');
    return clipboard;
  }

  @override
  Future<void> translateOwnCopy() async => _check('translate_own_copy');

  @override
  Future<bool> translatePaste(String text) async {
    _check('translate_paste $text');
    return pastes;
  }

  /// Signatures `update_verify` accepts: the message's text.
  final Set<String> validSignatures = {};

  @override
  Future<bool> verifySignature({
    required List<int> message,
    required List<int> signature,
    required List<int> publicKey,
  }) async {
    _check('update_verify');
    return validSignatures.contains(String.fromCharCodes(signature));
  }
}

/// A Mac with something on every card: a missing permission, Secure Input,
/// issues, keyboards through a KVM, a mouse of its own, a trackpad, a rule.
FakeIsthmusApi busyApi() => FakeIsthmusApi(
  link: linkJson(
    peers: [
      peerJson('0123456789abcdef', 'Desk PC'),
      peerJson(
        '2222333344445555',
        'MacBook Air',
        os: 'macos',
        online: false,
        routes: const [],
      ),
      peerJson(
        '6666777788889999',
        'Studio PC',
        paired: false,
        routes: const ['lan'],
      ),
    ],
    pairing: {
      'role': 'incoming',
      'peerId': '6666777788889999',
      'peerName': 'Studio PC',
      'peerOs': 'windows',
      'code': '482913',
      'stage': 'code',
    },
    transfers: [
      transferJson(
        't1',
        name: 'Quarterly report.pdf',
        total: 48000000,
        done: 31000000,
      ),
      transferJson(
        't2',
        direction: 'receive',
        state: 'done',
        name: 'Holiday photos',
        total: 820000000,
        done: 820000000,
        savedTo: '/Users/someone/Downloads/Holiday photos',
      ),
      transferJson('t3', state: 'retrying', name: 'build.zip'),
    ],
  ),
  status: statusJson(
    accessibility: 'denied',
    secureInput: true,
    keyboardTap: 'needsPermission',
    mouseTap: 'failed',
    backend: 'limited',
    frontApp: appJson(
      'com.jetbrains.intellij',
      'IntelliJ IDEA Ultimate Edition',
      appClass: 'nativeCtrl',
    ),
    issues: [
      {'kind': 'karabinerActive'},
      {'kind': 'systemModifierKeys', 'device': 'Keychron K8 Pro Wireless'},
      {'kind': 'foreignPointerTool', 'name': 'Logitech G HUB'},
      {'kind': 'relaunchNeeded'},
      {'kind': 'restorePending', 'count': 3},
    ],
  ),
  settings: {
    'enabled': true,
    'keyboard': {
      'groups': {'editing': false},
      'appRules': [
        {
          'bundleId': 'com.parallels.desktop.console.with.a.long.id',
          'class': 'passthrough',
        },
      ],
    },
    'mouse': {
      'devices': [
        {
          'id': 'mouse:1',
          'name': 'MX Master 3S',
          'profile': {'linesPerNotch': 5},
        },
      ],
    },
  },
  devices: [
    deviceJson(
      'kbd:1',
      'keyboard',
      name: 'HKS201 KVM Switch Emulated Keyboard With A Long Name',
      manufacturer: 'TESmart',
      viaKvm: true,
      confidence: 'low',
    ),
    deviceJson(
      'kbd:2',
      'keyboard',
      name: 'Apple Internal Keyboard / Trackpad',
      detectedLayout: 'mac',
      confidence: 'high',
      connected: false,
    ),
    deviceJson(
      'mouse:1',
      'mouse',
      name: 'MX Master 3S',
      manufacturer: 'Logitech',
    ),
    deviceJson('tp:1', 'trackpad', name: 'Magic Trackpad'),
  ],
  login: LoginItem.requiresApproval,
);
