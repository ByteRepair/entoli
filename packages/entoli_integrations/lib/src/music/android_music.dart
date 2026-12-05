import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";

import "android_music.g.dart";

/// Whatever app is playing, through its media session: Android hands an
/// app the sessions only once the user gives it notification access in the
/// system's settings. Playing by name is the play-from-search intent, which
/// the music app answers itself; no library to search is shared.
class AndroidMusic extends MusicIntegration implements PlaysMusicByQuery {
  final _api = AndroidMusicApi();

  @override
  Future<IntegrationAccess> access() async => await _api.granted()
      ? IntegrationAccess.granted
      : IntegrationAccess.inSettings;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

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
        AndroidMusicState.playing => PlaybackState.playing,
        AndroidMusicState.paused => PlaybackState.paused,
        AndroidMusicState.stopped => PlaybackState.stopped,
      },
      position: ms(now.positionMs),
      duration: ms(now.durationMs),
      shuffle: now.shuffle,
    );
  }

  @override
  Future<void> command(MusicCommand command) => switch (command) {
    MusicPlay() => _api.command(AndroidMusicCommand.play, null, null),
    MusicPause() => _api.command(AndroidMusicCommand.pause, null, null),
    MusicNext() => _api.command(AndroidMusicCommand.next, null, null),
    MusicPrevious() => _api.command(AndroidMusicCommand.previous, null, null),
    MusicSeek(:final position) => _api.command(
      AndroidMusicCommand.seek,
      position.inMilliseconds,
      null,
    ),
    MusicShuffle(:final on) => _api.command(
      AndroidMusicCommand.shuffle,
      null,
      on,
    ),
  };

  @override
  Future<void> playQuery(String query) => _api.playQuery(query);
}
