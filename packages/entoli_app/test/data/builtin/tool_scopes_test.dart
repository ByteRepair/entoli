import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/browser_tools.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/agent/tools/skill_create_tool.dart";
import "package:entoli_core/agent/tools/skill_tool.dart";
import "package:entoli_core/agent/tools/tool_scopes.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/store/prompts/prompt_sources.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "../../harness.dart" show tempConfig;
import "builtin_fakes.dart";

ToolOffer _offer({bool browser = true, Set<String> loaded = const {}}) =>
    ToolOffer(
      caps: AgentCapabilities.forTurn(
        commands: true,
        disabled: const {},
        browser: browser,
      ),
      editsSettings: true,
      screenshots: true,
      integrations: everyIntegration,
      switchable: [locationKind],
      loadedSkills: loaded,
    );

void main() {
  for (final scope in toolScopes) {
    group("the ${scope.skill} scope", () {
      test("hides its tools until its skill is loaded", () {
        final names = {for (final tool in scope.tools(_offer())) tool.name};
        final before = offered(_offer());
        expect(before.intersection(names), isEmpty);
        expect(offered(_offer(loaded: {scope.skill})), {...before, ...names});
      });

      test(
        "is opened by a skill the app ships and the model may load",
        () async {
          final skills = await BundledPrompts(
            config: tempConfig(),
          ).load(CompletionKind.skill);
          final skill = skills.singleWhere((s) => s.name == scope.skill);
          expect(skill.modelLoadable, isTrue);
        },
      );
    });
  }

  test("a call to a hidden tool is answered with the skill to load", () {
    final skill = const BrowserScope().skill;
    String answer({bool browser = true, required List<String> skills}) =>
        notHanded(
          browserGotoToolName,
          ToolOffer(
            caps: _offer(browser: browser).caps,
            skills: [for (final name in skills) skillDoc(name)],
          ),
        );
    expect(answer(skills: [skill]), contains("comes with the `$skill` skill"));
    for (final unreachable in [
      answer(browser: false, skills: [skill]),
      answer(skills: ["notes"]),
    ]) {
      expect(unreachable, contains("There is no tool called"));
    }
  });

  test("a skill whose tools the turn cannot have is not listed", () {
    final skill = const BrowserScope().skill;
    String? listed({required bool browser}) => SkillTool(
      ToolOffer(
        caps: _offer(browser: browser).caps,
        skills: [skillDoc(skill), skillDoc("notes")],
      ),
    ).section;
    expect(listed(browser: true), contains("- $skill:"));
    expect(
      listed(browser: false),
      allOf(contains("- notes:"), isNot(contains("- $skill:"))),
    );
  });

  test("an integration's skill is listed only where the device has it", () {
    final skill = calendarKind.skill!;
    String? listed(List<ToolSource> integrations) => SkillTool(
      ToolOffer(
        integrations: integrations,
        skills: [skillDoc(skill), skillDoc("notes")],
      ),
    ).section;
    expect(listed(everyIntegration), contains("- $skill:"));
    expect(listed([FakeLocation()]), isNot(contains("- $skill:")));
  });

  test("the location is shown from the start", () {
    expect(offered(_offer()), contains(locationGetName));
  });

  test("a skill the user sends as /name opens its scope", () async {
    final library = PromptLibrary([
      skillDoc(const SkillAuthoringScope().skill),
    ]);
    final text = "/${const SkillAuthoringScope().skill} one for my notes";
    final client = FakeLlmClient([
      [saidOnly("done")],
    ]);
    await BuiltinAgent(
          fs: const LocalFileSystem(),
          session: BuiltinSession(),
          client: client,
          shell: FakeShell((_) => ok("")),
          workspace: "/tmp/workspace",
          projectWorkspace: "/tmp/project",
          model: "fake-model",
          approve: (_) async => ApprovalResponse.allow,
          answer: (request) async => request.unanswered,
          library: library,
          packageSkill: (path, name) async => (installId: "i", name: "n"),
        )
        .run(
          userMessage(
            text,
          ).copyWith(references: promptReferences(text, library)),
        )
        .toList();
    expect(
      client.calls.single.tools.map((tool) => tool.name),
      contains(createSkillToolName),
    );
  });
}
