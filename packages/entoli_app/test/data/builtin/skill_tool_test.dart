import "dart:convert";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/tools/skill_tool.dart";
import "package:entoli_core/agent/tools/turn.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/skill_listing.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/builtin_options.dart";

import "../../fakes.dart";
import "builtin_fakes.dart";

/// A search needs nothing of its turn.
class _NoTurn implements Turn {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late BuiltinSession session;

  setUp(() {
    session = BuiltinSession();
  });

  BuiltinAgent agentWith(FakeLlmClient client, List<PromptDocument> skills) =>
      BuiltinAgent(
        fs: const LocalFileSystem(),
        session: session,
        client: client,
        shell: FakeShell((_) => ok(""), canRunCommands: true),
        workspace: "/tmp/workspace",
        projectWorkspace: "/tmp/project",
        model: "fake-model",
        options: const BuiltinOptions(),
        approveMode: ApproveMode.never,
        approve: (_) async => ApprovalResponse.allow,
        answer: (request) async => request.unanswered,
        library: PromptLibrary(skills),
      );

  LlmCompletion skillCall(String name, {String? args, String id = "sk-1"}) =>
      LlmCompletion(
        message: LlmMessage(
          role: LlmRole.assistant,
          toolCalls: [
            LlmToolCall(
              id: id,
              name: skillToolName,
              argumentsJson: jsonEncode({"skill": name, "args": ?args}),
            ),
          ],
        ),
      );

  final finish = saidOnly("done");

  group("offering", () {
    test(
      "the skill tool is offered iff a model-invocable skill exists",
      () async {
        // One is.
        var client = FakeLlmClient([
          [finish],
        ]);
        await agentWith(client, [
          skillDoc("review"),
        ]).run(userMessage("hi")).toList();
        expect(client.calls.first.tools.map((t) => t.name), contains("skill"));

        // None is.
        client = FakeLlmClient([
          [finish],
        ]);
        await agentWith(client, const []).run(userMessage("hi")).toList();
        expect(
          client.calls.first.tools.map((t) => t.name),
          isNot(contains("skill")),
        );

        // A skill exists, but it is the user's: the model may not call it.
        client = FakeLlmClient([
          [finish],
        ]);
        await agentWith(client, [
          skillDoc("private", modelInvocable: false),
        ]).run(userMessage("hi")).toList();
        expect(
          client.calls.first.tools.map((t) => t.name),
          isNot(contains("skill")),
        );
      },
    );

    test(
      "the system prompt lists the model-invocable skills, not the rest",
      () {
        final text = agentSystemMessage(
          platform: "test",
          offer: ToolOffer(
            skills: [
              skillDoc("review", description: "look it over"),
              skillDoc("private", modelInvocable: false),
            ],
          ),
        ).text;

        expect(text, contains("## Skills"));
        expect(text, contains("review: look it over"));
        expect(text, isNot(contains("private")));

        // And with no skills, the section is left out of the prompt.
        final bare = agentSystemMessage(platform: "test").text;
        expect(bare, isNot(contains("## Skills")));
      },
    );
  });

  group("loading", () {
    test(
      "a known skill loads its instructions, arguments substituted",
      () async {
        final client = FakeLlmClient([
          [skillCall("review", args: "the code")],
          [finish],
        ]);
        final events = await agentWith(client, [
          skillDoc("review"),
        ]).run(userMessage("go")).toList();

        final result = events
            .whereType<ToolResultEvent>()
            .firstWhere((e) => e.result.callId == "sk-1")
            .result;
        expect(result.returnCode, 0);
        expect(result.output, "Do the code.");
      },
    );

    test("a skill with no placeholder gets the arguments appended", () async {
      final client = FakeLlmClient([
        [skillCall("brief", args: "for the launch")],
        [finish],
      ]);
      final events = await agentWith(client, [
        skillDoc("brief", body: "Write a brief."),
      ]).run(userMessage("go")).toList();

      final result = events
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "sk-1")
          .result;
      expect(result.returnCode, 0);
      expect(result.output, "Write a brief.\n\nfor the launch");
    });

    test("the tool hands over what a /name message records", () {
      final doc = skillDoc("review");
      final library = PromptLibrary([doc]);
      final text = "/review the code";

      // The composer's `/name` expansion and the `skill` tool are the two
      // routes to a skill's body; the model must read the same words either way.
      expect(
        skillPrompt(doc, "the code"),
        expandedPrompt(text, promptReferences(text, library), library),
      );
    });

    test("an unknown skill is refused, with what is available", () async {
      final client = FakeLlmClient([
        [skillCall("ghost")],
        [finish],
      ]);
      final events = await agentWith(client, [
        skillDoc("review"),
        skillDoc("brief"),
      ]).run(userMessage("go")).toList();

      final result = events
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "sk-1")
          .result;
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("ghost"));
      expect(result.exceptionInfo, contains("review"));
      expect(result.exceptionInfo, contains("brief"));

      // With none to load, the tool is not offered, and a call to it is a
      // call to a tool that does not exist.
      final empty = FakeLlmClient([
        [skillCall("ghost")],
        [finish],
      ]);
      final none = await agentWith(
        empty,
        const [],
      ).run(userMessage("go")).toList();

      final noneResult = none
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "sk-1")
          .result;
      expect(noneResult.returnCode, -1);
      expect(
        noneResult.exceptionInfo,
        contains("There is no tool called 'skill'"),
      );
    });

    test("a user-only skill is refused, not worked around", () async {
      final client = FakeLlmClient([
        [skillCall("private")],
        [finish],
      ]);
      final events = await agentWith(client, [
        skillDoc("review"),
        skillDoc("private", modelInvocable: false),
      ]).run(userMessage("go")).toList();

      final result = events
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "sk-1")
          .result;
      expect(result.returnCode, -1);
      expect(result.exceptionInfo, contains("private"));
      expect(result.exceptionInfo, contains("reserved"));
    });

    test("a call with no skill named is a format error", () async {
      final client = FakeLlmClient([
        [
          LlmCompletion(
            message: LlmMessage(
              role: LlmRole.assistant,
              toolCalls: [
                LlmToolCall(
                  id: "sk-1",
                  name: skillToolName,
                  argumentsJson: '{}',
                ),
              ],
            ),
          ),
        ],
        [finish],
      ]);
      final events = await agentWith(client, [
        skillDoc("review"),
      ]).run(userMessage("go")).toList();

      final result = events
          .whereType<ToolResultEvent>()
          .firstWhere((e) => e.result.callId == "sk-1")
          .result;
      expect(result.returnCode, -1);
      expect(
        result.exceptionInfo,
        contains('the "skill" argument was missing'),
      );
    });
  });

  group("searching", () {
    Future<String> search(String query, List<PromptDocument> skills) async {
      final events = await SkillSearchTool(ToolOffer(skills: skills))
          .run(
            LlmToolCall(
              id: "s1",
              name: skillSearchToolName,
              argumentsJson: jsonEncode({"query": query}),
            ),
            _NoTurn(),
          )
          .toList();
      return events.whereType<ToolResultEvent>().single.result.output;
    }

    PromptDocument tagged(String name, String tags) => PromptDocument(
      kind: CompletionKind.skill,
      name: name,
      frontmatter: const {"description": "Does one thing. Then another."},
      metadata: {"tags": tags},
      listing: SkillListing.hidden,
      body: "Body",
    );

    test("answers with full descriptions, the closest first", () async {
      expect(
        await search("invoice reminder", [
          skillDoc("notes", description: "Keeps notes."),
          skillDoc("brief", description: "Writes a brief."),
          skillDoc("mail", description: "Writes mail. Sends a reminder."),
          skillDoc("chaser", description: "Chases. An invoice reminder."),
        ]),
        "- chaser: Chases. An invoice reminder.\n"
        "- mail: Writes mail. Sends a reminder.",
      );
    });

    test("finds a skill the prompt hides, by its tags", () async {
      final skills = [tagged("ledger", "finance, accounting")];
      expect(
        SkillTool(ToolOffer(skills: skills)).section,
        isNot(contains("ledger")),
      );
      expect(
        await search("accounting", skills),
        "- ledger: Does one thing. Then another.",
      );
    });

    test("answers with ten at most", () async {
      final found = await search("report", [
        for (var i = 0; i < 12; i++)
          skillDoc("skill-$i", description: "Writes a report."),
      ]);
      expect(found.split("\n"), hasLength(10));
    });

    test("leaves out a skill the model may not load", () async {
      expect(
        await search("review", [skillDoc("review", modelInvocable: false)]),
        contains("No skill matches"),
      );
    });

    test("is always offered, but to an agent that cannot load skills", () {
      AgentDefinition agentWith(String tools) => AgentDefinition.of(
        PromptDocument.parse(
          CompletionKind.agent,
          "narrow",
          "---\ntools: $tools\n---\nB",
        ),
      );
      expect(offered(const ToolOffer()), contains(skillSearchToolName));
      expect(
        offered(ToolOffer(agent: agentWith("read, skill"))),
        contains(skillSearchToolName),
      );
      expect(
        offered(ToolOffer(agent: agentWith("read"))),
        isNot(contains(skillSearchToolName)),
      );
    });
  });
}
