import "dart:convert";

import "log.dart";
import "models.dart";
import "prompt_library.dart";

/// Entoli's own agent, a bundled one like any other: the default route of
/// every room, so a say that addresses nobody is hers.
const athena = "athena";

/// An agent: its instructions and the tools it may use, whichever way it runs
/// — a room's participant or a `task` sub-agent. Built over the
/// agent's `.md` [document], which stays the source of everything this does
/// not read, so writing it back keeps keys a newer build or a hand edit put
/// there.
///
/// [tools] is the `tools:` frontmatter as tool ids, or null for each tool's own
/// default. See "Tools per agent" in `packages/entoli_core/lib/model/skills-and-agents.md`.
class AgentDefinition {
  const AgentDefinition._(this.document, this.tools);

  /// No file: no instructions, and every tool at its default — a new
  /// agent's starting point.
  static const blank = AgentDefinition._(null, null);

  /// The agent [document] is, or [blank] where there is none — a name the
  /// library no longer holds.
  factory AgentDefinition.of(PromptDocument? document) => document == null
      ? blank
      : AgentDefinition._from(
          document,
          _parse(document.frontmatter[_toolsKey]),
        );

  /// An agent whose shell is `bash`'s read-only form only looks, whatever
  /// else it is granted.
  factory AgentDefinition._from(PromptDocument document, Set<String>? tools) =>
      tools?.contains(_readOnlyShell) ?? false
      ? _LookingAgent(document, tools)
      : AgentDefinition._(document, tools);

  static const _readOnlyShell = "bash(readonly)";

  static const _toolsKey = "tools";

  /// The key under `metadata:` a preferred model is stored with.
  static const preferredLlmKey = "preferred-llm";

  /// Athena, General and Explore: the agents every project answers with by
  /// default. They run on the chat's model and may not pick one.
  static const _chatModelAgents = {athena, "general", "explore"};

  /// Whether an agent called [name] may name a preferred LLM. Athena, General
  /// and Explore run on the chat's model; custom agents may pick one.
  static bool mayPreferLlm(String name) => !_chatModelAgents.contains(name);

  final PromptDocument? document;

  final Set<String>? tools;

  String get name => document?.name ?? "";

  String get description => document?.description ?? "";

  String get instructions => document?.body ?? "";

  /// The model the agent prefers, from `metadata: preferred-llm`; null where
  /// it names none or the agent is Athena, General or Explore.
  ({String providerId, String? modelId})? get preferredLlm {
    final doc = document;
    if (doc == null || !mayPreferLlm(doc.name)) return null;
    final raw = doc.metadata[preferredLlmKey];
    if (raw == null || raw.isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      logFailure("agents", "could not read ${doc.name}'s preferred-llm", e);
      return null;
    }
    final provider = decoded is Map ? decoded["providerId"] : null;
    final model = decoded is Map ? decoded["modelId"] : null;
    if (provider is String && provider.isNotEmpty && model is String?) {
      return (providerId: provider, modelId: model == "" ? null : model);
    }
    logFailure("agents", "could not read ${doc.name}'s preferred-llm");
    return null;
  }

  /// Whether a tool the agent may be granted is offered to it: the list
  /// decides where there is one, the tool's own default where there is not.
  bool offers(String id, {required bool byDefault}) =>
      tools?.contains(id) ?? byDefault;

  /// Whether a tool of a connector granted by [id] is offered. [readOnly]
  /// is what the connector claims of the tool: that it changes nothing.
  bool offersConnectorTool(String id, {required bool readOnly}) =>
      offers(id, byDefault: true);

  AgentDefinition edited({
    required String name,
    required String description,
    required String instructions,
    required Set<String>? tools,
  }) {
    final desc = description.trim();
    final frontmatter = {...?document?.frontmatter}
      ..remove("description")
      ..remove(_toolsKey);
    return AgentDefinition._from(
      PromptDocument(
        kind: CompletionKind.agent,
        name: name,
        frontmatter: {
          if (desc.isNotEmpty) "description": desc,
          ...frontmatter,
          if (tools != null) _toolsKey: tools.join(", "),
        },
        metadata: document?.metadata ?? const {},
        body: instructions.trim(),
      ),
      tools,
    );
  }

  /// This agent with [choice] as its `metadata: preferred-llm`, or the key
  /// removed where [choice] is null or the agent is Athena, General or
  /// Explore. Other metadata keys stay.
  AgentDefinition withPreferredLlm(ModelChoice? choice) {
    final doc = document;
    if (doc == null) return this;
    final encoded = mayPreferLlm(doc.name) && choice != null
        ? jsonEncode({
            "providerId": choice.providerId,
            "modelId": choice.modelId,
          })
        : null;
    final metadata = {...doc.metadata};
    if (encoded == null) {
      if (!metadata.containsKey(preferredLlmKey)) return this;
      metadata.remove(preferredLlmKey);
    } else {
      if (metadata[preferredLlmKey] == encoded) return this;
      metadata[preferredLlmKey] = encoded;
    }
    return AgentDefinition._from(doc.copyWith(metadata: metadata), tools);
  }

  /// The `.md` source: the frontmatter [PromptDocument.parse] reads back,
  /// then the instructions.
  String toSource() {
    final doc = document;
    if (doc == null) return "";
    final lines = [
      for (final MapEntry(:key, :value) in doc.frontmatter.entries)
        if (key == _toolsKey)
          // An empty value would read back as a nested block, not an empty list.
          "$key: ${value.isEmpty ? "[]" : value}"
        else
          // JSON's quoting is YAML's double-quoted scalar, and survives a `: `.
          "$key: ${jsonEncode(value)}",
      if (doc.metadata.isNotEmpty) ...[
        "metadata:",
        for (final MapEntry(:key, :value) in doc.metadata.entries)
          "  $key: ${jsonEncode(value)}",
      ],
    ];
    final head = lines.isEmpty ? "" : "---\n${lines.join("\n")}\n---\n\n";
    return "$head${doc.body.trim()}";
  }

  /// Null where the key is absent. A YAML list reaches here comma-joined (see
  /// `Frontmatter.listKeys`).
  static Set<String>? _parse(String? value) => value == null
      ? null
      : {
          for (final id in value.split(","))
            if (id.trim().isNotEmpty) id.trim(),
        };
}

/// An agent that only looks: of a connector's tools it is offered those
/// that claim to change nothing, and no others.
class _LookingAgent extends AgentDefinition {
  const _LookingAgent(PromptDocument super.document, super.tools) : super._();

  @override
  bool offersConnectorTool(String id, {required bool readOnly}) =>
      readOnly && super.offersConnectorTool(id, readOnly: readOnly);
}
