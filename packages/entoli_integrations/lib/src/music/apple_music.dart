import "dart:io";

import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";

import "apple_music.g.dart";

/// The music player on Apple: Music.app over Apple Events on macOS, the
/// system music player and the device's library on iOS. Both search the
/// library and play by name.
class AppleMusic extends MusicIntegration
    implements SearchesMusic, PlaysMusicByQuery {
  final _api = AppleMusicApi();

  @override
  Future<IntegrationAccess> access() async => _access(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      _access(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<NowPlaying?> nowPlaying() async {
    final now = await _api.nowPlaying();
    if (now == null) return null;
    Duration? seconds(double? s) =>
        s == null ? null : Duration(milliseconds: (s * 1000).round());
    return NowPlaying(
      title: now.title,
      artist: now.artist,
      album: now.album,
      state: switch (now.state) {
        AppleMusicState.playing => PlaybackState.playing,
        AppleMusicState.paused => PlaybackState.paused,
        AppleMusicState.stopped => PlaybackState.stopped,
      },
      position: seconds(now.positionSeconds),
      duration: seconds(now.durationSeconds),
      shuffle: now.shuffle,
    );
  }

  @override
  Future<void> command(MusicCommand command) => switch (command) {
    MusicPlay() => _api.command(AppleMusicCommand.play, null, null),
    MusicPause() => _api.command(AppleMusicCommand.pause, null, null),
    MusicNext() => _api.command(AppleMusicCommand.next, null, null),
    MusicPrevious() => _api.command(AppleMusicCommand.previous, null, null),
    MusicSeek(:final position) => _api.command(
      AppleMusicCommand.seek,
      position.inMilliseconds / 1000,
      null,
    ),
    MusicShuffle(:final on) => _api.command(
      AppleMusicCommand.shuffle,
      null,
      on,
    ),
  };

  /// Music.app plays a track or a playlist, never an album.
  @override
  Set<MusicItemKind> get searchable => Platform.isMacOS
      ? const {MusicItemKind.song, MusicItemKind.playlist}
      : MusicItemKind.values.toSet();

  @override
  Future<List<MusicItem>> search(
    String query, {
    required Set<MusicItemKind> kinds,
    required int limit,
  }) async => [
    for (final item in await _api.search(query, [
      for (final kind in kinds) AppleMusicKind.values[kind.index],
    ], limit))
      _item(item),
  ];

  @override
  Future<MusicItem> item(String id) async => _item(await _api.item(id));

  @override
  Future<void> playItem(String id) => _api.playItem(id);

  @override
  Future<void> playQuery(String query) => _api.playQuery(query);

  static MusicItem _item(AppleMusicItem item) => MusicItem(
    id: item.id,
    kind: MusicItemKind.values[item.kind.index],
    title: item.title,
    artist: item.artist,
    album: item.album,
  );

  static IntegrationAccess _access(AppleMusicAccess access) => switch (access) {
    AppleMusicAccess.granted => IntegrationAccess.granted,
    AppleMusicAccess.notAsked => IntegrationAccess.notAsked,
    AppleMusicAccess.denied => IntegrationAccess.denied,
    AppleMusicAccess.restricted => IntegrationAccess.restricted,
  };
}
