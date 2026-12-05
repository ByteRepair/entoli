import "package:entoli_core/agent/integrations/compose.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";

import "android_compose.g.dart";

/// Email on Android: a draft handed to the mail app, which says nothing
/// back. Android lets no app read the user's mail.
class AndroidMail extends EmailIntegration {
  final _api = AndroidComposeApi();

  @override
  Future<bool> available() => _api.canEmail();

  /// Handing over a draft needs no permission.
  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<DraftOutcome> draft(EmailDraft draft) async {
    await _api.email(draft.to, draft.cc, draft.bcc, draft.subject, draft.body);
    return DraftOutcome.opened;
  }
}

/// Text messages on Android: a draft handed to the messages app. Reading
/// and sending texts are the default SMS app's alone.
class AndroidMessages extends MessagesIntegration implements DraftsMessages {
  final _api = AndroidComposeApi();

  @override
  Future<bool> available() => _api.canText();

  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<DraftOutcome> draft(MessageDraft draft) async {
    await _api.text(draft.recipients, draft.text);
    return DraftOutcome.opened;
  }
}
