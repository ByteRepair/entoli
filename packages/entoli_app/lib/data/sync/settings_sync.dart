import "dart:async";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:uuid/uuid.dart";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/keyed_queue.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/sync/data_merge.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "node_fields.dart";
import "settings_ledger.dart";

/// A pair's settings documents kept in step: every published key travels with
/// the stamp it last changed at ([data_merge]), and a provider's list and the
/// MCP servers are merged a node at a time ([SyncedNode]).
class SettingsSync {
  SettingsSync({
    required this.selfId,
    required this.ledger,
    required this.send,
    Future<DateTime?> Function(String peerId)? pairedAt,
    required this.projectOf,
    required this.chatProject,
    required this.inDocumentTurn,
    required this.written,
  }) : _pairedAt = pairedAt ?? ((_) async => null);

  final String selfId;
  final SettingsLedger ledger;

  final Future<void> Function(String peerId, SyncMessage message) send;

  /// When the pair was made, which a choice the peer sends must postdate: one
  /// from before it is the last pairing's, which this device has forgotten.
  final Future<DateTime?> Function(String peerId) _pairedAt;

  /// Which project holds [chatId] here (`(project: null)` for the default
  /// one), or null where it is not a chat of this device's own: a peer's write
  /// naming the chat is filed where it is, or refused.
  final Future<({String? project})?> Function(String chatId) projectOf;

  /// The project [chatId] is filed under here now, read without loading the
  /// chat: an offer of its settings names where it is as it goes out.
  final Future<String?> Function(String chatId) chatProject;

  /// Runs [write] on the project or chat document [at] names in its turn
  /// with that project's or chat's move and delete; false, with nothing run,
  /// where it is not there (`ChatRepository.inDocumentTurn`).
  final Future<bool> Function(SettingAddress at, Future<void> Function() write)
  inDocumentTurn;

  /// A document here that [peerId]'s write of [keys] changed: the owner reports
  /// it and tells the other devices it is shared with.
  final Future<void> Function(
    String peerId,
    SettingAddress at,
    Set<String> keys,
  )
  written;

  AppData? _data;
  void Function()? _unwatch;

  AppData? get data => _data;

  set data(AppData? value) {
    _unwatch?.call();
    _data = value;
    // An offer still out was made from the store before: its reply is
    // dropped, and would hold back every offer after it.
    _sent.clear();
    _missed.clear();
    _unwatch = value?.watch(
      SettingAddress.app(SettingsOrigin.here),
      onChange: changed,
    );
    // Nothing could be offered before the store was here: what this device
    // holds goes out now.
    if (value != null) changed();
  }

  final nodeFields = NodeFields();

  /// The connected peers no precedence has been chosen with yet.
  final undecided = ValueNotifier<Set<String>>(const {});

  /// Each known pair's precedence, for the paired device's page.
  final precedences = ValueNotifier<Map<String, SyncPrecedence?>>(const {});

  final _live = <String>{};

  /// Peers unpaired here: an offer still queued from the old connection
  /// would write their replica back after it was forgotten.
  final _forgotten = <String>{};

  /// Each pair's state as the ledger holds it, read once: this is its only
  /// writer.
  final _states = <String, SettingsPairState>{};

  /// This device's unanswered offer to each peer: its id, which the reply
  /// names, and the base of the node items it held, which the reply is merged
  /// against. One offer is out per pair at a time.
  final _sent = <String, ({String id, MergeBase base})>{};

  /// Peers whose offer was still out when something here changed: told once
  /// the reply to it is in, since a change while it is out is not sent.
  final _missed = <String>{};

  /// Every message of a pair is handled in turn, so one merge's write is in
  /// before the next reads.
  final _queue = KeyedQueue();

  /// A merge from a peer landing here: the changes it makes are held back
  /// from [changed] until it has landed, then offered once, so no peer is
  /// sent a document half merged.
  var _merging = 0;
  var _dirty = false;

  /// [work] in [peerId]'s turn. A message's failure is logged where the hub
  /// handles it; work nobody waits on goes through [_unattended].
  Future<void> _serial(String peerId, Future<void> Function() work) =>
      _queue.run(peerId, work);

  Future<void> _unattended(String peerId, Future<void> Function() work) =>
      _serial(peerId, work).catchError((Object e) {
        logFailure("sync", "keeping settings in step with $peerId failed", e);
      });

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
    await _unattended(peerId, () async {
      await _state(peerId);
      _show(peerId);
    });
  }

  /// [peerId] is up: it is told what this device has, or asked to choose.
  Future<void> greet(String peerId) {
    _forgotten.remove(peerId);
    _live.add(peerId);
    return _unattended(peerId, () async {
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
          SyncPrecedence(winner: winner, decidedAt: clock.now().toUtc()),
        );
        await ledger.write(peerId, state);
        _show(peerId);
        if (_live.contains(peerId)) await _offer(peerId);
      });

  Future<void> forget(String peerId) {
    _forgotten.add(peerId);
    return _serial(peerId, () async {
      await ledger.forget(peerId);
      _states.remove(peerId);
      precedences.value = {...precedences.value}..remove(peerId);
      gone(peerId);
    });
  }

  void changed() {
    // Nothing to offer before the store is here; binding it calls here.
    if (_data == null) return;
    if (_merging > 0) {
      _dirty = true;
      return;
    }
    for (final peerId in _live) {
      unawaited(
        _unattended(peerId, () async {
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
      data.document(SettingAddress.app(SettingsOrigin.here));

  /// [doc]'s fields as an offer carries them, less the keys the node codecs
  /// encode themselves.
  WireFields _plainFields(SettingsDocument doc) => offeredFields(doc, app: doc);

  /// What [doc]'s owner shares of it, with the gated keys it stopped sharing
  /// as withdrawals: only the owner declares one.
  WireFields _published(SettingsDocument doc, SettingsDocument app) => {
    ...offeredFields(doc, app: app),
    ...withdrawnFields(doc, app: app),
  };

  /// What this device has, where the pair syncs; its precedence either way.
  Future<void> _offer(String peerId) async {
    final state = _states[peerId]!;
    if (!state.syncs) return _tell(peerId, state, reply: false);
    final data = _data;
    if (data == null) return;
    final nodeItems = nodeFields.all();
    final own = _ownDoc(data);
    final id = const Uuid().v4();
    _sent[peerId] = (id: id, base: MergeBase.of(nodeItems));
    await _tell(
      peerId,
      state,
      reply: false,
      id: id,
      fields: {
        ..._published(own, own),
        ...nodeFields.fieldsOf(own, items: nodeItems),
      },
    );
  }

  Future<void> _tell(
    String peerId,
    SettingsPairState state, {
    required bool reply,
    String? id,
    WireFields fields = const {},
  }) => send(
    peerId,
    SyncMessage.dataOffer(
      namespace: DataNamespace.settings.name,
      fields: fields,
      precedence: state.precedence?.toJson(),
      reply: reply,
      id: id,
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
        if (_forgotten.contains(peerId)) {
          logFailure("sync", "an offer from $peerId after it was unpaired");
          return;
        }
        // A project's or a chat's settings are its home device's: they
        // travel from the pairing on, whatever the pair chose about
        // conflicting edits to the app's own, and none is ever a reply. The
        // app pair's own state is theirs alone to change.
        if (offer.namespace != DataNamespace.settings.name) {
          if (offer.reply) {
            logFailure(
              "sync",
              "a reply from $peerId was for ${offer.namespace}, ignored",
            );
            return;
          }
          await _landing(() => _receiveDocument(peerId, offer));
          return;
        }
        final state = await _state(peerId);
        // Only a reply answers an offer of this device's; the document offers
        // go the other way.
        final offered = offer.reply ? _sent[peerId] : null;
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
        // Without the store there is nothing to merge into: binding it offers
        // this device's document, which the peer answers.
        if (data == null) return;
        // Made before they knew the pair syncs: this device's offer goes
        // instead, which they answer.
        if (!(theirs?.syncs ?? false)) {
          if (!offer.reply) await _offer(peerId);
          return;
        }
        if (!offer.reply) {
          await _landing(() => _answer(data, peerId, state, offer));
        } else if (offered != null && offered.id == offer.id) {
          _sent.remove(peerId);
          await _landing(
            () => _replied(data, peerId, state, offer, offered.base),
          );
        }
        // Otherwise it answers an offer a reconnect or a new choice dropped:
        // merged against the base agreed since, it would read as the peer's
        // edit and undo this device's newer one. The greet or choice that
        // followed has offered again.
      });

  /// A project's settings or a chat's meta, as the device it belongs to sent
  /// it, merged into the copy this device keeps of that device's document.
  Future<void> _receiveDocument(String peerId, SyncDataOffer offer) async {
    final data = _data;
    final namespace = DataNamespace.named(offer.namespace);
    if (data == null || namespace == null) return;
    final at = SettingAddress(
      SettingsOrigin.device(peerId),
      namespace.scope,
      project: offer.project,
      chat: offer.chat,
    );
    if (!AppData.holds(at)) return;
    await data.update(
      at,
      change: (replica) => mergeIntoReplica(
        replica,
        offer.fields,
        scope: namespace.scope,
        localWins: false,
      ),
    );
  }

  /// Tells [peerId] what this device holds of the document [at] names — a
  /// project's settings or a chat's meta — where the pair syncs.
  Future<void> offer(String peerId, SettingAddress at) =>
      _unattended(peerId, () => shareNow(peerId, at));

  /// [offer] for a caller already inside this peer's turn, as the answer to a
  /// write is: queuing again would wait on itself.
  Future<void> shareNow(String peerId, SettingAddress at) async {
    final data = _data;
    if (data == null) return;
    // One named where it was queued could follow the chat's move and be
    // filed under the project it left.
    if (at.chat case final chat?) {
      at = SettingAddress.chat(
        SettingsOrigin.here,
        chat,
        project: await chatProject(chat),
      );
    }
    await send(
      peerId,
      // Item-merged keys are left out: a project's own MCP servers are
      // programs on this machine and stay here. Its `mcpServersOff` travels,
      // since it names the app's servers, which the pair shares.
      SyncMessage.dataOffer(
        namespace: DataNamespace.of(at.scope).name,
        project: at.project,
        chat: at.chat,
        fields: _published(data.document(at), _ownDoc(data)),
      ),
    );
  }

  /// The peer's offer merged here, and what the two now hold sent back.
  Future<void> _answer(
    AppData data,
    String peerId,
    SettingsPairState state,
    SyncDataOffer offer,
  ) async {
    final localWins = state.precedence!.winner == selfId;
    // A replica is the offering device's own document: the values it offers
    // are its current ones, and this device's every-device values only take a
    // tie where this device won the precedence.
    final ownerWins = state.precedence!.winner == peerId;
    final fields = offer.fields;
    final replica = await _settleReplica(
      data,
      SettingsOrigin.device(peerId),
      fields,
      localWins: localWins,
      ownerWins: ownerWins,
    );
    final agreed = await _mergeNodes(
      peerId,
      state,
      fields,
      localWins: localWins,
      base: state.base,
    );
    // An offer of this device's still out is answered against this.
    if (_sent[peerId] case (:final id, base: _)) {
      _sent[peerId] = (id: id, base: MergeBase.of(nodeFields.all()));
    }
    await _tell(
      peerId,
      state,
      reply: true,
      id: offer.id,
      fields: {
        ..._plainFields(replica),
        ...nodeFields.fieldsOf(replica, items: agreed),
      },
    );
  }

  Future<SyncedItems> _mergeNodes(
    String peerId,
    SettingsPairState state,
    WireFields fields, {
    required bool localWins,
    required MergeBase? base,
    bool agreedIsTheirs = false,
  }) async {
    final settled = await nodeFields.merge(
      fields,
      localWins: localWins,
      base: base,
      agreedIsTheirs: agreedIsTheirs,
    );
    state.base = settled.base ?? state.base;
    await ledger.write(peerId, state);
    return settled.agreed;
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
    await _mergeOwn(data, fields, localWins: localWins);
    final at = SettingAddress.app(origin);
    await data.update(
      at,
      change: (replica) {
        mergeIntoReplica(
          replica,
          fields,
          scope: SettingScope.app,
          localWins: false,
        );
        final own = _ownDoc(data);
        // This device's newer every-device values go back for the owner to
        // take from the reply.
        mergeEveryDevice(
          replica,
          _plainFields(own),
          scope: SettingScope.app,
          app: own,
          localWins: ownerWins,
        );
        nodeFields.mergeReplica(replica, fields);
      },
    );
    return data.document(at);
  }

  Future<void> _mergeOwn(
    AppData data,
    WireFields fields, {
    required bool localWins,
  }) => data.update(
    SettingAddress.app(SettingsOrigin.here),
    change: (own) => mergeEveryDevice(
      own,
      fields,
      scope: SettingScope.app,
      app: own,
      localWins: localWins,
    ),
  );

  /// The peer's answer to this device's offer, [offered] being the base of
  /// the node items it held. What it made is agreed, and an edit made here
  /// since the offer went goes out again.
  Future<void> _replied(
    AppData data,
    String peerId,
    SettingsPairState state,
    SyncDataOffer offer,
    MergeBase offered,
  ) async {
    final localWins = state.precedence!.winner == selfId;
    // The reply is this device's document as the pair settled it: only what
    // two devices share is taken from the peer's copy of it, since this
    // device's own keys are its own to write.
    await _mergeOwn(data, offer.fields, localWins: localWins);
    final missed = _missed.remove(peerId);
    await _mergeNodes(
      peerId,
      state,
      offer.fields,
      localWins: localWins,
      base: offered,
      agreedIsTheirs: true,
    );
    final own = _ownDoc(data);
    // The node kinds are settled item by item above and reach the peer
    // through the reply, so only a document value changed since the offer
    // went out — or a change made while it was out — is worth sending again.
    final mineNow = _plainFields(own);
    if (missed ||
        !sameFields(mineNow, {
          for (final MapEntry(:key, :value) in offer.fields.entries)
            if (SettingKeys.byKey[key]?.merge == null) key: value,
        })) {
      await _offer(peerId);
    }
  }

  Future<void> receivedWrite(String peerId, SyncDataWrite write) =>
      _serial(peerId, () async {
        String? refused;
        try {
          if (_forgotten.contains(peerId)) {
            refused = "this device unpaired it";
          } else {
            // What the write changed is offered once, after it has landed.
            await _landing(() async {
              refused = await _applyWrite(peerId, write);
            });
          }
        } catch (e) {
          logFailure(
            "sync",
            "a write from $peerId to ${write.namespace} was not saved",
            e,
          );
          refused = "it could not be saved there";
        }
        // Answered however it ended: the writer is waiting on the reply.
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
  Future<String?> _applyWrite(String peerId, SyncDataWrite write) async {
    final data = _data;
    if (data == null) return "settings are not loaded here";
    final namespace = DataNamespace.named(write.namespace);
    if (namespace == null) {
      return "${write.namespace} is not a document this build can write";
    }
    var project = write.project;
    final chat = write.chat;
    final scope = namespace.scope;
    // The app's settings are the pair's to share only where it chose to.
    if (scope == SettingScope.app && !(await _state(peerId)).syncs) {
      return "the two devices do not sync their app settings";
    }
    if (scope == SettingScope.chat) {
      if (chat == null) return "a chat document needs its chat";
      // Where the chat is here, not where the sender said: a moved or stale
      // chat's settings belong where this device reads them.
      final here = await projectOf(chat);
      if (here == null) return "$chat is not a chat on this device";
      if (project != null && project != here.project) {
        return "$chat is not in $project here";
      }
      project = here.project;
    }
    final at = SettingAddress(
      SettingsOrigin.here,
      scope,
      project: project,
      chat: chat,
    );
    if (!AppData.holds(at)) return "not a document here";
    // Checked in the write's own turn: a local change queued before it is
    // what its stamps are compared with.
    String? refused;
    final stamp = Stamp(at: clock.now().millisecondsSinceEpoch, by: peerId);
    Future<void> land() => data.update(
      at,
      change: (doc) {
        refused = writeCheck(
          doc,
          scope: scope,
          fields: write.fields,
          writer: peerId,
        );
        if (refused != null) return;
        for (final MapEntry(:key, :value) in write.fields.entries) {
          doc.putRaw(key, value["v"], stamp: stamp);
        }
      },
    );
    if (scope == SettingScope.app) {
      await land();
    } else if (!await inDocumentTurn(at, land)) {
      if (scope != SettingScope.chat) {
        return "${project ?? "the default project"} is not a project here";
      }
      return await projectOf(chat!) == null
          ? "$chat is not a chat on this device"
          : "$chat moved since the write was sent; read it again";
    }
    if (refused != null) return refused;
    if (write.fields.isEmpty) return null;
    // The write has landed: telling the others of it failing is not the
    // writer's refusal.
    try {
      await written(peerId, at, write.fields.keys.toSet());
    } catch (e) {
      logFailure(
        "sync",
        "sharing $peerId's write to ${at.scope.name} failed",
        e,
      );
    }
    return null;
  }
}
