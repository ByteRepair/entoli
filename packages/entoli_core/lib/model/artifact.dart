import "project.dart" show defaultProjectDir;
import "tool_arg.dart";

/// The tool the agent renders with. Named here rather than beside the schema
/// that defines it, for the same reason `askToolName` is: the chat draws an
/// artifact back out of `conv.jsonl`, and what it has to recognise there is a
/// tool call by this name.
const artifactToolName = "artifact";

/// What an `artifact` call's arguments hold: [path] is a workspace-relative
/// HTML file to publish, [entryFile] its basename, the file the viewer opens,
/// [title] what the artifact card shows, and [artifactId] set to update one in
/// place.
class ArtifactArgs {
  const ArtifactArgs({
    required this.path,
    required this.entryFile,
    required this.title,
    this.artifactId,
  });

  final String path;
  final String entryFile;
  final String title;
  final String? artifactId;
}

/// Parse an `artifact` call's arguments; only a missing `path` is rejected, and
/// [entryFile] is derived from its basename.
ArtifactArgs? artifactArgsFrom(String? argumentsJson) {
  final decoded = decodeArgs(argumentsJson);
  if (decoded == null) return null;

  final path = decoded["path"];
  if (path is! String || path.isEmpty) return null;
  final title = decoded["title"] is String ? decoded["title"] as String : "";
  final artifactId = decoded["artifact_id"] is String
      ? decoded["artifact_id"] as String
      : null;

  final entryFile = path
      .split(RegExp(r"[/\\]"))
      .where((s) => s.isNotEmpty)
      .lastOrNull;
  if (entryFile == null) return null;

  return ArtifactArgs(
    path: path,
    entryFile: entryFile,
    title: title,
    artifactId: artifactId,
  );
}

/// The in-memory revision of each published artifact. The viewer polls it so
/// an open page reloads when the same artifact is published again.
class ArtifactRevisions {
  final Map<String, int> _versions = {};

  /// The key of the artifact in [project], where null is the default project.
  static String key({
    String? project,
    required String chatId,
    required String artifactId,
  }) => "${project ?? defaultProjectDir}/$chatId/$artifactId";

  /// The current revision, zero before the first publish bump.
  int versionOf(String key) => _versions[key] ?? 0;

  /// Mark [key] as republished.
  void bump(String key) => _versions[key] = versionOf(key) + 1;
}
