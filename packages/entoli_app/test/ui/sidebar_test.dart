import "dart:async";
import "dart:io";

import "package:file/local.dart";
import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/model/agent_backend.dart" show ChatActivity;
import "package:entoli_core/model/agent_browser.dart"
    show UnavailableAgentBrowser;
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/shell.dart" show UnavailableShell;
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/model/work_folders.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/app/sidebar/sidebar_chat.dart";
import "package:entoli_app/app/sidebar/sidebar_project.dart" show pinnedHeading;
import "package:entoli_app/ui/memory/memory_page.dart";
import "package:entoli_app/ui/sidebar/project_palette.dart";
import "package:entoli_app/ui/sidebar/project_settings_page.dart";
import "package:entoli_app/ui/sidebar/chat_indicator.dart";
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_app/ui/chat/share_chat_dialog.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/widgets/search_field.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";
import "package:entoli_core/view/widgets/paper_slip.dart";
import "package:entoli_shell/host_project_folders.dart";

import "../data/builtin/builtin_fakes.dart" show FakeShell, ok;
import "../harness.dart";

void main() {
  late TestApp app;
  final openTabs = ValueNotifier<Set<String>>({});

  setUp(() {
    openTabs.value = const {};
    app = TestApp.create(browser: (_) => _OpenTabsBrowser(openTabs));
  });
  tearDown(() => app.dispose());

  /// The wide layout: the sidebar beside the chat pane, no drawer. [beside] is
  /// that pane.
  Future<void> pumpBeside(
    WidgetTester tester, {
    EdgeInsets bars = EdgeInsets.zero,
    Widget? beside,
  }) => app.pump(
    tester,
    underSystemBars(
      bars,
      Row(
        children: [
          SizedBox(
            width: sidebarWidth,
            child: Sidebar(data: app.sidebarData),
          ),
          if (beside != null) Expanded(child: beside),
        ],
      ),
    ),
  );

  /// The narrow layout: the sidebar is a drawer over the chat.
  Future<void> pumpAsDrawer(
    WidgetTester tester, {
    EdgeInsets bars = EdgeInsets.zero,
  }) async {
    await app.pump(
      tester,
      underSystemBars(
        bars,
        Scaffold(
          drawer: Drawer(child: Sidebar(data: app.sidebarData)),
          body: const SizedBox.shrink(),
          appBar: AppBar(
            leading: Builder(
              builder: (context) => IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.menu));
    await settleIo(tester);
  }

  // The button goes to the new-chat screen rather than making anything: it
  // drops the selection.
  testWidgets("the new chat button drops the selection and writes nothing", (
    tester,
  ) async {
    await io(tester, app.openSomeChat);
    await pumpBeside(tester);

    await tester.tap(find.byTooltip("New chat"));
    await settleIo(tester);

    expect(app.container.read(selectedChatIdProvider), isNull);
    expect(await io(tester, () => app.repo.listChats()), hasLength(1));
    expect(find.text("New chat"), findsNothing);
    expect(find.text("old chat"), findsOneWidget);
  });

  /// A row in the list, rather than the same words in the chat pane's title
  /// bar beside it.
  Finder listed(String title) =>
      find.descendant(of: find.byType(Sidebar), matching: find.text(title));

  /// Open the first chat row's menu with a long press, as touch does.
  Future<void> openMenu(WidgetTester tester) async {
    await tester.longPress(
      find
          .descendant(
            of: find.byType(Sidebar),
            matching: find.byType(PaperSlip),
          )
          .first,
    );
    await settleIo(tester);
  }

  testWidgets("a chat's pull requests are counted on its row and open from "
      "its menu", (tester) async {
    PullRequest pr(int number, PullRequestState state) => PullRequest(
      url: "https://github.com/me/app/pull/$number",
      number: number,
      title: "Change $number",
      state: state,
      additions: 120,
      deletions: 34,
    );
    await io(
      tester,
      () => app.repo.saveState(
        makeState("c1").copyWith(
          pullRequests: [
            pr(1, PullRequestState.merged),
            pr(2, PullRequestState.open),
          ],
        ),
      ),
    );
    await pumpBeside(tester);

    expect(find.widgetWithText(Badge, "2"), findsOneWidget);
    // One is still open, so the row is not merged yet.
    expect(
      tester.widget<Icon>(find.byIcon(Icons.fork_right)).color,
      MorningEdition.light.edition.success,
    );

    await openMenu(tester);
    for (final words in ["Change 1", "Merged", "#1", "Open", "#2"]) {
      expect(find.text(words), findsOneWidget);
    }
    expect(find.text("me/app"), findsNWidgets(2));
    expect(find.text("+120"), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text("Change 2")).dy,
      lessThan(tester.getTopLeft(find.text("Pin")).dy),
    );

    await tester.tap(find.text("Change 2"));
    await settleIo(tester);
    expect(app.linkOpener.opened, [
      Uri.parse("https://github.com/me/app/pull/2"),
    ]);
  });

  // Creating the chat invalidates the list, which is how its first message
  // reaches it.
  testWidgets("its first message puts it in the list", (tester) async {
    await pumpBeside(tester, beside: const ChatPage());
    expect(listed("New chat"), findsNothing);

    await sendMessage(tester, "hello");
    await pumpUntil(tester, listed("New chat"));

    expect(listed("New chat"), findsOneWidget);
    expect(await io(tester, () => app.repo.listChats()), hasLength(1));
  });

  // What a turn opening does: the chat's state is saved with a new updatedAt.
  testWidgets("a chat's new message moves its row up the list", (tester) async {
    final older = await io(tester, () => app.seedChat(title: "older"));
    final newer = await io(tester, () => app.seedChat(title: "newer"));
    await io(tester, () async {
      final now = DateTime.now();
      await app.repo.saveState(
        older.state.copyWith(updatedAt: now.subtract(const Duration(days: 2))),
      );
      await app.repo.saveState(newer.state.copyWith(updatedAt: now));
    });
    await pumpBeside(tester);
    expect(
      tester.getTopLeft(listed("newer")).dy,
      lessThan(tester.getTopLeft(listed("older")).dy),
    );

    await io(
      tester,
      () => app.repo.saveState(older.state.copyWith(updatedAt: DateTime.now())),
    );
    await settleIo(tester);

    expect(
      tester.getTopLeft(listed("older")).dy,
      lessThan(tester.getTopLeft(listed("newer")).dy),
    );
  });

  testWidgets("deleting a project drops its chats from the lists", (
    tester,
  ) async {
    await io(tester, () => app.repo.createProject("work"));
    final chat = await io(
      tester,
      () => app.seedChat(title: "at work", project: "work"),
    );
    app.container
        .read(selectedProjectProvider.notifier)
        .select(localProject("work"));
    await pumpBeside(tester);
    expect(listed("at work"), findsOneWidget);
    await io(tester, () => app.container.read(chatListProvider.future));

    await io(tester, () => app.repo.deleteProject("work"));
    await settleIo(tester);

    expect(
      app.sidebarData.visible().any((c) => c.state.id == chat.state.id),
      isFalse,
    );
    expect(
      await io(tester, () => app.container.read(chatListProvider.future)),
      isEmpty,
    );
    expect(listed("at work"), findsNothing);
  });

  testWidgets("the new chat button closes the drawer it was pressed in", (
    tester,
  ) async {
    await io(tester, app.openSomeChat);
    await pumpAsDrawer(tester);

    await tester.tap(find.byTooltip("New chat"));
    await settleIo(tester);

    expect(app.container.read(selectedChatIdProvider), isNull);
    expect(find.byType(Drawer), findsNothing);
  });

  testWidgets("tapping an existing chat in the drawer closes it too", (
    tester,
  ) async {
    await io(tester, () => app.seedChat());
    await pumpAsDrawer(tester);

    await tester.tap(find.text("old chat"));
    await settleIo(tester);

    expect(app.container.read(selectedChatIdProvider), isNotNull);
    expect(find.byType(Drawer), findsNothing);
  });

  testWidgets("selecting beside the chat pane leaves the sidebar in place", (
    tester,
  ) async {
    await io(tester, () => app.seedChat());
    await pumpBeside(tester);

    await tester.tap(find.text("old chat"));
    await settleIo(tester);

    expect(app.container.read(selectedChatIdProvider), isNotNull);
    expect(find.byType(Sidebar), findsOneWidget);
  });

  testWidgets("a chat with a turn running spins, and its title does not move", (
    tester,
  ) async {
    final chat = await io(tester, () => app.seedChat());
    await pumpBeside(tester);
    final idle = tester.getRect(find.text("old chat"));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    app.backend.runningTurns.value = {chat.state.id};
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.getRect(find.text("old chat")), idle);

    app.backend.runningTurns.value = const {};
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  group("what a chat's indicator shows", () {
    /// The indicator in [title]'s own row, not another chat's.
    Finder indicatorOf(String title) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(PaperSlip)),
      matching: find.byType(SidebarChatIndicator),
    );

    testWidgets("background work puts its count inside the spinner", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);

      app.backend.chatActivities.value = {
        chat.state.id: const ChatActivity(background: 2),
      };
      await tester.pump();

      final indicator = indicatorOf("old chat");
      expect(
        find.descendant(
          of: indicator,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: indicator, matching: find.text("2")),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: indicator,
          matching: find.byIcon(Icons.question_mark),
        ),
        findsNothing,
      );
    });

    testWidgets("a prompt waiting on the user shows a question mark", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);

      app.backend.chatActivities.value = {
        chat.state.id: const ChatActivity(waiting: true),
      };
      await tester.pump();

      final indicator = indicatorOf("old chat");
      expect(
        find.descendant(
          of: indicator,
          matching: find.byIcon(Icons.question_mark),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: indicator,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
    });

    testWidgets("a prompt with background work keeps the spinner and puts ? "
        "inside", (tester) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);

      app.backend.chatActivities.value = {
        chat.state.id: const ChatActivity(waiting: true, background: 1),
      };
      await tester.pump();

      final indicator = indicatorOf("old chat");
      expect(
        find.descendant(
          of: indicator,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: indicator,
          matching: find.byIcon(Icons.question_mark),
        ),
        findsOneWidget,
      );
    });

    testWidgets("an open browser tab puts a planet inside the spinner", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);

      app.backend.runningTurns.value = {chat.state.id};
      openTabs.value = {chat.state.id};
      await tester.pump();

      final indicator = indicatorOf("old chat");
      expect(
        find.descendant(
          of: indicator,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: indicator, matching: find.text("🪐")),
        findsOneWidget,
      );
    });

    testWidgets("background work outranks an open browser tab", (tester) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);

      openTabs.value = {chat.state.id};
      app.backend.chatActivities.value = {
        chat.state.id: const ChatActivity(background: 1),
      };
      await tester.pump();

      final indicator = indicatorOf("old chat");
      expect(
        find.descendant(of: indicator, matching: find.text("1")),
        findsOneWidget,
      );
      expect(
        find.descendant(of: indicator, matching: find.text("🪐")),
        findsNothing,
      );
    });

    testWidgets("a chat that finished is marked until it is opened", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);
      app.backend.runningTurns.value = {chat.state.id};
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.circle), findsNothing);

      app.backend.runningTurns.value = const {};
      await tester.pump();
      final indicator = indicatorOf("old chat");
      final ball = find.descendant(
        of: indicator,
        matching: find.byIcon(Icons.circle),
      );
      expect(ball, findsOneWidget);
      expect(
        tester.widget<Icon>(ball).color,
        MorningEdition.light.edition.success,
      );

      await tester.tap(find.text("old chat"));
      await settleIo(tester);
      expect(find.byIcon(Icons.circle), findsNothing);
    });

    testWidgets("a chat that starts work again loses its finished mark", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat());
      await pumpBeside(tester);
      app.backend.runningTurns.value = {chat.state.id};
      await tester.pump();
      app.backend.runningTurns.value = const {};
      await tester.pump();
      expect(find.byIcon(Icons.circle), findsOneWidget);

      app.backend.runningTurns.value = {chat.state.id};
      await tester.pump();
      expect(find.byIcon(Icons.circle), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });

  group("what the list looks like", () {
    testWidgets("a project with nothing in it says so and offers no search", (
      tester,
    ) async {
      await pumpBeside(tester);

      expect(find.text("No chats in this project yet."), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byTooltip("New chat"), findsOneWidget);
    });

    testWidgets("typing in the search box leaves only what matches", (
      tester,
    ) async {
      await io(tester, () => app.seedChat(title: "porting the shell"));
      await io(tester, () => app.seedChat(title: "the icon"));
      await pumpBeside(tester);

      await tester.enterText(find.byType(TextField), "shell");
      await tester.pump();

      expect(find.text("porting the shell"), findsOneWidget);
      expect(find.text("the icon"), findsNothing);
    });

    testWidgets("a search nothing answers says so rather than going blank", (
      tester,
    ) async {
      await io(tester, () => app.seedChat(title: "the icon"));
      await pumpBeside(tester);

      await tester.enterText(find.byType(TextField), "compiler");
      await tester.pump();

      expect(find.text("No chat's title matches that."), findsOneWidget);
      // The field stays, or there would be no way to undo the search.
      expect(find.byType(TextField), findsOneWidget);
    });

    // The list the search was written against has been replaced, which also
    // clears the selection.
    testWidgets("switching projects clears the search", (tester) async {
      await io(tester, () => app.seedChat(title: "porting the shell"));
      await io(tester, () => app.seedChat(title: "at work", project: "work"));
      await pumpBeside(tester);
      await tester.enterText(find.byType(TextField), "shell");
      await tester.pump();

      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject("work"));
      await settleIo(tester);

      expect(find.text("at work"), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });

    testWidgets("clearing the search puts the rest back", (tester) async {
      await io(tester, () => app.seedChat(title: "porting the shell"));
      await io(tester, () => app.seedChat(title: "the icon"));
      await pumpBeside(tester);
      await tester.enterText(find.byType(TextField), "shell");
      await tester.pump();
      expect(find.byTooltip("Clear search"), findsOneWidget);
      expect(find.byTooltip("New chat"), findsNothing);

      await tester.tap(find.byTooltip("Clear search"));
      await tester.pump();

      expect(find.text("the icon"), findsOneWidget);
      expect(find.text("porting the shell"), findsOneWidget);
      expect(find.byTooltip("New chat"), findsOneWidget);
    });
  });

  const bars = EdgeInsets.only(top: 40, bottom: 48);

  /// Nothing at either end of the sidebar is under a system bar.
  void expectClearOfBars(WidgetTester tester) {
    final sidebar = tester.getRect(find.byType(Sidebar));
    final top = tester.getRect(find.text(projectLabel(null)));
    final bottom = tester.getRect(find.text("Settings"));
    expect(top.top - sidebar.top, greaterThanOrEqualTo(bars.top));
    expect(sidebar.bottom - bottom.bottom, greaterThanOrEqualTo(bars.bottom));
  }

  testWidgets("beside the chat pane it stays clear of the system bars", (
    tester,
  ) async {
    await pumpBeside(tester, bars: bars);

    expectClearOfBars(tester);
  });

  testWidgets("as a drawer it stays clear of them too", (tester) async {
    await pumpAsDrawer(tester, bars: bars);

    expectClearOfBars(tester);
  });

  group("projects", () {
    /// Open the switcher at the top of the sidebar, whatever it currently says.
    Future<void> openProjectMenu(WidgetTester tester) async {
      await tester.tap(
        find.text(
          projectLabel(app.container.read(selectedProjectProvider).project),
        ),
      );
      await settleIo(tester);
    }

    Future<void> switchTo(WidgetTester tester, String label) async {
      await openProjectMenu(tester);
      await tester.tap(find.text(label).last);
      await settleIo(tester);
    }

    // The slot beside the switcher offers what the project it names has: the
    // default has only its workspace.
    testWidgets("the default project's button goes to its workspace", (
      tester,
    ) async {
      await pumpBeside(tester);

      expect(find.byTooltip("Project settings"), findsNothing);
      await tester.tap(find.byTooltip("Default workspace"));
      await settleIo(tester);

      // That it is the right root is workspace_page_test's.
      expect(find.byType(WorkspacePage), findsOneWidget);
    });

    // A built-in project is in the menu, but it is not the user's to delete.
    testWidgets("a built-in project is offered, and not deletable", (
      tester,
    ) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);

      expect(find.text(anonProjectLabel.english), findsOneWidget);
      expect(find.text("Delete project…"), findsNothing);
    });

    testWidgets("the palette rules off the user's projects and counts chats", (
      tester,
    ) async {
      await io(tester, () => app.seedChat(title: "at work", project: "work"));
      await pumpBeside(tester);
      await openProjectMenu(tester);

      final palette = find.byType(ProjectPalette);
      expect(
        find.descendant(of: palette, matching: find.byType(Divider)),
        findsWidgets,
      );
      final work = find.ancestor(
        of: find.descendant(of: palette, matching: find.text("work")),
        matching: find.byType(Row),
      );
      expect(
        find.descendant(of: work.first, matching: find.text("1")),
        findsOneWidget,
      );
    });

    testWidgets("searching lists projects, then chats tagged with theirs", (
      tester,
    ) async {
      await io(
        tester,
        () => app.seedChat(title: "work notes", project: "work"),
      );
      await pumpBeside(tester);
      await openProjectMenu(tester);

      await tester.enterText(
        find.descendant(
          of: find.byType(ProjectPalette),
          matching: find.byType(TextField),
        ),
        "work",
      );
      await settleIo(tester);

      final palette = find.byType(ProjectPalette);
      expect(
        find.descendant(of: palette, matching: find.text("Projects")),
        findsOneWidget,
      );
      expect(
        find.descendant(of: palette, matching: find.text("work notes")),
        findsOneWidget,
      );
      // The project row and the chat's tag, the field's own text aside.
      expect(
        find.descendant(
          of: find.descendant(
            of: palette,
            matching: find.byType(SingleChildScrollView),
          ),
          matching: find.text("work"),
        ),
        findsNWidgets(2),
      );
      expect(
        tester
                .getTopLeft(
                  find.descendant(of: palette, matching: find.text("Projects")),
                )
                .dy <
            tester
                .getTopLeft(
                  find.descendant(
                    of: palette,
                    matching: find.text("work notes"),
                  ),
                )
                .dy,
        isTrue,
      );
    });

    testWidgets("with nothing typed, chats follow the projects", (
      tester,
    ) async {
      await io(tester, () => app.seedChat(title: "at work", project: "work"));
      await pumpBeside(tester);
      await openProjectMenu(tester);

      final palette = find.byType(ProjectPalette);
      final chat = find.descendant(of: palette, matching: find.text("at work"));
      expect(chat, findsOneWidget);
      expect(
        tester
                .getTopLeft(
                  find
                      .descendant(of: palette, matching: find.text("work"))
                      .first,
                )
                .dy <
            tester.getTopLeft(chat).dy,
        isTrue,
      );
    });

    test("running chats sort ahead of newer ones", () {
      SidebarChat chat(String id, int year, {bool running = false}) =>
          SidebarChat.local(
            ChatState(
              id: id,
              title: id,
              createdAt: DateTime(year),
              updatedAt: DateTime(year),
            ),
            running: running,
          );
      final sorted = chatsByRecency([
        chat("a", 2025),
        chat("b", 2023, running: true),
        chat("c", 2024),
      ]);
      expect(sorted.map((c) => c.state.id), ["b", "a", "c"]);
    });

    // A chat the sidebar does not list would be open with nothing saying so.
    testWidgets("picking a found chat opens it in its own project", (
      tester,
    ) async {
      final chat = await io(
        tester,
        () => app.seedChat(title: "work notes", project: "work"),
      );
      await pumpBeside(tester);
      await openProjectMenu(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(ProjectPalette),
          matching: find.byType(TextField),
        ),
        "notes",
      );
      await settleIo(tester);

      await tester.tap(find.text("work notes"));
      await settleIo(tester);

      expect(find.byType(ProjectPalette), findsNothing);
      expect(app.container.read(selectedProjectProvider).project, "work");
      expect(app.container.read(selectedChatIdProvider), chat.state.id);
    });

    // A pick changes what the pane shows, so a page that asks before it goes is
    // asked first.
    group("a pick over a page that asks first", () {
      late String picked;
      late WidgetRef widgetRef;
      late BuildContext widgetContext;

      Future<void> pickOverEditedPage(WidgetTester tester) async {
        picked = (await io(
          tester,
          () => app.seedChat(title: "work notes"),
        )).state.id;
        await pumpBeside(
          tester,
          beside: Consumer(
            builder: (context, ref, _) {
              widgetRef = ref;
              widgetContext = context;
              return const SizedBox();
            },
          ),
        );
        final navigator = Navigator.of(widgetContext);
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text("chat settings")),
          ),
        );
        navigator.push(
          MaterialPageRoute<void>(
            builder: (page) => PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) async {
                if (didPop) return;
                final discard = await showDialog<bool>(
                  context: page,
                  builder: (dialog) => AlertDialog(
                    title: const Text("Discard?"),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text("Keep"),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, true),
                        child: const Text("Discard"),
                      ),
                    ],
                  ),
                );
                if (discard == true && page.mounted) Navigator.pop(page);
              },
              child: const Scaffold(body: Text("an edited file")),
            ),
          ),
        );
        await settleIo(tester);

        unawaited(showProjectPalette(widgetContext, widgetRef));
        await settleIo(tester);
        await tester.tap(find.text("work notes"));
        await settleIo(tester);
        expect(find.text("Discard?"), findsOneWidget);
      }

      testWidgets("a discard closes every page and opens the pick", (
        tester,
      ) async {
        await pickOverEditedPage(tester);
        await tester.tap(find.text("Discard"));
        await settleIo(tester);

        expect(find.text("an edited file"), findsNothing);
        expect(find.text("chat settings"), findsNothing);
        expect(app.container.read(selectedChatIdProvider), picked);
      });

      testWidgets("a keep leaves the page, and the chat, as they were", (
        tester,
      ) async {
        await pickOverEditedPage(tester);
        await tester.tap(find.text("Keep"));
        await settleIo(tester);

        expect(find.text("an edited file"), findsOneWidget);
        expect(app.container.read(selectedChatIdProvider), isNot(picked));
      });
    });

    testWidgets("enter picks the row the arrow keys are on", (tester) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);

      // The default project is where it starts; one down is the first built-in.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settleIo(tester);

      expect(
        app.container.read(selectedProjectProvider).project,
        builtinProjects.first.dir,
      );
    });

    // Anonymous has no settings page or workspace button; My Team has both,
    // since its spec ships a note.
    testWidgets("anonymous has no settings page or workspace button", (
      tester,
    ) async {
      await pumpBeside(tester);
      await switchTo(tester, anonProjectLabel.english);

      expect(app.container.read(selectedProjectProvider).project, "anonymous");
      expect(find.byTooltip("Project settings"), findsNothing);
      expect(find.byTooltip("Default workspace"), findsNothing);
    });

    testWidgets("My Team has a settings gear that opens its page", (
      tester,
    ) async {
      await pumpBeside(tester);
      await switchTo(tester, myTeamProjectLabel.english);

      expect(app.container.read(selectedProjectProvider).project, "my-team");
      expect(find.byTooltip("Project settings"), findsOneWidget);
      await tester.tap(find.byTooltip("Project settings"));
      await settleIo(tester);

      expect(find.byType(ProjectSettingsPage), findsOneWidget);
    });

    testWidgets("a named project's still goes to its settings", (tester) async {
      await io(tester, () => app.repo.createProject("work"));
      await pumpBeside(tester);
      await switchTo(tester, "work");

      expect(find.byTooltip("Default workspace"), findsNothing);
      await tester.tap(find.byTooltip("Project settings"));
      await settleIo(tester);

      expect(find.byType(ProjectSettingsPage), findsOneWidget);
    });

    testWidgets("only the chats of the project shown are listed", (
      tester,
    ) async {
      await io(tester, () => app.seedChat(title: "at home"));
      await io(tester, () => app.seedChat(title: "at work", project: "work"));
      await pumpBeside(tester);

      expect(find.text("at home"), findsOneWidget);
      expect(find.text("at work"), findsNothing);

      await switchTo(tester, "work");

      expect(find.text("at work"), findsOneWidget);
      expect(find.text("at home"), findsNothing);
    });

    testWidgets("switching projects deselects the chat that was open", (
      tester,
    ) async {
      await io(tester, () => app.seedChat(title: "at home"));
      await io(tester, () => app.repo.createProject("work"));
      await pumpBeside(tester);

      await tester.tap(find.text("at home"));
      await settleIo(tester);
      expect(app.container.read(selectedChatIdProvider), isNotNull);

      await switchTo(tester, "work");

      expect(app.container.read(selectedChatIdProvider), isNull);
    });

    // The switcher says where the next chat goes, and the first thing said
    // makes it.
    testWidgets("a new chat is created in the project being shown", (
      tester,
    ) async {
      await io(tester, () => app.repo.createProject("work"));
      await pumpBeside(tester, beside: const ChatPage());
      await switchTo(tester, "work");

      await sendMessage(tester, "hello");
      await pumpUntil(tester, listed("New chat"));

      expect(
        (await io(tester, () => app.repo.listChats())).single.project,
        "work",
      );
    });

    testWidgets("creating one names it, lays it down and switches to it", (
      tester,
    ) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);

      await tester.tap(find.text("New Project"));
      await settleIo(tester);
      await tester.enterText(
        find.widgetWithText(TextField, "Name"),
        "My Side Project",
      );
      await tester.pump();
      await tester.tap(find.text("Create"));
      await settleIo(tester, least: 20);

      expect(
        app.container.read(selectedProjectProvider).project,
        "My-Side-Project",
      );
      expect(find.byType(ProjectPalette), findsNothing);
      expect(
        Directory(
          app.config.projectWorkspaceDir(project: "My-Side-Project"),
        ).existsSync(),
        isTrue,
      );
    });

    testWidgets("creating one with a description sets it", (tester) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);

      await tester.tap(find.text("New Project"));
      await settleIo(tester);
      await tester.enterText(find.widgetWithText(TextField, "Name"), "notes");
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, "Description"),
        "What are we writing?",
      );
      await tester.tap(find.text("Create"));
      await settleIo(tester, least: 20);

      await io(tester, () async {});
      expect(app.container.read(selectedProjectProvider).project, "notes");
      expect(
        ProjectSettings.load(app.config, project: "notes").description,
        "What are we writing?",
      );
    });

    // Left blank it is the default question, not a project that asks nothing.
    testWidgets("creating one without a description leaves it unset", (
      tester,
    ) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);

      await tester.tap(find.text("New Project"));
      await settleIo(tester);
      await tester.enterText(find.widgetWithText(TextField, "Name"), "plain");
      await tester.pump();
      await tester.tap(find.text("Create"));
      await settleIo(tester, least: 20);

      await io(tester, () async {});
      expect(app.container.read(selectedProjectProvider).project, "plain");
      expect(
        ProjectSettings.load(app.config, project: "plain").description,
        isNull,
      );
    });

    testWidgets(
      "back from the new project page is the palette, not out of it",
      (tester) async {
        await pumpBeside(tester);
        await openProjectMenu(tester);
        await tester.tap(find.text("New Project"));
        await settleIo(tester);
        expect(find.text("New project"), findsOneWidget);

        await tester.tap(find.byTooltip("Back"));
        await settleIo(tester);
        expect(find.byType(ProjectPalette), findsOneWidget);
        expect(find.text("New project"), findsNothing);

        await tester.tap(find.text("New Project"));
        await settleIo(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settleIo(tester);
        expect(find.byType(ProjectPalette), findsOneWidget);
        expect(find.text("New project"), findsNothing);
      },
    );

    testWidgets("creating one with the switch on writes the Omada flag", (
      tester,
    ) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);

      await tester.tap(find.text("New Project"));
      await settleIo(tester);
      await tester.enterText(find.widgetWithText(TextField, "Name"), "Team");
      await tester.pump();
      await tester.tap(find.byType(SwitchListTile));
      await settleIo(tester);
      await tester.tap(find.text("Create"));
      await settleIo(tester, least: 20);

      await io(tester, () async {});
      expect(ProjectSettings.load(app.config, project: "Team").omada, isTrue);
    });

    testWidgets("creating one with a project folder sets it", (tester) async {
      final outside = Directory.systemTemp.createTempSync("project-folder");
      addTearDown(() => outside.deleteSync(recursive: true));
      useWindow(tester, const Size(1000, 1400));
      app.dispose();
      app = TestApp.create(
        shell: FakeShell(
          (_) => ok(""),
          folders: const HostProjectFolders(
            UnavailableShell(),
            LocalFileSystem(),
          ),
        ),
      );
      await pumpBeside(tester);
      await openProjectMenu(tester);
      await tester.tap(find.text("New Project"));
      await settleIo(tester);

      expect(find.text("Project folder"), findsOneWidget);
      expect(find.text("No folder yet."), findsOneWidget);
      app.chooser.scripted = outside.path;
      await tester.enterText(find.widgetWithText(TextField, "Name"), "work");
      await tester.pump();
      await tester.ensureVisible(find.text("Choose Folder…"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Choose Folder…"));
      await settleIo(tester);
      expect(find.text(outside.path), findsOneWidget);

      await tester.tap(find.text("Create"));
      await settleIo(tester, least: 20);

      await io(tester, () async {});
      expect(
        ProjectSettings.load(app.config, project: "work").projectFolder,
        outside.path,
      );
    });

    testWidgets("a project folder the app cannot grant is refused", (
      tester,
    ) async {
      useWindow(tester, const Size(1000, 1400));
      app.dispose();
      app = TestApp.create(
        shell: FakeShell(
          (_) => ok(""),
          folders: const HostProjectFolders(
            UnavailableShell(),
            LocalFileSystem(),
          ),
        ),
      );
      await pumpBeside(tester);
      await openProjectMenu(tester);
      await tester.tap(find.text("New Project"));
      await settleIo(tester);

      app.chooser.scripted = app.config.dataDir;
      await tester.ensureVisible(find.text("Choose Folder…"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Choose Folder…"));
      await settleIo(tester);
      expect(find.text(FolderRefusal.appData.message.english), findsOneWidget);
      expect(find.text("No folder yet."), findsOneWidget);
    });

    testWidgets("a shell with no host folder offers none", (tester) async {
      await pumpBeside(tester);
      await openProjectMenu(tester);
      await tester.tap(find.text("New Project"));
      await settleIo(tester);

      expect(find.text("Project folder"), findsNothing);
    });

    testWidgets(
      "an Omada project's name is italic in the menu, a plain one is not",
      (tester) async {
        await io(tester, () => app.repo.createProject("work"));
        await io(tester, () async {
          await app.repo.createProject("team");
          await app.container
              .read(projectSettingsProvider("team").notifier)
              .setOmada(true);
        });
        await pumpBeside(tester);
        await openProjectMenu(tester);

        // The menu rows live below `find.byType(PopupMenuItem)`'s reach once
        // `settleIo` has run — read the text widget itself.
        expect(
          tester.widget<Text>(find.text("team")).style?.fontStyle,
          FontStyle.italic,
        );
        expect(tester.widget<Text>(find.text("work")).style?.fontStyle, isNull);
      },
    );

    testWidgets("the selected button's label is italic for an Omada project", (
      tester,
    ) async {
      await io(tester, () async {
        await app.repo.createProject("team");
        await app.container
            .read(projectSettingsProvider("team").notifier)
            .setOmada(true);
      });
      await pumpBeside(tester);
      await switchTo(tester, "team");

      final label = find
          .descendant(
            of: find.byTooltip("Switch project"),
            matching: find.text("team"),
          )
          .first;
      expect(tester.widget<Text>(label).style?.fontStyle, FontStyle.italic);
    });

    testWidgets("a chat's menu shares it", (tester) async {
      await io(tester, () => app.seedChat(title: "at home"));
      await pumpBeside(tester);

      await openMenu(tester);
      await tester.tap(find.text("Share…"));
      await pumpUntil(tester, find.byType(ShareChatDialog));
      await settleIo(tester);

      expect(find.text("Search files to share"), findsOneWidget);
    });

    testWidgets("moving a chat follows it into the project it went to", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat(title: "at home"));
      await io(tester, () => app.repo.createProject("work"));
      await pumpBeside(tester);

      await openMenu(tester);
      await tester.tap(find.text("Move to project…"));
      await settleIo(tester, least: 20);
      await tester.tap(find.text("work"));
      await settleIo(tester, least: 20);

      expect(await io(tester, () => app.repo.projectOf(chat.state.id)), "work");
      // The selection is set at the end of the move's chain and the list read
      // again after it, so both are waited for rather than counted.
      await settleUntil(
        tester,
        () => app.container.read(selectedProjectProvider).project == "work",
        what: "the sidebar following the chat into work",
      );
      await pumpUntil(tester, find.text("at home"));
      expect(find.text("at home"), findsOneWidget);
    });

    // The open controller held the chat as it was, project included, so a move
    // disposes it and the page reloads.
    testWidgets("moving the open chat reloads its page in the new project", (
      tester,
    ) async {
      await io(tester, () async {
        final chat = await app.seedChat(title: "at home");
        app.container
            .read(selectedChatIdProvider.notifier)
            .select(chat.state.id);
        return chat;
      });
      await io(tester, () => app.repo.createProject("work"));
      await pumpBeside(tester, beside: SizedBox(width: 300, child: ChatPage()));
      await settleIo(tester);
      expect(find.text("Default"), findsOneWidget);

      await openMenu(tester);
      await tester.tap(find.text("Move to project…"));
      await settleIo(tester, least: 20);
      await tester.tap(find.text("work").last);
      await settleIo(tester, least: 20);

      await pumpUntil(tester, find.text("work"));
      expect(find.text("work"), findsWidgets);
    });

    // Back reaches the drawer only once the menu is out of the way, and the app
    // must still hold the key by then.
    testWidgets("closes the drawer on the second press", (tester) async {
      final claimed = frameworkHandlesBack(tester);
      await pumpAsDrawer(tester);
      await openProjectMenu(tester);
      await pressBack(tester);
      expect(claimed.last, isTrue);

      expect(await pressBack(tester), isTrue);

      expect(find.byType(Sidebar), findsNothing);
    });
  });

  group("pinning", () {
    /// The sidebar's headings, top to bottom.
    List<String> headings(WidgetTester tester) => tester
        .widgetList<ListHeading>(find.byType(ListHeading))
        .map((h) => h.text)
        .toList();

    // One round trip: the menu's word, the heading the chat moves under, and
    // its TTL override.
    testWidgets("pin and unpin move the chat and keep it non-temporary", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat(title: "to pin"));
      await io(
        tester,
        () => app.seedChatMeta(
          chat.state.id,
          ChatMeta(tempChatTtl: TempChatTtl.hours24),
        ),
      );
      await pumpBeside(tester);

      await openMenu(tester);
      expect(find.text("Unpin"), findsNothing);
      await tester.tap(find.text("Pin"));
      // The date group it was in goes when the list is read again; which
      // heading it was is the clock's, and chat_groups_test's.
      await settleUntil(
        tester,
        () => headings(tester).join() == pinnedHeading.english,
        what: "the chat leaving its date group for Pinned",
      );
      expect(find.text("to pin"), findsOneWidget);
      expect(
        (await io(tester, () => app.savedMeta(chat.state.id))).tempChatTtl,
        TempChatTtl.off,
      );

      await openMenu(tester);
      expect(find.text("Pin"), findsNothing);
      await tester.tap(find.text("Unpin"));
      await settleUntil(tester, () {
        final now = headings(tester);
        return now.length == 1 && now.single != pinnedHeading.english;
      }, what: "the pinned group going, the chat back under a date");
      expect(find.text("to pin"), findsOneWidget);
      expect(
        (await io(tester, () => app.savedMeta(chat.state.id))).tempChatTtl,
        TempChatTtl.off,
      );
    });

    testWidgets("pinning a temporary chat clears its expiry", (tester) async {
      final chat = await io(tester, () => app.seedChat(title: "temp"));
      await io(tester, () => app.makeTemporary(chat.state));
      await pumpBeside(tester);
      expect(find.byIcon(Icons.hourglass_empty), findsOneWidget);

      await openMenu(tester);
      await tester.tap(find.text("Pin"));
      await pumpUntil(tester, find.text(pinnedHeading.english));
      await settleIo(tester);

      expect(find.byIcon(Icons.hourglass_empty), findsNothing);
      final saved = await io(tester, () => app.repo.openChat(chat.state.id));
      expect(saved.state.pinned, isTrue);
      expect(saved.state.tempTtlExpiresAt, isNull);
      expect(saved.state.tempTtlSince, isNull);
    });

    // The countdown is drawn from the open chat's own state, which the sidebar
    // does not go through.
    testWidgets("pinning the open chat stops its title bar counting down", (
      tester,
    ) async {
      final chat = await io(tester, () => app.seedChat(title: "temp"));
      await io(tester, () => app.makeTemporary(chat.state));
      app.container.read(selectedChatIdProvider.notifier).select(chat.state.id);
      await pumpBeside(tester, beside: const ChatPage());
      final bar = find.byType(AppBar);
      expect(
        find.descendant(of: bar, matching: find.byIcon(Icons.hourglass_empty)),
        findsOneWidget,
      );

      await openMenu(tester);
      await tester.tap(find.text("Pin"));
      await pumpUntil(tester, find.text(pinnedHeading.english));
      await settleIo(tester);

      expect(
        find.descendant(of: bar, matching: find.byIcon(Icons.hourglass_empty)),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.text("Pinned")),
        findsOneWidget,
      );
    });
  });
  group("deleting", () {
    Future<void> confirmDelete(WidgetTester tester) async {
      await tester.tap(find.text("Delete"));
      await pumpUntil(tester, find.text("Delete chat?"));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text("Delete"),
        ),
      );
      await settleIo(tester);
    }

    testWidgets("deleting the open chat drops it from the list and closes it", (
      tester,
    ) async {
      await io(tester, app.openSomeChat);
      await pumpBeside(tester, beside: const ChatPage());
      expect(listed("old chat"), findsOneWidget);

      await openMenu(tester);
      await confirmDelete(tester);

      expect(listed("old chat"), findsNothing);
      expect(app.container.read(selectedChatIdProvider), isNull);
      expect(await io(tester, () => app.repo.listChats()), isEmpty);
    });

    // The controller is not auto-disposed, so it holds the deleted chat in
    // memory.
    testWidgets(
      "re-selecting the deleted chat's id does not open its cached view",
      (tester) async {
        final chat = await io(tester, app.openSomeChat);
        await pumpBeside(tester, beside: const ChatPage());
        await openMenu(tester);
        await confirmDelete(tester);

        app.container
            .read(selectedChatIdProvider.notifier)
            .select(chat.state.id);
        await tester.pump();

        final pane = find.byType(ChatPage);
        expect(
          find.descendant(of: pane, matching: find.text("old chat")),
          findsNothing,
        );
      },
    );
  });

  group("the memories button", () {
    late MemoryStore shared;
    late MemoryStore own;

    setUp(() {
      shared = MemoryStore(const LocalFileSystem(), app.config.memoryDir());
      own = MemoryStore(
        const LocalFileSystem(),
        app.config.memoryDir(project: "work"),
      );
    });

    Future<void> seedWork(WidgetTester tester) async {
      await io(tester, () async {
        await app.repo.createProject("work");
        await shared.add("shared fact");
        await own.add("own fact");
      });
      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject("work"));
    }

    testWidgets("a project that shares the default's opens that store", (
      tester,
    ) async {
      await seedWork(tester);
      await pumpBeside(tester);
      await tester.tap(find.byTooltip("Memories"));
      await settleIo(tester);

      expect(find.byType(MemoryPage), findsOneWidget);
      expect(find.text("shared fact"), findsOneWidget);
      expect(find.text("own fact"), findsNothing);
    });

    testWidgets("a project with its own opens its own store", (tester) async {
      await seedWork(tester);
      await io(
        tester,
        () => ProjectSettings(
          memory: Tristate.on,
        ).save(app.config, project: "work"),
      );
      await pumpBeside(tester);
      await tester.tap(find.byTooltip("Memories"));
      await settleIo(tester);

      expect(find.byType(MemoryPage), findsOneWidget);
      expect(find.text("own fact"), findsOneWidget);
      expect(find.text("shared fact"), findsNothing);
    });

    testWidgets("a project with no memories has no button", (tester) async {
      await seedWork(tester);
      await io(
        tester,
        () => ProjectSettings(
          memory: Tristate.off,
        ).save(app.config, project: "work"),
      );
      await pumpBeside(tester);

      expect(find.byTooltip("Memories"), findsNothing);
    });
  });
}

/// A browser that is only its set of open tabs.
class _OpenTabsBrowser extends UnavailableAgentBrowser {
  _OpenTabsBrowser(this._openTabs);

  final ValueNotifier<Set<String>> _openTabs;

  @override
  ValueListenable<Set<String>> get openTabs => _openTabs;
}
