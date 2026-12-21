import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable;

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/speech_text.dart";
import "../../model/tool_arg.dart";
import "../../model/voice.dart";
import "live_events.dart";
import "llm_client.dart";

/// A live conversation put together out of three models: one hears, a chat
/// model answers, one speaks. It answers a whole utterance at a time and its
/// reply is read out as it is written, so it is slower to the first sound
/// than a speech-to-speech model and flatter of voice; it runs wherever the
/// three do, the device's own engines included.
///
/// It speaks and hears through one [VoiceSession], which takes nothing it
/// plays out of what it hears: the microphone is shut while it speaks.
class ComposedSession implements LiveSession {
  ComposedSession(this._client, this._model, this._openVoice);

  final LlmClient _client;
  final String _model;
  final Future<VoiceSession> Function() _openVoice;

  static final _tools = [
    for (final (:name, :description, :schema) in liveTools)
      LlmTool(name: name, description: description, schema: schema),
  ];

  VoiceSession? _voice;
  StreamSubscription<VoiceEvent>? _hearing;
  StreamSubscription<LlmChunk>? _answering;
  final _events = LiveEvents();

  /// The conversation as the chat model reads it, and what the user has said
  /// since its last answer, which joins it with that answer.
  final _log = <LlmMessage>[];
  final _heard = <String>[];

  /// The calls the model is waiting to hear back on, by id. Nothing is asked
  /// of it before then: a provider refuses a call left unanswered.
  final _unanswered = <String>{};

  /// What it was told while a call was unanswered, which may not come
  /// between the call and its answer, or while it was answering.
  final _told = <LlmMessage>[];

  final _sentences = SentenceSplitter();
  var _speaking = false;

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  ValueListenable<double>? get level => _voice?.level;

  @override
  bool get canBeSpokenOver => false;

  @override
  Future<void> open(String instructions) async {
    _log.add(LlmMessage(role: LlmRole.system, text: instructions));
    final voice = await _openVoice();
    if (_closing != null) {
      await voice.dispose();
      throw LiveFailure.over;
    }
    _voice = voice;
    _hearing = voice.events.listen(_onVoice);
  }

  @override
  void setMicrophone(bool on, {bool finish = false}) =>
      unawaited(_voice?.setListening(on, finish: finish));

  @override
  void report(String result, {ToolCalled? to}) {
    if (to != null && _unanswered.remove(to.id)) {
      _settle(to.id, result);
    } else {
      // As the user's, marked: a provider takes its instructions only first.
      _told.add(
        LlmMessage(
          role: LlmRole.user,
          text: "[About the work, not from the user] $result",
        ),
      );
      // Left to finish what it is saying, it reads this after.
      if (_answering != null) return;
    }
    _answer();
  }

  @override
  void hush() {
    unawaited(_answering?.cancel());
    _answering = null;
    _sentences.reset();
    unawaited(_voice?.stopSpeaking());
    _spoke(false);
  }

  Future<void>? _closing;

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _answering?.cancel();
    await _hearing?.cancel();
    await _voice?.dispose();
    _events.end();
  }

  void _onVoice(VoiceEvent event) {
    switch (event) {
      case VoiceHeard(:final text):
        if (text.trim().isEmpty) return;
        _heard.add(text.trim());
        _answer();
      case VoiceHearing() || VoiceHeardOut():
        break;
      case VoiceFellSilent():
        _spoke(false);
      case VoiceFailed(:final message):
        _events.end(message);
    }
  }

  /// Asks the model to answer the conversation as it stands, in place of any
  /// answer still being written: that one had not heard it all.
  void _answer() {
    if (_closing != null || _unanswered.isNotEmpty) return;
    _log.addAll(_told);
    _told.clear();
    unawaited(_answering?.cancel());
    _sentences.reset();
    final heard = _heard.join(" ");
    final said = StringBuffer();
    final speech = SpeakableText();
    _answering = _client
        .stream(
          [
            ..._log,
            if (heard.isNotEmpty) LlmMessage(role: LlmRole.user, text: heard),
          ],
          model: _model,
          tools: _tools,
        )
        .listen(
          (chunk) {
            switch (chunk) {
              case LlmTextChunk(:final text):
                said.write(text);
                _sentences.add(speech.of("$said")).forEach(_say);
              case LlmCompletion(:final message):
                _answered(heard, message);
              default:
            }
          },
          onError: (Object e) {
            logFailure("voice", "the conversation's model did not answer", e);
            _events.end(LiveFailure.wordsOf(e));
          },
        );
  }

  void _answered(String heard, LlmMessage reply) {
    _answering = null;
    _heard.clear();
    if (heard.isNotEmpty) {
      _log.add(LlmMessage(role: LlmRole.user, text: heard));
    }
    _log.add(reply);
    _sentences.add(speakable(reply.text), ended: true).forEach(_say);
    _say(_sentences.flush());

    final calls = <String, ToolCalled>{};
    for (final LlmToolCall(:id, :name, :argumentsJson) in reply.toolCalls) {
      switch (name) {
        case HandOffTool.name || AnswerTool.name || SendNowTool.name
            when !calls.containsKey(name):
          calls[name] = ToolCalled.of(
            name,
            id,
            arguments: decodeArgs(argumentsJson),
            heard: calls.isEmpty ? heard : "",
          );
        case SilenceTool.name:
          _settle(id, SilenceTool.result);
        default:
          _settle(id, "Not done: each tool once at a time, and no other tool.");
      }
    }
    if (calls.isNotEmpty) {
      _unanswered.addAll(calls.values.map((call) => call.id));
      calls.values.forEach(_events.add);
    } else if (reply.text.trim().isNotEmpty ||
        reply.toolCalls.any((call) => call.name == SilenceTool.name)) {
      _events.add(Answered(heard: heard, said: reply.text.trim()));
    }
    if (_told.isNotEmpty) _answer();
  }

  /// Answers the model's call [id].
  void _settle(String id, String result) =>
      _log.add(LlmMessage(role: LlmRole.tool, toolCallId: id, text: result));

  void _say(String sentence) {
    if (sentence.trim().isEmpty) return;
    unawaited(_voice?.speak(sentence));
    _spoke(true);
  }

  void _spoke(bool speaking) {
    if (_speaking == speaking) return;
    _speaking = speaking;
    _events.add(VoiceSpeaking(speaking));
  }
}
