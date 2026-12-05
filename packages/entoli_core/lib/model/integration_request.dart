/// An agent asking the user to switch an integration on, and the answer the
/// user's tap says back. See "Asking for one" in
/// `packages/entoli_core/lib/agent/integrations/AGENTS.md`.
library;

import "package:collection/collection.dart";

import "models.dart";
import "system_notification.dart";

const integrationEnableName = "integration_enable";

/// What the user's tap on an [IntegrationRequestPart]'s card came to.
enum IntegrationAnswer {
  /// Allowed, and the system granted it: the integration is on.
  allowed,

  /// Cancelled in the dialog.
  cancelled,

  /// Allowed, but the system refused it.
  refused,
}

/// The request [requestId] and the reply it is on, or null where
/// [messages] hold none.
(Message, IntegrationRequestPart)? integrationRequest(
  List<Message> messages,
  String requestId,
) {
  for (final reply in messages.reversed) {
    final part = reply.parts
        .whereType<IntegrationRequestPart>()
        .firstWhereOrNull((p) => p.requestId == requestId);
    if (part != null) return (reply, part);
  }
  return null;
}

/// Whether [messages] hold an answer to the request [requestId].
bool integrationAnswered(Iterable<Message> messages, String requestId) =>
    messages.any(
      (m) => m.parts.any(
        (p) => p is IntegrationAnswerPart && p.requestId == requestId,
      ),
    );

/// The app's notification of [answer] to a request for [label], which
/// starts a turn for the agent that asked.
String integrationAnswerNotification(String label, IntegrationAnswer answer) =>
    systemNotification([
      switch (answer) {
        IntegrationAnswer.allowed =>
          "The user switched on $label. Its tools are offered from this turn.",
        IntegrationAnswer.cancelled => "The user did not allow $label.",
        IntegrationAnswer.refused =>
          "The user allowed $label, but the system refused it. The user can "
              "allow it in the system's settings.",
      },
    ]);
