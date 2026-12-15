import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/llm/live_tools.dart";
import "package:entoli_core/agent/llm/llm_client.dart";

/// The chat model of a live conversation put together from parts, answering as
/// a test says it does: each call is kept in [asked] and stays open until
/// [ends], so a reply can be cut in the middle.
class FakeTalker implements LlmClient {
  /// What each call was sent.
  final asked = <List<LlmMessage>>[];

  /// The tools the last call offered.
  var offered = const <LlmTool>[];

  late StreamController<LlmChunk> _answer;
  var _text = "";
  var _ids = 0;

  /// Whether nobody is listening to the last answer any more.
  bool get dropped => !_answer.hasListener;

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) {
    asked.add(messages);
    offered = tools;
    _text = "";
    return (_answer = StreamController()).stream;
  }

  void says(String text) {
    _text += text;
    _answer.add(LlmTextChunk(text));
  }

  /// The answer is whole, with [calls] at the end of it.
  void ends([List<LlmToolCall> calls = const []]) {
    _answer.add(
      LlmCompletion(
        message: LlmMessage(
          role: LlmRole.assistant,
          text: _text,
          toolCalls: calls,
        ),
        stop: calls.isEmpty ? LlmStop.answered : LlmStop.toolUse,
      ),
    );
    unawaited(_answer.close());
  }

  /// The model calls [tool] as the end of its answer; the call's id.
  String calls(String tool, [Map<String, dynamic> arguments = const {}]) {
    final id = "call-${++_ids}";
    ends([
      LlmToolCall(id: id, name: tool, argumentsJson: jsonEncode(arguments)),
    ]);
    return id;
  }

  String handsOff(String request) => calls(handOffName, {"request": request});

  void fails(Object error) {
    _answer.addError(error);
    unawaited(_answer.close());
  }

  @override
  void close() {}
}
