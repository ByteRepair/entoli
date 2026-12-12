import "dart:convert";
import "dart:io";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/tools/show_card_tool.dart" show ShowCardTool;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/cards/layout.dart";
import "package:entoli_core/model/cards/skill_card.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";
import "builtin_fakes.dart";

const _layout = "<card><text>{place}</text></card>";

PromptDocument _skill({
  Map<String, SkillCard> cards = const {"now": SkillCard(_layout)},
}) => PromptDocument(
  kind: CompletionKind.skill,
  name: "weather-lite",
  frontmatter: {"description": "the weather"},
  body: "Show the now card.",
  cards: cards,
);

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync("show-card"));
  tearDown(() => workspace.deleteSync(recursive: true));

  /// The `show_card` call's result for [args], with the tools offered.
  Future<(ToolResult?, List<String>)> show(
    Map<String, Object?> args, {
    PromptDocument? skill,
  }) async {
    final client = FakeLlmClient([
      [fileCall(showCardToolName, args, id: "c1")],
      [saidOnly("done")],
    ]);
    final events = await BuiltinAgent(
      fs: const LocalFileSystem(),
      session: BuiltinSession(),
      client: client,
      shell: FakeShell((_) => ok("")),
      workspace: workspace.path,
      projectWorkspace: workspace.path,
      model: "fake-model",
      options: const BuiltinOptions(),
      approveMode: ApproveMode.never,
      approve: (_) async => ApprovalResponse.allow,
      answer: (request) async => request.unanswered,
      library: PromptLibrary([skill ?? _skill()]),
    ).run(userMessage("weather?")).toList();
    return (
      events.whereType<ToolResultEvent>().firstOrNull?.result,
      [for (final tool in client.calls.first.tools) tool.name],
    );
  }

  test("is offered only where a skill has a card", () async {
    expect(
      (await show({}, skill: _skill(cards: {}))).$2,
      isNot(contains(showCardToolName)),
    );
    expect((await show({})).$2, contains(showCardToolName));
  });

  test("shows inline data with the layout on the card", () async {
    final (result, _) = await show({
      "skill": "weather-lite",
      "card": "now",
      "data": {"place": "Erimi"},
    });

    expect(
      result!.card,
      const ToolCard(
        kind: "skill.weather-lite.now",
        data: {"place": "Erimi"},
        layout: _layout,
      ),
    );
  });

  test("shows the data a script wrote to a file", () async {
    File(
      p.join(workspace.path, "now.json"),
    ).writeAsStringSync(jsonEncode({"place": "Limassol"}));

    final (result, _) = await show({
      "skill": "weather-lite",
      "card": "now",
      "file": "now.json",
    });

    expect(result!.card!.data, {"place": "Limassol"});
  });

  test("holds inline data to the size a card may be", () async {
    final (result, _) = await show({
      "skill": "weather-lite",
      "card": "now",
      "data": {"place": "x" * (ShowCardTool.maxDataBytes + 1)},
    });

    expect(result!.card, isNull);
    expect(result.exceptionInfo, contains("KB a card holds"));
  });

  test("tells the model what the data is missing, and shows nothing", () async {
    final (result, _) = await show({
      "skill": "weather-lite",
      "card": "now",
      "data": {"town": "Erimi"},
    });

    expect(result!.card, isNull);
    expect(result.exceptionInfo, contains("`place`"));
  });

  test("refuses both a file and data", () async {
    final (result, _) = await show({
      "skill": "weather-lite",
      "card": "now",
      "file": "now.json",
      "data": {"place": "Erimi"},
    });

    expect(result!.card, isNull);
    expect(result.returnCode, isNot(0));
  });

  test("names the cards there are for one there is not", () async {
    final (result, _) = await show({"skill": "weather-lite", "card": "week"});

    expect(result!.exceptionInfo, contains("`weather-lite` `now`"));
  });
}
