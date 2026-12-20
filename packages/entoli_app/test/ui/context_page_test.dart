import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/edition.dart" show Edition;
import "package:entoli_app/ui/chat/context_page.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Message reply(String id, ContextUsage context, {String? author}) => Message(
    id: id,
    role: MessageRole.assistant,
    createdAt: DateTime.utc(2026),
    author: author,
    context: context,
  );

  testWidgets("a card per participant, with what fills their window", (
    tester,
  ) async {
    final chat = await io(tester, () => app.seedChat());
    await io(
      tester,
      () => app.writeChat(
        chat.copyWith(
          messages: [
            reply(
              "a1",
              const ContextUsage(
                system: 4000,
                tools: 6000,
                profile: 200,
                instructions: 3000,
                chat: 20000,
              ),
            ),
            reply(
              "a2",
              const ContextUsage(system: 100, tools: 100, profile: 0, chat: 50),
              author: "@reviewer",
            ),
          ],
        ),
      ),
    );
    await app.pump(tester, ContextPage(chatId: chat.state.id));
    await pumpUntil(tester, find.text("@reviewer"));

    expect(find.byType(Card), findsNWidgets(2));
    final names = tester
        .widgetList<Text>(find.textContaining(RegExp("^@")))
        .map((t) => t.data);
    expect(names, ["@athena", "@reviewer"]);
    // One bar each, its parts laid end to end and named under it.
    expect(find.text("Instructions"), findsNWidgets(2));
    expect(find.text("3K"), findsOneWidget);
    expect(find.text("Auto-compact 80%"), findsNWidgets(2));
    expect(find.byTooltip("Instructions: 3K tokens"), findsOneWidget);
    expect(find.textContaining("four characters a token"), findsOneWidget);
  });

  testWidgets("nothing measured says so", (tester) async {
    final chat = await io(tester, () => app.seedChat());
    await app.pump(tester, ContextPage(chatId: chat.state.id));

    expect(find.text("Nothing measured yet"), findsOneWidget);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets("a card shows the recorded instruction warnings", (tester) async {
    final chat = await io(tester, () => app.seedChat());
    await io(
      tester,
      () => app.writeChat(
        chat.copyWith(
          messages: [
            reply(
              "a1",
              const ContextUsage(
                system: 4000,
                tools: 6000,
                profile: 200,
                instructions: 3000,
                instructionNotices: [
                  InstructionNotice(
                    path: "/ws/AGENTS.md",
                    kind: InstructionKind.project,
                    outcome: InstructionOutcome.truncated,
                    totalChars: 50000,
                    includedChars: 40000,
                    continueAtLine: 812,
                  ),
                ],
                chat: 20000,
              ),
            ),
          ],
        ),
      ),
    );
    await app.pump(tester, ContextPage(chatId: chat.state.id));
    await pumpUntil(tester, find.text("@athena"));

    final text = find.text(
      "Only the start of AGENTS.md was loaded "
      "(40000 of 50000 characters; read the rest from line 812)",
    );
    expect(text, findsOneWidget);
    expect(find.text("/ws/AGENTS.md"), findsOneWidget);
    final label = tester.widget<Text>(text);
    expect(label.style?.color, Edition.of(tester.element(text)).warning);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });

  testWidgets("a card with nothing loaded shows the error colour", (
    tester,
  ) async {
    final chat = await io(tester, () => app.seedChat());
    await io(
      tester,
      () => app.writeChat(
        chat.copyWith(
          messages: [
            reply(
              "a1",
              const ContextUsage(
                system: 4000,
                tools: 6000,
                profile: 200,
                instructions: 0,
                instructionNotices: [
                  InstructionNotice(
                    path: "/ws/AGENTS.md",
                    kind: InstructionKind.project,
                    outcome: InstructionOutcome.skippedTooLarge,
                    totalChars: 5000000,
                  ),
                ],
                chat: 20000,
              ),
            ),
          ],
        ),
      ),
    );
    await app.pump(tester, ContextPage(chatId: chat.state.id));
    await pumpUntil(tester, find.text("@athena"));

    final text = find.text("AGENTS.md is too large to load (4.8 MB)");
    expect(text, findsOneWidget);
    final label = tester.widget<Text>(text);
    expect(
      label.style?.color,
      Theme.of(tester.element(text)).colorScheme.error,
    );
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });

  testWidgets("a card with no notices has no warning strip", (tester) async {
    final chat = await io(tester, () => app.seedChat());
    await io(
      tester,
      () => app.writeChat(
        chat.copyWith(
          messages: [
            reply(
              "a1",
              const ContextUsage(
                system: 4000,
                tools: 6000,
                profile: 200,
                instructions: 3000,
                chat: 20000,
              ),
            ),
          ],
        ),
      ),
    );
    await app.pump(tester, ContextPage(chatId: chat.state.id));
    await pumpUntil(tester, find.text("@athena"));

    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });
}
