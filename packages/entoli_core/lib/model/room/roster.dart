import "../agent_definition.dart" show athena;
import "../models.dart";
import "../prompt_library.dart"
    show mentionedAgents, mentionsIn, nameOf, PromptLibrary;
import "../reaction.dart";
import "../wired_skill.dart";

/// Who is in the room, and who a message addresses: a direct chat holds
/// [athena] alone, an Omada chat every agent in the project's library. **The
/// one place routing is decided.** See "The room and its participants" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
class Roster {
  const Roster({
    required this.omada,
    required this.library,
    this.lead = athena,
  });

  /// Whether the room holds the whole library or [lead] alone.
  final bool omada;
  final PromptLibrary library;

  /// Who answers what addresses no one: Athena in a chat, the sub-agent
  /// itself in a sub-agent's room.
  final String lead;

  bool _inRoom(String name) =>
      name == lead || omada && library.find(CompletionKind.agent, name) != null;

  /// The participants [message] addresses, in order, sigils off; a user's say
  /// addresses those its references name or [lead], a reply never its own
  /// author.
  List<String> mentioned(Message message) {
    if (message.role != MessageRole.user) {
      final author = nameOf(message.author);
      return [
        for (final name in mentionsIn(message.plainText, library))
          if (name != author && _inRoom(name)) name,
      ];
    }
    final named = _named(message);
    return named.isEmpty ? [lead] : named;
  }

  /// Whether [prompt] reached its answerer only by the default route, so it
  /// may not decline it.
  bool byDefault(Message prompt) =>
      prompt.role == MessageRole.user && _named(prompt).isEmpty;

  /// The participants a user's say names, in order; none for a command or
  /// callback.
  List<String> _named(Message say) => _isCommand(say)
      ? const []
      : [
          for (final name in _namesOf(say))
            if (_inRoom(name)) name,
        ];

  /// The routing record a say carries, `Message.addressees`: [mentioned],
  /// sigils on.
  List<String> addressees(Message message) => [
    for (final name in mentioned(message))
      "${CompletionKind.agent.trigger}$name",
  ];

  /// The participant who answers [prompt]: the first it addresses, or [lead].
  String answering(Message prompt) => mentioned(prompt).firstOrNull ?? lead;

  /// The participants a user's say addresses, sigils off: a reaction's
  /// author, an integration answer's asker, or its references.
  static List<String> _namesOf(Message say) {
    final reaction = say.reaction;
    if (reaction != null) return [?nameOf(reaction.author)];
    final answer = say.parts.whereType<IntegrationAnswerPart>().firstOrNull;
    if (answer != null) return [?nameOf(answer.author)];
    return mentionedAgents(say.references);
  }

  static bool _isCommand(Message message) => isCommand(message.plainText);
}
