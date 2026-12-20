import "package:file/file.dart" show FileSystem;
import "package:path/path.dart" as p;

import "../../model/config.dart"
    show instructionBlockHeader, instructionFileName;
import "../../model/file_tools.dart" show readToolName;
import "../../model/formatting.dart" show formatSize, safeCut;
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

  /// Records that [path] was read and found unusable — over the size cap — so
  /// the walk does not read it again this turn. None of it is in front of the
  /// model, so no content is kept.
  void skip(String path) => _paths.add(path);
}

/// What the conversation has already recorded from its instruction files: the
/// files whose text is in front of the model, and the notices it has been
/// told, since the last compaction. A turn's up-front load and a read's nested
/// one both claim against it, so a file or a notice is recorded once.
class InstructionClaims {
  InstructionClaims({
    Iterable<InstructionRef> files = const [],
    Iterable<InstructionNotice> notices = const [],
  }) : _files = {for (final file in files) file.path},
       _notices = {for (final notice in notices) (notice.path, notice.outcome)};

  final Set<String> _files;
  final Set<(String, InstructionOutcome)> _notices;

  /// Records [path] as read; answers whether it was new.
  bool file(String path) => _files.add(path);

  /// Records [notice] as told; answers whether it was new. A file's notice is
  /// told once per outcome, so a skip that later becomes a truncation is new.
  bool notice(InstructionNotice notice) =>
      _notices.add((notice.path, notice.outcome));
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
  notices.addAll(budgeted.notices);
  return InstructionLoad(files: budgeted.files, notices: notices);
}

/// The AGENTS.md files above [filePath], nearest first, that have not been
/// loaded already — what reading a file pulls into the turn, trimmed by the
/// same budget as the up-front block, with a notice for every file that could
/// not go in whole. The walk stops at the repository the file is in — the first
/// directory holding a `.git`, its own AGENTS.md included — so a repository
/// outside the workspaces brings its own rules with the first file read in it
/// and nothing from the folders it sits in. A file in no repository walks to
/// the filesystem root. A file whose path [excludes] names is skipped.
Future<InstructionLoad> findNestedInstructions(
  FileSystem fs,
  String filePath, {
  required LoadedInstructions alreadyLoaded,
  List<String> excludes = const [],
}) async {
  var dir = _norm(p.dirname(filePath));
  final repository = repositoryRootOf(fs, dir);
  final files = <InstructionFile>[];
  final notices = <InstructionNotice>[];
  while (true) {
    final path = p.join(dir, instructionFileName);
    if (!alreadyLoaded.holds(path)) {
      final before = notices.length;
      final file = await _read(
        fs,
        path,
        InstructionKind.directory,
        0,
        excludes,
        notice: notices,
      );
      if (file != null) {
        if (alreadyLoaded.admit(file)) files.add(file);
      } else if (notices.length > before) {
        alreadyLoaded.skip(path);
      }
    }
    if (dir == repository) break;
    final parent = _norm(p.dirname(dir));
    if (parent == dir) break;
    dir = parent;
  }
  final budgeted = const InstructionBudget().apply(files);
  notices.addAll(budgeted.notices);
  return InstructionLoad(files: budgeted.files, notices: notices);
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

/// One rendering of an instruction block: the prompt text and how much of it
/// is the user's files.
class RenderedInstructions {
  const RenderedInstructions({required this.text, required this.userChars});

  static const empty = RenderedInstructions(text: "", userChars: 0);

  /// The block, worded so the model treats it as binding. Empty when nothing
  /// was loaded — the caller sends no section then.
  final String text;

  /// How many characters of [text] are the user's files rather than the app's
  /// header and note — the context page's Instructions segment. A notice for a
  /// file that was skipped outright is bookkeeping, not instruction text.
  final int userChars;

  bool get isEmpty => text.isEmpty;
}

/// [files] and [notices] as one block, rendered in one pass: the prompt text,
/// and the character count of the user's files in it.
///
/// The header opens with [instructionBlockHeader] because the read drawer cuts
/// the block out of a result at that string, old logs included. No capitals:
/// they make a model over-apply whatever follows them.
RenderedInstructions renderInstructions(
  List<InstructionFile> files, {
  List<InstructionNotice> notices = const [],
}) {
  if (files.isEmpty && notices.isEmpty) return RenderedInstructions.empty;
  const header =
      "$instructionBlockHeader. They come from this app and from "
      "the user. Follow them: where they disagree with anything earlier in "
      "this prompt, they take precedence, and where two of them disagree, "
      "the later one wins.";
  final parts = <String>[header];
  var userChars = 0;
  final byPath = {for (final notice in notices) notice.path: notice};
  final seen = <String>{};
  for (final file in files) {
    seen.add(file.path);
    final entry = _entry(file, byPath[file.path]);
    parts.add(entry);
    // A bundled note has no file, so it is not the user's instruction text.
    if (file.kind != InstructionKind.bundled) userChars += entry.length + 2;
  }
  for (final notice in notices) {
    if (seen.contains(notice.path)) continue;
    parts.add(_noticeEntry(notice));
  }
  return RenderedInstructions(text: parts.join("\n\n"), userChars: userChars);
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

/// Trims the block to [instructionBudgetChars] lowest-priority first — imports
/// before the user's global file, project roots last. An oversized file takes
/// whatever budget is left, cut at a newline so `read` can resume there.
class InstructionBudget {
  const InstructionBudget();

  InstructionLoad apply(List<InstructionFile> files) {
    if (files.isEmpty) return const InstructionLoad();
    final inlineable = <_BudgetEntry>[];
    final oversized = <_BudgetEntry>[];
    var total = 0;
    for (var i = 0; i < files.length; i++) {
      final entry = _BudgetEntry(i, files[i]);
      if (entry.file.content.length > instructionBudgetChars) {
        oversized.add(entry);
      } else {
        inlineable.add(entry);
        total += entry.file.content.length;
      }
    }
    if (oversized.isEmpty && total <= instructionBudgetChars) {
      return InstructionLoad(files: files);
    }
    final kept = <int, InstructionFile>{
      for (final entry in inlineable) entry.index: entry.file,
    };
    final notices = <int, InstructionNotice>{};
    for (final entry in [...inlineable]..sort(_byDropPriority)) {
      if (total <= instructionBudgetChars) break;
      final length = entry.file.content.length;
      total -=
          length -
          _take(
            entry,
            length - (total - instructionBudgetChars),
            kept,
            notices,
          );
    }
    var remaining = instructionBudgetChars - total;
    oversized.sort(_byPriority);
    for (final entry in oversized) {
      remaining -= _take(entry, remaining, kept, notices);
    }
    return InstructionLoad(
      files: [for (var i = 0; i < files.length; i++) ?kept[i]],
      notices: [for (var i = 0; i < files.length; i++) ?notices[i]],
    );
  }

  /// Keeps the part of [entry] that fits in [limit] characters and answers how
  /// many it took, or records a skip notice and answers zero.
  int _take(
    _BudgetEntry entry,
    int limit,
    Map<int, InstructionFile> kept,
    Map<int, InstructionNotice> notices,
  ) {
    final file = entry.file;
    final slice = _slice(file.content, limit);
    if (slice.text.isEmpty) {
      kept.remove(entry.index);
      notices[entry.index] = _skipped(file);
      return 0;
    }
    kept[entry.index] = file.copyWith(content: slice.text);
    notices[entry.index] = InstructionNotice(
      path: file.path,
      kind: file.kind,
      outcome: InstructionOutcome.truncated,
      totalChars: file.content.length,
      includedChars: slice.text.length,
      continueAtLine: slice.nextLine,
    );
    return slice.text.length;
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

int _byDropPriority(_BudgetEntry a, _BudgetEntry b) => _byPriority(b, a);

InstructionNotice _skipped(InstructionFile file) => InstructionNotice(
  path: file.path,
  kind: file.kind,
  outcome: InstructionOutcome.skippedOverBudget,
  totalChars: file.content.length,
);

class _Slice {
  const _Slice(this.text, this.nextLine);

  final String text;
  final int? nextLine;
}

_Slice _slice(String content, int limit) {
  if (limit <= 0) return const _Slice("", null);
  if (content.length <= limit) return _Slice(content, null);
  final newline = content.lastIndexOf("\n", limit - 1);
  // Prefer a line break, unless it would throw away most of the budget.
  final text = newline > 0 && newline + 1 >= limit ~/ 2
      ? content.substring(0, newline + 1)
      : safeCut(content, limit);
  if (text.trim().isEmpty) return const _Slice("", null);
  return _Slice(text, _lineAfter(text));
}

/// The 1-indexed line following [text]: where a cut prefix leaves off.
int _lineAfter(String text) {
  var line = 1;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) line++;
  }
  return line;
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
