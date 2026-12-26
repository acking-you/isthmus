import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/desktop/drop_artwork.dart';
import 'package:isthmus_ui/src/state/app_prefs.dart';
import 'package:isthmus_ui/src/state/link_store.dart';

/// Native drop targets keep working without a Flutter frame. Configure them
/// only while this instance owns file sharing, even with no peers paired yet.
class DropCorner with WidgetsBindingObserver {
  DropCorner({required this.prefs, required this.link, required this.onDrop}) {
    _channel.setMethodCallHandler(_handle);
    WidgetsBinding.instance.addObserver(this);
    prefs.addListener(_sync);
    link.addListener(_sync);
    _sync();
  }

  static const _channel = MethodChannel('isthmus/drop_corner');
  final AppPrefs prefs;
  final LinkStore link;
  final ValueChanged<List<String>> onDrop;
  Locale? _locale;

  @override
  void didChangeLocales(List<Locale>? locales) => _sync();

  void _sync() {
    final active =
        prefs.dropCorner && link.status != null && link.error == null;
    final locale = active ? prefs.activeLocale : null;
    if (_locale == locale) return;
    _locale = locale;
    unawaited(_configure(locale));
  }

  Future<void> _configure(Locale? locale) async {
    final text = locale == null ? null : lookupAppLocalizations(locale);
    try {
      final images = text == null ? null : await dropArtwork(text);
      // Rendering can finish after a language change or after disabling.
      if (_locale != locale) return;
      await _channel.invokeMethod<void>('configure', images);
    } on MissingPluginException {
      // Window drops still work on a runner without a screen corner.
    } on PlatformException catch (error) {
      debugPrint('Could not configure the drop corner: ${error.code}');
    } on Exception {
      // A renderer without a drawable surface should not break sharing.
      debugPrint('Could not draw the drop corner');
    }
  }

  Future<void> _handle(MethodCall call) async {
    // Ignore a delivery already in flight when the corner was turned off.
    if (_locale == null || call.method != 'drop') return;
    final items = call.arguments;
    if (items is! List) return;
    final paths = [
      for (final path in items.whereType<String>())
        if (!path.contains('\x00') && File(path).isAbsolute) path,
    ];
    if (paths.isNotEmpty) onDrop(paths);
  }

  void dispose() {
    prefs.removeListener(_sync);
    link.removeListener(_sync);
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    if (_locale != null) {
      _locale = null;
      unawaited(_configure(null));
    }
  }
}
