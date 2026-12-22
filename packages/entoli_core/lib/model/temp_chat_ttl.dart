import "l10n/translation.dart";

/// How long a temporary chat lives after its TTL is enabled, declared in the
/// order the settings page offers them. A temporary chat is hidden from the
/// sidebar once its expiry passes and deleted by a background sweep; the expiry
/// is recomputed on every save from the chat's anchor on `ChatState`, so
/// widening the window extends an existing chat.
enum TempChatTtl {
  off,
  hours24,
  days7,
  month1,
  year1;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      off => tr.common.off,
      hours24 => tr.model.hours24,
      days7 => tr.model.days7,
      month1 => tr.model.month1,
      year1 => tr.model.year1,
    },
  );
}

/// Labels shared by the app, project and chat settings pages so they agree.
final tempChatTtlLabels = {for (final t in TempChatTtl.values) t: t.label};

/// The window a TTL opens, null for [TempChatTtl.off]; a month is 30 days and
/// a year 365 as fixed [Duration]s rather than calendar arithmetic.
Duration? tempChatTtlDuration(TempChatTtl t) => switch (t) {
  TempChatTtl.off => null,
  TempChatTtl.hours24 => const Duration(hours: 24),
  TempChatTtl.days7 => const Duration(days: 7),
  TempChatTtl.month1 => const Duration(days: 30),
  TempChatTtl.year1 => const Duration(days: 365),
};
