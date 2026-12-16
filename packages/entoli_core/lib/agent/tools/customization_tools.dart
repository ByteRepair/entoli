import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../../model/agent_backend.dart";
import "../../model/formatting.dart" show nonBlank;
import "../../model/integration_request.dart";
import "../../model/models.dart";
import "../../model/profile.dart";
import "../../model/shell_job.dart" show firstLine;
import "../../model/tone.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "agent_tool.dart";
import "turn.dart";

/// The tools that change Entoli's own settings, or ask the user to.
class CustomizationScope extends ToolScope {
  const CustomizationScope();

  @override
  String get skill => "entoli-customization";

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    SetProfileTool(offer),
    SetToneTool(offer),
    IntegrationEnableTool(offer),
  ];
}

const setProfileName = "set_profile";
const setToneName = "set_tone";

const _profileFields = {
  "name": "The user's name.",
  "date_of_birth": "Date of birth, YYYY-MM-DD.",
  "religion": "The user's religion.",
  "profession": "The user's profession.",
};

/// Set fields of the user's profile.
class SetProfileTool extends AgentTool {
  SetProfileTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.settings;

  @override
  String get name => setProfileName;

  @override
  ToolScope get scope => const CustomizationScope();

  @override
  bool get offered => offer.editsSettings;

  @override
  String get description =>
      "Set fields of the user's Entoli profile. Only "
      "the fields passed change; an empty string clears one.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      for (final MapEntry(:key, :value) in _profileFields.entries)
        key: {"type": "string", "description": value},
    },
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    yield toolCalled(call);
    String? error;
    await turn.editSettings!((s) {
      final edited = editedProfile(s.profile, call.argumentsJson);
      error = edited.error;
      if (error == null) s.profile = edited.profile;
    });
    yield error == null
        ? toolOk(call, "Profile saved.")
        : toolFailed(call, error!);
  }
}

/// Set the tone replies are written in.
class SetToneTool extends AgentTool {
  SetToneTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.settings;

  @override
  String get name => setToneName;

  @override
  ToolScope get scope => const CustomizationScope();

  @override
  bool get offered => offer.editsSettings;

  @override
  String get description => "Set the tone Entoli's replies are written in.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "tone": {
        "type": "string",
        "enum": [for (final tone in Tone.values) tone.wire],
      },
    },
    "required": ["tone"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final tone = toneArg(call.argumentsJson);
    if (tone == null) {
      yield* toolRejected(
        call,
        'The $setToneName tool takes {"tone": '
        '"default" | "direct" | "kind" | "formal"}.',
      );
      return;
    }
    yield toolCalled(call, tone.wire);
    await turn.editSettings!((s) => s.tone = tone);
    yield toolOk(call, "Tone set to ${tone.wire}.");
  }
}

/// The most of the agent's reason the card shows: it is the second line of
/// a button, and the agent's words inside the app's dialog.
const _reasonLimit = 200;

/// Asks the user to switch on one of the device's integrations that is off,
/// for a request that needs it: leaves a card the user taps to answer, and
/// ends the turn, the answer starting the next. Offered wherever someone is
/// there to tap it. No agent's list picks it: it only asks, and every agent
/// may ask.
class IntegrationEnableTool extends AgentTool {
  IntegrationEnableTool(super.offer);

  @override
  ToolGroup? get group => null;

  @override
  String get name => integrationEnableName;

  @override
  ToolScope get scope => const CustomizationScope();

  @override
  bool get offered =>
      offer.caps.ask && offer.caps.integrations && offer.switchable.isNotEmpty;

  @override
  String get description =>
      "Ask the user to switch on one of this device's integrations, when "
      "what they asked for needs it. Leaves a button the user taps to allow "
      "it, and ends your turn: their answer arrives as the next message.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "integration": {
        "type": "string",
        "enum": [for (final kind in offer.switchable) kind.id],
        "description": offer.switchable
            .map((kind) => "${kind.id}: ${kind.description}")
            .join(" "),
      },
      "reason": {
        "type": "string",
        "description":
            "Why, in one short sentence the user reads under the button: "
            "\"To look up the weather where you are.\"",
      },
    },
    "required": ["integration", "reason"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    yield toolCalled(call);
    final id = stringArg(call.argumentsJson, "integration");
    final kind = offer.switchable.firstWhereOrNull((k) => k.id == id);
    if (kind == null) {
      final ids = offer.switchable.map((k) => k.id).join(", ");
      yield toolFailed(
        call,
        "There is no integration to switch on named "
        "\"$id\". This device can switch on: $ids.",
      );
      return;
    }
    final reason = nonBlank(stringArg(call.argumentsJson, "reason") ?? "");
    if (reason == null) {
      yield toolFailed(call, "Say why in `reason`: the user reads it.");
      return;
    }
    yield IntegrationRequestEvent(
      IntegrationRequestPart(
        // Not the call's id, which a provider that sends none has the client
        // number from 0 every turn: two requests would share an answer.
        requestId: const Uuid().v4(),
        integration: kind.id,
        label: kind.label.english,
        reason: firstLine(reason, max: _reasonLimit),
      ),
    );
    turn.endTurn();
    yield toolOk(
      call,
      "The turn has ended. Awaiting the user's answer to switching on "
      "${kind.label}, which arrives in the next message.",
    );
  }
}

/// [was] with the fields [argumentsJson] sets, or an error to hand the model.
({Profile? profile, String? error}) editedProfile(
  Profile? was,
  String argumentsJson,
) {
  final args = decodeArgs(argumentsJson) ?? const {};
  final unknown = args.keys.where((k) => !_profileFields.containsKey(k));
  if (unknown.isNotEmpty) {
    return (profile: was, error: "Unknown field: ${unknown.join(", ")}.");
  }
  String? field(String key, String? old) => switch (args[key]) {
    null => old,
    final String v => v.trim().isEmpty ? null : v.trim(),
    _ => old,
  };
  final dob = field("date_of_birth", was?.dateOfBirth);
  if (dob != null &&
      (!RegExp(r"^\d{4}-\d{2}-\d{2}$").hasMatch(dob) ||
          DateTime.tryParse(dob) == null)) {
    return (profile: was, error: "date_of_birth must be YYYY-MM-DD.");
  }
  final next = Profile(
    name: field("name", was?.name),
    dateOfBirth: dob,
    religion: field("religion", was?.religion),
    profession: field("profession", was?.profession),
  );
  return (profile: next.isEmpty ? null : next, error: null);
}

/// The tone [argumentsJson] names, or null.
Tone? toneArg(String argumentsJson) {
  final name = stringArg(argumentsJson, "tone")?.toLowerCase();
  return Tone.values.where((t) => t.wire == name).firstOrNull;
}
