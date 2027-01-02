import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:audioplayers_platform_interface/audioplayers_platform_interface.dart";
import "package:entoli_core/agent/llm/llm_client.dart" show LlmException;
import "package:entoli_voice/remote_speaker.dart";
import "package:entoli_voice/voice_strategies.dart"
    show SpeechFailed, SpeechSignal, SpeechSilent;
import "package:flutter_test/flutter_test.dart";

/// The platform under `audioplayers`, stood in for. Its players are as broken
/// as the darwin one: a player that has played a clip never reports another
/// one ready, because the clip is still being torn down when the next is
/// handed over and the observation the wait hangs on is invalidated. So the
/// only way a reply is read out to the end is a player per clip.
class _Players extends AudioplayersPlatformInterface {
  final _streams = <String, StreamController<AudioEvent>>{};

  /// The clip each player was handed: a player gets one clip ever.
  final _clipOf = <String, String>{};

  /// The clips played, in the order they were played.
  final heard = <String>[];

  /// The players let go, by id.
  final released = <String>[];

  /// A clip whose preparation is held until [release]: a `play` still under way.
  Completer<void>? _held;
  Completer<void>? _entered;

  /// Makes the next clip wait to be prepared, answering once it is waiting.
  Future<void> hold() {
    _entered = Completer<void>();
    _held = Completer<void>();
    return _entered!.future;
  }

  /// Lets the held clip be prepared, or fail if its player was let go.
  void unhold() {
    _held?.complete();
    _held = null;
  }

  @override
  Future<void> create(String playerId) async {
    _streams[playerId] = StreamController<AudioEvent>.broadcast();
  }

  @override
  Future<void> dispose(String playerId) async {
    released.add(playerId);
    _clipOf.remove(playerId);
    await _streams.remove(playerId)?.close();
  }

  @override
  Future<void> setSourceUrl(
    String playerId,
    String url, {
    bool? isLocal,
    String? mimeType,
  }) async {
    if (_held case final held?) {
      _entered?.complete();
      await held.future;
      _held = null;
    }
    // The real player answers a second clip by waiting on an observation the
    // teardown invalidated: it never reports the clip ready.
    if (_clipOf.containsKey(playerId)) return Completer<void>().future;
    _clipOf[playerId] = url;
    _streams[playerId]!.add(
      const AudioEvent(eventType: AudioEventType.prepared, isPrepared: true),
    );
  }

  /// Whether a clip plays until [end] rather than ending at once.
  var endsOnCue = false;
  String? _playing;

  @override
  Future<void> resume(String playerId) async {
    final clip = _clipOf[playerId];
    if (clip == null) return;
    heard.add(clip);
    _playing = playerId;
    if (!endsOnCue) Timer.run(end);
  }

  /// The clip playing reaches its end.
  void end() => _streams[_playing]?.add(
    const AudioEvent(eventType: AudioEventType.complete),
  );

  @override
  Stream<AudioEvent> getEventStream(String playerId) =>
      _streams[playerId]!.stream;

  @override
  Future<void> release(String playerId) async {}

  @override
  Future<void> stop(String playerId) async {}

  @override
  Future<int?> getCurrentPosition(String playerId) async => null;

  /// Only the calls this test drives are answered: a new one shows up as a
  /// failure rather than as a silent no-op.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The global half of the same interface, which `AudioPlayer` initializes on
/// its way to the platform.
class _Global extends GlobalAudioplayersPlatformInterface {
  @override
  Future<void> init() async {}

  @override
  Stream<GlobalAudioEvent> getGlobalEventStream() =>
      const Stream<GlobalAudioEvent>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Waits for the sentence just said to reach the queue: a clip is written to a
/// file before it joins one, and nothing outside says when the write has landed.
Future<void> _queued() async {
  final speech = Directory(
    "${Directory.systemTemp.path}${Platform.pathSeparator}entoli-speech",
  );
  bool written() =>
      speech.existsSync() &&
      speech.listSync().any((file) => file.statSync().size == 3);
  while (!written()) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  // The write's continuation runs off the IO event, not off this timer.
  await Future<void>.delayed(const Duration(milliseconds: 10));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("a reply is read out to the end, not only its first sentence", () async {
    final players = _Players();
    AudioplayersPlatformInterface.instance = players;
    GlobalAudioplayersPlatformInterface.instance = _Global();
    final speaker = RemoteSpeaker((_) async => Uint8List.fromList([1, 2, 3]));
    final end = speaker.signals.firstWhere((signal) => signal is SpeechSilent);

    for (final sentence in ["One.", "Two.", "Three."]) {
      await speaker.speak(sentence);
    }

    await end.timeout(const Duration(seconds: 5));
    await speaker.dispose();
    expect(players.heard, hasLength(3));
    expect(players.released, hasLength(3));
  });

  test("a clip queued while the last one was starting is read next", () async {
    // A stop lands while the first clip's `play` is still under way, and the
    // clip said after it arrives while that play still holds the loop: a loop
    // that took its queue as it found it would leave the clip queued for a
    // caller that believed a play was already on.
    final players = _Players();
    AudioplayersPlatformInterface.instance = players;
    GlobalAudioplayersPlatformInterface.instance = _Global();
    final speaker = RemoteSpeaker((_) async => Uint8List.fromList([1, 2, 3]));
    final end = speaker.signals.firstWhere((signal) => signal is SpeechSilent);

    final starting = players.hold();
    await speaker.speak("One.");
    await starting;
    await speaker.stop();
    await speaker.speak("Two.");
    await _queued().timeout(const Duration(seconds: 5));
    players.unhold();

    await end.timeout(const Duration(seconds: 5));
    await speaker.dispose();
    expect(players.heard, hasLength(1));
  });

  test(
    "a clip ending while the next is being written is not the end",
    () async {
      final players = _Players()..endsOnCue = true;
      AudioplayersPlatformInterface.instance = players;
      GlobalAudioplayersPlatformInterface.instance = _Global();
      final second = Completer<Uint8List>();
      final speaker = RemoteSpeaker(
        (text) async =>
            text == "One." ? Uint8List.fromList([1, 2, 3]) : second.future,
      );
      final signals = <SpeechSignal>[];
      speaker.signals.listen(signals.add);

      await speaker.speak("One.");
      await speaker.speak("Two.");
      while (players.heard.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      second.complete(Uint8List.fromList([4, 5, 6]));
      // The first clip ends while the second's file is still being written.
      await Future<void>.delayed(Duration.zero);
      players.end();
      await Future<void>.delayed(Duration.zero);
      expect(signals, isEmpty);

      while (players.heard.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      players.end();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(signals.whereType<SpeechSilent>(), hasLength(1));
      await speaker.dispose();
    },
  );

  test("sentences refused by a rate limit are asked again, not lost", () async {
    // A free tier's per-minute quota runs out a few sentences into a long
    // message: three refusals in a row used to be the engine broken.
    final players = _Players();
    AudioplayersPlatformInterface.instance = players;
    GlobalAudioplayersPlatformInterface.instance = _Global();
    final refusals = <String, int>{};
    final speaker = RemoteSpeaker((text) async {
      final n = int.parse(text.replaceAll(RegExp(r"\D"), ""));
      if (n >= 3 && (refusals[text] = (refusals[text] ?? 0) + 1) <= 2) {
        throw const LlmException(
          "RESOURCE_EXHAUSTED",
          statusCode: 429,
          retryable: true,
        );
      }
      return Uint8List.fromList([1, 2, 3]);
    }, firstWait: const Duration(milliseconds: 1));
    final signals = <SpeechSignal>[];
    final end = Completer<void>();
    speaker.signals.listen((signal) {
      signals.add(signal);
      if (!end.isCompleted) end.complete();
    });

    for (var i = 0; i < 6; i++) {
      await speaker.speak("Sentence $i.");
    }

    await end.future.timeout(const Duration(seconds: 5));
    await speaker.dispose();
    expect(players.heard, hasLength(6));
    expect(signals.whereType<SpeechFailed>(), isEmpty);
  });
}
