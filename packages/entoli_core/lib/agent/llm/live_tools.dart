import "dart:convert";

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

/// What a call of [handOffName] asks for, or null where it says nothing.
String? handOffRequestIn(String arguments) {
  try {
    if (jsonDecode(arguments) case {
      "request": final String request,
    } when request.trim().isNotEmpty) {
      return request.trim();
    }
  } on FormatException {
    // As empty.
  }
  return null;
}
