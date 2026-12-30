import "package:collection/collection.dart";

import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/sync/data_merge.dart";

const _deep = DeepCollectionEquality();

/// The app's side of a setting the schema merges an item at a time: where
/// that setting's items are kept and how they are written back. One codec per
/// declaration whose `merge` says how its items settle.
abstract interface class SyncedNodes {
  /// [setting]'s items as its wire value holds them, empty where this device
  /// does not share them.
  SyncedItems read(Setting setting);

  /// Makes [items] what this device holds for [setting]. [replaced] is a
  /// provider gone for another of its name, the removed id to the kept one.
  Future<void> write(
    Setting setting,
    SyncedItems items, {
    Map<String, String> replaced = const {},
  });

  /// [setting]'s kind is shared anew after one device left it out: grant
  /// what it holds anew.
  Future<void> renewed(Setting setting);

  /// [setting]'s [items] as a replica of the other device's document keeps
  /// them, by setting key: what that device shares, in the shape its reader
  /// knows. Empty where the setting is that device's own and not read here.
  Map<String, Object?> replicaFields(Setting setting, SyncedItems items);
}

/// The settings the schema merges an item at a time
/// ([SettingKeys.itemMerged]): each one's items go through the app's codec
/// for it ([SyncedNodes]) under the declaration's own key, and the two
/// devices' items settle together ([mergeSettings]). Every other setting a
/// document carries is merged as one value, in the document itself.
class NodeFields {
  /// Bound by the container once the providers and secrets can be read; null
  /// until then, which offers nothing.
  SyncedNodes? nodes;

  /// The declarations the schema merges an item at a time: each travels
  /// through the app's codec for it, under its own key.
  static final _settings = SettingKeys.itemMerged;

  /// The keys the codecs encode themselves, which the document's own merge
  /// leaves to them.
  static final Set<String> keys = Set.unmodifiable({
    for (final setting in _settings) setting.key,
  });

  /// Every item the bound codec holds: what an offer of this device's carries.
  SyncedItems all() {
    final bound = nodes;
    if (bound == null) return const {};
    return {for (final setting in _settings) ...bound.read(setting)};
  }

  /// [doc]'s item-merged settings as an offer carries them, encoded from
  /// [items]. A declaration says what it shares itself: its items are empty
  /// where this device does not share them, and a replica holds none of the
  /// gate's own key (it does not sync) for a reply to be gated on. A node key
  /// carries [Setting.publishedStamp] as well, so the empty items a closed
  /// gate sends and the items a reopened one sends are ordered by the gate's
  /// stamp.
  WireFields fieldsOf(SettingsDocument doc, {required SyncedItems items}) {
    final fields = <String, Map<String, Object?>>{};
    for (final setting in _settings) {
      fields[setting.key] = wireFieldOf(
        _itemsOf(items, setting),
        setting.publishedStamp(doc, doc),
      );
    }
    return fields;
  }

  /// What two devices last agreed [items] were, for the next merge's base.
  MergeBase baseOf(SyncedItems items) =>
      MergeBase.of(items, kinds: SettingKeys.mergeKinds);

  /// The item-merged settings [fields] carry written into [replica], the copy
  /// kept of the device they came from, in the shape that device's own
  /// document keeps them, so a replica answers what its owner shares. Whether
  /// the replica changed.
  bool mergeReplica(SettingsDocument replica, WireFields fields) {
    final bound = nodes;
    if (bound == null) return false;
    var changed = false;
    for (final setting in _settings) {
      final field = fields[setting.key];
      if (field == null) continue;
      final stamp = Stamp.fromJson(field);
      for (final MapEntry(:key, :value)
          in bound.replicaFields(setting, _itemFields(field["v"])).entries) {
        final mine = replica.stampOf(key);
        // An older stamp is not this replica's to take, nor an untimed one
        // over a timed.
        if (mine != null && (stamp == null || mine.at > stamp.at)) continue;
        if (stamp == mine && _deep.equals(replica.rawOf(key), value)) continue;
        replica.putRaw(key, value, stamp: stamp);
        changed = true;
      }
    }
    return changed;
  }

  /// Merges the item-merged settings an offer carried with this device's and
  /// writes what it settles here. Answers the items now held and what the pair
  /// now agrees; where no codec is bound nothing is merged, and the base is
  /// null for the caller to keep the one it had.
  /// [agreedIsTheirs] is true where the peer's items are what the pair now
  /// agrees on.
  Future<({SyncedItems agreed, MergeBase? base})> merge(
    WireFields fields, {
    required bool localWins,
    required MergeBase? base,
    bool agreedIsTheirs = false,
  }) async {
    final bound = nodes;
    if (bound == null) {
      return (agreed: const <String, Map<String, Object?>>{}, base: null);
    }
    final localByKey = {
      for (final setting in _settings) setting.key: bound.read(setting),
    };
    final localItems = {for (final items in localByKey.values) ...items};
    final remoteItems = _itemsIn(fields);
    // Whether the two share this kind at all: an offer from a side that does
    // not sync it says nothing of it.
    final shared = {
      for (final setting in _settings)
        setting.key: setting.merge.sharedBy(
          localByKey[setting.key]!,
          _itemsOf(remoteItems, setting),
        ),
    };
    final renewed = <Setting>[];
    if (base case final agreed?) {
      for (final setting in _settings) {
        if (!setting.merge.agreedIn(agreed) && shared[setting.key]!) {
          renewed.add(setting);
        }
      }
    }
    final (:items, :replaced) = mergeSettings(
      local: localItems,
      remote: remoteItems,
      base: base,
      localWins: localWins,
      kinds: SettingKeys.mergeKinds,
    );
    for (final setting in _settings) {
      if (!shared[setting.key]!) continue;
      await bound.write(setting, _itemsOf(items, setting), replaced: replaced);
    }
    for (final setting in renewed) {
      await bound.renewed(setting);
    }
    final agreed = agreedIsTheirs ? remoteItems : items;
    return (agreed: agreed, base: baseOf(agreed));
  }

  static SyncedItems _itemsOf(SyncedItems items, Setting setting) => {
    for (final MapEntry(:key, :value) in items.entries)
      if (setting.merge.owns(key)) key: value,
  };

  static SyncedItems _itemFields(Object? value) => value is Map
      ? {
          for (final entry in value.entries)
            if (entry.value is Map)
              "${entry.key}": Map<String, Object?>.from(entry.value as Map),
        }
      : const {};

  /// Every item an offer's fields carry.
  SyncedItems _itemsIn(WireFields fields) => {
    for (final setting in _settings) ..._itemFields(fields[setting.key]?["v"]),
  };
}
