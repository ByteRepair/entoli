import "package:collection/collection.dart";

import "../settings/keys.dart";
import "../settings/setting.dart";

/// What one document offers another: each key it may publish, as a field
/// holding its value under `v` (null where cleared) and the stamp it last
/// changed at, `at` with `by` naming the device.
typedef WireFields = Map<String, Map<String, Object?>>;

const _deep = DeepCollectionEquality();

/// A wire field holding [wireValue] under the [stamp] it changed at.
Map<String, Object?> wireFieldOf(Object? wireValue, Stamp? stamp) => {
  "v": wireValue,
  "at": ?stamp?.at,
  "by": ?stamp?.by,
};

/// [doc]'s published values, key by key with the stamp each last changed at.
///
/// [app] is the document the conditional publication gates read, and their
/// stamps are [Setting.publishedStamp]'s: a key a gate reopened carries the
/// gate's later one. A key merged an item at a time ([Setting.merge]) is left
/// out: the app's codecs carry it. A gated key whose gate is off is not left
/// out silently: [withdrawnFields] declares it.
WireFields offeredFields(
  SettingsDocument doc, {
  required SettingsDocument app,
}) {
  final out = <String, Map<String, Object?>>{};
  for (final key in doc.keys) {
    final setting = SettingKeys.byKey[key];
    if (setting != null &&
        (setting.merge != null || !setting.publishedBy(app))) {
      continue;
    }
    final value = doc.rawOf(key);
    out[key] = wireFieldOf(
      setting == null ? value : setting.wireOf(value),
      setting == null ? doc.stampOf(key) : setting.publishedStamp(doc, app),
    );
  }
  return out;
}

/// The keys [doc]'s owner stopped sharing while they still sync: a
/// `publishWhile` gate is off in [app], so the owner declares each cleared at
/// the stamp [Setting.publishedStamp] gives it. An omission alone says
/// nothing — the receiver cannot tell a key the owner stopped sharing from
/// one an older copy never had — so the withdrawal travels as a field of its
/// own and the replica keeps it as a tombstone: an offer at an older stamp
/// cannot bring the key back, and reopening the gate stamps the value past
/// it. Nothing is cleared on the owner's own document, and an item-merged key
/// is the app's codecs' to withdraw, as in [offeredFields].
WireFields withdrawnFields(
  SettingsDocument doc, {
  required SettingsDocument app,
}) {
  final out = <String, Map<String, Object?>>{};
  for (final key in doc.keys) {
    final setting = SettingKeys.byKey[key];
    if (setting == null || setting.merge != null || !setting.withdrawnIn(app)) {
      continue;
    }
    out[key] = wireFieldOf(null, setting.publishedStamp(doc, app));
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
    doc.putRaw(key, field["v"], stamp: Stamp.fromJson(field));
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
/// another is not written into it. An item-merged key is the app's codecs',
/// a key this build knows is unsynced stays out, and a key this build does not
/// know is kept as it came. Only a field [offered] carries changes [target]: a
/// key it leaves out says nothing, and a key its owner stopped sharing comes
/// as a withdrawal ([withdrawnFields]) at a stamp rather than as an absence.
/// Whether [target] changed.
bool mergeIntoReplica(
  SettingsDocument target,
  WireFields offered, {
  required SettingScope scope,
  required bool localWins,
}) => _mergeFields(
  target,
  offered,
  localWins: localWins,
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
}) => _mergeFields(
  target,
  offered,
  localWins: localWins,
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
  required bool Function(Setting? setting) allowed,
}) {
  bool takes(Setting? setting) => setting?.merge == null && allowed(setting);
  var changed = false;
  for (final group in SettingKeys.groups) {
    final parts = [
      for (final setting in group)
        if (takes(setting)) setting,
    ];
    if (parts.isEmpty) continue;
    if (_mergeGroup(target, parts, offered, localWins: localWins)) {
      changed = true;
    }
  }
  for (final MapEntry(key: key, value: field) in offered.entries) {
    if (_grouped.contains(key) || !takes(SettingKeys.byKey[key])) continue;
    if (mergeField(target, key, field, localWins: localWins)) changed = true;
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
  int? mine;
  // The stamp the group travels on: what a member the offer leaves out is
  // cleared under, so an older offer cannot bring it back.
  Stamp? taken;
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
    final stamp = Stamp.fromJson(field);
    final there = stamp?.at;
    if (there != null && (taken == null || there > taken.at)) taken = stamp;
  }
  // An offer with none of the group says nothing of it, not that it went.
  if (!offeredAny) return false;
  if (!_takes(mine, taken?.at, holds: holdsAny, localWins: localWins)) {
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
      field == null ? taken : Stamp.fromJson(field),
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

/// Merges one wire [field] into [target] at [key]: the later stamp wins, and
/// on the same instant [localWins] decides. Whether [target] changed.
bool mergeField(
  SettingsDocument target,
  String key,
  Map<String, Object?> field, {
  required bool localWins,
}) {
  final value = field["v"];
  final theirs = Stamp.fromJson(field);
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

/// The sentence a write of [setting] into [scope]'s document is refused with,
/// or null where it may land. [owner] is the device the write would change, or
/// null for a write into this device's own document. A key that does not sync
/// is `thisDevice` (a test holds it), so it is refused as one. Publication
/// gates decide what an offer carries, not what a write is allowed.
String? writeRefusal(
  Setting setting, {
  required SettingScope scope,
  String? owner,
}) {
  if (!setting.scopes.contains(scope)) {
    return "${setting.key} is not a setting here";
  }
  if (setting.reach != SettingReach.thisDevice) return null;
  return owner == null
      ? "${setting.key} is this device's own; it can only be changed here"
      : "${setting.key} is $owner's own; it can only be changed there";
}

/// Why a peer's write of [fields] to [target], this device's own [scope]
/// document, is refused, or null where it may land. A field carries the stamp
/// the sender read the key at; a key that has moved here since is refused
/// rather than overwritten, so the sender is told its page is stale. Every key
/// is checked before any is written, so the group lands whole or not at all.
String? writeCheck(
  SettingsDocument target, {
  required SettingScope scope,
  required WireFields fields,
}) {
  for (final MapEntry(key: key, value: field) in fields.entries) {
    if (SettingKeys.byKey[key] case final setting?) {
      if (writeRefusal(setting, scope: scope) case final refusal?) {
        return refusal;
      }
    }
    if (target.stampOf(key) != Stamp.fromJson(field)) {
      return "$key changed here since it was read";
    }
  }
  return null;
}
