import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:isthmus_ui/src/common/locale_controller.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The user's choices about the app itself, including the language,
/// first launch, file drop corner and updater. Preference errors must
/// never prevent the app from launching.
class AppPrefs extends ChangeNotifier {
  AppPrefs({this.persist = true});

  /// Off in tests, which have no preference store.
  final bool persist;

  static const _onboardedKey = 'onboarded';
  static const _relaunchKey = 'accessibilityRelaunchAtMs';
  static const _autoUpdateKey = 'updateAutoCheck';
  static const _lastUpdateCheckKey = 'updateLastCheckMs';
  static const _announcedUpdateKey = 'updateAnnounced';
  static const _updateProxyKey = 'updateProxy';
  static const _dropCornerKey = 'dropCorner';

  /// Two automatic relaunches this close together mean the relaunch did not
  /// help: the second time the app asks the user instead of looping.
  static const relaunchCooldown = Duration(minutes: 3);

  /// Null follows the system language.
  Locale? locale;

  /// The window has been shown once. Until then the app opens its window at
  /// launch, so a new user sees what it is; after that it waits in the menu
  /// bar.
  bool onboarded = false;

  /// Allow a file drop at the top right of a display while the app is hidden.
  bool dropCorner = true;

  /// When the app last relaunched itself to apply a new Accessibility
  /// grant, or null.
  DateTime? lastAccessibilityRelaunch;

  /// Whether the app looks for a newer release on its own, about twice a
  /// day. Nothing is downloaded without the user.
  bool autoCheckUpdates = true;

  /// Read afresh for every update request, including automatic checks.
  UpdateProxy get updateProxy => _updateProxy;
  UpdateProxy _updateProxy = const UpdateProxy.environment();

  /// When it last did.
  DateTime? lastUpdateCheck;

  /// The newest version the user has been told about, so each is announced
  /// once.
  String? announcedUpdate;

  /// The app relaunched itself for Accessibility within [window]: the new
  /// instance shows its window so the user sees the grant took effect, and
  /// does not relaunch again.
  bool relaunchedWithin(Duration window, {DateTime? now}) {
    final last = lastAccessibilityRelaunch;
    if (last == null) return false;
    return (now ?? DateTime.now()).difference(last) < window;
  }

  /// Records an automatic relaunch before it happens.
  Future<void> markAccessibilityRelaunch({DateTime? now}) async {
    lastAccessibilityRelaunch = now ?? DateTime.now();
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _relaunchKey,
        lastAccessibilityRelaunch!.millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  Future<void> load() async {
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _updateProxy = switch (prefs.get(_updateProxyKey)) {
        null => const UpdateProxy.environment(),
        'direct' => const UpdateProxy.direct(),
        String address => UpdateProxy.custom(address),
        _ => const UpdateProxy.custom(''),
      };
      onboarded = prefs.getBool(_onboardedKey) ?? false;
      final relaunchMs = prefs.getInt(_relaunchKey);
      lastAccessibilityRelaunch = relaunchMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(relaunchMs);
      autoCheckUpdates = prefs.getBool(_autoUpdateKey) ?? true;
      final lastCheck = prefs.getInt(_lastUpdateCheckKey);
      lastUpdateCheck = lastCheck == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastCheck);
      announcedUpdate = prefs.getString(_announcedUpdateKey);
      dropCorner = prefs.getBool(_dropCornerKey) ?? true;
    } catch (_) {}
    locale = await LocaleController.load();
    notifyListeners();
  }

  /// The language actually shown.
  Locale get activeLocale =>
      locale ?? LocaleController.resolve(PlatformDispatcher.instance.locale);

  /// [next] null follows the system again.
  Future<void> setLocale(Locale? next) async {
    if (next == locale) return;
    locale = next;
    notifyListeners();
    if (!persist) return;
    await LocaleController.save(next);
  }

  Future<void> markOnboarded() async {
    if (onboarded) return;
    onboarded = true;
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_onboardedKey, true);
    } catch (_) {}
  }

  Future<void> setDropCorner(bool value) async {
    if (value == dropCorner) return;
    dropCorner = value;
    notifyListeners();
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_dropCornerKey, value);
    } catch (_) {}
  }

  Future<void> setAutoCheckUpdates(bool value) async {
    if (value == autoCheckUpdates) return;
    autoCheckUpdates = value;
    notifyListeners();
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoUpdateKey, value);
    } catch (_) {}
  }

  /// A single preference holds either the address or the direct choice.
  /// Returning to the default removes it, including any credentials. Only
  /// report success after the store has accepted the change.
  Future<bool> setUpdateProxy(UpdateProxy value) async {
    if (!value.valid) return false;
    if (persist) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = await switch (value.mode) {
          UpdateProxyMode.environment => prefs.remove(_updateProxyKey),
          UpdateProxyMode.direct => prefs.setString(_updateProxyKey, 'direct'),
          UpdateProxyMode.custom => prefs.setString(
            _updateProxyKey,
            value.address,
          ),
        };
        if (!saved) return false;
      } catch (_) {
        return false;
      }
    }
    _updateProxy = value;
    notifyListeners();
    return true;
  }

  Future<void> markUpdateCheck(DateTime at) async {
    lastUpdateCheck = at;
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_lastUpdateCheckKey, at.millisecondsSinceEpoch);
    } catch (_) {}
  }

  Future<void> markUpdateAnnounced(String version) async {
    announcedUpdate = version;
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_announcedUpdateKey, version);
    } catch (_) {}
  }
}
