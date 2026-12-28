import "dart:async";
import "dart:convert";

import "package:collection/collection.dart";
import "package:file/file.dart";
import "package:flutter/foundation.dart";
import "package:path/path.dart" as p;

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/documents.dart";
import "package:entoli_core/model/file_errors.dart";
import "package:entoli_core/model/keyed_queue.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/sync/data_merge.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/model/sync/settings_merge.dart";

const _deep = DeepCollectionEquality();

/// The settings a device merges a node at a time rather than wholesale: the
/// providers, each with its stored key; the remote MCP servers, each with its
/// secrets.
abstract interface class SyncedNodes {
  /// [merge]'s items as the setting's wire value holds them, empty where this
  /// device does not share that kind.
  SyncedItems read(SettingMerge merge);

  /// Makes [items] what this device holds for [merge]'s kind. [replaced] is a
  /// provider gone for another of its name, the removed id to the kept one.
  Future<void> write(
    SettingMerge merge,
    SyncedItems items, {
    Map<String, String> replaced = const {},
  });

  /// [merge]'s kind is shared anew after one device left it out: grant what
  /// it holds anew.
  Future<void> renewed(SettingMerge merge);

  /// [merge]'s [items] as a replica of the other device's document keeps
  /// them, by setting key: what that device shares, in the shape its reader
  /// knows. Empty where the kind is that device's own and not read here.
  Map<String, Object?> replicaFields(SettingMerge merge, SyncedItems items);
}

/// What one pair has settled about its settings, kept per peer: who wins a
/// conflict, and what the two last agreed.
class SettingsPairState {
  SettingsPairState({this.precedence, this.base});

  SyncPrecedence? precedence;
  MergeBase? base;

  bool get syncs => precedence?.syncs ?? false;

  Map<String, Object?> toJson() => {
    "precedence": ?precedence?.toJson(),
    "base": ?base?.toJson(),
  };

  static SettingsPairState fromJson(Object? json) => json is Map
      ? SettingsPairState(
          precedence: SyncPrecedence.fromJson(json["precedence"]),
          base: MergeBase.fromJson(json["base"]),
        )
      : SettingsPairState();
}

abstract interface class SettingsLedger {
  Future<SettingsPairState> read(String peerId);
  Future<void> write(String peerId, SettingsPairState state);
  Future<void> forget(String peerId);
}

/// One JSON file per peer under [directory]: `sync/settings/<id>.json`,
/// beside the registry and out of every backup with it.
class FileSettingsLedger implements SettingsLedger {
  FileSettingsLedger(this._fs, this.directory) : _writer = RenameWriter(_fs);

  final FileSystem _fs;
  final RenameWriter _writer;
  final String directory;

  String _path(String peerId) => p.join(directory, "$peerId.json");

  @override
  Future<SettingsPairState> read(String peerId) async {
    try {
      final text = await _fs.file(_path(peerId)).readAsString();
      return SettingsPairState.fromJson(jsonDecode(text));
    } on FileSystemException catch (e) {
      if (!e.isNotFound) rethrow;
      return SettingsPairState();
    } on FormatException catch (e) {
      // The message alone: the exception's text is the file's contents.
      logFailure(
        "sync",
        "settings state for $peerId would not parse",
        e.message,
      );
      return SettingsPairState();
    }
  }

  var _made = false;

  @override
  Future<void> write(String peerId, SettingsPairState state) async {
    if (!_made) {
      await _fs.directory(directory).create(recursive: true);
      _made = true;
    }
    await _writer.write(_path(peerId), jsonEncode(state.toJson()));
  }

  @override
  Future<void> forget(String peerId) async {
    final file = _fs.file(_path(peerId));
    if (file.existsSync()) await file.delete();
  }
}

/// A pair's settings documents kept in step: every published key travels with
/// the stamp it last changed at ([data_merge]), and a provider's list and the
/// MCP servers are merged a node at a time ([SyncedNodes]).
///
/// A pair opts in with a [SyncPrecedence] — which device wins a conflict, or
/// none for the two not syncing. The first time two devices meet with nothing
/// chosen, both ask; a choice made on either is sent with the time it was made,
/// and the later of the two is both's. One offer is out per pair at a time: the
/// other merges it, answers with what the two now hold, and both keep that as
/// agreed.
class SettingsSync {
  SettingsSync({
    required this.selfId,
    required this.ledger,
    required this.send,
    Future<DateTime?> Function(String peerId)? pairedAt,
    this.projectOf,
    this.owns,
    this.written,
  }) : _pairedAt = pairedAt ?? ((_) async => null);

  final String selfId;
  final SettingsLedger ledger;

  final Future<void> Function(String peerId, SyncMessage message) send;

  /// When the pair was made, which a choice the peer sends must postdate: one
  /// from before it is the last pairing's, which this device has forgotten.
  final Future<DateTime?> Function(String peerId) _pairedAt;

  /// Which project holds [chatId] here, for a peer's write that names no
  /// project of a chat's document.
  final Future<String?> Function(String chatId)? projectOf;

  /// Whether a document a peer writes to is one of this device's own.
  final Future<bool> Function(SettingAddress at)? owns;

  /// A document here that [peerId]'s write of [key] changed: the owner reports
  /// it and tells the other devices it is shared with.
  final Future<void> Function(String peerId, SettingAddress at, String key)?
  written;

  AppData? _data;
  void Function()? _unwatch;

  /// The store the documents are read from and merged into; bound once it
  /// exists, null until then, which offers nothing.
  AppData? get data => _data;

  set data(AppData? value) {
    _unwatch?.call();
    _unwatch = null;
    _data = value;
    _unwatch = value?.watch(
      SettingsOrigin.here,
      DataNamespaces.settings,
      onChange: changed,
    );
  }

  /// Bound by the container once the providers and secrets can be read; null
  /// until then.
  SyncedNodes? nodes;

  /// The connected peers no precedence has been chosen with yet.
  final undecided = ValueNotifier<Set<String>>(const {});

  /// Each known pair's precedence, for the paired device's page.
  final precedences = ValueNotifier<Map<String, SyncPrecedence?>>(const {});

  final _live = <String>{};

  /// Each pair's state as the ledger holds it, read once: this is its only
  /// writer.
  final _states = <String, SettingsPairState>{};

  /// What this device's unanswered offer to each peer held, which the reply is
  /// merged against; one offer is out per pair at a time.
  final _sent = <String, WireFields>{};

  /// Peers whose offer was still out when something here changed: told once
  /// the reply to it is in, since a change while it is out is not sent.
  final _missed = <String>{};

  /// Every message of a pair is handled in turn, so one merge's write is in
  /// before the next reads.
  final _queue = KeyedQueue();

  /// A merge from a peer landing here: its outcome is already the peer's, so
  /// the document's listeners are not told to offer it back. A change made
  /// while one lands is offered once it has.
  var _merging = 0;
  var _dirty = false;

  /// The keys the node replicators encode themselves.
  static final _nodeKeys = {
    for (final setting in SettingKeys.all)
      if (setting.merge != SettingMerge.later) setting.key,
  };

  static const _nodeMerges = [SettingMerge.providers, SettingMerge.mcpServers];

  static String _keyOf(SettingMerge merge) =>
      SettingKeys.all.firstWhere((s) => s.merge == merge).key;

  static SyncedKind _kindOf(SettingMerge merge) => switch (merge) {
    SettingMerge.providers => const SyncedProviders(),
    SettingMerge.mcpServers => const SyncedMcpServers(),
    SettingMerge.later => const SyncedProfile(),
  };

  static SyncedItems _itemsOf(SyncedItems items, SettingMerge merge) {
    bool mine(String key) => switch (merge) {
      SettingMerge.providers => SyncedProviders.idOf(key) != null,
      SettingMerge.mcpServers =>
        key == SyncedMcpServers.optedIn || SyncedMcpServers.idOf(key) != null,
      SettingMerge.later => false,
    };
    return {
      for (final MapEntry(:key, :value) in items.entries)
        if (mine(key)) key: value,
    };
  }

  static SyncedItems _itemFields(Object? value) => value is Map
      ? {
          for (final entry in value.entries)
            if (entry.value is Map)
              "${entry.key}": Map<String, Object?>.from(entry.value as Map),
        }
      : const {};

  /// Every node item an offer's fields carry.
  static SyncedItems _itemsIn(Map<String, Map<String, dynamic>> fields) => {
    for (final merge in _nodeMerges)
      ..._itemFields(fields[_keyOf(merge)]?["v"]),
  };

  Future<void> _serial(String peerId, Future<void> Function() work) {
    final done = _queue.run(peerId, work);
    done.catchError((Object e) {
      logFailure("sync", "keeping settings in step with $peerId failed", e);
    });
    return done;
  }

  /// Waits for the queued work to finish, so a closing hub leaves no write
  /// landing after its files are gone.
  Future<void> settle() async {
    do {
      await _queue.done;
    } while (_queue.length > 0);
  }

  Future<SettingsPairState> _state(String peerId) async =>
      _states[peerId] ??= await ledger.read(peerId);

  void _show(String peerId) {
    final state = _states[peerId];
    final precedence = state?.precedence;
    // A peer forgotten here is not put back by its own leaving.
    if (state != null &&
        (!precedences.value.containsKey(peerId) ||
            precedences.value[peerId] != precedence)) {
      precedences.value = {...precedences.value, peerId: precedence};
    }
    final waiting = {
      for (final id in _live)
        if (_states[id] case final state? when state.precedence == null) id,
    };
    if (!setEquals(waiting, undecided.value)) undecided.value = waiting;
  }

  /// [peerId]'s choice, read for a page that shows it while the pair is not
  /// connected.
  Future<void> recall(String peerId) async {
    if (precedences.value.containsKey(peerId)) return;
    await _serial(peerId, () async {
      await _state(peerId);
      _show(peerId);
    });
  }

  /// [peerId] is up: it is told what this device has, or asked to choose.
  Future<void> greet(String peerId) {
    _live.add(peerId);
    return _serial(peerId, () async {
      await _state(peerId);
      _show(peerId);
      await _offer(peerId);
    });
  }

  void gone(String peerId) {
    _live.remove(peerId);
    _sent.remove(peerId);
    _missed.remove(peerId);
    _show(peerId);
  }

  /// The pair's precedence chosen here, now: [winner] is a device's id, or
  /// null for the two not syncing these.
  Future<void> choose(String peerId, String? winner) =>
      _serial(peerId, () async {
        final state = await _state(peerId);
        _decide(
          peerId,
          state,
          SyncPrecedence(winner: winner, decidedAt: DateTime.now().toUtc()),
        );
        await ledger.write(peerId, state);
        _show(peerId);
        if (_live.contains(peerId)) await _offer(peerId);
      });

  Future<void> forget(String peerId) => _serial(peerId, () async {
    await ledger.forget(peerId);
    _states.remove(peerId);
    precedences.value = {...precedences.value}..remove(peerId);
    gone(peerId);
  });

  void changed() {
    if (_data == null && nodes == null) return;
    if (_merging > 0) {
      _dirty = true;
      return;
    }
    for (final peerId in _live) {
      unawaited(
        _serial(peerId, () async {
          final state = await _state(peerId);
          if (!state.syncs) return;
          if (_sent.containsKey(peerId)) {
            // An offer is out: what changed since goes when its reply is in.
            _missed.add(peerId);
            return;
          }
          await _offer(peerId);
        }),
      );
    }
  }

  /// [work] is a peer's merge landing here, which the pair already holds.
  Future<void> _landing(Future<void> Function() work) async {
    _merging++;
    try {
      await work();
    } finally {
      _merging--;
      if (_merging == 0 && _dirty) {
        _dirty = false;
        changed();
      }
    }
  }

  /// [precedence] made the pair's, where it is new; a new choice is which
  /// settings to keep, so what was agreed goes.
  bool _decide(String peerId, SettingsPairState state, SyncPrecedence? to) {
    if (to == state.precedence) return false;
    state
      ..precedence = to
      ..base = null;
    _sent.remove(peerId);
    _missed.remove(peerId);
    return true;
  }

  SettingsOrigin _originOf(String deviceId) => deviceId == selfId
      ? SettingsOrigin.here
      : SettingsOrigin.device(deviceId);

  SettingsDocument _ownDoc(AppData data) =>
      data.document(SettingsOrigin.here, DataNamespaces.settings);

  SyncedItems _allNodes() {
    final bound = nodes;
    if (bound == null) return const {};
    return {for (final merge in _nodeMerges) ...bound.read(merge)};
  }

  /// [doc]'s fields as an offer carries them, the node keys encoded by [nodes].
  /// A node kind says what it shares itself: its items are empty where this
  /// device does not share it, and a replica holds none of the gate's own
  /// key (it does not sync) for a reply to be gated on.
  WireFields _fieldsOf(
    SettingsDocument doc, {
    required SettingsDocument app,
    SyncedItems? nodeItems,
  }) {
    final fields = offeredFields(doc, app: app, handled: _nodeKeys);
    if (nodeItems != null) {
      for (final merge in _nodeMerges) {
        final key = _keyOf(merge);
        fields[key] = wireField(doc, key, _itemsOf(nodeItems, merge));
      }
    }
    return fields;
  }

  /// What this device has, where the pair syncs; its precedence either way.
  Future<void> _offer(String peerId) async {
    final state = _states[peerId]!;
    if (!state.syncs) return _tell(peerId, state, reply: false);
    final data = _data;
    if (data == null && nodes == null) return;
    final fields = data == null
        ? <String, Map<String, Object?>>{}
        : _fieldsOf(_ownDoc(data), app: _ownDoc(data), nodeItems: _allNodes());
    _sent[peerId] = fields;
    await send(
      peerId,
      SyncMessage.dataOffer(
        namespace: DataNamespaces.settings.name,
        origin: selfId,
        fields: fields,
        precedence: state.precedence?.toJson(),
      ),
    );
  }

  Future<void> _tell(
    String peerId,
    SettingsPairState state, {
    required bool reply,
  }) => send(
    peerId,
    SyncMessage.dataOffer(
      namespace: DataNamespaces.settings.name,
      // An offer names this device's document; a reply the one it answers.
      origin: reply ? peerId : selfId,
      fields: const {},
      precedence: state.precedence?.toJson(),
      reply: reply,
    ),
  );

  /// The peer's precedence in [json], unless it predates the pairing.
  Future<SyncPrecedence?> _fresh(String peerId, Object? json) async {
    final theirs = SyncPrecedence.fromJson(json);
    if (theirs == null) return null;
    final paired = await _pairedAt(peerId);
    return paired != null && theirs.decidedAt.isBefore(paired) ? null : theirs;
  }

  Future<void> received(String peerId, SyncDataOffer offer) =>
      _serial(peerId, () async {
        // An offer carries the document of the device it names: a sender's
        // own, and a reply the device it answers — never a third device's,
        // nor this device's unasked for.
        final named = offer.reply ? selfId : peerId;
        if (offer.origin != named) {
          logFailure(
            "sync",
            "an offer from $peerId named ${offer.origin}'s document, ignored",
          );
          return;
        }
        final state = await _state(peerId);
        final isApp = offer.namespace == DataNamespaces.settings.name;
        // Only an app-level reply answers an offer of this device's; the
        // document offers go the other way.
        final offered = offer.reply && isApp ? _sent.remove(peerId) : null;
        final theirs = await _fresh(peerId, offer.precedence);
        if (_decide(
          peerId,
          state,
          SyncPrecedence.later(state.precedence, theirs),
        )) {
          await ledger.write(peerId, state);
        }
        _show(peerId);
        final data = _data;
        if (!isApp) {
          // A project's or a chat's settings are its home device's: they
          // travel from the pairing on, whatever the pair chose about
          // conflicting edits to the app's own.
          await _landing(() => _receiveDocument(offer));
          return;
        }
        if (!state.syncs || (data == null && nodes == null)) {
          if (!offer.reply) await _tell(peerId, state, reply: true);
          return;
        }
        // Made before they knew the pair syncs: this device's offer goes
        // instead, which they answer.
        if (!(theirs?.syncs ?? false)) {
          if (!offer.reply) await _offer(peerId);
          return;
        }
        final origin = _originOf(offer.origin);
        await _landing(
          () => offer.reply
              ? _replied(peerId, state, offer, offered)
              : _answer(peerId, state, origin, offer),
        );
      });

  /// A project's settings or a chat's meta, as the device it belongs to sent
  /// it, merged into the copy this device keeps of that device's document.
  Future<void> _receiveDocument(SyncDataOffer offer) async {
    final data = _data;
    final namespace = DataNamespaces.named(offer.namespace);
    if (data == null || namespace == null) return;
    final origin = SettingsOrigin.device(offer.origin);
    final project = offer.project;
    final chat = offer.chat;
    // A peer names the file's own path, so it must name a document this
    // build has and one whose path stays where it is filed.
    if (!_documentAt(namespace, project: project, chat: chat)) return;
    final target = data.document(
      origin,
      namespace,
      project: project,
      chat: chat,
    );
    final changed = mergeIntoReplica(
      target,
      offer.fields,
      scope: namespace.scope!,
      localWins: false,
    );
    if (changed) {
      await data.persist(origin, namespace, project: project, chat: chat);
    }
  }

  /// Whether [namespace] at [project] and [chat] names a document that can
  /// exist: the level it is must be the one those name.
  static bool _documentAt(
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    if (project != null && !AppData.isDocumentName(project)) return false;
    if (chat != null && !AppData.isDocumentName(chat)) return false;
    return switch (namespace) {
      DataNamespaces.settings => project == null && chat == null,
      DataNamespaces.projectSettings => chat == null,
      DataNamespaces.chatMeta => chat != null,
      _ => false,
    };
  }

  /// The node kinds [fields] carry written into the replica of the device
  /// they came from, in the shape that device's own document keeps them, so a
  /// replica answers what its owner shares. Whether the replica changed.
  bool _mergeReplicaNodes(SettingsDocument replica, WireFields fields) {
    final bound = nodes;
    if (bound == null) return false;
    var changed = false;
    for (final merge in _nodeMerges) {
      final field = fields[_keyOf(merge)];
      if (field == null) continue;
      final stamp = wireStamp(field);
      for (final MapEntry(:key, :value)
          in bound.replicaFields(merge, _itemFields(field["v"])).entries) {
        final mine = replica.stampOf(key);
        // An older stamp is not this replica's to take, nor an untimed one
        // over a timed.
        if (mine != null && (stamp == null || mine.at > stamp.at)) continue;
        if (stamp == mine && _deep.equals(replica.raw[key], value)) continue;
        replica.putRaw(key, value, stamp: stamp);
        changed = true;
      }
    }
    return changed;
  }

  /// Tells [peerId] what this device holds of the document [at] names — a
  /// project's settings or a chat's meta — where the pair syncs.
  Future<void> offer(String peerId, SettingAddress at) =>
      _serial(peerId, () => _offerDocument(peerId, at));

  /// [offer] for a caller already inside this peer's turn, as the answer to a
  /// write is: queuing again would wait on itself.
  Future<void> shareNow(String peerId, SettingAddress at) =>
      _offerDocument(peerId, at);

  Future<void> _offerDocument(String peerId, SettingAddress at) async {
    final data = _data;
    if (data == null) return;
    final state = await _state(peerId);
    final namespace = DataNamespaces.of(at.scope);
    final doc = data.document(
      at.origin,
      namespace,
      project: at.project,
      chat: at.chat,
    );
    await send(
      peerId,
      SyncMessage.dataOffer(
        namespace: namespace.name,
        project: at.project,
        chat: at.chat,
        origin: selfId,
        // A node key is the node replicators': a project's local MCP servers
        // are a program on this machine and do not travel in its document.
        fields: offeredFields(doc, app: _ownDoc(data), handled: _nodeKeys),
        precedence: state.precedence?.toJson(),
      ),
    );
  }

  /// The peer's offer merged here, and what the two now hold sent back.
  Future<void> _answer(
    String peerId,
    SettingsPairState state,
    SettingsOrigin origin,
    SyncDataOffer offer,
  ) async {
    final data = _data;
    final localWins = state.precedence!.winner == selfId;
    // A replica is the offering device's own document: the values it offers
    // are its current ones, and this device's every-device values only take a
    // tie where this device won the precedence.
    final ownerWins = state.precedence!.winner == offer.origin;
    final fields = offer.fields;
    final replica = data?.document(origin, DataNamespaces.settings);
    if (data != null && replica != null) {
      final own = _ownDoc(data);
      var changed = mergeIntoReplica(
        replica,
        fields,
        scope: SettingScope.app,
        localWins: false,
        handled: _nodeKeys,
      );
      final ownChanged = mergeEveryDevice(
        own,
        fields,
        scope: SettingScope.app,
        app: own,
        localWins: localWins,
        handled: _nodeKeys,
      );
      if (ownChanged) {
        await data.persist(SettingsOrigin.here, DataNamespaces.settings);
      }
      // This device's newer every-device values go back for the owner to
      // take from the reply.
      final mine = offeredFields(own, app: own, handled: _nodeKeys);
      changed |= mergeEveryDevice(
        replica,
        mine,
        scope: SettingScope.app,
        app: own,
        localWins: ownerWins,
        handled: _nodeKeys,
      );
      changed |= _mergeReplicaNodes(replica, fields);
      if (changed) await data.persist(origin, DataNamespaces.settings);
    }
    final nodesNow = await _mergeNodes(
      state,
      fields,
      localWins: localWins,
      base: state.base,
      agree: (merged, _) => merged,
    );
    await ledger.write(peerId, state);
    // An offer of this device's still out is answered against this.
    if (_sent.containsKey(peerId) && data != null) {
      _sent[peerId] = _fieldsOf(
        _ownDoc(data),
        app: _ownDoc(data),
        nodeItems: _allNodes(),
      );
    }
    final replyFields = replica == null
        ? <String, Map<String, Object?>>{}
        : _fieldsOf(replica, app: replica, nodeItems: nodesNow);
    await send(
      peerId,
      SyncMessage.dataOffer(
        namespace: DataNamespaces.settings.name,
        origin: offer.origin,
        fields: replyFields,
        precedence: state.precedence?.toJson(),
        reply: true,
      ),
    );
  }

  /// The peer's answer to this device's offer, [offered] being what was sent.
  /// What it made is agreed, and an edit made here since the offer went goes
  /// out again.
  Future<void> _replied(
    String peerId,
    SettingsPairState state,
    SyncDataOffer offer,
    WireFields? offered,
  ) async {
    final data = _data;
    final localWins = state.precedence!.winner == selfId;
    if (data != null) {
      final own = _ownDoc(data);
      // The reply is this device's document as the pair settled it: only
      // what two devices share is taken from the peer's copy of it, since
      // this device's own keys are its own to write.
      final changed = mergeEveryDevice(
        own,
        offer.fields,
        scope: SettingScope.app,
        app: own,
        localWins: localWins,
        handled: _nodeKeys,
      );
      if (changed) {
        await data.persist(SettingsOrigin.here, DataNamespaces.settings);
      }
    }
    final missed = _missed.remove(peerId);
    await _mergeNodes(
      state,
      offer.fields,
      localWins: localWins,
      base: offered == null ? state.base : MergeBase.of(_itemsIn(offered)),
      agree: (_, remote) => remote,
    );
    await ledger.write(peerId, state);
    if (data == null) return;
    final own = _ownDoc(data);
    final mineNow = _fieldsOf(own, app: own, nodeItems: _allNodes());
    // The node kinds are settled item by item above and reach the peer
    // through the reply, so only a document value changed since the offer
    // went out — or a change made while it was out — is worth sending again.
    if (missed ||
        !sameFields(_withoutNodes(mineNow), _withoutNodes(offer.fields))) {
      await _offer(peerId);
    }
  }

  /// [fields] without the keys the node replicators encode.
  static WireFields _withoutNodes(WireFields fields) => {
    for (final MapEntry(:key, :value) in fields.entries)
      if (!_nodeKeys.contains(key)) key: value,
  };

  /// Merges the node kinds an offer carried with this device's and writes
  /// what it settles here. [agree] says what the pair now agrees on, from the
  /// merged items and the peer's. Answers the node items now held.
  Future<SyncedItems> _mergeNodes(
    SettingsPairState state,
    Map<String, Map<String, dynamic>> fields, {
    required bool localWins,
    required MergeBase? base,
    required SyncedItems Function(SyncedItems merged, SyncedItems remote) agree,
  }) async {
    final bound = nodes;
    if (bound == null) return const {};
    final localByMerge = {
      for (final merge in _nodeMerges) merge: bound.read(merge),
    };
    final localItems = {for (final items in localByMerge.values) ...items};
    final remoteItems = _itemsIn(fields);
    final renewed = <SettingMerge>[];
    if (base case final agreed?) {
      for (final merge in _nodeMerges) {
        final kind = _kindOf(merge);
        final theirs = _itemsOf(remoteItems, merge);
        if (!kind.agreedIn(agreed) &&
            kind.sharedBy(localByMerge[merge]!, theirs)) {
          renewed.add(merge);
        }
      }
    }
    final (:items, :replaced) = mergeSettings(
      local: localItems,
      remote: remoteItems,
      base: base,
      localWins: localWins,
    );
    for (final merge in _nodeMerges) {
      final kind = _kindOf(merge);
      final theirs = _itemsOf(remoteItems, merge);
      if (!kind.sharedBy(localByMerge[merge]!, theirs)) continue;
      await bound.write(merge, _itemsOf(items, merge), replaced: replaced);
    }
    for (final merge in renewed) {
      await bound.renewed(merge);
    }
    final agreed = agree(items, remoteItems);
    state.base = MergeBase.of(agreed);
    return agreed;
  }

  Future<void> receivedWrite(String peerId, SyncDataWrite write) =>
      _serial(peerId, () async {
        final state = await _state(peerId);
        // The write landing here is the peer's own: its notification must not
        // offer it back, but whatever changed while it landed still goes out.
        late final String? refused;
        await _landing(() async {
          refused = await _applyWrite(state, peerId, write);
        });
        await send(
          peerId,
          SyncMessage.reply(
            requestId: write.requestId,
            ok: refused == null,
            reason: refused,
          ),
        );
      });

  /// Applies a peer's write to this device's own document. Null where it
  /// landed, or the reason it was refused.
  Future<String?> _applyWrite(
    SettingsPairState state,
    String peerId,
    SyncDataWrite write,
  ) async {
    final data = _data;
    if (data == null) return "settings are not loaded here";
    final namespace = DataNamespaces.named(write.namespace);
    if (namespace == null) {
      return "${write.namespace} is not a document this build can write";
    }
    if (write.origin != selfId) return "not this device's document";
    final isApp = namespace == DataNamespaces.settings;
    if (isApp && (write.project != null || write.chat != null)) {
      return "not an app document";
    }
    var project = write.project;
    final chat = write.chat;
    if (namespace == DataNamespaces.chatMeta) {
      if (chat == null) return "a chat document needs its chat";
      project ??= await projectOf?.call(chat);
      final at = SettingAddress.chat(
        SettingsOrigin.here,
        chat,
        project: project,
      );
      if (owns != null && !await owns!(at)) {
        return "$chat is not a chat on this device";
      }
    }
    if (namespace == DataNamespaces.projectSettings &&
        owns != null &&
        !await owns!(
          SettingAddress.project(SettingsOrigin.here, project: project),
        )) {
      return "${project ?? "the default project"} is not a project here";
    }
    if (!_documentAt(namespace, project: project, chat: chat)) {
      return "not a document here";
    }
    final own = _ownDoc(data);
    final setting = SettingKeys.byKey[write.key];
    if (isApp && setting != null && setting.merge != SettingMerge.later) {
      if (setting.reach == SettingReach.thisDevice) {
        return "${write.key} is this device's own; it can only be changed here";
      }
      if (!setting.publishedBy(own)) {
        return "${write.key} is not shared from here";
      }
      await _mergeNodes(
        state,
        {
          write.key: {"v": write.value, "at": write.at, "by": peerId},
        },
        localWins: true,
        base: state.base,
        agree: (merged, _) => merged,
      );
      await ledger.write(peerId, state);
      return null;
    }
    final target = data.document(
      SettingsOrigin.here,
      namespace,
      project: project,
      chat: chat,
    );
    final reason = applyWrite(
      target,
      scope: namespace.scope!,
      app: own,
      key: write.key,
      value: write.value,
      at: write.at,
      by: peerId,
    );
    if (reason != null) return reason;
    await data.persist(
      SettingsOrigin.here,
      namespace,
      project: project,
      chat: chat,
    );
    if (written case final written?) {
      await written(
        peerId,
        SettingAddress(
          SettingsOrigin.here,
          namespace.scope!,
          project: project,
          chat: chat,
        ),
        write.key,
      );
    }
    return null;
  }
}
