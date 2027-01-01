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
      !name.startsWith("GROK_") && name != "XAI_API_KEY";

  @override
  GrokBuildCliProvider withConfig(LlmProviderConfig config) =>
      GrokBuildCliProvider.over(config, guest: guest, bindBridge: bindBridge);

  /// Grok has no auth-status subcommand (`grok models` exits 0 signed out), so
  /// the sign-in it stores in its own folder is the answer. A token it can
  /// refresh is refreshed by the CLI when used; Sign in again removes it.
  @override
  Future<bool> signedIn() async {
    final file = File(p.join(dataDirectory, "auth.json"));
    try {
      if (!file.existsSync()) return false;
      final text = await file.readAsString();
      if (text.trim().isEmpty) return false;
      final json = jsonDecode(text);
      return json is Map && json.isNotEmpty;
    } on FormatException catch (e) {
      logFailure("cli", "Grok Build's auth file would not parse", e);
      return false;
    } on FileSystemException catch (e) {
      logFailure("cli", "reading Grok Build's auth file failed", e);
      return false;
    }
  }

  /// xAI's unified public feed. Its `agent-host` is the `grok` binary with its
  /// daemon embedded, which the installer links under `grok` and friends.
  static const feed = "https://x.ai/cli/unified";

  static final _version = RegExp(r"^\d+\.\d+\.\d+$");
  static final _sha256 = RegExp(r"^[0-9a-fA-F]{64}$");

  @override
  Future<CliRelease?> latestRelease(http.Client client) async {
    final platform = platformOf(abi);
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

  /// The feed's name for [abi]'s build; null where it builds none, Android's
  /// musl Linux among them.
  static String? platformOf(Abi abi) => switch (abi) {
    Abi.macosArm64 => "macos-aarch64",
    Abi.macosX64 => "macos-x86_64",
    Abi.linuxX64 => "linux-x86_64",
    Abi.linuxArm64 => "linux-aarch64",
    Abi.windowsX64 => "windows-x86_64",
    Abi.windowsArm64 => "windows-aarch64",
    _ => null,
  };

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
        readsImages: true,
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
  var _fresh = true;
  var _turns = 0;
  var _turnOpen = false;
  var _nextCall = 0;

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
    try {
      final tools = spec.tools;
      final bridge = tools.isEmpty
          ? null
          : await provider.bindBridge(tools, session._held);
      session._bridge = bridge;
      await session._writeConfig(bridge);
      return session;
    } catch (e) {
      await session.close();
      if (e is LlmException) rethrow;
      throw LlmException("Could not start ${provider.command}: $e");
    }
  }

  /// The provider's own config for this session, with Entoli's server at the
  /// top level where no folder trust gates it.
  Future<void> _writeConfig(ToolBridge? bridge) async {
    final out = StringBuffer();
    if (bridge != null) {
      final server = bridge.config;
      final headers = switch (server["headers"]) {
        final Map<dynamic, dynamic> map => map,
        _ => const <String, String>{},
      };
      out.writeln("[mcp_servers.${McpToolRoutes.serverName}]");
      out.writeln("url = ${jsonEncode("${server["url"]}")}");
      if (headers.isNotEmpty) {
        final fields = [
          for (final MapEntry(:key, :value) in headers.entries)
            "${jsonEncode("$key")} = ${jsonEncode("$value")}",
        ];
        out.writeln("headers = { ${fields.join(", ")} }");
      }
    }
    await File(p.join(_home.path, "config.toml")).writeAsString(out.toString());
  }

  /// The session's own folders and sign-in, over the provider's defaults.
  Map<String, String> _environment() => {
    "GROK_HOME": _home.path,
    "GROK_AUTH_PATH": p.join(_provider.dataDirectory, "auth.json"),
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
    if (_fresh) return true;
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
    _fresh = false;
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
    if (_turns > 0) {
      return [for (final message in rest) _messageText(message)].join("\n\n");
    }
    final (:history, :tail) = splitTail(rest);
    final out = StringBuffer();
    if (history.isNotEmpty) {
      out.writeln(transcriptOf(history));
      out.writeln();
    }
    final parts = [for (final message in tail) _messageText(message)];
    if (parts.isEmpty) parts.add(carryOn);
    out.write(parts.join("\n\n"));
    return out.toString();
  }

  static String _messageText(LlmMessage message) {
    final blocks = [
      for (final file in message.attachments)
        if (file.isBlock) "(attached: ${file.filename}, ${file.mimeType})",
    ];
    final text = inlineText(message);
    if (blocks.isEmpty) return text;
    return [if (text.isNotEmpty) text, ...blocks].join("\n");
  }

  List<String> _arguments(String prompt) => [
    "--no-auto-update",
    "--output-format",
    "streaming-json",
    "--prompt-file",
    prompt,
    // The first turn makes the session; later turns add to it.
    if (_turns == 0) ...["-s", _id] else ...["-r", _id],
    if (spec.model.isNotEmpty) ...["--model", spec.model],
    if (effortOf(spec.reasoningEffort) case final effort?) ...[
      "--effort",
      effort,
    ],
    if (spec.system.isNotEmpty) ...["--system-prompt-override", spec.system],
    // Only the MCP meta-tools stay; deny the built-ins in case a later
    // release renames them and the allowlist keeps the full set.
    "--tools",
    "search_tool,use_tool",
    "--deny",
    "Read",
    "--deny",
    "Edit",
    "--deny",
    "Write",
    "--deny",
    "Grep",
    "--deny",
    "Glob",
    "--deny",
    "Bash",
    "--deny",
    "WebFetch",
    "--deny",
    "WebSearch",
    "--always-approve",
    "--no-plan",
    "--no-subagents",
    "--no-memory",
    "--disable-web-search",
  ];

  Future<void> _startTurn(List<LlmMessage> rest) async {
    try {
      final prompt = File(p.join(_home.path, "prompt-${_turns + 1}.txt"));
      await prompt.writeAsString(_promptOf(rest));
      final arguments = _arguments(prompt.path);
      _turns++;
      final process = await _provider.run(arguments, overrides: _environment());
      if (_closed) {
        await stopProcess(process, _provider.config.displayName);
        return;
      }
      _process = process;
      _turnOpen = true;
      final tail = StderrTail();
      process.lines.listen(_line);
      process.errors.listen(tail.add);
      unawaited(
        process.exitCode.then(
          (code) => Timer.run(() => _exited(process, code, tail)),
        ),
      );
    } catch (e) {
      _fail(e);
    }
  }

  void _line(String text) {
    if (text.trim().isEmpty) return;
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
        _fail(LlmException("${event["message"] ?? "Grok Build stopped"}"));
    }
  }

  static LlmUsage _usageOf(Map usage) {
    int n(String key) => (usage[key] as num?)?.toInt() ?? 0;
    return LlmUsage(
      inputTokens: n("input_tokens"),
      outputTokens: n("output_tokens"),
      cacheReadTokens: n("cache_read_input_tokens"),
      cacheWriteTokens: n("cache_creation_input_tokens"),
    );
  }

  void _say(StringBuffer said, String delta, LlmChunk Function(String) chunk) {
    said.write(delta);
    final out = _current;
    if (out != null) {
      out.add(chunk(delta));
    } else if (_turnOpen && _reported.isNotEmpty) {
      _late.add(chunk(delta));
    }
  }

  void _endTurn(Map<String, dynamic> event) {
    _turnOpen = false;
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
    if (identical(_process, process)) _process = null;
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

  void _fail(Object error) {
    _alive = false;
    _turnOpen = false;
    _dropHeld();
    _finish(error: error);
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
    if (_current == null || _queued.isEmpty) return;
    Timer.run(() {
      if (_current == null || _queued.isEmpty) return;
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
    for (final call in [..._queued.values, ..._reported.values]) {
      call.fail(HeldToolCall.stopped);
    }
    _queued.clear();
    _reported.clear();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _alive = false;
    _turnOpen = false;
    _dropHeld();
    final out = _current;
    _current = null;
    if (out != null) {
      unawaited(out.close());
    }
    _late.clear();
    final process = _process;
    _process = null;
    if (process != null) {
      await stopProcess(process, _provider.config.displayName);
    }
    try {
      if (_home.existsSync()) await _home.delete(recursive: true);
    } on FileSystemException catch (e) {
      logFailure("llm", "removing a Grok session's folder failed", e);
    }
    // Last, so a bridge that has closed is a session that is wholly gone.
    await _bridge?.close();
  }
}
