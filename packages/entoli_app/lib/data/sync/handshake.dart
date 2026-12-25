import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:sodium/sodium.dart";

import "crypto.dart";

/// The authenticated key exchange two devices run over a fresh [ByteChannel]
/// before any application message moves.
///
/// Three plaintext messages:
///
///   initiator -> joiner  {"v","role":"i","id","pk","eph","name"}
///   joiner -> initiator  {"v","role":"j", ...same..., "sig"}
///   initiator -> joiner  {"v","role":"i","sig"}
///
/// Every cryptographic step is libsodium's: ephemeral `crypto_kx` keypairs are
/// exchanged, each side signs the transcript — both ephemeral keys and both
/// identity keys, in fixed role order — with its Ed25519 identity key
/// (`crypto_sign`), and both derive the channel keys with `crypto_kx` and a
/// BLAKE2b hash keyed by the pairing secret. The pairing secret never crossed
/// the network — it came in the QR or the typed code — so a machine in the
/// middle that substitutes its own ephemeral keys derives different keys than
/// either victim, and its first framed message fails to authenticate. The SAS
/// derived beside the keys lets two humans confirm it by eye as well.
class Handshake {
  Handshake(this._crypto, {required this.pairingSecret, this.name = ""});

  static const info = "entoli-channel-v1";
  static const _sigContext = "entoli-handshake-v1";
  static const _sasInfo = "entoli-sas";

  static const timeout = Duration(seconds: 15);

  final SyncCrypto _crypto;
  final String pairingSecret;

  /// What the channel built from these keys encrypts with.
  SyncCrypto get crypto => _crypto;

  /// This device's name, as the other side's registry will hold it.
  final String name;

  PeerIdentity? _peer;

  /// Who we shook hands with. Null until [run] succeeds.
  PeerIdentity? get peer => _peer;

  String? _sasText;

  /// What both screens show after a successful exchange, for comparing by eye.
  String? get sas => _sasText;

  /// [reader] is the channel's one reader, and it outlives this: the peer
  /// sends its first framed message the instant the handshake completes, so a
  /// reader cancelled here and replaced afterwards drops whatever landed in
  /// between. Whoever opened it closes it.
  Future<ChannelKeys> run(
    ByteChannel raw, {
    required bool initiator,
    required ChannelReader reader,
  }) async {
    final sodium = _crypto.sodium;
    final eph = sodium.crypto.kx.keyPair();
    try {
      final hello = {
        "v": SyncIdentity.protocolVersion,
        "role": initiator ? "i" : "j",
        "id": SyncIdentity.idOf(_crypto.publicKey),
        "pk": base64Encode(_crypto.publicKey),
        "eph": base64Encode(eph.publicKey),
        "name": name,
      };
      Future<Map<String, dynamic>> receive({bool hello = true}) async {
        final line = utf8.decode(
          await reader.next().timeout(timeout, onTimeout: _timedOut),
        );
        try {
          return parse(line, hello: hello);
        } on ProtocolMismatchException {
          // Said back before giving up, so the other side reads a mismatch
          // too rather than waiting out its timeout. It may be gone already.
          try {
            await raw.send(
              utf8.encode(
                jsonEncode({
                  "v": SyncIdentity.protocolVersion,
                  "role": initiator ? "i" : "j",
                }),
              ),
            );
          } catch (_) {}
          rethrow;
        }
      }

      if (initiator) await raw.send(utf8.encode(jsonEncode(hello)));
      final remote = await receive();
      if (remote["role"] != (initiator ? "j" : "i")) {
        throw const HandshakeException("unexpected handshake role");
      }
      final remotePk = base64Decode(remote["pk"] as String);
      final remoteEph = base64Decode(remote["eph"] as String);
      // The id is what the registry pins and a reconnect is held to, so it
      // must be the one the signing key stands for, not whatever the peer
      // claims.
      if (remote["id"] != SyncIdentity.idOf(remotePk)) {
        throw const HandshakeException("peer id does not match its key");
      }
      _peer = PeerIdentity(
        id: remote["id"] as String,
        publicKey: Uint8List.fromList(remotePk),
        name: (remote["name"] as String?) ?? "",
      );

      // Fixed order by role, so both sides hash the same bytes — local
      // first would have each side signing its own ordering.
      List<int> transcript() => [
        ...utf8.encode(_sigContext),
        ...(initiator ? eph.publicKey : remoteEph),
        ...(initiator ? remoteEph : eph.publicKey),
        ...(initiator ? _crypto.publicKey : remotePk),
        ...(initiator ? remotePk : _crypto.publicKey),
      ];

      bool verify(Object? sig) =>
          _crypto.verify(transcript(), base64Decode(sig as String), remotePk);

      List<int> sign() => _crypto.sign(transcript());

      ChannelKeys keys;
      if (initiator) {
        if (!verify(remote["sig"])) {
          throw const HandshakeException("joiner signature invalid");
        }
        await raw.send(
          utf8.encode(
            jsonEncode({
              "v": SyncIdentity.protocolVersion,
              "role": "i",
              "sig": base64Encode(sign()),
            }),
          ),
        );
        keys = _keys(initiator: true, eph: eph, remoteEph: remoteEph);
      } else {
        await raw.send(
          utf8.encode(jsonEncode({...hello, "sig": base64Encode(sign())})),
        );
        final last = await receive(hello: false);
        if (last["role"] != "i" || !verify(last["sig"])) {
          throw const HandshakeException("initiator signature invalid");
        }
        keys = _keys(initiator: false, eph: eph, remoteEph: remoteEph);
      }
      return keys;
    } finally {
      eph.secretKey.dispose();
    }
  }

  /// Holds the peer to the id recorded when they were paired. Their id
  /// travels inside signed material, so failing here means their key changed
  /// since pairing — refuse rather than re-pair silently.
  void requirePeerId(String expected) {
    final peer = _peer;
    if (peer == null || peer.id != expected) {
      throw const HandshakeException("peer is not who we paired with");
    }
  }

  ChannelKeys _keys({
    required bool initiator,
    required KeyPair eph,
    required List<int> remoteEph,
  }) {
    final sodium = _crypto.sodium;
    final kx = initiator
        ? sodium.crypto.kx.clientSessionKeys(
            clientPublicKey: eph.publicKey,
            clientSecretKey: eph.secretKey,
            serverPublicKey: Uint8List.fromList(remoteEph),
          )
        : sodium.crypto.kx.serverSessionKeys(
            serverPublicKey: eph.publicKey,
            serverSecretKey: eph.secretKey,
            clientPublicKey: Uint8List.fromList(remoteEph),
          );
    // Normalised before decoding: `generatePsk` strips the padding so the
    // secret fits in a QR without an `=` in it, and a bare `base64Decode`
    // refuses a length that is not a multiple of four — which every real
    // secret is, being 32 bytes. `normalize` also accepts either alphabet, so
    // a secret that came through a QR and one typed by hand agree.
    final psk = SecureKey.fromList(
      sodium,
      base64Url.decode(base64Url.normalize(pairingSecret)),
    );
    try {
      // Both sides hold the same pair of kx session keys, one per direction:
      // the initiator's sending key is the joiner's receiving one.
      final a2b = (initiator ? kx.tx : kx.rx).extractBytes();
      final b2a = (initiator ? kx.rx : kx.tx).extractBytes();
      final material = Uint8List.fromList([...a2b, ...b2a]);

      // BLAKE2b keyed by the pairing secret over the kx session keys: the
      // pairing secret is mixed in without any other derivation.
      final derived = sodium.crypto.genericHash.call(
        message: Uint8List.fromList([...utf8.encode(info), ...material]),
        outLen: 64,
        key: psk,
      );
      final sasSeed = sodium.crypto.genericHash.call(
        message: Uint8List.fromList([...utf8.encode(_sasInfo), ...material]),
        outLen: 16,
        key: psk,
      );
      _sasText = formatSas(sasSeed.sublist(0, 5));

      // Labels are fixed to roles, not sides: a2b is always the initiator's
      // sending key, whichever end of the wire this is.
      return ChannelKeys(
        send: SecureKey.fromList(
          sodium,
          initiator ? derived.sublist(0, 32) : derived.sublist(32),
        ),
        recv: SecureKey.fromList(
          sodium,
          initiator ? derived.sublist(32) : derived.sublist(0, 32),
        ),
      );
    } finally {
      psk.dispose();
      kx.rx.dispose();
      kx.tx.dispose();
    }
  }

  /// [hello] is the two opening messages, which carry an identity; the
  /// initiator's closing one is a signature and nothing else.
  ///
  /// The version is read first, so a build whose messages have a different
  /// shape is told it is a mismatch rather than what field it lacks.
  static Map<String, dynamic> parse(String line, {bool hello = true}) {
    final json = jsonDecode(line) as Map<String, dynamic>;
    if (json.containsKey("v") && json["v"] != SyncIdentity.protocolVersion) {
      throw ProtocolMismatchException(json["v"]);
    }
    for (final field in [
      "v",
      "role",
      if (hello) ...["id", "pk", "eph"],
    ]) {
      if (!json.containsKey(field)) {
        throw HandshakeException("handshake message missing $field");
      }
    }
    return json;
  }

  static Never _timedOut() => throw const HandshakeException("timed out");

  /// Eight characters of base32 without lookalikes, grouped 4+4 — the forty
  /// bits the derivation gives, which an attacker gets no offline oracle for
  /// and one online guess per connection attempt.
  static String formatSas(List<int> bytes) {
    const alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    final bits = bytes.take(5).fold(0, (held, b) => (held << 8) | b);
    final text = [
      for (var shift = 35; shift >= 0; shift -= 5)
        alphabet[(bits >> shift) & 31],
    ].join();
    return "${text.substring(0, 4)}-${text.substring(4)}";
  }
}

class PeerIdentity {
  PeerIdentity({required this.id, required this.publicKey, required this.name});

  final String id;
  final Uint8List publicKey;
  final String name;

  String get publicKeyB64 => base64Encode(publicKey);
}

/// One key each way, the two directions of one channel.
class ChannelKeys {
  ChannelKeys({required this.send, required this.recv});

  final SecureKey send;
  final SecureKey recv;

  void dispose() {
    send.dispose();
    recv.dispose();
  }
}

class HandshakeException implements Exception {
  const HandshakeException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The two devices speak different versions of [SyncIdentity.protocolVersion]:
/// neither connects until both run a build that agrees. The message is what
/// the pairing page and the device's row show.
class ProtocolMismatchException extends HandshakeException {
  ProtocolMismatchException(Object? theirs)
    : super(
        "Protocol version mismatch, please update Entoli on both devices "
        "(this one speaks ${SyncIdentity.protocolVersion}, the other $theirs).",
      );
}
