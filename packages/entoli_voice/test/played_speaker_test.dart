import "dart:async";
import "dart:io";

import "package:audioplayers_platform_interface/audioplayers_platform_interface.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_voice/mlx_voice.dart";
import "package:entoli_voice/remote_speaker.dart";
import "package:entoli_voice/voice_strategies.dart" show SpeechSilent;
import "package:flutter/services.dart";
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

  @override
  Future<void> resume(String playerId) async {
    final clip = _clipOf[playerId];
    if (clip == null) return;
    heard.add(clip);
    Timer.run(
      () => _streams[playerId]?.add(
        const AudioEvent(eventType: AudioEventType.complete),
      ),
    );
  }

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

  test("an MLX speaker disposed twice gives up its hold once", () async {
    AudioplayersPlatformInterface.instance = _Players();
    GlobalAudioplayersPlatformInterface.instance = _Global();
    const channel = MethodChannel("agent_chat/mlx");
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final evicts = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == "voiceEvict") evicts.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final phonon = speechModels.whereType<MlxSpeechModel>().first;
    final speaker = MlxSpeaker(
      MlxVoiceModels(available: () async => true),
      phonon,
    );
    speaker.signals.listen(null);

    await speaker.dispose();
    await speaker.dispose();
    expect(evicts, hasLength(1));
  });
}
