import "dart:async";

import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/speech_text.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "voice_dialogue.dart";
import "voice_state.dart";

/// Taking turns through two models: what one hears is said to the agent, and
/// the other reads the reply out. **It has no conversation of its own**: it
/// hands what it heard to `HostedChat.send` and reads the reply back out of
/// the chat, so a spoken turn is an ordinary turn — same model, same tools,
/// same records in `conv.jsonl`.
class CascadeDialogue implements VoiceDialogue {
  CascadeDialogue(this._stage, this._start);

  final VoiceStage _stage;

  /// Loads the two models and opens a session, its microphone shut.
  final Future<VoiceSession> Function() _start;

  VoiceSession? _session;
  StreamSubscription<VoiceEvent>? _events;
  var _closed = false;

  final _sentences = SentenceSplitter();

  /// The same reply, stripped. [SpeakableText] rather than [speakable]: this
  /// runs over the whole reply so far, four times a second, for as long as one
  /// streams. It answers what `speakable` answers at every length a reply
  /// passes through, which is what its own test asserts.
  final _speakable = SpeakableText();

  /// The reply being read out, so a new one starts the splitter over rather
  /// than carrying on from where the last one stopped, and the parts it was
  /// last read from — a chat state change that touched no text has nothing new
  /// to say, and most of them do not.
  String? _reading;
  List<MessagePart>? _read;

  /// A turn flushes about sixty times a second, and each pass re-strips the
  /// whole reply so far — which grows, so the cost over a turn is quadratic.
  /// Speech is spoken at human pace and a sentence is only said once it is
  /// whole, so reading it four times a second is inaudibly different and a
  /// fifteenth of the work. One-shot and re-armed, never periodic: a timer
  /// that rearms itself forever is a widget test that never settles.
  Timer? _due;
  static const _readEvery = Duration(milliseconds: 250);

  /// The microphone's, which may be open while the reply is read out and is
  /// not what is talking then.
  @override
  ValueListenable<double>? levelIn(VoiceStatus status) =>
      status == VoiceStatus.speaking ? null : _session?.level;

  @override
  ValueListenable<List<Caption>>? get captions => null;

  @override
  Future<void> open() async {
    final session = await _start();
    // Closed while the models loaded — the notification's Stop, or a pop
    // whose disposal has not landed yet. Without this the microphone opens
    // with nothing left to answer it.
    if (_closed) return unawaited(session.dispose());
    _session = session;
    _events = session.events.listen(_onVoice);
  }

  /// **It is open only when it is the user's turn to speak** — not while a turn
  /// runs, not while the reply is read out. That is what makes this a
  /// conversation rather than a room with a microphone in it.
  ///
  /// It answers one question and answers it exactly: *is the phone hearing
  /// itself?* Matching the reply's own words back against what came in, and
  /// waiting for a transcription before believing an interruption, were both
  /// inference about that — and neither could be reliable, because the reply
  /// and the room are one acoustic event to a recogniser. Not listening cannot
  /// be wrong about it. The loudness gate is not one of these and stays: it
  /// answers a different question, whether what was heard was meant for the
  /// phone at all, and a television is that whether or not anyone is speaking.
  ///
  /// The cost is that talking over a reply no longer stops it. Stop does, and
  /// it is under the orb the whole time.
  @override
  bool hears(VoiceViewState state) {
    if (!state.isOn || state.paused) return false;
    // Touch to speak: the button is the whole of it, and the turn it belongs to
    // is whichever one the user pressed it during.
    if (state.pushToTalk) return true;
    return state.status == VoiceStatus.listening;
  }

  /// [finish] keeps the sentence in flight. A close because the turn moved on
  /// drops it, and there is no third kind.
  @override
  void setMicrophone(bool on, {required bool finish}) =>
      unawaited(_session?.setListening(on, finish: finish));

  /// The way to interrupt an answer now that talking over one cannot be: the
  /// microphone is shut while it is being read out.
  @override
  Future<void> hush() async {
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
    final session = _session;
    _session = null;
    await _events?.cancel();
    _events = null;
    await session?.dispose();
  }

  void _onVoice(VoiceEvent event) {
    if (!_stage.isOn) return;
    switch (event) {
      case VoiceHeard(:final text):
        unawaited(_say(text));
      case VoiceFellSilent():
        if (_stage.status == VoiceStatus.speaking) {
          _stage.show(VoiceStatus.listening);
        }
      // The microphone is open on nothing else, so there is nothing to cut.
      case VoiceBegan() || VoiceCameToNothing():
        break;
      case VoiceFailed(:final message):
        _stage.show(VoiceStatus.failed, error: message);
    }
  }

  Future<void> _say(String text) async {
    if (text.trim().isEmpty || !_stage.isOn) return;
    // Not waited for where there is one: the microphone shuts on the word.
    if (_stage.chat == null && await _stage.openChat() == null) return;
    // A turn still running here is one whose utterance arrived late — the
    // microphone is shut for as long as one runs. Aborting waits for the turn
    // to be written and closed, so what is said next lands after it rather than
    // into it.
    if (_stage.view?.isRunning ?? false) await _stage.chat?.abort();
    if (!_stage.mounted) return;
    // Sent whether or not the session is still on — these words were heard
    // while it was. The status is not: a stopped session is not thinking.
    _stage.show(VoiceStatus.thinking);
    await _stage.chat?.send(text, spoken: true);
  }

  /// The reply, as it is written, turned into sentences and said. Reading it out
  /// of the chat rather than out of the event stream is what keeps voice mode a
  /// view: what is spoken is what the conversation holds.
  @override
  void follow(ChatViewState? was, ChatViewState now) {
    final last = now.chat?.messages.lastOrNull;
    if (last == null || last.role != MessageRole.assistant) return;

    if (_reading != last.id) {
      _reading = last.id;
      _sentences.reset();
      // Seeded, not spoken. A reply met for the first time may already be
      // written — entering voice mode over a finished chat, or carrying on an
      // interrupted turn, which is what the resume bar here is for — and only
      // what arrives from now on is new. `add`'s return is what would have
      // been said, and is dropped on purpose.
      _heard(last);
      _read = last.parts;
    }
    // An approval, a question, a sub-agent starting: state changes that carry
    // no new words, and there are more of them than there are words. The reply
    // is rebuilt part-list and all on every flush, so identity is exact.
    if (!identical(_read, last.parts)) {
      _read = last.parts;
      _due ??= Timer(_readEvery, _readOn);
    }
    // The tail has no full stop to wait for, so it goes when the turn does —
    // and whatever the timer was still holding goes with it.
    if ((was?.isRunning ?? false) && !now.isRunning) {
      _readOn();
      _speak(_sentences.flush());
      // A turn that said nothing out loud — one that only ran a command, or was
      // aborted — still ends. Without this the status sticks on `thinking` and
      // the microphone never opens again.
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
    for (final sentence in _heard(last)) {
      _speak(sentence);
    }
  }

  void _speak(String text) {
    if (text.trim().isEmpty) return;
    unawaited(_session?.speak(text));
    if (_stage.status != VoiceStatus.speaking) {
      _stage.show(VoiceStatus.speaking);
    }
  }
}
