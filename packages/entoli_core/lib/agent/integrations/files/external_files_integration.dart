import "dart:convert";

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../tools/agent_tool.dart";
import "../../tools/turn.dart";
import "../integration.dart";

const externalFilesKind = IntegrationKind(
  id: "external_files",
  label: "External Files",
  description:
      "Lets the agent read the folders you pick from your files, iCloud "
      "Drive, Google Drive or Dropbox among them, and change them once you "
      "approve.",
);

/// A path the agent names: a picked folder's name, then the path inside it.
class ExternalPath {
  const ExternalPath(this.folder, [this.inside = const []]);

  final PickedFolder folder;

  /// The names below [folder], outermost first; none for the folder itself.
  final List<String> inside;

  String get name => inside.isEmpty ? folder.name : inside.last;

  ExternalPath child(String name) => ExternalPath(folder, [...inside, name]);

  /// How the agent writes it: `iCloud Drive/Notes/todo.md`.
  @override
  String toString() => [folder.name, ...inside].join("/");
}

/// What a platform throws where a path names nothing: worded for the
/// agent, and caught where nothing being there is itself the answer.
class NothingAt extends ToolArgError {
  NothingAt(ExternalPath path) : super("There is nothing at $path.");
}

/// One thing in a folder.
class ExternalEntry {
  const ExternalEntry({
    required this.name,
    required this.directory,
    this.size,
    this.modified,
  });

  final String name;
  final bool directory;

  /// In bytes; null for a folder, and where the provider does not say.
  final int? size;
  final DateTime? modified;

  Map<String, Object> toJson() => {
    "name": name,
    "kind": directory ? "folder" : "file",
    "size": ?size,
    if (modified case final modified?) "modified": wireTime(modified),
  };
}

/// Files outside the app: folders the user picked from the system's file
/// picker, which is where every cloud provider on a phone hands its files
/// over, so one picker reaches them all. A phone's alone: a desktop's
/// providers sync to ordinary folders, which a work folder already grants.
///
/// The agent names a file by the picked folder's name and the path inside
/// it, and sees only folders that still open. A platform's class implements
/// the picker and four calls on a path; reading, searching and writing text
/// are built here over those, so both phones mean the same by each tool.
abstract class ExternalFilesIntegration extends Integration
    with NeedsSettings
    implements PicksFolders {
  static const folders = Setting("folders", FolderListField.codec);

  @override
  IntegrationKind get kind => externalFilesKind;

  @override
  List<IntegrationField> get fields => const [
    FolderListField(
      folders,
      label: "Folders",
      hint:
          "The agent sees these folders and what is in them, and nothing else.",
    ),
  ];

  /// What is in [folder]; throws [NothingAt] where it is not there.
  Future<List<ExternalEntry>> list(ExternalPath folder);

  /// Copies the file at [from] to [localPath] on this device, replacing
  /// what is there.
  Future<void> copyOut(ExternalPath from, String localPath);

  /// Copies the file at [localPath] to [to], replacing what is there and
  /// making the folders above it that are missing.
  Future<void> copyIn(String localPath, ExternalPath to);

  /// The picked folders that open, as the agent sees them.
  Future<List<PickedFolder>> openFolders() async {
    final picked = settings.read(folders) ?? const [];
    final opening = await Future.wait(picked.map(opens));
    return [
      for (final (i, folder) in picked.indexed)
        if (opening[i]) folder,
    ];
  }

  /// The path [text] names, its first name a picked folder that opens.
  Future<ExternalPath> resolve(String text) async {
    final names = text.split("/").where((name) => name.isNotEmpty).toList();
    if (names.isEmpty) {
      throw const ToolArgError("Name a path, starting with a folder's name.");
    }
    if (names.any((name) => name == "." || name == "..")) {
      throw const ToolArgError("A path has no `.` or `..` in it.");
    }
    final open = await openFolders();
    for (final folder in open) {
      if (folder.name == names.first) {
        return ExternalPath(folder, names.sublist(1));
      }
    }
    throw ToolArgError(
      "No folder is named ${names.first}. The folders are: "
      "${open.map((f) => f.name).join(", ")}.",
    );
  }

  /// What [path] names, or null where there is nothing there.
  Future<ExternalEntry?> entryAt(ExternalPath path) async {
    if (path.inside.isEmpty) {
      return ExternalEntry(name: path.name, directory: true);
    }
    final above = ExternalPath(
      path.folder,
      path.inside.sublist(0, path.inside.length - 1),
    );
    try {
      for (final entry in await list(above)) {
        if (entry.name == path.name) return entry;
      }
    } on NothingAt {
      // The folder above is missing too, which a write makes.
    }
    return null;
  }

  /// The paths under [from] whose names hold [query], ignoring case,
  /// folders before what is in them. A provider lists one folder per call,
  /// and may be slow, so the walk stops after [budget] folders.
  Future<List<String>> search(
    String query,
    List<ExternalPath> from, {
    required int limit,
    int budget = 500,
  }) async {
    final needle = query.toLowerCase();
    final found = <String>[];
    final queue = [...from];
    var walked = 0;
    while (queue.isNotEmpty && found.length < limit && walked < budget) {
      final folder = queue.removeAt(0);
      walked++;
      final List<ExternalEntry> entries;
      try {
        entries = await list(folder);
      } on NothingAt {
        continue; // Gone since its folder was listed.
      }
      for (final entry in entries) {
        final path = folder.child(entry.name);
        if (entry.name.toLowerCase().contains(needle)) {
          found.add(entry.directory ? "$path/" : "$path");
          if (found.length == limit) break;
        }
        if (entry.directory) queue.add(path);
      }
    }
    return found;
  }

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    ExternalListTool(offer, this),
    ExternalSearchTool(offer, this),
    ExternalReadTool(offer, this),
    ExternalWriteTool(offer, this),
    ExternalFetchTool(offer, this),
    ExternalPutTool(offer, this),
  ];
}

/// The most of a file `external_files_read` reads; past it, the agent
/// fetches the file into its workspace and works on it there.
const _readLimit = 256 * 1024;

class ExternalListTool extends IntegrationCallTool<String?> {
  ExternalListTool(super.offer, this.integration);

  @override
  final ExternalFilesIntegration integration;

  @override
  String get name => "external_files_list";

  @override
  String get failure => "The folder could not be listed";

  @override
  String get fragment =>
      "`external_files_list` and the external files tools for the folders "
      "the user shared from their files and cloud storage";

  @override
  String get description =>
      "List a folder the user shared from their files, iCloud Drive, Google "
      "Drive and the like: with no `path`, the shared folders themselves. A "
      "path starts with a shared folder's name, like `iCloud Drive/Notes`. "
      "These folders are not in your workspace: `external_files_fetch` "
      "copies a file in for the shell.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "path": {"type": "string"},
    },
  };

  @override
  String? parse(ToolArgs args) => args.string("path");

  @override
  Future<String?> describe(String? request) async => request;

  @override
  Future<Object?> perform(String? request) async {
    if (request == null) {
      return [
        for (final folder in await integration.openFolders())
          {"name": folder.name, "kind": "folder"},
      ];
    }
    final entries = await integration.list(
      await _folderAt(integration, request),
    );
    entries.sort(
      (a, b) => a.directory == b.directory
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : (a.directory ? -1 : 1),
    );
    return [for (final entry in entries) entry.toJson()];
  }
}

class ExternalSearchTool
    extends IntegrationCallTool<({String query, String? path, int limit})> {
  ExternalSearchTool(super.offer, this.integration);

  @override
  final ExternalFilesIntegration integration;

  @override
  String get name => "external_files_search";

  @override
  String get failure => "The search did not finish";

  @override
  String get description =>
      "Find files and folders by name in the folders the user shared, or "
      "under `path`: every name holding `query`, ignoring case. It matches "
      "names, not what is in the files.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "query": {"type": "string"},
      "path": {"type": "string"},
      "limit": {"type": "integer", "minimum": 1, "maximum": 200},
    },
    "required": ["query"],
  };

  @override
  ({String query, String? path, int limit}) parse(ToolArgs args) => (
    query: args.requireString("query"),
    path: args.string("path"),
    limit: args.integer("limit", min: 1, max: 200) ?? 50,
  );

  @override
  Future<String?> describe(
    ({String query, String? path, int limit}) request,
  ) async => request.query;

  @override
  Future<Object?> perform(
    ({String query, String? path, int limit}) request,
  ) async {
    final from = request.path == null
        ? [
            for (final folder in await integration.openFolders())
              ExternalPath(folder),
          ]
        : [await _folderAt(integration, request.path!)];
    final found = await integration.search(
      request.query,
      from,
      limit: request.limit,
    );
    return found.isEmpty
        ? "No name holds \"${request.query}\"."
        : found.join("\n");
  }
}

class ExternalReadTool extends IntegrationTurnTool<String> {
  ExternalReadTool(super.offer, this.integration);

  @override
  final ExternalFilesIntegration integration;

  @override
  String get name => "external_files_read";

  @override
  String get failure => "The file could not be read";

  @override
  String get description =>
      "Read a text file in a folder the user shared, up to 256 KB. A larger "
      "file, or one that is not text, is copied into your workspace with "
      "`external_files_fetch` instead.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "path": {"type": "string"},
    },
    "required": ["path"],
  };

  @override
  String parse(ToolArgs args) => args.requireString("path");

  @override
  Future<String?> describe(String request) async => request;

  @override
  Future<Object?> performIn(Turn turn, String request) async {
    final path = await _fileAt(integration, request);
    final tooLarge = ToolArgError(
      "$request is larger than 256 KB: `external_files_fetch` copies it "
      "into your workspace.",
    );
    if ((path.entry.size ?? 0) > _readLimit) throw tooLarge;
    final bytes = await _throughTemp(turn, (local) async {
      await integration.copyOut(path.at, local);
      // A provider may not say a file's size until it is downloaded.
      final file = turn.fs.file(local);
      if (await file.length() > _readLimit) throw tooLarge;
      return file.readAsBytes();
    });
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw ToolArgError(
        "$request is not text: `external_files_fetch` copies it into your "
        "workspace.",
      );
    }
  }
}

class ExternalWriteTool
    extends IntegrationTurnTool<({String path, String content})> {
  ExternalWriteTool(super.offer, this.integration);

  @override
  final ExternalFilesIntegration integration;

  @override
  String get name => "external_files_write";

  @override
  bool get changes => true;

  @override
  String get failure => "The file was not written";

  @override
  String get description =>
      "Write `content` as the whole of a text file in a folder the user "
      "shared, replacing what is there and making missing folders.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "content": {"type": "string"},
    },
    "required": ["path", "content"],
  };

  @override
  ({String path, String content}) parse(ToolArgs args) => (
    path: args.requireString("path"),
    content: args.verbatim("content") ?? "",
  );

  @override
  Future<String?> describe(({String path, String content}) request) async =>
      "Write ${request.path}";

  @override
  Future<Object?> performIn(
    Turn turn,
    ({String path, String content}) request,
  ) async {
    final path = await _writableAt(integration, request.path);
    await _throughTemp(turn, (local) async {
      await turn.fs.file(local).writeAsString(request.content);
      await integration.copyIn(local, path);
    });
    return "Wrote $path.";
  }
}

class ExternalFetchTool
    extends IntegrationTurnTool<({String path, String? to})> {
  ExternalFetchTool(super.offer, this.integration);

  @override
  final ExternalFilesIntegration integration;

  @override
  String get name => "external_files_fetch";

  @override
  String get failure => "The file was not copied";

  @override
  String get description =>
      "Copy a file from a folder the user shared into your workspace, at "
      "`to` (its own name in the chat's folder where you leave it out), so "
      "the shell and the file tools can work on it. "
      "`external_files_put` copies it back.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "to": {"type": "string"},
    },
    "required": ["path"],
  };

  @override
  ({String path, String? to}) parse(ToolArgs args) =>
      (path: args.requireString("path"), to: args.string("to"));

  @override
  Future<String?> describe(({String path, String? to}) request) async =>
      request.path;

  @override
  Future<Object?> performIn(
    Turn turn,
    ({String path, String? to}) request,
  ) async {
    final from = await _fileAt(integration, request.path);
    var local = _inWorkspace(turn, request.to ?? from.at.name);
    if (turn.fs.isDirectorySync(local)) local = p.join(local, from.at.name);
    if (turn.fs.isDirectorySync(local)) {
      throw ToolArgError("$local is a folder.");
    }
    await turn.fs.file(local).parent.create(recursive: true);
    await integration.copyOut(from.at, local);
    return "Copied ${from.at} to $local.";
  }
}

class ExternalPutTool
    extends IntegrationTurnTool<({String from, String path})> {
  ExternalPutTool(super.offer, this.integration);

  @override
  final ExternalFilesIntegration integration;

  @override
  String get name => "external_files_put";

  @override
  bool get changes => true;

  @override
  String get failure => "The file was not copied";

  @override
  String get description =>
      "Copy a file from your workspace (`from`) to a folder the user shared "
      "(`path`), replacing what is there and making missing folders.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "from": {"type": "string"},
      "path": {"type": "string"},
    },
    "required": ["from", "path"],
  };

  @override
  ({String from, String path}) parse(ToolArgs args) =>
      (from: args.requireString("from"), path: args.requireString("path"));

  @override
  Future<String?> describe(({String from, String path}) request) async =>
      "Copy ${p.basename(request.from)} to ${request.path}";

  @override
  Future<Object?> performIn(
    Turn turn,
    ({String from, String path}) request,
  ) async {
    final local = _inWorkspace(turn, request.from);
    if (!turn.fs.isFileSync(local)) {
      throw ToolArgError("There is no file at ${request.from}.");
    }
    final to = await _writableAt(integration, request.path);
    await integration.copyIn(local, to);
    return "Copied ${request.from} to $to.";
  }
}

/// The folder [text] names.
Future<ExternalPath> _folderAt(
  ExternalFilesIntegration integration,
  String text,
) async {
  final path = await integration.resolve(text);
  final entry = await integration.entryAt(path);
  if (entry == null) throw NothingAt(path);
  if (!entry.directory) throw ToolArgError("$text is a file, not a folder.");
  return path;
}

/// The file [text] names, with what its folder's listing says of it.
Future<({ExternalPath at, ExternalEntry entry})> _fileAt(
  ExternalFilesIntegration integration,
  String text,
) async {
  final path = await integration.resolve(text);
  final entry = await integration.entryAt(path);
  if (entry == null) throw NothingAt(path);
  if (entry.directory) {
    throw ToolArgError(
      "$text is a folder: `external_files_list` lists what is in it.",
    );
  }
  return (at: path, entry: entry);
}

/// Where [text] names a file to write: a path inside a folder, and not a
/// folder itself.
Future<ExternalPath> _writableAt(
  ExternalFilesIntegration integration,
  String text,
) async {
  final path = await integration.resolve(text);
  if (path.inside.isEmpty ||
      (await integration.entryAt(path))?.directory == true) {
    throw ToolArgError("$text is a folder; name a file inside it.");
  }
  return path;
}

/// [text] as a path in the turn's workspaces, which is where files are
/// copied to and from: the shared folders are reached from nowhere else.
///
/// Links are followed first, so one the agent made in its workspace cannot
/// point a copy somewhere else.
String _inWorkspace(Turn turn, String text) {
  final path = turn.resolvePath(text);
  final real = _realPath(turn.fs, path);
  final inside = [
    turn.workspace,
    turn.projectWorkspace,
  ].any((workspace) => p.isWithin(_realPath(turn.fs, workspace), real));
  if (!inside) {
    throw ToolArgError(
      "$text is outside the workspace, where files are copied.",
    );
  }
  return path;
}

/// [path] with every link in it followed, as far as it exists; the names
/// past that are kept as written.
String _realPath(FileSystem fs, String path) {
  final missing = <String>[];
  var at = p.normalize(path);
  while (fs.typeSync(at, followLinks: false) == FileSystemEntityType.notFound) {
    final up = p.dirname(at);
    if (up == at) return path;
    missing.insert(0, p.basename(at));
    at = up;
  }
  return p.joinAll([fs.file(at).resolveSymbolicLinksSync(), ...missing]);
}

/// Runs [work] over a path in a temporary folder of its own, deleted after.
Future<T> _throughTemp<T>(
  Turn turn,
  Future<T> Function(String local) work,
) async {
  final temp = await turn.fs.systemTempDirectory.createTemp("entoli-files-");
  try {
    return await work(p.join(temp.path, "file"));
  } finally {
    await temp.delete(recursive: true);
  }
}
