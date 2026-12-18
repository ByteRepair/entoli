import "dart:convert";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/integrations/health/health_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "builtin_fakes.dart";

/// A store holding [held] of whatever is asked, which records what was
/// asked of it and logged to it.
class _Health extends HealthIntegration {
  _Health({this.held = const []});

  final List<HealthSample> held;
  final totalsAsked = <HealthType>[];
  final logged = <(HealthType, HealthSample)>[];

  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<List<HealthSample>> samples(
    HealthType type,
    DateTime from,
    DateTime to, {
    required int limit,
  }) async => held.take(limit).toList();

  @override
  Future<List<HealthTotal>> dailyTotals(
    HealthType type,
    DateTime from,
    DateTime to,
  ) async {
    totalsAsked.add(type);
    return [HealthTotal(DateTime(2026, 12, 17), 8412)];
  }

  @override
  Future<void> log(HealthType type, HealthSample sample) async =>
      logged.add((type, sample));
}

Future<ToolResult> _result(
  _Health health,
  String tool,
  Map<String, Object?> arguments,
) async => (await BuiltinAgent(
  fs: const LocalFileSystem(),
  session: sessionOpening(IntegrationScope(healthKind.skill!)),
  client: FakeLlmClient([
    [fileCall(tool, arguments, id: "c1")],
    [saidOnly("done")],
  ]),
  shell: FakeShell((_) => ok("")),
  workspace: ".",
  projectWorkspace: ".",
  model: "fake-model",
  options: const BuiltinOptions(),
  approveMode: ApproveMode.ask,
  approve: (_) async => ApprovalResponse.allow,
  answer: (request) async => request.unanswered,
  integrations: [health],
).run(userMessage("hi")).toList()).whereType<ToolResultEvent>().single.result;

void main() {
  test("a total is read as one sum per day", () async {
    final health = _Health();
    final result = await _result(health, "health_read", {"type": "steps"});
    expect(health.totalsAsked, [HealthType.steps]);
    expect(jsonDecode(result.output), {
      "unit": "count",
      "days": [
        {"date": "2026-12-17", "total": 8412},
      ],
    });
  });

  test("measurements past the limit keep the newest and say so", () async {
    final start = DateTime(2026, 12, 1);
    final health = _Health(
      held: [
        for (var i = 0; i < 301; i++)
          HealthSample(
            start: start.add(Duration(minutes: i)),
            end: start.add(Duration(minutes: i)),
            value: 60.0 + i % 10,
          ),
      ],
    );
    final result = await _result(health, "health_read", {
      "type": "heart_rate",
      "from": "2026-12-01",
    });
    final answer = jsonDecode(result.output) as Map<String, dynamic>;
    final samples = answer["samples"] as List;
    expect(samples, hasLength(300));
    expect((samples.first as Map)["time"], startsWith("2026-12-01T00:01:00"));
    expect(answer["note"], contains("newest 300"));
  });

  test("blood pressure without its second number is not logged", () async {
    final health = _Health();
    final result = await _result(health, "health_log", {
      "type": "blood_pressure",
      "value": 120,
    });
    expect(result.returnCode, isNot(0));
    expect(health.logged, isEmpty);
  });

  test("a total logged with no times is the minute before now", () async {
    final health = _Health();
    final before = DateTime.now();
    await _result(health, "health_log", {"type": "water", "value": 0.5});
    final (type, sample) = health.logged.single;
    expect(type, HealthType.water);
    expect(sample.value, 0.5);
    expect(sample.end.difference(sample.start), const Duration(minutes: 1));
    expect(sample.end.isBefore(before), isFalse);
  });

  test("a workout is logged with its activity, energy and distance", () async {
    final health = _Health();
    final result = await _result(health, "health_log", {
      "type": "workouts",
      "activity": "running",
      "start": "2026-12-17T07:00",
      "end": "2026-12-17T07:45",
      "energy": 420,
      "distance": 5200,
    });
    expect(result.returnCode, 0);
    final (type, sample) = health.logged.single;
    expect(type, HealthType.workouts);
    expect(sample.label, "running");
    expect(sample.energy, 420);
    expect(sample.distance, 5200);
    expect(sample.end.difference(sample.start), const Duration(minutes: 45));
  });

  test("a workout with no activity is not logged", () async {
    final health = _Health();
    final result = await _result(health, "health_log", {
      "type": "workouts",
      "start": "2026-12-17T07:00",
      "end": "2026-12-17T08:00",
    });
    expect(result.returnCode, isNot(0));
    expect(health.logged, isEmpty);
  });
}
