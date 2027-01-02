import "dart:async";
import "dart:ffi" show Abi;

import "package:entoli_core/model/l10n/translation.dart";
import "package:http/http.dart" as http;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_shell/entoli_shell.dart" show CliProcess;

import "../../../../core/l10n/translation.dart";
import "../mcp_tool_bridge.dart";
import "bridge_session.dart";
import "cli.dart";
import "copilot_rpc.dart";

/// GitHub Copilot CLI (`copilot`) as a provider: the user's Copilot plan
/// answering Entoli's turns. Copilot has no API a third party may call under
/// the plan, so it is driven over the headless server `copilot --headless
/// --stdio` opens.
class CopilotCliProvider extends CliProvider with OfferedByName {
  const CopilotCliProvider([LlmProviderConfig config = preset])
    : this.over(config);

  /// With where it runs and the tool bridge given rather than real: what a
  /// test runs a session over.
  const CopilotCliProvider.over(
    super.config, {
    super.guest,
    this.bindBridge = McpToolBridge.bind,
  });

  /// How a session offers Entoli's tools to it.
  final BindToolBridge bindBridge;

  static const preset = LlmProviderConfig(
    name: "Copilot CLI",
    api: LlmApi.copilotCli,
    baseUrl: "",
    defaultModelId: "claude-sonnet-4.5",
    defaultLightModelId: "claude-haiku-4.5",
  );

  @override
  ProviderLogo get logo => ProviderLogo.copilot;

  @override
  String get defaultCommand => "copilot";

  @override
  String get planName => "GitHub Copilot";

  @override
  String get maker => "GitHub";

  /// Copilot Free is a plan too.
  @override
  Set<ProviderTag> get tags => {...super.tags, ProviderTag.free};

  @override
  String get serviceName => "GitHub Copilot";

  @override
  Phrase get connectHint => Phrase((tr) => tr.devices.signInWithYourGitHub);

  @override
  String get workFolder => "copilot-cli";

  /// The browser sign-in, whose page hands back to a loopback server the
  /// program runs while it waits.
  @override
  List<String> get signInArguments => const ["login", "--web-flow"];

  @override
  List<String> get signOutArguments => const ["logout"];

  /// Unread: [signedIn] asks the headless server over its protocol, there being
  /// no exit code that says it.
  @override
  List<String> get statusArguments => const [];

  /// The machine's own Copilot settings and GitHub tokens are not the
  /// provider's: a token in the environment would sign it in as whoever
  /// that is, and a `COPILOT_MODEL` would pick the model over the chat's.
  @override
  bool inherits(String name, Map<String, String> inherited) =>
      !name.startsWith("COPILOT_") &&
      name != "GH_TOKEN" &&
      name != "GITHUB_TOKEN";

  /// Its config, its sign-in where there is no system credential store, its
  /// logs and sessions.
  @override
  Map<String, String> homeEnvironment(String home) => {"COPILOT_HOME": home};

  @override
  CopilotCliProvider withConfig(LlmProviderConfig config) =>
      CopilotCliProvider.over(config, guest: guest, bindBridge: bindBridge);

  /// What the headless server is started as, on its stdio: Entoli is the
  /// client, and the sign-in is the one the program already holds rather than
  /// a browser opened on the spot.
  static const serverArguments = [
    "--headless",
    "--no-auto-update",
    "--stdio",
    "--no-auto-login",
  ];

  /// Whether the account it holds is signed in, asked of a server run for the
  /// question and stopped after it.
  @override
  Future<bool> signedIn() async {
    CliProcess? process;
    try {
      process = await run(serverArguments);
      final said = process;
      final rpc = CopilotRpc(send: said.write);
      said.bytes.listen(
        MessageFrames(rpc.receive).add,
        onError: (Object e) {
          logFailure("cli", "reading ${config.displayName}'s answer failed", e);
          rpc.gone("$e");
        },
      );
      said.errors.listen(
        (_) {},
        onError: (Object e) =>
            logFailure("cli", "reading ${config.displayName}'s errors", e),
      );
      unawaited(
        said.exitCode.then((code) => rpc.gone("Copilot CLI exited ($code)")),
      );
      await rpc.connect();
      final status = await rpc.request("auth.getStatus", const {});
      return status is Map && status["isAuthenticated"] == true;
    } catch (e) {
      logFailure("cli", "asking ${config.displayName} its sign-in", e);
      return false;
    } finally {
      if (process != null) await stopProcess(process, config.displayName);
    }
  }

  /// By its own `logout` where it has one. A sign-in that outlives that is in
  /// the entry's folder — or in the system's credential store, which is said
  /// rather than left for Sign in again to find signed in.
  @override
  Future<void> signOut() async {
    await super.signOut();
    if (!await signedIn()) return;
    await forget();
    if (await signedIn()) {
      throw LlmException(
        "${config.displayName} is still signed in from the system's "
        "credential store. Sign it out there, or with /logout in $command.",
      );
    }
  }

  /// GitHub's newest release, whose API states each asset's SHA-256.
  static final latestUrl = Uri.parse(
    "https://api.github.com/repos/github/copilot-cli/releases/latest",
  );

  @override
  Future<CliRelease?> latestRelease(http.Client client) async {
    final target = targetOf(abi, musl: musl);
    if (target == null) return null;
    final windows = target.startsWith("win32");
    final file = (await GitHubRelease.fetch(latestUrl, client)).file(
      "copilot-$target.${windows ? "zip" : "tar.gz"}",
      name: fileOf(defaultCommand),
      packing: windows ? const ZipProgram() : const TarGzProgram(),
    );
    return file == null ? null : CliRelease(files: [file]);
  }

  /// The name [abi]'s build carries, the musl one where the C library is
  /// musl — and on Android, whose Linux is Alpine; null for a machine
  /// GitHub builds nothing for.
  static String? targetOf(Abi abi, {bool musl = false}) => switch (abi) {
    Abi.androidArm64 => "linuxmusl-arm64",
    Abi.androidX64 => "linuxmusl-x64",
    Abi.macosArm64 => "darwin-arm64",
    Abi.macosX64 => "darwin-x64",
    Abi.linuxX64 => musl ? "linuxmusl-x64" : "linux-x64",
    Abi.linuxArm64 => musl ? "linuxmusl-arm64" : "linux-arm64",
    Abi.windowsX64 => "win32-x64",
    Abi.windowsArm64 => "win32-arm64",
    _ => null,
  };

  /// The models a Copilot plan is offered, which depend on the plan and on
  /// what its organisation allows; one missing here is added as the
  /// provider's own. Copilot serves each in a window smaller than its own,
  /// and publishes none of them, so 128k, the one it has long served.
  ///
  /// Nothing is read as an image: a turn is a line of text, and an attachment
  /// goes with it as a note naming it.
  @override
  List<ModelInfo> get knownModels => _known;

  static final _known = [
    for (final (id, name) in const [
      ("claude-sonnet-4.5", "Claude Sonnet 4.5"),
      ("claude-haiku-4.5", "Claude Haiku 4.5"),
      ("gpt-5.3-codex", "GPT-5.3-Codex"),
      ("gpt-6-astra", "GPT-6-Astra"),
    ])
      ModelInfo(
        id: id,
        name: name,
        readsImages: false,
        reasoning: true,
        toolCall: true,
        context: 128000,
      ),
  ];

  @override
  Future<CliSession> start(CliSessionSpec spec) =>
      CopilotCliSession.start(this, spec);
}

/// What a session is told when its account answers nothing: the message
/// Copilot itself says nothing more about, and where to go from here.
const _notSignedIn =
    "Copilot CLI is not signed in. Sign in again in its settings.";

/// One Copilot session: a headless server for the conversation's whole life,
/// with one session created on it.
///
/// Entoli's system message replaces Copilot's own (`systemMessage: {mode:
/// "replace"}`), its built-in tools are excluded, and Entoli's arrive over the
/// MCP bridge — so the model runs on Entoli's prompt and tools.
class CopilotCliSession extends BridgeCliSession {
  CopilotCliSession._(CopilotCliProvider provider, CliSessionSpec spec)
    : _provider = provider,
      super(spec, provider.config.displayName, prefix: "copilot");

  final CopilotCliProvider _provider;

  late final CopilotRpc _rpc = CopilotRpc(send: writeRaw)..onEvent = _event;

  late final _frames = MessageFrames(line);

  /// The session the server holds for this conversation, from `session.create`.
  String? _session;

  static Future<CopilotCliSession> start(
    CopilotCliProvider provider,
    CliSessionSpec spec,
  ) {
    // Looked for now, so a program that is not there fails the start with
    // where it was looked for.
    provider.executable();
    final session = CopilotCliSession._(provider, spec);
    return opened(provider, session, () async {
      final bridge = await session.openBridge(provider.bindBridge);
      await session.run(provider, CopilotCliProvider.serverArguments);
      await session._rpc.connect();
      await session._create(bridge);
    });
  }

  /// The session on the server: Entoli's prompt and tools, in the provider's
  /// empty work folder.
  Future<void> _create(ToolBridge? bridge) async {
    final server = bridge?.config;
    final Object? opened;
    try {
      opened = await _rpc.request("session.create", {
        "workingDirectory": await _provider.workDirectory(),
        if (spec.model.isNotEmpty) "model": spec.model,
        if (effortOf(spec.reasoningEffort) case final effort?)
          "inference": {"reasoningEffort": effort},
        if (spec.system.isNotEmpty)
          "systemMessage": {"mode": "replace", "content": spec.system},
        // Copilot's own tools are off: what it can do is Entoli's to decide.
        "tools": {
          "excludedTools": ["builtin:*"],
        },
        // The loop has its own approvals.
        "permissions": {"mode": "allow-all"},
        // Nothing of the folder's or the user's is discovered: what this
        // session is, is what is said here.
        "enableConfigDiscovery": false,
        if (server != null)
          "mcp": {
            "envValueMode": "direct",
            "servers": {
              McpToolRoutes.serverName: {
                "type": "http",
                "url": server["url"],
                "headers": server["headers"],
                "tools": ["*"],
                "deferTools": "never",
              },
            },
          },
        "events": {
          "streaming": true,
          // No sub-agent of Copilot's is Entoli's loop's to follow, and its
          // tools cannot start one.
          "includeSubAgentStreamingEvents": false,
        },
      });
    } on CopilotRefused catch (e) {
      throw LlmException(e.noAccount ? _notSignedIn : e.message);
    }
    final id = opened is Map ? opened["sessionId"] : null;
    if (id is! String || id.isEmpty) {
      throw const LlmException("It opened no session");
    }
    _session = id;
  }

  @override
  void begin(List<LlmMessage> rest) {
    // The send answers with the message's id; the turn is what follows it,
    // up to the session going idle, and takes as long as the work does.
    _rpc
        .request("session.send", {
          "sessionId": _session,
          "prompt": promptFor(rest),
        }, within: null)
        .then(
          (_) {},
          onError: (Object e) {
            // The process going is the session's own failure, which it says
            // itself; a refusal while a turn is open is the turn's.
            if (closing || !midTurn) return;
            failWith(
              e is CopilotRefused && e.noAccount
                  ? const LlmException(_notSignedIn)
                  : e,
            );
          },
        );
  }

  /// Its protocol frames its own messages, so its output is read as printed.
  @override
  bool get framed => true;

  @override
  void printed(List<int> bytes) => _frames.add(bytes);

  @override
  void line(Map<String, dynamic> message) => _rpc.receive(message);

  /// What the server says while a turn is under way. Everything else it sends
  /// is an answer to a request of Entoli's, or about a session's own state.
  void _event(String method, Map<String, dynamic> params) {
    if (method != "session.event" || !midTurn) return;
    final event = params["event"];
    if (event is! Map<String, dynamic>) return;
    final data = event["data"];
    final fields = data is Map<String, dynamic>
        ? data
        : const <String, dynamic>{};
    switch (event["type"]) {
      case "assistant.message_delta":
        if (fields["deltaContent"] case final String delta) sayText(delta);
      case "assistant.reasoning_delta":
        if (fields["deltaContent"] case final String delta) sayReasoning(delta);
      case "assistant.message":
        // Where nothing streamed: the message arrives whole.
        final content = fields["content"];
        if (!said && content is String && content.isNotEmpty) {
          sayText(content);
        }
      case "assistant.usage":
        setUsage(
          usageOf(
            fields,
            input: "inputTokens",
            output: "outputTokens",
            cacheRead: "cacheReadTokens",
            cacheWrite: "cacheWriteTokens",
          ),
        );
      case "session.idle":
        completeTurn(
          stop: fields["aborted"] == true
              ? LlmStop.unfinished
              : LlmStop.answered,
        );
      case "session.error":
        _failed(fields);
    }
  }

  /// A turn Copilot could not run: an account that answers nothing is said as
  /// what to do about it, the rest in its own words.
  void _failed(Map<String, dynamic> fields) {
    failWith(
      LlmException(
        CopilotRefused.noAccountIn(fields)
            ? _notSignedIn
            : "${fields["message"] ?? "Copilot stopped"}",
      ),
    );
  }

  @override
  void gone(String reason) => _rpc.gone(reason);

  @override
  Future<void> close() async {
    // Told to shut down while it is still there to hear it: the server has a
    // session to end, and a process stopped under it does not. What it
    // answers is not waited on, and its failure is the stop below cutting it
    // off, not news.
    final session = _session;
    if (session != null && alive) {
      _rpc.request("session.shutdown", {"sessionId": session}).ignore();
    }
    await super.close();
  }
}
