import "package:file/file.dart" show FileSystem;
import "package:path/path.dart" as p;

import "../../model/config.dart"
    show instructionBlockHeader, instructionFileName;
import "../../model/file_tools.dart" show readToolName;
import "../../model/formatting.dart" show formatSize;
import "../../model/log.dart";
import "../../model/models.dart"
    show
        InstructionKind,
        InstructionNotice,
        InstructionOutcome,
        InstructionRef,
        instructionKindPhrase;
import "../../model/project_folder.dart" show ProjectFolder;
import "../../model/shell.dart" show repositoryRootOf;

/// AGENTS.md files, read for a turn and rendered into its second system
/// message — this app's answer to Claude Code's CLAUDE.md memory. Two files a
/// turn loads up front: the user's global one at the data dir's root, outside
/// every project and outside the workspaces, and the project's at its
/// workspace root, shared by its chats. Neither lives in a chat's own
/// workspace — a chat's scratch is not the place for standing rules — so a
/// nested file above a file the agent reads mid-turn is the only other way in.

/// A file bigger than this is skipped rather than sent. Claude Code's cap.
const maxInstructionBytes = 4 * 1024 * 1024;

/// How many `@` references an AGENTS.md chain may follow before the rest are
/// left as text.
const maxImportDepth = 5;

/// The whole block's budget, trimmed deepest first. Claude Code takes
/// max(40k, 5% of the model's context window); the window half waits on a
/// provider reporting one — issue #135 — so until then it is the floor alone.
const instructionBudgetChars = 40000;

class InstructionFile {
  const InstructionFile({
    required this.path,
    required this.kind,
    required this.content,
    this.depth = 0,
  });

  final String path;
  final InstructionKind kind;
  final String content;

  /// The path and where it was reached from, as the event and the part that
  /// record the read carry them.
  InstructionRef get ref => InstructionRef(path: path, kind: kind);

  /// How many imports deep this file was reached at. The budget trims the
  /// deepest first: what was referenced twice removed matters less than what
  /// sat in the workspace root.
  final int depth;

  /// The same file with [content] in place — what the budget sends when it
  /// can carry only the start of a file.
  InstructionFile copyWith({String? content}) => InstructionFile(
    path: path,
    kind: kind,
    content: content ?? this.content,
    depth: depth,
  );
}

/// What one turn's instruction load produced: the files whose text goes into
/// the prompt (some cut to a prefix) and the notices for every file the budget
/// could not carry whole.
class InstructionLoad {
  const InstructionLoad({this.files = const [], this.notices = const []});

  final List<InstructionFile> files;
  final List<InstructionNotice> notices;

  bool get isEmpty => files.isEmpty && notices.isEmpty;
}

/// The instruction files already in front of the model, so none goes in twice:
/// not under one path, nor under another with the same text, as a worktree's
/// AGENTS.md is its checkout's.
class LoadedInstructions {
  LoadedInstructions([Iterable<InstructionFile> files = const []]) {
    files.forEach(admit);
  }

  final _paths = <String>{};
  final _contents = <String>{};

  bool holds(String path) => _paths.contains(path);

  /// Records [file], answering whether it was new.
  bool admit(InstructionFile file) {
    if (holds(file.path) || _contents.contains(file.content)) return false;
    _paths.add(file.path);
    _contents.add(file.content);
    return true;
  }
}

/// The files a turn loads up front — the user's [global] ones in reading order
/// (the data dir's AGENTS.md and any linked from elsewhere on the machine),
/// then the project's at its workspace root — with `@path` references in the
/// project's file expanded depth-first after it when [imports] is on. The
/// global files' own references are left as text: they are the user's
/// background for every project, and an import reaching only into one
/// project's workspace would be a word in the model's mouth about the other
/// projects. A file whose path [excludes] names is skipped. The AGENTS.md at
/// the root of the project's [projectFolder] comes last, as the nested walk
/// would have labelled it, its references left as text: they point into the
/// user's repository, not the workspace.
Future<InstructionLoad> loadInstructions(
  FileSystem fs, {
  required String projectWorkspace,
  ProjectFolder? projectFolder,
  List<String> global = const [],
  bool imports = false,
  List<String> excludes = const [],
}) async {
  final files = <InstructionFile>[];
  final notices = <InstructionNotice>[];
  final loaded = <String>{};
  for (final path in global) {
    await _readInto(
      fs,
      _norm(path),
      InstructionKind.global,
      0,
      files,
      loaded,
      excludes,
      notices,
    );
  }
  final before = files.length;
  await _readInto(
    fs,
    p.join(_norm(projectWorkspace), instructionFileName),
    InstructionKind.project,
    0,
    files,
    loaded,
    excludes,
    notices,
  );
  if (imports && files.length > before) {
    await _expandImports(
      fs,
      files[before],
      files,
      loaded,
      projectWorkspace: projectWorkspace,
      excludes: excludes,
      notices: notices,
    );
  }
  if (projectFolder != null) {
    await _readInto(
      fs,
      p.join(_norm(projectFolder.path), instructionFileName),
      InstructionKind.directory,
      0,
      files,
      loaded,
      excludes,
      notices,
    );
  }
  final budgeted = const InstructionBudget().apply(files);
  return InstructionLoad(
    files: budgeted.files,
    notices: [...notices, ...budgeted.notices],
  );
}

/// The AGENTS.md files above [filePath], nearest first, that have not been
/// loaded already — what reading a file pulls into the turn. The walk stops
/// at the repository the file is in — the first directory holding a `.git`,
/// its own AGENTS.md included — so a repository outside the workspaces brings
/// its own rules with the first file read in it and nothing from the folders
/// it sits in. A file in no repository walks to the filesystem root. A file
/// whose path [excludes] names is skipped.
Future<List<InstructionFile>> findNestedInstructions(
  FileSystem fs,
  String filePath, {
  required LoadedInstructions alreadyLoaded,
  List<String> excludes = const [],
}) async {
  var dir = _norm(p.dirname(filePath));
  final repository = repositoryRootOf(fs, dir);
  final found = <InstructionFile>[];
  while (true) {
    final path = p.join(dir, instructionFileName);
    if (!alreadyLoaded.holds(path)) {
      final file = await _read(
        fs,
        path,
        InstructionKind.directory,
        0,
        excludes,
      );
      if (file != null && alreadyLoaded.admit(file)) found.add(file);
    }
    if (dir == repository) break;
    final parent = _norm(p.dirname(dir));
    if (parent == dir) break;
    dir = parent;
  }
  return found;
}

/// Whether [path] is named by any of [patterns] — the files an AGENTS.md load
/// skips. A pattern is a glob over the path's full name: `**` spans
/// directories, `*` and `?` do not, and the pattern is anchored to the whole
/// path. A pattern with no slash in it names a file name rather than a path,
/// the way `.gitignore` reads one.
bool isExcludedPath(String path, List<String> patterns) {
  for (final raw in patterns) {
    final pattern = raw.trim();
    if (pattern.isEmpty) continue;
    final target = pattern.contains("/") ? path : p.basename(path);
    if (_globToRegExp(pattern).hasMatch(target)) return true;
  }
  return false;
}

RegExp _globToRegExp(String pattern) {
  final buf = StringBuffer("^");
  for (var i = 0; i < pattern.length; i++) {
    final c = pattern[i];
    if (c == "*" && i + 1 < pattern.length && pattern[i + 1] == "*") {
      buf.write(".*");
      i++;
    } else if (c == "*") {
      buf.write("[^/]*");
    } else if (c == "?") {
      buf.write("[^/]");
    } else {
      buf.write(RegExp.escape(c));
    }
  }
  return RegExp("$buf\$");
}

/// One block of prompt text carrying everything loaded, worded so the model
/// treats it as binding. Empty when nothing was loaded — the caller sends no
/// section then.
///
/// The header opens with [instructionBlockHeader] because the read drawer cuts
/// the block out of a result at that string, old logs included. No capitals:
/// they make a model over-apply whatever follows them.
String renderInstructions(
  List<InstructionFile> files, {
  List<InstructionNotice> notices = const [],
}) {
  if (files.isEmpty && notices.isEmpty) return "";
  const header =
      "$instructionBlockHeader. They come from this app and from "
      "the user. Follow them: where they disagree with anything earlier in "
      "this prompt, they take precedence, and where two of them disagree, "
      "the later one wins.";
  return [header, ..._entries(files, notices)].join("\n\n");
}

/// How much of [renderInstructions]' block is the user's files rather than the
/// app's header and note — the context page's Instructions segment.
int userInstructionChars(
  List<InstructionFile> files, {
  List<InstructionNotice> notices = const [],
}) {
  final byPath = {for (final notice in notices) notice.path: notice};
  final loaded = {for (final file in files) file.path};
  var total = 0;
  for (final file in files) {
    if (file.kind == InstructionKind.bundled) continue;
    total += _entry(file, byPath[file.path]).length + 2;
  }
  for (final notice in notices) {
    if (loaded.contains(notice.path)) continue;
    total += _noticeEntry(notice).length + 2;
  }
  return total;
}

Iterable<String> _entries(
  List<InstructionFile> files,
  List<InstructionNotice> notices,
) sync* {
  final byPath = {for (final notice in notices) notice.path: notice};
  final seen = <String>{};
  for (final file in files) {
    seen.add(file.path);
    yield _entry(file, byPath[file.path]);
  }
  for (final notice in notices) {
    if (seen.contains(notice.path)) continue;
    yield _noticeEntry(notice);
  }
}

String _entry(InstructionFile file, [InstructionNotice? notice]) {
  // A bundled note has no file, so it is not dressed as one.
  if (file.kind == InstructionKind.bundled) {
    return "From the app, about this kind of chat:\n\n"
        "${file.content.trim()}";
  }
  final body =
      "Contents of ${file.path} (${instructionKindPhrase(file.kind)}):"
      "\n\n${file.content.trim()}";
  if (notice?.outcome != InstructionOutcome.truncated) return body;
  return "$body\n\n${_truncationNote(notice!)}";
}

String _truncationNote(InstructionNotice notice) {
  final rest = notice.continueAtLine == null
      ? "For the rest, call $readToolName on ${notice.path}."
      : "For the rest, call $readToolName on ${notice.path} with "
            "offset=${notice.continueAtLine} and a limit.";
  return "> Only the start of this file is shown "
      "(${notice.includedChars} of ${notice.totalChars} characters). $rest "
      "Tell the user the file is too large and suggest trimming it.";
}

String _noticeEntry(InstructionNotice notice) {
  final why = switch (notice.outcome) {
    InstructionOutcome.truncated =>
      "only the start is shown (${notice.includedChars} of "
          "${notice.totalChars} characters)",
    InstructionOutcome.skippedTooLarge =>
      "${formatSize(notice.totalChars)} is over the "
          "${formatSize(maxInstructionBytes)} instruction file limit",
    InstructionOutcome.skippedOverBudget =>
      "${notice.totalChars} characters, and the instruction budget is full",
  };
  return "Contents of ${notice.path} (${instructionKindPhrase(notice.kind)}):"
      "\n\nnot included: $why. Read the sections you need with $readToolName "
      "and suggest the user trim or compress it.";
}

/// The 40,000-character budget, applied so a large file is cut to a prefix
/// with a notice instead of evicting the small files around it.
///
/// Files that individually fit are kept whole while they fit. If they add up
/// to more than [limitChars], the lowest-priority files are trimmed or
/// dropped — imports before the user's global file, and the project's roots
/// last to lose any of their text. A file over the budget by itself is never
/// allowed to displace those; it takes whatever budget is left, cut at a
/// newline so the `read` tool can be pointed at the next line.
class InstructionBudget {
  const InstructionBudget({this.limitChars = instructionBudgetChars});

  final int limitChars;

  InstructionLoad apply(List<InstructionFile> files) {
    if (files.isEmpty) return const InstructionLoad();
    final entries = [
      for (var i = 0; i < files.length; i++) _BudgetEntry(i, files[i]),
    ];
    final inlineable = <_BudgetEntry>[];
    final oversized = <_BudgetEntry>[];
    for (final entry in entries) {
      if (entry.file.content.length <= limitChars) {
        inlineable.add(entry);
      } else {
        oversized.add(entry);
      }
    }
    final kept = <int, InstructionFile>{
      for (final entry in inlineable) entry.index: entry.file,
    };
    final notices = <int, InstructionNotice>{};
    var total = inlineable.fold<int>(
      0,
      (sum, entry) => sum + entry.file.content.length,
    );
    final dropOrder = [...inlineable]..sort(_byDropPriority);
    for (final entry in dropOrder) {
      if (total <= limitChars) break;
      final file = entry.file;
      final length = file.content.length;
      final excess = total - limitChars;
      if (length <= excess) {
        kept.remove(entry.index);
        notices[entry.index] = _skipped(file);
        total -= length;
        continue;
      }
      final slice = _slice(file.content, length - excess);
      if (slice.text.isEmpty) {
        kept.remove(entry.index);
        notices[entry.index] = _skipped(file);
        total -= length;
      } else {
        kept[entry.index] = file.copyWith(content: slice.text);
        notices[entry.index] = InstructionNotice(
          path: file.path,
          kind: file.kind,
          outcome: InstructionOutcome.truncated,
          totalChars: length,
          includedChars: slice.text.length,
          continueAtLine: slice.nextLine,
        );
        total -= length - slice.text.length;
      }
    }
    var remaining = limitChars - total;
    oversized.sort(_byPriority);
    for (final entry in oversized) {
      final file = entry.file;
      final length = file.content.length;
      if (remaining <= 0) {
        notices[entry.index] = _skipped(
          file,
          InstructionOutcome.skippedOverBudget,
        );
        continue;
      }
      final slice = _slice(file.content, remaining);
      if (slice.text.isEmpty) {
        notices[entry.index] = _skipped(
          file,
          InstructionOutcome.skippedOverBudget,
        );
        continue;
      }
      kept[entry.index] = file.copyWith(content: slice.text);
      notices[entry.index] = InstructionNotice(
        path: file.path,
        kind: file.kind,
        outcome: InstructionOutcome.truncated,
        totalChars: length,
        includedChars: slice.text.length,
        continueAtLine: slice.nextLine,
      );
      remaining -= slice.text.length;
    }
    return InstructionLoad(
      files: [for (var i = 0; i < files.length; i++) ?kept[i]],
      notices: [for (var i = 0; i < files.length; i++) ?notices[i]],
    );
  }
}

class _BudgetEntry {
  const _BudgetEntry(this.index, this.file);

  final int index;
  final InstructionFile file;
}

int _priority(InstructionFile file) =>
    file.depth == 0 ? (file.kind == InstructionKind.global ? 1 : 2) : 0;

int _byPriority(_BudgetEntry a, _BudgetEntry b) {
  final rank = _priority(b.file).compareTo(_priority(a.file));
  if (rank != 0) return rank;
  final depth = a.file.depth.compareTo(b.file.depth);
  if (depth != 0) return depth;
  return a.index.compareTo(b.index);
}

int _byDropPriority(_BudgetEntry a, _BudgetEntry b) {
  final rank = _priority(a.file).compareTo(_priority(b.file));
  if (rank != 0) return rank;
  final depth = b.file.depth.compareTo(a.file.depth);
  if (depth != 0) return depth;
  return b.index.compareTo(a.index);
}

InstructionNotice _skipped(
  InstructionFile file, [
  InstructionOutcome outcome = InstructionOutcome.skippedOverBudget,
]) => InstructionNotice(
  path: file.path,
  kind: file.kind,
  outcome: outcome,
  totalChars: file.content.length,
);

class _Slice {
  const _Slice(this.text, this.nextLine);

  final String text;
  final int? nextLine;
}

_Slice _slice(String content, int limit) {
  if (content.length <= limit) return _Slice(content, null);
  if (limit <= 0) return const _Slice("", null);
  final newline = content.lastIndexOf("\n", limit - 1);
  if (newline < 0) return _Slice(content.substring(0, limit), null);
  final text = content.substring(0, newline + 1);
  return _Slice(text, "\n".allMatches(text).length + 1);
}

/// The instruction file at [path]; null where it is excluded, missing, empty,
/// too big or unreadable. A file over the hard byte cap leaves a notice by
/// [notice].
Future<InstructionFile?> _read(
  FileSystem fs,
  String path,
  InstructionKind kind,
  int depth,
  List<String> excludes, {
  List<InstructionNotice>? notice,
}) async {
  if (isExcludedPath(path, excludes)) return null;
  try {
    final file = fs.file(path);
    if (!file.existsSync()) return null;
    final size = file.statSync().size;
    if (size > maxInstructionBytes) {
      logFailure("memory", "skipping $path: over $maxInstructionBytes bytes");
      notice?.add(
        InstructionNotice(
          path: path,
          kind: kind,
          outcome: InstructionOutcome.skippedTooLarge,
          totalChars: size,
        ),
      );
      return null;
    }
    final content = await file.readAsString();
    if (content.trim().isEmpty) return null;
    return InstructionFile(
      path: path,
      kind: kind,
      content: content,
      depth: depth,
    );
  } catch (error) {
    logFailure("memory", "could not read $path", error);
    return null;
  }
}

String _norm(String path) => p.normalize(path);

bool _inside(String path, String root) =>
    path == root || path.startsWith("$root/");

Future<void> _readInto(
  FileSystem fs,
  String path,
  InstructionKind kind,
  int depth,
  List<InstructionFile> out,
  Set<String> loaded,
  List<String> excludes,
  List<InstructionNotice> notices,
) async {
  if (loaded.contains(path)) return;
  final before = notices.length;
  final file = await _read(fs, path, kind, depth, excludes, notice: notices);
  if (file == null) {
    if (notices.length > before) loaded.add(path);
    return;
  }
  loaded.add(path);
  out.add(file);
}

Future<void> _expandImports(
  FileSystem fs,
  InstructionFile from,
  List<InstructionFile> out,
  Set<String> loaded, {
  required String projectWorkspace,
  required List<InstructionNotice> notices,
  List<String> excludes = const [],
}) async {
  if (from.depth >= maxImportDepth) return;
  for (final ref in importRefsIn(from.content)) {
    if (!ref.isImportable) continue;
    final resolved = _norm(p.join(p.dirname(from.path), ref.target));
    // An import reaches only inside the project workspace: `~/` and absolute
    // paths name real places on this machine, and a workspace file the user
    // wrote should not be able to pull one in.
    if (!_inside(resolved, _norm(projectWorkspace))) continue;
    final before = out.length;
    await _readInto(
      fs,
      resolved,
      InstructionKind.imported,
      from.depth + 1,
      out,
      loaded,
      excludes,
      notices,
    );
    if (out.length > before) {
      await _expandImports(
        fs,
        out.last,
        out,
        loaded,
        projectWorkspace: projectWorkspace,
        excludes: excludes,
        notices: notices,
      );
    }
  }
}

/// What `@path/to/file` references a body of instructions makes, judged the
/// way Claude Code judges them: not inside code blocks or spans, comments
/// stripped, and only shapes that look like paths at all.
List<ImportRef> importRefsIn(String content) {
  final prose = _stripInlineCode(_stripFences(_stripComments(content)));
  return [
    for (final match in RegExp(
      r"(?:^|\s)@((?:[^\s\\]|\\ )+)",
    ).allMatches(prose))
      ImportRef(match.group(1)!),
  ];
}

/// A reference beyond its path text: whether it names a file at all. A
/// `#fragment` suffix is dropped and `\ ` unescapes, as upstream does; a
/// heading anchor or a social mention fails the shape test and stays prose.
class ImportRef {
  ImportRef(String raw) : target = _clean(raw) {
    isImportable =
        target.isNotEmpty &&
        !target.startsWith("@") &&
        !target.startsWith(RegExp(r"[#%^&*()]")) &&
        (target.startsWith("./") ||
            target.startsWith("~/") ||
            (target.startsWith("/") && target != "/") ||
            (!target.startsWith("/") &&
                target.startsWith(RegExp(r"[a-zA-Z0-9._-]"))));
  }

  final String target;
  late final bool isImportable;

  static String _clean(String raw) {
    var value = raw;
    final hash = value.indexOf("#");
    if (hash != -1) value = value.substring(0, hash);
    return value.replaceAll("\\ ", " ");
  }
}

String _stripComments(String text) =>
    text.replaceAll(RegExp("<!--[\\s\\S]*?-->"), "");

/// Fenced blocks and inline spans, so example code in an instructions file is
/// not read as references. Not a markdown parser — the shapes that matter are
/// all this needs to skip.
String _stripFences(String text) => text
    .replaceAll(RegExp("```[\\s\\S]*?```"), "")
    .replaceAll(RegExp("~~~[\\s\\S]*?~~~"), "");

String _stripInlineCode(String text) =>
    text.replaceAllMapped(RegExp("`[^`\\n]*`"), (_) => "");
