import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/cards/layout.dart";
import "../../model/models.dart" show ToolCard;
import "../../model/prompt_library.dart";
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../approval_gate.dart" show GateOutcome;
import "../tool_outcome.dart" show toolRan;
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

  Iterable<PromptDocument> get _withCards => offer.skills.where(
    (s) => s.modelInvocable && !s.isCallback && s.cards.isNotEmpty,
  );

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
    final layout = CardLayout.parse(shown.layout);
    ToolCard? card;
    ShellResult fill(Map<String, dynamic> data) {
      final missing = layout.missingFrom(data);
      if (missing.isNotEmpty) {
        return ShellResult.failed(
          "The $cardName card reads ${missing.map((f) => "`$f`").join(", ")}, "
          "which the data does not have.",
        );
      }
      card = ToolCard(
        kind: "$skillName.$cardName",
        data: data,
        layout: shown.layout,
        script: shown.script,
      );
      return const ShellResult(returnCode: 0, output: "Shown.");
    }

    if (inline != null) {
      final result = fill(inline);
      yield ToolResultEvent(toolRan(call, result, card: card));
      return;
    }
    final path = turn.resolvePath(file!);
    final outcome = GateOutcome();
    yield* turn.gate.path(
      call,
      path,
      name,
      () async {
        final source = turn.fs.file(path);
        if (!source.existsSync()) {
          return ShellResult.failed("There is no file at $file.");
        }
        if (source.lengthSync() > maxDataBytes) {
          return ShellResult.failed(
            "$file is over the ${maxDataBytes ~/ 1024} KB a card holds.",
          );
        }
        final Object? decoded;
        try {
          decoded = jsonDecode(await source.readAsString());
        } on FormatException catch (e) {
          return ShellResult.failed("$file is not JSON: ${e.message}");
        }
        if (decoded is! Map<String, dynamic>) {
          return ShellResult.failed("$file holds no JSON object.");
        }
        return fill(decoded);
      },
      outcome,
      granted: (await turn.gate.permissions()).writableDirs,
    );
    yield ToolResultEvent(outcome.resultOf(call).copyWith(card: card));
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
