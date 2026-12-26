import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/link_bytes.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:sodium/sodium.dart";

import "crypto.dart";

/// The authenticated key exchange two devices run over a fresh [ByteChannel]
/// before any application message moves.
///
/// Three plaintext messages:
///
///   initiator -> joiner  {"v","min","role":"i","id","pk","eph","name"}
///   joiner -> initiator  {"v","min","role":"j", ...same..., "sig"}
///   initiator -> joiner  {"v","min","role":"i","sig"}
///
/// `v` is the highest protocol version each side speaks and `min` the oldest;
/// both use the highest they share, so a build that only adds what an older
/// one ignores still connects to one that has not updated yet. Both sides'
/// ranges and the agreed version are signed with the transcript.
///
/// Every cryptographic step is libsodium's: ephemeral `crypto_kx` keypairs are
/// exchanged, each side signs the transcript — both version ranges, the agreed
/// version, both ephemeral keys and both identity keys, in fixed role order —
/// with its Ed25519 identity key (`crypto_sign`), and both derive the channel keys
/// with `crypto_kx` and a BLAKE2b hash keyed by the pairing secret. The
/// pairing secret never crossed the network — it came in the QR or the typed
/// code — so a machine in the middle that substitutes its own ephemeral keys
/// derives different keys than either victim, and its first framed message
/// fails to authenticate. The SAS derived beside the keys lets two humans
/// confirm it by eye as well.
class Handshake {
  Handshake(
    this.crypto, {
    required this.pairingSecret,
    this.name = "",
    int? version,
    int? minVersion,
  }) : version = version ?? SyncIdentity.protocolVersion,
       minVersion = minVersion ?? SyncIdentity.minProtocolVersion;

  static const _info = "entoli-channel-v1";
  static const _sigContext = "entoli-handshake-v1";
  static const _sasInfo = "entoli-sas";

  static const timeout = Duration(seconds: 15);

  /// What the channel built from these keys encrypts with.
  final SyncCrypto crypto;
  final String pairingSecret;

  /// This device's name, as the other side's registry will hold it.
  final String name;

  /// The highest protocol version this side speaks.
  final int version;

  /// The oldest it still speaks.
  final int minVersion;

  PeerIdentity? _peer;

  /// Who we shook hands with. Null until [run] succeeds.
  PeerIdentity? get peer => _peer;

  int? _agreedVersion;

  /// The version the two sides settled on; null until [run] has both ranges.
  int? get agreedVersion => _agreedVersion;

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
    final sodium = crypto.sodium;
    final eph = sodium.crypto.kx.keyPair();
    try {
      Map<String, Object> header() => {
        "v": version,
        "min": minVersion,
        "role": initiator ? "i" : "j",
      };
      Map<String, Object> hello() => {
        ...header(),
        "id": crypto.id,
        "pk": crypto.publicKeyB64,
        "eph": base64Encode(eph.publicKey),
        "name": name,
      };
      Future<({Map<String, dynamic> json, int agreed, int low, int high})>
      receive({bool hello = true, int? agreed}) async {
        final line = utf8.decode(
          await reader.next().timeout(timeout, onTimeout: _timedOut),
        );
        try {
          final message = parse(line, hello: hello);
          if (agreed != null && message.agreed != agreed) {
            throw const HandshakeException("handshake version changed");
          }
          return message;
        } on ProtocolMismatchException {
          // Said back before giving up, so the other side reads a mismatch
          // too rather than waiting out its timeout. It may be gone already.
          try {
            await raw.send(utf8.encode(jsonEncode(header())));
          } catch (_) {}
          rethrow;
        }
      }

      if (initiator) await raw.send(utf8.encode(jsonEncode(hello())));
      final received = await receive();
      final remote = received.json;
      if (remote["role"] != (initiator ? "j" : "i")) {
        throw const HandshakeException("unexpected handshake role");
      }
      final agreed = received.agreed;
      _agreedVersion = agreed;
      final remotePk = base64Decode(remote["pk"] as String);
      final remoteEph = base64Decode(remote["eph"] as String);
      if (remotePk.length != sodium.crypto.sign.publicKeyBytes ||
          remoteEph.length != sodium.crypto.kx.publicKeyBytes) {
        throw const HandshakeException("peer key is malformed");
      }
      // The id is what the registry pins and a reconnect is held to, so it
      // must be the one the signing key stands for, not whatever the peer
      // claims.
      if (remote["id"] != SyncIdentity.idOf(remotePk)) {
        throw const HandshakeException("peer id does not match its key");
      }
      _peer = PeerIdentity(
        id: remote["id"] as String,
        publicKey: remotePk,
        name: (remote["name"] as String?) ?? "",
      );

      // Fixed order by role, so both sides hash the same bytes — local
      // first would have each side signing its own ordering. Both advertised
      // version ranges and the agreed version are first after the context, so
      // rewriting a range to force another version fails the signature.
      final initiatorRange = initiator
          ? "$minVersion-$version"
          : "${received.low}-${received.high}";
      final joinerRange = initiator
          ? "${received.low}-${received.high}"
          : "$minVersion-$version";
      final transcript = Uint8List.fromList([
        ...utf8.encode("$_sigContext:$initiatorRange:$joinerRange:$agreed"),
        ...(initiator ? eph.publicKey : remoteEph),
        ...(initiator ? remoteEph : eph.publicKey),
        ...(initiator ? crypto.publicKey : remotePk),
        ...(initiator ? remotePk : crypto.publicKey),
      ]);

      bool verify(Object? signature) {
        if (signature is! String) return false;
        final Uint8List bytes;
        try {
          bytes = base64Decode(signature);
        } on FormatException {
          return false;
        }
        return crypto.verify(transcript, bytes, remotePk);
      }

      if (initiator) {
        if (!verify(remote["sig"])) {
          throw const HandshakeException("joiner signature invalid");
        }
        await raw.send(
          utf8.encode(
            jsonEncode({
              ...header(),
              "sig": base64Encode(crypto.sign(transcript)),
            }),
          ),
        );
        return _keys(initiator: true, eph: eph, remoteEph: remoteEph);
      }
      await raw.send(
        utf8.encode(
          jsonEncode({
            ...hello(),
            "sig": base64Encode(crypto.sign(transcript)),
          }),
        ),
      );
      final last = (await receive(hello: false, agreed: agreed)).json;
      if (last["role"] != "i" || !verify(last["sig"])) {
        throw const HandshakeException("initiator signature invalid");
      }
      return _keys(initiator: false, eph: eph, remoteEph: remoteEph);
    } finally {
      eph.secretKey.dispose();
    }
  }

  /// Holds the peer to the id recorded when they were paired. Their id
  /// travels inside signed material, so failing here means their key changed
  /// since pairing — refuse rather than re-pair silently.
  void requirePeerId(String expected) {
    if (_peer?.id != expected) {
      throw const HandshakeException("peer is not who we paired with");
    }
  }

  ChannelKeys _keys({
    required bool initiator,
    required KeyPair eph,
    required Uint8List remoteEph,
  }) {
    final sodium = crypto.sodium;
    final secret = decodeLinkBytes(pairingSecret);
    // The keyed BLAKE2b below takes a key of 16..64 bytes; anything else is
    // not a pairing secret at all.
    if (secret.length < sodium.crypto.genericHash.keyBytesMin ||
        secret.length > sodium.crypto.genericHash.keyBytesMax) {
      throw const HandshakeException("pairing secret is malformed");
    }
    final ({SecureKey clientSend, SecureKey serverSend}) kx;
    try {
      kx = SyncCrypto.sessionKeys(
        sodium,
        mine: eph,
        theirs: remoteEph,
        weAreClient: initiator,
      );
    } on SodiumException {
      throw const HandshakeException("key exchange failed");
    }
    final psk = SecureKey.fromList(sodium, secret);
    try {
      final material = Uint8List.fromList([
        ...kx.clientSend.extractBytes(),
        ...kx.serverSend.extractBytes(),
      ]);

      // BLAKE2b keyed by the pairing secret over the kx session keys: the
      // pairing secret is mixed in without any other derivation.
      Uint8List derive(String label, int outLen) =>
          sodium.crypto.genericHash.call(
            message: Uint8List.fromList([...utf8.encode(label), ...material]),
            outLen: outLen,
            key: psk,
          );
      final derived = derive(_info, 64);
      // libsodium's keyed BLAKE2b outputs 16..64 bytes; the SAS reads ten.
      _sasText = formatSas(derive(_sasInfo, 16));

      final first = SecureKey.fromList(
        sodium,
        Uint8List.sublistView(derived, 0, 32),
      );
      final second = SecureKey.fromList(
        sodium,
        Uint8List.sublistView(derived, 32),
      );
      // Labels are fixed to roles, not sides: the first half is always the
      // initiator's sending key, whichever end of the wire this is.
      return initiator
          ? ChannelKeys(send: first, recv: second)
          : ChannelKeys(send: second, recv: first);
    } finally {
      psk.dispose();
      kx.clientSend.dispose();
      kx.serverSend.dispose();
    }
  }

  /// [hello] is the two opening messages, which carry an identity; the
  /// initiator's closing one is a signature and nothing else.
  ///
  /// The version range is read first, so a peer this build cannot agree with
  /// is told it is a mismatch before anything about the message's shape is
  /// looked at. Returns the message, the version agreed, and the range its
  /// sender claimed.
  ({Map<String, dynamic> json, int agreed, int low, int high}) parse(
    String line, {
    bool hello = true,
  }) {
    final json = jsonDecode(line) as Map<String, dynamic>;
    final theirs = _rangeOf(json);
    final agreed = _agreedWith(theirs);
    for (final field in [
      "role",
      if (hello) ...["id", "pk", "eph"],
    ]) {
      if (!json.containsKey(field)) {
        throw HandshakeException("handshake message missing $field");
      }
    }
    return (json: json, agreed: agreed, low: theirs.low, high: theirs.high);
  }

  /// The range of protocol versions a message says its sender speaks: `v` is
  /// its highest, `min` its oldest, and a build that sends no `min` speaks
  /// only its `v`.
  ({int low, int high}) _rangeOf(Map<String, dynamic> json) {
    final high = json["v"];
    final low = json["min"] ?? high;
    if (high is! int || low is! int || low > high) {
      throw const HandshakeException("handshake message has no version");
    }
    return (low: low, high: high);
  }

  /// The highest version both this build and [theirs] speak, or a mismatch
  /// where the ranges do not meet.
  int _agreedWith(({int low, int high}) theirs) {
    final high = theirs.high < version ? theirs.high : version;
    final low = theirs.low > minVersion ? theirs.low : minVersion;
    if (low > high) {
      throw ProtocolMismatchException(
        _spoken(theirs.low, theirs.high),
        ours: _spoken(minVersion, version),
      );
    }
    return high;
  }

  static Never _timedOut() => throw const HandshakeException("timed out");

  /// Sixteen characters of base32 without lookalikes, grouped 4+4+4+4 — the
  /// eighty bits the derivation gives, which an attacker gets no offline
  /// oracle for and one online guess per connection attempt.
  static String formatSas(List<int> bytes) {
    const alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    String word(int at) {
      var bits = 0;
      for (var i = at; i < at + 5; i++) {
        bits = (bits << 8) | (i < bytes.length ? bytes[i] : 0);
      }
      return [
        for (var shift = 35; shift >= 0; shift -= 5)
          alphabet[(bits >> shift) & 31],
      ].join();
    }

    final text = word(0) + word(5);
    return [for (var i = 0; i < 16; i += 4) text.substring(i, i + 4)].join("-");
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

/// The two devices' protocol-version ranges do not meet: neither can speak a
/// version the other understands, so neither connects. The message is what
/// the pairing page and the device's row show.
class ProtocolMismatchException extends HandshakeException {
  ProtocolMismatchException(Object? theirs, {String? ours})
    : super(
        "Protocol version mismatch, please update Entoli on both devices "
        "(this one speaks "
        "${ours ?? _spoken(SyncIdentity.minProtocolVersion, SyncIdentity.protocolVersion)}"
        ", the other $theirs).",
      );
}

String _spoken(int low, int high) => low == high ? "$high" : "$low-$high";
