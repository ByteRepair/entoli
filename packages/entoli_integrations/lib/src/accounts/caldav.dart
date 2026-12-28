import "dart:convert";

import "package:collection/collection.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/settings/setting.dart"
    show SettingReach, StringCodec;
import "package:http/http.dart" as http;
import "package:xml/xml.dart";

import "../ical/ical.dart";
import "../ical/ical_calendar.dart";

const _dav = "DAV:";
const _caldav = "urn:ietf:params:xml:ns:caldav";

/// A CalDAV account's calendars and task lists (RFC 4791), found from the
/// address the user gave. A calendar resource holds one UID, its series and
/// every occurrence changed on its own, so changing or removing one occurrence
/// rewrites the whole resource, guarded by its ETag.
class CalDav implements IcalBooks {
  CalDav(this._settings, [http.Client? client])
    : _client = client ?? http.Client();

  static const url = Setting(
    "url",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );
  static const user = Setting(
    "user",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );
  static const password = Setting(
    "password",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );

  final SettingsDocument Function() _settings;
  final http.Client _client;

  /// The account's server, as the user typed it.
  String get server => _settings().read(url) ?? "";

  /// What was found, and with which settings: a change of them finds again.
  ({String key, Future<List<CalDavBook>> books})? _found;

  Future<List<CalDavBook>> _all() {
    final account = _Account(_settings(), _client);
    if (_found case (:final key, :final books) when key == account.key) {
      return books;
    }
    final books = account.discover();
    _found = (key: account.key, books: books);
    // A failed search is tried afresh next time.
    books.catchError((Object _) {
      if (identical(_found?.books, books)) _found = null;
      return const <CalDavBook>[];
    });
    return books;
  }

  @override
  Future<List<CalDavBook>> books(IcalKind kind) async => [
    for (final book in await _all())
      if (book.holds(kind)) book,
  ];

  @override
  Future<CalDavBook?> book(IcalKind kind, String uid) async =>
      (await books(kind)).firstWhereOrNull((b) => b.source.uid == uid);

  /// Signs in with [values] and finds the account's calendars.
  Future<void> check(SettingsDocument values) async {
    final books = await _Account(values, _client).discover();
    if (books.isEmpty) {
      throw StateError("The server lists no calendars for this account.");
    }
  }
}

/// One calendar collection on the server.
class CalDavBook implements IcalBook {
  CalDavBook._(
    this._account,
    this._url, {
    required String name,
    required this.writable,
    required this._components,
  }) : source = IcalSource(
         uid: _url.toString(),
         name: name,
         account: _account.label,
       );

  final _Account _account;
  final Uri _url;

  /// The component types it takes; empty where the server does not say.
  final Set<String> _components;

  @override
  final IcalSource source;

  @override
  final bool writable;

  bool holds(IcalKind kind) =>
      _components.isEmpty ||
      _components.contains(switch (kind) {
        IcalKind.calendar => "VEVENT",
        IcalKind.tasks => "VTODO",
      });

  @override
  Future<List<IcalComponent>> events(DateTime from, DateTime to) async => [
    for (final resource in await _query(
      '<c:comp-filter name="VEVENT"><c:time-range '
      'start="${utcStamp(from)}" end="${utcStamp(to)}"/></c:comp-filter>',
    ))
      ...resource.items,
  ];

  @override
  Future<List<IcalComponent>> todos() async => [
    for (final resource in await _query('<c:comp-filter name="VTODO"/>'))
      ...resource.items,
  ];

  @override
  Future<IcalComponent> object(String uid, String rid) async {
    final resource = await _resource(uid);
    final series = resource.series;
    final found = rid.isEmpty || series == null
        ? series
        : resource.occurrence(icalInstant(series.atRid(rid)));
    return found?.copy() ?? (throw StateError("no such occurrence"));
  }

  @override
  Future<String> create(IcalComponent component) async {
    _mustWrite();
    final uid = component["UID"]!.value;
    await _account.send(
      "PUT",
      _url.resolve("${Uri.encodeComponent(uid)}.ics"),
      body: _Resource.wrap([component]),
      type: "text/calendar",
      headers: const {"If-None-Match": "*"},
    );
    return uid;
  }

  @override
  Future<void> modify(
    IcalComponent component, {
    required bool occurrence,
  }) async {
    _mustWrite();
    final resource = await _resource(component["UID"]!.value);
    final old = occurrence
        ? resource.occurrence(_ridInstant(component["RECURRENCE-ID"]!))
        : resource.series;
    if (old == null) {
      resource.root.components.add(component);
    } else {
      resource.root.components[resource.root.components.indexOf(old)] =
          component;
    }
    await _put(resource);
  }

  @override
  Future<void> remove(
    String uid,
    String rid, {
    required bool occurrence,
  }) async {
    _mustWrite();
    final resource = await _resource(uid);
    if (!occurrence) {
      await _account.send(
        "DELETE",
        resource.url,
        headers: {"If-Match": ?resource.etag},
      );
      return;
    }
    final series = resource.series;
    if (series == null) throw StateError("the series is not on the server");
    final at = series.atRid(rid);
    if (resource.occurrence(icalInstant(at)) case final changed?) {
      resource.root.components.remove(changed);
    }
    series.properties.add(at.property("EXDATE"));
    await _put(resource);
  }

  Future<void> _put(_Resource resource) => _account.send(
    "PUT",
    resource.url,
    body: resource.root.text,
    type: "text/calendar",
    headers: {"If-Match": ?resource.etag},
  );

  /// The resource holding [uid], read afresh so its ETag is the server's.
  Future<_Resource> _resource(String uid) async {
    final text = uid.replaceAll("&", "&amp;").replaceAll("<", "&lt;");
    for (final type
        in _components.isEmpty ? {"VEVENT", "VTODO"} : _components) {
      final found = await _query(
        '<c:comp-filter name="$type"><c:prop-filter name="UID">'
        '<c:text-match collation="i;octet">$text</c:text-match>'
        "</c:prop-filter></c:comp-filter>",
      );
      // A text-match is a substring match: `review` finds `review-2` too.
      for (final resource in found) {
        if (resource.items.any((c) => c["UID"]?.value == uid)) return resource;
      }
    }
    throw ToolArgError("There is no event or task with the UID $uid.");
  }

  /// The resources a calendar-query [filter] inside the VCALENDAR matches.
  Future<List<_Resource>> _query(String filter) async {
    final response = await _account.send(
      "REPORT",
      _url,
      depth: 1,
      body:
          '<c:calendar-query xmlns:d="DAV:" xmlns:c="$_caldav">'
          "<d:prop><d:getetag/><c:calendar-data/></d:prop>"
          '<c:filter><c:comp-filter name="VCALENDAR">$filter</c:comp-filter>'
          "</c:filter></c:calendar-query>",
    );
    return [
      for (final (href, props) in _responses(response))
        if (props("calendar-data", _caldav)?.innerText case final data?
            when data.trim().isNotEmpty)
          _Resource(
            response.request!.url.resolve(href),
            props("getetag", _dav)?.innerText,
            IcalComponent.parseAll(data),
          ),
    ];
  }

  void _mustWrite() {
    if (!writable) throw StateError("“${source.name}” is read-only.");
  }
}

/// One calendar resource: a VCALENDAR holding one UID's series and the
/// occurrences changed on their own, with the ETag it was read at.
class _Resource {
  _Resource(this.url, this.etag, this.root);

  final Uri url;
  final String? etag;
  final IcalComponent root;

  Iterable<IcalComponent> get items =>
      root.components.where((c) => c.name == "VEVENT" || c.name == "VTODO");

  IcalComponent? get series =>
      items.firstWhereOrNull((c) => c["RECURRENCE-ID"] == null);

  /// The occurrence changed on its own that replaced the slot at [instant].
  IcalComponent? occurrence(DateTime instant) {
    return items.firstWhereOrNull(
      (c) => switch (c["RECURRENCE-ID"]) {
        final rid? => _ridInstant(rid) == instant,
        null => false,
      },
    );
  }

  static String wrap(List<IcalComponent> components) => (IcalComponent(
    "VCALENDAR",
    [IcalProperty("VERSION", "2.0"), IcalProperty("PRODID", "-//Entoli//EN")],
  )..components.addAll(components)).text;
}

DateTime _ridInstant(IcalProperty rid) => icalInstant(IcalTime.parse(rid));

extension on IcalComponent {
  /// The occurrence slot [rid] names, in this series' frame: a recurrence
  /// id is written as the series' start is.
  IcalTime atRid(String rid) {
    final start = IcalTime.parse(this["DTSTART"]!);
    return start.withWall(
      IcalTime.parse(IcalProperty("RECURRENCE-ID", rid)).wall,
    );
  }
}

/// Each `<response>` of a multistatus: its href, and a lookup of the
/// properties its successful propstats hold.
Iterable<(String, XmlElement? Function(String name, String ns))> _responses(
  http.Response response,
) sync* {
  final document = XmlDocument.parse(utf8.decode(response.bodyBytes));
  for (final r in document.findAllElements("response", namespace: _dav)) {
    final href = r.getElement("href", namespace: _dav)?.innerText.trim();
    if (href == null) continue;
    final props = [
      for (final propstat in r.findElements("propstat", namespace: _dav))
        if (propstat
                .getElement("status", namespace: _dav)
                ?.innerText
                .contains(" 200") ??
            true)
          ?propstat.getElement("prop", namespace: _dav),
    ];
    yield (
      href,
      (name, ns) => props
          .map((p) => p.getElement(name, namespace: ns))
          .firstWhereOrNull((e) => e != null),
    );
  }
}

/// The address, user and password one search or request goes with.
class _Account {
  _Account(SettingsDocument values, this._client)
    : _base = Uri.tryParse(values.read(CalDav.url) ?? ""),
      _user = values.read(CalDav.user) ?? "",
      _password = values.read(CalDav.password) ?? "";

  final Uri? _base;
  final String _user;
  final String _password;
  final http.Client _client;

  String get key => "$_base\u0000$_user\u0000$_password";

  String get label => _user.isEmpty ? (_base?.host ?? "") : _user;

  Future<List<CalDavBook>> discover() async {
    var start = _base;
    if (start == null || !start.hasScheme || start.host.isEmpty) {
      throw StateError("The server address is not a web address.");
    }
    if (start.scheme != "https") {
      throw StateError(
        "The server address must start with https://, so the password "
        "does not cross unencrypted.",
      );
    }
    final bare = start.path.isEmpty || start.path == "/";
    Uri? principal;
    try {
      principal = await _href(start, "current-user-principal", _dav);
    } on _Refused {
      rethrow;
    } catch (_) {
      // A bare host that answers nothing useful at its root still has the
      // well-known address, which the next request asks.
      if (!bare) rethrow;
    }
    if (principal == null && bare) {
      start = start.resolve("/.well-known/caldav");
      principal = await _href(start, "current-user-principal", _dav);
    }
    final home = principal == null
        ? null
        : await _href(principal, "calendar-home-set", _caldav);
    final listing = await send(
      "PROPFIND",
      home ?? start,
      depth: 1,
      body:
          '<d:propfind xmlns:d="DAV:" xmlns:c="$_caldav"><d:prop>'
          "<d:resourcetype/><d:displayname/><c:supported-calendar-component-set/>"
          "<d:current-user-privilege-set/></d:prop></d:propfind>",
    );
    return [
      for (final (href, props) in _responses(listing))
        if (props(
              "resourcetype",
              _dav,
            )?.getElement("calendar", namespace: _caldav) !=
            null)
          CalDavBook._(
            this,
            listing.request!.url.resolve(href),
            name:
                props("displayname", _dav)?.innerText.trim().nonEmpty ??
                Uri.decodeComponent(
                  href
                      .split("/")
                      .lastWhere((s) => s.isNotEmpty, orElse: () => href),
                ),
            writable: switch (props("current-user-privilege-set", _dav)) {
              null => true,
              final privileges =>
                privileges
                    .findAllElements("privilege", namespace: _dav)
                    .expand((p) => p.childElements)
                    .any(
                      (e) => const {
                        "all",
                        "write",
                        "write-content",
                        "bind",
                      }.contains(e.name.local),
                    ),
            },
            components: {
              for (final comp
                  in props(
                        "supported-calendar-component-set",
                        _caldav,
                      )?.findElements("comp", namespace: _caldav) ??
                      const <XmlElement>[])
                ?comp.getAttribute("name")?.toUpperCase(),
            },
          ),
    ];
  }

  /// The href [url]'s [name] property holds, or null where it holds none.
  Future<Uri?> _href(Uri url, String name, String ns) async {
    final http.Response response;
    try {
      response = await send(
        "PROPFIND",
        url,
        body:
            '<d:propfind xmlns:d="DAV:" xmlns:c="$_caldav">'
            '<d:prop><${ns == _dav ? "d" : "c"}:$name/></d:prop></d:propfind>',
      );
    } on _NotFound {
      return null;
    }
    for (final (_, props) in _responses(response)) {
      final href = props(name, ns)?.getElement("href", namespace: _dav);
      if (href != null) {
        return response.request!.url.resolve(href.innerText.trim());
      }
    }
    return null;
  }

  /// One request, following redirects (which `package:http` does only for
  /// GET), and refusing an answer that is not a success.
  Future<http.Response> send(
    String method,
    Uri url, {
    String? body,
    String type = "application/xml",
    int depth = 0,
    Map<String, String> headers = const {},
  }) async {
    var at = url;
    for (var hops = 0; hops < 5; hops++) {
      final request = http.Request(method, at)
        ..followRedirects = false
        ..headers.addAll({
          "Authorization":
              "Basic ${base64.encode(utf8.encode("$_user:$_password"))}",
          "Depth": "$depth",
          ...headers,
        });
      if (body != null) {
        request
          ..headers["Content-Type"] = "$type; charset=utf-8"
          ..bodyBytes = utf8.encode(body);
      }
      // The request is set here rather than trusted from the client:
      // hrefs in the answer resolve against where it came from.
      final streamed = await _client.send(request);
      final response = http.Response.bytes(
        await streamed.stream.toBytes(),
        streamed.statusCode,
        headers: streamed.headers,
        request: request,
      );
      if (response.statusCode ~/ 100 == 3) {
        final location = response.headers["location"];
        if (location == null) {
          throw StateError("The server redirected without saying where.");
        }
        at = at.resolve(location);
        if (at.scheme != "https") {
          throw StateError("The server redirected away from https.");
        }
        continue;
      }
      return switch (response.statusCode) {
        >= 200 && < 300 => response,
        401 => throw const _Refused(),
        403 => throw StateError(
          "The server does not let this account in at $at.",
        ),
        404 => throw const _NotFound(),
        412 => throw StateError(
          "It changed on the server since it was read. Read it again.",
        ),
        final status => throw StateError("The server answered $status."),
      };
    }
    throw StateError("The server redirected too often.");
  }
}

class _Refused implements Exception {
  const _Refused();

  @override
  String toString() => "The server refused the user name or password.";
}

class _NotFound implements Exception {
  const _NotFound();

  @override
  String toString() => "The server has nothing at that address.";
}

extension on String {
  String? get nonEmpty => isEmpty ? null : this;
}
