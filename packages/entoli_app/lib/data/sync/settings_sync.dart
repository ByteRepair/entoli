import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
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
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/sync/data_merge.dart";
import "package:entoli_core/model/sync/protocol.dart";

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

  /// Which project holds [chatId] here (`(project: null)` for the default
  /// one), or null where it is not a chat of this device's: a peer's write
  /// naming the chat is filed where it is, or refused.
  final Future<({String? project})?> Function(String chatId)? projectOf;

  /// Whether a document a peer writes to is one of this device's own.
  final Future<bool> Function(SettingAddress at)? owns;

  /// A document here that [peerId]'s write of [keys] changed: the owner reports
  /// it and tells the other devices it is shared with.
  final Future<void> Function(
    String peerId,
    SettingAddress at,
    Set<String> keys,
  )?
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
    // Nothing could be offered before the store was here: what this device
    // holds goes out now.
    if (value != null) changed();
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

  /// The node items this device's unanswered offer to each peer held, which
  /// the reply is merged against; one offer is out per pair at a time.
  final _sent = <String, SyncedItems>{};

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

  /// The declarations the schema merges an item at a time: each travels
  /// through the app's codec for it, under its own key.
  static final _nodeSettings = SettingKeys.itemMerged;

  /// The keys those codecs encode themselves.
  static final _nodeKeys = {for (final setting in _nodeSettings) setting.key};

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
  static SyncedItems _itemsIn(Map<String, Map<String, dynamic>> fields) => {
    for (final setting in _nodeSettings)
      ..._itemFields(fields[setting.key]?["v"]),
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
  Future<void> settle() => _queue.settle();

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
    // Nothing to offer before the store is here; binding it calls here.
    if (_data == null) return;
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

  SettingsDocument _ownDoc(AppData data) =>
      data.document(SettingsOrigin.here, DataNamespaces.settings);

  SyncedItems _allNodes() {
    final bound = nodes;
    if (bound == null) return const {};
    return {for (final setting in _nodeSettings) ...bound.read(setting)};
  }

  /// [doc]'s fields as an offer carries them, less the keys the node codecs
  /// encode themselves.
  static WireFields _plainFields(SettingsDocument doc) =>
      offeredFields(doc, app: doc, handled: _nodeKeys);

  /// [doc]'s fields as an offer carries them, the item-merged keys encoded by
  /// [nodes]. A declaration says what it shares itself: its items are empty
  /// where this device does not share them, and a replica holds none of the
  /// gate's own key (it does not sync) for a reply to be gated on. A node key
  /// carries [Setting.publishedStamp] as well, so the empty items a closed
  /// gate sends and the items a reopened one sends are ordered by the gate's
  /// stamp.
  WireFields _fieldsOf(SettingsDocument doc, {required SyncedItems nodeItems}) {
    final fields = _plainFields(doc);
    for (final setting in _nodeSettings) {
      final key = setting.key;
      fields[key] = wireFieldOf(
        _itemsOf(nodeItems, setting),
        setting.publishedStamp(doc, doc),
      );
    }
    return fields;
  }

  /// What this device has, where the pair syncs; its precedence either way.
  Future<void> _offer(String peerId) async {
    final state = _states[peerId]!;
    if (!state.syncs) return _tell(peerId, state, reply: false);
    final data = _data;
    // Nothing is offered before the store is here: what this device holds
    // goes out once it is bound ([data]).
    if (data == null) return;
    final nodeItems = _allNodes();
    final own = _ownDoc(data);
    _sent[peerId] = nodeItems;
    await send(
      peerId,
      SyncMessage.dataOffer(
        namespace: DataNamespaces.settings.name,
        origin: selfId,
        // Only the owner declares a withdrawal: the keys its gate withholds
        // go as cleared at their stamp, so the replica keeps the clear.
        fields: {
          ..._fieldsOf(own, nodeItems: nodeItems),
          ...withdrawnFields(own, app: own, handled: _nodeKeys),
        },
        precedence: state.precedence?.toJson(),
      ),
    );
  }

  Future<void> _tell(
    String peerId,
    SettingsPairState state, {
    required bool reply,
    WireFields fields = const {},
  }) => send(
    peerId,
    SyncMessage.dataOffer(
      namespace: DataNamespaces.settings.name,
      // An offer names this device's document; a reply the one it answers.
      origin: reply ? peerId : selfId,
      fields: fields,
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
        // A project's or a chat's settings are its home device's: they
        // travel from the pairing on, whatever the pair chose about
        // conflicting edits to the app's own, and none is ever a reply. The
        // app pair's own state is theirs alone to change.
        if (offer.namespace != DataNamespaces.settings.name) {
          if (offer.reply) {
            logFailure(
              "sync",
              "a reply from $peerId was for ${offer.namespace}, ignored",
            );
            return;
          }
          await _landing(() => _receiveDocument(offer));
          return;
        }
        final state = await _state(peerId);
        // Only a reply answers an offer of this device's; the document offers
        // go the other way.
        final offered = offer.reply ? _sent.remove(peerId) : null;
        final theirs = await _fresh(peerId, offer.precedence);
        if (_decide(
          peerId,
          state,
          SyncPrecedence.later(state.precedence, theirs),
        )) {
          await ledger.write(peerId, state);
        }
        _show(peerId);
        if (!state.syncs) {
          if (!offer.reply) await _tell(peerId, state, reply: true);
          return;
        }
        final data = _data;
        // Without the store there is nothing to merge into: what the peer
        // sent is answered from [changed] once the store is bound here.
        if (data == null) return;
        // Made before they knew the pair syncs: this device's offer goes
        // instead, which they answer.
        if (!(theirs?.syncs ?? false)) {
          if (!offer.reply) await _offer(peerId);
          return;
        }
        await _landing(
          () => offer.reply
              ? _replied(peerId, state, offer, offered)
              : _answer(
                  peerId,
                  state,
                  SettingsOrigin.device(offer.origin),
                  offer,
                ),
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
      scope: namespace.scope,
      localWins: false,
    );
    if (changed) {
      await data.persist(origin, namespace, project: project, chat: chat);
    }
  }

  /// Whether [namespace] at [project] and [chat] names a document that can
  /// exist: a document, whose level is the one those names say.
  static bool _documentAt(
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    if (namespace.replication != DataReplication.document) return false;
    if (project != null && !AppData.isDocumentName(project)) return false;
    if (chat != null && !AppData.isDocumentName(chat)) return false;
    return switch (namespace.scope) {
      SettingScope.app => project == null && chat == null,
      SettingScope.project => chat == null,
      SettingScope.chat => chat != null,
    };
  }

  /// The item-merged settings [fields] carry written into the replica of the
  /// device they came from, in the shape that device's own document keeps
  /// them, so a replica answers what its owner shares. Whether the replica
  /// changed.
  bool _mergeReplicaNodes(SettingsDocument replica, WireFields fields) {
    final bound = nodes;
    if (bound == null) return false;
    var changed = false;
    for (final setting in _nodeSettings) {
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
    final app = _ownDoc(data);
    await send(
      peerId,
      SyncMessage.dataOffer(
        namespace: namespace.name,
        project: at.project,
        chat: at.chat,
        origin: selfId,
        // A node key is the node replicators': a project's local MCP servers
        // are a program on this machine and do not travel in its document. A
        // gated key this device stopped sharing goes as a withdrawal.
        fields: {
          ...offeredFields(doc, app: app, handled: _nodeKeys),
          ...withdrawnFields(doc, app: app, handled: _nodeKeys),
        },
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
    final replica = data == null
        ? null
        : await _settleReplica(
            data,
            origin,
            fields,
            localWins: localWins,
            ownerWins: ownerWins,
          );
    final nodesNow = await _mergeNodes(
      state,
      fields,
      localWins: localWins,
      base: state.base,
    );
    await ledger.write(peerId, state);
    // An offer of this device's still out is answered against this.
    if (_sent.containsKey(peerId) && data != null) {
      _sent[peerId] = _allNodes();
    }
    await _tell(
      peerId,
      state,
      reply: true,
      fields: replica == null
          ? const {}
          : _fieldsOf(replica, nodeItems: nodesNow),
    );
  }

  /// The offering device's replica merged with [fields], and this device's
  /// every-device values both written here and sent back in the reply.
  Future<SettingsDocument> _settleReplica(
    AppData data,
    SettingsOrigin origin,
    WireFields fields, {
    required bool localWins,
    required bool ownerWins,
  }) async {
    final own = _ownDoc(data);
    await _mergeOwn(data, fields, localWins: localWins);
    final replica = data.document(origin, DataNamespaces.settings);
    var changed = mergeIntoReplica(
      replica,
      fields,
      scope: SettingScope.app,
      localWins: false,
      handled: _nodeKeys,
    );
    // This device's newer every-device values go back for the owner to
    // take from the reply.
    changed |= mergeEveryDevice(
      replica,
      _plainFields(own),
      scope: SettingScope.app,
      app: own,
      localWins: ownerWins,
      handled: _nodeKeys,
    );
    changed |= _mergeReplicaNodes(replica, fields);
    if (changed) await data.persist(origin, DataNamespaces.settings);
    return replica;
  }

  /// The every-device values [fields] carries merged into this device's own
  /// document, persisted where they changed.
  Future<void> _mergeOwn(
    AppData data,
    WireFields fields, {
    required bool localWins,
  }) async {
    final own = _ownDoc(data);
    final changed = mergeEveryDevice(
      own,
      fields,
      scope: SettingScope.app,
      app: own,
      localWins: localWins,
      handled: _nodeKeys,
    );
    if (changed) {
      await data.persist(SettingsOrigin.here, DataNamespaces.settings);
    }
  }

  /// The peer's answer to this device's offer, [offered] being the node items
  /// it held. What it made is agreed, and an edit made here since the offer
  /// went goes out again.
  Future<void> _replied(
    String peerId,
    SettingsPairState state,
    SyncDataOffer offer,
    SyncedItems? offered,
  ) async {
    final data = _data;
    final localWins = state.precedence!.winner == selfId;
    // The reply is this device's document as the pair settled it: only what
    // two devices share is taken from the peer's copy of it, since this
    // device's own keys are its own to write.
    if (data != null) await _mergeOwn(data, offer.fields, localWins: localWins);
    final missed = _missed.remove(peerId);
    await _mergeNodes(
      state,
      offer.fields,
      localWins: localWins,
      base: offered == null
          ? state.base
          : MergeBase.of(offered, kinds: SettingKeys.mergeKinds),
      agreedIsTheirs: true,
    );
    await ledger.write(peerId, state);
    if (data == null) return;
    final own = _ownDoc(data);
    // The node kinds are settled item by item above and reach the peer
    // through the reply, so only a document value changed since the offer
    // went out — or a change made while it was out — is worth sending again.
    final mineNow = _plainFields(own);
    if (missed ||
        !sameFields(mineNow, {
          for (final MapEntry(:key, :value) in offer.fields.entries)
            if (!_nodeKeys.contains(key)) key: value,
        })) {
      await _offer(peerId);
    }
  }

  /// Merges the item-merged settings an offer carried with this device's and
  /// writes what it settles here. [agreedIsTheirs] is true where the peer's
  /// items are what the pair now agrees on. Answers the items now held.
  Future<SyncedItems> _mergeNodes(
    SettingsPairState state,
    Map<String, Map<String, dynamic>> fields, {
    required bool localWins,
    required MergeBase? base,
    bool agreedIsTheirs = false,
  }) async {
    final bound = nodes;
    if (bound == null) return const {};
    final localByKey = {
      for (final setting in _nodeSettings) setting.key: bound.read(setting),
    };
    final localItems = {for (final items in localByKey.values) ...items};
    final remoteItems = _itemsIn(fields);
    // Whether the two share this kind at all: an offer from a side that does
    // not sync it says nothing of it.
    final shared = {
      for (final setting in _nodeSettings)
        setting.key: setting.merge.sharedBy(
          localByKey[setting.key]!,
          _itemsOf(remoteItems, setting),
        ),
    };
    final renewed = <Setting>[];
    if (base case final agreed?) {
      for (final setting in _nodeSettings) {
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
    for (final setting in _nodeSettings) {
      if (!shared[setting.key]!) continue;
      await bound.write(setting, _itemsOf(items, setting), replaced: replaced);
    }
    for (final setting in renewed) {
      await bound.renewed(setting);
    }
    final agreed = agreedIsTheirs ? remoteItems : items;
    state.base = MergeBase.of(agreed, kinds: SettingKeys.mergeKinds);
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

  /// Applies a peer's write to this device's own document: every key is
  /// checked before any is written, so the group lands whole or is refused
  /// whole. A key merged an item at a time ([SyncedNodes]) is merged, not
  /// stamped, since the two devices' items settle together — held to the same
  /// stamp check, so an item the owner moved is refused rather than dropped.
  /// Null where it landed, or the reason it was refused.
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
    var project = write.project;
    final chat = write.chat;
    // The level the document is at is the names it may carry and the device
    // that owns it.
    final scope = namespace.scope;
    if (scope == SettingScope.chat) {
      if (chat == null) return "a chat document needs its chat";
      // Where the chat is here, not where the sender said: a moved or stale
      // chat's settings belong where this device reads them.
      if (projectOf case final projectOf?) {
        final here = await projectOf(chat);
        if (here == null) return "$chat is not a chat on this device";
        if (project != null && project != here.project) {
          return "$chat is not in $project here";
        }
        project = here.project;
      }
    }
    if (!_documentAt(namespace, project: project, chat: chat)) {
      return "not a document here";
    }
    final at = SettingAddress(
      SettingsOrigin.here,
      scope,
      project: project,
      chat: chat,
    );
    if (scope != SettingScope.app && owns != null && !await owns!(at)) {
      return scope == SettingScope.chat
          ? "$chat is not a chat on this device"
          : "${project ?? "the default project"} is not a project here";
    }
    final merged = <String, Map<String, Object?>>{};
    final plain = <String, Map<String, Object?>>{};
    final target = data.document(
      SettingsOrigin.here,
      namespace,
      project: project,
      chat: chat,
    );
    for (final MapEntry(:key, :value) in write.fields.entries) {
      final setting = SettingKeys.byKey[key];
      if (scope == SettingScope.app &&
          setting != null &&
          setting.merge.perItem) {
        if (peerWriteRefusal(setting, scope: scope) case final refusal?) {
          return refusal;
        }
        // The sender names the stamp it read the key under: an owner that has
        // moved it since would drop the sender's item and answer ok.
        if (target.stampOf(key) != Stamp.fromJson(value)) {
          return "$key changed here since it was read";
        }
        merged[key] = value;
      } else {
        plain[key] = value;
      }
    }
    final now = clock.now().millisecondsSinceEpoch;
    if (plain.isNotEmpty) {
      final reason = applyWrite(
        target,
        scope: scope,
        fields: plain,
        at: now,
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
        await written(peerId, at, plain.keys.toSet());
      }
    }
    if (merged.isNotEmpty) {
      await _mergeNodes(
        state,
        {
          for (final MapEntry(:key, :value) in merged.entries)
            key: wireFieldOf(value["v"], Stamp(at: now, by: peerId)),
        },
        localWins: true,
        base: state.base,
      );
      await ledger.write(peerId, state);
    }
    return null;
  }
}
