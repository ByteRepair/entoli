/// Where the agent's commands run. Desktop and Android have a real shell; a
/// browser does not, and that is the whole of the difference between the
/// platforms' agent.
library;

import "dart:async";

import "package:file/file.dart";
import "package:flutter/foundation.dart" show ValueListenable;
import "package:path/path.dart" as p;

import "file_tools.dart" show isWorkspaceVariablePath;
import "git_link.dart" show isRepositoryRoot;
import "project_folder.dart" show ProjectFolders;
import "shell_command_analysis.dart" show plainCommand;

/// The command tool's name: the log records it, the chat draws it, and the
/// permission rules are typed by it.
const bashToolName = "bash";

/// The command a message runs itself, or null where it is prose for the model.
/// A leading `!` is the whole of the rule, and what follows it is the command —
/// blank included, so the composer can say what it is about to do from the
/// keystroke that decides it. See "Running a command yourself".
String? shellBypassCommand(String text) =>
    text.startsWith("!") ? text.substring(1).trim() : null;

/// [command] as the user typed it: [shellBypassCommand] the other way.
String shellBypassLine(String command) => "!$command";

/// [text] as one single-quoted POSIX shell word, whatever it holds.
String shellQuoted(String text) => "'${text.replaceAll("'", r"'\''")}'";

/// What a command produced. Mirrors mini-swe-agent's observation shape: a
/// return code of -1 means the command never ran to completion, and
/// [exceptionInfo] says why.
class ShellResult {
  const ShellResult({
    required this.returnCode,
    required this.output,
    this.exceptionInfo,
    this.cwd,
    this.jobId,
    this.violations = const [],
    this.timedOut = false,
    this.backgrounded = false,
  });

  const ShellResult.failed(this.exceptionInfo, {this.output = ""})
    : returnCode = -1,
      cwd = null,
      jobId = null,
      violations = const [],
      timedOut = false,
      backgrounded = false;

  final int returnCode;
  final String output;
  final String? exceptionInfo;

  /// The working directory the command left the chat in: a command of the
  /// chat's own or a sandboxed one. Null where there is none: a sub-agent's
  /// one-shot subshell, or a command killed or never run.
  final String? cwd;

  final int? jobId;

  /// Whether the command was stopped because it ran past its timeout, as
  /// opposed to finishing, failing or being stopped by someone: what `bash`
  /// reads to point a run that long at the background.
  final bool timedOut;

  /// The writes the sandbox refused while the command ran, by path: what
  /// tells the model a failure was the sandbox's rather than the command's.
  final List<String> violations;

  /// Whether the call was answered saying the work goes on in the background:
  /// a job moved there, or a sub-agent started or moved there. A fact rather
  /// than the wording of [output], so carry-on reads it off the log.
  final bool backgrounded;

  String? get failure =>
      returnCode == 0 ? null : exceptionInfo ?? output.trim();

  /// This result with the fields given replaced. A null keeps the field as
  /// it is.
  ShellResult copyWith({
    int? returnCode,
    String? output,
    String? exceptionInfo,
    String? cwd,
    int? jobId,
    List<String>? violations,
    bool? timedOut,
    bool? backgrounded,
  }) => ShellResult(
    returnCode: returnCode ?? this.returnCode,
    output: output ?? this.output,
    exceptionInfo: exceptionInfo ?? this.exceptionInfo,
    cwd: cwd ?? this.cwd,
    jobId: jobId ?? this.jobId,
    violations: violations ?? this.violations,
    timedOut: timedOut ?? this.timedOut,
    backgrounded: backgrounded ?? this.backgrounded,
  );
}

/// The confinement one command runs under, described where it will be
/// applied. [CommandSandbox.workspace] is the directory the conversation may
/// write to freely, and [tmp] the scratch the OS gives the command; writes
/// anywhere else are what the kernel refuses. The profile files in `$HOME` —
/// `.bashrc`, `.gitconfig`, `.ssh` — are *inside* [home] where the desktop's
/// real home is reachable, which is why the sandbox's write side is an
/// allowlist rather than a denylist. Nor may it signal a process it did not
/// start, or ask one outside to act for it.
class CommandSandbox {
  const CommandSandbox({
    required this.workspace,
    this.tmp,
    this.home,
    this.extraWrites = const [],
    this.network = false,
  });

  /// The one directory writes are granted, at its host path.
  final String workspace;

  /// The scratch directory writes are allowed in; a command's own TMPDIR
  /// where one is laid out for it.
  final String? tmp;

  /// The `HOME` the command sees, where that differs from the workspace — a
  /// desktop command's own home, which is read freely and written never.
  final String? home;

  /// Directories beyond [workspace] and [tmp] the command may write to — the
  /// machine paths a permission rule or a project names as part of its work.
  /// Granted the full write set the workspace gets.
  final List<String> extraWrites;

  /// Whether the command may reach past this machine. Without it, it has
  /// localhost alone.
  final bool network;

  /// Every directory (or file) the command may write to: [workspace], [tmp]
  /// and [extraWrites]. The devices the helpers also open (`/dev/null` and
  /// their kin) are each helper's own and not here.
  List<String> get writes => [workspace, ?tmp, ...extraWrites];

  /// What the model reads of the writes a sandbox refused, beside the output
  /// they failed in.
  static String violationsNote(List<String> violations) =>
      "\n\nDenied by the sandbox: ${violations.join("; ")}. These writes "
      "are outside the folders commands may write to, so the failure there "
      "is the sandbox's, not the command's own.";

  CommandSandbox copyWith({List<String>? extraWrites, bool? network}) =>
      CommandSandbox(
        workspace: workspace,
        tmp: tmp,
        home: home,
        extraWrites: extraWrites ?? this.extraWrites,
        network: network ?? this.network,
      );
}

/// Whether [path] is spelled from the home, `~` or `~/…`: a path the reader
/// resolves in its own terms — a guest's home or the machine's.
bool isTildePath(String path) => path == "~" || path.startsWith("~/");

/// [path] as a command standing in [at] means it: `~` and a leading
/// workspace variable read by [tilde], which resolves both as the file tools
/// do, a relative path joined to [at].
String commandPath(String path, String at, String Function(String) tilde) =>
    isTildePath(path) || isWorkspaceVariablePath(path)
    ? tilde(path)
    : p.normalize(p.isAbsolute(path) ? path : p.join(at, path));

/// Where a plain `cd` with [words] goes from [at], or null where the words
/// are anything else.
String? cdTarget(
  List<String> words,
  String at,
  String Function(String) tilde,
) => words.length == 2 && words[0] == "cd"
    ? commandPath(words[1], at, tilde)
    : null;

/// Whether [path] is [root] or under it, compared by components so `/w/x`
/// does not match `/wextra`. A Windows path compares case-insensitively over
/// either separator, as NTFS does.
bool pathInside(String path, String root) {
  if (root == "/" || root.isEmpty) return true;
  if (isWindowsPath(path) || isWindowsPath(root)) {
    return p.windows.equals(path, root) || p.windows.isWithin(root, path);
  }
  final trimmed = _trimSlash(path);
  final cut = _trimSlash(root);
  return trimmed == cut || trimmed.startsWith("$cut/");
}

final _driveLetter = RegExp(r"^[A-Za-z]:");

/// Whether [path] is spelled as a Windows path: a drive letter or a leading
/// backslash (UNC and root-relative paths). A POSIX name that happens to hold
/// a backslash is not one.
bool isWindowsPath(String path) =>
    _driveLetter.hasMatch(path) || path.startsWith(r"\");

/// Where a command works: [standing], each `cd` it makes, and each
/// `git -C` it names, read off [segments]' plain words and resolved against
/// the directory the command stands in at that point. [resolve] reads `~`.
List<String> commandDirs(
  List<String>? segments,
  String standing,
  String Function(String path) resolve,
) {
  var at = standing;
  final dirs = {standing};
  for (final segment in segments ?? const <String>[]) {
    final words = plainCommand(segment)?.words;
    if (words == null || words.isEmpty) continue;
    if (cdTarget(words, at, resolve) case final target?) {
      dirs.add(at = target);
    } else if (words[0] == "git") {
      for (var i = 1; i < words.length - 1; i++) {
        if (words[i] == "-C") dirs.add(commandPath(words[i + 1], at, resolve));
      }
    }
  }
  return dirs.toList();
}

/// Whether [a] and [b] overlap — one is the other or holds it — by the names
/// given, then by where their links lead, so a symlink aliasing a directory is
/// that directory. What keeps a grant or a restore off the app's own data.
bool pathsOverlap(FileSystem fs, String a, String b) {
  bool named(String x, String y) => pathInside(x, y) || pathInside(y, x);
  if (named(a, b)) return true;
  try {
    return named(
      fs.file(a).resolveSymbolicLinksSync(),
      fs.file(b).resolveSymbolicLinksSync(),
    );
  } on FileSystemException {
    return false;
  }
}

/// [path] with its symlinks resolved, since Seatbelt matches the path the
/// kernel resolved: a grant of `/tmp/x` matches nothing, every write there
/// landing at `/private/tmp/x`. A path not there yet resolves its nearest
/// existing ancestor and keeps the rest as written.
String realPath(FileSystem fs, String path) {
  final paths = isWindowsPath(path) ? p.windows : p.context;
  final start = paths.isAbsolute(path)
      ? paths.normalize(path)
      : p.normalize(p.absolute(path));
  var head = start;
  final tail = <String>[];
  while (true) {
    try {
      return paths.joinAll([
        fs.directory(head).resolveSymbolicLinksSync(),
        ...tail,
      ]);
    } on FileSystemException {
      final parent = paths.dirname(head);
      if (parent == head) return start;
      tail.insert(0, paths.basename(head));
      head = parent;
    }
  }
}

/// The repository [dir] is in: the nearest directory from [dir] up holding a
/// `.git` — a directory for a checkout, a file for a worktree — or null
/// where there is none below [stopAt] (exclusive) or the root.
String? repositoryRootOf(FileSystem fs, String dir, {String? stopAt}) {
  var at = p.normalize(dir);
  while (at != stopAt) {
    if (isRepositoryRoot(fs, at)) return at;
    final parent = p.dirname(at);
    if (parent == at) return null;
    at = parent;
  }
  return null;
}

String _trimSlash(String path) => path.length > 1 && path.endsWith("/")
    ? path.substring(0, path.length - 1)
    : path;

/// What turns a command into one that enforces [sandbox] on itself, by the
/// helper the OS driver owns. Null where this build has no confinement for
/// the platform — which is the only case where a confinement-requiring
/// command fails closed.
abstract class SandboxHelper {
  /// The argv that runs everything after it confined, or null where the
  /// helper cannot be built — the binary is missing, the kernel is too old.
  ///
  /// A prefix rather than a whole command: the driver's shell argv goes after
  /// it, ending in `-c` and the command's script — so what the command does
  /// runs *inside* the confined shell. [cwd] is where the command starts,
  /// which is not [CommandSandbox.workspace] when the chat has moved.
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
  });
}

/// A [SandboxHelper] whose prefix owns something on disk — Windows's
/// per-command policy file — released once the run ends. A prefix that is argv
/// alone has nothing to let go and does not implement this.
abstract interface class ReleasingSandboxHelper implements SandboxHelper {
  Future<void> release(List<String> prefix);
}

/// The machine's folders a `SandboxGrant` opens beside the workspace, which
/// only the machine can answer for.
abstract class SandboxFolders {
  List<String> toolchainCaches();

  List<String> toolchainHomes();

  Future<List<String>> systemTemps();

  /// The git directories of the repositories [dirs] are in, outside [granted].
  List<String> gitDirs(Iterable<String> dirs, List<String> granted);
}

/// A command already running. Separate from its result so an aborted turn can
/// [kill] a build that would otherwise carry on for minutes.
abstract class ShellRun {
  const ShellRun();

  /// Completes when the command does or when it is killed, whichever comes
  /// first. The agent awaits it with no bound of its own, so an implementation
  /// that waits on a handle it cannot close is a turn that can never end.
  Future<ShellResult> get result;

  /// What the command has printed so far, as it prints it: only the tail is
  /// promised, and it stops changing once [result] completes. Null where
  /// nothing has printed yet, and null while nobody is watching: **asking is
  /// the watch**, which is what keeps an unwatched run from paying for a view
  /// nobody sees.
  ///
  /// The sentinel that ends a run never appears here; [result]'s
  /// [ShellResult.output] is still the whole of what the command printed.
  ValueListenable<String?>? get output => null;

  /// The process the command runs in, once it has started: the leader of its
  /// group where the shell starts one. Null where there is none to name — a
  /// run that never started, or a shell whose processes are not the
  /// machine's.
  Future<int?> get pid async => null;

  Future<void> kill();
}

/// A [ShellRun] that also hands out what the command prints as it prints it,
/// chunk by chunk, for a caller keeping a copy — a job's log, so moving a
/// command to the background leaves the whole of what it printed there.
abstract interface class ChunkedRun implements ShellRun {
  /// Every chunk the command prints, in order. Single-subscription: read it
  /// before the command ends.
  Stream<String> get chunks;
}

/// A [ShellRun] whose leaving behind of the chat's shell state can be given
/// up: a command moved to the background goes on running, and where it ends
/// no longer speaks for where the chat stands.
abstract interface class DisownableRun implements ShellRun {
  void disown();
}

abstract class Shell {
  const Shell();

  /// [cwd] is where the command starts, and [home] the `HOME` it is given
  /// where its driver takes one. [environment] is layered over the app's
  /// settings, with a name set in it winning over the app-level one.
  ///
  /// [oneShot] runs the command with no state of the chat's carried into it
  /// or out of it, which is what sub-agents run under; the default is a
  /// command of the chat's own, its `cd` and exports standing for the next
  /// one — the user's `!` commands included.
  ///
  /// [restart] drops that state before running. [sandbox] is the
  /// confinement this one command runs under, or null to run as the shell
  /// itself runs. [readOnly] are host directories the command may read and
  /// must not write.
  ShellRun start(
    String command, {
    required String cwd,
    required String home,
    required Duration timeout,
    Map<String, String>? environment,
    bool oneShot = false,
    bool restart = false,
    String? project,
    CommandSandbox? sandbox,
    List<String> readOnly = const [],
  });

  /// Runs one of the app's own commands, apart from any chat's shell, to its
  /// end, or for 30 seconds. One that could not be started is a failed result,
  /// not a throw.
  Future<ShellResult> runOnce(
    String command, {
    required String cwd,
    required String home,
    Map<String, String>? environment,
    String? project,
  }) async {
    try {
      return await start(
        command,
        cwd: cwd,
        home: home,
        timeout: const Duration(seconds: 30),
        environment: environment,
        project: project,
        oneShot: true,
      ).result;
    } on Object catch (e) {
      return ShellResult.failed("$e");
    }
  }

  /// What the model is told it is operating on, e.g. `Linux 6.11.0 x86_64`.
  String get platformDescription;

  /// Whether there is anything to run at all. False turns the whole loop into
  /// a plain conversation: the agent stops offering the tool, and a reply with
  /// no command in it ends the turn, since submitting is itself a command.
  bool get canRunCommands => true;

  /// Whether a `oneShot` run may be left running past the call that started
  /// it: its [ShellRun.pid] names a process the machine can signal, and it
  /// lives as long as the app does. What `bash`'s `background` is offered on.
  bool get canRunInBackground => false;

  /// Whether a command's `HOME` is the workspace rather than the machine's
  /// own: a guest's home is one directory every project would share, and a
  /// host with no real user home (Android) takes the workspace. See
  /// [Shell.machineHome].
  bool get projectHome => false;

  /// The machine user's own home directory; null where there is no machine
  /// behind the shell or no real user home to name.
  String? get machineHome => null;

  /// The `HOME` a command in this chat is given, and so what `~` means to it:
  /// one answer, so the prompt and the file tools read the same place
  /// [composeEnvironment] sets.
  String? homeFor(String home) => machineHome;

  /// Where the project workspace appears inside the guest (`/root` for proot),
  /// or null on the machine itself. The file tools translate paths under it
  /// back to the host's, and the system prompt uses `~` in its place.
  String? get guestRoot => null;

  /// Whether the OS already holds every command to the app's own sandbox: a
  /// phone, the one place commands run in a guest.
  bool get heldByOs => guestRoot != null;

  /// Host path prefixes mapped to their guest equivalents, for translating
  /// paths the model is told into the guest's vocabulary. Empty on the machine.
  Map<String, String> get hostToGuestPaths => const {};

  /// Where [cwd]'s commands are standing, live. Null where this shell keeps
  /// no such place, which the caller falls back to the guest's own words for
  /// [cwd] where one masks this shell. [home] is the project workspace the
  /// shell's own starts are handed, only for that fallback. The composer's
  /// bar is what asks.
  ValueListenable<String?>? sessionCwd(String cwd, {String? home}) => null;

  /// The machine directory [cwd]'s commands are standing in, or null where it
  /// is [cwd] itself, or this shell keeps no such place. What a background job
  /// starts in, so it runs where the commands before it did.
  String? standingIn(String cwd) => null;

  /// Forget what [cwd]'s shell kept — a session, or the state file a chat's
  /// exports and directory are carried in — called when its chat is deleted
  /// or leaves its project: state standing in a directory that is gone, or
  /// moving, outlives what it was for.
  void closeSession(String cwd) {}

  /// The confinement a command can be run under, from the driver that would
  /// run it, or null where this shell's platforms offer none — a guest (its
  /// rootfs is the boundary), Android (the per-app sandbox is the OS's).
  SandboxHelper? get driverSandboxHelper => null;

  /// The folders a sandbox's grants open, where [driverSandboxHelper] has a
  /// sandbox to open them in.
  SandboxFolders? get sandboxFolders => null;

  /// What [project]'s commands can do with its folder. None unless the
  /// driver they run under reaches the host's files.
  ProjectFolders projectFolders({String? project}) =>
      const ProjectFolders.none();

  /// The scratch directory a sandboxed command may write beside [workspace],
  /// or null where this shell lays none out. Named by the shell because it
  /// knows where its platform's tmp is.
  String? tmpDirFor(String workspace) => null;

  /// Whether this shell's commands are modeled as POSIX shell. False only on
  /// Windows, whose `cmd` is not; a parse there would be a guess.
  bool get platformIsWindows => false;
}

/// No shell at all: what a test runs a turn over when it wants the plain
/// conversation. A command that reaches it anyway is reported as failed rather
/// than thrown, so the model is told why instead of the turn dying.
class UnavailableShell extends Shell {
  const UnavailableShell();

  @override
  String get platformDescription => "a device with no shell to run commands in";

  @override
  bool get canRunCommands => false;

  @override
  ShellRun start(
    String command, {
    required String cwd,
    required String home,
    required Duration timeout,
    Map<String, String>? environment,
    bool oneShot = false,
    bool restart = false,
    String? project,
    CommandSandbox? sandbox,
    List<String> readOnly = const [],
  }) => const _Unavailable();
}

class _Unavailable extends ShellRun {
  const _Unavailable();

  @override
  Future<ShellResult> get result async => const ShellResult.failed(
    "There is no shell here to execute commands in.",
  );

  @override
  ValueListenable<String?>? get output => null;

  @override
  Future<void> kill() async {}
}

/// What mini-swe-agent's own config sets: anything that would otherwise wait
/// for a keypress or redraw a progress bar into the transcript. `BASH_ENV`
/// is the empty one because a non-interactive shell sources it, and this
/// shell answers to nothing but its queue.
const defaultShellEnvironment = {
  "PAGER": "cat",
  "MANPAGER": "cat",
  "GIT_PAGER": "cat",
  "LESS": "-R",
  "PIP_PROGRESS_BAR": "off",
  "TQDM_DISABLE": "1",
  "TERM": "dumb",
  "BASH_ENV": "",
};

/// Where a Linux guest (proot on Android, iSH on iOS) has the project
/// workspace mounted: Alpine's `/root`, which is also `HOME` inside it.
const guestHome = "/root";

/// The guest's own `PATH`: a non-login ash falls back to its compiled-in
/// default, which does not name `/usr/local/bin`, where a setup's installs
/// land.
const guestPath =
    "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";

/// The persistent-shell dispatcher script the emulated guest ([IshShell])
/// runs, templated on a per-session token: the contract — a Ctrl-C the shell
/// traps into a 130 while keeping its state, an `EXIT` trap that reports
/// where the shell died, and a base64 line that keeps a multi-line command
/// from stealing the queue — is the emulator's, its session being one long-
/// lived guest process. `LocalShell` runs one process per command and keeps
/// the chat's state in `.entoli-shell/` instead. The marker carries the token
/// so a command's output cannot forge the end of a run.
String dispatcherScript(String token) =>
    _dispatcherTemplate.replaceAll("@TOKEN@", token);

const _dispatcherTemplate = r"""
trap 'true' INT
trap 'printf "\n@@E@TOKEN@ rc=%s cwd=%s@@\n" "$?" "$(pwd)"' EXIT
while IFS= read -r line; do
  eval "$(printf '%s' "$line" | base64 -d)" </dev/null 2>&1
  printf '\n@@E@TOKEN@ rc=%s cwd=%s@@\n' "$?" "$(pwd)"
done
""";

/// The marker a completed command writes, parsed back for the result. Built
/// from the same token [dispatcherScript] uses, so what scans the output is
/// what wrote it.
String dispatcherMarker(String token) => "@@E$token rc=";

/// Reports [output] as it prints, each change no more than
/// [shellWatchInterval] apart. The watch holds the latest value rather than
/// queueing reports behind a timer, and the timer is cancelled when [done]
/// completes. Unsubscribed on [done], so the watch spans the whole run.
///
/// The one shape of it: the agent's commands, the user's `!` command and a
/// setup's log all report through it. Reading [ShellRun.output] is what tells
/// the shell the run is watched.
void watchShellOutput(
  ValueListenable<String?>? output,
  Future<Object?> done,
  void Function(String text) report,
) {
  if (output == null) return;
  Timer? timer;
  void listener() {
    timer ??= Timer(shellWatchInterval, () {
      timer = null;
      final text = output.value;
      if (text != null && text.trim().isNotEmpty) report(text);
    });
  }

  void stop() {
    timer?.cancel();
    output.removeListener(listener);
  }

  output.addListener(listener);
  // The watch ends with [done] either way, and its error — if any — is the
  // caller's to read from the same future.
  unawaited(done.then<void>((_) {}, onError: (Object _) {}).whenComplete(stop));
}

const shellWatchInterval = Duration(milliseconds: 100);
