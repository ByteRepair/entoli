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

/// How one gated call came out, filled in by the gate for the call that made
/// it: what ran or refused it ([result]) and what decided ([decision]). A
/// value the caller holds rather than state on the gate, so nothing of one
/// call can be read as another's.
class GateOutcome {
  ShellResult? result;
  Decision? decision;

  /// The outcome as [call]'s result.
  ToolResult resultOf(LlmToolCall call) =>
      toolRan(call, result!, decision: decision);
}

/// What stands between a call and its run: the standing rules, then the
/// sandbox where one holds the call, then the approval mode — the banner, the
/// classifier, or nothing. One per turn,
/// holding what is the turn's: the policy as this call reads it and the
/// directories granted mid-turn. See "Approvals" in AGENTS.md.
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

  /// What the permission pages set, read afresh at every gated call: a rule
  /// saved while the turn runs — a banner's "always" included — covers the
  /// next call.
  final PolicyReader policy;

  /// How a call the rules leave uncovered is decided, where the turn keeps
  /// one of its own; null reads the chat's from [policy].
  final ApproveMode? approveMode;

  /// Builds the judge for [ApproveMode.auto] from the model the policy names
  /// at each call, so one picked mid-turn judges the next. Null, or a model
  /// that answers nothing, asks for every call.
  final PermissionClassifier? Function(ModelChoice model)? classifierFor;
  ModelChoice? _model;
  PermissionClassifier? _judge;

  /// Raises the banner and waits for the answer.
  final Future<ApprovalResponse> Function(ToolApproval approval) approve;

  final String workspace;
  final String projectWorkspace;
  final Shell shell;

  /// A file-tool path as the turn resolves one, for the `~` in a rule.
  final String Function(String path) resolvePath;

  /// Whether the turn was stopped, and the moment it was.
  final bool Function() cancelled;
  final Future<void> stopped;

  /// The sandbox helper a test hands in, where the shell is a fake with no
  /// driver behind it; the shell's own wins where both exist.
  final SandboxHelper? sandboxHelper;

  /// What the user asked the turn for, read at each classifier call — every
  /// one, so the judge has one set of inputs whatever brought the call to
  /// it — given the id of the call being judged, so the calls before it can
  /// be told. Null where the turn keeps nothing to say.
  final Future<ClassifierRequest?> Function(String callId)? request;

  Future<StandingPermissions>? _callPolicy;

  /// Directories an `add_directory` banner agreed to, for the rest of this
  /// turn — the tier's copy of an "always" is read too, and a mirrored
  /// chat's plain Allow writes none.
  final Set<String> _runtimeDirs = {};

  /// [policy] as this call reads it: once per tool call, so the gate and the
  /// run it decides see one answer; `~` read the way a file-tool path is, so
  /// a rule is in the same words as the call it is matched against, guest or
  /// host; and this turn's own grants beside the writable ones.
  Future<StandingPermissions> permissions() => _callPolicy ??= _read();

  /// A new call: the policy is read again when it is next asked for.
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

  /// Grants [dirs] for the rest of this turn.
  void grant(Iterable<String> dirs) {
    _runtimeDirs.addAll(dirs);
    _callPolicy = null;
    _confinement = null;
  }

  /// The confinement a command runs under, from the shell's driver. Only
  /// ever offered where the machine itself is the driver — a guest's rootfs
  /// is already the boundary, and Android's per-app sandbox is the OS's.
  SandboxHelper? get helper => sandboxHelper ?? shell.driverSandboxHelper;

  /// What the grants open, from the shell: only the machine knows its
  /// folders.
  SandboxFolders? get _folders => shell.sandboxFolders;

  /// The toolchain caches and homes, looked up once per turn rather than per
  /// command: a folder made since the last turn is in the next one's grant.
  late final List<String> _toolchainCaches =
      _folders?.toolchainCaches() ?? const [];
  late final List<String> _toolchainHomes =
      _folders?.toolchainHomes() ?? const [];

  /// Whether a command runs confined under [permissions]: the switch on and
  /// a helper to enforce it. What the turn's context reads before it names
  /// the folders the sandbox grants, so it never names any it does not.
  bool confines(StandingPermissions permissions) =>
      permissions.sandboxed && helper != null;

  /// The sandbox a command runs in under [permissions]: the chat's workspace,
  /// its tmp, the project's workspace beside it — where work another
  /// conversation should find goes — the granted directories, and the
  /// [SandboxGrant]s the user left on. [dirs] are where the command works,
  /// for the git grant.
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

  /// What [permissions] grant beside the chat's workspace: the project's
  /// workspace and the writable folders.
  List<String> _alsoGranted(StandingPermissions permissions) => [
    if (projectWorkspace != workspace) projectWorkspace,
    ...permissions.writableDirs,
  ];

  /// The sandbox [analysis]'s command runs under once the rules have their
  /// word on it — none where a no-sandbox rule covers every segment that
  /// could write, the rules' own folders added where they match. One answer
  /// for the gate asking whether leaving it is being asked for, and the run.
  /// Worked out once per call: the gate and the run ask about the same
  /// analysis, from the same place.
  ///
  /// [standing] is where the command starts, where the caller has worked it
  /// out already; the shell is asked otherwise.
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
    return ruled.writes.isEmpty
        ? sandbox
        : sandbox.copyWith(
            extraWrites: [...sandbox.extraWrites, ...ruled.writes],
          );
  }

  /// Run [run] gated by the rules, then the sandbox, then the mode, into
  /// [outcome]. Rules are the standing decision, so they are consulted first
  /// in every mode: an allow runs, a deny refuses without running or asking,
  /// an ask raises the banner. With no match, a command its sandbox holds
  /// runs, whatever it says: what it could do wrong, the system refuses. Only
  /// the rest is the mode's — a command asking for an [exit], one with no
  /// sandbox, another tool — but for `ask`, which is asked for everything.
  ///
  /// What a rule is matched against is the caller's to say: [ruleSubject] —
  /// the path for a file tool, the URL for a fetch, null where the rules
  /// match the tool alone — or [analysis] for a command, judged segment by
  /// segment, so an allow that covers the head but not the tail escalates
  /// the whole.
  ///
  /// [argumentsText] is what the banner shows, worded where the call is in
  /// hand rather than parsed back out of the JSON by whoever draws it. [mode]
  /// stands in for the turn's own, as the browser's does.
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
    final ruled = rulesDecideTraced(
      rules,
      toolName,
      path: ruleSubject,
      url: ruleSubject,
      segments: segments,
    );
    // Whether a sandbox holds the command: its own, or the OS's on the app.
    final held = sandbox != null || (analysis != null && shell.heldByOs);
    // No mode judges a held command, so a rule that could match a part it
    // cannot read has to stand here.
    bool hides(PermissionDecision decision) =>
        held && rulesMayMatch(rules, segments, decision);

    final verdict = switch (ruled?.decision) {
      // Allowing a command is not allowing it out of the sandbox.
      PermissionDecision.allow when exit == SandboxExit.unsandboxed => null,
      null when exit != SandboxExit.unsandboxed && analysis != null =>
        _deterministicVerdict(analysis, rules),
      null => null,
      final decided => (
        source: PermissionSource.rule,
        tiers: ruled!.tiers,
        decided: decided,
      ),
    };

    if (verdict?.decided == PermissionDecision.deny) {
      outcome.decision = verdict;
      outcome.result = const ShellResult.failed(_deniedByRule);
      return;
    }
    if (hides(PermissionDecision.deny)) {
      outcome.result = const ShellResult.failed(_hiddenFromDenyRule);
      return;
    }
    if (verdict?.decided == PermissionDecision.ask ||
        hides(PermissionDecision.ask)) {
      yield* _ask(call, toolName, run, outcome, argumentsText, exit: exit);
      return;
    }
    if (verdict != null) {
      outcome.decision = verdict;
      outcome.result = await run();
      return;
    }

    final decidingMode = mode ?? approveMode ?? policy.approveMode;
    if (held && exit == null && decidingMode == ApproveMode.auto) {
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
        yield* _ask(call, toolName, run, outcome, argumentsText, exit: exit);
      case ApproveMode.auto:
        yield* _classify(
          call,
          toolName,
          run,
          outcome,
          argumentsText,
          exit: exit,
          alsoWritable:
              sandbox?.writes.skip(1).toList() ?? _alsoGranted(policy),
        );
      case ApproveMode.never when exit == SandboxExit.unsandboxed:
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
  /// workspaces (or [granted]) hold runs straight, one past them goes through
  /// [decide], with [ruleSubject] as it takes one.
  ///
  /// A throw inside [run] is the tool failing, not the turn: it is answered
  /// as a failed result the model reads — a decode failure on a binary file
  /// used to end the turn.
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

  /// Answer what [run] throws as a failed result, so an unexpected failure —
  /// a decode, a full disk, a write that could not land — is one the model
  /// reads and works around rather than one that ends the turn.
  static Future<ShellResult> _guarded(
    Future<ShellResult> Function() run,
  ) async {
    try {
      return await run();
    } catch (e) {
      return ShellResult.failed("$e");
    }
  }

  /// Emit the approval banner, wait for the user, and run [run] if allowed.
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

  /// Classify the call, then allow (run), deny (refuse), or ask (escalate to
  /// the banner).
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

  /// What the classifier's sandbox verdict says: it judged the call does not
  /// need [exit].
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

  /// The deterministic command tiers the rules leave standing: every segment
  /// covered by a rule allow, proven non-modifying by its own text, or
  /// allowed by the network rules as a fetch. Null where any segment is
  /// uncovered, and where an ask rule wanted to see any of it — the mode's own
  /// path decides those, every time. A deny from the network rules is
  /// returned as one, refusal being what the rule said.
  Decision? _deterministicVerdict(
    ShellCommandAnalysis analysis,
    List<PermissionRule> rules,
  ) {
    final segments = analysis.modelableSegments;
    if (segments == null || segments.isEmpty) return null;
    final tiers = <PermissionTier>{};
    var ruled = false;
    for (final segment in segments) {
      final profile = profileSegment(segment);
      if (!profile.modelable) return null;
      final verdict = segmentVerdict(rules, segment);
      switch (verdict?.decision) {
        case PermissionDecision.deny:
          return (
            source: PermissionSource.rule,
            tiers: verdict!.tiers.toList(),
            decided: PermissionDecision.deny,
          );
        case PermissionDecision.ask:
          return null;
        case PermissionDecision.allow:
          tiers.addAll(verdict!.tiers);
          ruled = true;
          continue;
        case null:
          break;
      }
      switch (profile.reach) {
        case SegmentReach.nonModifying:
          continue;
        case SegmentReach.network:
          // The same consult a `webfetch` call takes — one standing answer
          // covers the tool and the fetcher commands alike — with the
          // segment's host as the subject. A fetch whose host no rule speaks
          // for is uncovered, wherever the mode asks about it next.
          final network = rulesDecideTraced(
            rules,
            webfetchToolName,
            url: profile.url,
          );
          switch (network?.decision) {
            case PermissionDecision.deny:
              return (
                source: PermissionSource.rule,
                tiers: network!.tiers.toList(),
                decided: PermissionDecision.deny,
              );
            case PermissionDecision.allow:
              tiers.addAll(network!.tiers);
              ruled = true;
              continue;
            case PermissionDecision.ask:
            case null:
              return null;
          }
        case SegmentReach.other:
          return null;
      }
    }
    return (
      source: ruled ? PermissionSource.rule : PermissionSource.parse,
      tiers: ruled ? tiers.toList() : const <PermissionTier>[],
      decided: PermissionDecision.allow,
    );
  }
}
