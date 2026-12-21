import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:http/http.dart" as http;

import "../ical/ical_calendar.dart";
import "caldav.dart";

/// The calendar where the device has none to reach (Windows): the user's
/// account itself, over CalDAV, with its task lists as the tasks under it.
class AccountCalendar extends IcalCalendar with NeedsSettings, _OnServer {
  factory AccountCalendar({http.Client? client}) {
    late final AccountCalendar calendar;
    return calendar = AccountCalendar._(
      CalDav(() => calendar.settings, client),
    );
  }

  AccountCalendar._(CalDav super.store) : _dav = store;

  @override
  final CalDav _dav;

  @override
  Phrase get description => Phrase((tr) => tr.catalog.calendarAccount);

  @override
  List<IntegrationField> get fields => [
    IntegrationField(
      CalDav.url,
      label: Phrase((tr) => tr.catalog.server),
      hint: Phrase((tr) => tr.catalog.caldavServerHint),
    ),
    IntegrationField(CalDav.user, label: Phrase((tr) => tr.catalog.userName)),
    IntegrationField(
      CalDav.password,
      label: Phrase((tr) => tr.catalog.password),
      hint: Phrase((tr) => tr.catalog.caldavPasswordHint),
      secret: true,
    ),
  ];

  @override
  late final List<Integration> children = [AccountTasks(_dav)];

  @override
  Future<void> checkSettings(SettingsDocument values) => _dav.check(values);
}

/// The task lists of the calendar account, under it. iCloud keeps its
/// reminders out of CalDAV, so there it finds none.
class AccountTasks extends IcalTasks with NeedsNoPermission, _OnServer {
  AccountTasks(CalDav super.store) : _dav = store;

  @override
  final CalDav _dav;
}

/// An integration over the account's CalDAV server, which its failures name.
mixin _OnServer on Integration {
  CalDav get _dav;

  @override
  String get errorSource => "${super.errorSource} ${_dav.server}";
}
