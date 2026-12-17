import "package:entoli_app/app/prompts/agent_tools.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/integrations/clock/clock_integration.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "../../harness.dart";
import "builtin_fakes.dart";

const _granted = IntegrationAccess.granted;

/// An integration whose permission, and whether the device has it, a test
/// sets; [asked] is the order the system was asked in, shared by a tree.
class _Switch extends Integration {
  _Switch(
    this.kind,
    this.asked, {
    this.now = IntegrationAccess.notAsked,
    this.answers = _granted,
    this.children = const [],
  });

  @override
  final IntegrationKind kind;
  @override
  final List<Integration> children;
  final List<String> asked;
  IntegrationAccess now;
  IntegrationAccess answers;
  bool present = true;

  @override
  Future<bool> available() async => present;

  @override
  Future<IntegrationAccess> access() async => now;

  @override
  Future<IntegrationAccess> requestAccess() async {
    asked.add(kind.id);
    return now = answers;
  }

  @override
  Future<void> openSystemSettings() async {}

  @override
  List<AgentTool> tools(ToolOffer offer) => const [];
}

/// Messages with its history under it, as the Mac has them.
({_Switch messages, _Switch history, List<String> asked}) _tree({
  IntegrationAccess messages = IntegrationAccess.notAsked,
  IntegrationAccess history = IntegrationAccess.notAsked,
  IntegrationAccess messagesAnswers = _granted,
}) {
  final asked = <String>[];
  final child = _Switch(messageHistoryKind, asked, now: history);
  final parent = _Switch(
    messagesKind,
    asked,
    now: messages,
    answers: messagesAnswers,
    children: [child],
  );
  return (messages: parent, history: child, asked: asked);
}

Future<Map<Integration, IntegrationState>> _states(
  DeviceIntegrations device,
) async => {
  for (final state in await device.states()) state.integration: state,
};

class _History extends MessageHistoryIntegration {
  @override
  Future<IntegrationAccess> access() async => _granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<List<ChatMessage>> messages(MessageQuery query) async => const [];
}

/// A clock that keeps what it was asked to set, and lists it.
class _Clock extends ClockIntegration implements ListsAlarms {
  final set = <ClockAlarm>[];

  @override
  Future<IntegrationAccess> access() async => _granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<ClockAlarm?> setAlarm(
    int hour,
    int minute, {
    String? label,
    Set<Weekday> days = const {},
  }) async {
    final alarm = ClockAlarm(
      id: "a${set.length}",
      timer: false,
      hour: hour,
      minute: minute,
      label: label,
      days: days,
    );
    set.add(alarm);
    return alarm;
  }

  @override
  Future<ClockAlarm?> setTimer(Duration duration, {String? label}) =>
      throw UnimplementedError();

  @override
  Future<List<ClockAlarm>> alarms() async => set;

  @override
  Future<void> cancel(String id) => throw UnimplementedError();
}

AgentDefinition _agentWith(String tools) => AgentDefinition.of(
  PromptDocument.parse(
    CompletionKind.agent,
    "someone",
    "---\ntools: $tools\n---\nB",
  ),
);

void main() {
  group("a sub-integration", () {
    test("is live only while its parent is", () async {
      final (:messages, :history, asked: _) = _tree(
        messages: _granted,
        history: _granted,
      );
      final device = DeviceIntegrations(tempConfig(), [messages]);
      await device.switchOn(history);
      expect((await _states(device))[history]!.live, isTrue);

      await device.switchOff(messages);
      final after = (await _states(device))[history]!;
      expect(after.live, isFalse);
      expect(after.switched, isTrue, reason: "it keeps its own switch");
    });

    test("switched on, switches its parent on first", () async {
      final (:messages, :history, :asked) = _tree();
      final device = DeviceIntegrations(tempConfig(), [messages]);
      final answer = await device.switchOn(history);
      expect(answer.granted, isTrue);
      expect(answer.switched, [messages, history]);
      expect(asked, ["messages", "message-history"]);
    });

    test("stops at a parent's refusal, and names the parent", () async {
      final (:messages, :history, :asked) = _tree(
        messagesAnswers: IntegrationAccess.denied,
      );
      final device = DeviceIntegrations(tempConfig(), [messages]);
      final answer = await device.switchOn(history);
      expect(answer.integration, messages);
      expect(answer.access, IntegrationAccess.denied);
      expect(answer.switched, isEmpty);
      expect(asked, ["messages"], reason: "the child is never asked");
      expect((await _states(device)).values.where((s) => s.switched), isEmpty);
    });

    test("cannot be switched under a parent that cannot be", () async {
      final (:messages, :history, asked: _) = _tree(
        messages: IntegrationAccess.restricted,
      );
      final device = DeviceIntegrations(tempConfig(), [messages]);
      expect((await _states(device))[history]!.switchable, isFalse);
    });

    test(
      "is not listed, nor its parent, where the device lacks the parent",
      () async {
        final (:messages, history: _, asked: _) = _tree();
        messages.present = false;
        final device = DeviceIntegrations(tempConfig(), [messages]);
        expect(await device.states(), isEmpty);
      },
    );

    test("is handed to an agent whose list grants it and its parent", () {
      Set<String> offered(String tools) => {
        for (final tool in offeredTools(
          ToolOffer(
            integrations: [_History()],
            loadedSkills: {?messagesKind.skill},
            agent: _agentWith(tools),
          ),
        ))
          tool.name,
      };
      expect(
        offered("read, message-history"),
        isNot(contains("messages_history")),
      );
      expect(
        offered("read, messages, message-history"),
        contains("messages_history"),
      );
    });

    test("is granted in the agent editor only with its parent", () {
      final picks = AgentToolPicks(AgentDefinition.blank)
        ..grant(messagesKind, false);
      expect(picks.grants(messageHistoryKind), isFalse);
      picks.grant(messagesKind, true);
      expect(picks.grants(messageHistoryKind), isTrue);
    });
  });

  group("an integration's tool", () {
    final finish = saidOnly("done");
    final approvals = <ToolApproval>[];
    setUp(approvals.clear);

    Future<List<AgentEvent>> run(
      _Clock clock,
      String tool,
      Map<String, Object?> arguments, {
      ApprovalResponse answer = ApprovalResponse.allow,
    }) => BuiltinAgent(
      fs: const LocalFileSystem(),
      session: sessionOpening(IntegrationScope(clockKind.skill!)),
      client: FakeLlmClient([
        [fileCall(tool, arguments, id: "c1")],
        [finish],
      ]),
      shell: FakeShell((_) => ok("")),
      workspace: ".",
      projectWorkspace: ".",
      model: "fake-model",
      options: const BuiltinOptions(),
      approveMode: ApproveMode.ask,
      approve: (approval) async {
        approvals.add(approval);
        return answer;
      },
      answer: (request) async => request.unanswered,
      integrations: [clock],
    ).run(userMessage("hi")).toList();

    ToolResult resultOf(List<AgentEvent> events) =>
        events.whereType<ToolResultEvent>().single.result;

    test("that changes something asks first, saying what it will do", () async {
      final clock = _Clock();
      final events = await run(clock, "clock_set_alarm", {
        "time": "7:30",
        "label": "Wake",
        "repeats": ["monday"],
      });
      expect(
        approvals.single.argumentsText,
        "Alarm “Wake” at 7:30 AM on monday",
      );
      expect(resultOf(events).returnCode, 0);
      expect(clock.set.single.hour, 7);
      expect(clock.set.single.days, {Weekday.monday});
    });

    test("refused, changes nothing", () async {
      final clock = _Clock();
      final events = await run(clock, "clock_set_alarm", {
        "time": "07:30",
      }, answer: ApprovalResponse.deny);
      expect(approvals, hasLength(1));
      expect(resultOf(events).returnCode, isNot(0));
      expect(clock.set, isEmpty);
    });

    test("that only reads runs unasked", () async {
      final clock = _Clock();
      await clock.setAlarm(6, 0);
      final events = await run(clock, "clock_alarms", {});
      expect(approvals, isEmpty);
      expect(resultOf(events).output, contains('"time":"06:00"'));
    });

    test("refuses what it cannot read without asking", () async {
      final clock = _Clock();
      final events = await run(clock, "clock_set_alarm", {"time": "half 7"});
      expect(approvals, isEmpty);
      expect(resultOf(events).returnCode, isNot(0));
      expect(clock.set, isEmpty);
    });
  });
}
