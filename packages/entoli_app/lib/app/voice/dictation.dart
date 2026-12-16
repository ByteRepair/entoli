import "dart:async";

import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../read_aloud.dart";
import "running_voice.dart";

/// What a composer's [Dictation] is doing.
sealed class DictationState {
  const DictationState();

  /// The user is dictating, as far as they can see.
  bool get isOn => this is! DictationOff;
}

final class DictationOff extends DictationState {
  const DictationOff({this.error});

  /// Why it ended, where the user did not end it.
  final String? error;
}

/// Loading the model and opening the microphone.
final class DictationStarting extends DictationState {}

final class DictationListening extends DictationState {
  const DictationListening(this.level);

  /// How loud the microphone is, 0 to 1.
  final ValueListenable<double> level;
}

/// Speaking a message into the composer rather than typing it: a voice
/// session that only listens, each utterance handed to [onHeard].
///
/// **Not voice mode**: nothing is sent and nothing is answered. It shares the
/// microphone with it, through [RunningVoice], so starting either ends the
/// other.
class Dictation extends ChangeNotifier {
  Dictation(this._ref);

  /// How long what was said last has to come back once the user has stopped.
  static const _lastWords = Duration(seconds: 10);

  final Ref _ref;

  /// Given each utterance, as it is transcribed.
  void Function(String words)? onHeard;

  DictationState _state = const DictationOff();

  /// Outlives [isOn] by the last words, and is replaced by a later start.
  _DictationSession? _session;
  Timer? _closing;
  bool _disposed = false;

  DictationState get state => _state;
  bool get isOn => _state.isOn;

  Future<void> toggle() => isOn ? stop() : start();

  Future<void> start() async {
    if (_disposed || isOn) return;
    _closing?.cancel();
    _show(DictationStarting());
    // Stopped a moment ago, it may still be waiting on its last words.
    final session = _session ??= _DictationSession(_ref, this);
    try {
      final level = await session.open();
      if (level == null || !identical(session, _session)) return;
      _show(DictationListening(level));
    } catch (e) {
      voiceFailed("dictation did not start: $e");
      if (!identical(session, _session)) return;
      await _end(DictationOff(error: voiceErrorText(e)));
    }
  }

  /// The user has finished talking. The microphone shuts at once; what they
  /// said before that still lands when it is transcribed.
  Future<void> stop() async {
    switch (_state) {
      case DictationOff():
        return;
      case DictationStarting():
        return cancel();
      case DictationListening():
        _show(const DictationOff());
        _awaitLastWords();
        await _session?.finish();
    }
  }

  /// End it now, dropping whatever has not been transcribed.
  Future<void> cancel() => _end(const DictationOff());

  @override
  void dispose() {
    _disposed = true;
    unawaited(cancel());
    super.dispose();
  }

  void _onVoice(VoiceEvent event) {
    switch (event) {
      case VoiceHeard(:final text):
        onHeard?.call(text);
        if (!isOn) _awaitLastWords();
      case VoiceHeardOut():
        if (!isOn) unawaited(cancel());
      case VoiceFailed(:final message):
        unawaited(_end(DictationOff(error: message)));
      case VoiceFellSilent():
        break;
    }
  }

  void _awaitLastWords() {
    _closing?.cancel();
    _closing = Timer(_lastWords, cancel);
  }

  Future<void> _end(DictationOff state) async {
    _closing?.cancel();
    final session = _session;
    _session = null;
    if (isOn || state.error != null) _show(state);
    await session?.close();
  }

  void _show(DictationState state) {
    _state = state;
    if (!_disposed) notifyListeners();
  }
}

/// One [VoiceSession] being dictated into, and everything held for as long as
/// it is open. It is what claims the microphone, rather than its [Dictation],
/// so one abandoned while loading cannot release a later one's claim.
class _DictationSession implements MicrophoneHolder {
  _DictationSession(this._ref, this._dictation)
    : _work = _ref.read(backgroundWorkProvider),
      _running = _ref.read(runningVoiceProvider.notifier);

  final Ref _ref;
  final Dictation _dictation;
  final BackgroundWork _work;
  final RunningVoice _running;

  VoiceSession? _voice;
  StreamSubscription<VoiceEvent>? _events;
  StreamSubscription<BackgroundJob>? _stops;
  ProviderSubscription<String?>? _readAloud;
  bool _listening = false;
  bool _closed = false;

  /// Open the microphone, loading the model the first time. Gives its level,
  /// or null where this was closed meanwhile.
  Future<ValueListenable<double>?> open() async {
    final voice = _voice ?? await _load();
    if (voice == null || _closed) return null;
    _listening = true;
    unawaited(_work.listening(true));
    unawaited(voice.setListening(true));
    return voice.level;
  }

  /// Shut the microphone, keeping what was said into it.
  Future<void> finish() async {
    _listening = false;
    unawaited(_work.listening(false));
    await _voice?.setListening(false, finish: true);
  }

  Future<VoiceSession?> _load() async {
    final settings = _ref.read(appSettingsProvider);
    final hearing = voicePicks(
      settings,
      _ref.read(agentBackendProvider),
    ).hearing;
    if (hearing == null) {
      throw StateError(
        _ref.read(translationProvider).chat.pickATranscriptionModel,
      );
    }
    final port = _ref.read(voiceProvider);
    await _running.clear();
    if (_closed) return null;
    // Before loading, so voice mode opened meanwhile finds it to end.
    _running.claim(this);
    final voice = await port.start(
      hearing: hearing,
      language: settings.voiceLanguage,
    );
    if (_closed) {
      await voice.dispose();
      return null;
    }
    _voice = voice;
    _events = voice.events.listen(_dictation._onVoice);
    // Stop, in the notification that says the microphone is open.
    _stops = _work.stopRequests
        .where((job) => job == BackgroundJob.voice)
        .listen((_) => _dictation.stop());
    // It would write down what is being read out.
    _readAloud = _ref.listen(readAloudProvider, (_, reading) {
      if (reading != null) unawaited(_dictation.stop());
    });
    return voice;
  }

  @override
  Future<void> handOver() =>
      identical(_dictation._session, this) ? _dictation.cancel() : close();

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_listening) unawaited(_work.listening(false));
    _listening = false;
    _readAloud?.close();
    await _events?.cancel();
    await _stops?.cancel();
    await _voice?.dispose();
    _running.release(this);
  }
}
