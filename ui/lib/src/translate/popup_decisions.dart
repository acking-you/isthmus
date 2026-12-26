import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';

/// The service as a sentence names it: Liftgate, or the server's address.
String serverName(Translation? translation, [TranslateFailure? failure]) {
  if (translation?.provider == TranslateProvider.liftgate) return 'Liftgate';
  final host = failure?.host ?? '';
  return host.isNotEmpty ? host : translation?.base.host ?? '';
}

/// Whether [id] is one of [patterns], where `*` ends a prefix.
bool matchesApp(List<String> patterns, String id) {
  final app = id.toLowerCase();
  return app.isNotEmpty &&
      patterns.any((entry) {
        final pattern = entry.toLowerCase();
        return pattern.endsWith('*')
            ? app.startsWith(pattern.substring(0, pattern.length - 1))
            : app == pattern;
      });
}
