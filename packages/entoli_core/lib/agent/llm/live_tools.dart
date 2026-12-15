import "../../model/formatting.dart" show nonBlank;
import "../../model/log.dart";
import "../../model/tool_arg.dart" show stringArg;
import "llm_client.dart";

/// What every live conversation's model is given, whichever engine runs it.
/// Its instructions, `live-voice.md`, name them.
const liveTools = [_handOff, _staySilent];

const handOffName = "hand_off";
const staySilentName = "stay_silent";

const _handOff = LlmTool(
  name: handOffName,
  description:
      "Hand work to the agent: anything to look up, run, read, write or "
      "change. It starts at once and reports back here.",
  schema: {
    "type": "object",
    "properties": {
      "request": {
        "type": "string",
        "description": "What to do, in full, in the user's terms.",
      },
    },
    "required": ["request"],
  },
);

const _staySilent = LlmTool(
  name: staySilentName,
  description: "Say nothing, where nothing needs saying.",
  schema: {"type": "object", "properties": <String, dynamic>{}},
);

/// What comes of a call of one of [liveTools].
sealed class LiveToolOutcome {
  const LiveToolOutcome();
}

/// The agent is to do [request].
final class WorkWanted extends LiveToolOutcome {
  const WorkWanted(this.request);
  final String request;
}

/// Done with, the model being told [result]. [again] where it is to have
/// another go.
final class CallAnswered extends LiveToolOutcome {
  const CallAnswered(this.result, {this.again = false});
  final String result;
  final bool again;
}

/// The tools of one live conversation.
final class LiveTools {
  /// An empty hand-off has been sent back since the user last spoke. A model
  /// that repeats one is not asked a third time.
  var _corrected = false;

  void userSpoke() => _corrected = false;

  LiveToolOutcome call(String tool, String arguments) {
    if (tool == staySilentName) return const CallAnswered("Nothing said.");
    if (tool != handOffName) {
      logFailure("voice", "a live model called an unknown tool");
      return const CallAnswered("There is no such tool.");
    }
    final request = nonBlank(stringArg(arguments, "request") ?? "");
    if (request != null) return WorkWanted(request);
    final again = !_corrected;
    _corrected = true;
    return CallAnswered(
      "Nothing was passed on: the request was empty.",
      again: again,
    );
  }
}
