import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_integrations/src/accounts/account_mail.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("a search with nothing to match asks for everything", () {
    expect(AccountMail.criteria(const EmailQuery()), "ALL");
  });

  test("a search quotes what it matches and dates it IMAP's way", () {
    expect(
      AccountMail.criteria(
        EmailQuery(
          unreadOnly: true,
          from: r'Ann "A\B"',
          since: DateTime(2026, 3, 4),
        ),
      ),
      r'UNSEEN FROM "Ann \"A\\B\"" SINCE 4-Mar-2026',
    );
  });

  test("a search for text past ASCII names its charset", () {
    expect(
      AccountMail.criteria(const EmailQuery(subject: "Καλημέρα")),
      'CHARSET UTF-8 SUBJECT "Καλημέρα"',
    );
  });

  test("a message id keeps a mailbox path holding colons", () {
    expect(AccountMail.parseId("42:Work:2026"), ("Work:2026", 42));
    expect(() => AccountMail.parseId("Work"), throwsA(isA<ToolArgError>()));
  });
}
