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

  static const all = <SyncedKind>[
    SyncedProfile(),
    SyncedProviders(),
    SyncedMcpServers(),
  ];

  /// Whether [local] and [remote] both keep this kind in step. Where one
  /// does not, the kind's items stay out of the merge on both sides, so
  /// neither reads as the other having removed them.
  bool sharedBy(SyncedItems local, SyncedItems remote) => true;

  /// [items] without this kind's.
  SyncedItems without(SyncedItems items) => items;

  /// [items] with this kind's in the fields a merge settles one by one, other
  /// kinds' as they are; [join] undoes it.
  SyncedItems split(SyncedItems items) => items;

  SyncedItems join(SyncedItems items) => items;

  /// Whether [field], never agreed on, is kept from either side rather than
  /// going with the rest of the loser's item.
  bool keptFromEither(String field) => false;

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
/// name being what a model is picked by. A provider's hand-added models are
/// merged a model at a time, so one added on each device leaves both.
class SyncedProviders extends SyncedKind {
  const SyncedProviders();

  static const _prefix = "provider:";

  static String itemOf(String id) => "$_prefix$id";

  /// The provider [item] is, or null for an item that is not one.
  static String? idOf(String item) =>
      item.startsWith(_prefix) ? item.substring(_prefix.length) : null;

  /// What a hand-added model's field starts with, its id following.
  static const _modelPrefix = "$customModelsKey:";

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

/// The remote MCP servers, an item each, carrying their headers and client
/// secret; a server's sign-in is each device's own. Kept in step only between
/// two devices that both chose to ([optedIn]), and two left sharing a name
/// are one too many, a name being what the agent knows a server by.
class SyncedMcpServers extends SyncedKind {
  const SyncedMcpServers();

  static const _prefix = "mcp:";

  /// The item a device that syncs its servers holds.
  static const optedIn = "mcp";

  static String itemOf(String id) => "$_prefix$id";

  static String? idOf(String item) =>
      item.startsWith(_prefix) ? item.substring(_prefix.length) : null;

  bool _ours(String item) => item == optedIn || idOf(item) != null;

  @override
  bool sharedBy(SyncedItems local, SyncedItems remote) =>
      local.containsKey(optedIn) && remote.containsKey(optedIn);

  @override
  SyncedItems without(SyncedItems items) => {
    for (final MapEntry(:key, :value) in items.entries)
      if (!_ours(key)) key: value,
  };

  /// Of two servers sharing a name, the [winner]'s stays, or the first by
  /// id where it has neither.
  @override
  MergedSettings settle(SyncedItems items, {required SyncedItems winner}) {
    final byName = items.keys
        .where((key) => idOf(key) != null)
        .groupListsBy((key) => items[key]!["name"]);
    int rank(String key) => winner.containsKey(key) ? 0 : 1;
    int winnerFirst(String a, String b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.compareTo(b);
    }

    final gone = {
      for (final keys in byName.values)
        if (keys.length > 1) ...(keys..sort(winnerFirst)).skip(1),
    };
    return (
      items: {
        for (final MapEntry(:key, :value) in items.entries)
          if (!gone.contains(key)) key: value,
      },
      replaced: const {},
    );
  }
}

SyncedItems _split(SyncedItems items) =>
    SyncedKind.all.fold(items, (items, kind) => kind.split(items));

SyncedItems _join(SyncedItems items) =>
    SyncedKind.all.fold(items, (items, kind) => kind.join(items));

const _deep = DeepCollectionEquality();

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
/// key could be read back out of. A field that is null is not in it.
class MergeBase {
  const MergeBase(this.items);

  /// Per item, per field, the hash of the value agreed.
  final Map<String, Map<String, String>> items;

  static MergeBase of(SyncedItems items) => MergeBase({
    for (final MapEntry(:key, :value) in _split(items).entries)
      key: fieldsOf(value),
  });

  /// The [fields] that hold anything, each as its hash.
  static Map<String, String> fieldsOf(Map<String, Object?> fields) => {
    for (final MapEntry(:key, :value) in fields.entries)
      if (value != null) key: hashOf(value),
  };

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
  bool agrees(SyncedItems items) => _deep.equals(this.items, of(items).items);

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
/// do: the profile the user chose to keep, not a mix of the two. What the
/// kind keeps from either side ([SyncedKind.keptFromEither]) is added to it.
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
  for (final kind in SyncedKind.all) {
    if (kind.sharedBy(local, remote)) continue;
    local = kind.without(local);
    remote = kind.without(remote);
  }
  final mine = _split(local), theirs = _split(remote);
  MergedSettings merged = (
    items: _join({
      for (final key in {...mine.keys, ...theirs.keys})
        key: ?_mergeItem(mine[key], theirs[key], base?.items[key], localWins),
    }),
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
        if (SyncedKind.all.any((kind) => kind.keptFromEither(key))) key: value,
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
