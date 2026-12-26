import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The icon and color that stand for a file without a thumbnail, chosen by
/// its lowercase extension [ext]. A folder has its own whatever its name.
(IconData, Color) fileKindArt(String ext, {required bool folder}) =>
    switch (ext) {
      _ when folder => (AppIcons.folder, const Color(0xFFE5A137)),
      'mov' ||
      'mp4' ||
      'avi' ||
      'm4v' ||
      'mkv' ||
      'webm' => (AppIcons.movie, const Color(0xFF8864D8)),
      'png' ||
      'gif' ||
      'jpg' ||
      'jpeg' ||
      'heif' ||
      'heic' ||
      'bmp' ||
      'webp' ||
      'tiff' => (AppIcons.photo, const Color(0xFF398DDA)),
      'mp3' ||
      'wav' ||
      'aac' ||
      'm4a' ||
      'flac' => (AppIcons.audio, const Color(0xFFD25C95)),
      'zip' ||
      'gz' ||
      'tar' ||
      '7z' ||
      'rar' => (AppIcons.archive, const Color(0xFFCB8A3E)),
      'xls' ||
      'xlsx' ||
      'csv' ||
      'numbers' => (AppIcons.spreadsheet, const Color(0xFF349976)),
      'pdf' ||
      'ppt' ||
      'pptx' ||
      'key' => (AppIcons.document, const Color(0xFFDA5B54)),
      'rs' ||
      'dart' ||
      'json' ||
      'js' ||
      'ts' ||
      'py' => (AppIcons.code, const Color(0xFF408E98)),
      _ => (AppIcons.document, const Color(0xFF4585CE)),
    };
