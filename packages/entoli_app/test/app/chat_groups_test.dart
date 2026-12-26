import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_search.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_app/app/project_groups.dart";
import "package:entoli_app/app/sidebar/sidebar_chat.dart";
import "package:entoli_app/app/sidebar/sidebar_project.dart";

void main() {
  final now = DateTime(2026, 8, 17, 14, 30);
  final tr = AppLanguage.english.translations;

  SidebarChat chat(
    String title,
    DateTime updatedAt, {
    bool pinned = false,
    String? parent,
  }) => SidebarChat.local(
    ChatState(
      id: title,
      title: title,
      createdAt: DateTime(2026),
      updatedAt: updatedAt,
      pinned: pinned,
      parent: parent,
    ),
  );

  List<SidebarSection> grouped(
    Iterable<SidebarChat> chats, {
    String query = "",
  }) => SidebarProject(
    const ProjectGroup(null, here: true),
    chats.toList(),
  ).sections(query: query, now: now, tr: tr);

  /// The headings in the order they are drawn, which is the order the chats
  /// come in rather than a rank of their own.
  List<String> headingsOf(Iterable<SidebarChat> chats) =>
      grouped(chats).map((g) => g.heading).toList();

  group("grouping", () {
    test("the day, then the days, then the weeks, then the month", () {
      final headings = headingsOf([
        chat("this morning", now.subtract(const Duration(hours: 6))),
        chat("last night", DateTime(2026, 8, 16, 23)),
        chat("midweek", DateTime(2026, 8, 13)),
        chat("a fortnight ago", DateTime(2026, 8, 2)),
        chat("in the spring", DateTime(2026, 4, 9)),
      ]);

      expect(headings, [
        "Today",
        "Yesterday",
        "Previous 7 days",
        "Previous 30 days",
        "April",
      ]);
    });

    test("a heading holds every chat of its own age, newest first", () {
      final groups = grouped([
        chat("older", DateTime(2026, 8, 17, 9)),
        chat("newer", DateTime(2026, 8, 17, 13)),
        chat("yesterday's", DateTime(2026, 8, 16, 20)),
      ]);

      expect(groups, hasLength(2));
      expect(groups.first.heading, "Today");
      expect(groups.first.chats.map((c) => c.state.title), ["newer", "older"]);
      expect(groups.last.chats.single.state.title, "yesterday's");
    });

    // The month alone would put August 2025 and August 2026 under one heading.
    test("a month of another year carries the year", () {
      expect(headingsOf([chat("last summer", DateTime(2025, 8, 20))]), [
        "August 2025",
      ]);
    });

    // Boundaries: a day counted wrong is a chat under the wrong heading, and
    // the six-and-seven pair is where the weeks give way to the month.
    test("six days back is the week and seven is the month", () {
      expect(headingsOf([chat("six", DateTime(2026, 8, 11))]), [
        "Previous 7 days",
      ]);
      expect(headingsOf([chat("seven", DateTime(2026, 8, 10))]), [
        "Previous 30 days",
      ]);
    });

    test("a chat dated in the future is today rather than nowhere", () {
      expect(headingsOf([chat("tomorrow", now.add(const Duration(days: 1)))]), [
        "Today",
      ]);
    });

    test("nothing groups to nothing", () {
      expect(grouped(const []), isEmpty);
    });

    // Pinned chats get their own heading ahead of every date group, newest
    // first, even a lone one: pinned is a fact the user set, not a date.
    group("pinned", () {
      test("a pinned chat sits under Pinned", () {
        final groups = grouped([chat("kept", now, pinned: true)]);
        expect(groups, hasLength(1));
        expect(groups.first.heading, pinnedHeading.english);
        expect(groups.first.chats.single.state.title, "kept");
      });

      test("Pinned comes before every date group", () {
        final headings = headingsOf([
          chat("kept", DateTime(2026, 4, 9), pinned: true),
          chat("today", now),
        ]);
        expect(headings.first, pinnedHeading.english);
        expect(headings, [pinnedHeading.english, "Today"]);
      });

      test("pinned chats sort newest first within the group", () {
        final groups = grouped([
          chat("older", DateTime(2026, 8, 17, 9), pinned: true),
          chat("newer", DateTime(2026, 8, 17, 13), pinned: true),
        ]);
        expect(groups, hasLength(1));
        expect(groups.first.heading, pinnedHeading.english);
        expect(groups.first.chats.map((c) => c.state.title), [
          "newer",
          "older",
        ]);
      });

      test("unpinned chats keep their date grouping", () {
        final groups = grouped([
          chat("kept", now, pinned: true),
          chat("released", now),
        ]);
        expect(groups.map((g) => g.heading), [pinnedHeading.english, "Today"]);
        expect(groups.last.chats.single.state.title, "released");
      });
    });
  });

  group("searching", () {
    final chats = [
      chat("Porting the shell", DateTime(2026, 8, 17)),
      chat("Shelling out", DateTime(2026, 8, 16)),
      chat("", DateTime(2026, 8, 15)),
    ];
    List<String> matched(String query) => chatsMatching([
      for (final c in chats) c.state,
    ], query).map((c) => c.title).toList();

    test("matches part of a title, whatever the case", () {
      expect(matched("SHELL"), ["Porting the shell", "Shelling out"]);
    });

    test("an empty query, or one of spaces, keeps everything", () {
      expect(matched(""), hasLength(3));
      expect(matched("   "), hasLength(3));
    });

    // What is searched is what the row shows, so a chat the title model never
    // named is found under the name it is drawn with.
    test("an untitled chat is found by what it is shown as", () {
      expect(matched("untitled"), hasLength(1));
    });

    test("nothing matching is empty rather than everything", () {
      expect(matched("compiler"), isEmpty);
    });
  });

  group("sub-sessions", () {
    test("are drawn inside the chat that started them, newest first", () {
      final [today] = grouped([
        chat("parent", DateTime(2026, 8, 17, 9)),
        chat("tests", DateTime(2026, 8, 17, 10), parent: "parent"),
        chat("docs", DateTime(2026, 8, 17, 12), parent: "parent"),
        chat("other", DateTime(2026, 8, 17, 11)),
      ]);

      expect(today.chats.map((c) => c.state.title), ["parent", "other"]);
      expect(today.chats.first.sessions.map((c) => c.state.title), [
        "docs",
        "tests",
      ]);
    });

    test("one at work keeps its parent where its own date would put it", () {
      final groups = grouped([
        chat("parent", DateTime(2026, 8, 2)),
        chat("tests", DateTime(2026, 8, 17, 10), parent: "parent"),
      ]);

      expect(groups.map((g) => g.heading), ["Today"]);
      expect(groups.single.chats.single.state.title, "parent");
    });

    test("one whose parent is gone stands on its own", () {
      final [today] = grouped([
        chat("orphan", DateTime(2026, 8, 17, 10), parent: "deleted"),
      ]);

      expect(today.chats.single.state.title, "orphan");
      expect(today.chats.single.sessions, isEmpty);
    });

    test("a search that finds one shows it under its parent alone", () {
      final chats = [
        chat("parent", DateTime(2026, 8, 17, 9)),
        chat("run the tests", DateTime(2026, 8, 17, 10), parent: "parent"),
        chat("write docs", DateTime(2026, 8, 17, 11), parent: "parent"),
      ];

      final [found] = grouped(chats, query: "tests");
      expect(found.chats.single.state.title, "parent");
      expect(found.chats.first.sessions.map((c) => c.state.title), [
        "run the tests",
      ]);
      final [byParent] = grouped(chats, query: "parent");
      expect(byParent.chats.first.sessions, hasLength(2));
    });
  });
}
