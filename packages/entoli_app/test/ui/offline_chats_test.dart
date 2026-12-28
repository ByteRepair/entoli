import "dart:async";

import "package:entoli_app/app/chat/chat_providers.dart";
import "package:entoli_app/app/chat_edits.dart";
import "package:entoli_app/app/chat_settings_draft.dart";
import "package:entoli_app/app/selection.dart";
import "package:entoli_app/data/sync/sync_hub.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/chat_settings_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/imported_bar.dart";
import "package:entoli_app/ui/chat/widgets/view_only_bar.dart";
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_app/providers.dart" hide RemoteChats;
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart" show RemoteChats;
import "package:entoli_core/model/models.dart" show Chat, ChatState;
import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart" show FakeCopiesInProgress, FakeRemoteChats;
import "../harness.dart";

void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  RemoteChatEntry entry({
    required bool online,
    bool kept = true,
    bool local = false,
    bool running = false,
    DateTime? expires,
  }) => RemoteChatEntry(
    chatId: "c",
    deviceId: "desk",
    deviceName: "Desktop",
    state: makeState("c").copyWith(tempTtlExpiresAt: expires),
    online: online,
    running: running,
    kept: kept,
    local: local,
  );

  Future<void> openSidebar(WidgetTester tester, RemoteChatEntry chat) async {
    app = TestApp.create(remotes: [chat]);
    app.listDevicesApart();
    app.container.read(selectedProjectProvider.notifier).select((
      device: "desk",
      project: null,
    ));
    await app.pump(tester, Scaffold(body: Sidebar(data: app.sidebarData)));
  }

  final badge = find.byIcon(Icons.sync);
  final hourglass = find.byIcon(Icons.hourglass_empty);

  testWidgets("a kept chat has a badge, ahead of the hourglass", (
    tester,
  ) async {
    await openSidebar(tester, entry(online: true, expires: DateTime.utc(2100)));
    expect(
      tester.getCenter(badge).dx,
      lessThan(tester.getCenter(hourglass).dx),
    );
  });

  testWidgets("a chat not kept has none", (tester) async {
    await openSidebar(tester, entry(online: true, kept: false));
    expect(badge, findsNothing);
  });

  testWidgets("a mirror with a turn running spins in its row", (tester) async {
    await openSidebar(tester, entry(online: true));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    final remotes =
        app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats;
    remotes.set([entry(online: true, running: true)]);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets("a copy in use is not called offline", (tester) async {
    await openSidebar(tester, entry(online: false, local: true));
    expect(find.text("Test chat c"), findsOneWidget);
    expect(find.text("offline"), findsNothing);
  });

  testWidgets("a chat not kept goes with its device, once it is not the one "
      "being read", (tester) async {
    await openSidebar(tester, entry(online: false, kept: false));
    expect(find.text("offline"), findsNothing);

    final reading = app.container.read(selectedChatIdProvider.notifier);
    reading.select("c");
    await tester.pump();
    expect(find.text("offline"), findsOneWidget);

    reading.select(null);
    await tester.pump();
    expect(find.text("offline"), findsNothing);
  });

  testWidgets("a copy in use is typed into like a chat of this device's", (
    tester,
  ) async {
    app = TestApp.create(remotes: [entry(online: false, local: true)]);
    await io(tester, () => app.store.saveState(entry(online: false).state));
    app.container.read(selectedChatIdProvider.notifier).select("c");
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await pumpUntil(tester, find.byType(MirrorStrip));
    expect(find.byType(MirrorStrip), findsOneWidget);
    expect(find.textContaining("Desktop"), findsOneWidget);
  });

  testWidgets("a chat becoming a kept one says how far it has got", (
    tester,
  ) async {
    final mirror = entry(online: true, kept: false);
    app = TestApp.create(
      remotes: [mirror],
      mirrors: {"c": ChatViewState(chat: Chat(state: mirror.state))},
    );
    final remotes =
        app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats;
    final copies =
        app.container.read(copyProgressProvider.notifier)
            as FakeCopiesInProgress;
    app.container.read(selectedChatIdProvider.notifier).select("c");
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.text("On Desktop"));

    for (final (direction, said) in [
      (TransferDirection.download, "Downloading"),
      (TransferDirection.upload, "Uploading"),
    ]) {
      copies.set({"c": (direction: direction, percent: 42)});
      await tester.pump();
      expect(find.text("Syncing chat: $said 42%"), findsOneWidget);
    }

    remotes.set([entry(online: true)]);
    copies.set(const {});
    await tester.pump();
    expect(find.text("On Desktop, available offline"), findsOneWidget);
  });

  testWidgets("a message half typed outlives its chat's device coming back", (
    tester,
  ) async {
    final copy = entry(online: false, local: true);
    final mirror = entry(online: true);
    app = TestApp.create(
      remotes: [copy],
      mirrors: {"c": ChatViewState(chat: Chat(state: copy.state))},
    );
    final remotes =
        app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats;
    await io(tester, () => app.store.saveState(copy.state));
    app.container.read(selectedChatIdProvider.notifier).select("c");
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    final field = find.descendant(
      of: find.byType(Composer),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, "half a mess");

    for (final now in [mirror, copy]) {
      remotes.set([now]);
      final strip = find.textContaining(
        now.local ? "Available offline" : "On Desktop",
      );
      await pumpUntil(tester, strip);
      expect(strip, findsOneWidget);
      expect(tester.widget<EditableText>(field).controller.text, "half a mess");
    }
  });

  testWidgets("a copy of an imported chat is enabled on its own device", (
    tester,
  ) async {
    final copy = entry(online: false, local: true);
    app = TestApp.create(remotes: [copy]);
    await io(
      tester,
      () => app.store.saveState(copy.state.copyWith(imported: true)),
    );
    app.container.read(selectedChatIdProvider.notifier).select("c");
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(ImportedBar));
    expect(find.byType(ImportedBar), findsOneWidget);
    expect(find.text("Enable Chat"), findsNothing);
  });

  testWidgets("a copy in use is not offered Share, which its device does", (
    tester,
  ) async {
    useWindow(tester, const Size(800, 2000));
    final chat = entry(online: false, local: true);
    app = TestApp.create(remotes: [chat]);
    await io(tester, () => app.store.saveState(chat.state));
    await app.pump(tester, const ChatSettingsPage(chatId: "c"));
    await settleIo(tester);
    expect(find.text("Context"), findsOneWidget);
    expect(find.text("Share"), findsNothing);
  });

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, "Save"));
    final page = tester.widget<DiscardGuard>(find.byType(DiscardGuard));
    await settleUntil(tester, () => !page.edited(), what: "the save");
  }

  testWidgets("settings half changed are not saved to the other device", (
    tester,
  ) async {
    useWindow(tester, const Size(800, 2000));
    final copy = entry(online: false, local: true);
    app = TestApp.create(remotes: [copy]);
    await io(tester, () => app.store.saveState(copy.state));
    await app.pump(tester, const ChatSettingsPage(chatId: "c"));
    await settleIo(tester);
    await tester.tap(find.text("On").first);
    await tester.pump();
    bool edited() =>
        tester.widget<DiscardGuard>(find.byType(DiscardGuard)).edited();
    expect(edited(), isTrue);

    (app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats).set([
      entry(online: true),
    ]);
    await settleIo(tester);
    expect(edited(), isFalse);
  });

  test(
    "a mirror's settings are saved over its title, not its copy's",
    () async {
      app = TestApp.create(remotes: [entry(online: true)]);
      await app.store.saveState(makeState("c").copyWith(title: "Untitled"));
      final home = _Home(makeState("c").copyWith(title: "Named"));
      app.repo.remote = home;
      final editor = app.container.read(chatSettingsEditorProvider);
      final draft = await editor.load("c");
      await editor.save(draft);
      draft.dispose();
      expect(home.state.title, "Named");
    },
  );

  test("a copy pinned from its row stays in its project here", () async {
    final copy = entry(online: false, local: true);
    app = TestApp.create(remotes: [copy]);
    final project = const OfflineProject("desk", "work").name;
    await app.store.saveState(copy.state.copyWith(project: project));
    app.container.read(selectedChatIdProvider.notifier).select("c");
    final loaded = Completer<void>();
    final chat = app.container.listen(chatDataViewProvider("c"), (_, now) {
      if (now.chat != null && !loaded.isCompleted) loaded.complete();
    });
    if (chat.read().chat == null) await loaded.future;
    // The row's is as its home device has it.
    await app.container
        .read(chatEditsProvider)
        .setPinned(copy.state.copyWith(project: "work"), true);
    expect(chat.read().chat!.state.pinned, isTrue);
    expect(chat.read().chat!.state.project, project);
  });

  testWidgets("keeping a chat offline is off, on or left to the device", (
    tester,
  ) async {
    useWindow(tester, const Size(800, 2000));
    app = TestApp.create();
    final id = (await io(tester, () => app.seedChat(title: "c"))).state.id;
    await app.pump(tester, ChatSettingsPage(chatId: id));
    await settleIo(tester);

    Future<bool?> pick(String label) async {
      final choice = find.descendant(
        of: find.ancestor(
          of: find.text("Default"),
          matching: find.byWidgetPredicate((w) => w is SegmentedButton),
        ),
        matching: find.text(label),
      );
      await tester.tap(choice.first);
      await tester.pump();
      await save(tester);
      return (await io(tester, () => app.savedMeta(id))).keepOffline;
    }

    expect(await pick("On"), isTrue);
    expect(await pick("Off"), isFalse);
    expect(await pick("Default"), isNull);
  });

  testWidgets("an anonymous chat is not asked, and what it said stays", (
    tester,
  ) async {
    useWindow(tester, const Size(800, 2000));
    app = TestApp.create();
    final id = (await io(tester, () async {
      final chat = await app.repo.createChat(title: "c", project: "anonymous");
      await app.repo.saveMeta(chat.state.id, ChatMeta(keepOffline: true));
      return chat;
    })).state.id;
    await app.pump(tester, ChatSettingsPage(chatId: id));
    await settleIo(tester);
    expect(find.text("Delete after"), findsWidgets);
    expect(find.text("Keep Chat Offline"), findsNothing);

    await tester.tap(find.byType(DropdownButtonFormField<TempChatTtl?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Off").last);
    await tester.pumpAndSettle();
    await save(tester);

    await io(tester, () => app.repo.moveChat(id, null));
    final meta = await io(tester, () => app.savedMeta(id));
    expect(meta.tempChatTtl, TempChatTtl.off);
    expect(meta.keepOffline, isTrue);
  });
}

class _Home extends Fake implements RemoteChats {
  _Home(this.state);

  ChatState state;

  @override
  ChatState stateOf(String chatId) => state;

  @override
  String? homeOf(String chatId) => "desk";

  @override
  Chat chatOf(String chatId) => Chat(state: state);

  @override
  ChatMeta metaOf(String chatId) => ChatMeta();

  @override
  Future<void> saveMeta(String chatId, ChatMeta meta) async {}

  @override
  Future<ChatState> saveState(
    ChatState state, {
    required bool reanchor,
  }) async => this.state = state;
}
