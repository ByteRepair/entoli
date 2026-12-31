import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_app/app/new_chat_session.dart"
    show newChatSessionProvider;
import "package:entoli_app/app/voice/voice_seat.dart" show voiceSeatProvider;
import "package:entoli_app/ui/app_shell.dart";
import "package:entoli_app/ui/voice/voice_dock.dart" show VoiceDock;
import "package:entoli_app/app/sidebar/sidebar_project.dart" show pinnedHeading;
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/providers.dart" show appSettingsProvider;
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/view/chat/widgets/conversation_view.dart";
import "package:entoli_core/view/theme.dart";
import "package:entoli_tutorial/entoli_tutorial.dart" show TutorialGuide;
import "package:entoli_app/core/l10n/translation.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  // The tour opens over the shell on a first run; every test here is about the
  // shell, so they all arrive past it.
  Future<void> pumpAt(
    WidgetTester tester,
    Size size, {
    bool tutorialFinished = true,
  }) async {
    useWindow(tester, size);
    await io(
      tester,
      () => app.seedSettings(
        AppSettings(licenceAccepted: true, tutorialFinished: tutorialFinished),
      ),
    );
    await app.pump(tester, const AppShell());
    await tester.pump();
  }

  testWidgets("what failed to answer at launch is said as an error", (
    tester,
  ) async {
    app.dispose();
    app = TestApp.create(
      launchFailures: [Phrase((tr) => tr.models.appleUnanswered)],
    );
    await pumpAt(tester, const Size(1200, 800));

    expect(
      find.text(
        "Apple's on-device models are off for this launch: the system did "
        "not answer.",
      ),
      findsOneWidget,
    );
  });

  testWidgets("wide, the sidebar sits beside the chat", (tester) async {
    await pumpAt(tester, const Size(1200, 800));

    expect(find.byType(Sidebar), findsOneWidget);
    expect(find.byIcon(Icons.menu), findsNothing);
  });

  // One bar, not the shell's and the chat's: the app opens on the new-chat
  // screen, where there is no chat to name, so it wears the app's own mark.
  testWidgets("narrow, there is one app bar and it opens the sidebar", (
    tester,
  ) async {
    await pumpAt(tester, const Size(500, 900));

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text(appTitle), findsOneWidget);
    expect(find.byType(Sidebar), findsNothing);

    await tester.tap(find.byIcon(Icons.menu));
    await settleIo(tester);

    expect(find.byType(Sidebar), findsOneWidget);
  });

  testWidgets("a chat picked in the drawer closes it and opens in the pane", (
    tester,
  ) async {
    // Settings first: the chat's create reads the settings, which builds the
    // notifier against whatever is on disk at that moment.
    await io(tester, () async {
      await app.seedSettings(
        AppSettings(licenceAccepted: true, tutorialFinished: true),
      );
      await app.seedChat(title: "old chat");
    });
    await pumpAt(tester, const Size(500, 900));

    await tester.tap(find.byIcon(Icons.menu));
    await settleIo(tester);
    await tester.tap(find.text("old chat"));
    await settleIo(tester);

    expect(find.byType(Drawer), findsNothing);
    expect(app.container.read(selectedChatIdProvider), isNotNull);
  });

  group("the drawer", () {
    Future<void> open(WidgetTester tester, Size size) async {
      await pumpAt(tester, size);
      await tester.tap(find.byIcon(Icons.menu));
      await settleIo(tester);
    }

    testWidgets("takes a phone's whole width", (tester) async {
      await open(tester, const Size(400, 900));

      expect(tester.getSize(find.byType(Drawer)).width, 400);
    });

    // Wide enough that the chat behind it is still worth seeing.
    testWidgets("leaves a tablet's chat showing beside it", (tester) async {
      await open(tester, const Size(800, 900));

      expect(tester.getSize(find.byType(Drawer)).width, lessThan(800));
    });

    // `claimed` is the half the press cannot see: Android forwards one only
    // while the framework has asked for it, and an open drawer does not ask by
    // itself. Without it the app closes on a phone and the rest still passes.
    testWidgets("the back key closes it rather than the app", (tester) async {
      final claimed = frameworkHandlesBack(tester);
      await open(tester, const Size(400, 900));
      expect(find.byType(Sidebar), findsOneWidget);
      expect(claimed.last, isTrue);

      expect(await pressBack(tester), isTrue);

      expect(find.byType(Sidebar), findsNothing);
      expect(claimed.last, isFalse);
    });

    // Shut, there is nothing to close, and back is the app's to answer.
    testWidgets("and is not in the way when it is shut", (tester) async {
      await pumpAt(tester, const Size(400, 900));

      expect(await pressBack(tester), isFalse);
    });
  });

  group("the shortcuts", () {
    Future<void> chord(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool shift = false,
      bool alt = false,
    }) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(key);
      if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleIo(tester);
    }

    testWidgets("Ctrl+N leaves the open chat for the default project's "
        "new-chat screen", (tester) async {
      await pumpAt(tester, const Size(1200, 800));
      await io(tester, () => app.openSomeChat());
      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject(AnonymousProject().dir));
      await settleIo(tester);

      await chord(tester, LogicalKeyboardKey.keyN);

      expect(app.container.read(selectedChatIdProvider), isNull);
      expect(app.container.read(selectedProjectProvider), localProject(null));
    });

    testWidgets("Ctrl+Shift+N is a new chat in the anonymous project", (
      tester,
    ) async {
      await pumpAt(tester, const Size(1200, 800));

      await chord(tester, LogicalKeyboardKey.keyN, shift: true);

      expect(
        app.container.read(selectedProjectProvider),
        localProject(AnonymousProject().dir),
      );
    });

    testWidgets("Ctrl+Alt+N is a new chat in My Team", (tester) async {
      await pumpAt(tester, const Size(1200, 800));

      await chord(tester, LogicalKeyboardKey.keyN, alt: true);

      expect(
        app.container.read(selectedProjectProvider),
        localProject(omadaBaseProject),
      );
    });

    testWidgets("Ctrl+Shift+P pins the open chat, and again unpins it", (
      tester,
    ) async {
      await pumpAt(tester, const Size(1200, 800));
      final chat = await io(tester, () => app.openSomeChat());
      await settleIo(tester);

      Future<bool> pinned() async => (await io(
        tester,
        () => app.repo.openChat(chat.state.id),
      )).state.pinned;

      await chord(tester, LogicalKeyboardKey.keyP, shift: true);
      await pumpUntil(tester, find.text(pinnedHeading.english));
      expect(await pinned(), isTrue);

      await chord(tester, LogicalKeyboardKey.keyP, shift: true);
      await settleUntil(
        tester,
        () => find.text(pinnedHeading.english).evaluate().isEmpty,
        what: "the pinned heading going",
      );
      expect(await pinned(), isFalse);
    });

    testWidgets("Ctrl+Alt+S hides the docked sidebar, and again shows it", (
      tester,
    ) async {
      await pumpAt(tester, const Size(1200, 800));

      await chord(tester, LogicalKeyboardKey.keyS, alt: true);
      expect(find.byType(Sidebar), findsNothing);
      expect(find.byTooltip("Show sidebar"), findsOneWidget);

      await chord(tester, LogicalKeyboardKey.keyS, alt: true);
      expect(find.byType(Sidebar), findsOneWidget);
    });

    testWidgets("the tutorial owns the keyboard while it runs", (tester) async {
      await pumpAt(tester, const Size(1200, 800), tutorialFinished: false);
      expect(find.byType(TutorialGuide), findsOneWidget);

      await io(tester, () => app.openSomeChat());
      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject(AnonymousProject().dir));
      await settleIo(tester);

      await chord(tester, LogicalKeyboardKey.keyN);

      expect(app.container.read(selectedChatIdProvider), isNotNull);
      expect(
        app.container.read(selectedProjectProvider),
        localProject(AnonymousProject().dir),
      );

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, "Skip"));
      await settleIo(tester);
      expect(find.byType(TutorialGuide), findsNothing);
      expect(app.container.read(appSettingsProvider).tutorialFinished, isTrue);
    });
  });

  group("the sidebar frame", () {
    testWidgets("hidden, the chat's bar has the way to show it again", (
      tester,
    ) async {
      await pumpAt(tester, const Size(1200, 800));
      expect(find.byTooltip("Show sidebar"), findsNothing);

      app.container.read(sidebarShownProvider.notifier).set(false);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip("Show sidebar"));
      await tester.pumpAndSettle();

      expect(find.byType(Sidebar), findsOneWidget);
      expect(app.container.read(sidebarShownProvider), isTrue);
    });

    // The chat pane is the same widget docked, hidden and as a drawer's page,
    // so what is typed into it survives all three.
    testWidgets("the chat pane keeps its state through a toggle and a resize", (
      tester,
    ) async {
      await pumpAt(tester, const Size(1200, 800));
      await tester.enterText(find.byType(TextField).last, "half a thought");

      app.container.read(sidebarShownProvider.notifier).set(false);
      await tester.pumpAndSettle();
      useWindow(tester, const Size(500, 900));
      await tester.pumpAndSettle();

      expect(find.text("half a thought"), findsOneWidget);
    });
  });

  // macOS, over a menu bar that keeps what it was shown; the variant sets the
  // platform and puts it back, which flutter_test checks before a tear-down.
  group("the menu bar", () {
    final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
    late FakeAppMenus menus;

    Future<void> pumpMac(WidgetTester tester) async {
      menus = FakeAppMenus();
      app.dispose();
      app = TestApp.create(menus: menus);
      await pumpAt(tester, const Size(1200, 800));
    }

    testWidgets("holds the sidebar's app pages, which leave the sidebar", (
      tester,
    ) async {
      await pumpMac(tester);

      expect(menus.shown, contains("Settings…"));
      expect(menus.shown, isNot(contains("Profile…")));
      expect(menus.shown, contains("Marketplace…"));
      expect(find.text("Marketplace"), findsNothing);
    }, variant: mac);

    testWidgets("puts new chat beside the sidebar's search, as elsewhere", (
      tester,
    ) async {
      await pumpMac(tester);

      expect(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.byTooltip("New chat"),
        ),
        findsOneWidget,
      );
    }, variant: mac);

    testWidgets("greys the chat's commands until there is a chat open", (
      tester,
    ) async {
      await pumpMac(tester);
      expect(menus.shown["Pin Chat"]!.enabled, isFalse);

      await io(tester, () => app.openSomeChat());
      await settleIo(tester);

      expect(menus.shown["Pin Chat"]!.enabled, isTrue);
    }, variant: mac);

    testWidgets("an item runs its command", (tester) async {
      await pumpMac(tester);

      menus.pick("Hide Sidebar");
      await tester.pumpAndSettle();

      expect(find.byType(Sidebar), findsNothing);
      expect(menus.shown, contains("Show Sidebar"));
    }, variant: mac);

    testWidgets("Voice Mode makes its chat with the screen's settings", (
      tester,
    ) async {
      menus = FakeAppMenus();
      app.dispose();
      app = TestApp.create(menus: menus, voiceModels: voiceModelIds);
      await pumpAt(tester, const Size(1200, 800));
      await io(tester, () async {
        await app.pickVoiceModels();
        app.container.read(newChatSessionProvider).meta.value = ChatMeta(
          memoryOff: true,
        );
      });
      await tester.pumpAndSettle();

      expect(menus.shown["Voice Mode"]!.enabled, isTrue);
      menus.pick("Voice Mode");
      await pumpUntil(tester, find.byType(VoiceDock));
      app.voice.session!.hear("hello");
      // The voiceprint never comes to rest, so no settling: wait for the
      // chat's page to take over from the new-chat screen.
      await pumpUntil(tester, find.byType(ConversationView));

      final id = app.container.read(selectedChatIdProvider)!;
      final meta = await tester.runAsync(() => app.savedMeta(id));
      expect(meta!.memoryOff, isTrue);

      // Done before the test ends: the session's timers are its own to cancel.
      app.container.read(voiceSeatProvider.notifier).close();
      await tester.pump(const Duration(milliseconds: 300));
    }, variant: mac);

    // The menu holds the keys of what it shows: Flutter's handler standing
    // down for them is what keeps a key from running its item twice.
    testWidgets("holds the keys, which Flutter's handler leaves to it", (
      tester,
    ) async {
      await pumpMac(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(handled, isFalse, reason: "left to the menu bar");
      expect(find.byType(Sidebar), findsOneWidget);
    }, variant: mac);

    testWidgets("with no menu bar, Flutter's handler runs the keys", (
      tester,
    ) async {
      await pumpAt(tester, const Size(1200, 800));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(find.byType(Sidebar), findsNothing);
    }, variant: mac);
  });
}
