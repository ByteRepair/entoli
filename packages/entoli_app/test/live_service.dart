import "dart:convert";

import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "fakes.dart";

/// The far side of a [FakeLiveCall], as OpenAI's Realtime API is: [client]
/// answers the request that makes the call, and the rest is what the service
/// says on its channel and what it was told there.
class LiveService {
  LiveService(this._voice);

  final FakeLiveVoice _voice;
  var _ids = 0;

  /// The request the call was made with.
  http.Request? made;

  /// What making a call is answered with.
  http.Response Function() answer = () => http.Response("answer", 201);

  late final http.Client client = MockClient((request) async {
    made = request;
    return answer();
  });

  FakeLiveCall get call => _voice.calls.last;

  List<Map<String, dynamic>> get told => call.sent;

  /// The context added, in order.
  List<String> get context => [
    for (final event in told)
      if (event case {
        "item": {"type": "message", "content": [{"text": final String text}]},
      })
        text,
  ];

  /// What each hand-off was answered with, by its id.
  Map<String, String> get results => {
    for (final event in told)
      if (event case {
        "item": {
          "type": "function_call_output",
          "call_id": final String id,
          "output": final String output,
        },
      })
        id: output,
  };

  /// How many replies were asked for.
  int get asked => count("response.create");

  int count(String type) => told.where((e) => e["type"] == type).length;

  void say(String type, [Map<String, dynamic> fields = const {}]) =>
      call.receive(jsonEncode({"type": type, ...fields}));

  /// The user starts speaking; the id of what they say.
  String userStarts() {
    final item = "user-${++_ids}";
    say("input_audio_buffer.speech_started", {"item_id": item});
    return item;
  }

  void heard(String item, String text) => say(
    "conversation.item.input_audio_transcription.completed",
    {"item_id": item, "transcript": text},
  );

  /// The user says [text], whole.
  void userSays(String text) {
    final item = userStarts();
    say("input_audio_buffer.speech_stopped", {"item_id": item});
    heard(item, text);
  }

  void replyStarts() {
    say("response.created");
    say("output_audio_buffer.started");
  }

  void replyEnds({String status = "completed"}) {
    say("response.done", {
      "response": {"status": status},
    });
    say(
      status == "cancelled"
          ? "output_audio_buffer.cleared"
          : "output_audio_buffer.stopped",
    );
  }

  /// The model says [text], whole.
  void replies(String text) {
    replyStarts();
    say("response.output_audio_transcript.done", {
      "item_id": "reply-${++_ids}",
      "transcript": text,
    });
    replyEnds();
  }

  /// The model calls [tool], as the whole of a reply; the call's id.
  String calls(String tool, Map<String, dynamic> arguments) {
    final id = "call-${++_ids}";
    say("response.created");
    say("response.output_item.done", {
      "item": {
        "type": "function_call",
        "status": "completed",
        "call_id": id,
        "name": tool,
        "arguments": jsonEncode(arguments),
      },
    });
    say("response.done", {
      "response": {"status": "completed"},
    });
    return id;
  }

  String handsOff(String request) => calls("hand_off", {"request": request});
}
