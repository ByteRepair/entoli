import "dart:async";

import "package:flutter/foundation.dart";

import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/relay_signaling.dart";

import "connections.dart";
import "handshake.dart";
import "meeting.dart";
import "signaling/lan_signaler.dart" show SignalingException;
import "signaling/pairing_payload.dart";
import "signaling/relay_signaler.dart";

/// What a pairing looks like while it is open. Replaced wholesale on every
/// change, so listeners see an immutable snapshot.
class PairingActivity {
  const PairingActivity({
    this.qr,
    this.code,
    this.stage = PairingStage.connecting,
    this.sas,
    this.peerName,
    this.error,
  });

  /// The `entoli-pair:` string behind the QR / paste field. Null when this
  /// device is only receiving a manual answer.
  final String? qr;
  final String? code;
  final PairingStage stage;
  final String? sas;

  /// The name the other device gave, where its handshake has arrived — what
  /// the paired screen and the codes-matched view say when they name it.
  final String? peerName;
  final String? error;

  /// The same activity, changed where named. A field named null keeps what
  /// it was: the notes carry a snapshot's facts forward, so a copy that did
  /// not would drop one at every stage.
  PairingActivity copyWith({
    String? qr,
    String? code,
    PairingStage? stage,
    String? sas,
    String? peerName,
    String? error,
  }) => PairingActivity(
    qr: qr ?? this.qr,
    code: code ?? this.code,
    stage: stage ?? this.stage,
    sas: sas ?? this.sas,
    peerName: peerName ?? this.peerName,
    error: error ?? this.error,
  );
}

enum PairingStage { connecting, confirming, done, failed }

/// Two devices meeting for the first time: a pairing window showing a code,
/// a code scanned or pasted, or an invite carried across by hand — and the
/// card every one of them is shown on, where the users compare codes.
///
/// Exactly one pairing is in flight at a time, and every route opens the
/// card before its handshake: the codes gate asks on it, and a gate with no
/// card has nobody to ask.
class FirstContact implements PairingCard {
  FirstContact(this._connections, this._settings);

  final PeerConnections _connections;
  final AppSettings Function() _settings;

  /// The pairing happening right now, if any.
  final activity = ValueNotifier<PairingActivity?>(null);

  Completer<bool>? _confirmation;

  /// The secret a pairing window is armed with, for offers that carry a code
  /// rather than a token. Null when no window is open, which is what makes a
  /// stranger's offer unanswerable rather than merely refused.
  String? _windowPsk;

  /// The relay wait a window opened, cancelled with it.
  StreamSubscription<Map<String, dynamic>>? _relayWindow;
  RelaySignaling? _relaySocket;

  _PendingInvite? _pendingInvite;

  /// Why there is no window to open.
  static const noRoute =
      "No way to be found: this build has no local "
      "network signaling and no relay URL is set.";

  // --------------------------------------------------------- the window

  /// Opens a pairing window: arms a code on the LAN server where this
  /// platform can listen, and waits in the relay room where one is set.
  /// Throws where neither route exists. Opening one closes the last.
  Future<PairingActivity> startWindow() async {
    cancelWindow();
    final server = _connections.server;
    final relayUrl = _settings().syncRelayUrl ?? "";
    if (server == null && relayUrl.isEmpty) throw SignalingException(noRoute);

    final psk = generatePsk();
    final name = _connections.deviceName;
    String? code;
    final String qr;
    if (server != null) {
      final port = await server.start();
      code = generatePairingCode();
      server.arm(code);
      _windowPsk = psk;
      _connections.watchOffers(server);
      qr = PairingOffer(
        kind: PairingOffer.lanKind,
        psk: psk,
        name: name,
        hosts: await server.addresses(),
        port: port,
        code: code,
      ).encode();
    } else {
      qr = PairingOffer(
        kind: PairingOffer.relayKind,
        psk: psk,
        name: name,
        relayUrl: relayUrl,
      ).encode();
      unawaited(_waitInRelayRoom(relayUrl, psk));
    }
    final opened = PairingActivity(qr: qr, code: code);
    activity.value = opened;
    return opened;
  }

  /// Answers an offer the LAN server let in under the window's code; null
  /// where no window is open.
  Future<void>? answer(String sdp, Reply reply) {
    final psk = _windowPsk;
    if (psk == null) return null;
    return _connections.answerOffer(sdp, FirstPairing(psk, this), reply);
  }

  /// The window's own route over the relay: sit in the room its secret names
  /// until a joiner's offer arrives, and answer it.
  Future<void> _waitInRelayRoom(String relayUrl, String psk) async {
    try {
      final room = await _connections.joinRelay(relayUrl, psk);
      _relaySocket = room;
      _relayWindow = room.messages.listen((message) {
        if (!message.containsKey("offer")) return;
        _connections
            .answerOffer(
              message["offer"] as String,
              FirstPairing(psk, this),
              (answer) => room.send({"answer": answer}),
            )
            .catchError(failed);
      }, onError: failed);
    } catch (error) {
      failed(error);
    }
  }

  void cancelWindow() {
    _windowPsk = null;
    _relayWindow?.cancel();
    _relayWindow = null;
    unawaited(_relaySocket?.close());
    _relaySocket = null;
    _connections.server?.disarm();
    // The server's offers are *not* stopped: they answer reconnects too, and
    // every pairing ends by closing its window. Stopped here, the first pair
    // was also the last time anything answered a dial.
    cancel();
  }

  // ------------------------------------------------------------- joining

  /// A joiner reads [text] — scanned or pasted — and completes its half. A
  /// manual invite cannot finish alone: the reply returned must go back to
  /// the inviting device before either side connects.
  ///
  /// Throws [HandshakeException] or [SignalingException] with a message
  /// meant for the screen.
  Future<String?> pairWith(String text) async {
    final offer = PairingOffer.decode(text);
    if (offer == null) {
      throw const SignalingException("that is not an Entoli pairing code");
    }
    switch (offer.kind) {
      case PairingOffer.lanKind:
        await _join(
          () => _connections.dialOverLan(
            addresses: [for (final host in offer.hosts) "$host:${offer.port}"],
            code: offer.code,
            meeting: FirstPairing(offer.psk, this),
          ),
        );
        return null;
      case PairingOffer.relayKind:
        await _join(
          () => _connections.dialViaRelay(
            offer.relayUrl,
            FirstPairing(offer.psk, this),
            weOffer: true,
          ),
        );
        return null;
      case PairingOffer.offerKind:
        return _acceptInvite(offer);
      case PairingOffer.answerKind:
        // The other half of [createInvite]: this device made the offer and
        // is handed the reply, so there is nothing to send back.
        await _completeInvite(offer);
        return null;
      default:
        throw SignalingException(
          "that code asks for ${offer.kind}, not pairing",
        );
    }
  }

  Future<void> _join(Future<void> Function() dial) async {
    activity.value = const PairingActivity();
    try {
      await dial();
    } catch (error) {
      failed(error);
      rethrow;
    }
  }

  // ------------------------------------------------------- a manual invite

  /// The inviting device's half: an invite to carry across, its connection
  /// held open until the reply comes back through [pairWith].
  Future<String> createInvite() async {
    final psk = generatePsk();
    final link = await _connections.createLink();
    final sdp = await link.offer();
    _pendingInvite = _PendingInvite(link, psk);
    return PairingOffer(
      kind: PairingOffer.offerKind,
      psk: psk,
      name: _connections.deviceName,
      sdp: sdp,
      tag: RelaySignaler.roomFor(psk),
    ).encode();
  }

  /// The invited device's half: answer the invite and hand back what to
  /// carry to the inviting device, whose taking it completes the pair.
  Future<String> _acceptInvite(PairingOffer invite) async {
    final link = await _connections.createLink();
    final answerSdp = await link.answer(invite.sdp);
    activity.value = const PairingActivity();
    unawaited(
      _connections
          .establish(
            link: await link.open(),
            weOffered: false,
            meeting: FirstPairing(invite.psk, this),
          )
          .catchError((Object _) => link.close()),
    );
    return PairingOffer(
      kind: PairingOffer.answerKind,
      psk: "",
      name: _connections.deviceName,
      sdp: answerSdp,
      tag: invite.tag,
    ).encode();
  }

  Future<void> _completeInvite(PairingOffer answer) async {
    final pending = _pendingInvite;
    if (pending == null) {
      throw const SignalingException("no invite waiting for an answer");
    }
    if (pending.tag != answer.tag) {
      throw const SignalingException("that answer belongs to another invite");
    }
    _pendingInvite = null;
    activity.value = const PairingActivity();
    try {
      await pending.link.acceptAnswer(answer.sdp);
      await _connections.establish(
        link: await pending.link.open(),
        weOffered: true,
        meeting: FirstPairing(pending.psk, this),
      );
    } catch (_) {
      unawaited(pending.link.close());
      rethrow;
    }
  }

  /// Drops a pending invite, closing the connection it held open, and ends a
  /// pairing in flight beside it: the invite page's back and Done is one call
  /// either way.
  void cancelInvite() {
    final pending = _pendingInvite;
    _pendingInvite = null;
    if (pending != null) unawaited(pending.link.close());
    cancel();
  }

  // ------------------------------------------------------------ the card

  /// Ends a pairing in flight, wherever it is: a pending codes gate is
  /// answered no and the card dropped, so a screen parked on it loses its
  /// subject. Every pairing screen's back and Done.
  void cancel() {
    _confirmation?.complete(false);
    _confirmation = null;
    activity.value = null;
  }

  /// The users said whether the codes match.
  void confirmed(bool ok) {
    _confirmation?.complete(ok);
    _confirmation = null;
  }

  /// The users compare codes here. A card a human backed out of — its page's
  /// back dropped it while the dial was still connecting — has no screen to
  /// show the codes on, so the pairing fails rather than wait out a
  /// confirmation nobody can give.
  @override
  Future<bool> confirm(String sas, String peerName) async {
    if (activity.value == null) {
      throw const HandshakeException(
        "the pairing ended before the codes were confirmed",
      );
    }
    _note(PairingStage.confirming, sas: sas, peerName: peerName);
    return (_confirmation = Completer<bool>()).future;
  }

  @override
  void paired(String peerName) => _note(PairingStage.done, peerName: peerName);

  /// The failure last said, which each route it passes through says again
  /// as it rethrows it.
  Object? _failure;

  @override
  void failed(Object error) {
    if (identical(error, _failure)) return;
    _failure = error;
    logFailure("sync", "pairing failed", error);
    final current = activity.value;
    if (current == null || current.stage == PairingStage.done) return;
    activity.value = current.copyWith(
      stage: PairingStage.failed,
      error: error.toString(),
    );
  }

  void _note(PairingStage stage, {String? sas, String? peerName}) {
    final current = activity.value;
    if (current == null) return;
    activity.value = current.copyWith(
      stage: stage,
      sas: sas,
      peerName: peerName,
    );
  }
}

class _PendingInvite {
  _PendingInvite(this.link, this.psk);

  final PeerLink link;
  final String psk;
  String get tag => RelaySignaler.roomFor(psk);
}
