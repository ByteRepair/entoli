import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/cards/layout.dart";
import "../../model/cards/skill_card.dart";
import "../../model/models.dart" show ToolCard;
import "../../model/prompt_library.dart";
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../approval_gate.dart" show GateOutcome;
import "../tool_outcome.dart" show Decision, toolRan;
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// Shows the user one of a skill's cards, filled in with data from a file a
/// script wrote or passed inline. Offered only where a skill the model can
/// load has a card. See `docs/cards/`.
class ShowCardTool extends AgentTool {
  ShowCardTool(super.offer);

  @override
  String get name => showCardToolName;

  @override
  ToolGroup get group => ToolGroup.skills;

  Iterable<PromptDocument> get _withCards =>
      offer.skills.where((s) => s.modelLoadable && s.cards.isNotEmpty);

  @override
  bool get offered => _withCards.isNotEmpty;

  @override
  String get description =>
      "Show the user one of a skill's cards, as its instructions say to. "
      "Name the skill and the card, and give the card's data as JSON: "
      "`file`, a JSON file a script wrote, or `data`, inline. Give one, not "
      "both; prefer `file` where a script made the data.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "skill": {"type": "string"},
      "card": {"type": "string"},
      "file": {
        "type": "string",
        "description": "A JSON file holding the card's data.",
      },
      "data": {"type": "object", "description": "The card's data."},
    },
    "required": ["skill", "card"],
  };

  /// Large enough for any card worth glancing at.
  static const maxDataBytes = 64 * 1024;

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final args = decodeArgs(call.argumentsJson) ?? const {};
    final (skillName, cardName) = (args["skill"], args["card"]);
    final (file, inline) = (args["file"], args["data"]);
    if (skillName is! String || cardName is! String) {
      yield* toolRejected(
        call,
        "The $showCardToolName tool takes a `skill` and a `card`.",
      );
      return;
    }
    yield toolCalled(call, "$skillName $cardName");

    final skill = _withCards.where((s) => s.name == skillName).firstOrNull;
    final shown = skill?.cards[cardName];
    if (shown == null) {
      yield toolFailed(call, _unknown(skillName, cardName));
      return;
    }
    if ((file == null) == (inline == null) ||
        file is! String? ||
        inline is! Map<String, dynamic>?) {
      yield toolFailed(
        call,
        "Give the card's data as `file`, a path, or `data`, an object; one "
        "of the two.",
      );
      return;
    }
    final String json;
    Decision? decision;
    if (inline != null) {
      json = jsonEncode(inline);
    } else {
      final outcome = GateOutcome();
      final path = turn.resolvePath(file!);
      yield* turn.gate.path(
        call,
        path,
        name,
        () => _read(turn, path, file),
        outcome,
        granted: (await turn.gate.permissions()).writableDirs,
      );
      if (outcome.result!.returnCode != 0) {
        yield ToolResultEvent(outcome.resultOf(call));
        return;
      }
      json = outcome.result!.output;
      decision = outcome.decision;
    }
    final (result, card) = _fill(
      json,
      from: file ?? "The data",
      skill: skillName,
      card: cardName,
      shown: shown,
    );
    yield ToolResultEvent(
      toolRan(call, result, decision: decision, card: card),
    );
  }

  /// [file]'s text, refused where it is too large to be a card's.
  Future<ShellResult> _read(Turn turn, String path, String file) async {
    final source = turn.fs.file(path);
    if (!source.existsSync()) {
      return ShellResult.failed("There is no file at $file.");
    }
    if (source.lengthSync() > maxDataBytes) return _tooLarge(file);
    return ShellResult(returnCode: 0, output: await source.readAsString());
  }

  static ShellResult _tooLarge(String from) => ShellResult.failed(
    "$from is over the ${maxDataBytes ~/ 1024} KB a card holds.",
  );

  /// [json], read [from] a file or inline, as [skill]'s [card] filled in,
  /// or why it cannot be.
  (ShellResult, ToolCard?) _fill(
    String json, {
    required String from,
    required String skill,
    required String card,
    required SkillCard shown,
  }) {
    if (utf8.encode(json).length > maxDataBytes) return (_tooLarge(from), null);
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException catch (e) {
      return (ShellResult.failed("$from is not JSON: ${e.message}"), null);
    }
    if (decoded is! Map<String, dynamic>) {
      return (ShellResult.failed("$from holds no JSON object."), null);
    }
    final missing = CardLayout.parse(shown.layout).missingFrom(decoded);
    if (missing.isNotEmpty) {
      return (
        ShellResult.failed(
          "The $card card reads ${missing.map((f) => "`$f`").join(", ")}, "
          "which the data does not have.",
        ),
        null,
      );
    }
    return (
      const ShellResult(returnCode: 0, output: "Shown."),
      ToolCard(
        kind: skillCardKind(skill, card),
        data: decoded,
        layout: shown.layout,
        script: shown.script,
      ),
    );
  }

  String _unknown(String skill, String card) {
    final known = [
      for (final s in _withCards)
        for (final name in s.cards.keys) "`${s.name}` `$name`",
    ];
    return "There is no card `$card` in the skill `$skill`. The cards are "
        "${known.join(", ")}.";
  }
}
