import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/speech_text.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "read_aloud_playback.dart";
import "voice/voice_models.dart";
import "voice/voice_slots.dart";

/// Reading one thing out loud: a message, from the button under it, or the
/// preview line, from the button beside the voice picker.
///
/// One of them, deliberately: two notifiers would be two voices talking over
/// each other, and the second would have to load a second copy of the model.
///
/// **Not voice mode.** There is no microphone, no recognition model and no
/// conversation: the session is the speech model and nothing else, and it is
/// let go the moment the message has been read — a speech model is tens of
/// megabytes of a phone's memory to hold for a button nobody may press again.
///
/// What is being said, how far in it is and what the bar's buttons do are
/// [playback]'s; this starts the session and lets it go.
class ReadAloud extends Notifier<String?> {
  /// The bar's model, owned here since there is one reading at a time.
  late final ReadAloudPlayback playback = ReadAloudPlayback(stop: stop);

  VoiceSession? _session;
  StreamSubscription<VoiceEvent>? _events;
  var _disposed = false;

  @override
  String? build() {
    ref.onDispose(() {
      _disposed = true;
      unawaited(_close());
      playback.dispose();
    });
    return null;
  }

  /// Returns what went wrong, or null — a snack bar belongs to the page that
  /// has a `Scaffold`, not to a notifier.
  Future<String?> toggle(String id, String said, {VoicePick? sample}) async {
    final reading = state;
    await stop();
    if (reading == id) return null;

    final settings = ref.read(resolvedSettingsProvider);
    final speaking = speakingOf(
      sample ?? readingPick(settings),
      ref.read(agentBackendProvider),
    );
    if (speaking == null) {
      return ref.read(translationProvider).chat.noSpeechModelIsPicked;
    }
    final text = speakable(said);
    if (text.trim().isEmpty) return null;

    // Before the loading, so the button says what it is doing while a hundred
    // megabytes of model are read off a phone's disk.
    state = id;
    try {
      final session = await ref
          .read(voiceProvider)
          .start(
            speaking: speaking,
            speaker: speakerOf(speaking, settings),
            language: settings.voiceLanguage,
          );
      // Tapped again while it loaded, or the app was left: the session is the
      // only thing that has to be undone; the state already is.
      if (_disposed || state != id) {
        await session.dispose();
        return null;
      }
      _session = session;
      // The session is what knows when the last sentence has actually been
      // heard — nothing here can tell generating from playing — and when the
      // engine itself has gone: either way the reading is over and the bar
      // comes down with it.
      _events = session.events.listen((event) {
        if (event is VoiceFellSilent || event is VoiceFailed) {
          unawaited(stop());
        }
      });
      // A message has a bar under it; the preview line in settings is read
      // through the same session and has none.
      await playback.start(
        id: id,
        text: text,
        session: session,
        barred: sample == null,
      );
    } catch (e) {
      await stop();
      if (_disposed) return null;
      return LiveFailure.wordsOf(e).said(ref.read(translationProvider));
    }
    return null;
  }

  Future<void> stop() async {
    if (_disposed || state == null) return;
    state = null;
    playback.clear();
    await _close();
  }

  Future<void> _close() async {
    final session = _session;
    _session = null;
    await _events?.cancel();
    _events = null;
    await session?.dispose();
  }
}

/// A question and an answer's worth: enough to hear a voice's rhythm rather
/// than one word of it.
const previewSpeech = "Hi, how are you? What can I do for you?";

final readAloudProvider = NotifierProvider<ReadAloud, String?>(ReadAloud.new);

/// What the bar above the composer draws and its buttons do.
final readAloudPlaybackProvider = Provider<ReadAloudPlayback>(
  (ref) => ref.watch(readAloudProvider.notifier).playback,
);
