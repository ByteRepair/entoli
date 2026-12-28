import "package:collection/collection.dart";

import "../settings/keys.dart";
import "../settings/setting.dart";

/// What one document offers another: each key it may publish, as a field
/// holding its value under `v` (null where cleared) and the stamp it last
/// changed at, `at` with `by` naming the device.
typedef WireFields = Map<String, Map<String, Object?>>;

const _deep = DeepCollectionEquality();

Map<String, Object?> wireField(
  SettingsDocument doc,
  String key,
  Object? wireValue,
) {
  final stamp = doc.stampOf(key);
  return {"v": wireValue, "at": ?stamp?.at, "by": ?stamp?.by};
}

/// The stamp [field] carries, null where it carries none.
Stamp? wireStamp(Map<String, Object?> field) {
  final at = field["at"];
  final by = field["by"];
  return at is int ? Stamp(at: at, by: by is String ? by : null) : null;
}

/// [doc]'s published values, key by key with the stamp each last changed at.
///
/// [app] is the document the conditional publication gates read. [handled]
/// are keys the caller encodes itself — the node replicators, a provider with
/// its stored key among its fields — and are left out here.
WireFields offeredFields(
  SettingsDocument doc, {
  required SettingsDocument app,
  Set<String> handled = const {},
}) {
  final out = <String, Map<String, Object?>>{};
  final keys = {...doc.raw.keys, ...doc.stampedKeys};
  for (final key in keys) {
    if (handled.contains(key)) continue;
    final setting = SettingKeys.byKey[key];
    if (setting != null && !setting.publishedBy(app)) continue;
    final value = doc.raw[key];
    out[key] = wireField(
      doc,
      key,
      value == null ? null : _wireOf(setting, value),
    );
  }
  return out;
}

Object? _wireOf(Setting? setting, Object value) {
  final portable = setting?.portable;
  if (portable == null) return value;
  final typed = setting!.codec.decode(value);
  return typed == null ? value : portable.encode(typed);
}

/// [doc]'s published `everyDevice` values: the ones two devices holding the
/// same document merge — a chat's settings on the device keeping a copy of it
/// and on its home, which are two views of one document rather than one
/// device's copy of another's.
WireFields everyDeviceFields(
  SettingsDocument doc, {
  required SettingsDocument app,
}) => {
  for (final MapEntry(key: key, value: field) in offeredFields(
    doc,
    app: app,
  ).entries)
    if (SettingKeys.byKey[key]?.reach == SettingReach.everyDevice) key: field,
};

/// Whether [a] and [b] hold the same fields: the same value at each key, with
/// the same stamp.
bool sameFields(WireFields a, WireFields b) => _deep.equals(a, b);

/// A document holding [fields] as they came: each value under the stamp it
/// carries, for what is made from another device's answer rather than read
/// from a file.
SettingsDocument documentOf(WireFields fields, {bool root = false}) {
  final doc = SettingsDocument(root: root, tracking: true);
  for (final MapEntry(key: key, value: field) in fields.entries) {
    doc.putRaw(key, field["v"], stamp: wireStamp(field));
  }
  return doc;
}

/// Whether [setting] is one [scope]'s document may hold: a key this build does
/// not know is a later build's, and kept as it came.
bool _itsOwn(Setting? setting, SettingScope scope) =>
    setting == null || setting.scopes.contains(scope);

/// Merges [offered] into [target] key by key, for a replica of the document
/// they came from: the later stamp wins, and on the same instant [localWins]
/// decides. [scope] is the level [target] is, so a key that only belongs to
/// another is not written into it. Keys in [handled] are the node replicators',
/// a key this build knows is unsynced stays out, and a key this build does not
/// know is kept as it came. Whether [target] changed.
bool mergeIntoReplica(
  SettingsDocument target,
  WireFields offered, {
  required SettingScope scope,
  required bool localWins,
  Set<String> handled = const {},
}) => _mergeFields(
  target,
  offered,
  localWins: localWins,
  handled: handled,
  allowed: (setting) => (setting?.sync ?? true) && _itsOwn(setting, scope),
);

/// Merges the `everyDevice` keys of [offered] into [target], this device's own
/// document: one shared value, the later change's. [scope] is the level
/// [target] is. [app] is the app document this device's gates read. Whether
/// [target] changed.
bool mergeEveryDevice(
  SettingsDocument target,
  WireFields offered, {
  required SettingScope scope,
  required SettingsDocument app,
  required bool localWins,
  Set<String> handled = const {},
}) => _mergeFields(
  target,
  offered,
  localWins: localWins,
  handled: handled,
  allowed: (setting) =>
      setting != null &&
      setting.reach == SettingReach.everyDevice &&
      setting.publishedBy(app) &&
      _itsOwn(setting, scope),
);

bool _mergeFields(
  SettingsDocument target,
  WireFields offered, {
  required bool localWins,
  required Set<String> handled,
  required bool Function(Setting? setting) allowed,
}) {
  var changed = false;
  // What only means something together travels whole, from the side whose
  // last change to any of it was later.
  final grouped = <String>{
    for (final group in SettingKeys.groups)
      for (final setting in group) setting.key,
  };
  for (final group in SettingKeys.groups) {
    final parts = [
      for (final setting in group)
        if (!handled.contains(setting.key) && allowed(setting)) setting,
    ];
    if (parts.isEmpty) continue;
    if (_mergeGroup(target, parts, offered, localWins: localWins)) {
      changed = true;
    }
  }
  for (final MapEntry(key: key, value: field) in offered.entries) {
    if (handled.contains(key) || grouped.contains(key)) continue;
    final setting = SettingKeys.byKey[key];
    if (!allowed(setting)) continue;
    if (_mergeOne(target, key, field, localWins: localWins)) changed = true;
  }
  return changed;
}

/// One group taken whole where the offer's last change to any of it was later
/// than this document's — or the same, where this document does not win.
bool _mergeGroup(
  SettingsDocument target,
  List<Setting> group,
  WireFields offered, {
  required bool localWins,
}) {
  int? mine, theirs;
  var offeredAny = false;
  var holdsAny = false;
  for (final setting in group) {
    final key = setting.key;
    if (target.has(key)) holdsAny = true;
    final here = target.stampOf(key)?.at;
    if (here != null && (mine == null || here > mine)) mine = here;
    final field = offered[key];
    if (field == null) continue;
    offeredAny = true;
    final there = wireStamp(field)?.at;
    if (there != null && (theirs == null || there > theirs)) theirs = there;
  }
  // An offer with none of the group says nothing of it, not that it went.
  if (!offeredAny) return false;
  final bool take;
  if (mine == null && theirs == null) {
    // Neither side timed a change: fill a document holding none of it, and
    // keep what this one holds.
    take = !localWins || !holdsAny;
  } else {
    final here = mine ?? 0, there = theirs ?? 0;
    take = there > here || (there == here && !localWins);
  }
  if (!take) return false;
  var changed = false;
  for (final setting in group) {
    final key = setting.key;
    final field = offered[key];
    final value = field?["v"];
    final stamp = field == null ? null : wireStamp(field);
    if (_deep.equals(target.raw[key], value) && target.stampOf(key) == stamp) {
      continue;
    }
    target.putRaw(key, value, stamp: stamp);
    changed = true;
  }
  return changed;
}

bool _mergeOne(
  SettingsDocument target,
  String key,
  Map<String, Object?> field, {
  required bool localWins,
}) {
  final value = field["v"];
  final theirs = wireStamp(field);
  final mine = target.stampOf(key);
  final held = target.raw[key];
  if (_deep.equals(held, value) && mine == theirs) return false;
  final bool take;
  if (mine == null && theirs == null) {
    // Neither side timed a change: fill a document that does not hold it,
    // and keep what this one holds.
    take = !localWins || !target.has(key);
  } else {
    final here = mine?.at ?? 0, there = theirs?.at ?? 0;
    take = there > here || (there == here && !localWins);
  }
  if (!take) return false;
  target.putRaw(key, value, stamp: theirs);
  return true;
}

/// Applies a peer's write of [key] to [target], this device's own document,
/// stamped [at] by the device [by]. [app] is the document this device's gates
/// read. Null where it landed, or the reason it was refused.
String? applyWrite(
  SettingsDocument target, {
  required SettingScope scope,
  required SettingsDocument app,
  required String key,
  required Object? value,
  required int at,
  required String by,
}) {
  final setting = SettingKeys.byKey[key];
  if (setting != null) {
    if (!setting.scopes.contains(scope)) return "$key is not a setting here";
    if (setting.reach == SettingReach.thisDevice) {
      return "$key is this device's own; it can only be changed here";
    }
    if (!setting.sync) return "$key stays on this device";
    if (!setting.publishedBy(app)) return "$key is not shared from here";
  }
  final mine = target.stampOf(key);
  final held = target.raw[key];
  if (mine != null &&
      (mine.at > at || (mine.at == at && !_deep.equals(held, value)))) {
    return "a later change is already held";
  }
  target.putRaw(
    key,
    value,
    stamp: Stamp(at: at, by: by),
  );
  return null;
}
