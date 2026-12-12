import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/cards/agenda.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "builtin_fakes.dart";

/// One all-day event, the 7th to the 9th of December, and the fields each
/// change asked for.
class _Calendar extends CalendarIntegration {
  final updates = <EventFields>[];

  final _event = CalendarEvent(
    id: "e1",
    calendarId: "c1",
    title: "Conference",
    start: DateTime(2026, 12, 7),
    end: DateTime(2026, 12, 10),
    allDay: true,
  );

  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<List<Calendar>> calendars() async => const [];

  @override
  Future<List<CalendarEvent>> events(DateTime from, DateTime to) async => [
    _event,
  ];

  @override
  Future<CalendarEvent> event(String id) async => _event;

  @override
  Future<CalendarEvent> create(EventFields fields) =>
      throw UnimplementedError();

  @override
  Future<CalendarEvent> update(
    String id,
    EventFields fields,
    EventSpan span,
  ) async {
    updates.add(fields);
    return _event;
  }

  @override
  Future<void> delete(String id, EventSpan span) => throw UnimplementedError();
}

Future<void> _save(_Calendar calendar, Map<String, Object?> arguments) =>
    _call(calendar, "calendar_save_event", arguments).drain<void>();

Stream<AgentEvent> _call(
  _Calendar calendar,
  String tool,
  Map<String, Object?> arguments,
) => BuiltinAgent(
  fs: const LocalFileSystem(),
  session: BuiltinSession(),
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
  integrations: [calendar],
).run(userMessage("hi"));

void main() {
  group("an all-day event's end, given as its last day,", () {
    test("is kept to the midnight after it when it is changed", () async {
      final calendar = _Calendar();
      await _save(calendar, {"id": "e1", "end": "2026-12-11"});
      expect(calendar.updates.single.end, DateTime(2026, 12, 12));
    });

    test("is read the same where the change says it is all-day", () async {
      final calendar = _Calendar();
      await _save(calendar, {"id": "e1", "end": "2026-12-11", "all_day": true});
      expect(calendar.updates.single.end, DateTime(2026, 12, 12));
    });

    test("is left as given when the event becomes timed", () async {
      final calendar = _Calendar();
      await _save(calendar, {
        "id": "e1",
        "start": "2026-12-11T09:00",
        "end": "2026-12-11T10:00",
        "all_day": false,
      });
      expect(calendar.updates.single.end, DateTime(2026, 12, 11, 10));
    });
  });

  test("a read of the calendar shows its events as an agenda", () async {
    final events = await _call(_Calendar(), "calendar_events", {}).toList();

    final result = events.whereType<ToolResultEvent>().single.result;
    final agenda = Agenda.from(result.card!)!;
    expect(agenda.events.single.title, "Conference");
    expect(agenda.events.single.allDay, isTrue);
    expect(result.output, isNot(contains("entoli.agenda")));
  });
}
