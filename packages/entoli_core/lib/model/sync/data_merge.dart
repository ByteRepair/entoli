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
) => wireFieldOf(wireValue, doc.stampOf(key));

/// A wire field holding [wireValue] under the [stamp] it changed at.
Map<String, Object?> wireFieldOf(Object? wireValue, Stamp? stamp) => {
  "v": wireValue,
  "at": ?stamp?.at,
  "by": ?stamp?.by,
};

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
  for (final key in doc.keys) {
    if (handled.contains(key)) continue;
    final setting = SettingKeys.byKey[key];
    if (setting != null && !setting.publishedBy(app)) continue;
    final value = doc.rawOf(key);
    out[key] = wireField(
      doc,
      key,
      setting == null ? value : setting.wireOf(value),
    );
  }
  return out;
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
SettingsDocument documentOf(WireFields fields) {
  final doc = SettingsDocument(tracking: true);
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
/// know is kept as it came. [offered] is the owner's whole published document:
/// a gated key it leaves out is one the owner stopped sharing, and goes from
/// [target] ([_withdrawGated]). Whether [target] changed.
bool mergeIntoReplica(
  SettingsDocument target,
  WireFields offered, {
  required SettingScope scope,
  required bool localWins,
  Set<String> handled = const {},
}) {
  final merged = _mergeFields(
    target,
    offered,
    localWins: localWins,
    handled: handled,
    allowed: (setting) => (setting?.sync ?? true) && _itsOwn(setting, scope),
  );
  final withdrawn = _withdrawGated(
    target,
    offered,
    scope: scope,
    handled: handled,
  );
  return merged || withdrawn;
}

/// The declarations a publication gate ([Setting.publishWhile]) may keep out
/// of their owner's offer.
final _gated = [
  for (final setting in SettingKeys.all)
    if (setting.publishWhile != null) setting,
];

/// Clears from [target] the keys [scope]'s document holds that its owner
/// stopped sharing: a publication gate keeps a key out of the owner's offer,
/// and a replica holds only what the owner shares. A key the replica never
/// held is left as it is — never set is not shared either. Whether [target]
/// changed.
bool _withdrawGated(
  SettingsDocument target,
  WireFields offered, {
  required SettingScope scope,
  required Set<String> handled,
}) {
  var changed = false;
  for (final setting in _gated) {
    if (handled.contains(setting.key) ||
        !_itsOwn(setting, scope) ||
        offered.containsKey(setting.key)) {
      continue;
    }
    if (!target.has(setting.key) && target.stampOf(setting.key) == null) {
      continue;
    }
    target.putRaw(setting.key, null);
    changed = true;
  }
  return changed;
}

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
    if (handled.contains(key) || _grouped.contains(key)) continue;
    final setting = SettingKeys.byKey[key];
    if (!allowed(setting)) continue;
    if (_mergeOne(target, key, field, localWins: localWins)) changed = true;
  }
  return changed;
}

/// The keys that only mean something together, which travel whole.
final _grouped = {
  for (final group in SettingKeys.groups)
    for (final setting in group) setting.key,
};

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
  if (!_takes(mine, theirs, holds: holdsAny, localWins: localWins)) {
    return false;
  }
  var changed = false;
  for (final setting in group) {
    final key = setting.key;
    final field = offered[key];
    if (_putField(
      target,
      key,
      field?["v"],
      field == null ? null : wireStamp(field),
    )) {
      changed = true;
    }
  }
  return changed;
}

/// [target] holding [value] under [stamp] at [key], whether it changed.
bool _putField(
  SettingsDocument target,
  String key,
  Object? value,
  Stamp? stamp,
) {
  if (_deep.equals(target.rawOf(key), value) && target.stampOf(key) == stamp) {
    return false;
  }
  target.putRaw(key, value, stamp: stamp);
  return true;
}

/// Whether an offer's last change at [theirs] lands over this document's
/// [mine]; with neither timed, only into a document not [holds] the key.
bool _takes(
  int? mine,
  int? theirs, {
  required bool holds,
  required bool localWins,
}) {
  if (mine == null && theirs == null) return !localWins || !holds;
  final here = mine ?? 0, there = theirs ?? 0;
  return there > here || (there == here && !localWins);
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
  if (!_takes(
    mine?.at,
    theirs?.at,
    holds: target.has(key),
    localWins: localWins,
  )) {
    return false;
  }
  return _putField(target, key, value, theirs);
}

/// The sentence a write of [setting] by another device into [scope]'s
/// document is refused with, or null where it may land. [app] is the owner's
/// app document, which the publication gates read.
String? peerWriteRefusal(
  Setting setting, {
  required SettingScope scope,
  required SettingsDocument app,
}) => switch (setting.refusal(scope, app: app)) {
  null => null,
  SettingRefusal.notHere => "${setting.key} is not a setting here",
  SettingRefusal.ownDevice =>
    "${setting.key} is this device's own; it can only be changed here",
  SettingRefusal.unsynced => "${setting.key} stays on this device",
  SettingRefusal.notShared => "${setting.key} is not shared from here",
};

/// Applies a peer's write of [fields] to [target], this device's own document,
/// each key's value stamped [at] by the device [by]. A field carries the stamp
/// the sender read the key at ([wireStamp]); a key that has moved here since
/// is refused rather than overwritten, so the sender is told its page is
/// stale. The group lands whole or not at all: every key is checked before any
/// is written. [app] is the document this device's gates read. Null where it
/// landed, or the reason it was refused.
String? applyWrite(
  SettingsDocument target, {
  required SettingScope scope,
  required SettingsDocument app,
  required WireFields fields,
  required int at,
  required String by,
}) {
  final writes = <(String, Object?)>[];
  for (final MapEntry(key: key, value: field) in fields.entries) {
    final setting = SettingKeys.byKey[key];
    if (setting != null) {
      final refusal = peerWriteRefusal(setting, scope: scope, app: app);
      if (refusal != null) return refusal;
    }
    if (target.stampOf(key) != wireStamp(field)) {
      return "$key changed here since it was read";
    }
    writes.add((key, field["v"]));
  }
  for (final (key, value) in writes) {
    target.putRaw(
      key,
      value,
      stamp: Stamp(at: at, by: by),
    );
  }
  return null;
}
