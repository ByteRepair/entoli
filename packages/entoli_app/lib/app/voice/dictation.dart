import "dart:async";

import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "running_voice.dart";

/// What a composer's [Dictation] is doing.
sealed class DictationState {
  const DictationState();

  /// The user is dictating, as far as they can see.
  bool get isOn => true;
}

final class DictationOff extends DictationState {
  const DictationOff({this.error});

  /// Why it ended, where the user did not end it.
  final String? error;

  @override
  bool get isOn => false;
}

/// Loading the model and opening the microphone.
final class DictationStarting extends DictationState {}

final class DictationListening extends DictationState {
  const DictationListening(this.level);

  /// How loud the microphone is, 0 to 1.
  final ValueListenable<double> level;
}

/// Speaking a message into the composer rather than typing it: a voice
/// session that only listens, each utterance handed to [heard].
///
/// **Not voice mode**: nothing is sent and nothing is answered. It shares the
/// microphone with it, through [RunningVoice], so starting either ends the
/// other.
class Dictation extends ChangeNotifier implements MicrophoneHolder {
  Dictation(this._ref);

  /// How long the last sentence has to come back once the user has stopped.
  static const _lastWords = Duration(seconds: 10);

  final Ref _ref;
  final _heard = StreamController<String>.broadcast();

  DictationState _state = const DictationOff();
  _OpenSession? _open;
  Timer? _closing;
  bool _disposed = false;

  DictationState get state => _state;
  bool get isOn => _state.isOn;

  /// Each utterance, as it is transcribed.
  Stream<String> get heard => _heard.stream;

  Future<void> toggle() => isOn ? stop() : start();

  Future<void> start() async {
    if (_disposed || isOn) return;
    // Also what tells this start from a later one, once it has been waited on.
    final starting = DictationStarting();
    _show(starting);
    try {
      // Stopped a moment ago and still waiting on its last words.
      final open = _open ?? await _openSession();
      if (!identical(_state, starting)) {
        if (!identical(open, _open)) await open.close();
        return;
      }
      _open = open;
      _closing?.cancel();
      open.listen();
      _show(DictationListening(open.session.level));
    } catch (e) {
      voiceFailed("dictation did not start: $e");
      if (!identical(_state, starting)) return;
      // A StateError's own text is its message under a prefix.
      _show(DictationOff(error: e is StateError ? e.message : "$e"));
    }
  }

  /// The user has finished talking. The microphone shuts at once; the sentence
  /// they were on still lands when it is transcribed.
  Future<void> stop() async {
    if (!isOn) return;
    _show(const DictationOff());
    final open = _open;
    if (open == null) return;
    _closing = Timer(_lastWords, cancel);
    await open.finish();
  }

  /// End it now, dropping whatever has not been transcribed.
  Future<void> cancel() => _end(const DictationOff());

  @override
  Future<void> handOver() => cancel();

  @override
  void dispose() {
    _disposed = true;
    unawaited(_end(const DictationOff()));
    unawaited(_heard.close());
    super.dispose();
  }

  Future<_OpenSession> _openSession() async {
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
    final voice = _ref.read(voiceProvider);
    final work = _ref.read(backgroundWorkProvider);
    final running = _ref.read(runningVoiceProvider.notifier);
    await running.clear();
    final session = await voice.start(
      hearing: hearing,
      language: settings.voiceLanguage,
    );
    running.claim(this);
    return _OpenSession(
      session,
      work,
      onEvent: _onVoice,
      onStop: stop,
      onClosed: () => running.release(this),
    );
  }

  void _onVoice(VoiceEvent event) {
    switch (event) {
      case VoiceHeard(:final text):
        _heard.add(text);
        // The last words, which is all the session was still open for.
        if (!isOn) unawaited(cancel());
      case VoiceFailed(:final message):
        unawaited(_end(DictationOff(error: message)));
      case VoiceFellSilent():
        break;
    }
  }

  Future<void> _end(DictationOff state) async {
    _closing?.cancel();
    final open = _open;
    _open = null;
    if (isOn || state.error != null) _show(state);
    await open?.close();
  }

  void _show(DictationState state) {
    _state = state;
    if (!_disposed) notifyListeners();
  }
}

/// A [VoiceSession] being dictated into, and everything held for as long as it
/// is open.
class _OpenSession {
  _OpenSession(
    this.session,
    this._work, {
    required void Function(VoiceEvent event) onEvent,
    required void Function() onStop,
    required this._onClosed,
  }) {
    _events = session.events.listen(onEvent);
    // Stop, in the notification that says the microphone is open.
    _stops = _work.stopRequests
        .where((job) => job == BackgroundJob.voice)
        .listen((_) => onStop());
  }

  final VoiceSession session;
  final BackgroundWork _work;
  final void Function() _onClosed;
  late final StreamSubscription<VoiceEvent> _events;
  late final StreamSubscription<BackgroundJob> _stops;
  bool _listening = false;

  void listen() => _setListening(true);

  /// Shut the microphone, keeping the utterance in progress.
  Future<void> finish() => _setListening(false);

  Future<void> _setListening(bool on) async {
    if (on == _listening) return;
    _listening = on;
    unawaited(_work.listening(on));
    await session.setListening(on, finish: !on);
  }

  Future<void> close() async {
    if (_listening) unawaited(_work.listening(false));
    _listening = false;
    await _events.cancel();
    await _stops.cancel();
    await session.dispose();
    _onClosed();
  }
}
