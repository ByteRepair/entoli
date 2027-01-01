import "dart:async";
import "dart:convert";
import "dart:ffi" show Abi;
import "dart:io";

import "package:http/http.dart" as http;
import "package:path/path.dart" as p;
import "package:entoli_shell/entoli_shell.dart" show CliProcess;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_client.dart" show inlineText;
import "package:entoli_core/agent/llm/providers/provider.dart";

import "../../../../core/l10n/translation.dart";
import "../../../random_token.dart";
import "../mcp_tool_bridge.dart";
import "cli.dart";

/// Grok Build CLI (`grok`) as a provider: the user's own Grok account and
/// plan answering Entoli's turns.
///
/// Headless mode takes Entoli's system prompt in place of Grok's and can leave
/// only the MCP meta-tools, so the model runs on Entoli's prompt and tools. A
/// session is one Grok session resumed across turns, with one `grok` process
/// per turn.
class GrokBuildCliProvider extends CliProvider with OfferedByName {
  const GrokBuildCliProvider([LlmProviderConfig config = preset])
    : this.over(config);

  /// With where it runs and the tool bridge given rather than real: what a
  /// test runs a session over.
  const GrokBuildCliProvider.over(
    super.config, {
    super.guest,
    this.bindBridge = McpToolBridge.bind,
  });

  /// How a session offers Entoli's tools to it.
  final BindToolBridge bindBridge;

  static const preset = LlmProviderConfig(
    name: "Grok Build CLI",
    api: LlmApi.grokCli,
    baseUrl: "",
    defaultModelId: "grok-4.7",
    defaultLightModelId: "grok-4.5",
  );

  @override
  ProviderLogo get logo => ProviderLogo.grok;

  @override
  String get defaultCommand => "grok";

  @override
  String get planName => "Grok";

  @override
  String get maker => "xAI";

  @override
  String get serviceName => "Grok";

  @override
  Phrase get connectHint => Phrase((tr) => tr.devices.signInWithYourGrok);

  @override
  String get workFolder => "grok-cli";

  /// Browser OAuth through auth.x.ai, whose callback is its own loopback server.
  @override
  List<String> get signInArguments => const ["login"];

  @override
  List<String> get signOutArguments => const ["logout"];

  @override
  Map<String, String> homeEnvironment(String home) => {"GROK_HOME": home};

  /// Unread: [signedIn] reads the folder's `auth.json`, there being no status
  /// subcommand.
  @override
  List<String> get statusArguments => const [];

  /// A host API key or another Grok's settings would answer for this entry.
  @override
  bool inherits(String name, Map<String, String> inherited) =>
      !name.startsWith("GROK_") && !name.startsWith("XAI_");

  @override
  GrokBuildCliProvider withConfig(LlmProviderConfig config) =>
      GrokBuildCliProvider.over(config, guest: guest, bindBridge: bindBridge);

  /// xAI publishes no musl build, and Android and iSH run in musl Linux.
  @override
  bool get supported => guest != null && platformOf(abi, musl: musl) != null;

  /// Where the CLI keeps this entry's sign-in: `GROK_AUTH_PATH` from the
  /// entry's own environment, else `GROK_HOME/auth.json`, else the entry's
  /// data folder.
  String get authPath {
    final env = config.env;
    final explicit = env["GROK_AUTH_PATH"]?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final home = env["GROK_HOME"]?.trim();
    return p.join(
      home == null || home.isEmpty ? dataDirectory : home,
      "auth.json",
    );
  }

  /// Grok has no auth-status subcommand (`grok models` exits 0 signed out), so
  /// the sign-in it stores is the answer. A token it can refresh is refreshed
  /// by the CLI when used; Sign out removes the file too.
  @override
  Future<bool> signedIn() async {
    try {
      final text = await File(authPath).readAsString();
      if (text.trim().isEmpty) return false;
      final json = jsonDecode(text);
      return json is Map && json.isNotEmpty;
    } on PathNotFoundException {
      return false;
    } on FormatException {
      // The parse error quotes the file's contents, which hold the token.
      logFailure("cli", "Grok Build's auth file would not parse");
      return false;
    } on FileSystemException catch (e) {
      logFailure("cli", "reading Grok Build's auth file failed", e);
      return false;
    }
  }

  @override
  Future<void> signOut() async {
    await super.signOut();
    final file = File(authPath);
    try {
      await file.delete();
    } on PathNotFoundException {
      // Already gone.
    } on FileSystemException catch (e) {
      logFailure("cli", "removing Grok Build's auth file failed", e);
    }
  }

  /// xAI's unified public feed. Its `agent-host` is the `grok` binary with its
  /// daemon embedded, which the installer links under `grok` and friends.
  static const feed = "https://x.ai/cli/unified";

  static final _version = RegExp(r"^\d+\.\d+\.\d+$");
  static final _sha256 = RegExp(r"^[0-9a-fA-F]{64}$");

  @override
  Future<CliRelease?> latestRelease(http.Client client) async {
    final platform = platformOf(abi, musl: musl);
    if (platform == null) return null;
    final windows = platform.startsWith("windows");
    final version = (await LlmProvider.getText(
      Uri.parse("$feed/${windows ? "latest-windows" : "latest"}"),
      httpClient: client,
    )).trim();
    if (!_version.hasMatch(version)) {
      throw FormatException("$feed named no version: $version");
    }
    final object = "agent-host-$version-$platform${windows ? ".exe" : ""}";
    final checksum = await LlmProvider.getText(
      Uri.parse("$feed/$object.sha256"),
      httpClient: client,
    );
    final hex = checksum.trim().split(RegExp(r"\s+")).first;
    if (!_sha256.hasMatch(hex)) {
      throw FormatException("$object.sha256 is not a SHA-256");
    }
    return CliRelease(
      files: [
        CliFile(
          name: fileOf(defaultCommand),
          url: Uri.parse("$feed/$object"),
          checksum: CliChecksum.sha256(hex),
          packing: const BareProgram(),
        ),
      ],
    );
  }

  /// The feed's name for [abi]'s build; null where it builds none, musl Linux
  /// among them.
  static String? platformOf(Abi abi, {bool musl = false}) {
    if (musl) return null;
    return switch (abi) {
      Abi.macosArm64 => "macos-aarch64",
      Abi.macosX64 => "macos-x86_64",
      Abi.linuxX64 => "linux-x86_64",
      Abi.linuxArm64 => "linux-aarch64",
      Abi.windowsX64 => "windows-x86_64",
      Abi.windowsArm64 => "windows-aarch64",
      _ => null,
    };
  }

  @override
  List<ModelInfo> get knownModels => _known;

  static final _known = [
    for (final (id, name, context) in const [
      ("grok-4.7", "Grok 4.7", 500000),
      ("grok-4.6", "Grok 4.6", 256000),
      ("grok-4.5", "Grok 4.5", 256000),
    ])
      ModelInfo(
        id: id,
        name: name,
        readsImages: false,
        reasoning: true,
        toolCall: true,
        context: context,
      ),
  ];

  @override
  Future<CliSession> start(CliSessionSpec spec) =>
      GrokCliSession.start(this, spec);
}

/// One Grok session: a UUID resumed across chat turns, with one headless
/// `grok` process per turn that stays alive across the turn's tool steps.
///
/// Headless mode takes no images and has no documented output-cap flag, so
/// image attachments go as text notes and the model writes to its own limit.
class GrokCliSession extends CliSession {
  GrokCliSession._(super.spec, this._provider, this._home)
    : _id = const Uuid().v4(),
      _tag = randomToken(6);

  final GrokBuildCliProvider _provider;

  /// The session's own `GROK_HOME`: its config and its Grok session files.
  final Directory _home;

  final String _id;

  /// What makes this session's call ids its own, as the loop keys sub-agents
  /// and jobs by a call's id.
  final String _tag;

  ToolBridge? _bridge;
  CliProcess? _process;
  StreamController<LlmChunk>? _current;
  var _alive = true;
  var _closed = false;
  var _started = false;
  var _turnOpen = false;
  var _handOutPending = false;
  var _nextCall = 0;
  Future<void>? _closing;

  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  LlmUsage? _usage;

  /// Calls the agent made that no reply has carried yet.
  final _queued = <String, HeldToolCall>{};

  /// Calls handed to the loop, by id, waiting on its results.
  final _reported = <String, HeldToolCall>{};

  /// Chunks read after calls went out, said at the head of the next reply.
  final _late = <LlmChunk>[];

  static Future<GrokCliSession> start(
    GrokBuildCliProvider provider,
    CliSessionSpec spec,
  ) async {
    provider.executable();
    final sessions = Directory(p.join(provider.workRoot.path, "sessions"));
    await sessions.create(recursive: true);
    final session = GrokCliSession._(
      spec,
      provider,
      await sessions.createTemp(),
    );
    return opened(provider, session, () async {
      final tools = spec.tools;
      final bridge = tools.isEmpty
          ? null
          : await provider.bindBridge(tools, session._held);
      session._bridge = bridge;
      if (bridge != null) await session._writeConfig(bridge);
    });
  }

  /// The provider's own config for this session, with Entoli's server at the
  /// top level where no folder trust gates it.
  Future<void> _writeConfig(ToolBridge bridge) async {
    final out = StringBuffer();
    final server = bridge.config;
    final headers = server["headers"] as Map? ?? const {};
    out.writeln("[mcp_servers.${McpToolRoutes.serverName}]");
    out.writeln("url = ${jsonEncode("${server["url"]}")}");
    if (headers.isNotEmpty) {
      final fields = [
        for (final MapEntry(:key, :value) in headers.entries)
          "${jsonEncode("$key")} = ${jsonEncode("$value")}",
      ];
      out.writeln("headers = { ${fields.join(", ")} }");
    }
    await File(p.join(_home.path, "config.toml")).writeAsString(out.toString());
  }

  /// The session's own folders and sign-in, over the provider's defaults.
  Map<String, String> _environment() => {
    ..._provider.homeEnvironment(_home.path),
    "GROK_AUTH_PATH": _provider.authPath,
    // Keeps the user's `~/.claude.json` and `.cursor/mcp.json` out of the
    // compatibility servers Grok reads.
    "HOME": _home.path,
    "USERPROFILE": _home.path,
    "GROK_DISABLE_AUTOUPDATER": "1",
  };

  @override
  bool get alive => _alive;

  @override
  bool accepts(List<LlmMessage> rest) {
    if (!_alive || _current != null || rest.isEmpty) return false;
    if (!_started) return true;
    final ids = [..._reported.keys];
    return ids.isNotEmpty ? answersAll(rest, ids) : rest.every(fromUser);
  }

  @override
  Stream<LlmChunk> exchange(List<LlmMessage> rest) {
    final out = StreamController<LlmChunk>();
    if (!accepts(rest)) {
      out
        ..addError(const LlmException("The CLI session cannot take this"))
        ..close();
      return out.stream;
    }
    _current = out;
    for (final chunk in _late) {
      out.add(chunk);
    }
    _late.clear();
    if (_reported.isNotEmpty) {
      for (final result in rest) {
        _reported.remove(result.toolCallId)?.answer(result);
      }
      _handOutSoon();
    } else {
      unawaited(_startTurn(rest));
    }
    return out.stream;
  }

  String _promptOf(List<LlmMessage> rest) {
    if (_started) {
      return [for (final message in rest) _messageText(message)].join("\n\n");
    }
    final (:history, :tail) = splitTail(rest);
    final parts = [for (final message in tail) _messageText(message)];
    return [
      if (history.isNotEmpty) transcriptOf(history),
      if (parts.isEmpty) carryOn else parts.join("\n\n"),
    ].join("\n\n");
  }

  static String _messageText(LlmMessage message) {
    final blocks = [
      for (final file in message.attachments)
        if (file.isBlock) "(attached: ${file.filename}, ${file.mimeType})",
    ];
    final text = inlineText(message);
    return [if (text.isNotEmpty) text, ...blocks].join("\n");
  }

  List<String> _arguments(String prompt, {required bool first}) => [
    "--no-auto-update",
    "--output-format",
    "streaming-json",
    "--prompt-file",
    prompt,
    // The first turn makes the session; later turns add to it.
    if (first) ...["-s", _id] else ...["-r", _id],
    if (spec.model.isNotEmpty) ...["--model", spec.model],
    if (effortOf(spec.reasoningEffort) case final effort?) ...[
      "--effort",
      effort,
    ],
    // The CLI has no file form for the system prompt; the user prompt goes by
    // file so it does not meet argv limits.
    if (spec.system.isNotEmpty) ...["--system-prompt-override", spec.system],
    // Only the MCP meta-tools stay; deny the built-ins in case a later
    // release renames them and the allowlist keeps the full set.
    "--tools",
    "search_tool,use_tool",
    for (final name in const [
      "Read",
      "Edit",
      "Write",
      "Grep",
      "Glob",
      "Bash",
      "WebFetch",
      "WebSearch",
    ]) ...["--deny", name],
    "--always-approve",
    "--no-plan",
    "--no-subagents",
    "--no-memory",
    "--disable-web-search",
  ];

  Future<void> _startTurn(List<LlmMessage> rest) async {
    try {
      // A turn's process should have gone after its end; one that lingers
      // would otherwise share this session's UUID and folder with the next.
      final previous = _process;
      _process = null;
      if (previous != null) {
        await stopProcess(previous, _provider.config.displayName);
      }
      final prompt = File(p.join(_home.path, "prompt.txt"));
      await prompt.writeAsString(_promptOf(rest));
      final arguments = _arguments(prompt.path, first: !_started);
      final process = await _provider.run(arguments, overrides: _environment());
      if (_closed) {
        await stopProcess(process, _provider.config.displayName);
        return;
      }
      _started = true;
      _process = process;
      _turnOpen = true;
      final tail = StderrTail();
      process.lines.listen(
        (line) => _line(process, line),
        onError: (Object e) => _fail(process, LlmException("$e")),
      );
      process.errors.listen(tail.add, onError: (Object _) {});
      unawaited(
        process.exitCode.then(
          (code) => Timer.run(() => _exited(process, code, tail)),
        ),
      );
    } catch (e) {
      _fail(null, e);
    }
  }

  void _line(CliProcess process, String text) {
    if (!identical(_process, process) || !_turnOpen) return;
    if (text.isEmpty) return;
    final Object? event;
    try {
      event = jsonDecode(text);
    } on FormatException {
      return;
    }
    if (event is! Map<String, dynamic>) return;
    switch (event["type"]) {
      case "text":
        if (event["data"] case final String data) {
          _say(_text, data, LlmTextChunk.new);
        }
      case "thought":
        if (event["data"] case final String data) {
          _say(_reasoning, data, LlmReasoningChunk.new);
        }
      case "usage":
        if (event["usage"] case final Map usage) {
          _usage = _usageOf(usage);
        }
      case "end":
        _endTurn(event);
      case "error":
        _fail(
          process,
          LlmException("${event["message"] ?? "Grok Build stopped"}"),
        );
    }
  }

  static LlmUsage _usageOf(Map usage) {
    int n(String key) {
      final value = usage[key];
      return value is num ? value.toInt() : 0;
    }

    return LlmUsage(
      inputTokens: n("input_tokens"),
      outputTokens: n("output_tokens"),
      cacheReadTokens: n("cache_read_input_tokens"),
      cacheWriteTokens: n("cache_creation_input_tokens"),
    );
  }

  void _say(StringBuffer said, String delta, LlmChunk Function(String) chunk) {
    final out = _current;
    if (out != null) {
      said.write(delta);
      out.add(chunk(delta));
    } else if (_turnOpen && _reported.isNotEmpty) {
      said.write(delta);
      _late.add(chunk(delta));
    } else {
      // Output with nowhere to go: the program went on without Entoli's loop.
      _alive = false;
      _turnOpen = false;
      _dropHeld();
      _finish();
    }
  }

  void _endTurn(Map<String, dynamic> event) {
    _turnOpen = false;
    final process = _process;
    if (process != null) {
      unawaited(
        process.closeInput().catchError((Object e) {
          logFailure("llm", "closing Grok Build's input failed", e);
        }),
      );
    }
    final stop = switch (event["stopReason"]) {
      "max_tokens" => LlmStop.truncated,
      "refusal" => LlmStop.refused,
      "max_turn_requests" || "cancelled" => LlmStop.unfinished,
      _ => LlmStop.answered,
    };
    final reply = _reply(const []);
    final usage = _usage;
    _dropHeld();
    _finish(
      last: LlmCompletion(stop: stop, usage: usage, message: reply),
    );
  }

  LlmMessage _reply(List<LlmToolCall> calls) => LlmMessage(
    role: LlmRole.assistant,
    text: _text.toString(),
    reasoning: _reasoning.isEmpty ? null : _reasoning.toString(),
    toolCalls: calls,
  );

  void _exited(CliProcess process, int code, StderrTail tail) {
    if (!identical(_process, process)) return;
    _process = null;
    if (_closed) return;
    if (_turnOpen) {
      _alive = false;
      _turnOpen = false;
      _dropHeld();
      final said = tail.toString();
      final reason = said.isEmpty
          ? "The program exited ($code)"
          : "The program exited ($code): $said";
      logFailure("llm", "Grok Build CLI exited with $code");
      _finish(error: LlmException(reason));
    } else if (code != 0) {
      logFailure("llm", "Grok Build CLI exited with $code");
    }
  }

  void _fail(CliProcess? process, Object error) {
    if (process != null && !identical(_process, process)) return;
    _alive = false;
    _turnOpen = false;
    _dropHeld();
    _finish(
      error: error is LlmException
          ? error
          : LlmException("Grok Build failed: $error"),
    );
  }

  /// Ends the exchange in progress, with [last] or [error], and clears what
  /// this reply held.
  void _finish({LlmChunk? last, Object? error}) {
    final out = _current;
    _current = null;
    _text.clear();
    _reasoning.clear();
    _usage = null;
    _late.clear();
    if (out == null) return;
    if (error != null) out.addError(error);
    if (last != null) out.add(last);
    unawaited(out.close());
  }

  /// A call from the agent over the bridge: queued for the reply it ends.
  void _held(HeldToolCall call) {
    if (!_alive) {
      call.fail(HeldToolCall.stopped);
      return;
    }
    _queued["grok_${_tag}_${++_nextCall}"] = call;
    _handOutSoon();
  }

  /// Hands out calls that arrived together as one reply, after the chunks
  /// that came with them are read.
  void _handOutSoon() {
    final out = _current;
    if (out == null || _queued.isEmpty || _handOutPending) return;
    _handOutPending = true;
    Timer.run(() {
      _handOutPending = false;
      if (!identical(_current, out) || _queued.isEmpty) return;
      final calls = {..._queued};
      _queued.clear();
      _reported.addAll(calls);
      final reply = _reply([
        for (final MapEntry(key: id, value: call) in calls.entries)
          LlmToolCall(
            id: id,
            name: call.name,
            argumentsJson: jsonEncode(call.arguments ?? const {}),
          ),
      ]);
      final usage = _usage;
      _finish(
        last: LlmCompletion(
          stop: LlmStop.toolUse,
          usage: usage,
          message: reply,
        ),
      );
    });
  }

  void _dropHeld() {
    for (final call in _queued.values) {
      call.fail(HeldToolCall.stopped);
    }
    for (final call in _reported.values) {
      call.fail(HeldToolCall.stopped);
    }
    _queued.clear();
    _reported.clear();
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _alive = false;
    _turnOpen = false;
    _dropHeld();
    _finish();
    final process = _process;
    _process = null;
    if (process != null) {
      await stopProcess(process, _provider.config.displayName);
    }
    try {
      await _home.delete(recursive: true);
    } on PathNotFoundException {
      // Already gone.
    } on FileSystemException catch (e) {
      logFailure("llm", "removing a Grok session's folder failed", e);
    }
    // Last, so a bridge that has closed is a session that is wholly gone.
    await _bridge?.close();
  }
}
