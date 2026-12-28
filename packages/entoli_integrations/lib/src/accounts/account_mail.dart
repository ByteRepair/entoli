import "package:enough_mail/enough_mail.dart" as mail;
import "package:entoli_core/model/html_text.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart" show logFailure;
import "package:meta/meta.dart";
import "package:entoli_core/agent/integrations/compose.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/settings/setting.dart"
    show IntCodec, SettingReach, StringCodec;

/// Email where the device has no mail app to reach (Linux, Windows): the user's
/// account itself, over IMAP to read and file drafts and SMTP to send.
class AccountMail extends EmailIntegration
    with NeedsSettings
    implements ReadsEmail, SendsEmail, FilesDrafts {
  static const address = Setting(
    "address",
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
  static const imapHost = Setting(
    "imapHost",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );
  static const imapPort = DefaultedSetting(
    "imapPort",
    IntCodec(min: 1, max: 65535),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: 993,
  );
  static const smtpHost = Setting(
    "smtpHost",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );
  static const smtpPort = DefaultedSetting(
    "smtpPort",
    IntCodec(min: 1, max: 65535),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: 465,
  );

  @override
  Phrase get description => Phrase((tr) => tr.catalog.emailAccount);

  @override
  String get errorSource => "${super.errorSource} ${_account.address}";

  @override
  List<IntegrationField> get fields => [
    IntegrationField(address, label: Phrase((tr) => tr.catalog.emailAddress)),
    IntegrationField(
      password,
      label: Phrase((tr) => tr.catalog.password),
      hint: Phrase((tr) => tr.catalog.mailPasswordHint),
      secret: true,
    ),
    IntegrationField(
      imapHost,
      label: Phrase((tr) => tr.catalog.imapServer),
      hint: Verbatim("imap.example.com"),
    ),
    IntegrationField(
      imapPort,
      label: Phrase((tr) => tr.catalog.imapPort),
      hint: Phrase((tr) => tr.catalog.imapPortHint),
    ),
    IntegrationField(
      smtpHost,
      label: Phrase((tr) => tr.catalog.smtpServer),
      hint: Verbatim("smtp.example.com"),
    ),
    IntegrationField(
      smtpPort,
      label: Phrase((tr) => tr.catalog.smtpPort),
      hint: Phrase((tr) => tr.catalog.smtpPortHint),
    ),
    IntegrationField(
      user,
      label: Phrase((tr) => tr.catalog.userName),
      hint: Phrase((tr) => tr.catalog.whereItIsNotThe),
      optional: true,
    ),
  ];

  @override
  Future<void> checkSettings(SettingsDocument values) async {
    final account = _Account(values);
    await Future.wait([
      account.imap((client) async {}),
      account.smtp((client) async {}),
    ]);
  }

  _Account get _account => _Account(settings);

  @override
  Future<List<Mailbox>> mailboxes() => _account.imap((client) async {
    final boxes = await client.listMailboxes(recursive: true);
    return [
      for (final box in boxes)
        if (!box.isNotSelectable && !box.hasFlag(mail.MailboxFlag.nonExistent))
          Mailbox(
            account: _account.address,
            name: box.path,
            unread: await _unread(client, box),
          ),
    ];
  });

  /// [box]'s unread count, or null where the server will not say.
  static Future<int?> _unread(mail.ImapClient client, mail.Mailbox box) async {
    try {
      return (await client.statusMailbox(box, [
        mail.StatusFlags.unseen,
      ])).messagesUnseen;
    } on mail.ImapException catch (e) {
      logFailure("email", "no unread count for a mailbox", e);
      return null;
    }
  }

  @override
  Future<List<EmailSummary>> search(EmailQuery query) =>
      _account.imap((client) async {
        final path = query.mailbox ?? "INBOX";
        await client.selectMailboxByPath(path);
        final found = await client.uidSearchMessages(
          searchCriteria: criteria(query),
        );
        final uids = found.matchingSequence?.toList() ?? const <int>[];
        if (uids.isEmpty) return const [];
        // UIDs grow as mail arrives, so the highest are the newest.
        final newest = (uids.toList()..sort()).reversed.take(query.limit);
        final fetched = await client.uidFetchMessages(
          mail.MessageSequence.fromIds(newest.toList(), isUid: true),
          "(UID FLAGS ENVELOPE INTERNALDATE)",
        );
        return [for (final message in fetched.messages) _summary(path, message)]
          ..sort((a, b) => b.date.compareTo(a.date));
      });

  /// IMAP's own, in any language.
  static const _months = [
    "Jan",
    "Feb",
    "Mar",
    "Apr",
    "May",
    "Jun",
    "Jul",
    "Aug",
    "Sep",
    "Oct",
    "Nov",
    "Dec",
  ];

  /// IMAP's search words for [query], every one of which a message must match.
  /// Text past ASCII needs the charset named first.
  @visibleForTesting
  static String criteria(EmailQuery query) {
    String quoted(String text) =>
        '"${text.replaceAll(r"\", r"\\").replaceAll('"', r'\"')}"';
    final since = query.since;
    final words = [
      if (query.unreadOnly) "UNSEEN",
      if (query.from case final from?) "FROM ${quoted(from)}",
      if (query.subject case final subject?) "SUBJECT ${quoted(subject)}",
      if (since != null)
        "SINCE ${since.day}-${_months[since.month - 1]}-${since.year}",
    ];
    if (words.isEmpty) return "ALL";
    final text = words.join(" ");
    return text.codeUnits.any((c) => c > 0x7f) ? "CHARSET UTF-8 $text" : text;
  }

  @override
  Future<EmailMessage> message(String id) => _account.imap((client) async {
    final (path, uid) = parseId(id);
    await client.selectMailboxByPath(path);
    final fetched = await client.uidFetchMessage(
      uid,
      "(UID FLAGS ENVELOPE INTERNALDATE BODY.PEEK[])",
    );
    if (fetched.messages.isEmpty) {
      throw ToolArgError("There is no message with the id $id.");
    }
    final message = fetched.messages.single;
    return EmailMessage(
      summary: _summary(path, message),
      to: [for (final a in message.to ?? const []) a.email],
      cc: [for (final a in message.cc ?? const []) a.email],
      body:
          message.decodeTextPlainPart() ??
          htmlToText(message.decodeTextHtmlPart() ?? ""),
    );
  });

  @override
  Future<DraftOutcome> draft(EmailDraft draft) => _account.imap((client) async {
    final drafts = await _mailboxWhere(client, (box) => box.isDrafts);
    await client.appendMessage(
      _message(draft),
      targetMailboxPath: drafts?.path ?? "Drafts",
      flags: const [mail.MessageFlags.draft, mail.MessageFlags.seen],
    );
    return DraftOutcome.filed;
  });

  @override
  Future<void> send(EmailDraft draft) async {
    final message = _message(draft);
    await _account.smtp((client) => client.sendMessage(message));
    // Sent is sent: a copy that does not reach the Sent folder is said in
    // the log, not as a failure the agent would answer by sending again.
    try {
      await _account.imap((client) async {
        // Gmail files what its SMTP sent by itself; every other server is
        // told to, where it has a Sent folder.
        if (client.serverInfo.supports("X-GM-EXT-1")) return;
        final sent = await _mailboxWhere(client, (box) => box.isSent);
        if (sent == null) return;
        await client.appendMessage(
          message,
          targetMailbox: sent,
          flags: const [mail.MessageFlags.seen],
        );
      });
    } catch (e) {
      logFailure("email", "a sent message was not copied to Sent", e);
    }
  }

  mail.MimeMessage _message(EmailDraft draft) {
    List<mail.MailAddress> addresses(List<String> list) => [
      for (final a in list) mail.MailAddress(null, a),
    ];
    return (mail.MessageBuilder()
          ..from = [mail.MailAddress(null, _account.address)]
          ..to = addresses(draft.to)
          ..cc = addresses(draft.cc)
          ..bcc = addresses(draft.bcc)
          ..subject = draft.subject
          ..text = draft.body)
        .buildMimeMessage();
  }

  static Future<mail.Mailbox?> _mailboxWhere(
    mail.ImapClient client,
    bool Function(mail.Mailbox box) test,
  ) async {
    for (final box in await client.listMailboxes(recursive: true)) {
      if (test(box)) return box;
    }
    return null;
  }

  EmailSummary _summary(String path, mail.MimeMessage message) {
    final from = message.from?.firstOrNull;
    return EmailSummary(
      id: "${message.uid}:$path",
      account: _account.address,
      mailbox: path,
      from: from == null
          ? ""
          : from.personalName == null
          ? from.email
          : "${from.personalName} <${from.email}>",
      subject: message.decodeSubject() ?? "",
      date: (message.decodeDate() ?? DateTime.now()).toLocal(),
      read: message.isSeen,
    );
  }

  /// A message id's mailbox and UID: `<uid>:<mailbox path>`, the path last
  /// since it may hold anything.
  @visibleForTesting
  static (String, int) parseId(String id) {
    final colon = id.indexOf(":");
    final uid = colon < 0 ? null : int.tryParse(id.substring(0, colon));
    if (uid == null) throw ToolArgError("There is no message with the id $id.");
    return (id.substring(colon + 1), uid);
  }
}

/// What an account's settings say, and a connection opened with them.
/// Ports 993 and 465 speak TLS from the start; any other is upgraded with
/// STARTTLS, and a server that will not is refused rather than sent the
/// password in the clear.
class _Account {
  _Account(SettingsDocument values)
    : address = values.read(AccountMail.address) ?? "",
      _user = values.read(AccountMail.user),
      _password = values.read(AccountMail.password) ?? "",
      _imapHost = values.read(AccountMail.imapHost) ?? "",
      _imapPort = values.of(AccountMail.imapPort),
      _smtpHost = values.read(AccountMail.smtpHost) ?? "",
      _smtpPort = values.of(AccountMail.smtpPort);

  final String address;
  final String? _user;
  final String _password;
  final String _imapHost;
  final int _imapPort;
  final String _smtpHost;
  final int _smtpPort;

  String get _login => _user ?? address;

  Future<T> imap<T>(Future<T> Function(mail.ImapClient client) work) async {
    final client = mail.ImapClient();
    try {
      final tls = _imapPort == 993;
      await client.connectToServer(_imapHost, _imapPort, isSecure: tls);
      if (!tls) await client.startTls();
      await client.login(_login, _password);
      final answer = await work(client);
      await client.logout();
      return answer;
    } on mail.ImapException catch (e) {
      throw StateError("The IMAP server said: ${e.message ?? e}");
    } finally {
      await client.disconnect();
    }
  }

  Future<T> smtp<T>(Future<T> Function(mail.SmtpClient client) work) async {
    final domain = address.contains("@") ? address.split("@").last : "entoli";
    final client = mail.SmtpClient(domain);
    try {
      final tls = _smtpPort == 465;
      await client.connectToServer(_smtpHost, _smtpPort, isSecure: tls);
      await client.ehlo();
      if (!tls) {
        if (!client.serverInfo.supportsStartTls) {
          throw StateError(
            "The SMTP server offers no STARTTLS on port $_smtpPort, so the "
            "password would cross unencrypted.",
          );
        }
        await client.startTls();
      }
      await client.authenticate(
        _login,
        _password,
        client.serverInfo.supportsAuth(mail.AuthMechanism.plain)
            ? mail.AuthMechanism.plain
            : mail.AuthMechanism.login,
      );
      final answer = await work(client);
      await client.quit();
      return answer;
    } on mail.SmtpException catch (e) {
      throw StateError("The SMTP server said: ${e.message ?? e}");
    } finally {
      await client.disconnect();
    }
  }
}
