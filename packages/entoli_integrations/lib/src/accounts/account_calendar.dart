import "package:entoli_core/agent/integrations/integration.dart";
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
  String get description =>
      "Lets the agent read the events in your calendar account, and add, "
      "change or delete them once you approve, signing in over CalDAV.";

  @override
  List<IntegrationField> get fields => const [
    IntegrationField(
      CalDav.url,
      label: "Server",
      hint:
          "https://caldav.icloud.com, https://caldav.fastmail.com, or your "
          "Nextcloud's https://cloud.example.com/remote.php/dav.",
    ),
    IntegrationField(CalDav.user, label: "User name"),
    IntegrationField(
      CalDav.password,
      label: "Password",
      hint: "An app password where your provider asks for one, as iCloud does.",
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
