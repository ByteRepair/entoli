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

/// A calendar an app can answer in, holding one invitation.
class _Invited extends _Calendar implements AnswersInvitations {
  _Invited({this.invitation = InvitationResponse.unanswered});

  final InvitationResponse? invitation;
  final answers = <(String, InvitationResponse, EventSpan)>[];

  @override
  Future<CalendarEvent> event(String id) async => _party(invitation);

  @override
  Future<CalendarEvent> respond(
    String id,
    InvitationResponse response,
    EventSpan span,
  ) async {
    answers.add((id, response, span));
    return _party(response);
  }
}

/// A calendar only the user can answer in, who leaves the invitation [left].
class _Shown extends _Calendar implements ShowsInvitations {
  _Shown(this.left);

  final CalendarEvent? left;

  @override
  Future<CalendarEvent?> showInvitation(String id) async => left;
}

CalendarEvent _party(InvitationResponse? invitation) => CalendarEvent(
  id: "e2",
  calendarId: "c1",
  title: "Party",
  start: DateTime(2026, 12, 16, 17),
  end: DateTime(2026, 12, 16, 19),
  allDay: false,
  invitation: invitation,
);

Future<ToolResult> _result(
  _Calendar calendar,
  String tool,
  Map<String, Object?> arguments,
) async => (await _call(
  calendar,
  tool,
  arguments,
).toList()).whereType<ToolResultEvent>().single.result;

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

  group("an invitation", () {
    test("is declined through the calendar, its title untouched", () async {
      final calendar = _Invited();
      final result = await _result(calendar, "calendar_respond", {
        "id": "e2",
        "response": "declined",
      });
      expect(calendar.answers, [
        ("e2", InvitationResponse.declined, EventSpan.occurrence),
      ]);
      expect(calendar.updates, isEmpty);
      expect(result.output, contains('"invitation":"declined"'));
    });

    test("is not answered where nobody invited the user", () async {
      final calendar = _Invited(invitation: null);
      final result = await _result(calendar, "calendar_respond", {
        "id": "e2",
        "response": "declined",
      });
      expect(calendar.answers, isEmpty);
      expect(result.returnCode, isNot(0));
    });

    test("the user closed unanswered is said to be", () async {
      final result = await _result(
        _Shown(_party(InvitationResponse.unanswered)),
        "calendar_open_invitation",
        {"id": "e2"},
      );
      expect(result.output, contains('"invitation":"unanswered"'));
    });

    test("gone from the calendar may have been declined", () async {
      final result = await _result(_Shown(null), "calendar_open_invitation", {
        "id": "e2",
      });
      expect(result.output, contains("declined it or deleted it"));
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
