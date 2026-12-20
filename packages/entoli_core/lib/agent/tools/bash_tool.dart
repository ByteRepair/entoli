import "../../model/agent_backend.dart";
import "../../model/l10n/translation.dart";
import "../../model/models.dart" show ToolResult;
import "../../model/permission.dart"
    show PermissionDecision, PermissionSource, addDirectoryName;
import "../../model/safe_command.dart" show readsOnly;
import "../../model/sandbox_exit.dart";
import "../../model/shell.dart";
import "../../model/shell_command_analysis.dart";
import "../../model/shell_job.dart" show backgroundLog;
import "../../model/tool_arg.dart";
import "../approval_gate.dart";
import "../background_jobs.dart";
import "../builtin_options.dart";
import "../llm/llm_client.dart";
import "../saved_output.dart" show shellPath;
import "../templates.dart" show previewChars;
import "agent_tool.dart";
import "directory_tools.dart" show grantsDirectories;
import "grant_nudge.dart";
import "turn.dart";

/// What the spinner says while a command runs, the user's `!` one included.
final runningCommand = Phrase((tr) => tr.transcript.runningACommand);

/// The only tool for doing anything to the machine. Everything else — reading
/// a file, editing it, running the tests — is a command.
///
/// One tool, worded three ways: in the chat's persistent shell; confined to a
/// fresh subshell where the terminal environment enforces a sandbox, with the
/// arguments that ask for what it holds back ([exits]); and one-shot for a
/// sub-agent, whose commands keep no state for a `restart` to drop and none
/// the description could promise. A sub-agent is offered no background job,
/// nobody hearing how it ended.
class BashTool extends AgentTool {
  BashTool(super.offer);

  @override
  String get name => bashToolName;

  @override
  ToolGroup get group => ToolGroup.shell;

  @override
  bool get offered => offer.caps.commands;

  @override
  Phrase get runningLabel => runningCommand;

  /// Claude Code's `bash` limit, below every other tool's: a command's output
  /// is most often a log, whose start and path say what to look for in it.
  /// Static, since the user's `!` command saves on the same terms.
  static const outputLimit = 30000;

  @override
  int? get inlineLimit => outputLimit;

  @override
  String get fragment => "`bash` to run a command";

  @override
  String get description => offer.oneShot
      ? "Execute a bash command. Every command runs in a fresh subshell that "
            "starts in the workspace directory, so a `cd` or an export does not "
            "carry over to the next command: prefix what it needs, or use "
            "absolute paths."
      : offer.sandboxed
      ? "Execute a bash command. Commands start in the workspace directory, "
            "and a `cd` made by one command is where the next one starts. "
            "Each command runs sandboxed in a fresh subshell, so an export, "
            "alias or function does not carry over: prefix what a command "
            "needs. A command run with `unsandboxed` runs in the chat's "
            "persistent shell, where exports do carry over between such "
            "commands."
      : "Execute a bash command in the chat's persistent shell, which starts "
            "in the workspace directory and keeps its state between commands: a "
            "`cd` or an export made by one command is still there for the next.";

  /// What a call may ask for past its sandbox: nothing where there is none,
  /// and never all of it for a sub-agent.
  List<SandboxExit> get exits => !offer.sandboxed
      ? const []
      : offer.oneShot
      ? const [SandboxExit.network]
      : SandboxExit.values;

  /// Why [analysis] is not run at all, ahead of the gate; null runs it.
  String? refusalOf(ShellCommandAnalysis analysis) => null;

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "command": _command,
      "description": _description,
      "timeout": _timeout(background: !offer.oneShot && offer.background),
      if (!offer.oneShot) ..._restart,
      for (final exit in exits)
        exit.name: {"type": "boolean", "description": _exitDescription(exit)},
      if (!offer.oneShot && offer.background) ..._background,
    },
    "required": ["command"],
  };

  /// What a call's output comes back as, said where the command is written,
  /// since it is the command that `| tail` would be added to. The tail loses
  /// twice: the middle of a log, and all of it where the timeout kills the
  /// pipeline, `tail` having printed nothing yet — the log of the chat this
  /// was written after had 14 of its 21 timeouts come back empty that way.
  static final _command = {
    "type": "string",
    "description":
        "The bash command to execute. Its whole output, stdout and stderr "
        "together, comes back to you; one longer than $outputLimit "
        "characters is saved to a file instead, and you get its first "
        "$previewChars characters and the file's path, to read or search "
        "for the rest. So run a command as it is rather than trimming its "
        "output through `| tail` or `| head`: a pipeline killed at its "
        "timeout loses everything `tail` was holding, where the command's "
        "own output is kept up to the moment it stopped.",
  };

  /// The model's own words for the command, drawn as its label. Never read by
  /// the gate: the classifier judges the command, not the claim about it.
  static const _description = {
    "type": "string",
    "description":
        "What the command does, in 5 to 10 words and the active voice, shown "
        "to the user as its label: \"Show working tree status\", \"Run the "
        "widget tests\". Say what it does in plain words rather than "
        "repeating the command, its flags or its paths.",
  };

  static final _defaultTimeout =
      BuiltinOptions.defaultCommandTimeout.inMilliseconds;
  static final _maxTimeout =
      BuiltinOptions.defaultMaxCommandTimeout.inMilliseconds;

  static Map<String, dynamic> _timeout({required bool background}) => {
    "type": "integer",
    "description":
        "How long the command may run, in milliseconds: $_defaultTimeout "
        "(${_defaultTimeout ~/ 60000} minutes) unless set, and at most "
        "$_maxTimeout (${_maxTimeout ~/ 60000} minutes). A command still "
        "running then is killed, keeping what it printed."
        "${background ? " Anything that may take longer — a full build, a "
                  "test suite, an install, waiting on CI — runs with "
                  "`background` instead." : ""}",
  };

  static const _restart = {
    "restart": {
      "type": "boolean",
      "description":
          "Restart the shell before running, discarding any directory a "
          "`cd` moved it to and anything an export gave it. Use it when a "
          "command's failure looks like the shell's state is the problem.",
    },
  };

  static String _exitDescription(SandboxExit exit) => switch (exit) {
    SandboxExit.network =>
      "Give this command the network. Commands normally run with localhost "
          "alone, and anything else fails to connect or to resolve its host. "
          "Set this for a command that has to reach a server: git push, pull, "
          "fetch and clone, gh, curl, downloading packages. It stays "
          "sandboxed otherwise. The request is judged, and the user may be "
          "asked, so leave it off a command that does not need it and keep "
          "the part that does in a call of its own. On Linux each command has "
          "a localhost of its own: to reach a server another command started, "
          "set this on both.",
    SandboxExit.unsandboxed =>
      "Run this command outside the sandbox. Commands normally run "
          "sandboxed: they can write only to the workspaces and the folders "
          "the user granted, and a write anywhere else fails with "
          "\"Permission denied\" or \"Operation not permitted\". "
          "{{#$addDirectoryName}}Work that keeps writing in one folder outside "
          "the workspaces — a repository, a worktree, a build directory — "
          "calls for `$addDirectoryName` on that folder once: after one "
          "approval every command there runs sandboxed without asking. "
          "{{/$addDirectoryName}}Set this for a one-off need to write "
          "elsewhere or to act on something outside: container tools like "
          "podman or toolbox, installers, opening an app, stopping a process "
          "this command did not start. Package and build caches (~/.cache, "
          "~/.pub-cache, ~/.npm, the Flutter SDK's cache and the like) are "
          "already writable, and the network alone is `network`. "
          "A setuid program such as `ps` cannot start sandboxed at all: use "
          "`pgrep`, or set this. The user is asked to approve it unless a "
          "rule already allows it. Never set it to get around a failure the "
          "sandbox did not cause.",
  };

  static const _background = {
    "background": {
      "type": "boolean",
      "description":
          "Start the command and answer at once, leaving it running: for a "
          "server, a watcher, a build, or anything that does not exit on "
          "its own or soon — anything that may outlast the timeout, which "
          "would kill it in the foreground. It runs in a fresh shell that starts in the "
          "directory your commands are standing in, with no input, and "
          "everything it prints goes to a log file the answer names: read it "
          "with `tail` or the read tool. `$stopToolName` with the job's number "
          "stops it. When it exits you are told how it ended, even after "
          "your turn is over, so do not poll it with `sleep`. Use this rather than "
          "`&`, `nohup` or `setsid`, which leave a command holding the call "
          "open.",
    },
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final command = stringArg(call.argumentsJson, "command");
    if (command == null) {
      yield* toolRejected(
        call,
        "The bash tool takes {\"command\": \"...\"}; that argument was missing "
        "or was not valid JSON.",
      );
      return;
    }
    // One parse carried the whole way: the rule gate reads its segments, the
    // deterministic tier its answer, and the run's confinement its words.
    final analysis = ShellCommandAnalysis.parse(
      command,
      isWindows: turn.shell.platformIsWindows,
    );
    yield toolCalled(call, command);
    if (refusalOf(analysis) case final refused?) {
      yield toolFailed(call, refused);
      return;
    }
    // Where the command starts, worked out once: the gate's sandbox, the run
    // and the grant note all read it.
    final standing = turn.shell.standingIn(turn.workspace) ?? turn.workspace;
    final asked = SandboxExit.askedBy(call.argumentsJson, offered: exits);
    // Nothing is asked for where no sandbox would hold the run: it is off, or
    // a no-sandbox rule covers the command.
    final confined = asked == null
        ? null
        : await turn.gate.confinementOf(analysis, standing: standing);
    final exit = confined == null ? null : asked;
    final outcome = GateOutcome();
    yield* turn.gate.decide(
      call,
      bashToolName,
      () => _execute(turn, call, command, analysis, standing, exit: exit),
      outcome,
      argumentsText: command,
      analysis: analysis,
      exit: exit,
    );
    final result = outcome.resultOf(call);
    final note = await _grantNote(
      turn,
      analysis,
      result,
      standing,
      unsandboxed: exit == SandboxExit.unsandboxed,
    );
    yield ToolResultEvent(
      note == null ? result : result.copyWith(notes: [...result.notes, note]),
    );
  }

  /// The note steering [result]'s work toward `add_directory`, where the
  /// sandbox refused a write outside the writable set (the result's
  /// `violations`), or the call asked to leave the sandbox ([unsandboxed])
  /// again for one folder. A denial names its own folder; a request's is
  /// where the command's leading `cd` goes, where the shell left it, or
  /// where it stood before ([standing]). Only where `add_directory` is this
  /// turn's to call; see "Approvals" in AGENTS.md.
  Future<String?> _grantNote(
    Turn turn,
    ShellCommandAnalysis analysis,
    ToolResult result,
    String standing, {
    required bool unsandboxed,
  }) async {
    final denied = result.violations;
    if (!unsandboxed && denied.isEmpty) return null;
    // A banner the user said no to is their answer about this command. A
    // classifier's or a rule's refusal is not, and a grant is still the way
    // on from one.
    if (result.decidedBy == PermissionSource.human &&
        result.decided == PermissionDecision.deny) {
      return null;
    }
    if (offer.oneShot || !grantsDirectories(offer)) return null;
    final folder = grantFolder(
      turn.fs,
      unsandboxed
          ? [?_cdTarget(analysis, standing, turn), ?result.cwd, standing]
          : [for (final path in denied) existingDirectoryOf(turn.fs, path)],
      workspace: turn.workspace,
      projectWorkspace: turn.projectWorkspace,
      granted: (await turn.gate.permissions()).writableDirs,
      home: turn.shell.machineHome,
      dataDir: turn.dataDir,
    );
    if (folder == null) return null;
    return turn.grantNudges.note(folder, unsandboxed: unsandboxed);
  }

  /// Where the command's first segment `cd`s to, resolved against [standing]
  /// and `~`, or null where it starts with anything else or the target is
  /// not plain text.
  static String? _cdTarget(
    ShellCommandAnalysis analysis,
    String standing,
    Turn turn,
  ) {
    final first = analysis.modelableSegments?.firstOrNull;
    final words = first == null ? null : plainCommand(first)?.words;
    return words == null ? null : cdTarget(words, standing, turn.resolvePath);
  }

  Future<ShellResult> _execute(
    Turn turn,
    LlmToolCall call,
    String command,
    ShellCommandAnalysis analysis,
    String standing, {
    required SandboxExit? exit,
  }) async {
    if (turn.cancelled) {
      return const ShellResult.failed(
        "The turn was stopped before this command ran.",
      );
    }
    // The model's own bound for this command, capped at what the chat allows:
    // a small model's estimate of a build is as likely to be too short as too
    // long, and a cap is the only one that is never wrong.
    final cap = turn.options.maxCommandTimeout.inMilliseconds;
    final requested = intArg(call.argumentsJson, "timeout");
    final timeout = Duration(
      milliseconds: requested == null || requested <= 0
          ? turn.options.commandTimeout.inMilliseconds.clamp(0, cap)
          : requested.clamp(0, cap),
    );
    final confined = await turn.gate.confinementOf(
      analysis,
      standing: standing,
    );
    final sandbox = confined == null || exit == null
        ? confined
        : exit.from(confined);
    final jobs = turn.backgroundJobs;
    if (jobs != null && boolArg(call.argumentsJson, "background")) {
      return _startBackground(turn, jobs, call.id, command, sandbox, standing);
    }
    final result = await turn.track(
      call,
      turn.shell.start(
        command,
        cwd: turn.workspace,
        home: turn.projectWorkspace,
        timeout: timeout,
        environment: turn.environment,
        oneShot: offer.oneShot,
        restart: boolArg(call.argumentsJson, "restart"),
        project: turn.project,
        sandbox: sandbox,
        readOnly: turn.readOnlyDirs,
      ),
    );
    return result.timedOut && !offer.oneShot && offer.background
        ? _pointedAtTheBackground(result)
        : result;
  }

  /// A timed-out [result], told where a run that long goes. Claude Code
  /// moves such a command to the background and carries on; here it was
  /// killed, since the chat's shell is one process every later command
  /// waits behind, so the model is told how to run it again. Every other
  /// field stands, the sandbox's refusals among them.
  static ShellResult _pointedAtTheBackground(ShellResult result) =>
      result.copyWith(
        exceptionInfo:
            "${result.exceptionInfo ?? "The command timed out."} To run "
            "something that takes this long, start it again with "
            "`background: true`: you are told when it ends.",
      );

  /// Start [command] as a background job and answer with where it went. A
  /// one-shot run, so its own shell is all it holds, under the sandbox the
  /// gate decided; its streams are its log and nothing, which is what lets a
  /// `toolbox run` or a server in it stop holding anything open.
  Future<ShellResult> _startBackground(
    Turn turn,
    ChatJobs jobs,
    String callId,
    String command,
    CommandSandbox? sandbox,
    String standing,
  ) async {
    final job = await jobs.start(
      command,
      callId: callId,
      workspace: turn.workspace,
      startIn: standing == turn.workspace ? null : standing,
      spawn: (script) => turn.shell.start(
        script,
        cwd: turn.workspace,
        home: turn.projectWorkspace,
        timeout: BackgroundJobs.timeout,
        environment: turn.environment,
        oneShot: true,
        project: turn.project,
        sandbox: sandbox,
        readOnly: turn.readOnlyDirs,
      ),
    );
    // The path the shell sees, as a saved result's is: absolute, so a `tail`
    // after a `cd` still finds it, and the guest's inside one.
    final log = shellPath(
      backgroundLog(callId),
      workspace: turn.workspace,
      projectWorkspace: turn.projectWorkspace,
      guestRoot: turn.shell.guestRoot,
    );
    return ShellResult(
      returnCode: 0,
      jobId: job.id,
      output:
          "Started in the background as job ${job.id}: `$stopToolName` with "
          "that number stops it and everything it started. Its output goes "
          "to $log: read it with `tail` or the read tool. You are told "
          "how it ended when it exits, even after this turn is over.",
    );
  }
}

/// `bash` for an agent that only looks: a command runs only where the parse
/// proves every segment changes nothing (`safe_command.dart`), and anything
/// else is refused as the call's result. The refusal is the tool's, after the
/// one parse and ahead of the gate, so no mode and no rule can let a write through — a sub-agent
/// runs under `never`, and its prompt asking it not to write is all that
/// would stand in the way otherwise.
class ReadOnlyBashTool extends BashTool {
  ReadOnlyBashTool(super.offer);

  @override
  String get id => "$bashToolName(readonly)";

  @override
  bool get onByDefault => false;

  @override
  String get fragment => "`bash` to run a command that only reads";

  /// Nothing this runs writes or fetches: asking for more would only put a
  /// banner in front of the user.
  @override
  List<SandboxExit> get exits => const [];

  @override
  String get description =>
      "${super.description} Read-only: only commands "
      "that change nothing run — reading, listing and searching (ls, find, "
      "grep, rg, cat, head, git log, git diff and the like). A command that "
      "writes a file, installs, fetches or cannot be checked is refused.";

  @override
  String? refusalOf(ShellCommandAnalysis analysis) {
    final segments = analysis.modelableSegments;
    if (segments == null) {
      return "Not run: this shell is read-only and this command cannot be "
          "checked. Write it as plain commands, without substitutions or "
          "expansions.";
    }
    for (final segment in segments) {
      if (!readsOnly(segment)) {
        return "Not run: this shell is read-only, and `$segment` is not a "
            "command that only reads.";
      }
    }
    return null;
  }
}
