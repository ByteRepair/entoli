import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_integrations/src/accounts/account_calendar.dart";
import "package:entoli_integrations/src/accounts/caldav.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

/// A CalDAV server with one account: its principal, its home, a writable
/// work calendar holding one weekly series whose second occurrence moved,
/// and a read-only task list. What is written is kept in [written].
class _Server {
  final written = <http.Request>[];

  static const _multistatus =
      '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" '
      'xmlns:c="urn:ietf:params:xml:ns:caldav">';

  static String _ok(String href, String props) =>
      "<d:response><d:href>$href</d:href><d:propstat><d:prop>$props"
      "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>"
      "</d:response>";

  // Weekly from Monday 7 December 2026 at 09:00 UTC, three times; the 14th
  // moved to Tuesday the 15th.
  static const _review =
      "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"
      "BEGIN:VEVENT\r\nUID:review\r\nSUMMARY:Review\r\n"
      "DTSTART:20261207T090000Z\r\nDTEND:20261207T100000Z\r\n"
      "RRULE:FREQ=WEEKLY;COUNT=3\r\nEND:VEVENT\r\n"
      "BEGIN:VEVENT\r\nUID:review\r\nSUMMARY:Review, moved\r\n"
      "RECURRENCE-ID:20261214T090000Z\r\n"
      "DTSTART:20261215T090000Z\r\nDTEND:20261215T100000Z\r\nEND:VEVENT\r\n"
      "END:VCALENDAR\r\n";

  late final client = MockClient((request) async {
    final path = request.url.path;
    final body = request.body;
    http.Response multistatus(String responses) =>
        http.Response("$_multistatus$responses</d:multistatus>", 207);
    switch ((request.method, path)) {
      case ("PROPFIND", "/") when body.contains("current-user-principal"):
        return multistatus(
          _ok(
            "/",
            "<d:current-user-principal><d:href>/principals/me/"
                "</d:href></d:current-user-principal>",
          ),
        );
      case ("PROPFIND", "/principals/me/"):
        return multistatus(
          _ok(
            "/principals/me/",
            "<c:calendar-home-set><d:href>"
                "/calendars/me/</d:href></c:calendar-home-set>",
          ),
        );
      case ("PROPFIND", "/calendars/me/"):
        return multistatus(
          _ok(
                "/calendars/me/",
                "<d:resourcetype><d:collection/>"
                    "</d:resourcetype>",
              ) +
              _ok(
                "/calendars/me/work/",
                "<d:resourcetype><d:collection/>"
                    "<c:calendar/></d:resourcetype><d:displayname>Work"
                    "</d:displayname><c:supported-calendar-component-set>"
                    '<c:comp name="VEVENT"/></c:supported-calendar-component-set>'
                    "<d:current-user-privilege-set><d:privilege><d:read/>"
                    "</d:privilege><d:privilege><d:write/></d:privilege>"
                    "</d:current-user-privilege-set>",
              ) +
              _ok(
                "/calendars/me/todo/",
                "<d:resourcetype><d:collection/>"
                    "<c:calendar/></d:resourcetype><d:displayname>Errands"
                    "</d:displayname><c:supported-calendar-component-set>"
                    '<c:comp name="VTODO"/></c:supported-calendar-component-set>'
                    "<d:current-user-privilege-set><d:privilege><d:read/>"
                    "</d:privilege></d:current-user-privilege-set>",
              ),
        );
      case ("REPORT", "/calendars/me/work/"):
        return multistatus(
          _ok(
            "/calendars/me/work/review.ics",
            '<d:getetag>"e1"</d:getetag><c:calendar-data>$_review'
                "</c:calendar-data>",
          ),
        );
      case ("PUT" || "DELETE", _):
        written.add(request);
        return http.Response("", 204);
    }
    return http.Response("", 404);
  });
}

AccountCalendar _calendar(_Server server, {String url = "https://dav.test/"}) =>
    AccountCalendar(client: server.client)
      ..settings = (SettingsDocument(root: true)
        ..set(CalDav.url, url)
        ..set(CalDav.user, "me")
        ..set(CalDav.password, "secret"));

DateTime _utc(int d, [int h = 0]) => DateTime.utc(2026, 12, d, h);

void main() {
  test(
    "finds the account's calendars and task lists from its address",
    () async {
      final calendar = _calendar(_Server());
      expect(
        [for (final c in await calendar.calendars()) (c.title, c.writable)],
        [("Work", true)],
      );
      final tasks = calendar.children.single as AccountTasks;
      expect(
        [for (final l in await tasks.lists()) (l.title, l.writable)],
        [("Errands", false)],
      );
    },
  );

  test(
    "lists a series' occurrences, the one changed on the server among them",
    () async {
      final events = await _calendar(
        _Server(),
      ).events(_utc(6).toLocal(), _utc(29).toLocal());
      expect(
        [for (final e in events) (e.title, e.start.toUtc())]
          ..sort((a, b) => a.$2.compareTo(b.$2)),
        [
          ("Review", _utc(7, 9)),
          ("Review, moved", _utc(15, 9)),
          ("Review", _utc(21, 9)),
        ],
      );
    },
  );

  test(
    "removing one occurrence rewrites its resource at the ETag it was read",
    () async {
      final server = _Server();
      final calendar = _calendar(server);
      final events = await calendar.events(
        _utc(20).toLocal(),
        _utc(22).toLocal(),
      );
      await calendar.delete(events.single.id, EventSpan.occurrence);

      final put = server.written.single;
      expect(put.method, "PUT");
      expect(put.url.path, "/calendars/me/work/review.ics");
      expect(put.headers["If-Match"], '"e1"');
      expect(put.body, contains("EXDATE:20261221T090000Z"));
      expect(put.body, contains("Review, moved"), reason: "the move is kept");
    },
  );

  test("will not send the password to an address that is not https", () async {
    final calendar = _calendar(_Server());
    await expectLater(
      calendar.checkSettings(
        SettingsDocument(root: true)
          ..set(CalDav.url, "http://dav.test/")
          ..set(CalDav.user, "me")
          ..set(CalDav.password, "secret"),
      ),
      throwsA(isA<StateError>()),
    );
  });
}
