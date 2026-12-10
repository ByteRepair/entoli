import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:http/http.dart" as http;

import "../ical/ical_calendar.dart";
import "caldav.dart";

/// The calendar where the device has none to reach (Windows): the user's
/// account itself, over CalDAV, with its task lists as the tasks under it.
class AccountCalendar extends IcalCalendar with NeedsSettings {
  factory AccountCalendar({http.Client? client}) {
    late final AccountCalendar calendar;
    return calendar = AccountCalendar._(
      CalDav(() => calendar.settings, client),
    );
  }

  AccountCalendar._(CalDav super.store) : _dav = store;

  final CalDav _dav;

  @override
  Phrase get description => CatalogPhrase.calendarAccount;

  @override
  List<IntegrationField> get fields => const [
    IntegrationField(
      CalDav.url,
      label: CatalogPhrase.server,
      hint: CatalogPhrase.caldavServerHint,
    ),
    IntegrationField(CalDav.user, label: CatalogPhrase.userName),
    IntegrationField(
      CalDav.password,
      label: CatalogPhrase.password,
      hint: CatalogPhrase.caldavPasswordHint,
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
class AccountTasks extends IcalTasks with NeedsNoPermission {
  AccountTasks(super.store);
}
