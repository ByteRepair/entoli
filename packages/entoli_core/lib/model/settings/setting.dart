import "package:clock/clock.dart";
import "package:collection/collection.dart";

import "../model_capability.dart" show ModelRef;
import "settings_merge.dart";

/// The levels a value can be set at, each overriding the one above it: the
/// app's `settings.json`, a project's `project.json`, a chat's `meta.json`.
enum SettingScope { app, project, chat }

/// Whether a setting is one value across the user's devices, or one value per
/// device.
enum SettingReach {
  /// One value, merged across the devices: the latest change wins.
  everyDevice,

  /// Each device's own value: what may be done on that machine, a path on it,
  /// or the shape of its screen. Published and readable at that device,
  /// writable only there.
  thisDevice,
}

/// What a query at a device that is away answers from.
enum SettingAway {
  /// The copy this device kept of the origin's value, else the fallback.
  cached,

  /// The setting's own fallback: what that machine would do unasked.
  defaulted,

  /// This device's own value at the same address.
  local,
}

/// How a value crosses to another device where what is kept here names what
/// is this machine's — an id, a program's path, its environment.
abstract class SettingPortable<T extends Object> {
  const SettingPortable();

  /// [value] as another device reads it.
  Object? encode(T value);

  /// [raw], as [encode] wrote it, read here: [here] is this device's own
  /// value at the same address, which keeps what of the value is the
  /// machine's.
  T? decode(Object? raw, {T? here});
}

/// How a value is kept in a JSON document. [decode] answers null for
/// anything it cannot read, which a document treats as unset.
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

/// An empty string reads as unset unless [keepEmpty]: builds before the
/// provider flattening fix wrote empty ids.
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

/// Why a write of a setting is refused, or null where it may land.
enum SettingRefusal {
  /// The declaration does not put the key at that level.
  notHere,

  /// A `thisDevice` key: only the device whose document it is changes it.
  ownDevice,

  /// The key does not leave its device.
  unsynced,
}

class Setting<T extends Object> {
  const Setting(
    this.key,
    this.codec, {
    this.scopes = const {SettingScope.app},
    required this.reach,
    this.sync = true,
    this.away = SettingAway.cached,
    this.publishWhile,
    this.merge = const WholeValue(),
    this.portable,
    this.advancedAt = const {},
  });

  final String key;
  final SettingCodec<T> codec;
  final Set<SettingScope> scopes;

  /// Whether this is one value for every device or one per device.
  final SettingReach reach;

  /// Whether the value leaves the device at all. Off for what only describes
  /// the device it is on.
  final bool sync;

  /// What a query at an unreachable origin answers from.
  final SettingAway away;

  /// The app setting that must be on for this to travel besides [sync].
  final DefaultedSetting<bool>? publishWhile;

  /// How two devices' changes to this value become one: whole values unless a
  /// kind says the app merges its items one at a time
  /// ([SyncedKind.perItem]).
  final SyncedKind merge;

  /// How the value is written for another device, where [codec] writes what
  /// only this machine reads. Null leaves both to [codec].
  final SettingPortable<T>? portable;

  /// The levels where Settings draws this only while Advanced Settings is
  /// shown, or while the level holds a value of its own.
  final Set<SettingScope> advancedAt;

  /// Whether this value leaves the device whose app document is [app].
  bool publishedBy(SettingsDocument app) =>
      sync && (publishWhile == null || app.of(publishWhile!));

  /// The stamp this key's publication carries in [doc], with the gate read
  /// from [app]: the later of the key's own stamp and its [publishWhile]
  /// gate's. The gate's stamp is what orders a withdrawal against a reopened
  /// gate, so a value offered after it reopens beats the tombstone written
  /// when it closed.
  Stamp? publishedStamp(SettingsDocument doc, SettingsDocument app) {
    final own = doc.stampOf(key);
    if (publishWhile == null) return own;
    final gate = app.stampOf(publishWhile!.key);
    if (gate == null) return own;
    return own == null || gate.at >= own.at ? gate : own;
  }

  /// Whether [app] withholds this key from the owner's offer: it syncs, but
  /// its [publishWhile] gate is off. Its owner then declares it withdrawn,
  /// because a replica reading an offer that left the key out cannot tell a
  /// clear from an older copy. A key that never leaves the device is not
  /// withdrawn: it was never here.
  bool withdrawnIn(SettingsDocument app) =>
      sync && publishWhile != null && !publishedBy(app);

  /// Why a write of this key into [scope]'s document from another device is
  /// refused, or null where it may land: what the declaration puts at that
  /// level, who may change it, and whether it travels. Publication gates are
  /// [publishedBy]'s, which decide what an offer carries, not what a write is
  /// allowed: a key they withhold is still one this device may be asked for.
  SettingRefusal? refusal(SettingScope scope) {
    if (!scopes.contains(scope)) return SettingRefusal.notHere;
    if (reach == SettingReach.thisDevice) return SettingRefusal.ownDevice;
    if (!sync) return SettingRefusal.unsynced;
    return null;
  }

  /// [raw], as a document holds it, as another device reads it: the portable
  /// codec's writing where the setting declares one, else [raw] itself.
  Object? wireOf(Object? raw) {
    if (raw == null) return null;
    final portable = this.portable;
    if (portable == null) return raw;
    final typed = codec.decode(raw);
    return typed == null ? raw : portable.encode(typed);
  }

  /// [value] as another device reads it: the portable codec's writing where
  /// the setting declares one, else the setting's own; null for unset.
  Object? wireValue(T? value) =>
      value == null ? null : wireOf(codec.encode(value));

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
    required super.reach,
    super.sync,
    super.away,
    super.publishWhile,
    super.merge,
    super.portable,
    super.advancedAt,
  });

  final T fallback;
}

/// When a key last changed, and on which device: what two devices compare to
/// keep the later change.
class Stamp {
  const Stamp({required this.at, this.by});

  /// Milliseconds since the epoch.
  final int at;

  /// The device that made the change, where it is known.
  final String? by;

  Map<String, Object?> toJson() => {"at": at, "by": ?by};

  /// From [toJson], or from a bare number as files wrote before [by].
  static Stamp? fromJson(Object? json) => switch (json) {
    final int at => Stamp(at: at),
    final Map<dynamic, dynamic> map when map["at"] is int => Stamp(
      at: map["at"] as int,
      by: map["by"] is String ? map["by"] as String : null,
    ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is Stamp && other.at == at && other.by == by;

  @override
  int get hashCode => Object.hash(at, by);

  @override
  String toString() => by == null ? "Stamp($at)" : "Stamp($at, $by)";
}

/// One level's settings: a JSON document read through [Setting]s. The JSON
/// is the source of truth, so a key this build does not know — a later
/// build's — is kept through a save. What a key decodes to is cached, since
/// some are read on every model call.
///
/// A [tracking] document also keeps when each key last changed, so two
/// devices keep the later change. That is on below the app's level and at it
/// where the settings namespace carries the stamps between devices;
/// integrations keep their values in a [root] document without them.
class SettingsDocument {
  /// [root] is the app's level, where nothing above inherits: a value equal
  /// to its setting's fallback is not written there, so a file that predates
  /// a default says nothing and gets it. [by] is the device changes here are
  /// stamped with.
  SettingsDocument({
    Map<String, Object?>? json,
    this.root = false,
    bool? tracking,
    this.by,
  }) : _tracking = tracking ?? !root,
       _json = {...?json},
       _modified = {} {
    if (!_tracking) return;
    if (_json.remove(_modifiedKey) case final Map<dynamic, dynamic> times) {
      for (final MapEntry(:key, :value) in times.entries) {
        if (Stamp.fromJson(value) case final stamp?) {
          _modified["$key"] = stamp;
        }
      }
    }
  }

  static const _modifiedKey = "modified";

  final bool root;
  final String? by;
  final bool _tracking;
  final Map<String, Object?> _json;

  /// When each key last changed, and on which device.
  final Map<String, Stamp> _modified;
  final _cache = <String, Object?>{};

  /// The stamp each key held when this copy was taken: what a save of a draft
  /// compares the owner's document against. Null on a document that is not a
  /// copy, which was read from nowhere.
  Map<String, Stamp?>? _read;

  T? read<T extends Object>(Setting<T> setting) {
    if (_cache.containsKey(setting.key)) return _cache[setting.key] as T?;
    return _cache[setting.key] = setting.codec.decode(_json[setting.key]);
  }

  T of<T extends Object>(DefaultedSetting<T> setting) =>
      read(setting) ?? setting.fallback;

  /// Every key held, unknown ones included, without the stamps.
  Map<String, Object?> get raw => Map.unmodifiable(_json);

  /// The value [key] holds, as written, without copying the whole document.
  Object? rawOf(String key) => _json[key];

  /// Every key this document knows of, held or only stamped.
  Iterable<String> get keys => {..._json.keys, ..._modified.keys};

  /// Whether this document holds [key] at all, a set-to-nothing key being
  /// absent and only stamped.
  bool has(String key) => _json.containsKey(key);

  /// When [key] last changed here, null where it never did.
  Stamp? stampOf(String key) => _modified[key];

  /// Whether this document is a copy of another, read at a known point: what
  /// a save of a draft compares the owner's document against. A document
  /// built here is no copy and was read from nowhere.
  bool get isCopy => _read != null;

  /// The stamp [key] was read at, before any change made to this copy: what a
  /// save of a draft compares the owner's document against. Null where it was
  /// read holding none, or not held at all ([readHas] tells the two apart).
  Stamp? readStampOf(String key) =>
      _read != null ? _read![key] : _modified[key];

  /// Whether [key] was held when this copy was taken: a key the draft never
  /// held is not the draft's to clear.
  bool readHas(String key) =>
      _read != null ? _read!.containsKey(key) : has(key);

  /// Sets [key] to [json] as it arrived from another device, with the [stamp]
  /// it carries there: null [json] clears the key, null [stamp] leaves it
  /// untimed. What [json] is is the caller's, so a key this build does not
  /// know is kept as it came.
  void putRaw(String key, Object? json, {Stamp? stamp}) {
    _store(key, json);
    if (stamp == null) {
      _modified.remove(key);
    } else {
      _modified[key] = stamp;
    }
  }

  void set<T extends Object>(Setting<T> setting, T? value) {
    final unset =
        value == null ||
        setting.codec.isEmpty(value) ||
        (root && setting is DefaultedSetting<T> && value == setting.fallback);
    final to = unset ? null : setting.codec.encode(value);
    if (_tracking && !_deep.equals(to, _json[setting.key])) {
      _modified[setting.key] = Stamp(
        at: clock.now().millisecondsSinceEpoch,
        by: by,
      );
    }
    _store(setting.key, to);
  }

  /// Holds [json] under [key], dropping whatever was decoded for it.
  void _store(String key, Object? json) {
    if (json == null) {
      _json.remove(key);
    } else {
      _json[key] = json;
    }
    _cache.remove(key);
  }

  void setAll(Map<Setting, Object?> values) {
    for (final MapEntry(key: setting, :value) in values.entries) {
      setting._setIn(this, value);
    }
  }

  bool get isEmpty => _json.isEmpty && _modified.isEmpty;

  Map<String, Object?> toJson() => {
    ..._json,
    if (_modified.isNotEmpty)
      _modifiedKey: {
        for (final MapEntry(:key, :value) in _modified.entries)
          key: value.toJson(),
      },
  };

  /// The same document, its decoded values kept: a change to the copy drops
  /// only what it sets.
  SettingsDocument copy() => SettingsDocument._copy(this);

  SettingsDocument._copy(SettingsDocument other)
    : root = other.root,
      by = other.by,
      _tracking = other._tracking,
      _json = Map.of(other._json),
      _modified = Map.of(other._modified),
      // A cleared key is stamped and not held, and still counts as read.
      _read = {for (final key in other.keys) key: other._modified[key]} {
    _cache.addAll(other._cache);
  }

  /// Whether this and [other] hold the same values and stamps.
  bool sameAs(SettingsDocument other) =>
      _deep.equals(_json, other._json) &&
      _deep.equals(_modified, other._modified);

  /// The same document without [keys] or their stamps.
  SettingsDocument without(Set<String> keys) {
    final copy = this.copy();
    for (final key in keys) {
      copy._store(key, null);
      copy._modified.remove(key);
      copy._read?.remove(key);
    }
    return copy;
  }

  /// This document back to what [other] held, in place: every reader of this
  /// one — a page, a view — sees the rollback.
  void restore(SettingsDocument other) {
    _json
      ..clear()
      ..addAll(other._json);
    _modified
      ..clear()
      ..addAll(other._modified);
    _cache
      ..clear()
      ..addAll(other._cache);
    _read = other._read == null ? null : Map.of(other._read!);
  }
}

const _deep = DeepCollectionEquality();
