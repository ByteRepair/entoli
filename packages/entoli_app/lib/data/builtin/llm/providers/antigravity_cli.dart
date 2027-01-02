import "dart:convert";
import "dart:ffi" show Abi;
import "dart:io";

import "package:entoli_core/model/l10n/translation.dart";
import "package:http/http.dart" as http;
import "package:path/path.dart" as p;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_info.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";

import "../../../../core/l10n/translation.dart";
import "../mcp_tool_bridge.dart";
import "bridge_session.dart";
import "cli.dart";

/// Antigravity CLI (`agy`) as a provider: the user's Google AI plan answering
/// Entoli's turns. Google keeps the plan's models off its API, so the program
/// is driven headless, as a custom agent of Entoli's.
class AntigravityCliProvider extends CliProvider with OfferedByName {
  const AntigravityCliProvider([LlmProviderConfig config = preset])
    : this.over(config);

  /// With where it runs and the tool bridge given rather than real: what a
  /// test runs a session over.
  const AntigravityCliProvider.over(
    super.config, {
    super.guest,
    this.bindBridge = McpToolBridge.bind,
  });

  /// How a session offers Entoli's tools to it.
  final BindToolBridge bindBridge;

  static const preset = LlmProviderConfig(
    name: "Antigravity CLI",
    api: LlmApi.antigravityCli,
    baseUrl: "",
    defaultModelId: "gemini-4-neon-high",
    defaultLightModelId: "gemini-4-hydrogen-medium",
  );

  @override
  ProviderLogo get logo => ProviderLogo.antigravity;

  @override
  String get defaultCommand => "agy";

  @override
  String get planName => "Google AI";

  @override
  String get maker => "Google";

  @override
  String get serviceName => "Google AI";

  @override
  Phrase get connectHint => Phrase((tr) => tr.devices.signInWithYourGoogle);

  @override
  String get workFolder => "antigravity-cli";

  /// The Google sign-in, by the page it prints and the loopback server it
  /// waits on.
  @override
  List<String> get signInArguments => const ["login"];

  /// Whether it is signed in, by an exit code: 0 signed in, 1 not.
  @override
  List<String> get statusArguments => const ["login", "--status"];

  @override
  List<String> get signOutArguments => const ["logout"];

  /// It keeps everything under `~/.gemini`, and names no variable to move
  /// it: the home is moved instead.
  @override
  Map<String, String> homeEnvironment(String home) => {
    "HOME": home,
    "USERPROFILE": home,
  };

  @override
  AntigravityCliProvider withConfig(LlmProviderConfig config) =>
      AntigravityCliProvider.over(config, guest: guest, bindBridge: bindBridge);

  /// By its own `logout`. A sign-in that outlives that is in the entry's
  /// folder — or in the system's keyring, which is said rather than left for
  /// Sign in again to find signed in.
  @override
  Future<void> signOut() async {
    await super.signOut();
    if (!await signedIn()) return;
    await forget();
    if (await signedIn()) {
      throw LlmException(
        "${config.displayName} is still signed in from the system's "
        "keyring. Sign it out there, or with /logout in $command.",
      );
    }
  }

  /// Google's own updater's manifests: per platform, the newest version, its
  /// archive and that archive's SHA-512.
  static const manifests =
      "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests";

  @override
  Future<CliRelease?> latestRelease(http.Client client) async {
    final platform = platformOf(abi, musl: musl);
    if (platform == null) return null;
    final manifest = await LlmProvider.getJson(
      Uri.parse("$manifests/$platform.json"),
      headers: const {},
      httpClient: client,
    );
    final url = manifest["url"];
    final hash = manifest["sha512"];
    if (url is! String || hash is! String) {
      throw FormatException("$platform's manifest names no build to fetch");
    }
    return CliRelease(
      files: [
        CliFile(
          name: fileOf(defaultCommand),
          url: Uri.parse(url),
          checksum: CliChecksum.sha512(hash),
          // The program is `antigravity` in its tarball; Windows' is the
          // bare exe.
          packing: url.contains(".tar.gz")
              ? const TarGzProgram(member: "antigravity")
              : const BareProgram(),
        ),
      ],
    );
  }

  /// The manifest [abi]'s build is under: the musl one where the C library
  /// is musl, and on Android, whose Linux is Alpine rather than Bionic;
  /// null for a machine Google builds nothing for.
  static String? platformOf(Abi abi, {bool musl = false}) => switch (abi) {
    Abi.androidArm64 => "linux_arm64_musl",
    Abi.androidX64 => "linux_amd64_musl",
    Abi.macosArm64 => "darwin_arm64",
    Abi.macosX64 => "darwin_amd64",
    Abi.linuxX64 => musl ? "linux_amd64_musl" : "linux_amd64",
    Abi.linuxArm64 => musl ? "linux_arm64_musl" : "linux_arm64",
    Abi.windowsX64 => "windows_amd64",
    Abi.windowsArm64 => "windows_arm64",
    _ => null,
  };

  /// The models a Google AI plan is offered, which depend on the plan; one
  /// missing here is added as the provider's own.
  ///
  /// Nothing is read as an image: the agent's streamed input takes text.
  @override
  List<ModelInfo> get knownModels => _known;

  /// Only Neon's window is published; the rest are taken to be no larger
  /// than the 200k most models of their kind have.
  static final _known = [
    for (final (id, name, context) in const [
      ("gemini-4-neon-high", "Gemini 4 Neon (high)", 512000),
      ("gemini-4-carbon-high", "Gemini 4 Carbon (high)", 200000),
      ("gemini-4-hydrogen-high", "Gemini 4 Hydrogen (high)", 200000),
      ("gemini-4-hydrogen-medium", "Gemini 4 Hydrogen (medium)", 200000),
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
      AntigravityCliSession.start(this, spec);
}

/// One headless Antigravity session: a process for the conversation's whole
/// life, working in a folder of its own with a custom agent in it.
///
/// The agent's body is Entoli's system prompt and `excludeDefaultComponents`
/// takes Antigravity's own prompt and tools away. What it is left with that
/// Entoli cannot take away is `manage_task`, `list_resources` and
/// `read_resource`: no settings of its remove those.
class AntigravityCliSession extends BridgeCliSession {
  AntigravityCliSession._(
    AntigravityCliProvider provider,
    CliSessionSpec spec,
    this._workspace,
  ) : super(spec, provider.config.displayName, prefix: "agy");

  /// The folder the process runs in, with the session's agent in it, which
  /// goes with the session.
  final Directory _workspace;

  /// The agent the session is of, by the name Antigravity knows it as.
  static const agent = "entoli";

  static Future<AntigravityCliSession> start(
    AntigravityCliProvider provider,
    CliSessionSpec spec,
  ) async {
    // Looked for now, so a program that is not there fails the start with
    // where it was looked for.
    provider.executable();
    final sessions = Directory(p.join(provider.workRoot.path, "sessions"));
    await sessions.create(recursive: true);
    final session = AntigravityCliSession._(
      provider,
      spec,
      await sessions.createTemp(),
    );
    return opened(provider, session, () async {
      final bridge = await session.openBridge(provider.bindBridge);
      await session._writeAgent(bridge);
      await session.run(
        provider,
        session._arguments(),
        directory: session._workspace.path,
      );
    });
  }

  /// The agent file: its front matter says what of Antigravity's is left,
  /// and its body is Entoli's system prompt.
  Future<void> _writeAgent(ToolBridge? bridge) async {
    final file = File(
      p.join(_workspace.path, ".agents", "agents", "$agent.md"),
    );
    await file.parent.create(recursive: true);
    await file.writeAsString(_agentFile(bridge));
  }

  String _agentFile(ToolBridge? bridge) {
    final out = StringBuffer()
      ..writeln("---")
      ..writeln("name: $agent")
      ..writeln("description: ${jsonEncode("Entoli session")}")
      ..writeln("mainAgent: true")
      ..writeln("subagent: false")
      // Entoli's prompt and tools, and none of Antigravity's.
      ..writeln("excludeDefaultComponents: true")
      ..writeln("tools: []")
      ..writeln("inheritMcp: false");
    if (bridge != null) {
      final server = bridge.config;
      final headers = server["headers"] as Map? ?? const {};
      out
        ..writeln("mcpServers:")
        ..writeln("  - name: ${McpToolRoutes.serverName}")
        ..writeln("    serverUrl: ${jsonEncode("${server["url"]}")}");
      if (headers.isNotEmpty) {
        out.writeln("    headers:");
        for (final MapEntry(:key, :value) in headers.entries) {
          out.writeln("      ${jsonEncode("$key")}: ${jsonEncode("$value")}");
        }
      }
      // Eager, so the tools are there to call rather than behind the
      // built-in one that looks a server's tools up.
      out.writeln("    tools:");
      for (final tool in spec.tools) {
        out.writeln("      ${jsonEncode(tool.name)}: { eager: true }");
      }
    }
    out
      ..writeln("---")
      ..writeln(spec.system);
    return out.toString();
  }

  List<String> _arguments() => [
    "--input-format",
    "stream-json",
    "--output-format",
    "stream-json",
    "--agent",
    agent,
    "--disable-slash-commands",
    if (spec.model.isNotEmpty) ...["--model", spec.model],
    if (effortOf(spec.reasoningEffort) case final effort?) ...[
      "--effort",
      effort,
    ],
    "--settings",
    jsonEncode({
      "trustedWorkspaces": [_workspace.path],
      "toolPermission": "request-review",
      "permissions": {
        // Entoli's own tools answer without asking: the loop has its
        // approvals. Everything Antigravity does by itself is refused.
        "allow": ["mcp(${McpToolRoutes.serverName}/*)"],
        "deny": [
          "command(*)",
          "read_file(*)",
          "write_file(*)",
          "read_url(*)",
          "execute_url(*)",
        ],
      },
    }),
  ];

  @override
  void begin(List<LlmMessage> rest) => write({
    "event": "user",
    "message": {"content": promptFor(rest)},
  });

  @override
  void line(Map<String, dynamic> message) {
    // What the process says when no turn is under way is not the
    // conversation: the result that ended the last turn took the exchange
    // with it.
    if (!midTurn) return;
    switch (message["event"]) {
      case "step_update":
        if (message["step_update"] case {
          "step_type": "agent_response",
          "text_delta": final String delta,
        }) {
          sayText(delta);
        }
      case "result":
        _result(message["result"]);
      // A turn it gave up on without a result: the turn fails with what it
      // says rather than waiting on an answer that will not come.
      case "error":
        failWith(LlmException(_saidOf(message, "Antigravity stopped")));
    }
  }

  /// What an event of the program's says, in its own words where it has any.
  String _saidOf(Map<String, dynamic> event, String otherwise) {
    for (final key in const ["error", "message"]) {
      switch (event[key]) {
        case final String said when said.isNotEmpty:
          return said;
        case {"message": final String said} when said.isNotEmpty:
          return said;
      }
    }
    return otherwise;
  }

  /// The turn's end: its usage, what it said where nothing streamed, and
  /// whether it answered, was stopped, or failed.
  void _result(Object? result) {
    final fields = result is Map<String, dynamic>
        ? result
        : const <String, dynamic>{};
    final usage = fields["usage"];
    if (usage is Map) {
      setUsage(
        usageOf(
          usage,
          input: "input_tokens",
          output: "output_tokens",
          cacheRead: "cache_read_tokens",
        ),
      );
    }
    final response = fields["response"];
    final text = response is String && response.isNotEmpty ? response : null;
    final status = fields["status"];
    switch (status) {
      case "SUCCESS":
        if (!said && text != null) sayText(text);
        completeTurn();
      case "CANCELED" || "INTERRUPTED":
        completeTurn(stop: LlmStop.unfinished);
      default:
        failWith(
          LlmException("${fields["error"] ?? text ?? "It ended $status"}"),
        );
    }
  }

  @override
  Future<void> release() async {
    try {
      await _workspace.delete(recursive: true);
    } on PathNotFoundException {
      // Already gone.
    } on FileSystemException catch (e) {
      logFailure("llm", "removing an Antigravity session's folder failed", e);
    }
    await super.release();
  }
}
