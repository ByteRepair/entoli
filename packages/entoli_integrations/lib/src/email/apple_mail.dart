import "package:meta/meta.dart";
import "package:entoli_core/agent/integrations/compose.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";

import "apple_mail.g.dart";

/// Email on Apple, as far as every Apple platform goes: a draft for the
/// user to send — iOS's compose sheet, which says how they closed it, or a
/// draft window in Mail on macOS. iOS lets no app read the user's mail.
class AppleMail extends EmailIntegration {
  @protected
  final api = AppleMailApi();

  /// A device with no mail account has no sheet to show.
  @override
  Future<bool> available() => api.available();

  @override
  Future<IntegrationAccess> access() async => mailAccess(await api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      mailAccess(await api.requestAccess());

  @override
  Future<void> openSystemSettings() => api.openSystemSettings();

  @override
  Future<DraftOutcome> draft(EmailDraft draft) async =>
      switch (await api.draft(_draft(draft))) {
        AppleDraftOutcome.opened => DraftOutcome.opened,
        AppleDraftOutcome.saved => DraftOutcome.saved,
        AppleDraftOutcome.sent => DraftOutcome.sent,
        AppleDraftOutcome.cancelled => DraftOutcome.cancelled,
      };
}

/// Email on macOS: Mail over Apple Events, which reads the mailboxes, opens
/// a draft in Mail, and sends. The permission is the system's Automation
/// prompt for Mail.
class MacMail extends AppleMail implements ReadsEmail, SendsEmail {
  @override
  Future<List<Mailbox>> mailboxes() async => [
    for (final m in await api.mailboxes())
      Mailbox(account: m.account, name: m.name, unread: m.unread),
  ];

  @override
  Future<List<EmailSummary>> search(EmailQuery query) async => [
    for (final summary in await api.search(
      AppleMailQuery(
        account: query.account,
        mailbox: query.mailbox,
        from: query.from,
        subject: query.subject,
        unreadOnly: query.unreadOnly,
        sinceMs: query.since?.millisecondsSinceEpoch,
        limit: query.limit,
      ),
    ))
      _summary(summary),
  ];

  @override
  Future<EmailMessage> message(String id) async {
    final message = await api.message(id);
    return EmailMessage(
      summary: _summary(message.summary),
      to: message.to,
      cc: message.cc,
      body: message.body,
    );
  }

  @override
  Future<void> send(EmailDraft draft) => api.send(_draft(draft));

  static EmailSummary _summary(AppleMailSummary s) => EmailSummary(
    id: s.id,
    account: s.account,
    mailbox: s.mailbox,
    from: s.from,
    subject: s.subject,
    date: DateTime.fromMillisecondsSinceEpoch(s.dateMs),
    read: s.read,
  );
}

AppleMailDraft _draft(EmailDraft draft) => AppleMailDraft(
  to: draft.to,
  cc: draft.cc,
  bcc: draft.bcc,
  subject: draft.subject,
  body: draft.body,
);

IntegrationAccess mailAccess(AppleMailAccess access) => switch (access) {
  AppleMailAccess.granted => IntegrationAccess.granted,
  AppleMailAccess.notAsked => IntegrationAccess.notAsked,
  AppleMailAccess.denied => IntegrationAccess.denied,
};
