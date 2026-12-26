import "dart:async";
import "dart:convert";
import "dart:math";

import "package:crypto/crypto.dart";

import "lan_signaling.dart";

class SignalingRequest {
  const SignalingRequest(this.method, this.path, {this.body = ""});

  final String method;
  final String path;
  final String body;
}

class SignalingReply {
  const SignalingReply(this.status, {this.body = ""});

  final int status;
  final String body;
}

/// The whole of what the LAN rendezvous decides, apart from the socket in
/// `SignalingServer`; split out because the decisions are worth testing and
/// binding a socket in a test puts a port on the machine running the suite.
class SignalingRoutes {
  SignalingRoutes({this.patience = const Duration(seconds: 30)});

  /// How long an offer is held open waiting for its host to answer.
  final Duration patience;

  String? _code;

  /// Reconnect tokens, derived from stored pairing secrets and armed for the
  /// hub's lifetime so paired devices can dial again without re-pairing.
  final _tokens = <String>{};

  final _pending = <String, Completer<String>>{};
  final _offers = StreamController<IncomingOffer>.broadcast();
  var _nextId = 0;

  Stream<IncomingOffer> get offers => _offers.stream;

  void arm(String code) => _code = code;

  void disarm() => _code = null;

  void allowReconnect(String token) => _tokens.add(token);

  void refuseReconnect(String token) => _tokens.remove(token);

  void postAnswer(String id, String sdp) {
    final pending = _pending.remove(id);
    if (pending != null && !pending.isCompleted) pending.complete(sdp);
  }

  /// The routes; named because `SignalingServer` asks about them too.
  static const healthPath = "/entoli/health";
  static const probePath = "/entoli/probe";
  static const offerPath = "/entoli/offer";

  /// What either side of a probe proves it holds [token] with: the dialler's
  /// [label] is "probe", the host's "host", so neither answer can be replayed
  /// as the other.
  static String proof(String token, String label, String nonce) =>
      _hmac(token, "$label:$nonce");

  /// What a dialler proves its offer of [sdp] with, under the token its probe
  /// carried [nonce] for: the token itself never crosses the LAN, and the SDP
  /// is hashed first so a proof cannot be moved to another offer.
  static String offerProof(String token, String nonce, String sdp) =>
      _offerProof(token, nonce, _digest(sdp));

  static String _offerProof(String token, String nonce, String digest) =>
      _hmac(token, "offer:$nonce:$digest");

  static String _digest(String text) =>
      base64Url.encode(sha256.convert(utf8.encode(text)).bytes);

  static String _hmac(String token, String message) => base64Url.encode(
    Hmac(sha256, utf8.encode(token)).convert(utf8.encode(message)).bytes,
  );

  /// [a] and [b] compared without stopping at the first difference, for MACs.
  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Which requests carry a body worth reading; the server binds a well-known
  /// port on every interface, so a POST elsewhere is the ordinary case.
  static bool carriesBody(String method, String path) =>
      method == "POST" && (path == offerPath || path == probePath);

  Future<SignalingReply> handle(SignalingRequest request) async {
    return switch (request.path) {
      healthPath => const SignalingReply(200),
      probePath => _probe(request),
      offerPath => _offer(request),
      _ => const SignalingReply(404),
    };
  }

  /// Answers a probe only for a token this host holds, so a dialler's nonce and
  /// proof go to the host that holds the token and to nobody else; stops an
  /// impostor, not an observer on the path.
  SignalingReply _probe(SignalingRequest request) {
    if (request.method != "POST") {
      return const SignalingReply(405);
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final answer = answerProbe(body);
    return answer == null
        ? const SignalingReply(403)
        : SignalingReply(200, body: jsonEncode(answer));
  }

  /// The host's half of a probe, over HTTP or a LAN broadcast: its own proof
  /// for the token [probe] was made with, or null for one it does not hold.
  Map<String, String>? answerProbe(Map<String, dynamic> probe) {
    final nonce = probe["nonce"];
    final claim = probe["proof"];
    if (nonce is! String || nonce.isEmpty || claim is! String) return null;
    final token = _matchingToken((t) => _same(proof(t, "probe", nonce), claim));
    return token == null ? null : {"proof": proof(token, "host", nonce)};
  }

  /// A dialler's probe for [token], a fresh nonce and its proof, and whether a
  /// host's reply proves the host holds [token] too.
  static ({Map<String, String> probe, bool Function(Object? reply) isAnswer})
  probeFor(String token) {
    final nonce = base64Url.encode(
      List.generate(16, (_) => _random.nextInt(256)),
    );
    final host = proof(token, "host", nonce);
    return (
      probe: {"nonce": nonce, "proof": proof(token, "probe", nonce)},
      isAnswer: (reply) =>
          reply is Map &&
          reply["proof"] is String &&
          _same(reply["proof"] as String, host),
    );
  }

  /// The token whose [offerProof] of [sdp] under [nonce] is [claim], or null
  /// where none the host holds made it.
  String? _tokenFor(String nonce, String sdp, String claim) {
    final digest = _digest(sdp);
    return _matchingToken(
      (token) => _same(_offerProof(token, nonce, digest), claim),
    );
  }

  /// The first token this host holds that [matches] accepts, or null.
  String? _matchingToken(bool Function(String token) matches) {
    for (final token in _tokens) {
      if (matches(token)) return token;
    }
    return null;
  }

  static final _random = Random.secure();

  /// Validates the code or the proof of a reconnect token only, gating who can
  /// make the host do work; the pairing secret in the handshake authenticates
  /// everything the channel later needs.
  Future<SignalingReply> _offer(SignalingRequest request) async {
    if (request.method != "POST") {
      return const SignalingReply(405);
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final sdp = body["sdp"] as String?;
    if (sdp == null) return const SignalingReply(403);
    final code = _code;
    final byCode = code != null && code.isNotEmpty && body["code"] == code;
    String? byToken;
    if (!byCode) {
      final nonce = body["nonce"];
      final claim = body["proof"];
      if (nonce is String && claim is String) {
        byToken = _tokenFor(nonce, sdp, claim);
      }
    }
    if (!byCode && byToken == null) return const SignalingReply(403);

    final id = "${_nextId++}";
    final answered = _pending[id] = Completer<String>();
    // Which token let it in travels with it: a reconnect's handshake runs
    // against that pair's secret, and only the caller knows which that is.
    _offers.add(IncomingOffer(id: id, sdp: sdp, token: byToken));
    try {
      final answer = await answered.future.timeout(
        patience,
        onTimeout: () => throw TimeoutException("no answer"),
      );
      return SignalingReply(200, body: jsonEncode({"sdp": answer}));
    } finally {
      _pending.remove(id);
    }
  }

  /// Offers still waiting are failed rather than left to their [patience],
  /// closing being the hub going away.
  Future<void> close() async {
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(StateError("the rendezvous closed"));
      }
    }
    _pending.clear();
    await _offers.close();
  }
}
