import "calendar/calendar_integration.dart";
import "calendar/tasks_integration.dart";
import "clock/clock_integration.dart";
import "email/email_integration.dart";
import "files/external_files_integration.dart";
import "integration.dart";
import "location/location_integration.dart";
import "messages/message_history_integration.dart";
import "messages/messages_integration.dart";
import "music/music_integration.dart";

/// Every integration this build knows, whichever this device runs: what an
/// agent's editor offers and writes its list against, so a list saved on a
/// device without one still grants it where one runs. A sub-integration
/// follows its parent.
const List<IntegrationKind> integrationKinds = [
  locationKind,
  calendarKind,
  tasksKind,
  clockKind,
  musicKind,
  emailKind,
  messagesKind,
  messageHistoryKind,
  externalFilesKind,
];
