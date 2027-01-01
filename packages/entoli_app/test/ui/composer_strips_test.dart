import "dart:convert";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart" show ToolCallEvent;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/todo.dart" show todoToolName;
import "package:entoli_core/transcript/turn_driver.dart";
import "package:entoli_core/view/chat/widgets/conversation_view.dart";
import "package:entoli_app/ui/chat/widgets/capped_scroll.dart";
import "package:entoli_app/ui/chat/widgets/composer_column.dart";
import "package:entoli_app/ui/chat/widgets/turn_surface.dart";

import "../fakes.dart";
import "../harness.dart";

const _todos = [
  {"content": "Read the parser", "status": "completed"},
  {"content": "Fix the header", "status": "in_progress"},
  {"content": "Run the tests", "status": "pending"},
];

class _Driver implements TurnDriver {
  @override
  bool get waitingEditable => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Message _todoReply() => Message(
  id: "m1",
  role: MessageRole.assistant,
  createdAt: DateTime(2026),
  parts: [
    ToolCallPart(
      toolCall: ToolCall(
        id: "c-todo",
        name: todoToolName,
        argumentsJson: jsonEncode({"todos": _todos}),
      ),
    ),
    const ToolResultPart(
      result: ToolResult(callId: "c-todo", returnCode: 0, output: "edited"),
    ),
  ],
);

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  testWidgets("only one strip's body is open at a time", (tester) async {
    final chat = await io(tester, () => app.repo.createChat());
    final view = ChatViewState(
      chat: Chat(state: chat.state, messages: [_todoReply()]),
      steering: [userMessage("use the other file")],
      isRunning: true,
    );
    await app.pump(
      tester,
      Scaffold(
        body: TurnSurface(
          view: view,
          notifier: _Driver(),
          onWithdrawn: (_) {},
          keyboardUp: false,
        ),
      ),
    );

    // The waiting tray starts open, the task list with its header only.
    expect(find.text("use the other file"), findsOneWidget);
    expect(find.text("Read the parser"), findsNothing);

    await tester.tap(find.text("1/3  "));
    await tester.pumpAndSettle();
    expect(find.text("Read the parser"), findsOneWidget);
    expect(find.text("use the other file"), findsNothing);
    expect(find.text("Waiting to send"), findsOneWidget);

    await tester.tap(find.text("Waiting to send"));
    await tester.pumpAndSettle();
    expect(find.text("use the other file"), findsOneWidget);
    expect(find.text("Read the parser"), findsNothing);
    expect(find.text("1/3  "), findsOneWidget);
  });

  testWidgets(
    "the keyboard folds whichever strip is open, and it stays folded",
    (tester) async {
      final chat = await io(tester, () => app.repo.createChat());
      final view = ChatViewState(
        chat: Chat(state: chat.state, messages: [_todoReply()]),
        isRunning: true,
      );
      final keyboard = ValueNotifier(false);
      addTearDown(keyboard.dispose);
      await app.pump(
        tester,
        Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: keyboard,
            builder: (context, up, _) => TurnSurface(
              view: view,
              notifier: _Driver(),
              onWithdrawn: (_) {},
              keyboardUp: up,
            ),
          ),
        ),
      );

      await tester.tap(find.text("1/3  "));
      await tester.pumpAndSettle();
      expect(find.text("Read the parser"), findsOneWidget);

      keyboard.value = true;
      await tester.pumpAndSettle();
      expect(find.text("Read the parser"), findsNothing);
      expect(find.text("1/3  "), findsOneWidget);

      keyboard.value = false;
      await tester.pumpAndSettle();
      expect(find.text("Read the parser"), findsNothing);

      await tester.tap(find.text("1/3  "));
      await tester.pumpAndSettle();
      expect(find.text("Read the parser"), findsOneWidget);
    },
  );

  testWidgets("the chat page folds a strip when the soft keyboard comes up", (
    tester,
  ) async {
    await heldTurn(
      tester,
      app,
      event: ToolCallEvent(
        ToolCall(
          id: "c-todo",
          name: todoToolName,
          argumentsJson: jsonEncode({"todos": _todos}),
        ),
      ),
      until: find.text("1/3  "),
    );
    await tester.tap(find.text("1/3  "));
    await frames(tester);
    expect(find.text("Read the parser"), findsOneWidget);

    await softKeyboard(tester, up: true);
    await frames(tester);
    expect(find.text("Read the parser"), findsNothing);
    expect(find.text("1/3  "), findsOneWidget);

    await softKeyboard(tester, up: false);
    await frames(tester);
    expect(find.text("Read the parser"), findsNothing);
  });

  testWidgets("the bottom leaves a quarter for the conversation", (
    tester,
  ) async {
    useWindow(tester, const Size(400, 500));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReadableColumn(
            bottom: const ComposerColumn(
              surface: SizedBox(height: 2000, child: Text("strips")),
              composer: SizedBox(height: 100, child: Text("composer")),
            ),
            child: const SizedBox.expand(key: Key("conversation")),
          ),
        ),
      ),
    );

    final height = tester.getSize(find.byType(ReadableColumn)).height;
    expect(
      tester.getSize(find.byKey(const Key("conversation"))).height,
      closeTo(height * ComposerColumn.conversationShare, 0.5),
    );
    expect(
      tester.getSize(find.byType(ComposerColumn)).height,
      closeTo(height * (1 - ComposerColumn.conversationShare), 0.5),
    );
    expect(find.text("composer"), findsOneWidget);
  });

  testWidgets(
    "a composer taller than the share still fits, the strips scroll",
    (tester) async {
      useWindow(tester, const Size(400, 500));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReadableColumn(
              bottom: const ComposerColumn(
                surface: SizedBox(height: 2000, child: Text("strips")),
                composer: SizedBox(height: 450, child: Text("composer")),
              ),
              child: const SizedBox.expand(key: Key("conversation")),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(CappedScroll)).height,
        closeTo(50, 0.5),
      );
      expect(
        tester.getSize(find.byKey(const Key("conversation"))).height,
        closeTo(0, 0.5),
      );
      expect(find.text("composer"), findsOneWidget);
    },
  );
}
