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
///
/// Given sight, it is shown the screen afresh with every ask, the picture
/// before alone, and a lent tool's answer is an ask of its own: a model
/// working the screen goes on, a picture at a time, until it answers without
/// one.
class ComposedSession implements LiveSession {
  ComposedSession(this._client, this._model, this._openVoice);

  final LlmClient _client;
  final String _model;
  final Future<VoiceSession> Function() _openVoice;

  var _brief = const LiveBrief("");
  var _tools = const <LlmTool>[];

  /// The conversation is started over, its instructions and the user's words
  /// replayed with a fresh picture, once it is this long.
  static const _resetAt = 400000;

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

  /// Everything the user said, which a reset replays.
  final _said = <String>[];

  /// Which ask is the newest: one that waited on its picture past a newer
  /// one is dropped.
  var _ask = 0;

  /// Whether an ask is waiting on its picture, which is answering as much
  /// as a reply being written is.
  var _looking = false;

  final _sentences = SentenceSplitter();
  var _speaking = false;

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  ValueListenable<double>? get level => _voice?.level;

  @override
  bool get watches => false;

  @override
  bool get canBeSpokenOver => false;

  @override
  Future<void> open(LiveBrief brief) async {
    _brief = brief;
    _tools = [
      for (final (:name, :description, :schema) in brief.declared)
        LlmTool(name: name, description: description, schema: schema),
    ];
    _log.add(LlmMessage(role: LlmRole.system, text: brief.instructions));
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
      if (_answering != null || _looking) return;
    }
    _answer();
  }

  @override
  void hush() {
    _ask++;
    _looking = false;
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
        _said.add(text.trim());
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
    _answering = null;
    _sentences.reset();
    final ask = ++_ask;
    final heard = _heard.join(" ");
    unawaited(_lookThenAsk(ask, heard));
  }

  Future<void> _lookThenAsk(int ask, String heard) async {
    _resetIfFull();
    _looking = true;
    final LivePicture? picture;
    try {
      picture = await _brief.sight?.look();
    } finally {
      if (ask == _ask) _looking = false;
    }
    if (ask != _ask || _closing != null || _unanswered.isNotEmpty) return;
    final said = StringBuffer();
    final speech = SpeakableText();
    _answering = _client
        .stream(
          [
            ..._log,
            if (heard.isNotEmpty) LlmMessage(role: LlmRole.user, text: heard),
            if (picture != null)
              LlmMessage(
                role: LlmRole.user,
                text: picture.caption,
                attachments: [
                  LlmAttachment(
                    filename: "screen.jpg",
                    mimeType: "image/jpeg",
                    bytes: picture.jpeg,
                  ),
                ],
              ),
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
    final lent = <String>{};
    for (final LlmToolCall(:id, :name, :argumentsJson) in reply.toolCalls) {
      switch (name) {
        case _ when _brief.lent(name) != null && lent.add(name):
          _unanswered.add(id);
          unawaited(_run(id, _brief.lent(name)!, argumentsJson));
        case HandOffTool.name || AnswerTool.name when !calls.containsKey(name):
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
    } else if (lent.isNotEmpty) {
      // Its words went with the work, which answers them.
      if (heard.isNotEmpty || reply.text.trim().isNotEmpty) {
        _events.add(Answered(heard: heard, said: reply.text.trim()));
      }
    } else if (reply.text.trim().isNotEmpty ||
        reply.toolCalls.any((call) => call.name == SilenceTool.name)) {
      _events.add(Answered(heard: heard, said: reply.text.trim()));
    }
    if (_told.isNotEmpty) _answer();
  }

  /// Runs the lent [tool] for call [id], then asks again: what came of it
  /// is the model's to look at.
  Future<void> _run(String id, LiveTool tool, String argumentsJson) async {
    String result;
    try {
      result = await tool.run(decodeArgs(argumentsJson) ?? const {});
    } catch (e) {
      logFailure("voice", "${tool.name} failed", e.runtimeType);
      result = "Failed: $e";
    }
    if (_closing != null || !_unanswered.remove(id)) return;
    _settle(id, result);
    _answer();
  }

  /// Starts the conversation over where it has grown too long, its
  /// instructions and what the user said replayed: the picture that comes
  /// with the next ask shows where things stand.
  void _resetIfFull() {
    final length = _log.fold(0, (sum, m) => sum + m.text.length);
    if (length < _resetAt || _unanswered.isNotEmpty) return;
    final instructions = _log.first;
    _log
      ..clear()
      ..add(instructions)
      ..add(
        LlmMessage(
          role: LlmRole.user,
          text:
              "Replaying submitted instructions with a new picture. "
              "What the user said so far:\n${_said.join("\n")}",
        ),
      );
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
