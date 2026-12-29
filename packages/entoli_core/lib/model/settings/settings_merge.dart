import "dart:convert";

import "package:collection/collection.dart";
import "package:crypto/crypto.dart";

import "../llm_provider.dart" show customModelsKey, providerNameKey;

/// What two paired devices keep in step, item by item, each of one
/// [SyncedKind]; an item the device does not have is not in the map.
typedef SyncedItems = Map<String, Map<String, Object?>>;

/// What a merge settles on, and the providers it dropped for another of the
/// same name: a removed id to the kept one.
typedef MergedSettings = ({SyncedItems items, Map<String, String> replaced});

/// How two devices' changes to one setting become one: as a whole, or an item
/// at a time. A setting names the kind in its declaration (`Setting.merge`);
/// this is what the kind does.
sealed class SyncedKind {
  const SyncedKind();

  /// Whether the app carries this kind's items itself, one codec per setting
  /// (`SyncedNodes`), rather than as one published value.
  bool get perItem => true;

  /// Whether both devices keep this kind in step. Where one does not, its
  /// items stay out of the merge on both sides, so neither reads as the other
  /// having removed them.
  bool sharedBy(SyncedItems local, SyncedItems remote) => true;

  /// Whether this kind is in what the pair last agreed, [agreed]. Where it is
  /// not, the pair shares it again after one device left it out.
  bool agreedIn(MergeBase agreed) => true;

  /// Whether [item] is one of this kind's.
  bool owns(String item) => false;

  SyncedItems without(SyncedItems items) => items;

  /// [items] with this kind's in the fields a merge settles one by one;
  /// [join] undoes it.
  SyncedItems split(SyncedItems items) => items;

  SyncedItems join(SyncedItems items) => items;

  /// Whether [field], never agreed on, is kept from either side, not only the
  /// winner's.
  bool keptFromEither(String field) => false;

  /// [items] as a merge leaves them, the [winner]'s staying where something
  /// must give way.
  MergedSettings settle(SyncedItems items, {required SyncedItems winner}) =>
      (items: items, replaced: const {});
}

/// The kinds a schema's declarations name, each once: what a merge splits
/// each item's fields into, keeps from either side and settles.
class SyncedKinds {
  SyncedKinds(Iterable<SyncedKind> kinds) : all = Set.unmodifiable(kinds);

  final Set<SyncedKind> all;

  SyncedItems split(SyncedItems items) =>
      all.fold(items, (items, kind) => kind.split(items));

  SyncedItems join(SyncedItems items) =>
      all.fold(items, (items, kind) => kind.join(items));

  /// Whether [field], never agreed on, is kept from either side, not only the
  /// winner's.
  bool keepsFromEither(String field) =>
      all.any((kind) => kind.keptFromEither(field));
}

/// Each value whole: the later change wins, and nothing of one device's is
/// kept beside the other's.
class WholeValue extends SyncedKind {
  const WholeValue();

  @override
  bool get perItem => false;
}

/// The user's profile: one item, whose fields — the name, profession and the
/// rest — merge one by one, so a field edited on each device both stay.
class SyncedProfile extends SyncedKind {
  const SyncedProfile();

  /// The one item a profile is: its fields are the profile's own.
  static const item = "profile";

  @override
  bool owns(String item) => item == SyncedProfile.item;
}

/// The providers, an item each; two left sharing a name are one too many, and
/// a hand-added model is merged a model at a time, so one added on each
/// device leaves both.
class SyncedProviders extends SyncedKind {
  const SyncedProviders();

  static const _prefix = "provider:";

  static String itemOf(String id) => _prefixed(_prefix, id);

  static String? idOf(String item) => _unprefixed(_prefix, item);

  static const _modelPrefix = "$customModelsKey:";

  @override
  bool owns(String item) => idOf(item) != null;

  @override
  SyncedItems split(SyncedItems items) => _eachProvider(items, (provider) {
    final models = provider[customModelsKey];
    if (models is! Map<String, Object?>) return provider;
    return {
      for (final MapEntry(:key, :value) in provider.entries)
        if (key != customModelsKey) key: value,
      for (final MapEntry(key: id, :value) in models.entries)
        "$_modelPrefix$id": value,
    };
  });

  @override
  SyncedItems join(SyncedItems items) => _eachProvider(items, (fields) {
    final provider = <String, Object?>{};
    final models = <String, Object?>{};
    for (final MapEntry(:key, :value) in fields.entries) {
      if (key.startsWith(_modelPrefix)) {
        models[key.substring(_modelPrefix.length)] = value;
      } else {
        provider[key] = value;
      }
    }
    return {...provider, if (models.isNotEmpty) customModelsKey: models};
  });

  static SyncedItems _eachProvider(
    SyncedItems items,
    Map<String, Object?> Function(Map<String, Object?> provider) change,
  ) => {
    for (final MapEntry(:key, :value) in items.entries)
      key: idOf(key) == null ? value : change(value),
  };

  @override
  bool keptFromEither(String field) => field.startsWith(_modelPrefix);

  /// Of two entries sharing a name, the [winner]'s stays, or the first by id
  /// where it has neither.
  @override
  MergedSettings settle(SyncedItems items, {required SyncedItems winner}) {
    String nameOf(String key) => _nameOf(key, items[key]!);
    final gone = _sameNames(
      items.keys.where(owns),
      nameOf,
      // Kept where the winner holds it under the same name.
      (key) => switch (winner[key]) {
        final item? => _nameOf(key, item) == nameOf(key),
        _ => false,
      },
    );
    return (
      items: _withoutGone(items, gone),
      replaced: {
        for (final MapEntry(key: goneKey, value: kept) in gone.entries)
          idOf(goneKey)!: idOf(kept)!,
      },
    );
  }

  // A peer's item can carry any JSON under a field: a name that is not a
  // string is no name, and the id stands in for it.
  static String _nameOf(String key, Map<String, Object?> item) =>
      providerNameKey(switch (item["name"]) {
        final String name => name,
        _ => idOf(key)!,
      });
}

/// The remote MCP servers, an item each; a server's sign-in is each device's
/// own. Kept in step only between two devices that both chose to ([optedIn]),
/// and two left sharing a name are one too many.
class SyncedMcpServers extends SyncedKind {
  const SyncedMcpServers();

  static const _prefix = "mcp:";

  /// The item a device that syncs its servers holds.
  static const optedIn = "mcp";

  static String itemOf(String id) => _prefixed(_prefix, id);

  static String? idOf(String item) => _unprefixed(_prefix, item);

  @override
  bool owns(String item) => item == optedIn || idOf(item) != null;

  @override
  bool sharedBy(SyncedItems local, SyncedItems remote) =>
      local.containsKey(optedIn) && remote.containsKey(optedIn);

  @override
  bool agreedIn(MergeBase agreed) => agreed.items.containsKey(optedIn);

  @override
  SyncedItems without(SyncedItems items) => {
    for (final MapEntry(:key, :value) in items.entries)
      if (!owns(key)) key: value,
  };

  /// Of two servers sharing a name, the [winner]'s stays, or the first by
  /// id where it has neither.
  @override
  MergedSettings settle(SyncedItems items, {required SyncedItems winner}) {
    final gone = _sameNames(
      items.keys.where((key) => idOf(key) != null),
      (key) => items[key]!["name"],
      winner.containsKey,
    );
    return (items: _withoutGone(items, gone), replaced: const {});
  }
}

/// [items] without the keys [gone] maps to the entry that stays in their place.
SyncedItems _withoutGone(SyncedItems items, Map<String, String> gone) => {
  for (final MapEntry(:key, :value) in items.entries)
    if (!gone.containsKey(key)) key: value,
};

String _prefixed(String prefix, String id) => "$prefix$id";

String? _unprefixed(String prefix, String item) =>
    item.startsWith(prefix) ? item.substring(prefix.length) : null;

/// Each of [keys] that another holds the same [nameOf] too, mapped to the one
/// that stays: the first [wins] picks, or the first by id.
Map<String, String> _sameNames(
  Iterable<String> keys,
  Object? Function(String key) nameOf,
  bool Function(String key) wins,
) {
  int winnerFirst(String a, String b) {
    final byRank = (wins(a) ? 0 : 1).compareTo(wins(b) ? 0 : 1);
    return byRank != 0 ? byRank : a.compareTo(b);
  }

  final gone = <String, String>{};
  for (final group in keys.groupListsBy(nameOf).values) {
    if (group.length < 2) continue;
    group.sort(winnerFirst);
    for (final loser in group.skip(1)) {
      gone[loser] = group.first;
    }
  }
  return gone;
}

/// Who wins where both devices changed the same thing since they last agreed;
/// chosen on one device and carried to the other with the time it was chosen.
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

  /// The later of [a] and [b]; on the same instant, the one naming the greater
  /// winner.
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
/// enough to tell which side changed a field, and nothing a provider's key
/// could be read back out of; a null field is not in it.
class MergeBase {
  const MergeBase(this.items);

  final Map<String, Map<String, String>> items;

  static MergeBase of(SyncedItems items, {required SyncedKinds kinds}) =>
      MergeBase({
        for (final MapEntry(:key, :value) in kinds.split(items).entries)
          key: fieldsOf(value),
      });

  static Map<String, String> fieldsOf(Map<String, Object?> fields) => {
    for (final MapEntry(:key, :value) in fields.entries)
      if (value != null) key: hashOf(value),
  };

  /// One value's hash, over its JSON with keys in order, so two maps built
  /// differently hash the same.
  static String hashOf(Object? value) {
    return "${sha256.convert(utf8.encode(jsonEncode(_canonical(value))))}";
  }

  static Object? _canonical(Object? value) => switch (value) {
    final Map<dynamic, dynamic> map => {
      for (final key in map.keys.map((k) => "$k").toList()..sort())
        key: _canonical(map[key]),
    },
    final List<dynamic> list => [for (final v in list) _canonical(v)],
    _ => value,
  };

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

/// [local] and [remote] made one against what the two last agreed: a field
/// only one side changed keeps its edit, both changed takes the [localWins]
/// side's, an item one side removed and the other left alone goes, one removed
/// against an edit is the winner's to keep or drop, and one the two never
/// agreed on is kept where only one side has it, taken whole from the winner
/// where both do, with what the kind keeps from either side
/// ([SyncedKind.keptFromEither]) added to it.
///
/// Symmetric: the other device, passing its own side as [local] and the
/// opposite [localWins], reaches the same items.
MergedSettings mergeSettings({
  required SyncedItems local,
  required SyncedItems remote,
  required MergeBase? base,
  required bool localWins,
  required SyncedKinds kinds,
}) {
  for (final kind in kinds.all) {
    if (kind.sharedBy(local, remote)) continue;
    local = kind.without(local);
    remote = kind.without(remote);
  }
  final mine = kinds.split(local), theirs = kinds.split(remote);
  MergedSettings merged = (
    items: kinds.join({
      for (final key in {...mine.keys, ...theirs.keys})
        key: ?_mergeItem(
          mine[key],
          theirs[key],
          base?.items[key],
          localWins,
          kinds,
        ),
    }),
    replaced: const {},
  );
  for (final kind in kinds.all) {
    final (:items, :replaced) = kind.settle(
      merged.items,
      winner: localWins ? local : remote,
    );
    merged = (items: items, replaced: {...merged.replaced, ...replaced});
  }
  return merged;
}

Map<String, Object?>? _mergeItem(
  Map<String, Object?>? mine,
  Map<String, Object?>? theirs,
  Map<String, String>? agreed,
  bool localWins,
  SyncedKinds kinds,
) {
  if (mine == null || theirs == null) {
    final present = (mine ?? theirs)!;
    // Gone from one side: kept only where the other changed it since, and
    // then only if that side wins.
    if (agreed == null) return present;
    if (const MapEquality<String, String>().equals(
      MergeBase.fieldsOf(present),
      agreed,
    )) {
      return null;
    }
    return (mine != null) == localWins ? present : null;
  }
  if (agreed == null) {
    final (winner, loser) = localWins ? (mine, theirs) : (theirs, mine);
    return {
      for (final MapEntry(:key, :value) in loser.entries)
        if (kinds.keepsFromEither(key)) key: value,
      ...winner,
    };
  }
  final fields = <String, Object?>{};
  for (final field in {...mine.keys, ...theirs.keys}) {
    final a = mine[field], b = theirs[field];
    final was = agreed[field];
    final aHash = a == null ? null : MergeBase.hashOf(a);
    final bHash = b == null ? null : MergeBase.hashOf(b);
    final value = aHash == bHash || bHash == was
        ? a
        : aHash == was
        ? b
        : (localWins ? a : b);
    if (value != null) fields[field] = value;
  }
  return fields;
}
