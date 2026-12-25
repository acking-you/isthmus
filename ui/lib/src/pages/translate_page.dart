import 'dart:async';

import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/theme/glass.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/language_names.dart';
import 'package:isthmus_ui/src/translate/shortcut_recorder.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/translate/translator_runner.dart';
import 'package:isthmus_ui/src/widgets/copyable_text.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The translator: its shortcut, the service it asks, and how it picks a
/// language. The translation itself happens in the popup.
class TranslatePage extends StatefulWidget {
  const TranslatePage({super.key});

  @override
  State<TranslatePage> createState() => _TranslatePageState();
}

class _TranslatePageState extends State<TranslatePage> {
  TranslateStore? _store;
  LiftgateInfo? _checked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store.translate;
    if (store == _store) return;
    _store?.removeListener(_checkGateway);
    _store = store..addListener(_checkGateway);
    // Liftgate may have been installed, moved or stopped meanwhile.
    unawaited(store.refresh().then((_) => store.checkGateway()));
  }

  /// A gateway that has just been found is asked at once.
  void _checkGateway() {
    final found = _store?.status?.liftgate;
    if (found == _checked) return;
    _checked = found;
    if (found != null) unawaited(_store!.checkGateway());
  }

  @override
  void dispose() {
    _store?.removeListener(_checkGateway);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final store = AppScope.of(context).store.translate;
    return PageFrame(
      title: l10n.navTranslate,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final status = store.status;
          final error = store.error;
          return PageList(
            listKey: const Key('translate-list'),
            children: [
              if (error != null && status == null)
                NoticeCard(
                  color: Theme.of(context).colorScheme.error,
                  icon: AppIcons.error,
                  title: l10n.translateUnavailable,
                  body: error.message,
                ),
              if (status != null) ...[
                _PopupCard(store: store, status: status),
                const SizedBox(height: 16),
                _ServiceCard(store: store, status: status),
                const SizedBox(height: 16),
                _DirectionCard(store: store, settings: status.settings),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A name with a quiet line under it, and its control at the end, or under
/// both when the row is too narrow.
class _Row extends StatelessWidget {
  const _Row({required this.title, required this.child, this.hint});

  final String title;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = this.hint;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.bodyMedium),
        if (hint != null) _Quiet(hint),
      ],
    );
    final wide = MediaQuery.textScalerOf(context).scale(440);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= wide
            ? Row(
                children: [
                  Expanded(child: text),
                  const SizedBox(width: 14),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                    child: child,
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  text,
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: child,
                  ),
                ],
              ),
      ),
    );
  }
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: quietText(theme.colorScheme),
      ),
    );
  }
}

/// A tinted note with what to do about it.
class _Note extends StatelessWidget {
  const _Note({
    super.key,
    required this.text,
    this.color,
    this.actions = const [],
  });

  final String text;

  /// The colour of what is wrong; none for a plain remark.
  final Color? color;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = this.color;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: color?.withValues(alpha: 0.13) ?? softWash(theme.colorScheme),
        borderRadius: BorderRadius.circular(kFieldRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (color != null) ...[
                StatusDot(color: color),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Semantics(
                  liveRegion: color != null,
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}

// --- The popup and its shortcut.

class _PopupCard extends StatefulWidget {
  const _PopupCard({required this.store, required this.status});

  final TranslateStore store;
  final TranslateStatus status;

  @override
  State<_PopupCard> createState() => _PopupCardState();
}

class _PopupCardState extends State<_PopupCard> {
  bool _recording = false;
  RefusedKeys? _refused;

  TranslateStore get _store => widget.store;

  @override
  void dispose() {
    if (_recording) _store.pause(false);
    super.dispose();
  }

  void _record(bool on) {
    if (on == _recording) return;
    setState(() {
      _recording = on;
      _refused = null;
    });
    _store.pause(on);
  }

  void _use(Shortcut shortcut) {
    _record(false);
    unawaited(_store.update((s) => s.withShortcut(shortcut)));
  }

  Future<void> _addApp() async {
    final apps = _store.apps();
    final picked = await showDialog<TranslateApp>(
      context: context,
      builder: (_) => _AppPicker(apps: apps, status: widget.status),
    );
    if (picked != null) {
      await _store.update((s) => s.withExceptions([picked]));
    }
  }

  /// What is wrong with the shortcut, if anything.
  String? _warning(AppLocalizations l10n) {
    final settings = widget.status.settings;
    final keys = settings.shortcut.label(mac: macShortcuts);
    if (_refused case final refused?) {
      return refused.keys == null
          ? l10n.translateKeyUnusable
          : l10n.translateNeedsModifier(
              refused.keys!,
              macShortcuts ? 'Command' : 'Win',
            );
    }
    if (!settings.enabled || _recording) return null;
    if (_store.shortcut == ShortcutState.taken) {
      return l10n.translateShortcutTaken(keys);
    }
    // The input service rewrites it before the system sees it.
    if (hasInputPages &&
        settings.shortcut == const Shortcut(key: 'KeyD', option: true)) {
      return l10n.translateShortcutAddressBar(keys);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final status = widget.status;
    final settings = status.settings;
    final standard = settings.shortcut == Shortcut.standard;
    final warning = _warning(l10n);
    final names = {
      for (final app in settings.exceptions)
        TranslateSettings.exceptionLabel(app),
    };
    return GroupCard(
      title: l10n.translateEnable,
      icon: AppIcons.translate,
      trailing: Switch(
        key: const Key('translate-enabled'),
        value: settings.enabled,
        onChanged: (on) => _store.update((s) => s.withEnabled(on)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Quiet(l10n.translateEnableHint),
          const SizedBox(height: 6),
          _Row(
            title: l10n.translateShortcut,
            hint: !standard
                ? null
                : macShortcuts
                ? l10n.translateShortcutMac
                : l10n.translateShortcutWindows,
            child: ShortcutRecorder(
              shortcut: settings.shortcut,
              recording: _recording,
              onRecording: _record,
              onRecorded: _use,
              onRefused: (keys) => setState(() => _refused = keys),
            ),
          ),
          if (warning != null)
            _Note(
              key: const Key('translate-shortcut-warning'),
              color: cautionColor(scheme),
              text: warning,
              actions: [
                if (!_recording)
                  FilledButton(
                    key: const Key('translate-another'),
                    onPressed: () => _record(true),
                    child: Text(l10n.translateAnother),
                  ),
                if (!standard)
                  OutlinedButton(
                    key: const Key('translate-use-default'),
                    onPressed: () => _use(Shortcut.standard),
                    child: Text(l10n.translateUseDefault),
                  ),
              ],
            )
          else if (standard && settings.enabled && !settings.vscodeAsked)
            _Note(
              text: l10n.translateTakeover('VS Code'),
              actions: [
                OutlinedButton(
                  key: const Key('translate-leave-vscode'),
                  onPressed: () => _store.update(
                    (s) => s.withExceptions([
                      for (final id in status.codeEditors)
                        (id: id, name: 'VS Code'),
                    ]).withVscodeAsked(),
                  ),
                  child: Text(l10n.translateLeaveIt('VS Code')),
                ),
                TextButton(
                  key: const Key('translate-keep-vscode'),
                  onPressed: () => _store.update((s) => s.withVscodeAsked()),
                  child: Text(l10n.translateKeepShortcut),
                ),
              ],
            ),
          _Row(
            title: l10n.translateExceptions,
            hint: l10n.translateExceptionsHint,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (settings.remoteDesktops)
                  _ExceptionChip(
                    key: const Key('translate-except-remote'),
                    name: l10n.translateRemoteDesktops,
                    onRemove: () =>
                        _store.update((s) => s.withRemoteDesktops(false)),
                  ),
                for (final name in names)
                  _ExceptionChip(
                    key: Key('translate-except-$name'),
                    name: name,
                    onRemove: () =>
                        _store.update((s) => s.withoutException(name)),
                  ),
                if (!settings.remoteDesktops)
                  OutlinedButton.icon(
                    key: const Key('translate-add-remote'),
                    onPressed: () =>
                        _store.update((s) => s.withRemoteDesktops(true)),
                    icon: const Icon(AppIcons.add, size: AppIconSize.inline),
                    label: Text(l10n.translateRemoteDesktops),
                  ),
                OutlinedButton(
                  key: const Key('translate-add-app'),
                  onPressed: _addApp,
                  child: Text(l10n.translateAddApp),
                ),
              ],
            ),
          ),
          if (_store.runner != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  key: const Key('translate-open'),
                  onPressed: _store.openPopup,
                  icon: const Icon(
                    AppIcons.translate,
                    size: AppIconSize.inline,
                  ),
                  label: Text(l10n.translateTry),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An app that keeps the shortcut, with the way to take it back.
class _ExceptionChip extends StatelessWidget {
  const _ExceptionChip({super.key, required this.name, required this.onRemove});

  final String name;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: context.l10n.translateRemoveException(name),
      child: Material(
        color: softWash(theme.colorScheme),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          mouseCursor: clickable,
          onTap: onRemove,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 9, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  AppIcons.close,
                  size: 13,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The running apps that do not keep the shortcut yet, by name.
class _AppPicker extends StatelessWidget {
  const _AppPicker({required this.apps, required this.status});

  final Future<List<TranslateApp>> apps;
  final TranslateStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final taken = {
      for (final app in status.settings.exceptions) app.id.toLowerCase(),
    };
    return AlertDialog(
      title: Text(l10n.addAppTitle),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      content: SizedBox(
        width: 420,
        height: MediaQuery.sizeOf(context).height * 0.5,
        child: FutureBuilder(
          future: apps,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final list =
                [
                  for (final app in snapshot.data ?? const <TranslateApp>[])
                    if (app.id.isNotEmpty &&
                        !taken.contains(app.id.toLowerCase()))
                      app,
                ]..sort(
                  (a, b) =>
                      a.name.toLowerCase().compareTo(b.name.toLowerCase()),
                );
            if (list.isEmpty) {
              return Center(
                child: Text(
                  l10n.addAppEmpty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            }
            return ListView(
              children: [
                for (final app in list)
                  ListTile(
                    key: Key('translate-app-${app.id}'),
                    title: Text(TranslateSettings.exceptionLabel(app)),
                    subtitle: Text(
                      app.id,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.of(context).pop(app),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}

// --- The service.

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.store, required this.status});

  final TranslateStore store;
  final TranslateStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = status.settings;
    final custom = settings.provider == TranslateProvider.custom;
    final found = status.liftgate;
    final (color, label) = _chip(context);
    void pick(TranslateProvider provider) =>
        unawaited(store.update((s) => s.withProvider(provider)));
    return GroupCard(
      key: const Key('translate-service'),
      title: l10n.translateService,
      icon: AppIcons.network,
      trailing: StatusChip(color: color, label: label),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassSegmented<TranslateProvider>(
            selected: settings.provider,
            onChanged: pick,
            segments: [
              GlassSegment(
                key: const Key('translate-liftgate'),
                value: TranslateProvider.liftgate,
                label: l10n.translateLiftgate,
              ),
              GlassSegment(
                key: const Key('translate-custom'),
                value: TranslateProvider.custom,
                label: l10n.translateCustom,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (custom)
            _CustomService(store: store, status: status)
          else if (found == null)
            _MissingLiftgate(
              onCustom: () => pick(TranslateProvider.custom),
              onLook: store.refresh,
            )
          else
            _LiftgateService(store: store, settings: settings, found: found),
          if (custom
              ? settings.customUrl.isNotEmpty && settings.customModel.isNotEmpty
              : found != null)
            _TestRow(store: store),
        ],
      ),
    );
  }

  (Color, String) _chip(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final settings = status.settings;
    final found = status.liftgate;
    final ok = successColor(scheme);
    if (settings.provider == TranslateProvider.custom) {
      return settings.customUrl.isEmpty || settings.customModel.isEmpty
          ? (scheme.outline, l10n.translateChipIncomplete)
          : (ok, l10n.translateChipInUse);
    }
    if (found == null) return (scheme.outline, l10n.translateChipMissing);
    return switch (store.gateway) {
      GatewayState.starting => (cautionColor(scheme), l10n.translateStarting),
      GatewayState.stopped when found.remote => (
        cautionColor(scheme),
        l10n.translateChipUnreachable,
      ),
      GatewayState.stopped => (scheme.outline, l10n.translateChipStopped),
      GatewayState.running || GatewayState.unknown => (
        ok,
        found.remote ? l10n.translateChipRemote : l10n.translateChipConnected,
      ),
    };
  }
}

class _MissingLiftgate extends StatelessWidget {
  const _MissingLiftgate({required this.onCustom, required this.onLook});

  final VoidCallback onCustom;
  final VoidCallback onLook;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.translateMissingTitle,
            style: theme.textTheme.titleSmall?.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.translateMissingBody,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const Key('translate-go-custom'),
                onPressed: onCustom,
                child: Text(l10n.translateGoCustom),
              ),
              OutlinedButton(
                key: const Key('translate-look-again'),
                onPressed: onLook,
                child: Text(l10n.translateLookAgain),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiftgateService extends StatelessWidget {
  const _LiftgateService({
    required this.store,
    required this.settings,
    required this.found,
  });

  final TranslateStore store;
  final TranslateSettings settings;
  final LiftgateInfo found;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final starting = store.gateway == GatewayState.starting;
    final stopped = store.gateway == GatewayState.stopped && found.canStart;
    final byDefault = l10n.translateModelDefault(found.model);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (starting || stopped)
          _Note(
            text: starting
                ? l10n.translateStarting
                : settings.autoStart
                ? l10n.translateOffAuto
                : l10n.translateOffManual,
            actions: [
              if (stopped)
                FilledButton(
                  key: const Key('translate-start'),
                  onPressed: store.startLiftgate,
                  child: Text(l10n.translateStart),
                ),
            ],
          ),
        _Row(
          title: l10n.translateAddress,
          child: CopyableText(
            found.url,
            style: mono(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
        _Row(
          title: l10n.translateModel,
          hint: l10n.translateModelHint,
          child: _ModelMenu(
            store: store,
            label: settings.liftgateModel.isEmpty
                ? byDefault
                : settings.liftgateModel,
            byDefault: byDefault,
            onPicked: (model) =>
                store.update((s) => s.withLiftgate(model: model)),
          ),
        ),
        if (found.canStart)
          SwitchRow(
            switchKey: const Key('translate-auto-start'),
            title: l10n.translateAutoStart,
            subtitle: l10n.translateAutoStartHint,
            value: settings.autoStart,
            onChanged: (on) =>
                store.update((s) => s.withLiftgate(autoStart: on)),
          ),
        const SizedBox(height: 6),
        _Quiet(l10n.translateLiftgateNote),
      ],
    );
  }
}

/// A button that lists the service's models when it is pressed.
class _ModelMenu extends StatefulWidget {
  const _ModelMenu({
    required this.store,
    required this.onPicked,
    this.label,
    this.byDefault,
  });

  final TranslateStore store;

  /// The model in use, on the button; an icon alone without one.
  final String? label;

  /// What the entry for the service's own choice says, if there is one.
  final String? byDefault;

  /// Hears the model, or the empty string for the service's own choice.
  final ValueChanged<String> onPicked;

  @override
  State<_ModelMenu> createState() => _ModelMenuState();
}

class _ModelMenuState extends State<_ModelMenu> {
  bool _loading = false;

  Future<void> _open() async {
    setState(() => _loading = true);
    final models = await widget.store.models();
    if (!mounted) return;
    setState(() => _loading = false);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final byDefault = widget.byDefault;
    final picked = await showMenu<String>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 420, maxHeight: 360),
      position: RelativeRect.fromRect(
        box.localToGlobal(Offset(0, box.size.height + 4), ancestor: overlay) &
            box.size,
        Offset.zero & overlay.size,
      ),
      items: [
        if (byDefault != null) PopupMenuItem(value: '', child: Text(byDefault)),
        if (models.isEmpty)
          PopupMenuItem(
            enabled: false,
            child: Text(context.l10n.translateModelsNone),
          ),
        for (final model in models)
          PopupMenuItem(
            key: Key('translate-model-$model'),
            value: model,
            child: Text(model, overflow: TextOverflow.ellipsis),
          ),
      ],
    );
    if (picked != null) widget.onPicked(picked);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    const icon = Icon(AppIcons.chevronDown, size: AppIconSize.inline);
    if (label == null) {
      return IconButton(
        key: const Key('translate-models'),
        tooltip: context.l10n.translateModel,
        onPressed: _loading ? null : _open,
        icon: icon,
      );
    }
    return OutlinedButton(
      key: const Key('translate-models'),
      onPressed: _loading ? null : _open,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          icon,
        ],
      ),
    );
  }
}

/// The user's own service. A field is saved when it is left or with Enter.
class _CustomService extends StatefulWidget {
  const _CustomService({required this.store, required this.status});

  final TranslateStore store;
  final TranslateStatus status;

  @override
  State<_CustomService> createState() => _CustomServiceState();
}

class _CustomServiceState extends State<_CustomService> {
  late final _url = TextEditingController(text: _settings.customUrl);
  late final _model = TextEditingController(text: _settings.customModel);
  final _key = TextEditingController();
  bool _badUrl = false;

  TranslateSettings get _settings => widget.status.settings;

  @override
  void didUpdateWidget(_CustomService old) {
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
    final typed = _url.text.trim().replaceFirst(RegExp(r'/+$'), '');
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
              : _ModelMenu(store: widget.store, onPicked: _saveModel),
        ),
      ],
    );
  }
}

/// One small request to the service, and how it went.
class _TestRow extends StatelessWidget {
  const _TestRow({required this.store});

  final TranslateStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final testing = store.test == ServiceTest.testing;
    final failure = store.testFailure;
    final result = switch (store.test) {
      ServiceTest.ok => l10n.translateTestOk,
      ServiceTest.failed when failure != null => describeFailure(l10n, failure),
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          OutlinedButton(
            key: const Key('translate-test'),
            onPressed: testing ? null : store.runTest,
            child: Text(testing ? l10n.translateTesting : l10n.translateTest),
          ),
          if (result != null) ...[
            const SizedBox(width: 14),
            StatusDot(
              color: store.test == ServiceTest.ok
                  ? successColor(scheme)
                  : scheme.error,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  result,
                  key: const Key('translate-test-result'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A failed test in one line: what is wrong, and the service's own words
/// where it had any.
String describeFailure(AppLocalizations l10n, TranslateFailure failure) {
  final server = failure.host;
  final title = switch (failure.kind) {
    TranslateFailureKind.notConfigured => l10n.translateNoServiceTitle,
    TranslateFailureKind.badKey => l10n.translateBadKeyBody(server),
    TranslateFailureKind.noResponses => l10n.translateNoResponsesTitle,
    TranslateFailureKind.quota => l10n.translateQuotaTitle,
    TranslateFailureKind.network => l10n.translateNetworkTitle(server),
    TranslateFailureKind.liftgate => l10n.translateStartFailedTitle,
    TranslateFailureKind.refused ||
    TranslateFailureKind.truncated => l10n.translateRefusedTitle(server),
    TranslateFailureKind.internal => l10n.translateFailedTitle,
  };
  final detail = failure.kind == TranslateFailureKind.badKey
      ? ''
      : failure.detail;
  return detail.isEmpty ? title : '$title: $detail';
}

// --- The languages.

class _DirectionCard extends StatelessWidget {
  const _DirectionCard({required this.store, required this.settings});

  final TranslateStore store;
  final TranslateSettings settings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GroupCard(
      title: l10n.translateHow,
      icon: AppIcons.kvm,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            title: l10n.translateInto,
            hint: l10n.translateIntoHint,
            child: _LanguagePicker(
              name: 'target',
              selected: settings.target,
              automatic: l10n.translateIntoAuto,
              onPicked: (language) =>
                  store.update((s) => s.withTarget(language)),
            ),
          ),
          if (settings.target == null)
            _Row(
              title: l10n.translateOther,
              hint: l10n.translateOtherHint,
              child: _LanguagePicker(
                name: 'other',
                selected: settings.otherTarget,
                onPicked: (language) => store.update(
                  (s) => s.withOtherTarget(language ?? Language.zh),
                ),
              ),
            ),
          _Row(
            title: l10n.translateNoSelection,
            hint: settings.useClipboard
                ? l10n.translateNoSelectionClipHint
                : l10n.translateNoSelectionAskHint,
            // Large text can make both choices wider than the row.
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: GlassSegmented<bool>(
                expand: false,
                selected: settings.useClipboard,
                onChanged: (on) => store.update((s) => s.withUseClipboard(on)),
                segments: [
                  GlassSegment(
                    key: const Key('translate-empty-ask'),
                    value: false,
                    label: l10n.translateNoSelectionAsk,
                  ),
                  GlassSegment(
                    key: const Key('translate-empty-clipboard'),
                    value: true,
                    label: l10n.translateNoSelectionClip,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A language on a button that opens the list. A null pick is the
/// automatic rule, offered when [automatic] names it.
class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({
    required this.name,
    required this.selected,
    required this.onPicked,
    this.automatic,
  });

  final String name;
  final Language? selected;
  final String? automatic;
  final ValueChanged<Language?> onPicked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final automatic = this.automatic;
    return MenuAnchor(
      builder: (context, menu, _) => OutlinedButton(
        key: Key('translate-$name'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                selected == null
                    ? automatic ?? ''
                    : languageName(l10n, selected!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            const Icon(AppIcons.chevronDown, size: AppIconSize.inline),
          ],
        ),
      ),
      menuChildren: [
        if (automatic != null)
          MenuItemButton(
            key: Key('translate-$name-auto'),
            onPressed: () => onPicked(null),
            child: Text(automatic),
          ),
        for (final language in Language.targets)
          MenuItemButton(
            key: Key('translate-$name-${language.name}'),
            onPressed: () => onPicked(language),
            child: Text(languageName(l10n, language)),
          ),
      ],
    );
  }
}
