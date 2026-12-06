import "package:entoli_core/agent/integrations/integration.dart";

import "../ical/ical_calendar.dart";
import "eds.dart";

/// The calendar on Linux: Evolution Data Server over D-Bus, the store GNOME
/// Calendar, Evolution and GNOME's online accounts share, with its task
/// lists as the tasks under it.
class EdsCalendar extends IcalCalendar with NeedsNoPermission {
  EdsCalendar([Eds? eds]) : this._(eds ?? Eds());

  EdsCalendar._(Eds super.store) : _eds = store;

  final Eds _eds;

  @override
  late final List<Integration> children = [EdsTasks(_eds)];

  @override
  Future<bool> available() => _eds.available();
}

/// Evolution's task lists, under the calendar.
class EdsTasks extends IcalTasks with NeedsNoPermission {
  EdsTasks(super.store);
}
