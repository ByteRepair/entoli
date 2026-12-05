import "../../tools/agent_tool.dart";
import "../integration.dart";

const musicKind = IntegrationKind(
  id: "music",
  label: "Music",
  description:
      "Lets the agent see what is playing and search your music, and play, "
      "pause or skip once you approve.",
);

enum PlaybackState { playing, paused, stopped }

/// What the player has on.
class NowPlaying {
  const NowPlaying({
    this.player,
    this.title,
    this.artist,
    this.album,
    required this.state,
    this.position,
    this.duration,
    this.shuffle,
  });

  /// The app playing it, where the platform has more than one.
  final String? player;
  final String? title;
  final String? artist;
  final String? album;
  final PlaybackState state;
  final Duration? position;
  final Duration? duration;
  final bool? shuffle;

  Map<String, Object> toJson() => {
    "player": ?player,
    "title": ?title,
    "artist": ?artist,
    "album": ?album,
    "state": state.name,
    "position_seconds": ?position?.inSeconds,
    "duration_seconds": ?duration?.inSeconds,
    "shuffle": ?shuffle,
  };
}

/// One thing the player is told to do.
sealed class MusicCommand {
  const MusicCommand();

  /// What the approval banner says.
  String get label;
}

class MusicPlay extends MusicCommand {
  const MusicPlay();

  @override
  String get label => "Play";
}

class MusicPause extends MusicCommand {
  const MusicPause();

  @override
  String get label => "Pause";
}

class MusicNext extends MusicCommand {
  const MusicNext();

  @override
  String get label => "Skip to the next track";
}

class MusicPrevious extends MusicCommand {
  const MusicPrevious();

  @override
  String get label => "Go back a track";
}

class MusicSeek extends MusicCommand {
  const MusicSeek(this.position);

  final Duration position;

  @override
  String get label =>
      "Jump to ${position.inMinutes}:"
      "${(position.inSeconds % 60).toString().padLeft(2, "0")}";
}

class MusicShuffle extends MusicCommand {
  const MusicShuffle(this.on);

  final bool on;

  @override
  String get label => on ? "Shuffle on" : "Shuffle off";
}

enum MusicItemKind { song, album, playlist }

/// A song, album or playlist in the library, with the id that plays it.
class MusicItem {
  const MusicItem({
    required this.id,
    required this.kind,
    required this.title,
    this.artist,
    this.album,
  });

  final String id;
  final MusicItemKind kind;
  final String title;
  final String? artist;
  final String? album;

  Map<String, Object> toJson() => {
    "id": id,
    "kind": kind.name,
    "title": title,
    "artist": ?artist,
    "album": ?album,
  };
}

/// The device's music player: what is on, and the transport, every platform
/// has. Searching the library and playing what is asked for by name are
/// interfaces a platform's class implements where it can — [SearchesMusic],
/// [PlaysMusicByQuery] — and `music_play` takes what it does.
abstract class MusicIntegration extends Integration {
  @override
  IntegrationKind get kind => musicKind;

  /// Null where nothing is playing or paused.
  Future<NowPlaying?> nowPlaying();

  Future<void> command(MusicCommand command);

  @override
  List<AgentTool> tools(ToolOffer offer) {
    final library = switch (this) {
      final SearchesMusic library => library,
      _ => null,
    };
    final byQuery = switch (this) {
      final PlaysMusicByQuery byQuery => byQuery,
      _ => null,
    };
    return [
      MusicNowPlayingTool(offer, this),
      MusicControlTool(offer, this),
      if (library != null) MusicSearchTool(offer, this, library),
      if (library != null || byQuery != null)
        MusicPlayTool(offer, this, library: library, byQuery: byQuery),
    ];
  }
}

/// A player whose library can be searched and played from by id.
abstract interface class SearchesMusic {
  /// The kinds this library's search finds.
  Set<MusicItemKind> get searchable;

  Future<List<MusicItem>> search(
    String query, {
    required Set<MusicItemKind> kinds,
    required int limit,
  });

  /// The item [id] names; throws where there is none.
  Future<MusicItem> item(String id);

  Future<void> playItem(String id);
}

/// A player that plays what is asked for by name, finding it itself.
abstract interface class PlaysMusicByQuery {
  Future<void> playQuery(String query);
}

class MusicNowPlayingTool extends IntegrationCallTool<void> {
  MusicNowPlayingTool(super.offer, this.integration);

  @override
  final MusicIntegration integration;

  @override
  String get name => "music_now_playing";

  @override
  String get failure => "The player could not be read";

  @override
  String get fragment =>
      "`music_now_playing` and the music tools for the user's music";

  @override
  String get description =>
      "Say what the user's music player has on: the track, artist, album, "
      "whether it is playing, and how far in.";

  @override
  Map<String, dynamic> get schema => const {"type": "object", "properties": {}};

  @override
  void parse(ToolArgs args) {}

  @override
  Future<Object?> perform(void request) async =>
      (await integration.nowPlaying())?.toJson() ?? "Nothing is playing.";
}

enum _Action { play, pause, next, previous, seek, shuffle }

class MusicControlTool extends IntegrationCallTool<MusicCommand> {
  MusicControlTool(super.offer, this.integration);

  @override
  final MusicIntegration integration;

  @override
  String get name => "music_control";

  @override
  bool get changes => true;

  @override
  String get failure => "The player did not take it";

  @override
  String get description =>
      "Control the user's music player: play, pause, next, previous, seek "
      "(to `position_seconds`), or shuffle (`on`).";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "action": {
        "type": "string",
        "enum": [for (final action in _Action.values) action.name],
      },
      "position_seconds": {"type": "integer", "minimum": 0},
      "on": {"type": "boolean"},
    },
    "required": ["action"],
  };

  @override
  MusicCommand parse(ToolArgs args) => switch (args.choice(
    "action",
    _Action.values,
  )) {
    null => throw const ToolArgError("Say `action`."),
    _Action.play => const MusicPlay(),
    _Action.pause => const MusicPause(),
    _Action.next => const MusicNext(),
    _Action.previous => const MusicPrevious(),
    _Action.seek => MusicSeek(
      Duration(
        seconds:
            args.integer("position_seconds", min: 0) ??
            (throw const ToolArgError("Seeking needs `position_seconds`.")),
      ),
    ),
    _Action.shuffle => MusicShuffle(
      args.boolean("on") ?? (throw const ToolArgError("Shuffling needs `on`.")),
    ),
  };

  @override
  Future<String> describe(MusicCommand request) async => request.label;

  @override
  Future<Object?> perform(MusicCommand request) async {
    await integration.command(request);
    return "Done.";
  }
}

typedef MusicQuery = ({String text, Set<MusicItemKind> kinds, int limit});

class MusicSearchTool extends IntegrationCallTool<MusicQuery> {
  MusicSearchTool(super.offer, this.integration, this._library);

  @override
  final MusicIntegration integration;
  final SearchesMusic _library;

  @override
  String get name => "music_search";

  @override
  String? get runningLabel => "Searching the music";

  @override
  String get failure => "The library could not be searched";

  @override
  String get description =>
      "Search the user's music library by title, artist or album, for ids "
      "`music_play` takes. Finds: "
      "${_library.searchable.map((k) => "${k.name}s").join(", ")}.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "query": {"type": "string"},
      "kinds": {
        "type": "array",
        "items": {
          "type": "string",
          "enum": [for (final kind in _library.searchable) kind.name],
        },
      },
      "limit": {"type": "integer", "minimum": 1, "maximum": 100},
    },
    "required": ["query"],
  };

  @override
  MusicQuery parse(ToolArgs args) {
    final kinds = {
      for (final name in args.strings("kinds"))
        _library.searchable.firstWhere(
          (kind) => kind.name == name,
          orElse: () => throw ToolArgError("This library cannot find “$name”."),
        ),
    };
    return (
      text: args.requireString("query"),
      kinds: kinds.isEmpty ? _library.searchable : kinds,
      limit: args.integer("limit", min: 1, max: 100) ?? 25,
    );
  }

  @override
  Future<Object?> perform(MusicQuery request) async => [
    for (final item in await _library.search(
      request.text,
      kinds: request.kinds,
      limit: request.limit,
    ))
      item.toJson(),
  ];
}

typedef MusicChoice = ({String? id, String? query});

class MusicPlayTool extends IntegrationCallTool<MusicChoice> {
  MusicPlayTool(super.offer, this.integration, {this._library, this._byQuery});

  @override
  final MusicIntegration integration;
  final SearchesMusic? _library;
  final PlaysMusicByQuery? _byQuery;

  @override
  String get name => "music_play";

  @override
  bool get changes => true;

  @override
  String get failure => "It could not be played";

  @override
  String get description => [
    "Play something on the user's music player:",
    if (_library != null) "by its `id` from `music_search`",
    if (_library != null && _byQuery != null) "or",
    if (_byQuery != null)
      "by `query`, a song, artist, album or playlist the player finds itself",
  ].join(" ");

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      if (_library != null) "id": {"type": "string"},
      if (_byQuery != null) "query": {"type": "string"},
    },
  };

  @override
  MusicChoice parse(ToolArgs args) {
    final id = _library == null ? null : args.string("id");
    final query = _byQuery == null ? null : args.string("query");
    if (id == null && query == null) {
      throw ToolArgError(
        _byQuery == null
            ? "Say `id`."
            : "Say `query`${_library == null ? "" : " or `id`"}.",
      );
    }
    return (id: id, query: query);
  }

  @override
  Future<String> describe(MusicChoice request) async {
    final id = request.id;
    if (id == null) return "Play “${request.query}”";
    final item = await _library!.item(id);
    final by = item.artist == null ? "" : " by ${item.artist}";
    return "Play “${item.title}”$by";
  }

  @override
  Future<Object?> perform(MusicChoice request) async {
    final id = request.id;
    if (id != null) {
      await _library!.playItem(id);
    } else {
      await _byQuery!.playQuery(request.query!);
    }
    return "Playing.";
  }
}
