import "dart:convert";

import "package:dbus/dbus.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";

/// The music player on Linux: whichever player is running, over MPRIS, the
/// D-Bus interface every desktop player speaks. The library is searched as
/// far as MPRIS shares one, which is the player's playlists, where it
/// offers them.
class MprisMusic extends MusicIntegration
    with NeedsNoPermission
    implements SearchesMusic {
  MprisMusic([DBusClient? bus]) : _bus = bus ?? DBusClient.session();

  static const _prefix = "org.mpris.MediaPlayer2.";
  static const _root = "org.mpris.MediaPlayer2";
  static const _player = "org.mpris.MediaPlayer2.Player";
  static const _playlists = "org.mpris.MediaPlayer2.Playlists";
  static final _path = DBusObjectPath("/org/mpris/MediaPlayer2");

  final DBusClient _bus;

  /// The players running, the one playing first, then one paused.
  Future<List<DBusRemoteObject>> _players() async {
    final players = [
      for (final name in await _bus.listNames())
        if (name.startsWith(_prefix))
          DBusRemoteObject(_bus, name: name, path: _path),
    ];
    Future<int> rank(DBusRemoteObject player) async {
      try {
        final status = (await player.getProperty(
          _player,
          "PlaybackStatus",
        )).asString();
        return switch (status) {
          "Playing" => 0,
          "Paused" => 1,
          _ => 2,
        };
      } catch (_) {
        return 3;
      }
    }

    final ranks = await Future.wait(players.map(rank));
    final order = List.generate(players.length, (i) => i)
      ..sort((a, b) => ranks[a].compareTo(ranks[b]));
    return [for (final i in order) players[i]];
  }

  Future<DBusRemoteObject> _current() async {
    final players = await _players();
    if (players.isEmpty) throw StateError("No music player is running.");
    return players.first;
  }

  @override
  Future<NowPlaying?> nowPlaying() async {
    final players = await _players();
    if (players.isEmpty) return null;
    final player = players.first;
    final properties = await player.getAllProperties(_player);
    final metadata = properties["Metadata"]?.asStringVariantDict() ?? const {};
    final status = properties["PlaybackStatus"]?.asString();
    final state = switch (status) {
      "Playing" => PlaybackState.playing,
      "Paused" => PlaybackState.paused,
      _ => PlaybackState.stopped,
    };
    if (state == PlaybackState.stopped && metadata.isEmpty) return null;
    String? identity;
    try {
      identity = (await player.getProperty(_root, "Identity")).asString();
    } catch (_) {
      identity = player.name.substring(_prefix.length);
    }
    Duration? micros(DBusValue? value) => switch (value) {
      DBusInt64(:final value) => Duration(microseconds: value),
      DBusUint64(:final value) => Duration(microseconds: value),
      _ => null,
    };
    return NowPlaying(
      player: identity,
      title: metadata["xesam:title"]?.asString(),
      artist: switch (metadata["xesam:artist"]) {
        final DBusArray artists => artists.asStringArray().join(", "),
        _ => null,
      },
      album: metadata["xesam:album"]?.asString(),
      state: state,
      position: micros(properties["Position"]),
      duration: micros(metadata["mpris:length"]),
      shuffle: properties["Shuffle"]?.asBoolean(),
    );
  }

  @override
  Future<void> command(MusicCommand command) async {
    final player = await _current();
    Future<void> call(String method, [List<DBusValue> args = const []]) =>
        player.callMethod(_player, method, args);
    switch (command) {
      case MusicPlay():
        await call("Play");
      case MusicPause():
        await call("Pause");
      case MusicNext():
        await call("Next");
      case MusicPrevious():
        await call("Previous");
      case MusicSeek(:final position):
        final metadata = (await player.getProperty(
          _player,
          "Metadata",
        )).asStringVariantDict();
        final track = metadata["mpris:trackid"];
        if (track == null) throw StateError("The player names no track.");
        await call("SetPosition", [
          track is DBusObjectPath ? track : DBusObjectPath(track.asString()),
          DBusInt64(position.inMicroseconds),
        ]);
      case MusicShuffle(:final on):
        await player.setProperty(_player, "Shuffle", DBusBoolean(on));
    }
  }

  @override
  Set<MusicItemKind> get searchable => const {MusicItemKind.playlist};

  /// [player]'s playlists, each with the id that plays it: the player's bus
  /// name and the playlist's path, encoded. None where it shares none.
  Future<List<MusicItem>> _playlistsOf(DBusRemoteObject player) async {
    final DBusMethodSuccessResponse reply;
    try {
      reply = await player.callMethod(_playlists, "GetPlaylists", [
        const DBusUint32(0),
        const DBusUint32(500),
        const DBusString("Alphabetical"),
        const DBusBoolean(false),
      ], replySignature: DBusSignature("a(oss)"));
    } catch (_) {
      return const []; // A player with no playlists to share.
    }
    return [
      for (final entry in reply.returnValues.single.asArray())
        MusicItem(
          id: base64Url.encode(
            utf8.encode(
              "${player.name}\u0000${entry.asStruct()[0].asObjectPath().value}",
            ),
          ),
          kind: MusicItemKind.playlist,
          title: entry.asStruct()[1].asString(),
        ),
    ];
  }

  /// The player and playlist path [id] names.
  static (String, String) _decode(String id) {
    try {
      final parts = utf8.decode(base64Url.decode(id)).split("\u0000");
      if (parts.length == 2) return (parts[0], parts[1]);
    } on FormatException {
      // Answered below.
    }
    throw ToolArgError("No playlist has the id $id.");
  }

  @override
  Future<List<MusicItem>> search(
    String query, {
    required Set<MusicItemKind> kinds,
    required int limit,
  }) async {
    final needle = query.toLowerCase();
    final every = await Future.wait((await _players()).map(_playlistsOf));
    return [
      for (final items in every)
        for (final item in items)
          if (item.title.toLowerCase().contains(needle)) item,
    ].take(limit).toList();
  }

  @override
  Future<MusicItem> item(String id) async {
    final (name, _) = _decode(id);
    final player = DBusRemoteObject(_bus, name: name, path: _path);
    for (final item in await _playlistsOf(player)) {
      if (item.id == id) return item;
    }
    throw ToolArgError("No playlist has the id $id.");
  }

  @override
  Future<void> playItem(String id) async {
    final (name, path) = _decode(id);
    await DBusRemoteObject(
      _bus,
      name: name,
      path: _path,
    ).callMethod(_playlists, "ActivatePlaylist", [DBusObjectPath(path)]);
  }
}
