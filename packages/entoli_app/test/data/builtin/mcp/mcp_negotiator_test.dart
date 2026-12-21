import "dart:async";

import "package:entoli_core/agent/mcp/protocol/mcp_protocols.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";

const _client = McpClientInfo(name: "Entoli", version: "1");

const _speaks2026 = {
  "supportedVersions": ["2026-07-28"],
  "capabilities": <String, Object?>{},
};
const _speaks2025 = {"protocolVersion": "2025-06-18"};
const _refusal = McpRpcError(McpRpcError.methodNotFound, "Method not found");
const _ended = McpUnanswered("The server's program ended.");

/// A server's program that takes [wakes] to start, and then answers each
/// handshake it was sent, in order, with what [answers] holds for it: a
/// result, an error, or nothing at all. Started over, where it can be, it
/// answers with [afterRestart] at once.
class _Server implements McpTransport {
  _Server(this.answers, {this.wakes = Duration.zero, this.afterRestart})
    : _awake = Future.delayed(wakes);

  Map<String, Object> answers;
  final Duration wakes;
  final Map<String, Object>? afterRestart;
  Future<void> _awake;

  final asked = <String>[];
  var restarts = 0;

  /// How many it was asked since it started, as the stdio transport counts.
  var _handshakes = 0;
  var closed = false;

  @override
  Stream<Json> send(McpOutgoing message) {
    final out = StreamController<Json>();
    if (!message.isRequest) {
      out.close();
      return out.stream;
    }
    asked.add(message.method);
    _handshakes++;
    _awake.then((_) {
      final answer = answers[message.method];
      if (answer == null) return;
      if (answer is Map) {
        out.add({"id": message.id, "result": answer});
      } else {
        out.addError(answer);
      }
      out.close();
    });
    return out.stream;
  }

  @override
  Future<bool> restart() async {
    final after = afterRestart;
    if (after == null || _handshakes < 2) return false;
    restarts++;
    _handshakes = 0;
    answers = after;
    _awake = Future.value();
    return true;
  }

  @override
  Future<void> close() async => closed = true;
}

/// What asking [server]'s version came to, and how long it took.
({McpAgreement? agreed, Object? error, Duration took}) _negotiate(
  _Server Function() server, {
  McpNegotiator negotiator = const McpNegotiator(),
  String? known,
}) => fakeAsync((async) {
  McpAgreement? agreed;
  Object? error;
  Duration? took;
  negotiator
      .connect(server(), _client, known: known)
      .then<void>((a) => agreed = a, onError: (Object e) => error = e)
      .whenComplete(() => took = async.elapsed);
  async.elapse(const Duration(minutes: 5));
  expect(async.pendingTimers, isEmpty);
  return (agreed: agreed, error: error, took: took!);
});

void main() {
  test("a slow server heard in the version preferred begins in it alone", () {
    late _Server server;
    const both = {"server/discover": _speaks2026, "initialize": _speaks2025};
    final result = _negotiate(
      () => server = _Server(
        both,
        wakes: const Duration(seconds: 40),
        afterRestart: both,
      ),
    );
    expect(result.agreed!.session.version, "2026-07-28");
    expect(result.agreed!.worthRemembering, isTrue);
    expect(server.asked, ["server/discover", "initialize", "server/discover"]);
    expect(result.took, const Duration(seconds: 40));
  });

  test("a slow server known to speak a version is given its time in it", () {
    late _Server server;
    final result = _negotiate(
      () => server = _Server({
        "server/discover": _speaks2026,
      }, wakes: const Duration(seconds: 40)),
      known: "2026-07-28",
    );
    expect(result.agreed!.session.version, "2026-07-28");
    expect(result.took, const Duration(seconds: 40));
    expect(server.asked, ["server/discover"]);
  });

  test("a server that left its known version is asked in the next", () {
    final result = _negotiate(
      () => _Server({"server/discover": _refusal, "initialize": _speaks2025}),
      known: "2026-07-28",
    );
    expect(result.agreed!.session.version, "2025-06-18");
    expect(result.agreed!.worthRemembering, isTrue);
  });

  test("an older server slow to start is known to be older", () {
    final result = _negotiate(
      () => _Server({
        "server/discover": _refusal,
        "initialize": _speaks2025,
      }, wakes: const Duration(seconds: 40)),
    );
    expect(result.agreed!.session.version, "2025-06-18");
    expect(result.agreed!.worthRemembering, isTrue);
  });

  test("a server silent in one version is asked in the next meanwhile", () {
    final result = _negotiate(() => _Server({"initialize": _speaks2025}));
    expect(result.agreed!.session.version, "2025-06-18");
    expect(result.agreed!.worthRemembering, isFalse);
    expect(result.took, const Duration(seconds: 10));
  });

  test("a server that never answers is given up on, not started over", () {
    late _Server server;
    final result = _negotiate(() => server = _Server({}, afterRestart: {}));
    expect(result.error, isA<McpTimedOut>());
    expect(result.took, const Duration(seconds: 70));
    expect(server.restarts, 0);
    expect(server.closed, isTrue);
  });

  test("a slow program the first question ends is started over", () {
    late _Server server;
    final result = _negotiate(
      () => server = _Server(
        {"server/discover": _ended, "initialize": _ended},
        wakes: const Duration(seconds: 40),
        afterRestart: {"initialize": _speaks2025},
      ),
    );
    expect(result.agreed!.session.version, "2025-06-18");
    expect(server.asked, ["server/discover", "initialize", "initialize"]);
  });

  test("nothing is sent beside a handshake that has to open alone", () {
    late _Server server;
    final result = _negotiate(() => server = _Server({}), known: "2025-06-18");
    expect(result.error, isA<McpTimedOut>());
    expect(result.took, const Duration(seconds: 60));
    expect(server.asked, ["initialize"]);
  });

  for (final (how, answer) in <(String, Object)>[
    ("refuses the version", const McpUnsupportedVersion(["2027-01-01"])),
    (
      "lists other versions",
      const {
        "supportedVersions": ["2027-01-01"],
      },
    ),
  ]) {
    test(
      "a server of the stateless era that $how is asked in no older one",
      () {
        late _Server server;
        final result = _negotiate(
          () => server = _Server({
            "server/discover": answer,
            "initialize": _speaks2025,
          }),
        );
        expect(
          "${result.error}",
          "The server speaks MCP 2027-01-01, not 2026-07-28.",
        );
        expect(server.asked, ["server/discover"]);
      },
    );
  }

  test("a server that names only other versions is not started over", () {
    late _Server server;
    final result = _negotiate(
      () => server = _Server({
        "server/discover": _refusal,
        "initialize": {"protocolVersion": "2024-11-05"},
      }, afterRestart: {}),
    );
    expect(
      "${result.error}",
      "The server speaks MCP 2024-11-05, not 2026-07-28 or 2025-06-18.",
    );
    expect(server.restarts, 0);
  });

  test("a version the user picked is the only one asked", () {
    late _Server server;
    final result = _negotiate(
      () => server = _Server({"initialize": _speaks2025}),
      negotiator: McpNegotiator.speaking("2025-06-18"),
    );
    expect(result.agreed!.session.version, "2025-06-18");
    expect(server.asked, ["initialize"]);
  });

  test("a wrong pick says which version the server does not speak", () {
    final result = _negotiate(
      () => _Server({"server/discover": _refusal}),
      negotiator: McpNegotiator.speaking("2026-07-28"),
    );
    expect("${result.error}", "The server does not speak MCP 2026-07-28.");
  });
}
