/// The popup's window as its Dart side sees it: the runner puts it beside
/// the selection, sizes it and gives the keyboard back
/// (`Translator.swift`, `translator_popup.cpp`).
library;

import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter/services.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';

/// The argument the runners start the popup's engine with.
const translatorPopupArgument = '--translator-popup';

/// Where the popup opens.
enum PopupAnchor { selection, pointer, screen }

/// What the runner found when the shortcut was pressed, and what the main
/// app passes along, since the popup's engine has no preferences.
class PopupRequest {
  const PopupRequest({
    this.text,
    this.knownEmpty = false,
    this.secure = false,
    this.editable = false,
    this.trusted = true,
    this.appId = '',
    this.appName = '',
    this.locale,
    this.proxy = const UpdateProxy.environment(),
  });

  factory PopupRequest.fromJson(Map<Object?, Object?> json) {
    final context = json['context'];
    final shared = context is Map ? context : const <Object?, Object?>{};
    final text = json['text'];
    final locale = shared['locale'];
    return PopupRequest(
      text: text is String ? text : null,
      knownEmpty: json['knownEmpty'] == true,
      secure: json['secure'] == true,
      editable: json['editable'] == true,
      trusted: json['trusted'] != false,
      appId: '${json['appId'] ?? ''}',
      appName: '${json['appName'] ?? ''}',
      locale: locale is String ? Locale(locale) : null,
      proxy: switch (shared['proxy']) {
        'direct' => const UpdateProxy.direct(),
        final String address => UpdateProxy.custom(address),
        _ => const UpdateProxy.environment(),
      },
    );
  }

  /// What the main app sends the runner as `context`.
  static Map<String, Object?> context(Locale locale, UpdateProxy proxy) => {
    'locale': locale.languageCode,
    'proxy': switch (proxy.mode) {
      UpdateProxyMode.environment => null,
      UpdateProxyMode.direct => 'direct',
      UpdateProxyMode.custom => proxy.address,
    },
  };

  /// The selection, when the app in front described it.
  final String? text;

  /// The app said that nothing is selected, so copying is pointless.
  final bool knownEmpty;

  /// A password field had the keyboard.
  final bool secure;

  /// The selection can be replaced.
  final bool editable;

  /// The system lets Isthmus read selections and press keys.
  final bool trusted;
  final String appId;
  final String appName;
  final Locale? locale;
  final UpdateProxy proxy;
}

/// The popup's window. An interface, so tests need no runner.
abstract interface class PopupHost {
  /// Hears every press of the shortcut, and the window being closed from
  /// outside: by the shortcut again, or by losing the keyboard.
  void listen({
    required void Function(PopupRequest request) onOpen,
    required void Function() onClosed,
  });

  /// Puts the window up; answers how tall it may grow there.
  Future<double> show(PopupAnchor anchor);

  /// Follows the content. The first call reveals the window.
  Future<void> resize(double height);
  Future<void> close();
  Future<void> pin(bool pinned);

  /// The pointer went down on the header: the window follows it.
  Future<void> drag();

  /// Closes, and answers whether the app the text came from has the
  /// keyboard again.
  Future<bool> giveBack();

  /// Closes, and shows the main window on the Translate page.
  Future<void> openSettings();
}

/// [PopupHost] over the runner's method channel.
class ChannelPopupHost implements PopupHost {
  const ChannelPopupHost();

  static const _channel = MethodChannel('isthmus/translator_popup');

  @override
  void listen({
    required void Function(PopupRequest request) onOpen,
    required void Function() onClosed,
  }) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'open':
          onOpen(PopupRequest.fromJson(call.arguments as Map));
        case 'closed':
          onClosed();
      }
    });
    unawaited(_channel.invokeMethod<void>('ready'));
  }

  @override
  Future<double> show(PopupAnchor anchor) async =>
      await _channel.invokeMethod<double>('show', anchor.name) ?? 0;

  @override
  Future<void> resize(double height) =>
      _channel.invokeMethod<void>('resize', height);

  @override
  Future<void> close() => _channel.invokeMethod<void>('close');

  @override
  Future<void> pin(bool pinned) => _channel.invokeMethod<void>('pin', pinned);

  @override
  Future<void> drag() => _channel.invokeMethod<void>('drag');

  @override
  Future<bool> giveBack() async =>
      await _channel.invokeMethod<bool>('giveBack') ?? false;

  @override
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');
}
