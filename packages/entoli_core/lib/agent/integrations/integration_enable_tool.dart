import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../../model/agent_backend.dart";
import "../../model/formatting.dart" show nonBlank;
import "../../model/integration_request.dart";
import "../../model/models.dart";
import "../../model/shell_job.dart" show firstLine;
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "../tools/agent_tool.dart";
import "../tools/turn.dart";

/// The most of the agent's reason the card shows: it is the second line of
/// a button, and the agent's words inside the app's dialog.
const _reasonLimit = 200;

/// Asks the user to switch on one of the device's integrations that is off,
/// for a request that needs it: leaves a card the user taps to answer, and
/// ends the turn, the answer starting the next. Offered once the session has
/// loaded the customization skill, wherever someone is there to tap it. No
/// agent's list picks it: it only asks, and every agent may ask.
class IntegrationEnableTool extends AgentTool {
  IntegrationEnableTool(super.offer);

  @override
  ToolGroup? get group => null;

  @override
  String get name => integrationEnableName;

  @override
  bool get offered =>
      offer.customizing &&
      offer.caps.ask &&
      offer.caps.integrations &&
      offer.switchable.isNotEmpty;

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
