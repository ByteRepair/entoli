import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";

import "android_calendar.g.dart";

/// The calendar from Android's `CalendarContract`. Android keeps no tasks,
/// so it has no sub-integration.
class AndroidCalendar extends CalendarIntegration
    implements AnswersInvitations {
  final _api = AndroidCalendarApi();

  @override
  bool get syncsLater => true;

  @override
  Future<IntegrationAccess> access() async => _access(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      _access(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<List<Calendar>> calendars() async => [
    for (final c in await _api.calendars())
      Calendar(
        id: c.id,
        title: c.title,
        account: c.account,
        writable: c.writable,
      ),
  ];

  @override
  Future<List<CalendarEvent>> events(DateTime from, DateTime to) async => [
    for (final event in await _api.events(
      from.millisecondsSinceEpoch,
      to.millisecondsSinceEpoch,
    ))
      _event(event),
  ];

  @override
  Future<CalendarEvent> event(String id) async => _event(await _api.event(id));

  @override
  Future<CalendarEvent> create(EventFields fields) async =>
      _event(await _api.create(_fields(fields)));

  @override
  Future<CalendarEvent> update(
    String id,
    EventFields fields,
    EventSpan span,
  ) async =>
      _event(await _api.update(id, _fields(fields), span == EventSpan.series));

  @override
  Future<CalendarEvent> respond(
    String id,
    InvitationResponse response,
    EventSpan span,
  ) async => _event(
    await _api.respond(
      id,
      AndroidInvitation.values.byName(response.name),
      span == EventSpan.series,
    ),
  );

  @override
  Future<void> delete(String id, EventSpan span) =>
      _api.delete(id, span == EventSpan.series);

  static CalendarEvent _event(AndroidEvent e) => CalendarEvent(
    id: e.id,
    calendarId: e.calendarId,
    title: e.title,
    start: DateTime.fromMillisecondsSinceEpoch(e.startMs),
    end: DateTime.fromMillisecondsSinceEpoch(e.endMs),
    allDay: e.allDay,
    location: e.location,
    notes: e.notes,
    repeats: e.repeats,
    invitation: switch (e.invitation) {
      final answer? => InvitationResponse.values.byName(answer.name),
      null => null,
    },
  );

  static AndroidEventFields _fields(EventFields f) => AndroidEventFields(
    calendarId: f.calendarId,
    title: f.title,
    startMs: f.start?.millisecondsSinceEpoch,
    endMs: f.end?.millisecondsSinceEpoch,
    allDay: f.allDay,
    location: f.location,
    notes: f.notes,
    alertMinutes: f.alertMinutes,
  );

  static IntegrationAccess _access(AndroidCalendarAccess access) =>
      switch (access) {
        AndroidCalendarAccess.granted => IntegrationAccess.granted,
        AndroidCalendarAccess.notAsked => IntegrationAccess.notAsked,
        AndroidCalendarAccess.denied => IntegrationAccess.denied,
      };
}
