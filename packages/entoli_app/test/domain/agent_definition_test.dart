import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";

AgentDefinition agentFrom(String source) =>
    AgentDefinition.of(PromptDocument.parse(CompletionKind.agent, "a", source));

void main() {
  group("an agent's tools", () {
    test("are absent where the file names none, and each tool's default "
        "decides", () {
      final agent = agentFrom("---\ndescription: d\n---\nBody.");
      expect(agent.tools, isNull);
      expect(agent.offers("bash", byDefault: true), isTrue);
      expect(agent.offers("bash(readonly)", byDefault: false), isFalse);
    });

    test("are exactly the list where there is one", () {
      final agent = agentFrom("---\ntools: read, bash(readonly)\n---\nBody.");
      expect(agent.tools, {"read", "bash(readonly)"});
      expect(agent.offers("bash(readonly)", byDefault: false), isTrue);
      expect(agent.offers("write", byDefault: true), isFalse);
    });

    test("read the same from a YAML list, and an empty one is none", () {
      expect(agentFrom("---\ntools:\n  - read\n  - grep\n---\nB").tools, {
        "read",
        "grep",
      });
      expect(agentFrom("---\ntools: [read]\n---\nB").tools, {"read"});
      expect(agentFrom("---\ntools: []\n---\nB").tools, isEmpty);
    });

    test("read from a file the strict parse refuses", () {
      // The `: ` in the description is not YAML, so the legacy parser reads it.
      final agent = agentFrom(
        "---\ndescription: say it: plainly\ntools: read\n---\nB",
      );
      expect(agent.description, "say it: plainly");
      expect(agent.tools, {"read"});
    });
  });

  group("writing an agent back", () {
    test("reads back as what was edited, keys it does not edit kept", () {
      final agent =
          agentFrom(
            "---\ndescription: old\nmodel: big\n"
            "metadata:\n  colour: red\n---\nOld body.",
          ).edited(
            name: "a",
            description: "new: with a colon",
            instructions: "New body.",
            tools: {"read", "bash(readonly)"},
          );
      final back = agentFrom(agent.toSource());
      expect(back.description, "new: with a colon");
      expect(back.instructions, "New body.");
      expect(back.tools, {"read", "bash(readonly)"});
      expect(back.document!.frontmatter["model"], "big");
      expect(back.document!.metadata, {"colour": "red"});
    });

    test("writes no list where the tools are left at their defaults, and "
        "an empty one as none", () {
      final defaults = agentFrom(
        "---\ntools: read\n---\nB",
      ).edited(name: "a", description: "", instructions: "B", tools: null);
      expect(defaults.toSource(), isNot(contains("tools")));
      expect(agentFrom(defaults.toSource()).tools, isNull);

      final none = defaults.edited(
        name: "a",
        description: "",
        instructions: "B",
        tools: {},
      );
      expect(agentFrom(none.toSource()).tools, isEmpty);
    });
  });

  group("an agent's preferred LLM", () {
    test("is metadata, survives an edit, and is removed where cleared", () {
      final agent = AgentDefinition.of(
        PromptDocument.parse(
          CompletionKind.agent,
          "researcher",
          "---\ndescription: d\nmetadata:\n  colour: red\n---\n\nBody.",
        ),
      ).withPreferredLlm((providerId: "anthropic", modelId: "claude-sonnet-4"));

      final source = agent.toSource();
      final back = agentFrom(source);
      expect(back.preferredLlm, (
        providerId: "anthropic",
        modelId: "claude-sonnet-4",
      ));
      expect(back.document!.metadata["colour"], "red");

      final cleared = back.withPreferredLlm(null);
      expect(cleared.toSource(), isNot(contains("preferred-llm")));
      expect(agentFrom(cleared.toSource()).preferredLlm, isNull);
      expect(agentFrom(cleared.toSource()).document!.metadata["colour"], "red");
    });

    test("is read from metadata the file already carries", () {
      final agent = agentFrom(
        "---\ndescription: d\nmetadata:\n"
        '  preferred-llm: \'{"providerId":"ollama","modelId":"qwen-2.5"}\'\n'
        "---\n\nBody.",
      );
      expect(agent.preferredLlm, (providerId: "ollama", modelId: "qwen-2.5"));
    });

    test("survives the legacy frontmatter parse", () {
      final agent = agentFrom(
        "---\ndescription: a: b\nmetadata:\n"
        '  preferred-llm: "{\\"providerId\\":\\"ollama\\",\\"modelId\\":\\"qwen-2.5\\"}"\n'
        "---\n\nBody.",
      );
      expect(agent.preferredLlm, (providerId: "ollama", modelId: "qwen-2.5"));
    });

    test("is ignored for the app's own agents", () {
      for (final name in ["athena", "general", "explore"]) {
        final plain = AgentDefinition.of(
          PromptDocument.parse(
            CompletionKind.agent,
            name,
            "---\ndescription: d\n---\n\nBody.",
          ),
        );
        final written = plain.withPreferredLlm((providerId: "p", modelId: "m"));
        expect(written.preferredLlm, isNull, reason: name);
        expect(written.toSource(), isNot(contains("preferred-llm")));

        final source =
            "---\ndescription: d\nmetadata:\n"
            '  preferred-llm: \'{"providerId":"ollama","modelId":"qwen-2.5"}\'\n'
            "---\n\nBody.";
        expect(
          AgentDefinition.of(
            PromptDocument.parse(CompletionKind.agent, name, source),
          ).preferredLlm,
          isNull,
          reason: name,
        );
      }
    });
  });
}
