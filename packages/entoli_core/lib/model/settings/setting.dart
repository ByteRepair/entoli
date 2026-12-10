import "package:clock/clock.dart";
import "package:collection/collection.dart";

import "../model_capability.dart" show ModelRef;

/// The levels a value can be set at, each overriding the one above it: the
/// app's `settings.json`, a project's `project.json`, a chat's `meta.json`.
enum SettingScope { app, project, chat }

/// Whether what a project or a chat says means the same on the user's other
/// devices.
enum SettingReach {
  everyDevice,

  /// What may be done on this machine, or a path on it.
  thisDevice,
}

/// How a value is kept in a JSON document. [decode] answers null for
/// anything it cannot read, which a document treats as unset: a value a
/// later build wrote, or a file edited by hand, falls back rather than
/// failing the whole load.
abstract class SettingCodec<T extends Object> {
  const SettingCodec();

  T? decode(Object? raw);

  Object? encode(T value);

  /// A value that is the same as none: an empty list is not written, so a
  /// level holding one inherits.
  bool isEmpty(T value) => false;
}

class BoolCodec extends SettingCodec<bool> {
  const BoolCodec();

  @override
  bool? decode(Object? raw) => raw is bool ? raw : null;

  @override
  Object encode(bool value) => value;
}

/// A whole number, held to [min] and [max] where they are given, so a file
/// edited past the bounds reads as the nearest one.
class IntCodec extends SettingCodec<int> {
  const IntCodec({this.min, this.max});

  final int? min;
  final int? max;

  @override
  int? decode(Object? raw) {
    if (raw is! int) return null;
    var value = raw;
    if (min case final min? when value < min) value = min;
    if (max case final max? when value > max) value = max;
    return value;
  }

  @override
  Object encode(int value) => value;
}

/// Text. An empty string reads as unset unless [keepEmpty]: builds before
/// the provider flattening fix wrote empty ids.
class StringCodec extends SettingCodec<String> {
  const StringCodec({this.keepEmpty = false});

  final bool keepEmpty;

  @override
  String? decode(Object? raw) =>
      raw is String && (keepEmpty || raw.isNotEmpty) ? raw : null;

  @override
  Object encode(String value) => value;

  @override
  bool isEmpty(String value) => !keepEmpty && value.isEmpty;
}

/// An enum by name. A name this build does not know is a later build's.
class EnumCodec<E extends Enum> extends SettingCodec<E> {
  const EnumCodec(this.values);

  final List<E> values;

  @override
  E? decode(Object? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }

  @override
  Object encode(E value) => value.name;
}

class StringListCodec extends SettingCodec<List<String>> {
  const StringListCodec();

  @override
  List<String>? decode(Object? raw) => raw is List
      ? [for (final item in raw) ?(item is String ? item : null)]
      : null;

  @override
  Object encode(List<String> value) => value;

  @override
  bool isEmpty(List<String> value) => value.isEmpty;
}

/// Names to values, as a command's environment is.
///
/// A map holding anything but strings reads as unset, rather than as the
/// strings in it: what a command runs under is all or nothing.
class StringMapCodec extends SettingCodec<Map<String, String>> {
  const StringMapCodec();

  @override
  Map<String, String>? decode(Object? raw) {
    if (raw is! Map || !raw.values.every((v) => v is String)) return null;
    return Map.unmodifiable({
      for (final entry in raw.entries)
        entry.key.toString(): entry.value as String,
    });
  }

  @override
  Object encode(Map<String, String> value) => value;

  @override
  bool isEmpty(Map<String, String> value) => value.isEmpty;
}

/// Models as `[providerId, modelId]` pairs, in order.
class ModelRefListCodec extends SettingCodec<List<ModelRef>> {
  const ModelRefListCodec();

  @override
  List<ModelRef>? decode(Object? raw) => raw is List
      ? [
          for (final pair in raw)
            if (pair case [final String providerId, final String modelId])
              (providerId: providerId, modelId: modelId),
        ]
      : null;

  @override
  Object encode(List<ModelRef> value) => [
    for (final m in value) [m.providerId, m.modelId],
  ];

  @override
  bool isEmpty(List<ModelRef> value) => value.isEmpty;
}

/// A type with a JSON form of its own.
class JsonCodec<T extends Object> extends SettingCodec<T> {
  const JsonCodec(this._decode, this._encode, {this.empty});

  final T? Function(Object? raw) _decode;
  final Object? Function(T value) _encode;
  final bool Function(T value)? empty;

  @override
  T? decode(Object? raw) => _decode(raw);

  @override
  Object? encode(T value) => _encode(value);

  @override
  bool isEmpty(T value) => empty?.call(value) ?? false;
}

/// One value a settings document holds: the key it is under, how it is
/// kept, the levels it may be set at, and the levels where it is advanced.
class Setting<T extends Object> {
  const Setting(
    this.key,
    this.codec, {
    this.scopes = const {SettingScope.app},
    this.reach,
    this.advancedAt = const {},
  });

  final String key;
  final SettingCodec<T> codec;
  final Set<SettingScope> scopes;

  /// Null for the app's own, which are its device's.
  final SettingReach? reach;

  /// The levels where Settings draws this only while Advanced Settings is
  /// shown, or while the level holds a value of its own.
  final Set<SettingScope> advancedAt;

  /// [SettingsDocument.set] with [value] typed by this setting, for a
  /// caller holding values of several types at once.
  void _setIn(SettingsDocument document, Object? value) =>
      document.set(this, value as T?);

  @override
  String toString() => "Setting($key)";
}

/// A [Setting] with a value where nothing is set: what the app does with no
/// settings file at all.
class DefaultedSetting<T extends Object> extends Setting<T> {
  const DefaultedSetting(
    super.key,
    super.codec, {
    required this.fallback,
    super.scopes,
    super.reach,
    super.advancedAt,
  });

  final T fallback;
}

/// One level's settings: a JSON document read through [Setting]s. The JSON
/// is the source of truth, so a key this build does not know — a later
/// build's — is kept through a save. What a key decodes to is cached, since
/// some are read on every model call.
///
/// Below the app's level it also keeps when each setting was last set or
/// cleared, so that of two devices' documents the later change is kept.
class SettingsDocument {
  /// [root] is the app's level, where nothing above inherits: a value equal
  /// to its setting's fallback is not written there, so a file that predates
  /// a default says nothing and gets it.
  SettingsDocument({Map<String, Object?>? json, this.root = false})
    : _json = {...?json},
      _modified = {} {
    if (root) return;
    if (_json.remove(_modifiedKey) case final Map<dynamic, dynamic> times) {
      for (final MapEntry(:key, :value) in times.entries) {
        if (value is int) _modified["$key"] = value;
      }
    }
  }

  static const _modifiedKey = "modified";

  final bool root;
  final Map<String, Object?> _json;

  /// When each key last changed, in milliseconds since the epoch.
  final Map<String, int> _modified;
  final _cache = <Setting, Object?>{};

  /// What this level holds for [setting], or null where it holds nothing.
  T? read<T extends Object>(Setting<T> setting) {
    if (_cache.containsKey(setting)) return _cache[setting] as T?;
    return _cache[setting] = setting.codec.decode(_json[setting.key]);
  }

  /// What this level holds for [setting], or its fallback.
  T of<T extends Object>(DefaultedSetting<T> setting) =>
      read(setting) ?? setting.fallback;

  /// Sets [setting] to [value], or clears it where [value] is null, empty, or
  /// the fallback at the [root].
  void set<T extends Object>(Setting<T> setting, T? value) {
    final unset =
        value == null ||
        setting.codec.isEmpty(value) ||
        (root && setting is DefaultedSetting<T> && value == setting.fallback);
    final to = unset ? null : setting.codec.encode(value);
    if (!root && !_deep.equals(to, _json[setting.key])) {
      _modified[setting.key] = clock.now().millisecondsSinceEpoch;
    }
    _put(setting, to);
  }

  void _put(Setting setting, Object? json) {
    if (json == null) {
      _json.remove(setting.key);
    } else {
      _json[setting.key] = json;
    }
    _cache.remove(setting);
  }

  /// Takes [other]'s answer to each of [groups], settings that only mean
  /// something together, where it was changed later than this one's; where
  /// neither was, this one's stands unless [yielding]. Whether anything here
  /// is other than it was.
  bool takeNewer(
    SettingsDocument other,
    Iterable<List<Setting>> groups, {
    bool yielding = false,
  }) {
    var changed = false;
    for (final group in groups) {
      final here = _lastChanged(group), there = other._lastChanged(group);
      if (there < here || there == here && !yielding) continue;
      for (final setting in group) {
        final key = setting.key;
        final json = other._json[key], time = other._modified[key];
        if (_deep.equals(json, _json[key]) && time == _modified[key]) continue;
        changed = true;
        _put(setting, json);
        time == null ? _modified.remove(key) : _modified[key] = time;
      }
    }
    return changed;
  }

  /// This document's answers to [groups] alone.
  SettingsDocument only(Iterable<List<Setting>> groups) =>
      SettingsDocument()..takeNewer(this, groups, yielding: true);

  /// Never is before every change.
  int _lastChanged(List<Setting> group) =>
      [for (final setting in group) _modified[setting.key] ?? 0].max;

  /// Sets each of [values], as [set] would one at a time.
  void setAll(Map<Setting, Object?> values) {
    for (final MapEntry(key: setting, :value) in values.entries) {
      setting._setIn(this, value);
    }
  }

  bool get isEmpty => _json.isEmpty && _modified.isEmpty;

  Map<String, Object?> toJson() => {
    ..._json,
    if (_modified.isNotEmpty) _modifiedKey: {..._modified},
  };

  /// The same document, its decoded values kept: a change to the copy drops
  /// only what it sets.
  SettingsDocument copy() =>
      SettingsDocument(json: toJson(), root: root).._cache.addAll(_cache);
}

const _deep = DeepCollectionEquality();
