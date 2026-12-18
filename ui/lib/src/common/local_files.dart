import 'dart:async';

import 'package:flutter/services.dart';

/// File pickers and small, local previews work even with the corner disabled.
/// The transfer service only sees the selection when the user presses Send.
class LocalFiles {
  static const _channel = MethodChannel('isthmus/files');

  static Future<List<String>> pick({required bool folders}) async =>
      await _channel.invokeListMethod<String>('pick', folders) ?? const [];

  static Future<FilePreview> _preview(String path) async {
    try {
      final data = await _channel.invokeMapMethod<String, Object?>(
        'preview',
        path,
      );
      return FilePreview(
        folder: data?['folder'] == true,
        bytes: data?['bytes'] as int?,
        thumbnail: data?['thumbnail'] as Uint8List?,
      );
    } on PlatformException {
      // The file may already be gone, on a disconnected volume or locked.
    } on MissingPluginException {
      // An older host can still display and send files by name.
    }
    return const FilePreview();
  }
}

class FilePreview {
  const FilePreview({this.folder = false, this.bytes, this.thumbnail});

  final bool folder;
  final int? bytes;
  final Uint8List? thumbnail;
}

/// Request only tiles built by the lazy list. Fast scrolling must not start
/// a system thumbnail generator for every file the user scrolls past.
class PreviewCache {
  final _cache = <String, Future<FilePreview>>{};
  final _waiting = <String, Completer<FilePreview>>{};
  int _running = 0;

  Future<FilePreview> lookup(String path) {
    final hit = _cache.remove(path);
    if (hit != null) return _cache[path] = hit;
    if (_cache.length >= 32) remove(_cache.keys.first);
    final result = Completer<FilePreview>();
    _cache[path] = result.future;
    _waiting[path] = result;
    _start();
    return result.future;
  }

  void _start() {
    while (_running < 4 && _waiting.isNotEmpty) {
      final path = _waiting.keys.first;
      final result = _waiting.remove(path)!;
      _running++;
      result.complete(
        LocalFiles._preview(path).whenComplete(() {
          _running--;
          _start();
        }),
      );
    }
  }

  void remove(String path) {
    _cache.remove(path);
    _waiting.remove(path)?.complete(const FilePreview());
  }

  void dispose() {
    _cache.clear();
    for (final request in _waiting.values) {
      request.complete(const FilePreview());
    }
    _waiting.clear();
  }
}
