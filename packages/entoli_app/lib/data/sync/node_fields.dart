import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/sync/data_merge.dart";

/// The app's side of one setting the schema merges an item at a time: where
/// its items are kept and how they are written back.
abstract interface class SyncedNode {
  /// The items as the wire value holds them, empty where this device does
  /// not share them.
  SyncedItems read();

  Future<void> write(
    SyncedItems items, {
    Map<String, String> replaced = const {},
  });

  /// The kind is shared anew after one device left it out: grant what it
  /// holds anew.
  Future<void> renewed();

  /// [items] as a replica of the other device's document keeps them, by
  /// setting key: what that device shares, in the shape its reader knows.
  /// Empty where the setting is that device's own and not read here.
  Map<String, Object?> replicaFields(SyncedItems items);
}

/// The settings the schema merges an item at a time
/// ([SettingKeys.itemMerged]). Every other setting a document carries is
/// merged as one value, in the document itself.
class NodeFields {
  /// Each item-merged setting's node, bound by the container once the
  /// providers and secrets can be read; null until then, which offers
  /// nothing.
  Map<Setting, SyncedNode>? nodes;

  static final _settings = SettingKeys.itemMerged;

  /// Every item the bound codec holds: what an offer of this device's carries.
  SyncedItems all() {
    final bound = nodes;
    if (bound == null) return const {};
    return {for (final node in bound.values) ...node.read()};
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

  /// The item-merged settings [fields] carry written into [replica], the copy
  /// kept of the device they came from, in the shape that device's own
  /// document keeps them, so a replica answers what its owner shares.
  void mergeReplica(SettingsDocument replica, WireFields fields) {
    final bound = nodes;
    if (bound == null) return;
    for (final setting in _settings) {
      final field = fields[setting.key];
      if (field == null) continue;
      for (final MapEntry(:key, :value)
          in bound[setting]!.replicaFields(_itemFields(field["v"])).entries) {
        mergeField(replica, key, {...field, "v": value}, localWins: false);
      }
    }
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
    final remoteItems = {
      for (final setting in _settings)
        ..._itemFields(fields[setting.key]?["v"]),
    };
    // A write awaits, and an edit made here meanwhile would be undone by the
    // writes after it: the merge starts over from what is held then. Merging
    // what it already wrote again settles on the same items.
    attempt:
    while (true) {
      final localByKey = _read(bound);
      // Whether the two share this kind at all: an offer from a side that
      // does not sync it says nothing of it.
      final shared = {
        for (final setting in _settings)
          setting.key: setting.merge!.sharedBy(
            localByKey[setting.key]!,
            _itemsOf(remoteItems, setting),
          ),
      };
      final (:items, :replaced) = mergeSettings(
        local: {for (final items in localByKey.values) ...items},
        remote: remoteItems,
        base: base,
        localWins: localWins,
      );
      // What the nodes hold, with this merge's own writes in it.
      final held = {...localByKey};
      for (final setting in _settings) {
        if (!shared[setting.key]!) continue;
        if (!sameFields(_read(bound), held)) continue attempt;
        final node = bound[setting]!;
        await node.write(_itemsOf(items, setting), replaced: replaced);
        held[setting.key] = node.read();
      }
      if (base case final agreed?) {
        for (final setting in _settings) {
          if (!setting.merge!.agreedIn(agreed) && shared[setting.key]!) {
            await bound[setting]!.renewed();
          }
        }
      }
      final agreed = agreedIsTheirs ? remoteItems : items;
      return (agreed: agreed, base: MergeBase.of(agreed));
    }
  }

  static Map<String, SyncedItems> _read(Map<Setting, SyncedNode> bound) => {
    for (final setting in _settings) setting.key: bound[setting]!.read(),
  };

  static SyncedItems _itemsOf(SyncedItems items, Setting setting) => {
    for (final MapEntry(:key, :value) in items.entries)
      if (setting.merge!.owns(key)) key: value,
  };

  static SyncedItems _itemFields(Object? value) => value is Map
      ? {
          for (final entry in value.entries)
            if (entry.value is Map)
              "${entry.key}": Map<String, Object?>.from(entry.value as Map),
        }
      : const {};
}
