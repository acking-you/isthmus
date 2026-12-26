import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/translate/model_menu.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/translate/shortcut_recorder.dart';
import 'package:material_ui/material_ui.dart';

/// The user's own service. A field is saved when it is left or with Enter.
class CustomService extends StatefulWidget {
  const CustomService({super.key, required this.store, required this.status});

  final TranslateStore store;
  final TranslateStatus status;

  @override
  State<CustomService> createState() => _CustomServiceState();
}

final _trailingSlashes = RegExp(r'/+$');

class _CustomServiceState extends State<CustomService> {
  late final _url = TextEditingController(text: _settings.customUrl);
  late final _model = TextEditingController(text: _settings.customModel);
  final _key = TextEditingController();
  bool _badUrl = false;

  TranslateSettings get _settings => widget.status.settings;

  @override
  void didUpdateWidget(CustomService old) {
    super.didUpdateWidget(old);
    // Rust tidies what it saves. A field still being edited is left alone.
    void follow(TextEditingController field, String was, String now) {
      if (was != now && field.text.trim() != now) field.text = now;
    }

    final before = old.status.settings;
    follow(_url, before.customUrl, _settings.customUrl);
    follow(_model, before.customModel, _settings.customModel);
  }

  @override
  void dispose() {
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  bool get _validUrl {
    final text = _url.text.trim();
    final uri = Uri.tryParse(text);
    return text.isEmpty ||
        (uri != null &&
            (uri.isScheme('http') || uri.isScheme('https')) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty &&
            !uri.hasQuery &&
            !uri.hasFragment);
  }

  void _saveUrl() {
    final next = _url.text.trim();
    setState(() => _badUrl = !_validUrl);
    if (_badUrl || next == _settings.customUrl) return;
    unawaited(widget.store.update((s) => s.withCustom(url: next)));
  }

  void _saveModel([String? picked]) {
    if (picked != null) _model.text = picked;
    final next = _model.text.trim();
    if (next == _settings.customModel) return;
    unawaited(widget.store.update((s) => s.withCustom(model: next)));
  }

  Future<void> _saveKey() async {
    final next = _key.text.trim();
    if (next.isEmpty) return;
    if (await widget.store.setKey(next) && mounted) _key.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = widget.status;
    final typed = _url.text.trim().replaceFirst(_trailingSlashes, '');
    final base = typed.isEmpty ? 'https://api.example.com/v1' : typed;
    Widget field({
      required Key key,
      required String label,
      required TextEditingController controller,
      required VoidCallback save,
      required String helper,
      String? hint,
      String? error,
      Widget? suffix,
      bool secret = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 6),
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) {
              if (!focused) save();
            },
            child: TextField(
              key: key,
              controller: controller,
              obscureText: secret,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              onSubmitted: (_) => save(),
              decoration: InputDecoration(
                hintText: hint,
                helperText: helper,
                helperMaxLines: 4,
                errorText: error,
                errorMaxLines: 3,
                suffixIcon: suffix,
              ),
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: _url,
          builder: (context, _) => field(
            key: const Key('translate-url'),
            label: l10n.translateUrl,
            controller: _url,
            save: _saveUrl,
            hint: 'https://api.example.com/v1',
            helper: l10n.translateUrlHint(
              base.endsWith('/responses') ? base : '$base/responses',
            ),
            error: _badUrl && !_validUrl ? l10n.translateUrlInvalid : null,
          ),
        ),
        field(
          key: const Key('translate-key'),
          label: l10n.translateKey,
          controller: _key,
          save: _saveKey,
          secret: true,
          hint: status.keySaved ? l10n.translateKeySaved : null,
          helper: macShortcuts
              ? l10n.translateKeyHintMac
              : l10n.translateKeyHintWindows,
          error: status.keyError,
          suffix: status.keySaved
              ? IconButton(
                  key: const Key('translate-key-remove'),
                  tooltip: l10n.translateKeyRemove,
                  onPressed: () => widget.store.setKey(null),
                  icon: const Icon(AppIcons.delete, size: AppIconSize.inline),
                )
              : null,
        ),
        field(
          key: const Key('translate-model'),
          label: l10n.translateModel,
          controller: _model,
          save: _saveModel,
          helper: l10n.translateCustomModelHint,
          suffix: _settings.customUrl.isEmpty
              ? null
              : ModelMenu(store: widget.store, onPicked: _saveModel),
        ),
      ],
    );
  }
}
