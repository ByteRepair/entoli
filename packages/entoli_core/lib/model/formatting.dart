import "package:path/path.dart" as p;
import "l10n/phrases.dart";
import "l10n/translation.dart";

/// [name] the [n]th time it is taken: `notes (2).md`. The browser's
/// downloads and Android's share staging number a clash the same way.
String numberedName(String name, int n) =>
    "${p.basenameWithoutExtension(name)} ($n)${p.extension(name)}";

/// A size as the workspace explorer shows it, and as the backup section says
/// how big one came out. Rounded hard on purpose: it is there to tell an empty
/// file from a big one, not to be added up.
///
/// Not what a saved result's notice says: that is Claude Code's wording,
/// `_charSize` in `agent/templates.dart`.
String formatSize(int bytes) {
  const units = ["B", "KB", "MB", "GB", "TB"];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  final rounded = unit == 0 || size >= 10
      ? size.round().toString()
      : size.toStringAsFixed(1);
  return "$rounded ${units[unit]}";
}

/// "200K", "1M": a window as providers write it.
/// "256k" for 256000; a count that is not whole thousands as it is.
String inK(int n) => n >= 1000 && n % 1000 == 0 ? "${n ~/ 1000}k" : "$n";

String tokenCount(int n) {
  if (n >= 1000000) {
    final m = n / 1000000;
    return "${m == m.roundToDouble() ? m.round() : m.toStringAsFixed(1)}M";
  }
  return n >= 1000 ? "${(n / 1000).round()}K" : "$n";
}

/// What a model costs per million tokens, in and out, the way providers quote
/// it; null where nothing is known.
String? modelPrice(double? input, double? output, Translation tr) {
  if (input == null && output == null) return null;
  if ((input ?? 0) == 0 && (output ?? 0) == 0) return tr(ModelPhrase.free);
  String dollars(double v) {
    final text = v.toStringAsFixed(v < 0.1 ? 3 : 2);
    return text.contains(".") ? text.replaceFirst(RegExp(r"\.?0+$"), "") : text;
  }

  return tr(ModelPhrase.inputInOutputOutM, {
    "input": "\$${dollars(input ?? 0)}",
    "output": "\$${dollars(output ?? 0)}",
  });
}

/// The first [end] UTF-16 code units of [text], one fewer where [end] would
/// split a surrogate pair: a cut that never leaves half a character.
String safeCut(String text, int end) {
  final at = end.clamp(0, text.length);
  if (at == 0 || at == text.length) return text.substring(0, at);
  final last = text.codeUnitAt(at - 1);
  return text.substring(0, last >= 0xD800 && last <= 0xDBFF ? at - 1 : at);
}

/// [s] trimmed, or null where that leaves nothing.
String? nonBlank(String s) {
  final trimmed = s.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// The last [count] UTF-16 code units of [text], one fewer where the cut
/// would split a surrogate pair: [safeCut] from the other end.
String safeTail(String text, int count) {
  final at = (text.length - count).clamp(0, text.length);
  if (at == 0 || at == text.length) return text.substring(at);
  final first = text.codeUnitAt(at);
  return text.substring(first >= 0xDC00 && first <= 0xDFFF ? at + 1 : at);
}

/// "1 chat", "3 chats".
String plural(int count, String unit) => "$count $unit${count == 1 ? "" : "s"}";

/// "a moment ago", "5 minutes ago", "2 days ago" — how long ago something
/// happened. Coarse on purpose: it is read to decide whether carrying on still
/// makes sense, not to know exactly when.
String formatAge(Duration age, Translation tr) {
  if (age.inMinutes < 1) return tr(ModelPhrase.aMomentAgo);
  if (age.inHours < 1) {
    return tr.count(
      age.inMinutes,
      ModelPhrase.nMinuteAgo,
      ModelPhrase.nMinutesAgo,
    );
  }
  if (age.inDays < 1) {
    return tr.count(age.inHours, ModelPhrase.nHourAgo, ModelPhrase.nHoursAgo);
  }
  return tr.count(age.inDays, ModelPhrase.nDayAgo, ModelPhrase.nDaysAgo);
}

/// "23m left", "5h left", "3d left" — how long before a temporary chat expires.
/// Coarse like [formatAge]: the shortest TTL is 24 hours, so minute precision
/// is enough. "expiring" is the brief edge state before the sweep hides it.
String formatRemaining(Duration remaining, Translation tr) {
  if (remaining.inMinutes <= 0) return tr(ModelPhrase.expiring);
  if (remaining.inHours < 1) {
    return tr.count(
      remaining.inMinutes,
      ModelPhrase.nMinuteLeft,
      ModelPhrase.nMinutesLeft,
    );
  }
  if (remaining.inDays < 1) {
    return tr.count(
      remaining.inHours,
      ModelPhrase.nHourLeft,
      ModelPhrase.nHoursLeft,
    );
  }
  return tr.count(
    remaining.inDays,
    ModelPhrase.nDayLeft,
    ModelPhrase.nDaysLeft,
  );
}

/// "in 23 minutes", "in 5 hours", "in 3 days" — how long before something
/// starts again. Coarse like [formatAge]; "now" under a minute.
String formatUntil(Duration left, Translation tr) {
  if (left.inMinutes < 1) return tr(ModelPhrase.now);
  if (left.inHours < 1) {
    return tr.count(
      left.inMinutes,
      ModelPhrase.inNMinute,
      ModelPhrase.inNMinutesWord,
    );
  }
  if (left.inDays < 1) {
    return tr.count(
      left.inHours,
      ModelPhrase.inNHour,
      ModelPhrase.inNHoursWord,
    );
  }
  return tr.count(left.inDays, ModelPhrase.inNDay, ModelPhrase.inNDays);
}
