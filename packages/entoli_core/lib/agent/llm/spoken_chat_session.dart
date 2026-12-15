import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable;
import "package:uuid/uuid.dart";

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/speech_text.dart";
import "../../model/voice.dart";
import "live_tools.dart";
import "llm_client.dart";

/// A live conversation put together from parts: a [VoiceSession] hears the
/// user and speaks, and a chat model answers in between, a sentence spoken as
/// soon as it is written.
class SpokenChatSession implements LiveSession {
  SpokenChatSession(this._client, this._model, this._openVoice);

  final LlmClient _client;
  final String _model;
  final Future<VoiceSession> Function() _openVoice;

  final _events = StreamController<LiveEvent>();
  late final _SpokenLog _log;
  VoiceSession? _voice;
  var _closed = false;

  /// What the user is saying, as a caption's id, until it is written down.
  String? _utterance;

  /// From the asking of it until it has been heard to its end, or cut.
  _SpokenReply? _reply;

  /// A reply is to be made once nobody is speaking.
  var _owed = false;

  /// An empty hand-off has been sent back since the user last spoke. A model
  /// that repeats one is not asked a third time.
  var _corrected = false;

  @override
  Future<void> open(String instructions) async {
    _log = _SpokenLog(instructions);
    final voice = await _openVoice();
    if (_closed) return voice.dispose();
    _voice = voice;
    voice.events.listen(_onVoice);
  }

  @override
  Future<void> close() async {
    _closed = true;
    _reply?.cancel();
    await _voice?.dispose();
  }

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  bool get canBeSpokenOver => _voice?.canBeSpokenOver ?? false;

  @override
  ValueListenable<double>? get microphoneLevel => _voice?.level;

  @override
  ValueListenable<double>? get speakerLevel => null;

  /// What was being said is over as the microphone shuts. Words that come of
  /// it yet are an utterance of their own.
  @override
  void setMicrophone(bool on, {bool finish = false}) {
    unawaited(_voice?.setListening(on, finish: finish));
    if (!on && !_closed && _utterance != null) _heard("");
  }

  @override
  void tell(String context) => _log.add(context);

  /// The call itself was answered as it was made, since no request may go out
  /// with one open. This is what came of it.
  @override
  void completeHandOff(String id, String result) => _log.add(result);

  @override
  void askReply() {
    _owed = true;
    _replyIfFree();
  }

  @override
  void withdrawAsk() => _owed = false;

  @override
  void cutReply() {
    final reply = _reply;
    if (reply == null) return;
    _reply = null;
    reply.cancel();
    unawaited(_voice?.stopSpeaking());
    if (reply.isMaking) _log.reply(reply.said);
    if (reply.said.isEmpty) {
      // What it was to answer still stands.
      _owed = true;
    } else {
      _log.add("[The user cut you off, and may not have heard the end.]");
      _events.add(const ReplyEnded());
    }
  }

  void _onVoice(VoiceEvent event) {
    if (_closed) return;
    switch (event) {
      case VoiceBegan():
        _userSpeaks();
      case VoiceHeard(:final text):
        _userSpeaks();
        _heard(text);
      case VoiceCameToNothing():
        if (_utterance != null) _heard("");
      case VoiceFellSilent():
        _reply?.fellSilent();
      case VoiceFailed(:final message):
        _reply?.cancel();
        _reply = null;
        _events.add(LiveEnded(message));
        unawaited(_events.close());
        _closed = true;
    }
  }

  void _userSpeaks() {
    if (_utterance != null) return;
    cutReply();
    _events.add(UserSpoke(_utterance = const Uuid().v4()));
  }

  /// The utterance is over, with [text] in it, or nothing.
  void _heard(String text) {
    _events.add(
      CaptionHeard(_utterance!, LiveSpeaker.user, text, finished: true),
    );
    _utterance = null;
    if (text.isNotEmpty) {
      _corrected = false;
      _log.add(text);
      _owed = true;
    }
    _replyIfFree();
  }

  void _replyIfFree() {
    if (!_owed || _closed || _utterance != null || _reply != null) return;
    _owed = false;
    _reply = _SpokenReply(
      _client.stream(_log.open(), model: _model, tools: liveTools),
      _voice!,
      _events.add,
      onMade: _made,
      onOver: () {
        _reply = null;
        _replyIfFree();
      },
    );
  }

  void _made(String said, List<LlmToolCall> calls) {
    _log.reply(said, calls);
    for (final call in calls) {
      _log.result(call.id, _run(call));
    }
  }

  /// Does what [call] asks, and answers it.
  String _run(LlmToolCall call) {
    switch (call.name) {
      case handOffName:
        final request = handOffRequestIn(call.argumentsJson);
        if (request != null) {
          _events.add(HandOffAsked(call.id, request));
          return "Passed on. What comes of it will be told here.";
        }
        if (!_corrected) _owed = true;
        _corrected = true;
        return "Nothing was passed on: the request was empty.";
      case staySilentName:
        return "Nothing said.";
      default:
        logFailure("voice", "a live model called an unknown tool");
        return "There is no such tool.";
    }
  }
}

/// One reply, spoken while it is still being written.
class _SpokenReply {
  _SpokenReply(
    Stream<LlmChunk> chunks,
    this._voice,
    this._tell, {
    required this._onMade,
    required this._onOver,
  }) {
    _making = chunks.listen(
      _take,
      onError: _failed,
      onDone: _finished,
      cancelOnError: true,
    );
  }

  final VoiceSession _voice;
  final void Function(LiveEvent) _tell;

  /// Written to its end: what of it is said, and the tools it calls.
  final void Function(String said, List<LlmToolCall> calls) _onMade;

  /// Heard to its end too.
  final void Function() _onOver;

  late final StreamSubscription<LlmChunk> _making;
  final _id = const Uuid().v4();
  final _speakable = SpeakableText();
  final _sentences = SentenceSplitter();

  var _written = "";
  var _calls = const <LlmToolCall>[];

  /// What has been handed over to be spoken.
  String get said => _said.join(" ");
  final _said = <String>[];

  bool get isMaking => _isMaking;
  var _isMaking = true;
  var _isSpeaking = false;

  void _take(LlmChunk chunk) {
    switch (chunk) {
      case LlmTextChunk(:final text):
        _written += text;
        _sentences.add(_speakable.of(_written)).forEach(_say);
      case LlmCompletion(:final message, :final stop):
        // A provider that streams nothing says it all here.
        if (_written.isEmpty) _written = message.text;
        _sentences.add(_speakable.of(_written)).forEach(_say);
        // One cut short asks for half of something.
        if (stop != LlmStop.truncated && stop != LlmStop.refused) {
          _calls = message.toolCalls;
        }
      case LlmReasoningChunk() ||
          LlmReasoningSignature() ||
          LlmPromptProgress():
        break;
    }
  }

  void _say(String sentence) {
    if (sentence.isEmpty) return;
    if (_said.isEmpty) _tell(const ReplyStarted());
    _said.add(sentence);
    _isSpeaking = true;
    _tell(CaptionHeard(_id, LiveSpeaker.assistant, said));
    unawaited(_voice.speak(sentence));
  }

  void _failed(Object error) {
    logFailure("voice", "a live reply failed", error);
    _tell(ReplyFailed("$error"));
    _finished();
  }

  void _finished() {
    _say(_sentences.flush());
    _isMaking = false;
    _closeCaption();
    _onMade(said, _calls);
    if (!_isSpeaking) _over();
  }

  /// Everything handed over so far has been heard.
  void fellSilent() {
    _isSpeaking = false;
    if (!_isMaking) _over();
  }

  void _over() {
    if (_said.isNotEmpty) _tell(const ReplyEnded());
    _onOver();
  }

  void cancel() {
    unawaited(_making.cancel());
    if (_isMaking) _closeCaption();
  }

  void _closeCaption() {
    if (_said.isEmpty) return;
    _tell(CaptionHeard(_id, LiveSpeaker.assistant, said, finished: true));
  }
}

/// What the model has heard, said and been told, as a provider takes it.
class _SpokenLog {
  _SpokenLog(String instructions)
    : _instructions = LlmMessage(role: LlmRole.system, text: instructions);

  final LlmMessage _instructions;
  final _messages = <LlmMessage>[];

  /// Where the reply being made belongs: after what it was asked on, whatever
  /// has been added since.
  var _at = 0;

  /// Past this many characters the oldest half goes: a conversation may last
  /// hours, and a model on a phone remembers minutes.
  static const _limit = 24000;

  void add(String text) =>
      _messages.add(LlmMessage(role: LlmRole.user, text: text));

  void reply(String text, [List<LlmToolCall> calls = const []]) {
    if (text.isEmpty && calls.isEmpty) return;
    _put(LlmMessage(role: LlmRole.assistant, text: text, toolCalls: calls));
  }

  void result(String callId, String text) =>
      _put(LlmMessage(role: LlmRole.tool, toolCallId: callId, text: text));

  void _put(LlmMessage message) => _messages.insert(_at++, message);

  /// All of it, for a reply to be made on.
  List<LlmMessage> open() {
    _forget();
    _at = _messages.length;
    final sent = [_instructions];
    for (final message in _messages) {
      // Two user messages in a row are refused by some models' templates.
      if (message.role == LlmRole.user && sent.last.role == LlmRole.user) {
        final before = sent.removeLast();
        sent.add(before.copyWith(text: "${before.text}\n\n${message.text}"));
      } else {
        sent.add(message);
      }
    }
    return sent;
  }

  void _forget() {
    var size = _messages.fold(0, (sum, m) => sum + m.text.length);
    if (size <= _limit) return;
    var gone = 0;
    while (gone < _messages.length - 1 &&
        (size > _limit ~/ 2 || _messages[gone].role != LlmRole.user)) {
      size -= _messages[gone++].text.length;
    }
    _messages.removeRange(0, gone);
  }
}
