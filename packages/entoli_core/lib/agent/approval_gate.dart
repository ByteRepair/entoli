import "dart:async";

import "../model/agent_backend.dart";
import "../model/file_tools.dart";
import "../model/models.dart";
import "../model/permission.dart";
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
/// approval mode — the banner, the classifier, or nothing. One per turn,
/// holding what is the turn's: the policy as this call reads it, the
/// directories granted mid-turn, and auto mode's circuit breaker. See
/// "Approvals" in AGENTS.md.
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

  /// Circuit breaker for auto mode: too many escalations means the classifier
  /// is not confident enough to be useful, so the turn falls back to asking.
  int _consecutiveAsks = 0;
  int _totalAsks = 0;
  bool _autoPaused = false;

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

  /// Run [run] gated by the rules, then the mode, into [outcome]. Rules are
  /// the standing decision, so they are consulted first in every mode: an
  /// allow runs, a deny refuses without running or asking, an ask escalates —
  /// and no match falls through to what the mode answers.
  ///
  /// What a rule is matched against is the caller's to say: [ruleSubject] —
  /// the path for a file tool, the URL for a fetch, null where the rules
  /// match the tool alone — or [analysis] for a command, judged segment by
  /// segment, so an allow that covers the head but not the tail escalates
  /// the whole. The rule's reach stops where the parse's does: a command
  /// with findings, where a sandbox would confine it, is judged whole even
  /// under an allow rule — the banner in `ask`, the classifier in `auto` —
  /// and refused in `never` mode, where nobody is there to judge it.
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
    bool unsandboxed = false,
  }) async* {
    final policy = await permissions();
    final rules = policy.permissions;
    final turnMode = approveMode ?? policy.approveMode;
    final verdict = rulesDecideTraced(
      rules,
      toolName,
      path: ruleSubject,
      url: ruleSubject,
      segments: analysis?.modelableSegments,
    );
    if (verdict?.decision == PermissionDecision.deny) {
      outcome.decision = (
        source: PermissionSource.rule,
        tiers: verdict!.tiers,
        decided: PermissionDecision.deny,
      );
      outcome.result = const ShellResult.failed(_deniedByRule);
      return;
    }
    final callMode = mode ?? turnMode;
    // What the sandbox would let this command write, for the classifier to
    // weigh: a write there is one the sandbox holds, however it is asked.
    final sandbox = analysis == null ? null : await confinementOf(analysis);
    final sandboxWrites = sandbox?.writes.skip(1).toList();
    // A command the parse has findings on, where a sandbox would hold the
    // run to them: decided here, once, for every rule and mode short of a
    // deny. An allow rule is a standing decision only for commands the parse
    // can vouch for; past that the command is judged whole — by the banner
    // in ask, by the classifier in auto — and refused in never, where nothing
    // is there to judge it. Without a sandbox the parse has nothing to hold
    // the run to, and the mode decides as for any command.
    if (analysis?.escalationNote case final note?
        when !unsandboxed && sandbox != null) {
      switch (callMode) {
        case ApproveMode.never:
          outcome.result = ShellResult.failed(note);
        case ApproveMode.ask:
          yield* _ask(call, toolName, run, outcome, argumentsText);
        case ApproveMode.auto:
          yield* _judgeWhole(
            call,
            toolName,
            run,
            outcome,
            argumentsText,
            analysis!,
            rules,
            sandboxWrites,
          );
      }
      return;
    }
    // Allowing a command is not allowing it out of the sandbox.
    if (verdict?.decision == PermissionDecision.allow && !unsandboxed) {
      outcome.decision = (
        source: PermissionSource.rule,
        tiers: verdict!.tiers,
        decided: PermissionDecision.allow,
      );
      outcome.result = await run();
      return;
    }
    // Where the rules left the command uncovered, the deterministic tiers
    // answer before any mode does: a segment the parse proves
    // non-modifying, or a fetch the network rules allow — every segment
    // covered, or none is. An "always show me" ask rule on any segment
    // outranks the tier that would cover it, the banner being what the user
    // asked for there.
    if (verdict == null && analysis != null && !unsandboxed) {
      final tiered = _deterministicVerdict(analysis, rules);
      if (tiered != null) {
        outcome.decision = tiered;
        outcome.result = tiered.decided == PermissionDecision.allow
            ? await run()
            : const ShellResult.failed(_deniedByRule);
        return;
      }
    }
    switch (callMode) {
      case ApproveMode.ask:
        yield* _ask(
          call,
          toolName,
          run,
          outcome,
          argumentsText,
          unsandboxed: unsandboxed,
        );
      case ApproveMode.auto:
        yield* _classify(
          call,
          toolName,
          run,
          outcome,
          argumentsText,
          unsandboxed: unsandboxed,
          sandboxWrites: sandboxWrites,
        );
      case ApproveMode.never when unsandboxed:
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
    bool unsandboxed = false,
  }) async* {
    final approval = ToolApproval(
      id: call.id,
      toolName: toolName,
      argumentsJson: call.argumentsJson,
      argumentsText: argumentsText,
      unsandboxed: unsandboxed,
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

  /// A command [analysis] has findings on, in auto mode: judged whole by the
  /// classifier, told what the parse found, where the rules allow that. A
  /// deny rule that could match a part the parse cannot read keeps the
  /// refusal, and an ask rule there keeps the banner — the rules are the
  /// user's, and a model's reading of text they never saw does not stand in
  /// for them. A classifier deny answers with the parse's split advice and
  /// what the classifier said, so the model can rewrite rather than retry.
  Stream<AgentEvent> _judgeWhole(
    LlmToolCall call,
    String toolName,
    Future<ShellResult> Function() run,
    GateOutcome outcome,
    String? argumentsText,
    ShellCommandAnalysis analysis,
    List<PermissionRule> rules,
    List<String>? sandboxWrites,
  ) async* {
    final segments = analysis.modelableSegments;
    if (rulesBlindTo(rules, segments, PermissionDecision.deny)) {
      outcome.result = ShellResult.failed(
        analysis.escalationNoteBecause(_blindDenyRule)!,
      );
      return;
    }
    if (rulesBlindTo(rules, segments, PermissionDecision.ask)) {
      yield* _ask(call, toolName, run, outcome, argumentsText);
      return;
    }
    yield* _classify(
      call,
      toolName,
      run,
      outcome,
      argumentsText,
      findings: [...analysis.unmodelableReasons, ...analysis.escalationReasons],
      refusal: analysis.escalationNoteBecause(_classifierDenied),
      sandboxWrites: sandboxWrites,
    );
  }

  /// Classify the call, then allow (run), deny (refuse), or ask (escalate to
  /// the banner). [findings] are what the command parse could not answer for,
  /// handed to the classifier beside the call. [refusal] is what a deny
  /// answers with, where the caller has something better to say than that
  /// the call was dangerous.
  Stream<AgentEvent> _classify(
    LlmToolCall call,
    String toolName,
    Future<ShellResult> Function() run,
    GateOutcome outcome,
    String? argumentsText, {
    bool unsandboxed = false,
    List<String> findings = const [],
    String? refusal,
    List<String>? sandboxWrites,
  }) async* {
    final policy = await permissions();
    final judge = _judgeFor(policy);
    if (_autoPaused) {
      yield* _ask(
        call,
        toolName,
        run,
        outcome,
        argumentsText,
        unsandboxed: unsandboxed,
      );
      return;
    }

    // NoClassifier reads none of it.
    final asked = judge == null ? null : await request?.call(call.id);
    // Raced with a stop: a turn outliving its abort ran on into the next
    // turn, clearing its banner and rewriting the session under it.
    final decision = await Future.any([
      (judge ?? const NoClassifier()).classify(
        toolName,
        call.argumentsJson,
        workspace: workspace,
        alsoWritable: sandboxWrites ?? _alsoGranted(policy),
        findings: findings,
        request: asked,
      ),
      stopped.then((_) => ClassifierVerdict.ask),
    ]);
    if (cancelled()) {
      outcome.result = const ShellResult.failed(notExecuted);
      return;
    }

    if (decision != ClassifierVerdict.ask) {
      _consecutiveAsks = 0;
      outcome.decision = (
        source: PermissionSource.classifier,
        tiers: const [],
        decided: decision.decision,
      );
    }
    switch (decision) {
      case ClassifierVerdict.allow:
        outcome.result = await run();
      case ClassifierVerdict.sandbox when unsandboxed:
        outcome.result = const ShellResult.failed(_stayInSandbox);
      case ClassifierVerdict.deny || ClassifierVerdict.sandbox:
        outcome.result = ShellResult.failed(
          refusal ??
              "Denied by auto mode as dangerous. Do not retry this command; "
                  "tell the user what you were trying to do and let them "
                  "decide.",
        );
      case ClassifierVerdict.ask:
        _consecutiveAsks++;
        _totalAsks++;
        if (_consecutiveAsks >= 3 || _totalAsks >= 20) {
          _autoPaused = true;
          yield InfoEvent(
            "Auto mode paused: too many uncertain commands. "
            "Asking for every command for the rest of this turn.",
          );
        }
        yield* _ask(
          call,
          toolName,
          run,
          outcome,
          argumentsText,
          unsandboxed: unsandboxed,
        );
    }
  }

  /// A newly picked model closes the breaker, so it is asked even after
  /// auto mode paused.
  PermissionClassifier? _judgeFor(StandingPermissions policy) {
    if (policy.classifier != _model) {
      _model = policy.classifier;
      _judge = classifierFor?.call(policy.classifier);
      if (_judge != null) {
        _consecutiveAsks = 0;
        _autoPaused = false;
      }
    }
    return _judge;
  }

  static const _deniedByUser =
      "The user denied this command. Ask them what "
      "to do instead, or try something else.";

  /// What the classifier's sandbox verdict says: it judged the sandbox can
  /// run the call, and the rerun is judged as any command.
  static const _stayInSandbox =
      "Auto mode refused to run this outside the sandbox: it judged the "
      "sandbox can run it. Run it again without `unsandboxed`. If the sandbox "
      "then refuses a write, ask to leave it again.";

  static const _unsandboxedRefused =
      "Running this outside the sandbox needs "
      "the user's approval, and nobody is here to give it. Do it inside the "
      "workspaces, or tell the user what needs to run unsandboxed.";

  static const _blindDenyRule =
      "A deny rule the user set could match a part of it the parse cannot "
      "read, so it was not judged whole: the rules are the user's, and only a "
      "command whose every segment they can read is decided past them.";

  static const _classifierDenied =
      "Auto mode's classifier read the whole command and judged it "
      "dangerous. If what it does is ordinary, rewritten as below each step "
      "is judged on its own; if it is what the classifier feared, do not "
      "retry it — tell the user what you were trying to do.";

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
