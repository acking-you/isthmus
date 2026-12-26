/// The runner's side of the translator for the main app: the global
/// shortcut and the popup's window (`Translator.swift`, `translator.cpp`).
library;

import 'package:flutter/services.dart';

/// How the shortcut stands with the system.
enum ShortcutState {
  on,

  /// Another program or the system holds it.
  taken,
  off;

  static ShortcutState parse(String? raw) =>
      values.asNameMap()[raw] ?? ShortcutState.off;
}

/// An interface, so tests take no shortcut from the system they run on.
abstract interface class TranslatorRunner {
  /// Hears the popup asking for the settings.
  void listen({required void Function() onOpenSettings});

  /// Takes the shortcut in [choices], or with null lets go of it.
  Future<ShortcutState> configure(Map<String, Object?>? choices);

  /// Lets go of the shortcut while a new one is recorded, or takes it back.
  Future<ShortcutState> pause(bool paused);

  /// Opens the popup without a selection.
  Future<void> open();
}

/// [TranslatorRunner] over the runner's method channel.
class ChannelTranslatorRunner implements TranslatorRunner {
  const ChannelTranslatorRunner();

  static const _channel = MethodChannel('isthmus/translator');

  @override
  void listen({required void Function() onOpenSettings}) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'openSettings') onOpenSettings();
      });

  @override
  Future<ShortcutState> configure(Map<String, Object?>? choices) async =>
      ShortcutState.parse(
        await _channel.invokeMethod<String>('configure', choices),
      );

  @override
  Future<ShortcutState> pause(bool paused) async =>
      ShortcutState.parse(await _channel.invokeMethod<String>('pause', paused));

  @override
  Future<void> open() => _channel.invokeMethod<void>('open');
}
