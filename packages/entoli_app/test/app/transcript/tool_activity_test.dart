import "package:flutter_riverpod/misc.dart"
    show ProviderListenable, ProviderOrFamily;
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/transcript/activities/catalog.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/transcript/message.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/translation.dart";

void main() {
  // A UI is paired with its tool by the name alone, so a rename on either
  // side leaves a UI drawing nothing.
  test("every tool UI names a tool there is", () {
    final tools = {for (final tool in agentTools(const ToolOffer())) tool.name};
    for (final ui in toolActivities) {
      expect(tools, contains(ui.tool), reason: "${ui.runtimeType}");
    }
  });

  test("one UI per tool", () {
    final names = [for (final ui in toolActivities) ui.tool];
    expect(names.toSet().length, names.length);
  });

  test("a tool with no UI of its own gets the defaults", () {
    final ui = toolActivityFor("memory_save");
    expect(
      ui.approval(AppLanguage.english.translations).$2,
      "Allow memory_save?",
    );
    expect(ui.important(const Run(chatId: "c", callId: "x")), isFalse);
  });

  group("a result with a card", () {
    const card = ToolCard(kind: "entoli.weather", data: {});

    List<MessageBlock> blocksOf(
      int returnCode, {
      ToolCard card = card,
      MessageMoment moment = MessageMoment.still,
    }) => MessageLayout(
      Message(
        id: "m",
        role: MessageRole.assistant,
        createdAt: DateTime(2026),
        parts: [
          const ToolCallPart(
            toolCall: ToolCall(id: "w1", name: "weather", argumentsJson: "{}"),
          ),
          ToolResultPart(
            result: ToolResult(
              callId: "w1",
              returnCode: returnCode,
              output: "",
              card: card,
            ),
          ),
        ],
      ),
      chatId: "c",
      catalog: const TranscriptActivities(),
    ).blocks(_NoSettings(), moment);

    test("is drawn as the card, on a row of its own", () {
      final [block] = blocksOf(0);

      final node = (block as ActivityBlock).node;
      expect(node, isA<CardNode>());
      expect((node as CardNode).label, isA<LabelNode>());
    });

    test("is drawn as the label where the call failed", () {
      final [block] = blocksOf(1);

      expect((block as ActivityBlock).node, isA<LabelNode>());
    });

    test("carries a dynamic card's state, and moves it by its call", () async {
      final moves = <(String, Map<String, dynamic>?)>[];
      final [block] = blocksOf(
        0,
        card: const ToolCard(
          kind: "book.pager",
          data: {"page": 1},
          layout: "<card/>",
          script: "function update(data, event) return data end",
        ),
        moment: MessageMoment(
          cardStates: CardStates.none.moved("w1", {"page": 3})!,
          writeCard: (callId, state) async => moves.add((callId, state)),
        ),
      );

      final node = (block as ActivityBlock).node as CardNode;
      expect(node.state, {"page": 3});
      await node.write!({"page": 4});
      final [(callId, state)] = moves;
      expect(callId, "w1");
      expect(state, {"page": 4});
    });

    test("does not move a card that has no script", () {
      final [block] = blocksOf(
        0,
        moment: MessageMoment(writeCard: (_, _) async {}),
      );

      expect(((block as ActivityBlock).node as CardNode).write, isNull);
    });
  });

  group("a call with a card", () {
    const callCard = ToolCard(
      kind: "entoli.plan",
      data: {"plan": "- [ ] one\n"},
    );
    const resultCard = ToolCard(kind: "entoli.weather", data: {});

    List<MessageBlock> blocksOf({ToolResult? result}) => MessageLayout(
      Message(
        id: "m",
        role: MessageRole.assistant,
        createdAt: DateTime(2026),
        parts: [
          const ToolCallPart(
            toolCall: ToolCall(
              id: "pp",
              name: presentPlanToolName,
              argumentsJson: "{}",
              card: callCard,
            ),
          ),
          if (result != null) ToolResultPart(result: result),
        ],
      ),
      chatId: "c",
      catalog: const TranscriptActivities(),
    ).blocks(_NoSettings(), MessageMoment.still);

    test("is drawn while the call is still running", () {
      final [block] = blocksOf();

      final node = (block as ActivityBlock).node;
      expect(node, isA<CardNode>());
      expect((node as CardNode).card, callCard);
      expect((node.label as LabelNode).text, "Presenting the plan");
    });

    test("stands after a result that carries none", () {
      final [block] = blocksOf(
        result: const ToolResult(callId: "pp", returnCode: 0, output: "Go"),
      );

      final node = (block as ActivityBlock).node as CardNode;
      expect(node.card, callCard);
      expect((node.label as LabelNode).text, "Plan");
    });

    test("gives way to the result's own card", () {
      final [block] = blocksOf(
        result: const ToolResult(
          callId: "pp",
          returnCode: 0,
          output: "",
          card: resultCard,
        ),
      );

      expect(((block as ActivityBlock).node as CardNode).card, resultCard);
    });

    test("is dropped where the call failed", () {
      final [block] = blocksOf(
        result: const ToolResult(callId: "pp", returnCode: -1, output: ""),
      );

      expect((block as ActivityBlock).node, isA<LabelNode>());
    });
  });
}

class _NoSettings implements SettingReader {
  @override
  T watch<T>(ProviderListenable<T> provider) =>
      identical(provider, translationProvider)
      ? AppLanguage.english.translations as T
      : throw UnsupportedError("");

  @override
  T read<T>(ProviderListenable<T> provider) => throw UnsupportedError("");

  @override
  void invalidate(ProviderOrFamily provider) => throw UnsupportedError("");
}
