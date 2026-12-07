import "package:flutter_riverpod/misc.dart"
    show ProviderListenable, ProviderOrFamily;
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/transcript/activities/catalog.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/transcript/message.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;

void main() {
  // A UI is paired with its tool by the name alone, so a rename on either
  // side leaves a UI drawing nothing: this is what catches it.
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
    expect(ui.spoken, "Used memory_save");
    expect(ui.approval.$2, "Allow memory_save?");
    expect(ui.important(const Run(chatId: "c", callId: "x")), isFalse);
  });

  group("a result with a card", () {
    const card = ToolCard(kind: "entoli.weather", data: {});

    List<MessageBlock> blocksOf(int returnCode) => MessageLayout(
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
    ).blocks(_NoSettings(), MessageMoment.still);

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
  });
}

/// A reader for activities that read no settings.
class _NoSettings implements SettingReader {
  @override
  T watch<T>(ProviderListenable<T> provider) => throw UnsupportedError("");

  @override
  T read<T>(ProviderListenable<T> provider) => throw UnsupportedError("");

  @override
  void invalidate(ProviderOrFamily provider) => throw UnsupportedError("");
}
