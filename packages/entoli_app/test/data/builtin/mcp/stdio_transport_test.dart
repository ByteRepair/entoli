import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/mcp/protocol/mcp_2025.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_protocols.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/stdio_transport.dart";
import "package:flutter_test/flutter_test.dart";

/// How an older program takes `server/discover`.
enum _Probed { refuses, ends, breaks, isUpset }

/// A local server's program: what it was sent, and [answer] to reply to it
/// when the test says.
class _Program implements McpProcess {
  _Program({
    this.legacy = false,
    this.onProbe = _Probed.refuses,
    this.failsWith,
  });

  /// Answers each request itself, as a 2025-06-18 server offering no tools.
  final bool legacy;

  /// What a [legacy] one does when asked in a version it does not know.
  final _Probed onProbe;

  /// The error it answers `initialize` with, where it does.
  final String? failsWith;
  var _probed = false;

  final _out = StreamController<String>();
  final _exit = Completer<int>();
  final sent = <Map<String, Object?>>[];
  var inputClosed = false;

  void say(Map<String, Object?> message) => _out.add(jsonEncode(message));

  void answer(Object? id, Object? result) =>
      say({"jsonrpc": "2.0", "id": id, "result": result});

  void _refuse(Object? id, [String why = "Invalid request parameters"]) => say({
    "jsonrpc": "2.0",
    "id": id,
    "error": {"code": -32602, "message": why},
  });

  @override
  Stream<String> get lines => _out.stream;

  @override
  Stream<String> get errors => const Stream.empty();

  @override
  void writeLine(String line) {
    if (_probed && onProbe == _Probed.breaks) throw StateError("Broken pipe");
    final message = jsonDecode(line) as Map<String, Object?>;
    sent.add(message);
    if (!legacy || message["id"] == null) return;
    final id = message["id"];
    switch (message["method"]) {
      case "server/discover" when onProbe == _Probed.ends:
        unawaited(closeInput());
      case "server/discover":
        _probed = true;
        _refuse(id);
      case _ when _probed && onProbe == _Probed.isUpset:
        _refuse(id);
      case "initialize" when failsWith != null:
        _refuse(id, failsWith!);
      case "initialize":
        answer(id, {"protocolVersion": "2025-06-18"});
      default:
        answer(id, {"tools": <Object?>[]});
    }
  }

  @override
  Future<void> closeInput() async {
    inputClosed = true;
    _exit.complete(0);
    await _out.close();
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void kill({bool force = false}) {}
}

const _client = McpClientInfo(name: "Entoli", version: "1");

McpOutgoing _request(int id) => McpOutgoing(
  id: id,
  method: "tools/list",
  params: const {},
  framing: const McpFraming(version: "2026-07-28"),
);

void main() {
  test(
    "answers reach the request they are for, whatever order they come in",
    () async {
      final program = _Program();
      var launched = 0;
      final transport = StdioMcpTransport(() async {
        launched++;
        return program;
      }, name: "local");
      final first = transport.send(_request(1)).toList();
      final second = transport.send(_request(2)).toList();
      await pumpEventQueue();
      program
        ..answer(2, {"second": true})
        ..answer(1, {"first": true});
      expect((await first).single["result"], {"first": true});
      expect((await second).single["result"], {"second": true});
      expect(launched, 1);
      await transport.close();
    },
  );

  test("a request given up on is said to be cancelled", () async {
    final program = _Program();
    final transport = StdioMcpTransport(() async => program, name: "local");
    final subscription = transport.send(_request(7)).listen(null);
    await pumpEventQueue();
    await subscription.cancel();
    await pumpEventQueue();
    expect(program.sent.last, {
      "jsonrpc": "2.0",
      "method": "notifications/cancelled",
      "params": {"requestId": 7},
    });
    await transport.close();
  });

  test("closing ends the program by closing its input", () async {
    final program = _Program();
    final transport = StdioMcpTransport(() async => program, name: "local");
    final pending = expectLater(
      transport.send(_request(1)).toList(),
      throwsA(isA<McpConnectionError>()),
    );
    await pumpEventQueue();
    await transport.close();
    expect(program.inputClosed, isTrue);
    await pending;
  });

  test("a ping is answered, whatever id it carries", () async {
    final program = _Program();
    final transport = StdioMcpTransport(() async => program, name: "local");
    final answer = transport.send(_request(1)).toList();
    await pumpEventQueue();
    program.say({"jsonrpc": "2.0", "id": 1, "method": "ping"});
    await pumpEventQueue();
    expect(program.sent.last, {
      "jsonrpc": "2.0",
      "id": 1,
      "result": <String, Object?>{},
    });
    program.answer(1, {"ok": true});
    expect((await answer).single["result"], {"ok": true});

    final answered = program.sent.length;
    final closing = transport.close();
    program.say({"jsonrpc": "2.0", "id": 2, "method": "ping"});
    await closing;
    expect(program.sent, hasLength(answered));
  });

  test("a program started again begins its session again", () async {
    final programs = <_Program>[];
    final transport = StdioMcpTransport(() async {
      programs.add(_Program(legacy: true));
      return programs.last;
    }, name: "local");
    final session = await const Mcp2025Protocol().connect(transport, _client);
    await session.tools();
    await programs.single.closeInput();
    await pumpEventQueue();

    await Future.wait([session.tools(), session.tools()]);

    expect(programs, hasLength(2));
    expect(programs.last.sent.map((message) => message["method"]), [
      "initialize",
      "notifications/initialized",
      "tools/list",
      "tools/list",
    ]);
    await session.close();
  });

  for (final (how, onProbe, starts) in [
    ("refuses the probe is not started again", _Probed.refuses, 1),
    ("ends at the probe is started again", _Probed.ends, 2),
    ("breaks its input at the probe is started over", _Probed.breaks, 2),
    ("is upset by the probe is started over", _Probed.isUpset, 2),
  ]) {
    test("an older program that $how", () async {
      final programs = <_Program>[];
      final transport = StdioMcpTransport(() async {
        programs.add(_Program(legacy: true, onProbe: onProbe));
        return programs.last;
      }, name: "local");
      final (:session, worthBeginning: _) = await const McpNegotiator().connect(
        transport,
        _client,
      );

      expect(session.version, "2025-06-18");
      expect(await session.tools(), isEmpty);
      expect(programs, hasLength(starts));
      await session.close();
      expect(programs.every((program) => program.inputClosed), isTrue);
    });
  }

  test("a program that fails once started over says why itself", () async {
    final transport = StdioMcpTransport(
      () async => _Program(
        legacy: true,
        onProbe: _Probed.isUpset,
        failsWith: "API key missing",
      ),
      name: "local",
    );
    await expectLater(
      const McpNegotiator().connect(transport, _client),
      throwsA(
        isA<McpRpcError>().having((e) => e.reason, "reason", "API key missing"),
      ),
    );
  });

  test(
    "a program that ends at every start is started once a version",
    () async {
      var launched = 0;
      final transport = StdioMcpTransport(() async {
        launched++;
        final program = _Program();
        unawaited(program.closeInput());
        return program;
      }, name: "local");
      await expectLater(
        const McpNegotiator().connect(transport, _client),
        throwsA(isA<McpUnanswered>()),
      );
      expect(launched, 2);
    },
  );

  test(
    "a transport closed while a version is agreed on starts nothing",
    () async {
      var launched = 0;
      final started = Completer<void>();
      final transport = StdioMcpTransport(() async {
        launched++;
        started.complete();
        return _Program();
      }, name: "local");
      final connecting = const McpNegotiator().connect(transport, _client);
      final failed = expectLater(
        connecting,
        throwsA(isA<McpConnectionError>()),
      );
      await started.future;
      await transport.close();
      await failed;
      expect(launched, 1);
    },
  );
}
