import "package:entoli_core/model/chat_search.dart";
import "package:entoli_core/model/l10n/translation.dart";

import "../../core/l10n/translation.dart";
import "../project_groups.dart";
import "sidebar_chat.dart";

/// The heading pinned chats sit under, ahead of every date group.
final pinnedHeading = Phrase((tr) => tr.shell.pinned);

/// The chats under one of the sidebar's headings.
class SidebarSection {
  const SidebarSection(this.heading, this.chats);

  final String heading;

  /// Families, newest first.
  final List<SidebarChat> chats;
}

/// One project's sidebar: its chats, and the sections they draw under.
class SidebarProject {
  const SidebarProject(this.group, this.chats);

  final ProjectGroup group;

  /// The project's chats, families left flat until [sections].
  final List<SidebarChat> chats;

  int get count => chats.length;

  /// The chats gathered into families, narrowed to what [query] matches, under
  /// the period their last change puts them in. [now] is a parameter rather
  /// than read here so a test can say where the boundaries fall.
  List<SidebarSection> sections({
    required String query,
    required DateTime now,
    required Translations tr,
  }) {
    final needle = searchNeedle(query);
    final matched = [
      for (final family in _families()) ?_matching(family, needle),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final pinned = [
      for (final f in matched)
        if (f.meta.pinned) f,
    ];
    final rest = [
      for (final f in matched)
        if (!f.meta.pinned) f,
    ];
    final groups = <String, List<SidebarChat>>{};
    for (final family in rest) {
      final heading = _heading(family.updatedAt.toLocal(), now.toLocal(), tr);
      groups.putIfAbsent(heading, () => []).add(family);
    }
    return [
      if (pinned.isNotEmpty) SidebarSection(pinnedHeading.said(tr), pinned),
      for (final MapEntry(key: heading, value: chats) in groups.entries)
        SidebarSection(heading, chats),
    ];
  }

  /// Each sub-session under the chat that started it; one whose parent is not
  /// here stands on its own. Sessions are newest first.
  List<SidebarChat> _families() {
    final ids = {for (final chat in chats) chat.state.id};
    final sessions = <String, List<SidebarChat>>{};
    final heads = <SidebarChat>[];
    for (final chat in chats) {
      final parent = chat.state.parent;
      if (parent != null && parent != chat.state.id && ids.contains(parent)) {
        sessions.putIfAbsent(parent, () => []).add(chat);
      } else {
        heads.add(chat);
      }
    }
    final families = <SidebarChat>[];
    for (final head in heads) {
      final own = sessions[head.state.id];
      if (own == null || own.isEmpty) {
        families.add(head);
      } else {
        own.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        families.add(head.withSessions(own));
      }
    }
    return families;
  }

  /// What [needle] leaves of [family]: all of it where the head's title
  /// matches, the sessions that match where only those do, and null where
  /// nothing does.
  SidebarChat? _matching(SidebarChat family, String needle) {
    if (titleMatches(family.state, needle)) return family;
    final found = [
      for (final session in family.sessions)
        if (titleMatches(session.state, needle)) session,
    ];
    return found.isEmpty ? null : family.withSessions(found);
  }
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

String _month(DateTime at, Translations tr) => switch (at.month) {
  1 => tr.shell.january,
  2 => tr.shell.february,
  3 => tr.shell.march,
  4 => tr.shell.april,
  5 => tr.model.may,
  6 => tr.shell.june,
  7 => tr.shell.july,
  8 => tr.shell.august,
  9 => tr.shell.september,
  10 => tr.shell.october,
  11 => tr.shell.november,
  _ => tr.shell.december,
};

/// Whole days from one local date to another, counted on a UTC calendar: a
/// local day either side of a clock change is 23 or 25 hours long, and
/// yesterday would round to today.
int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
