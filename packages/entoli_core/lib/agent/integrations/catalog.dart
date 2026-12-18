import "../../model/l10n/translation.dart";
import "../../model/models.dart" show IntegrationRequestPart;
import "calendar/calendar_integration.dart";
import "calendar/tasks_integration.dart";
import "clock/clock_integration.dart";
import "email/email_integration.dart";
import "files/external_files_integration.dart";
import "health/health_integration.dart";
import "integration.dart";
import "location/location_integration.dart";
import "messages/message_history_integration.dart";
import "messages/messages_integration.dart";
import "music/music_integration.dart";

/// Every integration this build knows, whichever this device runs: what an
/// agent's editor offers and writes its list against, so a list saved on a
/// device without one still grants it where one runs. A sub-integration
/// follows its parent.
final List<IntegrationKind> integrationKinds = [
  locationKind,
  calendarKind,
  tasksKind,
  clockKind,
  musicKind,
  emailKind,
  messagesKind,
  messageHistoryKind,
  healthKind,
  externalFilesKind,
];

/// What the user reads for the integration [request] names: its kind's, or
/// the name the request was made with where this build has no such kind.
Phrase integrationLabel(IntegrationRequestPart request) =>
    integrationKinds
        .where((kind) => kind.id == request.integration)
        .firstOrNull
        ?.label ??
    Verbatim(request.label);
