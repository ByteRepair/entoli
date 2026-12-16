import "dart:convert";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/tool_answer.dart";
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

/// A calendar that takes a save and then [holds] something else, or cannot
/// be read again where that is null.
class _Reverts extends _Calendar {
  _Reverts(this.holds);

  final CalendarEvent? holds;

  @override
  bool get syncsLater => true;

  @override
  Future<CalendarEvent> event(String id) async =>
      updates.isEmpty ? _event : holds ?? (throw StateError("gone"));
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
  Map<String, Object?> arguments, {
  PermissionClassifier? classifier,
}) => BuiltinAgent(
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
  approveMode: classifier == null ? ApproveMode.ask : ApproveMode.auto,
  classifier: classifier,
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

  group("a saved event", () {
    test("is answered with what the calendar holds", () async {
      final result = await _result(
        _Reverts(_party(null)),
        "calendar_save_event",
        {"id": "e1", "title": "Dinner"},
      );
      expect(result.output, contains('"title":"Party"'));
      expect(
        result.notes,
        contains(contains("did not keep the change to: title")),
      );
    });

    test("that kept the change is not said to have lost it", () async {
      final result =
          await _result(_Reverts(_party(null)), "calendar_save_event", {
            "id": "e1",
            "title": "Party",
            "start": DateTime(2026, 12, 16, 17).toUtc().toIso8601String(),
            "all_day": false,
          });
      expect(result.notes, isNot(contains(contains("did not keep"))));
      expect(result.notes, contains(contains("syncs after this")));
    });

    test("that cannot be read back is not reported as failed", () async {
      final result = await _result(_Reverts(null), "calendar_save_event", {
        "id": "e1",
        "title": "Dinner",
      });
      expect(result.returnCode, 0);
      expect(result.notes, contains(contains("could not be read back")));
    });
  });

  test("the classifier is told which event an id names", () async {
    final classifier = FakeClassifier();
    await _call(_Invited(), "calendar_save_event", {
      "id": "e2",
      "title": "Not attending",
    }, classifier: classifier).drain<void>();
    final judged = jsonDecode(classifier.classified.single.args) as Map;
    expect(judged["untrusted_description"], contains("“Party”"));
    expect(judged["arguments"], {"id": "e2", "title": "Not attending"});
  });

  test("other people's text is marked untrusted, beside the data", () async {
    final result = await _result(_Calendar(), "calendar_events", {});
    expect(result.notes, [ToolAnswer.untrusted]);
    expect(result.output, isNot(contains("untrusted")));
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
