/// The whole settings document and the presets that rewrite it
/// (`crates/isthmus-input/src/settings.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/app_rules.dart';
import 'package:isthmus_ui/src/ffi/models/json.dart';
import 'package:isthmus_ui/src/ffi/models/keyboard_settings.dart';
import 'package:isthmus_ui/src/ffi/models/mouse_settings.dart';

/// A one-click preset (`Preset`).
enum Preset { windows, mac }

/// What a preset is applied to (`PresetTarget`).
enum PresetTarget { all, keyboard, mouse }

/// Everything Isthmus does to the keyboard and mouse (`Settings`), as the
/// raw JSON it was read from.
///
/// Readers decode on demand with Rust's defaults; every `with…` edit returns
/// a new [Settings] over a deep copy of [json] with only its own fields
/// changed, so whatever else the map holds (a newer library's keys) is sent
/// back untouched.
class Settings {
  Settings(Map<String, Object?> json)
    : json = Map.unmodifiable(jsonCopy(json) as Map<String, Object?>);

  /// What an empty settings file means: Windows habits, switched off.
  static final Settings initial = Settings(const {});

  /// The raw JSON, as read and as it will be written.
  final Map<String, Object?> json;

  Map<String, Object?> get _keyboard => jsonMap(json['keyboard']);
  Map<String, Object?> get _mouse => jsonMap(json['mouse']);

  /// The one switch: off puts back every system change.
  bool get enabled => jsonBool(json['enabled'], false);

  // --- Keyboard.

  /// The style of a keyboard with no entry of its own. Missing reads as
  /// Windows, the Rust default.
  KeyboardStyle get keyboardDefaultStyle =>
      _keyboard.containsKey('defaultStyle')
      ? KeyboardStyle.parse(_keyboard['defaultStyle'])
      : KeyboardStyle.windows;

  List<KeyboardDeviceSettings> get keyboardDevices => [
    for (final entry in jsonList(_keyboard['devices']))
      KeyboardDeviceSettings.fromJson(jsonMap(entry)),
  ];

  /// The entry for keyboard [id], if it has one.
  KeyboardDeviceSettings? keyboardDevice(String id) {
    for (final device in keyboardDevices) {
      if (device.id == id) return device;
    }
    return null;
  }

  /// The style keyboard [id] gets: its own entry, else the default.
  KeyboardStyle keyboardStyleOf(String id) =>
      keyboardDevice(id)?.style ?? keyboardDefaultStyle;

  /// What keyboard [id]'s F-row sends: its own entry, else what the preset
  /// of the default style sets.
  FunctionKeys functionKeysOf(String id) =>
      keyboardDevice(id)?.functionKeys ??
      (keyboardDefaultStyle == KeyboardStyle.windows
          ? FunctionKeys.standard
          : FunctionKeys.system);

  /// The layout keyboard [id] was set to, [LayoutChoice.auto] by default.
  LayoutChoice layoutOf(String id) =>
      keyboardDevice(id)?.layout ?? LayoutChoice.auto;

  /// Whether the event tap translates [group]; missing reads as on.
  bool groupEnabled(ShortcutGroup group) =>
      jsonBool(jsonMap(_keyboard['groups'])[group.key], true);

  /// Shift tapped alone selects the previous input source, as Shift
  /// switches Chinese and English in a Windows IME (`shiftSwitchesInput`).
  bool get shiftSwitchesInput =>
      jsonBool(_keyboard['shiftSwitchesInput'], true);

  List<AppRule> get appRules => [
    for (final entry in jsonList(_keyboard['appRules']))
      AppRule.fromJson(jsonMap(entry)),
  ];

  /// Windows when every keyboard and every group is; Mac when every keyboard
  /// is; Custom otherwise, as `KeyboardSettings::style` decides.
  ProfileStyle get keyboardStyle {
    final styles = [
      keyboardDefaultStyle,
      for (final device in keyboardDevices) device.style,
    ];
    final allGroups = ShortcutGroup.values.every(groupEnabled);
    if (styles.every((s) => s == KeyboardStyle.windows) &&
        allGroups &&
        shiftSwitchesInput) {
      return ProfileStyle.windows;
    }
    if (styles.every((s) => s == KeyboardStyle.mac)) return ProfileStyle.mac;
    return ProfileStyle.custom;
  }

  // --- Mouse.

  /// The profile of a wheel mouse with no entry of its own.
  MouseProfile get mouseDefaults => _mouse.containsKey('defaults')
      ? MouseProfile.fromJson(jsonMap(_mouse['defaults']))
      : MouseProfile.windows;

  List<MouseDeviceSettings> get mouseDevices => [
    for (final entry in jsonList(_mouse['devices']))
      MouseDeviceSettings.fromJson(jsonMap(entry)),
  ];

  /// The entry for mouse [id], if it has a profile of its own.
  MouseDeviceSettings? mouseDevice(String id) {
    for (final device in mouseDevices) {
      if (device.id == id) return device;
    }
    return null;
  }

  /// The profile mouse [id] gets: its own, else the defaults.
  MouseProfile mouseProfileOf(String id) =>
      mouseDevice(id)?.profile ?? mouseDefaults;

  /// The defaults' style, or Custom when a mouse of its own differs, as
  /// `MouseSettings::style` decides.
  /// Holding the middle button and moving the mouse scrolls, as Windows
  /// autoscroll does (`middleDragScroll`). Unset, it follows the defaults:
  /// off with the Mac profile, on otherwise, as `MouseSettings::drag_scroll`.
  bool get middleDragScroll => jsonBool(
    _mouse['middleDragScroll'],
    mouseDefaults.style != ProfileStyle.mac,
  );

  /// The profiles' common style when the middle-button scrolling agrees
  /// with it, as `MouseSettings::style` decides.
  ProfileStyle get mouseStyle {
    final first = mouseDefaults.style;
    final agrees = switch (first) {
      ProfileStyle.windows => middleDragScroll,
      ProfileStyle.mac => !middleDragScroll,
      ProfileStyle.custom => true,
    };
    return agrees && mouseDevices.every((d) => d.profile.style == first)
        ? first
        : ProfileStyle.custom;
  }

  // --- Edits. Each copies the map and changes only its own fields.

  Settings _edit(void Function(Map<String, Object?> root) change) {
    final root = jsonCopy(json) as Map<String, Object?>;
    change(root);
    return Settings(root);
  }

  /// The object at [key] in [parent], created when it is missing or not an
  /// object, so an edit always has somewhere to write.
  static Map<String, Object?> _child(Map<String, Object?> parent, String key) {
    final existing = parent[key];
    if (existing is Map<String, Object?>) return existing;
    final created = <String, Object?>{};
    parent[key] = created;
    return created;
  }

  static List<Object?> _childList(Map<String, Object?> parent, String key) {
    final existing = parent[key];
    if (existing is List<Object?>) return existing;
    final created = <Object?>[];
    parent[key] = created;
    return created;
  }

  Settings withEnabled(bool on) => _edit((root) => root['enabled'] = on);

  Settings withGroup(ShortcutGroup group, bool on) => _edit(
    (root) => _child(_child(root, 'keyboard'), 'groups')[group.key] = on,
  );

  Settings withShiftSwitchesInput(bool on) =>
      _edit((root) => _child(root, 'keyboard')['shiftSwitchesInput'] = on);

  Settings withMiddleDragScroll(bool on) =>
      _edit((root) => _child(root, 'mouse')['middleDragScroll'] = on);

  /// Keyboard [id]'s entry with the given fields changed, created from what
  /// the keyboard gets now when it has none, so making an entry for one
  /// choice never changes another.
  Settings withKeyboardDevice(
    String id, {
    required String name,
    KeyboardStyle? style,
    LayoutChoice? layout,
    FunctionKeys? functionKeys,
  }) {
    final currentStyle = keyboardStyleOf(id);
    final currentKeys = functionKeysOf(id);
    final currentLayout = layoutOf(id);
    return _edit((root) {
      final devices = _childList(_child(root, 'keyboard'), 'devices');
      Map<String, Object?>? entry;
      for (final item in devices) {
        if (item is Map<String, Object?> && item['id'] == id) entry = item;
      }
      if (entry == null) {
        entry = <String, Object?>{
          'id': id,
          'name': name,
          'style': currentStyle.name,
          'layout': currentLayout.name,
          'functionKeys': currentKeys.name,
        };
        devices.add(entry);
      }
      if (name.isNotEmpty) entry['name'] = name;
      if (style != null) entry['style'] = style.name;
      if (layout != null) entry['layout'] = layout.name;
      if (functionKeys != null) entry['functionKeys'] = functionKeys.name;
    });
  }

  /// [rule] added, or replacing the rule for the same bundle id.
  Settings withAppRule(AppRule rule) => _edit((root) {
    final rules = _childList(_child(root, 'keyboard'), 'appRules');
    for (final item in rules) {
      if (item is Map<String, Object?> && item['bundleId'] == rule.bundleId) {
        item['class'] = rule.appClass.name;
        return;
      }
    }
    rules.add(<String, Object?>{
      'bundleId': rule.bundleId,
      'class': rule.appClass.name,
    });
  });

  Settings withoutAppRule(String bundleId) => _edit((root) {
    _childList(
      _child(root, 'keyboard'),
      'appRules',
    ).removeWhere((item) => item is Map && item['bundleId'] == bundleId);
  });

  Settings withMouseDefaults(MouseProfile profile) => _edit(
    (root) => profile.writeInto(_child(_child(root, 'mouse'), 'defaults')),
  );

  /// Mouse [id] with a profile of its own, or following the defaults again
  /// when [profile] is null.
  Settings withMouseDevice(
    String id, {
    required String name,
    MouseProfile? profile,
  }) => _edit((root) {
    final devices = _childList(_child(root, 'mouse'), 'devices');
    if (profile == null) {
      devices.removeWhere((item) => item is Map && item['id'] == id);
      return;
    }
    for (final item in devices) {
      if (item is Map<String, Object?> && item['id'] == id) {
        if (name.isNotEmpty) item['name'] = name;
        profile.writeInto(_child(item, 'profile'));
        return;
      }
    }
    final created = <String, Object?>{'id': id, 'name': name};
    profile.writeInto(_child(created, 'profile'));
    devices.add(created);
  });

  /// [preset] applied to [target], as `Settings::apply_preset` does, for the
  /// moment before Rust answers with the saved result.
  Settings withPreset(Preset preset, PresetTarget target) => _edit((root) {
    final keyboard = target != PresetTarget.mouse;
    final mouse = target != PresetTarget.keyboard;
    if (keyboard) {
      final section = _child(root, 'keyboard');
      final style = preset == Preset.windows ? 'windows' : 'mac';
      section['enabled'] = true;
      section['defaultStyle'] = style;
      for (final item in _childList(section, 'devices')) {
        if (item is Map<String, Object?>) {
          item['style'] = style;
          item['functionKeys'] = preset == Preset.windows
              ? 'standard'
              : 'system';
        }
      }
      if (preset == Preset.windows) {
        final groups = _child(section, 'groups');
        for (final group in ShortcutGroup.values) {
          groups[group.key] = true;
        }
      }
      section['shiftSwitchesInput'] = preset == Preset.windows;
    }
    if (mouse) {
      final section = _child(root, 'mouse');
      section['enabled'] = true;
      (preset == Preset.windows ? MouseProfile.windows : MouseProfile.mac)
          .writeInto(_child(section, 'defaults'));
      section['devices'] = <Object?>[];
      section['middleDragScroll'] = preset == Preset.windows;
    }
    if (preset == Preset.windows) root['enabled'] = true;
  });

  @override
  bool operator ==(Object other) =>
      other is Settings && jsonEquals(other.json, json);

  @override
  int get hashCode => Object.hashAllUnordered(json.keys);
}
