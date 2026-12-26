/// The popup's own app. The runners start it as a second Flutter engine of
/// the same process with [translatorPopupArgument], so it appears at once
/// and knows nothing of the main window.
library;

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/popup/popup_view.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:material_ui/material_ui.dart';

/// Runs the popup. It registers no plugins and takes no change hints: both
/// belong to the main app's engine.
///
/// The desktop check passes its own [api] and [client].
void runTranslatorPopup({
  IsthmusApiClient? api,
  TranslateClient client = const IoTranslateClient(),
}) {
  _PopupBinding();
  runApp(
    TranslatorPopupApp(
      api: api ?? IsthmusApi(),
      client: client,
      host: const ChannelPopupHost(),
    ),
  );
}

/// The app counts as hidden while its main window waits in the menu bar,
/// and a hidden app draws no frames. The popup is drawn all the same: it
/// changes only when it is asked for.
class _PopupBinding extends WidgetsFlutterBinding {
  @override
  bool get framesEnabled => true;
}

class TranslatorPopupApp extends StatefulWidget {
  const TranslatorPopupApp({
    super.key,
    required this.api,
    required this.client,
    required this.host,
  });

  final IsthmusApiClient api;
  final TranslateClient client;
  final PopupHost host;

  @override
  State<TranslatorPopupApp> createState() => _TranslatorPopupAppState();
}

class _TranslatorPopupAppState extends State<TranslatorPopupApp> {
  late final PopupController _controller = PopupController(
    api: widget.api,
    client: widget.client,
    host: widget.host,
  );
  Locale? _locale;

  @override
  void initState() {
    super.initState();
    widget.host.listen(
      onOpen: (request) {
        if (request.locale != _locale) {
          setState(() => _locale = request.locale);
        }
        _controller.open(request);
      },
      onClosed: _controller.closed,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: _locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      ...AppLocalizations.localizationsDelegates,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    // The window is clear around the plate.
    home: Material(
      type: MaterialType.transparency,
      child: PopupView(controller: _controller),
    ),
  );
}
