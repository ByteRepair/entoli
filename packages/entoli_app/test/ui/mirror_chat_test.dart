import "dart:io";

import "package:file/local.dart";
import "package:flutter/material.dart";
import "package:re_editor/re_editor.dart";
import "package:entoli_app/ui/chat/chat_workspace_page.dart";
import "package:entoli_core/model/confined_workspace.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/chat/chat_settings_page.dart";
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart"
    show RemoteChats, RemoteWriteFailed;
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/view_only_bar.dart";
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_app/providers.dart" hide RemoteChats;
import "package:entoli_app/ui/selection.dart";

import "../fakes.dart";
import "../harness.dart";

/// A chat whose home device is somewhere else: its writes go there.
void main() {
  const chatId = "remote-1";

  final state = ChatState(
    id: chatId,
    title: "On the desktop",
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 2),
  );

  final chat = Chat(
    state: state,
    messages: [
      Message(
        id: "m1",
        role: MessageRole.user,
        createdAt: DateTime.utc(2026, 1, 1),
        parts: [TextPart(text: "said at home")],
      ),
      Message(
        id: "r1",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026, 1, 1),
        parts: [TextPart(text: "answered at home")],
      ),
    ],
  );

  RemoteChatEntry entry({required bool online, bool omada = false}) =>
      RemoteChatEntry(
        chatId: chatId,
        deviceId: "device-1",
        deviceName: "Desktop",
        state: state,
        online: online,
        omada: omada,
      );

  TestApp appWith({
    required bool online,
    bool omada = false,
    bool running = false,
    List<ToolApproval> approvals = const [],
    List<AskRequest> questions = const [],
    Workspace? files,
  }) => TestApp.create(
    remoteWorkspace: files,
    remotes: [entry(online: online, omada: omada)],
    mirrors: {
      chatId: ChatViewState(
        chat: chat,
        isRunning: running,
        approvals: {"r1": approvals},
        questions: {"r1": questions},
        status: online
            ? null
            : "Device offline. Showing the last synced content.",
      ),
    },
  );

  late TestApp app;
  tearDown(() => app.dispose());

  Future<void> openMirror(WidgetTester tester, {bool running = false}) async {
    app.container.read(selectedChatIdProvider.notifier).select(chatId);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(MirrorStrip));
    // A running turn ends in a caret, which never comes to rest.
    if (!running) await settleIo(tester);
  }

  group("the page", () {
    // A paired device is the user's own: following its chat is all it takes.
    testWidgets("online it is a chat like a local one, a composer and edits", (
      tester,
    ) async {
      app = appWith(online: true);
      await openMirror(tester);

      expect(find.text("said at home"), findsOneWidget);
      expect(find.byType(Composer), findsOneWidget);
      expect(find.byType(ViewOnlyBar), findsNothing);
      expect(find.byTooltip("Edit"), findsWidgets);
      expect(find.byTooltip("Regenerate"), findsWidgets);
    });

    testWidgets("the strip under the title bar names the device, and the "
        "title does not", (tester) async {
      app = appWith(online: true);
      await openMirror(tester);

      expect(find.text("On Desktop"), findsOneWidget);
      expect(find.text("Desktop"), findsNothing);
      // A row of its own, under the title bar: nothing it covers.
      expect(
        tester.getRect(find.byType(MirrorStrip)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(Scrollable).first).top),
      );
    });

    testWidgets("the title bar opens the chat's settings, less what is the "
        "device's own", (tester) async {
      app = appWith(online: true);
      await openMirror(tester);

      await tester.tap(find.text("On the desktop"));
      await settleIo(tester);
      expect(find.byType(ChatSettingsPage), findsOneWidget);
      expect(find.text("This chat is stored on Desktop."), findsOneWidget);
      expect(find.text("Context"), findsOneWidget);
      expect(find.text("Chat workspace"), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text("Delete Chat"),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ChatSettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text("Delete Chat"), findsOneWidget);
      // Its providers are the home device's.
      expect(find.text("LLM"), findsNothing);
    });

    testWidgets("its files open under the strip and save to the device, and "
        "are only read once it goes away", (tester) async {
      final disk = tempDir();
      final notes = File("${disk.path}/notes.txt")
        ..writeAsStringSync("from home");
      app = appWith(
        online: true,
        files: ConfinedWorkspace(
          const LocalFileSystem(),
          disk.path,
          maxFileBytes: 1024,
        ),
      );
      await app.pump(
        tester,
        const ChatWorkspacePage(chatId: chatId, project: null),
        settle: false,
      );
      await pumpUntil(tester, find.text("notes.txt"));
      expect(find.text("On Desktop"), findsOneWidget);

      // Another app has no file of this device's to be handed.
      await tester.tap(find.byTooltip("More"));
      await tester.pumpAndSettle();
      expect(find.text("Open in another app"), findsNothing);
      expect(find.text("Rename…"), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await tester.tap(find.text("notes.txt"));
      await settleIo(tester);
      expect(find.text("On Desktop"), findsOneWidget);
      await tester.tap(find.byTooltip("Edit"));
      await tester.pump();
      tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!.text =
          "from here";
      await tester.pump();
      await tester.tap(find.byTooltip("Save"));
      await settleIo(tester);
      expect(notes.readAsStringSync(), "from here");

      await tester.tap(find.byTooltip("Preview"));
      (app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats).set(
        [entry(online: false)],
      );
      await settleIo(tester);
      expect(find.text("Desktop is offline"), findsOneWidget);
      expect(find.byType(CodeEditor), findsOneWidget);
      expect(find.byTooltip("Edit"), findsNothing);
      expect(find.byTooltip("New file"), findsNothing);
    });

    testWidgets("offline the settings are read, not written", (tester) async {
      app = appWith(online: false);
      await openMirror(tester);

      await tester.tap(find.text("On the desktop"));
      await settleIo(tester);
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, "Save"),
      );
      expect(save.onPressed, isNull);
      expect(find.text("Delete Chat"), findsNothing);
    });

    testWidgets("the settings are read again when the device comes back", (
      tester,
    ) async {
      app = appWith(online: false);
      await openMirror(tester);
      await tester.tap(find.text("On the desktop"));
      await settleIo(tester);
      expect(
        find.text(approveModeLabels[ApproveMode.never]!.english),
        findsNothing,
      );

      // Changed at home while this device was not hearing it.
      await io(
        tester,
        () =>
            app.seedChatMeta(chatId, ChatMeta(approveMode: ApproveMode.never)),
      );
      (app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats).set(
        [entry(online: true)],
      );
      // The page reads the settings again on the flip: wait for the read.
      await pumpUntil(
        tester,
        find.text(approveModeLabels[ApproveMode.never]!.english),
      );

      expect(
        find.text(approveModeLabels[ApproveMode.never]!.english),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text("Delete Chat"),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ChatSettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text("Delete Chat"), findsOneWidget);
    });

    testWidgets("offline it is a snapshot: said twice, and nothing to type or "
        "change", (tester) async {
      app = appWith(online: false);
      await openMirror(tester);

      expect(find.text("Desktop is offline"), findsOneWidget);
      expect(
        find.text("Device offline. Showing the last synced content."),
        findsOneWidget,
      );
      expect(find.byType(Composer), findsNothing);
      expect(find.byTooltip("Edit"), findsNothing);
      // The point of keeping the snapshot: it is still readable.
      expect(find.text("answered at home"), findsOneWidget);
    });

    testWidgets(
      "the composer goes as its device does, and comes back with it",
      (tester) async {
        app = appWith(online: true);
        await openMirror(tester);
        final remotes =
            app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats;

        remotes.set([entry(online: false)]);
        await settleIo(tester);
        expect(find.byType(Composer), findsNothing);
        expect(find.byType(ViewOnlyBar), findsOneWidget);
        expect(find.byTooltip("Edit"), findsNothing);

        remotes.set([entry(online: true)]);
        await settleIo(tester);
        expect(find.byType(Composer), findsOneWidget);
        expect(find.byTooltip("Edit"), findsWidgets);
      },
    );

    testWidgets("a command waiting to be allowed is drawn here", (
      tester,
    ) async {
      app = appWith(
        online: true,
        running: true,
        approvals: const [
          ToolApproval(id: "a1", toolName: "bash", argumentsText: "rm -rf /"),
        ],
      );
      await openMirror(tester, running: true);

      await pumpUntil(tester, find.textContaining("rm -rf /"));
      expect(find.textContaining("rm -rf /"), findsOneWidget);
    });

    testWidgets("a question takes the composer's place, as it does at home", (
      tester,
    ) async {
      app = appWith(
        online: true,
        running: true,
        questions: [
          const AskRequest(
            id: "q1",
            questions: [
              AskQuestion(
                question: "Which one?",
                options: [
                  AskOption(label: "This one"),
                  AskOption(label: "That one"),
                ],
              ),
            ],
          ),
        ],
      );
      await openMirror(tester, running: true);

      await pumpUntil(tester, find.text("Which one?"));
      expect(find.byType(Composer), findsNothing);
    });
  });

  group("the sidebar", () {
    /// The switcher, then the paired device's default project in it — which
    /// is the device's name alone, since its default project has no name.
    Future<void> pickRemote(WidgetTester tester) async {
      app.listDevicesApart();
      await app.pump(tester, Sidebar(data: app.sidebarData));
      await settleIo(tester);
      await tester.tap(find.byIcon(Icons.unfold_more));
      await settleIo(tester);
      await tester.tap(find.text("Desktop").last);
      await settleIo(tester);
    }

    Future<void> leftOpen(WidgetTester tester) async {
      app = appWith(online: false);
      app.container.read(selectedProjectProvider.notifier).select((
        device: "device-1",
        project: null,
      ));
      app.container.read(selectedChatIdProvider.notifier).select(chatId);
      await app.pump(tester, Sidebar(data: app.sidebarData));
      await settleIo(tester);
    }

    testWidgets("its name is styled by Omada on the device, not here", (
      tester,
    ) async {
      FontStyle? style() => tester
          .widget<Text>(
            find.descendant(
              of: find.byTooltip("Switch project"),
              matching: find.text("Desktop"),
            ),
          )
          .style
          ?.fontStyle;
      for (final omada in [true, false]) {
        app = appWith(online: true, omada: omada);
        await pickRemote(tester);
        expect(style() == FontStyle.italic, omada);
        app.dispose();
      }
      app = appWith(online: true);
    });

    testWidgets("picking it lists that device's chats", (tester) async {
      app = appWith(online: true);
      await pickRemote(tester);

      expect(find.text("On the desktop"), findsOneWidget);
    });

    testWidgets("a row says when the device is gone", (tester) async {
      await leftOpen(tester);

      expect(find.text("On the desktop"), findsOneWidget);
      expect(find.text("offline"), findsOneWidget);
    });

    testWidgets("a remote row's menu is a local one's, less the move", (
      tester,
    ) async {
      app = appWith(online: true);
      await pickRemote(tester);

      await tester.longPress(find.text("On the desktop"));
      await settleIo(tester);
      for (final action in ["Pin", "Rename", "Delete"]) {
        expect(find.text(action), findsOneWidget, reason: action);
      }
      // Where to is a project on the home device.
      expect(find.text("Move to project…"), findsNothing);
    });

    testWidgets("an offline remote row has no menu", (tester) async {
      await leftOpen(tester);

      await tester.longPress(find.text("On the desktop"));
      await settleIo(tester);
      expect(find.byWidgetPredicate((w) => w is PopupMenuItem), findsNothing);
    });

    testWidgets("a write the home device refuses says so", (tester) async {
      app = appWith(online: true);
      app.repo.remote = _RefusingRemote(state);
      await pickRemote(tester);

      await tester.longPress(find.text("On the desktop"));
      await settleIo(tester);
      await tester.tap(find.text("Rename"));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        "Renamed",
      );
      await tester.tap(find.widgetWithText(FilledButton, "Rename"));
      await settleIo(tester);

      expect(find.textContaining("refused the change"), findsOneWidget);
    });

    testWidgets("tapping one selects it", (tester) async {
      app = appWith(online: true);
      await pickRemote(tester);

      await tester.tap(find.text("On the desktop"));
      await settleIo(tester);
      expect(app.container.read(selectedChatIdProvider), chatId);
    });
  });
}

/// A mirror whose home device refuses every write.
class _RefusingRemote extends Fake implements RemoteChats {
  _RefusingRemote(this.state);

  final ChatState state;

  @override
  ChatState? stateOf(String chatId) => chatId == state.id ? state : null;

  @override
  Future<void> retitle(String chatId, String title) async =>
      throw const RemoteWriteFailed("The chat's device refused the change.");
}
