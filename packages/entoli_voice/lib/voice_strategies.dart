import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:record/record.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/loudness.dart";
import "package:entoli_core/model/voice.dart";

/// The microphone, once the user has allowed it. `AudioRecorder` is the only
/// thing here that can ask for the grant, so both kinds of listener ask through
/// it: `SpeechRecognizer` reports a missing grant as an error rather than
/// asking, so nothing on that path would ask at all.
Future<AudioRecorder> openMicrophone() async {
  final recorder = AudioRecorder();
  if (await recorder.hasPermission()) return recorder;
  recorder.dispose();
  throw LiveFailure.microphoneRefused;
}

/// The listening half of a voice session: a microphone, voice activity, and
/// recognition. Emits [VoiceHeard] for transcribed utterances and [VoiceFailed]
/// on a fault it cannot recover from.
abstract class Listener {
  Stream<VoiceEvent> get events;

  /// How loud the microphone is, 0 to 1, for the voiceprint to follow.
  ValueListenable<double> get level;

  /// Open or shut the microphone. Nothing to listen with makes it a no-op.
  /// [finish] is [VoiceSession.setListening]'s: keep the utterance in progress
  /// rather than dropping it with the session.
  Future<void> setListening(bool on, {bool finish = false});

  Future<void> dispose();
}

/// Everything a [Listener] with a microphone behind it shares across engines:
/// the event stream, the level, and the [LoudnessGate] that decides whether
/// what was heard was meant for the phone.
abstract class MicrophoneListener implements Listener {
  MicrophoneListener(this.gate);

  /// Handed in only so a test can watch it.
  final LoudnessGate gate;

  /// Single-subscription, not broadcast: a failure to start is emitted before
  /// anything has subscribed, and a broadcast controller drops it on the floor.
  final _events = StreamController<VoiceEvent>();
  final _levelOf = ValueNotifier(0.0);

  /// Whether the microphone is open, false until something asks. What a shut
  /// microphone is allowed to *say* is [ComposedVoiceSession]'s; what is here
  /// is what only this side knows — a reading taken while it is shut is not a
  /// reading of the room.
  bool listening = false;

  bool closed = false;

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _levelOf;

  /// The shared half of [setListening]: the microphone's state, and the gate
  /// and the level going quiet with it.
  ///
  /// **The utterance is over whichever way this went**, and that is also what a
  /// `finish` needs: the result that arrives after one is one the gate has
  /// nothing to judge on and lets through. Whether anyone asked for it at all
  /// is [ComposedVoiceSession]'s.
  void asked(bool on) {
    listening = on;
    gate.quiet();
    _levelOf.value = 0;
  }

  /// One reading of how loud it is, on this gate's scale. Ignored with the
  /// microphone shut: what a cancelled engine reports on its way out is not the
  /// room this gate is measuring.
  void measured(double loudness) {
    if (closed || !listening) return;
    gate.measure(loudness);
    // Falls rather than drops, so the voiceprint follows a voice instead of
    // flickering with it — and rounded, so a floor creeping by a hundredth does
    // not wake the voiceprint at all: a `ValueNotifier` drops a write of what it
    // already holds, and this is on the audio path.
    final level = math.max(gate.level, _levelOf.value * _levelFall);
    _levelOf.value = (level * 100).round() / 100;
  }

  static const _levelFall = 0.8;

  /// An utterance, transcribed — emitted only if it was loud enough to have
  /// been meant for the phone. [judged] is an utterance the gate already let
  /// through when it ended.
  void heard(String text, {bool judged = false}) {
    if (closed) return;
    final spoken = judged || gate.spoken();
    final words = text.trim();
    // A cough is a speech segment to a detector and nothing to a conversation.
    if (words.isEmpty) return;
    // The arm nothing draws: a turn that never happens, and no way to tell it
    // from a microphone that is not working.
    if (!spoken) {
      return voiceFailed("utterance refused: too quiet for this room");
    }
    _events.add(VoiceHeard(words));
  }

  /// Nothing said before a `finish` is still on its way.
  void heardOut() {
    if (!closed) _events.add(const VoiceHeardOut());
  }

  void fail(Phrase message) {
    if (closed) return;
    voiceFailed("listening failed: $message");
    _events.add(VoiceFailed(message));
  }

  /// The half of [dispose] that is the same either way.
  void disposeParts() {
    // Not awaited: on a single-subscription stream the future from close waits
    // for a listener to take the done event off the buffer, and a listener
    // nobody subscribed to — which is what disposing one without starting it
    // means — would hang there forever.
    unawaited(_events.close());
    _levelOf.dispose();
  }
}

/// A signal from the speaker that the queue has drained and nothing is still
/// being generated — the session forwards it as [VoiceFellSilent]. Distinct
/// from [VoiceEvent] because a speaker has nothing to say about hearing or
/// interruption, which are the listener's.
sealed class SpeechSignal {
  const SpeechSignal();
}

class SpeechSilent extends SpeechSignal {
  const SpeechSilent();
}

class SpeechFailed extends SpeechSignal {
  const SpeechFailed(this.message);
  final Phrase message;
}

/// The speaking half: sentence-sized chunks queued and played. [signals]
/// carries the two things the session needs to know: silence and failure.
abstract class Speaker implements SpeechPlayback {
  Stream<SpeechSignal> get signals;

  Future<void> speak(String text);

  /// Drop what is queued and stop what is playing. What talking over the reply
  /// amounts to, and what leaving the screen does.
  Future<void> stop();

  Future<void> dispose();
}

/// How many sentences in a row a speaker may lose before the engine, rather
/// than the sentence, is what failed: a synthesiser refuses the odd utterance,
/// but a broken one refuses every one.
class SpeechFailures {
  static const _budget = 3;

  int _run = 0;

  /// A sentence was said, which is what clears the run: three failures
  /// straddling one that worked are three separate sentences, not an engine.
  void spoke() => _run = 0;

  /// A sentence will not be. True once enough of them have gone in a row that
  /// the engine is what to report.
  bool dropped() => ++_run >= _budget;
}

/// How far through what a speaker has been handed the audio has got, counted
/// in characters of speech: what has been heard, plus how much of the sentence
/// being said. That is the whole of [SpeechPlayback.progress]; only where
/// inside the sentence the engine has got to is its own estimate.
class SpeechProgress {
  final _progress = ValueNotifier<double>(0);
  final _loudness = ValueNotifier<double>(0);

  /// Characters handed over since the last [clear], and how many of those are
  /// behind us.
  var _handed = 0;
  var _heard = 0;

  ValueListenable<double> get progress => _progress;

  /// [SpeechPlayback.loudness], set with each [report].
  ValueListenable<double> get loudness => _loudness;

  void queued(int chars) => _handed += chars;

  /// Handed over and then not said: dropped by the engine, or never taken.
  void untaken(int chars) => _handed -= chars;

  void heard(int chars) => _heard += chars;

  /// [current] is the length of the sentence being said and [within] how many
  /// characters of it have been: held to that sentence, and to the whole.
  /// [loudness] is how loud it is there.
  void report({
    required int current,
    required double within,
    double loudness = 0,
  }) {
    _loudness.value = current > 0 ? loudness.clamp(0.0, 1.0) : 0;
    if (_handed <= 0) {
      _progress.value = 0;
      return;
    }
    final said = _heard + within.clamp(0.0, current.toDouble());
    _progress.value = (said / _handed).clamp(0.0, 1.0);
  }

  void clear() {
    _handed = 0;
    _heard = 0;
    _progress.value = 0;
    _loudness.value = 0;
  }

  void dispose() {
    _progress.dispose();
    _loudness.dispose();
  }
}

/// A [VoiceSession] composed of a [Listener] and a [Speaker], neither knowing
/// about the other. It owns one rule: what a microphone that has been shut is
/// still allowed to say.
class ComposedVoiceSession implements VoiceSession {
  ComposedVoiceSession(this._listener, this._speaker) {
    _listener?.events.listen(_onListener);
    _speaker?.signals.listen(_onSpeaker);
  }

  final Listener? _listener;
  final Speaker? _speaker;

  final _events = StreamController<VoiceEvent>.broadcast();
  final _levelOf = ValueNotifier(0.0);

  /// A session with nothing speaking behind it: there is never any progress to
  /// report, and nothing that could hold or slow speech down.
  final _quiet = ValueNotifier(0.0);

  /// What [setListening] was last told, and whether what was said before it was
  /// shut is still wanted.
  bool _listening = false;
  bool _finishing = false;

  /// **A shut microphone says nothing.** Neither engine stops on the instant it
  /// is asked to: a cancelled `SpeechRecognizer` session flushes what it had,
  /// and audio already handed to sherpa's worker decodes after the recorder is
  /// released. Forwarded, that is words nobody spoke into a microphone that is
  /// off.
  ///
  /// The exception is the utterance a `finish` asked for, the user muting.
  bool _wanted(VoiceEvent event) {
    // Reopened since the `finish` this answers.
    if (_listening) return event is! VoiceHeardOut;
    if (!_finishing) {
      voiceLog(() => "dropped ${event.runtimeType}: the microphone is shut");
      return false;
    }
    _finishing = _speaker == null && event is! VoiceHeardOut;
    return true;
  }

  /// A failure is the session's whatever the microphone is doing, since it is
  /// why it is doing nothing. Everything else is [_wanted]'s to allow.
  void _onListener(VoiceEvent event) {
    if (event is VoiceFailed || _wanted(event)) _events.add(event);
  }

  void _onSpeaker(SpeechSignal signal) {
    switch (signal) {
      case SpeechSilent():
        _events.add(const VoiceFellSilent());
      case SpeechFailed(:final message):
        voiceFailed("speaking failed: $message");
        _events.add(VoiceFailed(message));
    }
  }

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level {
    final listener = _listener;
    return listener != null ? listener.level : _levelOf;
  }

  @override
  Future<void> setListening(bool on, {bool finish = false}) {
    if (on == _listening) return Future.value();
    // Set before the call rather than after it: what the engine does with the
    // request takes a platform hop, and anything it flushes in between is
    // exactly what these are here to drop.
    _listening = on;
    _finishing = !on && finish;
    voiceLog(() => on ? "microphone open" : "microphone shut");
    return _listener?.setListening(on, finish: finish) ?? Future.value();
  }

  @override
  Future<void> speak(String text) async => _speaker?.speak(text);

  @override
  Future<void> stopSpeaking() async => _speaker?.stop();

  @override
  ValueListenable<double> get progress => _speaker?.progress ?? _quiet;

  @override
  ValueListenable<double> get loudness => _speaker?.loudness ?? _quiet;

  @override
  Future<bool> setRate(double rate) async =>
      await _speaker?.setRate(rate) ?? false;

  @override
  bool get canPause => _speaker?.canPause ?? false;

  @override
  Future<void> pause() async {
    await _speaker?.pause();
  }

  @override
  Future<void> resume() async {
    await _speaker?.resume();
  }

  @override
  Future<void> dispose() async {
    await _listener?.dispose();
    await _speaker?.dispose();
    await _events.close();
    _levelOf.dispose();
    _quiet.dispose();
  }
}

/// How every `Voice.start` finishes: a speaker that refuses must not orphan
/// the listener, which holds a recorder, an isolate or a subscription.
Future<VoiceSession> composeSession(
  Listener? listener,
  Future<Speaker?> speaker,
) async {
  try {
    return ComposedVoiceSession(listener, await speaker);
  } catch (_) {
    await listener?.dispose();
    rethrow;
  }
}
