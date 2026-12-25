import 'dart:async';

import 'package:flutter/services.dart';

/// File pickers and small, local previews work even with the corner disabled.
/// The transfer service only sees the selection when the user presses Send.
class LocalFiles {
  static const _channel = MethodChannel('isthmus/files');

  static Future<List<String>> pick({required bool folders}) async =>
      await _channel.invokeListMethod<String>('pick', folders) ?? const [];

  /// One existing or new folder to receive files in, or null when canceled.
  static Future<String?> pickFolder() =>
      _channel.invokeMethod<String>('pickFolder');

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

/// Retain previews exactly while their tiles are mounted. A grid and a list
/// can share the same request for one frame when switching layouts. A fixed
/// eviction limit would drop visible tiles on a tall display.
class PreviewCache {
  final _cache = <String, _PreviewRequest>{};
  final _waiting = <String>{};
  int _running = 0;

  Future<FilePreview> acquire(String path) {
    final request = _cache.putIfAbsent(path, _PreviewRequest.new);
    if (request.users++ == 0) _waiting.add(path);
    _start();
    return request.result.future;
  }

  void release(String path) {
    final request = _cache[path]!;
    if (--request.users > 0) return;
    _cache.remove(path);
    // A fast scroll can retire a tile before its preview even starts.
    if (_waiting.remove(path)) request.result.complete(const FilePreview());
  }

  void _start() {
    while (_running < 4 && _waiting.isNotEmpty) {
      final path = _waiting.first;
      _waiting.remove(path);
      _running++;
      _cache[path]!.result.complete(
        LocalFiles._preview(path).whenComplete(() {
          _running--;
          _start();
        }),
      );
    }
  }
}

class _PreviewRequest {
  final result = Completer<FilePreview>();
  int users = 0;
}
