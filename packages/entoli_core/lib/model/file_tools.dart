import "package:file/file.dart";
import "package:path/path.dart" as p;

import "tool_arg.dart";
import "workspace.dart";

/// The tool names, here rather than beside the schemas, for the same reason
/// `artifactToolName` is: the agent dispatches on these and the UI draws tool
/// labels from them.
const readToolName = "read";
const writeToolName = "write";
const attachmentSaveToolName = "attachment_save";
const editToolName = "edit";

/// A `read` call's arguments; [offset] is 1-indexed.
class ReadArgs {
  const ReadArgs({required this.path, this.offset, this.limit});

  final String path;
  final int? offset;
  final int? limit;
}

/// What a `write` call's arguments hold; [content] is the full file content,
/// with no append or merge.
class WriteArgs {
  const WriteArgs({required this.path, required this.content});

  final String path;
  final String content;
}

/// An `edit` call's arguments; [oldString] must appear once unless [replaceAll].
class EditArgs {
  const EditArgs({
    required this.path,
    required this.oldString,
    required this.newString,
    this.replaceAll = false,
  });

  final String path;
  final String oldString;
  final String newString;
  final bool replaceAll;
}

ReadArgs? readArgsFrom(String? json) {
  final m = decodeArgs(json);
  if (m == null) return null;
  final path = m["path"];
  if (path is! String || path.isEmpty) return null;
  final offset = m["offset"] is int ? m["offset"] as int : null;
  final limit = m["limit"] is int ? m["limit"] as int : null;
  return ReadArgs(path: path, offset: offset, limit: limit);
}

WriteArgs? writeArgsFrom(String? json) {
  final m = decodeArgs(json);
  if (m == null) return null;
  final path = m["path"];
  final content = m["content"];
  if (path is! String || path.isEmpty || content is! String) return null;
  return WriteArgs(path: path, content: content);
}

EditArgs? editArgsFrom(String? json) {
  final m = decodeArgs(json);
  if (m == null) return null;
  final path = m["path"];
  final oldString = m["old_string"];
  final newString = m["new_string"];
  if (path is! String ||
      path.isEmpty ||
      oldString is! String ||
      newString is! String) {
    return null;
  }
  final replaceAll = m["replace_all"] is bool
      ? m["replace_all"] as bool
      : false;
  return EditArgs(
    path: path,
    oldString: oldString,
    newString: newString,
    replaceAll: replaceAll,
  );
}

/// A file as it stood when the model read it, by modification time and size; a
/// change neither moves is one this misses, which is Claude Code's bargain too.
typedef FileStamp = ({DateTime modified, int size});

FileStamp? fileStampOf(FileSystem fs, String path) {
  final stat = fs.file(path).statSync();
  if (stat.type == FileSystemEntityType.notFound) return null;
  return (modified: stat.modified, size: stat.size);
}

/// Whether [path] is in the chat's `resources/`, which no tool writes.
bool inAttachments(String path, String? attachmentsDir) =>
    attachmentsDir != null && isUnder(path, attachmentsDir);

/// The refusal for a write into an attachment, whose copy the agent changes
/// instead.
String readOnlyAttachment(String path) =>
    "$path is an attachment, and attachments are read-only. Copy it with "
    "$attachmentSaveToolName and change the copy.";

/// Why `write` or `edit` may not touch [path] yet, or null where it may: an
/// existing file must have been read, and not changed since.
Future<String?> unreadFileProblem(
  FileSystem fs,
  String path, {
  required String shownPath,
  required String toolName,
  required Map<String, FileStamp> readFiles,
}) async {
  final now = fileStampOf(fs, path);
  if (now == null) return null;
  final read = readFiles[path];
  if (read == null) {
    return "$shownPath has not been read yet. Read it with the $readToolName "
        "tool first, then call $toolName again.";
  }
  if (read != now) {
    return "$shownPath has changed since it was last read. Read it again "
        "with the $readToolName tool, then call $toolName again.";
  }
  return null;
}

String guestWorkspacePath(
  String guestRoot,
  String projectWorkspace,
  String workspace,
) {
  final suffix = workspace.length > projectWorkspace.length
      ? workspace.substring(projectWorkspace.length)
      : "";
  return "$guestRoot$suffix";
}

/// The workspaces as every command's environment names them; they are there in
/// every project because `HOME` is the project workspace only inside a guest,
/// and a script otherwise had no way to find the workspace.
Map<String, String> workspaceEnvironment({
  required String projectWorkspace,
  required String workspace,
  String? guestRoot,
}) => {
  _projectVariable: guestRoot ?? projectWorkspace,
  _chatVariable: guestRoot != null
      ? guestWorkspacePath(guestRoot, projectWorkspace, workspace)
      : workspace,
};

const _projectVariable = "ENTOLI_PROJECT_WORKSPACE";
const _chatVariable = "ENTOLI_CHAT_WORKSPACE";

/// The variables a command names the workspaces by, and the file-tool prefix
/// each means; without this `$ENTOLI_PROJECT_WORKSPACE/x` in a `write` landed in
/// a directory of that literal name.
const _workspaceVariables = {
  _projectVariable: "project:",
  _chatVariable: "chat:",
};

final workspaceVariableNames = _workspaceVariables.keys.toSet();

/// The workspace variable [path] starts with, `$NAME` or `${NAME}`, and the
/// prefix it means; the variable must be the whole first segment.
({String variable, String prefix, String rest})? _workspaceVariable(
  String path,
) {
  if (!path.startsWith(r"$")) return null;
  for (final MapEntry(key: name, value: prefix)
      in _workspaceVariables.entries) {
    for (final form in ["\${$name}", "\$$name"]) {
      if (!path.startsWith(form)) continue;
      final rest = path.substring(form.length);
      if (rest.isEmpty || rest.startsWith("/") || rest.startsWith(r"\")) {
        return (
          variable: name,
          prefix: prefix,
          rest: rest.isEmpty ? "" : rest.substring(1),
        );
      }
    }
  }
  return null;
}

bool isWorkspaceVariablePath(String path) => _workspaceVariable(path) != null;

/// The note a file tool gives the model when [path] named a workspace by its
/// variable.
String? workspaceVariableNote(String path) {
  final v = _workspaceVariable(path);
  if (v == null) return null;
  return "Note: `\$${v.variable}` was read as `${v.prefix}`. The file tools "
      "take `project:` and `chat:`; the variables are for commands.";
}

/// Resolve a file tool's path: `project:` onto [projectWorkspace], anything
/// else onto [workspace], a command's `$ENTOLI_…` variable read as the matching
/// prefix, `~` onto [homePath] (falling back to [projectWorkspace]), and a path
/// under [guestRoot] — where [projectWorkspace] appears inside a proot guest —
/// back onto [projectWorkspace] for the host filesystem. On the machine
/// [homePath] is the user's home, so a `~` path lands past the workspaces and
/// is gated like any absolute path out.
String resolveWorkspacePath(
  String path,
  String workspace,
  String projectWorkspace, {
  String? guestRoot,
  String? homePath,
}) {
  if (_workspaceVariable(path) case (:final prefix, :final rest, variable: _)) {
    final base = prefix == "project:" ? projectWorkspace : workspace;
    // A bare variable is the directory itself, as it is to the shell.
    return rest.isEmpty ? base : p.join(base, safeRelativePath(rest));
  }
  final project = path.startsWith("project:");
  var rest = project
      ? path.substring("project:".length)
      : path.startsWith("chat:")
      ? path.substring("chat:".length)
      : path;
  final base = project ? projectWorkspace : workspace;
  if (rest.startsWith("~/")) {
    rest = p.join(homePath ?? projectWorkspace, rest.substring(2));
  } else if (rest == "~") {
    rest = homePath ?? projectWorkspace;
  }
  // Translate a guest path back to the host's, which is what the file tools use.
  if (guestRoot != null && rest.startsWith(guestRoot)) {
    final suffix = rest.substring(guestRoot.length);
    rest = suffix.isEmpty ? projectWorkspace : p.join(projectWorkspace, suffix);
  }
  if (!p.isAbsolute(rest)) {
    return p.join(base, safeRelativePath(rest));
  }
  return p.normalize(rest);
}

/// Whether [path] — one [resolveWorkspacePath] has already resolved — reaches
/// past both workspaces; [granted] is the turn's writable set beside them,
/// whose directories carry the chat workspace's own permissions, so a file tool
/// under one is not asked again behind a decision the user already made.
bool outsideWorkspaces(
  String path,
  String workspace,
  String projectWorkspace, {
  List<String> granted = const [],
}) {
  if (isUnder(path, workspace) || isUnder(path, projectWorkspace)) {
    return false;
  }
  return !granted.any((dir) => isUnder(path, dir));
}
