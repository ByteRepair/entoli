import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/calendar/tasks_integration.dart";
import "package:entoli_core/agent/integrations/catalog.dart";
import "package:entoli_core/agent/integrations/clock/clock_integration.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/files/external_files_integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/agent/tools/tool_scopes.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_browser.dart" show BrowserUploadPolicy;
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/shell.dart" show bashToolName;
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";

// Only their tools are built here, so nothing else of them is ever called.
mixin _Unbuilt {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Calendar extends CalendarIntegration
    with _Unbuilt
    implements AnswersInvitations, ShowsInvitations {}

class _Tasks extends TasksIntegration with _Unbuilt {}

class _Clock extends ClockIntegration with _Unbuilt {}

class _Music extends MusicIntegration with _Unbuilt {}

class _Email extends EmailIntegration with _Unbuilt {}

class _Messages extends MessagesIntegration with _Unbuilt {}

class _MessageHistory extends MessageHistoryIntegration with _Unbuilt {}

class _Files extends ExternalFilesIntegration with _Unbuilt {}

final _every = <ToolSource>[
  FakeLocation(),
  _Calendar(),
  _Tasks(),
  _Clock(),
  _Music(),
  _Email(),
  _Messages(),
  _MessageHistory(),
  _Files(),
];

PromptDocument _doc(CompletionKind kind, String name, String text) =>
    PromptDocument.parse(kind, name, text);

final _skill = _doc(
  CompletionKind.skill,
  "notes",
  "---\nname: notes\ndescription: Keeps notes.\n---\nBody",
);

AgentDefinition _agentWith(String tools) => AgentDefinition.of(
  _doc(CompletionKind.agent, "narrow", "---\ntools: $tools\n---\nB"),
);

/// Every tool name the model could ever be told about.
final _known = {
  for (final tool in agentTools(ToolOffer(integrations: _every))) tool.name,
};

/// Every id an agent's `tools:` can name.
final _grantable = [
  for (final tool in agentTools(const ToolOffer()))
    if (tool.group != null) tool.id,
  for (final kind in integrationKinds) kind.id,
];

final _everyScope = {for (final scope in toolScopes) scope.skill};

/// The offer with every switch that hands a tool on, over [caps].
ToolOffer _rich({
  AgentCapabilities caps = AgentCapabilities.full,
  List<ToolSource> integrations = const [],
  bool oneShot = false,
  bool screenshots = true,
  bool trustedInput = true,
  BrowserUploadPolicy uploads = BrowserUploadPolicy.classifier,
  AgentDefinition agent = AgentDefinition.blank,
  Set<String>? loadedSkills,
}) => ToolOffer(
  caps: caps,
  skills: [_skill],
  memory: true,
  images: true,
  screenshots: screenshots,
  trustedInput: trustedInput,
  uploads: uploads,
  oneShot: oneShot,
  sandboxed: true,
  background: true,
  participants: [_doc(CompletionKind.agent, "hermes", "B")],
  mayDecline: true,
  editsSettings: true,
  loadedSkills: loadedSkills ?? _everyScope,
  attachments: true,
  integrations: integrations,
  switchable: integrationKinds,
  agent: agent,
);

AgentCapabilities _with({
  Set<AgentCapability> disabled = const {},
  bool browser = false,
  bool commands = true,
}) => AgentCapabilities.forTurn(
  commands: commands,
  disabled: disabled,
  browser: browser,
);

Iterable<String> _strings(Object? value) sync* {
  switch (value) {
    case String():
      yield value;
    case Map():
      for (final v in value.values) {
        yield* _strings(v);
      }
    case List():
      for (final v in value) {
        yield* _strings(v);
      }
  }
}

/// Each text the model reads under [offer], with where it came from.
Map<String, String> _texts(ToolOffer offer) {
  final tools = offeredTools(offer);
  return {
    "system prompt": agentSystemMessage(platform: "Linux", offer: offer).text,
    for (final tool in toolDefinitions(offer, tools)) ...{
      "${tool.name} description": tool.description,
      "${tool.name} schema": _strings(tool.schema).join("\n"),
    },
  };
}

/// "where: `name`" for each backticked tool name [offer] does not hand.
List<String> _strays(ToolOffer offer, {Set<String>? handed}) {
  handed ??= {for (final tool in offeredTools(offer)) tool.name};
  final mention = RegExp(r"`([a-z][a-z0-9_]*)");
  return {
    for (final MapEntry(key: where, value: text) in _texts(offer).entries)
      for (final match in mention.allMatches(text))
        if (_known.contains(match[1]) && !handed.contains(match[1]))
          "$where: `${match[1]}`",
  }.toList();
}

void main() {
  final offers = <String, ToolOffer>{
    "the default": const ToolOffer(),
    "everything on": _rich(),
    "everything on, with the browser": _rich(caps: _with(browser: true)),
    "everything on, no scope open": _rich(
      caps: _with(browser: true),
      loadedSkills: const {},
    ),
    "no shell": _rich(caps: _with(commands: false)),
    "no shell, with the browser": _rich(
      caps: _with(commands: false, browser: true),
    ),
    "a sub-agent": _rich(
      caps: AgentCapabilities.full.unattended(),
      oneShot: true,
    ),
    "a sub-agent, plain": ToolOffer(
      caps: AgentCapabilities.full.unattended(),
      oneShot: true,
    ),
    "the anonymous project": _rich(
      caps: _with(disabled: AnonymousProject().disabled),
    ),
    for (final cap in AgentCapability.values) ...{
      "without ${cap.name}": _rich(caps: _with(disabled: {cap})),
      "without ${cap.name}, with the browser": _rich(
        caps: _with(disabled: {cap}, browser: true),
      ),
    },
    "a few integrations": _rich(integrations: [FakeLocation(), _Calendar()]),
    "every integration": _rich(
      caps: _with(browser: true),
      integrations: _every,
    ),
    "every integration, none switchable": ToolOffer(
      caps: _with(browser: true),
      integrations: _every,
    ),
    "the browser without screenshots or trusted input": _rich(
      caps: _with(browser: true),
      screenshots: false,
      trustedInput: false,
    ),
    "the browser, uploads the user's, without ask": _rich(
      caps: _with(browser: true, disabled: {AgentCapability.ask}),
      uploads: BrowserUploadPolicy.user,
    ),
    "an agent with no shell": _rich(
      caps: _with(browser: true),
      integrations: _every,
      agent: _agentWith(
        _grantable.where((id) => !id.startsWith(bashToolName)).join(", "),
      ),
    ),
    "an agent with the browser and no ask": _rich(
      caps: _with(browser: true),
      agent: _agentWith(
        "read, write, browser_goto_url, browser_click, browser_page_text",
      ),
    ),
    // Each tool alone, and every tool but it: any one an agent leaves out
    // must take its mentions with it.
    for (final id in _grantable) ...{
      "an agent with only $id": _rich(
        caps: _with(browser: true),
        integrations: _every,
        agent: _agentWith(id),
      ),
      "an agent with all but $id": _rich(
        caps: _with(browser: true),
        integrations: _every,
        agent: _agentWith(_grantable.where((other) => other != id).join(", ")),
      ),
    },
  };

  for (final MapEntry(key: label, value: offer) in offers.entries) {
    test("$label names no tool it does not hand", () {
      expect(_strays(offer), isEmpty);
      expect(_texts(offer).values.join(), isNot(contains("{{")));
    });
  }

  test("the check sees a stray mention", () {
    // Without this a check that matched nothing would pass every case.
    final offer = _rich(caps: _with(browser: true));
    final handed = {for (final tool in offeredTools(offer)) tool.name};
    expect(handed, contains(taskToolName));
    expect(
      _strays(offer, handed: handed.difference({taskToolName})),
      isNotEmpty,
    );
  });
}
