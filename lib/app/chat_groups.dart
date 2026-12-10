import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";

import "../core/l10n/phrases.dart";

/// The heading pinned chats sit under, ahead of every date group.
const pinnedHeading = ShellPhrase.pinned;

/// The chats under one of the sidebar's headings.
class ChatGroup {
  const ChatGroup(this.heading, this.chats);

  final String heading;
  final List<ChatState> chats;
}

/// [chats] newest first, under the period their last change puts them in.
///
/// [now] is a parameter rather than read here so a test can say where the
/// boundaries fall; the sidebar passes the real clock.
///
/// Pinned chats come first, newest first among themselves — a category of
/// one is still drawn, the pin being what the user asked to see, not a date
/// — and the rest follow under their periods, in the order the chats come
/// in. The order the periods come out in is what saves ranking them: sorted
/// newest first, each chat lands in the group it is already in or one
/// further down, and never one further up.
List<ChatGroup> groupChatsByDate(
  Iterable<ChatState> chats, {
  required DateTime now,
  required Translation tr,
}) {
  final sorted = chats.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  final pinned = sorted.where((c) => c.pinned).toList();
  final rest = sorted.where((c) => !c.pinned).toList();
  final groups = <String, List<ChatState>>{};
  for (final chat in rest) {
    final heading = _heading(chat.updatedAt.toLocal(), now.toLocal(), tr);
    groups.putIfAbsent(heading, () => []).add(chat);
  }
  return [
    if (pinned.isNotEmpty) ChatGroup(tr(pinnedHeading), pinned),
    for (final MapEntry(key: heading, value: chats) in groups.entries)
      ChatGroup(heading, chats),
  ];
}

/// A month of an earlier year says the year, or August 2025 and August 2026
/// would read as one.
String _heading(DateTime at, DateTime now, Translation tr) {
  final days = _daysBetween(at, now);
  // A chat dated in the future is a clock that has gone back, and today is the
  // least surprising place for it.
  if (days <= 0) return tr(ModelPhrase.today);
  if (days == 1) return tr(ShellPhrase.yesterday);
  if (days < 7) return tr(ShellPhrase.previous7Days);
  if (days < 30) return tr(ShellPhrase.previous30Days);
  final month = tr(_months[at.month - 1]);
  return at.year == now.year ? month : "$month ${at.year}";
}

const _months = <Phrase>[
  ShellPhrase.january,
  ShellPhrase.february,
  ShellPhrase.march,
  ShellPhrase.april,
  ModelPhrase.may,
  ShellPhrase.june,
  ShellPhrase.july,
  ShellPhrase.august,
  ShellPhrase.september,
  ShellPhrase.october,
  ShellPhrase.november,
  ShellPhrase.december,
];

/// Whole days from one local date to another, counted on a UTC calendar: a
/// local day either side of a clock change is 23 or 25 hours long, and
/// yesterday would round to today.
int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
