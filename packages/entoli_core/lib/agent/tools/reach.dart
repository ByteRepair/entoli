import "../../model/file_tools.dart" show outsideWorkspaces;
import "turn.dart";

/// The files a call reads, kept inside the workspaces or the folders the user
/// granted; a path the agent cannot reach is refused before any work runs.
/// The media tools' and `image_generation`'s references' rule.
Future<String?> unreachable(Turn turn, String path) async {
  if (!outsideWorkspaces(
    path,
    turn.workspace,
    turn.projectWorkspace,
    granted: await _reachable(turn),
  )) {
    return null;
  }
  return "The path is outside the workspaces: $path. Copy it in, or grant "
      "its folder with add_directory first.";
}

/// The first of [paths] the agent cannot reach, or null when all are.
Future<String?> unreachableAll(Turn turn, Iterable<String> paths) async {
  for (final path in paths) {
    final problem = await unreachable(turn, path);
    if (problem != null) return problem;
  }
  return null;
}

/// The directories a call may read beside the workspaces: the turn's writable
/// grants, the chat's attachments and the read-only trees.
Future<List<String>> _reachable(Turn turn) async => [
  ...(await turn.gate.permissions()).writableDirs,
  ?turn.attachmentsDir,
  ...turn.readOnlyDirs,
];
