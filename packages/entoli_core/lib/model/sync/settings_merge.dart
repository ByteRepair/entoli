import "dart:convert";

import "package:collection/collection.dart";
import "package:crypto/crypto.dart";

import "../llm_provider.dart" show customModelsKey, providerNameKey;

/// What two paired devices keep in step of their settings, item by item, each
/// of one [SyncedKind]. An item is its fields as JSON
/// values; one the device does not have is not in the map.
typedef SyncedItems = Map<String, Map<String, Object?>>;

/// A kind of settings kept in step. Its items merge as any do; what else has
/// to hold of them is [settle]'s.
sealed class SyncedKind {
  const SyncedKind();

  static const all = <SyncedKind>[SyncedProfile(), SyncedProviders()];

  /// [items], which may hold other kinds' too, as a merge leaves them. Where
  /// something must give way, the [winner]'s stays.
  MergedSettings settle(SyncedItems items, {required SyncedItems winner}) =>
      (items: items, replaced: const {});
}

/// The user's profile, one item.
class SyncedProfile extends SyncedKind {
  const SyncedProfile();

  static const item = "profile";
}

/// The providers, an item each. Two left sharing a name are one too many, a
/// name being what a model is picked by.
class SyncedProviders extends SyncedKind {
  const SyncedProviders();

  static const _prefix = "provider:";

  static String itemOf(String id) => "$_prefix$id";

  /// The provider [item] is, or null for an item that is not one.
  static String? idOf(String item) =>
      item.startsWith(_prefix) ? item.substring(_prefix.length) : null;

  /// Of two entries sharing a name — each device having added Ollama Cloud
  /// for itself, under ids of its own — the one the [winner] has under that
  /// name stays and the other goes. Where the winner has neither under it, as
  /// when the loser renamed one onto the other's, the first by id stays, so
  /// both sides keep the same one.
  @override
  MergedSettings settle(SyncedItems items, {required SyncedItems winner}) {
    final byName = items.keys
        .where((key) => idOf(key) != null)
        .groupListsBy((key) => _nameOf(key, items[key]!));
    final replaced = <String, String>{
      for (final MapEntry(key: name, value: keys) in byName.entries)
        if (keys.length > 1)
          for (final gone in (keys..sort(_winnerFirst(name, winner))).skip(1))
            idOf(gone)!: idOf(keys.first)!,
    };
    return (
      items: {
        for (final MapEntry(:key, :value) in items.entries)
          if (!replaced.containsKey(idOf(key))) key: value,
      },
      replaced: replaced,
    );
  }

  static String _nameOf(String key, Map<String, Object?> item) =>
      providerNameKey(item["name"] as String? ?? idOf(key)!);

  /// The key the [winner] holds under [name] first, then by id.
  static Comparator<String> _winnerFirst(String name, SyncedItems winner) {
    int rank(String key) => switch (winner[key]) {
      final item? when _nameOf(key, item) == name => 0,
      _ => 1,
    };
    return (a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.compareTo(b);
    };
  }
}

const _deep = DeepCollectionEquality();

const _customModelsPrefix = "$customModelsKey:";

String _customModelsFieldOf(String id) => "$_customModelsPrefix$id";

String? _customModelIdOf(String key) => key.startsWith(_customModelsPrefix)
    ? key.substring(_customModelsPrefix.length)
    : null;

/// A provider's hand-added models, in its JSON map form: model id to model.
/// Null where [value] is not such a map.
Map<String, Object?>? _modelsOf(Object? value) {
  if (value is! Map) return null;
  if (value.keys.any((key) => key is! String)) return null;
  return value.cast<String, Object?>();
}

/// Who wins where both devices changed the same thing since they last
/// agreed: one of the two, or neither, which is the two not syncing these at
/// all. Chosen on one device, the first time the two meet, and carried to
/// the other with the time it was chosen, so a later choice on either wins.
class SyncPrecedence {
  const SyncPrecedence({required this.winner, required this.decidedAt});

  /// The device whose edit is kept, or null where these are not synced.
  final String? winner;
  final DateTime decidedAt;

  bool get syncs => winner != null;

  Map<String, Object?> toJson() => {
    "winner": winner,
    "decidedAt": decidedAt.toUtc().toIso8601String(),
  };

  static SyncPrecedence? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse("${json["decidedAt"]}");
    if (at == null) return null;
    final winner = json["winner"];
    return SyncPrecedence(
      winner: winner is String ? winner : null,
      decidedAt: at,
    );
  }

  /// The later of [a] and [b]; on the same instant, the one naming the
  /// greater winner, so both devices settle on the same one.
  static SyncPrecedence? later(SyncPrecedence? a, SyncPrecedence? b) {
    if (a == null || b == null) return a ?? b;
    final order = a.decidedAt.compareTo(b.decidedAt);
    if (order != 0) return order > 0 ? a : b;
    return (a.winner ?? "").compareTo(b.winner ?? "") >= 0 ? a : b;
  }

  @override
  bool operator ==(Object other) =>
      other is SyncPrecedence &&
      other.winner == winner &&
      other.decidedAt == decidedAt;

  @override
  int get hashCode => Object.hash(winner, decidedAt);
}

/// What two devices last agreed each item was, field by field, as hashes:
/// enough to tell which side changed a field since, and nothing a provider's
/// key could be read back out of. A field that is null is not in it. A
/// provider's hand-added models are kept a model at a time.
class MergeBase {
  const MergeBase(this.items);

  /// Per item, per field, the hash of the value agreed.
  final Map<String, Map<String, String>> items;

  static MergeBase of(SyncedItems items) => MergeBase({
    for (final MapEntry(:key, :value) in items.entries) key: fieldsOf(value),
  });

  /// [item]'s fields that hold anything, each as its hash. A provider's
  /// hand-added `customModels` are recorded one model at a time, so two
  /// devices that each changed a different model keep both.
  static Map<String, String> fieldsOf(Map<String, Object?> item) =>
      _fieldsOf(item, perModel: true);

  /// [item]'s fields as hashes, an old base's whole hash for hand-added
  /// models where [perModel] is false.
  static Map<String, String> _fieldsOf(
    Map<String, Object?> item, {
    required bool perModel,
  }) {
    final fields = <String, String>{};
    for (final MapEntry(:key, :value) in item.entries) {
      if (value == null) continue;
      final models = perModel && key == customModelsKey
          ? _modelsOf(value)
          : null;
      if (models == null) {
        fields[key] = hashOf(value);
      } else {
        for (final MapEntry(:key, :value) in models.entries) {
          if (value != null) fields[_customModelsFieldOf(key)] = hashOf(value);
        }
      }
    }
    return fields;
  }

  /// One value's hash, over its JSON with keys in order, so two maps that
  /// differ only in how they were built hash the same.
  static String hashOf(Object? value) =>
      "${sha256.convert(utf8.encode(jsonEncode(_canonical(value))))}";

  static Object? _canonical(Object? value) => switch (value) {
    final Map<dynamic, dynamic> map => {
      for (final key in map.keys.map((k) => "$k").toList()..sort())
        key: _canonical(map[key]),
    },
    final List<dynamic> list => [for (final v in list) _canonical(v)],
    _ => value,
  };

  /// Whether [items] is what was agreed.
  bool agrees(SyncedItems items) =>
      items.length == this.items.length &&
      items.entries.every((item) {
        final agreed = this.items[item.key];
        return agreed != null && _itemAgrees(item.value, agreed);
      });

  /// Whether [item] is what [agreed] records. A base from before a provider's
  /// hand-added models were kept one at a time holds the field's whole hash,
  /// so [item]'s models are hashed the old way against it.
  static bool _itemAgrees(
    Map<String, Object?> item,
    Map<String, String> agreed,
  ) => const MapEquality<String, String>().equals(
    _fieldsOf(item, perModel: !agreed.containsKey(customModelsKey)),
    agreed,
  );

  Map<String, Object?> toJson() => items;

  static MergeBase? fromJson(Object? json) {
    if (json is! Map) return null;
    return MergeBase({
      for (final MapEntry(:key, :value) in json.entries)
        if (value is Map)
          "$key": {
            for (final field in value.entries) "${field.key}": "${field.value}",
          },
    });
  }
}

/// [local] and [remote] made one, against what the two last agreed: where
/// only one side changed a field since, its edit is kept; where both changed
/// it, differently, the [localWins] side's is. An item one side removed and
/// the other left alone goes; one removed against an edit is the winner's
/// to keep or drop.
///
/// An item the two never agreed on — every item at a first sync — is kept
/// where only one side has it, and taken whole from the winner where both
/// do: the profile the user chose to keep, not a mix of the two. A provider's
/// hand-added models are the exception: they merge one model at a time, so
/// models added on either device are both kept.
///
/// Each [SyncedKind] then settles what is left, [MergedSettings.replaced]
/// saying which providers went for which.
///
/// Symmetric: the other device, passing its own side as [local] and the
/// opposite [localWins], reaches the same items.
MergedSettings mergeSettings({
  required SyncedItems local,
  required SyncedItems remote,
  required MergeBase? base,
  required bool localWins,
}) {
  MergedSettings merged = (
    items: {
      for (final key in {...local.keys, ...remote.keys})
        key: ?_mergeItem(local[key], remote[key], base?.items[key], localWins),
    },
    replaced: const {},
  );
  for (final kind in SyncedKind.all) {
    final (:items, :replaced) = kind.settle(
      merged.items,
      winner: localWins ? local : remote,
    );
    merged = (items: items, replaced: {...merged.replaced, ...replaced});
  }
  return merged;
}

/// What a merge settles on, and the providers it took out for another of
/// the same name: a removed id to the kept one.
typedef MergedSettings = ({SyncedItems items, Map<String, String> replaced});

Map<String, Object?>? _mergeItem(
  Map<String, Object?>? mine,
  Map<String, Object?>? theirs,
  Map<String, String>? agreed,
  bool localWins,
) {
  if (mine == null || theirs == null) {
    final present = mine ?? theirs;
    // Gone from one side: kept only where the other changed it since, and
    // then only if that side wins.
    if (present == null || agreed == null) return present;
    if (MergeBase._itemAgrees(present, agreed)) return null;
    return (mine != null) == localWins ? present : null;
  }
  if (agreed == null) {
    final winner = localWins ? mine : theirs;
    final models = _mergeCustomModels(
      mine[customModelsKey],
      theirs[customModelsKey],
      const {},
      localWins,
    );
    if (models == null) return winner;
    return {...winner, customModelsKey: models};
  }
  final fields = <String, Object?>{};
  for (final field in {...mine.keys, ...theirs.keys}) {
    final a = mine[field], b = theirs[field];
    final value = field == customModelsKey
        ? _mergeCustomModels(a, b, agreed, localWins)
        : _mergeFieldValue(a, b, agreed[field], localWins);
    if (value != null) fields[field] = value;
  }
  return fields;
}

Object? _mergeFieldValue(Object? a, Object? b, String? was, bool localWins) {
  if (was == null && (a == null || b == null)) return a ?? b;
  final aHash = a == null ? null : MergeBase.hashOf(a);
  final bHash = b == null ? null : MergeBase.hashOf(b);
  return aHash == bHash || bHash == was
      ? a
      : aHash == was
      ? b
      : (localWins ? a : b);
}

/// A provider's hand-added models merged one model at a time, each model id
/// playing the part a field does. A model one side added is kept; one both
/// changed is the winner's; one removed against an edit is the winner's to
/// keep or drop. A base from before models were merged this way has only the
/// field's whole hash, which is read the old way.
Object? _mergeCustomModels(
  Object? mine,
  Object? theirs,
  Map<String, String> agreed,
  bool localWins,
) {
  if (mine == null && theirs == null) return null;
  final was = agreed[customModelsKey];
  final legacy =
      was != null && !agreed.keys.any((key) => _customModelIdOf(key) != null);
  final mineModels = mine == null ? const <String, Object?>{} : _modelsOf(mine);
  final theirsModels = theirs == null
      ? const <String, Object?>{}
      : _modelsOf(theirs);
  if (mineModels == null || theirsModels == null || legacy) {
    return _mergeFieldValue(mine, theirs, was, localWins);
  }
  final ids = {...mineModels.keys, ...theirsModels.keys}.toList()..sort();
  final merged = <String, Object?>{};
  for (final id in ids) {
    final value = _mergeFieldValue(
      mineModels[id],
      theirsModels[id],
      agreed[_customModelsFieldOf(id)],
      localWins,
    );
    if (value != null) merged[id] = value;
  }
  return merged.isEmpty ? null : merged;
}

/// Whether [a] and [b] hold the same items, field for field, a null field
/// being no field.
bool sameItems(SyncedItems a, SyncedItems b) =>
    _deep.equals(_filled(a), _filled(b));

SyncedItems _filled(SyncedItems items) => {
  for (final MapEntry(:key, :value) in items.entries)
    key: {
      for (final field in value.entries)
        if (field.value != null) field.key: field.value,
    },
};
