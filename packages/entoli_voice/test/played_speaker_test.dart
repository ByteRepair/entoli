import "dart:async";
import "dart:typed_data";

import "package:audioplayers_platform_interface/audioplayers_platform_interface.dart";
import "package:entoli_voice/remote_speaker.dart";
import "package:entoli_voice/voice_strategies.dart" show SpeechSilent;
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
}
