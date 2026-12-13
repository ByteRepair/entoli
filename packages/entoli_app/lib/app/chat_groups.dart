import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/chat_search.dart";
import "package:entoli_core/model/models.dart";

import "../core/l10n/translation.dart";

/// The heading pinned chats sit under, ahead of every date group.
final pinnedHeading = Phrase((tr) => tr.shell.pinned);

/// A chat and the sub-sessions its agent started, which the sidebar draws
/// inside it.
class ChatFamily {
  const ChatFamily(this.chat, [this.sessions = const []]);

  final ChatState chat;

  /// Newest first.
  final List<ChatState> sessions;

  /// When anything in it was last touched: a sub-session at work keeps the
  /// chat that started it near the top.
  DateTime get updatedAt => sessions.fold(
    chat.updatedAt,
    (newest, s) => s.updatedAt.isAfter(newest) ? s.updatedAt : newest,
  );

  /// What [needle] leaves of it: all of it where its own chat's title
  /// matches, the sessions that match where only those do, and null where
  /// nothing does. [needle] is already through [searchNeedle].
  ChatFamily? matching(String needle) {
    if (titleMatches(chat, needle)) return this;
    final found = [
      for (final s in sessions)
        if (titleMatches(s, needle)) s,
    ];
    return found.isEmpty ? null : ChatFamily(chat, found);
  }
}

/// [chats] gathered into families, each sub-session under the chat that
/// started it. One whose parent is not among [chats] — deleted, or moved to
/// another project — stands on its own, so nothing is lost from the list.
List<ChatFamily> familiesOf(Iterable<ChatState> chats) {
  final ids = {for (final chat in chats) chat.id};
  final sessions = <String, List<ChatState>>{};
  final heads = <ChatState>[];
  for (final chat in chats) {
    final parent = chat.parent;
    if (parent != null && parent != chat.id && ids.contains(parent)) {
      sessions.putIfAbsent(parent, () => []).add(chat);
    } else {
      heads.add(chat);
    }
  }
  return [
    for (final head in heads)
      ChatFamily(
        head,
        (sessions[head.id] ?? [])
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      ),
  ];
}

/// The chats under one of the sidebar's headings.
class ChatGroup {
  const ChatGroup(this.heading, this.families);

  final String heading;
  final List<ChatFamily> families;

  /// The chats the rows stand for, a sub-session under its parent.
  List<ChatState> get chats => [for (final f in families) f.chat];
}

/// [chats] newest first, gathered into families ([familiesOf]) and narrowed
/// to what [query] matches, under the period their last change puts them in.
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
  required Translations tr,
  String query = "",
}) {
  final needle = searchNeedle(query);
  final sorted = [
    for (final family in familiesOf(chats)) ?family.matching(needle),
  ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  final pinned = sorted.where((f) => f.chat.pinned).toList();
  final rest = sorted.where((f) => !f.chat.pinned).toList();
  final groups = <String, List<ChatFamily>>{};
  for (final family in rest) {
    final heading = _heading(family.updatedAt.toLocal(), now.toLocal(), tr);
    groups.putIfAbsent(heading, () => []).add(family);
  }
  return [
    if (pinned.isNotEmpty) ChatGroup(pinnedHeading.said(tr), pinned),
    for (final MapEntry(key: heading, value: families) in groups.entries)
      ChatGroup(heading, families),
  ];
}

/// A month of an earlier year says the year, or August 2025 and August 2026
/// would read as one.
String _heading(DateTime at, DateTime now, Translations tr) {
  final days = _daysBetween(at, now);
  // A chat dated in the future is a clock that has gone back, and today is the
  // least surprising place for it.
  if (days <= 0) return tr.model.today;
  if (days == 1) return tr.shell.yesterday;
  if (days < 7) return tr.shell.previous7Days;
  if (days < 30) return tr.shell.previous30Days;
  final month = _month(at, tr);
  return at.year == now.year ? month : "$month ${at.year}";
}

String _month(DateTime at, Translations tr) => [
  tr.shell.january,
  tr.shell.february,
  tr.shell.march,
  tr.shell.april,
  tr.model.may,
  tr.shell.june,
  tr.shell.july,
  tr.shell.august,
  tr.shell.september,
  tr.shell.october,
  tr.shell.november,
  tr.shell.december,
][at.month - 1];

/// Whole days from one local date to another, counted on a UTC calendar: a
/// local day either side of a clock change is 23 or 25 hours long, and
/// yesterday would round to today.
int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
