import "dart:convert";
import "dart:typed_data";

import "package:file/file.dart" show FileSystemEntityType;
import "package:path/path.dart" as p;

import "../../model/agent_backend.dart";
import "../../model/cards/card_image.dart";
import "../../model/cards/layout.dart";
import "../../model/cards/skill_card.dart";
import "../../model/models.dart" show ToolCard, ToolResult;
import "../../model/prompt_library.dart";
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../approval_gate.dart" show GateOutcome;
import "../tool_outcome.dart" show Decision, toolRan;
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// Shows the user one of a skill's cards. Offered only where a skill the model
/// can load has a card. See `docs/cards/`.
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
    final layout = CardLayout.parse(shown.layout);
    var (result, card) = _fill(
      json,
      from: file ?? "The data",
      skill: skillName,
      card: cardName,
      shown: shown,
      layout: layout,
    );
    if (card != null && turn.savesResources) {
      final copied = _CopiedImages();
      yield* _copyImages(call, turn, shown, layout, card, copied);
      if (copied.failed case final failed?) {
        yield ToolResultEvent(failed);
        return;
      }
      decision ??= copied.decision;
      if (copied.names.isNotEmpty) card = card.copyWith(images: copied.names);
    }
    yield ToolResultEvent(
      toolRan(call, result, decision: decision, card: card),
    );
  }

  /// Each image [card] draws, copied into the chat's `resources/` and named
  /// in [into]: a literal `src` is [shown]'s own file, any other a file the
  /// turn may read, gated like the data's `file`. A dynamic card takes every
  /// literal one, since its script may reveal one the data hides. Nothing is
  /// saved until every one has been read and checked.
  Stream<AgentEvent> _copyImages(
    LlmToolCall call,
    Turn turn,
    SkillCard shown,
    CardLayout layout,
    ToolCard card,
    _CopiedImages into,
  ) async* {
    final read = <String, Uint8List>{};
    final literal = layout.skillImages;
    final sources = {
      ...layout.imageSources(card.data),
      if (shown.script != null) ...literal,
    };
    final granted = (await turn.gate.permissions()).writableDirs;
    for (final src in sources) {
      if (literal.contains(src)) {
        final bytes = shown.images[src];
        if (bytes == null) {
          into.failed = toolFailed(
            call,
            "The card's image $src is not a file in the skill.",
          ).result;
          return;
        }
        read[src] = bytes;
        continue;
      }
      final outcome = GateOutcome();
      final path = turn.resolvePath(src);
      yield* turn.gate.path(
        call,
        path,
        name,
        () async {
          final file = turn.fs.file(path);
          // A FIFO or device passes existsSync and would never finish reading.
          if (file.statSync().type != FileSystemEntityType.file) {
            return ShellResult.failed("The card's image $src is not a file.");
          }
          final bytes = await file.readAsBytes();
          if (cardImageType(bytes) == null) {
            return ShellResult.failed(
              "The card's image $src is not a PNG, GIF, JPEG or WebP image.",
            );
          }
          read[src] = bytes;
          return const ShellResult(returnCode: 0, output: "");
        },
        outcome,
        granted: granted,
      );
      if (outcome.result!.returnCode != 0) {
        into.failed = outcome.resultOf(call);
        return;
      }
      into.decision ??= outcome.decision;
    }
    try {
      for (final MapEntry(key: src, value: bytes) in read.entries) {
        into.names[src] = await turn.storeResource(p.basename(src), bytes);
      }
    } catch (e) {
      into.failed = toolFailed(
        call,
        "The card's images were not saved: $e",
      ).result;
    }
  }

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

  /// [json] as [skill]'s [card] filled in, or why it cannot be.
  (ShellResult, ToolCard?) _fill(
    String json, {
    required String from,
    required String skill,
    required String card,
    required SkillCard shown,
    required CardLayout layout,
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
    final missing = layout.missingFrom(decoded);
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

/// What copying a card's images came to: the resources by `src`, the
/// decision a gated read took, or the result a refused one ends the call on.
class _CopiedImages {
  final names = <String, String>{};
  Decision? decision;
  ToolResult? failed;
}
