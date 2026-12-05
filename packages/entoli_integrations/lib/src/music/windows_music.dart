import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";

import "windows_music.g.dart";

/// Whatever app has a media session, through the Global System Media
/// Transport Controls, the one playing first. GSMTC shares no library, so
/// there is nothing to search or play by name.
class WindowsMusic extends MusicIntegration {
  final _api = WindowsMusicApi();

  /// GSMTC asks no permission.
  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<NowPlaying?> nowPlaying() async {
    final now = await _api.nowPlaying();
    if (now == null) return null;
    Duration? ms(int? value) =>
        value == null ? null : Duration(milliseconds: value);
    return NowPlaying(
      player: now.player,
      title: now.title,
      artist: now.artist,
      album: now.album,
      state: switch (now.state) {
        WindowsMusicState.playing => PlaybackState.playing,
        WindowsMusicState.paused => PlaybackState.paused,
        WindowsMusicState.stopped => PlaybackState.stopped,
      },
      position: ms(now.positionMs),
      duration: ms(now.durationMs),
      shuffle: now.shuffle,
    );
  }

  @override
  Future<void> command(MusicCommand command) => switch (command) {
    MusicPlay() => _api.command(WindowsMusicCommand.play, null, null),
    MusicPause() => _api.command(WindowsMusicCommand.pause, null, null),
    MusicNext() => _api.command(WindowsMusicCommand.next, null, null),
    MusicPrevious() => _api.command(WindowsMusicCommand.previous, null, null),
    MusicSeek(:final position) => _api.command(
      WindowsMusicCommand.seek,
      position.inMilliseconds,
      null,
    ),
    MusicShuffle(:final on) => _api.command(
      WindowsMusicCommand.shuffle,
      null,
      on,
    ),
  };
}
