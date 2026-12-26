import "dart:async";

import "../model/agent_backend.dart";
import "../model/file_tools.dart";
import "../model/models.dart";
import "../model/permission.dart";
import "../model/sandbox_exit.dart";
import "../model/sandbox_grant.dart";
import "../model/safe_command.dart" show SegmentReach, profileSegment;
import "../model/shell.dart";
import "../model/shell_command_analysis.dart";
import "../model/web_search.dart" show webfetchToolName;
import "llm/llm_client.dart";
import "templates.dart" show notExecuted;
import "tool_outcome.dart";

/// How one gated call came out, held by the caller rather than on the gate so
/// nothing of one call can be read as another's.
class GateOutcome {
  ShellResult? result;
  Decision? decision;

  ToolResult resultOf(LlmToolCall call) =>
      toolRan(call, result!, decision: decision);
}

/// What stands between a call and its run: the standing rules, then the
/// sandbox, then the approval mode — one per turn. See "Approvals" in
/// AGENTS.md.
class ApprovalGate {
  ApprovalGate({
    required this.policy,
    this.approveMode,
    this.classifierFor,
    required this.approve,
    required this.workspace,
    required this.projectWorkspace,
    required this.shell,
    required this.resolvePath,
    required this.cancelled,
    required this.stopped,
    this.sandboxHelper,
    this.request,
  });

  /// What the permission pages set, read afresh at every gated call so a rule
  /// saved while the turn runs covers the next call.
  final PolicyReader policy;

  /// How a call the rules leave uncovered is decided; null reads the chat's
  /// from [policy].
  final ApproveMode? approveMode;

  /// Builds the judge for [ApproveMode.auto] from the model the policy names at
  /// each call, so one picked mid-turn judges the next; null asks every call.
  final PermissionClassifier? Function(ModelChoice model)? classifierFor;
  ModelChoice? _model;
  PermissionClassifier? _judge;

  final Future<ApprovalResponse> Function(ToolApproval approval) approve;

  final String workspace;
  final String projectWorkspace;
  final Shell shell;

  /// A file-tool path as the turn resolves one, for the `~` in a rule.
  final String Function(String path) resolvePath;

  final bool Function() cancelled;
  final Future<void> stopped;

  /// A test's sandbox helper, where the shell is a fake with no driver; the
  /// shell's own wins where both exist.
  final SandboxHelper? sandboxHelper;

  /// What the user asked the turn for, read at each classifier call with the
  /// id of the call being judged; null where the turn keeps nothing to say.
  final Future<ClassifierRequest?> Function(String callId)? request;

  Future<StandingPermissions>? _callPolicy;

  /// Directories an `add_directory` banner agreed to, for this turn: a mirrored
  /// chat's plain Allow writes none.
  final Set<String> _runtimeDirs = {};

  /// [policy] as this call reads it, once per call so the gate and the run it
  /// decides see one answer, with `~` resolved as a file-tool path.
  Future<StandingPermissions> permissions() => _callPolicy ??= _read();

  void nextCall() {
    _callPolicy = null;
    _confinement = null;
  }

  Future<StandingPermissions> _read() async {
    final read = await policy();
    return read.copyWith(
      permissions: [
        for (final rule in read.permissions) rule.withPaths(_tilde),
      ],
      writableDirs: [
        for (final dir in read.writableDirs) _tilde(dir),
        ..._runtimeDirs,
      ],
    );
  }

  String _tilde(String path) =>
      isTildePath(path) || isWorkspaceVariablePath(path)
      ? resolvePath(path)
      : path;

  void grant(Iterable<String> dirs) {
    _runtimeDirs.addAll(dirs);
    _callPolicy = null;
    _confinement = null;
  }

  /// The confinement a command runs under: only offered where the machine is
  /// the driver, a guest's rootfs or Android's sandbox already being the
  /// boundary.
  SandboxHelper? get helper => sandboxHelper ?? shell.driverSandboxHelper;

  SandboxFolders? get _folders => shell.sandboxFolders;

  /// The toolchain caches and homes, looked up once per turn, so a folder made
  /// since is in the next turn's grant.
  late final List<String> _toolchainCaches =
      _folders?.toolchainCaches() ?? const [];
  late final List<String> _toolchainHomes =
      _folders?.toolchainHomes() ?? const [];

  /// Whether a command runs confined under [permissions]: the switch on and a
  /// helper to enforce it.
  bool confines(StandingPermissions permissions) =>
      permissions.sandboxed && helper != null;

  /// The sandbox a command runs in under [permissions]; [dirs] are where the
  /// command works, for the git grant.
  CommandSandbox? _sandboxFor(
    StandingPermissions permissions,
    List<String> systemTemps, {
    List<String> dirs = const [],
  }) {
    if (!confines(permissions)) return null;
    final granted = [workspace, ..._alsoGranted(permissions)];
    bool on(SandboxGrant grant) => permissions.grants.contains(grant);
    return CommandSandbox(
      workspace: workspace,
      tmp: shell.tmpDirFor(workspace),
      home: shell.machineHome,
      extraWrites: [
        ...granted.skip(1),
        // Denied, each sent ordinary work out of the sandbox altogether.
        if (on(SandboxGrant.caches)) ..._toolchainCaches,
        if (on(SandboxGrant.toolchains)) ..._toolchainHomes,
        if (on(SandboxGrant.systemTemps)) ...systemTemps,
        if (on(SandboxGrant.git)) ...?_folders?.gitDirs(dirs, granted),
      ],
    );
  }

  List<String> _alsoGranted(StandingPermissions permissions) => [
    if (projectWorkspace != workspace) projectWorkspace,
    ...permissions.writableDirs,
  ];

  /// The sandbox [analysis]'s command runs under once the rules have their
  /// word: none where a no-sandbox rule covers every segment that could write,
  /// and the rules' own folders added where they match. Worked out once per
  /// call, so the gate and the run see the same answer. [standing] is where
  /// the command starts, where the caller has worked it out already; the shell
  /// is asked otherwise.
  Future<CommandSandbox?> confinementOf(
    ShellCommandAnalysis analysis, {
    String? standing,
  }) {
    final held = _confinement;
    if (held != null && identical(held.$1, analysis)) return held.$2;
    final confined = _confine(analysis, standing);
    _confinement = (analysis, confined);
    return confined;
  }

  (ShellCommandAnalysis, Future<CommandSandbox?>)? _confinement;

  Future<CommandSandbox?> _confine(
    ShellCommandAnalysis analysis,
    String? standing,
  ) async {
    // Started before the policy read rather than after it: the first
    // command of a process pays one `getconf`, and it overlaps the read.
    final temps = _folders?.systemTemps() ?? Future.value(const <String>[]);
    final permissions = await this.permissions();
    final sandbox = _sandboxFor(
      permissions,
      await temps,
      dirs: commandDirs(
        analysis.modelableSegments,
        standing ?? shell.standingIn(workspace) ?? workspace,
        _tilde,
      ),
    );
    if (sandbox == null) return null;
    final ruled = rulesSandbox(
      permissions.permissions,
      analysis.modelableSegments ?? const [],
    );
    if (ruled.unconfined) return null;
    final granted = ruled.network
        ? SandboxExit.network.from(sandbox)!
        : sandbox;
    return ruled.writes.isEmpty
        ? granted
        : granted.copyWith(
            extraWrites: [...granted.extraWrites, ...ruled.writes],
          );
  }

  /// Run [run] gated by the rules, then the sandbox, then the mode, into
  /// [outcome]; the rules match [ruleSubject] or [analysis] segment by
  /// segment, so an allow covering the head but not the tail escalates the
  /// whole.
  Stream<AgentEvent> decide(
    LlmToolCall call,
    String toolName,
    Future<ShellResult> Function() run,
    GateOutcome outcome, {
    String? argumentsText,
    String? ruleSubject,
    ShellCommandAnalysis? analysis,
    ApproveMode? mode,
    SandboxExit? exit,
  }) async* {
    final policy = await permissions();
    final rules = policy.permissions;
    final sandbox = analysis == null ? null : await confinementOf(analysis);
    final segments = analysis?.modelableSegments;
    final requestedExit = exit;
    // A rule's network grant already gives a network request what it asks for;
    // it stays on the banner when one is shown.
    final coveredExit =
        requestedExit == SandboxExit.network && sandbox?.network == true
        ? null
        : requestedExit;
    final ruled = rulesDecideTraced(
      rules,
      toolName,
      path: ruleSubject,
      url: ruleSubject,
      segments: segments,
    );
    final verdict = switch (ruled?.decision) {
      // Allowing a command is not allowing it out of the sandbox.
      PermissionDecision.allow when coveredExit == SandboxExit.unsandboxed =>
        null,
      null when coveredExit != SandboxExit.unsandboxed && analysis != null =>
        _deterministicVerdict(analysis, rules),
      null => null,
      final decided => (
        source: PermissionSource.rule,
        tiers: ruled!.tiers,
        decided: decided,
      ),
    };

    // Whether a sandbox holds the command: its own, or the OS's on the app.
    final held = sandbox != null || (analysis != null && shell.heldByOs);
    // The OS's holds nothing back from the network.
    final online = sandbox == null || coveredExit != null || sandbox.network;
    // No mode judges a held command, so a rule that could match a part it
    // cannot read has to stand here.
    bool hides(PermissionDecision decision) =>
        held &&
        (rulesMayMatch(rules, segments, decision) ||
            (online &&
                verdict == null &&
                fetchRulesMayMatch(rules, segments, decision)));

    if (verdict?.decided == PermissionDecision.deny) {
      outcome.decision = verdict;
      outcome.result = const ShellResult.failed(_deniedByRule);
      return;
    }
    if (hides(PermissionDecision.deny)) {
      outcome.result = const ShellResult.failed(_hiddenFromDenyRule);
      return;
    }
    final decidingMode = mode ?? approveMode ?? policy.approveMode;
    // In `never` there may be nobody to answer, and the turn would wait.
    if (decidingMode != ApproveMode.never &&
        (verdict?.decided == PermissionDecision.ask ||
            hides(PermissionDecision.ask))) {
      yield* _ask(
        call,
        toolName,
        run,
        outcome,
        argumentsText,
        exit: requestedExit,
      );
      return;
    }
    if (verdict?.decided == PermissionDecision.allow) {
      outcome.decision = verdict;
      outcome.result = await run();
      return;
    }

    if (held && coveredExit == null && decidingMode == ApproveMode.auto) {
      outcome.decision = (
        source: PermissionSource.sandbox,
        tiers: const [],
        decided: PermissionDecision.allow,
      );
      outcome.result = await run();
      return;
    }
    switch (decidingMode) {
      case ApproveMode.ask:
        yield* _ask(
          call,
          toolName,
          run,
          outcome,
          argumentsText,
          exit: requestedExit,
        );
      case ApproveMode.auto:
        yield* _classify(
          call,
          toolName,
          run,
          outcome,
          argumentsText,
          exit: coveredExit,
          alsoWritable:
              sandbox?.writes.skip(1).toList() ?? _alsoGranted(policy),
        );
      case ApproveMode.never when coveredExit == SandboxExit.unsandboxed:
        // Nobody to ask, and the sandbox is the one guard an unwatched turn
        // has: only a rule takes it away.
        outcome.result = const ShellResult.failed(_unsandboxedRefused);
      case ApproveMode.never:
        outcome.decision = (
          source: PermissionSource.mode,
          tiers: const [],
          decided: PermissionDecision.allow,
        );
        outcome.result = await run();
    }
  }

  /// Run [run] behind the workspace gate, into [outcome]: a [path] the
  /// workspaces (or [granted]) hold runs straight, and one past them goes
  /// through [decide].
  Stream<AgentEvent> path(
    LlmToolCall call,
    String path,
    String toolName,
    Future<ShellResult> Function() run,
    GateOutcome outcome, {
    List<String> granted = const [],
    String? ruleSubject,
  }) async* {
    if (outsideWorkspaces(
      path,
      workspace,
      projectWorkspace,
      granted: granted,
    )) {
      yield* decide(
        call,
        toolName,
        () => _guarded(run),
        outcome,
        argumentsText: path,
        ruleSubject: ruleSubject,
      );
    } else {
      outcome.result = await _guarded(run);
    }
  }

  /// Answer what [run] throws as a failed result the model reads and works
  /// around, not one that ends the turn.
  static Future<ShellResult> _guarded(
    Future<ShellResult> Function() run,
  ) async {
    try {
      return await run();
    } catch (e) {
      return ShellResult.failed("$e");
    }
  }

  Stream<AgentEvent> _ask(
    LlmToolCall call,
    String toolName,
    Future<ShellResult> Function() run,
    GateOutcome outcome,
    String? argumentsText, {
    SandboxExit? exit,
  }) async* {
    final approval = ToolApproval(
      id: call.id,
      toolName: toolName,
      argumentsJson: call.argumentsJson,
      argumentsText: argumentsText,
      unsandboxed: exit == SandboxExit.unsandboxed,
      network: exit == SandboxExit.network,
    );
    yield ApprovalRequestEvent(approval);
    // An "always" answer's rule is written by the repository before the
    // answer arrives, and the next call's policy read finds it.
    final answer = await approve(approval);
    final allowed = answer.isAllow;
    outcome.decision = (
      source: PermissionSource.human,
      tiers: [
        switch (answer) {
          ApprovalResponse.alwaysAllowChat => PermissionTier.chat,
          ApprovalResponse.alwaysAllowProject => PermissionTier.project,
          _ => PermissionTier.once,
        },
      ],
      decided: allowed ? PermissionDecision.allow : PermissionDecision.deny,
    );
    outcome.result = allowed
        ? await run()
        : const ShellResult.failed(_deniedByUser);
  }

  Stream<AgentEvent> _classify(
    LlmToolCall call,
    String toolName,
    Future<ShellResult> Function() run,
    GateOutcome outcome,
    String? argumentsText, {
    required SandboxExit? exit,
    required List<String> alsoWritable,
  }) async* {
    final policy = await permissions();
    final judge = _judgeFor(policy);
    // NoClassifier reads none of it.
    final asked = judge == null ? null : await request?.call(call.id);
    // Raced with a stop: a turn outliving its abort ran on into the next
    // turn, clearing its banner and rewriting the session under it.
    final decision = await Future.any([
      (judge ?? const NoClassifier()).classify(
        toolName,
        call.argumentsJson,
        workspace: workspace,
        alsoWritable: alsoWritable,
        exit: exit,
        request: asked,
      ),
      stopped.then((_) => ClassifierVerdict.ask),
    ]);
    if (cancelled()) {
      outcome.result = const ShellResult.failed(notExecuted);
      return;
    }

    if (decision != ClassifierVerdict.ask) {
      outcome.decision = (
        source: PermissionSource.classifier,
        tiers: const [],
        decided: decision.decision,
      );
    }
    switch (decision) {
      case ClassifierVerdict.allow:
        outcome.result = await run();
      case ClassifierVerdict.sandbox when exit != null:
        outcome.result = ShellResult.failed(_stayInSandbox(exit));
      case ClassifierVerdict.deny || ClassifierVerdict.sandbox:
        outcome.result = const ShellResult.failed(_deniedByClassifier);
      case ClassifierVerdict.ask:
        yield* _ask(call, toolName, run, outcome, argumentsText, exit: exit);
    }
  }

  PermissionClassifier? _judgeFor(StandingPermissions policy) {
    if (policy.classifier != _model) {
      _model = policy.classifier;
      _judge = classifierFor?.call(policy.classifier);
    }
    return _judge;
  }

  static const _deniedByUser =
      "The user denied this command. Ask them what "
      "to do instead, or try something else.";

  static const _deniedByClassifier =
      "Denied by auto mode as dangerous. Do not retry this command; tell the "
      "user what you were trying to do and let them decide.";

  static String _stayInSandbox(SandboxExit exit) =>
      "Auto mode refused this `${exit.name}` request: it judged the sandbox "
      "can run the command as it is. Run it again without `${exit.name}`. If "
      "the sandbox then refuses something the command needs, ask again.";

  static const _unsandboxedRefused =
      "Running this outside the sandbox needs "
      "the user's approval, and nobody is here to give it. Do it inside the "
      "workspaces, or tell the user what needs to run unsandboxed.";

  static const _hiddenFromDenyRule =
      "Not run: the user has a deny rule that could match a part of this "
      "command it cannot read. Write the command so it can: no variable or "
      "substitution in the words that say what runs, and a separate bash "
      "call for each step of a loop or a compound command.";

  static const _deniedByRule =
      "Denied by a permission rule you set. Do not "
      "retry this command; tell the user what you were trying to do and let "
      "them decide.";

  /// What stands for a command no rule covers whole, or null to leave it to
  /// the mode.
  Decision? _deterministicVerdict(
    ShellCommandAnalysis analysis,
    List<PermissionRule> rules,
  ) {
    final segments = analysis.modelableSegments;
    if (segments == null || segments.isEmpty) return null;
    final allowed = <PermissionTier>{};
    final asking = <PermissionTier>{};
    var ruled = false;
    var asked = false;
    var covered = true;
    for (final segment in segments) {
      final profile = profileSegment(segment);
      // The same consult a `webfetch` call takes, so one rule covers both.
      final verdict =
          segmentVerdict(rules, segment) ??
          rulesDecideTraced(rules, webfetchToolName, url: profile.url);
      switch (verdict?.decision) {
        case PermissionDecision.deny:
          return (
            source: PermissionSource.rule,
            tiers: verdict!.tiers,
            decided: PermissionDecision.deny,
          );
        case PermissionDecision.ask:
          asked = true;
          asking.addAll(verdict!.tiers);
        case PermissionDecision.allow:
          ruled = true;
          allowed.addAll(verdict!.tiers);
        case null:
          covered &= profile.reach == SegmentReach.nonModifying;
      }
    }
    if (asked) {
      return (
        source: PermissionSource.rule,
        tiers: asking.toList(),
        decided: PermissionDecision.ask,
      );
    }
    if (!covered) return null;
    return (
      source: ruled ? PermissionSource.rule : PermissionSource.parse,
      tiers: allowed.toList(),
      decided: PermissionDecision.allow,
    );
  }
}
