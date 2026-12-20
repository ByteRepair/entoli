import "dart:async";

import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/speech_text.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "turns_prompts.dart";
import "voice_dialogue.dart";
import "voice_state.dart";

/// The user and the agent taking turns: what is heard is said to the chat as
/// an ordinary turn, and the reply is read back out of the chat, so leaving
/// voice mode leaves a chat to read.
class TurnsDialogue implements VoiceDialogue {
  TurnsDialogue(this._stage, this._start, {Converse? converse})
    : _prompts = TurnsPrompts(_stage, converse);

  final VoiceStage _stage;
  final Future<VoiceSession> Function() _start;

  /// What the turn stops on, asked and answered aloud.
  final TurnsPrompts _prompts;

  VoiceSession? _session;
  StreamSubscription<VoiceEvent>? _events;
  var _closed = false;

  final _sentences = SentenceSplitter();

  /// The same reply, stripped. [SpeakableText] rather than [speakable]: this
  /// runs over the whole reply so far, four times a second, for as long as one
  /// streams.
  final _speakable = SpeakableText();

  /// The reply being read out, so a new one starts the splitter over, and the
  /// parts it was last read from: a chat change that touched no text has
  /// nothing new to say, and most of them do not.
  String? _reading;
  List<MessagePart>? _read;

  /// A turn flushes about sixty times a second, and each pass re-strips the
  /// whole reply so far. A sentence is only said once it is whole, so reading
  /// it four times a second is inaudibly different. One-shot and re-armed,
  /// never periodic: a timer that rearms itself forever is a widget test that
  /// never settles.
  Timer? _due;
  static const _readEvery = Duration(milliseconds: 250);

  @override
  Future<void> open() async {
    final session = await _start();
    if (_closed) {
      await session.dispose();
      throw LiveFailure.over;
    }
    _session = session;
    _events = session.events.listen(_onVoice);
    _prompts.follow(session);
  }

  @override
  ValueListenable<double>? get level => _session?.level;

  /// **Open only when it is the user's turn to speak**: not while a turn
  /// runs but for what it stops to ask, not while the reply is read out. A recogniser cannot tell the reply
  /// from the room, and not listening cannot be wrong about it. The cost is
  /// that talking over a reply does not stop it; Stop does.
  @override
  bool hearsDuring(VoiceStatus status) => status == VoiceStatus.listening;

  @override
  void setMicrophone(bool on, {required bool finish}) =>
      unawaited(_session?.setListening(on, finish: finish));

  /// Opens the microphone even with the turn still running, until the reply
  /// has more to say: what is heard meanwhile is said in the turn's place.
  @override
  Future<void> hush() async {
    _prompts.hush();
    await _session?.stopSpeaking();
    _sentences.reset();
    if (_stage.status == VoiceStatus.speaking) {
      _stage.show(VoiceStatus.listening);
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    _due?.cancel();
    _due = null;
    await _events?.cancel();
    await _prompts.close();
    await _session?.dispose();
  }

  void _onVoice(VoiceEvent event) {
    if (!_stage.isOn) return;
    switch (event) {
      case VoiceHeard() when _prompts.hasTheFloor:
        _prompts.heard(event);
      case VoiceHeard(:final text):
        unawaited(_say(text));
      case VoiceHearing() || VoiceHeardOut():
        break;
      case VoiceFellSilent():
        if (_stage.status == VoiceStatus.speaking) {
          _stage.show(_stage.unspoken);
        }
        _prompts.fellSilent();
      case VoiceFailed(:final message):
        _stage.fail(message);
    }
  }

  Future<void> _say(String text) async {
    if (text.trim().isEmpty || !_stage.isOn) return;
    // At once, which is what shuts the microphone on what was just heard.
    _stage.show(VoiceStatus.thinking);
    final chat = await _stage.chat();
    if (chat == null) return;
    // A turn still running here is one the user hushed, or whose utterance
    // arrived late: the microphone is otherwise shut while one runs.
    // Aborting waits for the turn to be written and closed, so what is said
    // next lands after it.
    if (_stage.isWorking) {
      await chat.abort();
      // That turn ending gave the microphone back.
      if (_stage.isOn) _stage.show(VoiceStatus.thinking);
    }
    // Sent whether or not the session is still on: these words were heard
    // while it was.
    await chat.send(text, spoken: true);
  }

  /// The reply, as it is written, turned into sentences and said. Reading it
  /// out of the chat rather than out of the event stream is what keeps voice
  /// mode a view: what is spoken is what the conversation holds.
  @override
  void chatChanged(ChatViewState? was, ChatViewState now) {
    if (!_stage.isOn) return;
    if (_session case final session?) _prompts.follow(session);
    final last = now.chat?.messages.lastOrNull;
    if (last == null || last.role != MessageRole.assistant) return;

    if (_reading != last.id) {
      _reading = last.id;
      _sentences.reset();
      // Seeded, not spoken. A reply met for the first time may already be
      // written (voice mode entered over a finished chat, or an interrupted
      // turn carried on), and only what arrives from now on is new.
      _heard(last);
      _read = last.parts;
    }
    // An approval, a question, a sub-agent starting: changes that carry no
    // new words. The reply is rebuilt part-list and all on every flush, so
    // identity is exact.
    if (!identical(_read, last.parts)) {
      _read = last.parts;
      _due ??= Timer(_readEvery, _readOn);
    }
    // The tail has no full stop to wait for, so it goes when the turn does.
    if ((was?.isRunning ?? false) && !now.isRunning) {
      _readOn();
      _speak(_sentences.flush());
      // A turn that said nothing aloud still ends, and the microphone opens.
      if (_stage.status == VoiceStatus.thinking) {
        _stage.show(VoiceStatus.listening);
      }
    }
  }

  /// [reply]'s new whole sentences. `textEnded` is what lets "Let me look." be
  /// said while the tool after it runs.
  List<String> _heard(Message reply) =>
      _sentences.add(_speakable.of(reply.plainText), ended: reply.textEnded);

  /// Whatever has become a whole sentence since the last look.
  void _readOn() {
    _due?.cancel();
    _due = null;
    final last = _stage.view?.chat?.messages.lastOrNull;
    if (last == null || last.id != _reading) return;
    _heard(last).forEach(_speak);
  }

  void _speak(String text) {
    if (text.trim().isEmpty) return;
    unawaited(_session?.speak(text));
    if (_stage.status != VoiceStatus.speaking) {
      _stage.show(VoiceStatus.speaking);
    }
  }
}
