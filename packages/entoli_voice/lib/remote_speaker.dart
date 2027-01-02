import "dart:async";

import "package:entoli_core/agent/llm/llm_client.dart" show LlmException;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/voice.dart";

import "played_speaker.dart";

/// The speaking half for a provider's speech model: each sentence a request,
/// played by [PlayingSpeaker]. Needs no sherpa, so it is every platform's.
class RemoteSpeaker extends PlayingSpeaker {
  RemoteSpeaker(
    this._synthesize, {
    this.firstWait = const Duration(seconds: 2),
  });

  final Synthesize _synthesize;

  /// How long a sentence refused with a retryable error waits before it is
  /// asked again, doubling each time.
  final Duration firstWait;

  /// Five waits, about a minute from two seconds: a free tier's quota is per
  /// minute and a message is a request per sentence, so a long one runs into
  /// it a few sentences in. Counted as lost instead, three such refusals in a
  /// row judged the engine broken and cut off the clip playing.
  static const _retries = 5;

  /// The last sentence asked for, so the next waits for it: concurrent
  /// requests come back in whatever order the network likes.
  Future<void> _asked = Future.value();

  /// The wait before a retry, cut short by [stop] so the next batch is not
  /// queued behind a sentence nobody wants any more.
  Completer<void>? _waiting;

  @override
  Future<void> speak(String text) async {
    if (!usable || text.trim().isEmpty) return;
    final batch = queued(text);
    _asked = _asked.then((_) => _say(batch, text));
  }

  Future<void> _say(int batch, String text) async {
    var wait = firstWait;
    for (var attempt = 0; ; attempt++) {
      // Stopped while it waited its turn: nobody wants it any more.
      if (!usable || batch != generation) return;
      try {
        final audio = await _synthesize(text);
        audio.isEmpty ? lost(batch) : generated(batch, audio);
        return;
      } catch (e) {
        if (e is! LlmException || !e.retryable || attempt == _retries) {
          lost(batch, Phrase((tr) => tr.model.speechFailedWhy(error: "$e")));
          return;
        }
        voiceFailed("sentence refused, asked again in ${wait.inSeconds}s: $e");
        await _pause(wait);
        wait *= 2;
      }
    }
  }

  Future<void> _pause(Duration length) {
    final waiting = _waiting = Completer<void>();
    final timer = Timer(length, _wake);
    return waiting.future.whenComplete(timer.cancel);
  }

  void _wake() {
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  @override
  Future<void> stop() {
    _wake();
    return super.stop();
  }

  @override
  Future<void> dispose() {
    _wake();
    return super.dispose();
  }
}
