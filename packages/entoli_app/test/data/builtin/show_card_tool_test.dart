import "dart:convert";
import "dart:io";
import "dart:typed_data";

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

  late Map<String, Uint8List> saved;

  Future<String> save(String filename, Uint8List bytes) async {
    final resource = "r${saved.length}-$filename";
    saved[resource] = bytes;
    return resource;
  }

  setUp(() => saved = {});

  Future<(ToolResult?, List<String>)> show(
    Map<String, Object?> args, {
    PromptDocument? skill,
    bool savesResources = true,
    Future<String> Function(String, Uint8List)? saving,
    ApproveMode approveMode = ApproveMode.never,
    ApprovalResponse answer = ApprovalResponse.allow,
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
      approveMode: approveMode,
      approve: (_) async => answer,
      answer: (request) async => request.unanswered,
      library: PromptLibrary([skill ?? _skill()]),
      saveResource: savesResources ? saving ?? save : null,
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

  group("images", () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]);
    const layout = '<card><img src="logo.png"/><img src="{chart}"/></card>';
    final skill = _skill(
      cards: {
        "now": SkillCard(layout, images: {"logo.png": png}),
      },
    );
    Map<String, Object?> args(String chart) => {
      "skill": "weather-lite",
      "card": "now",
      "data": {"chart": chart},
    };
    void write(String path, List<int> bytes) => (File(
      p.join(workspace.path, path),
    )..createSync(recursive: true)).writeAsBytesSync(bytes);

    test(
      "are copied into resources/, the skill's and the workspace's",
      () async {
        write("out/chart.png", png);

        final (result, _) = await show(args("out/chart.png"), skill: skill);

        expect(result!.card!.images, {
          "logo.png": "r0-logo.png",
          "out/chart.png": "r1-chart.png",
        });
        expect(saved.keys, ["r0-logo.png", "r1-chart.png"]);
        expect(result.output, "Shown.");
      },
    );

    test("a src drawn twice is saved once", () async {
      final (result, _) = await show(args("logo.png"), skill: skill);

      expect(result!.card!.images, {"logo.png": "r0-logo.png"});
      expect(saved, hasLength(1));
    });

    test("refuse a file that is not an image, and save nothing", () async {
      write("notes.png", utf8.encode("not a picture"));

      final (result, _) = await show(args("notes.png"), skill: skill);

      expect(result!.card, isNull);
      expect(result.exceptionInfo, contains("not a PNG, GIF, JPEG or WebP"));
      expect(saved, isEmpty);
    });

    test("refuse a file that is not there", () async {
      final (result, _) = await show(args("gone.png"), skill: skill);

      expect(result!.card, isNull);
      expect(result.exceptionInfo, contains("gone.png is not a file"));
    });

    test("refuse a literal src the skill does not hold", () async {
      write("out/chart.png", png);
      final bare = _skill(cards: {"now": SkillCard(layout)});

      final (result, _) = await show(args("out/chart.png"), skill: bare);

      expect(result!.card, isNull);
      expect(result.exceptionInfo, contains("logo.png is not a file in"));
      expect(saved, isEmpty);
    });

    test("say so where the chat would not save them", () async {
      write("out/chart.png", png);
      final (result, _) = await show(
        args("out/chart.png"),
        skill: skill,
        saving: (_, _) async => throw const FileSystemException("disk full"),
      );

      expect(result!.card, isNull);
      expect(result.exceptionInfo, contains("were not saved"));
    });

    test("outside the workspaces are read only as the gate allows", () async {
      final outside = Directory.systemTemp.createTempSync("show-card-out");
      addTearDown(() => outside.deleteSync(recursive: true));
      final chart = p.join(outside.path, "chart.png");
      File(chart).writeAsBytesSync(png);

      final (result, _) = await show(
        args(chart),
        skill: skill,
        approveMode: ApproveMode.ask,
        answer: ApprovalResponse.deny,
      );

      expect(result!.card, isNull);
      expect(saved, isEmpty);
    });

    test("are left off where nothing keeps them, a sub-agent's", () async {
      final (result, _) = await show(
        args("out/chart.png"),
        skill: skill,
        savesResources: false,
      );

      expect(result!.card!.images, isNull);
      expect(result.card!.layout, layout);
    });
  });
}
