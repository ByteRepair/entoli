import "dart:async";
import "dart:convert";

import "package:entoli_core/model/log.dart";
import "package:http/http.dart" as http;
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_client.dart" show inlineText;
import "package:entoli_core/model/default_models.dart";
import "package:entoli_core/model/server_model.dart";

import "../../../random_token.dart";
import "../mcp_tool_bridge.dart";
import "cli.dart";

/// A program that speaks the Agent Client Protocol on its stdio: GitHub
/// Copilot CLI's and Antigravity CLI's way of being driven by an editor, and
/// so by Entoli. What every such program shares is here — the session, the
/// sign-in check, the sign-out — and a subclass says how it is started and
/// what it keeps where.
///
/// Its own tools are refused by the subclass's flags and by every permission
/// it asks for; Entoli's are offered over a [ToolBridge] as an MCP server.
abstract class AcpProvider extends CliProvider {
  const AcpProvider(
    super.config, {
    super.guest,
    this.bindBridge = McpToolBridge.bind,
  });

  /// How a session offers Entoli's tools to it.
  final BindToolBridge bindBridge;

  /// What starts the program as an ACP agent on its stdio, for [spec].
  List<String> acpArguments(CliSessionSpec spec);

  /// The variables a session for [spec] runs with, beside [environment].
  Map<String, String> acpEnvironment(CliSessionSpec spec) => const {};

  /// Done before each session starts, in its own folders: a program
  /// configured by file rather than by flag writes its file here.
  Future<void> prepare() async {}

  /// Whether [acpEnvironment] carries the model, so a session offering no
  /// choice of it over the protocol is no failure.
  bool get modelByEnvironment => false;

  /// Unread: no such program says whether it is signed in by an exit code,
  /// so [signedIn] asks over the protocol instead.
  @override
  List<String> get statusArguments => const [];

  /// One session opened for the models and the default asked together, so
  /// one program answers both.
  static final _asking = <String, Future<List<AcpOffer>?>>{};

  Future<List<AcpOffer>?> _offers() =>
      _asking[id] ??= AcpSession.offers(this).whenComplete(() {
        // Not `=> _asking.remove(id)`: that hands back this same future.
        _asking.remove(id);
      });

  /// What the account's plan may pick, by `session/new`; the subclass's
  /// `knownModels` where the program names none.
  ///
  /// Each one is described as [knownModels] describes it, since `session/new`
  /// carries no window and no capabilities, and a served model that says
  /// anything at all is what the catalog reads instead of them.
  @override
  Future<List<ServerModel>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    final offers = await _offers();
    if (offers == null || offers.isEmpty) {
      return super.describeModels(apiKey, httpClient: httpClient);
    }
    final known = {for (final m in knownModels) m.id: m};
    return [
      for (final offer in offers)
        ServerModel(
          offer.id,
          name: offer.name ?? known[offer.id]?.name,
          talks: true,
          // A session hands its model Entoli's tools, so an agent offering
          // one is offering a model that calls them.
          toolCall: known[offer.id]?.toolCall ?? true,
          readsImages: known[offer.id]?.readsImages,
          reasoning: known[offer.id]?.reasoning,
          context: known[offer.id]?.context,
        ),
    ];
  }

  /// The model the session starts on, which is the one the plan gets by
  /// default. An empty [ModelDefaults], which leaves the preset's, where the
  /// program names none; null, which keeps what was answered before, where it
  /// will not say.
  @override
  Future<ModelDefaults?> askDefaultModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    final offers = await _offers();
    if (offers == null) return null;
    for (final offer in offers) {
      if (offer.isCurrent) return ModelDefaults(chat: offer.id);
    }
    return const ModelDefaults();
  }

  /// Whether a session opens: an agent that is not signed in refuses
  /// `session/new` with `auth_required`.
  @override
  Future<bool> signedIn() async {
    final session = await AcpSession.start(this, AcpSession.bare)
        .then<AcpSession?>((s) => s)
        .catchError((Object e) {
          if (e is! AcpRefused || !e.unauthorized) {
            logFailure("cli", "asking ${config.displayName} its sign-in", e);
          }
          return null;
        });
    await session?.close();
    return session != null;
  }

  /// By the protocol's `logout` where the program offers it; one that does not
  /// keeps its sign-in in [dataDirectory], which Sign in again then starts
  /// over.
  ///
  /// A sign-in that outlives both is in the system's credential store, and is
  /// said rather than left for Sign in again to find signed in.
  @override
  Future<void> signOut() async {
    try {
      if (await AcpSession.logOut(this)) return;
    } catch (e) {
      logFailure("cli", "signing ${config.displayName} out by the protocol", e);
    }
    await forget();
    if (await signedIn()) {
      throw LlmException(
        "${config.displayName} is still signed in from the system's "
        "credential store. Sign it out there, or with /logout in $command.",
      );
    }
  }

  /// Unread: [signOut] is by the protocol.
  @override
  List<String> get signOutArguments => const [];

  @override
  Future<CliSession> start(CliSessionSpec spec) => AcpSession.start(this, spec);
}

/// A JSON-RPC error an ACP agent answered with.
class AcpRefused extends LlmException {
  const AcpRefused(super.message, this.code);

  /// [error], a JSON-RPC error object; `auth_required` said as what to do
  /// about it.
  factory AcpRefused.of(Object? error) {
    final code = error is Map ? (error["code"] as num?)?.toInt() : null;
    final message = error is Map ? "${error["message"]}" : "$error";
    return AcpRefused(
      code == _authRequired
          ? "It is not signed in. Sign it in again."
          : message,
      code,
    );
  }

  static const _authRequired = -32000;

  final int? code;

  /// ACP's `auth_required`.
  bool get unauthorized => code == _authRequired;
}

/// A model an ACP agent offers in `session/new`, and whether the session
/// starts on it — the plan's default.
class AcpOffer {
  const AcpOffer(this.id, {this.name, this.isCurrent = false});

  final String id;
  final String? name;
  final bool isCurrent;
}

/// One ACP agent and the one session it holds.
///
/// A prompt turn runs from `session/prompt` to its response, and a reply ends
/// where the agent calls Entoli's tools over the bridge. Calls that arrive
/// together are one reply; one that arrives after its reply was handed on goes
/// out with the next.
class AcpSession extends CliProcessSession {
  AcpSession._(super.spec, super.name);

  late final String _session;
  ToolBridge? _bridge;

  /// What the agent said it takes, from `initialize`.
  var _capabilities = const <String, dynamic>{};

  /// Whether the system text went in with the session, rather than in front
  /// of the first prompt.
  var _systemSent = false;

  var _turnOpen = false;

  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  LlmUsage? _usage;

  /// Calls the agent made that no reply has carried yet.
  final _queued = <String, HeldToolCall>{};

  /// Calls handed to the loop, by id, waiting on its results.
  final _reported = <String, HeldToolCall>{};

  /// What makes this session's call ids its own: the loop keys sub-agents
  /// and jobs by a call's id, and a chat outlives its sessions.
  final _tag = randomToken(6);
  var _nextCall = 0;
  var _nextId = 0;

  /// Text the agent streamed after its calls were handed out: the bridge and
  /// stdout are two channels, so a chunk written before a call can be read
  /// after it. Said at the head of the next reply.
  final _late = <LlmChunk>[];

  /// How long a request other than a prompt is waited on: a program that
  /// will not answer `initialize` would otherwise hold a sign-in check open.
  static const _answerWithin = Duration(seconds: 60);
  final _waiting = <int, Completer<Object?>>{};

  /// A session for asking the program about itself: no model, no tools.
  static final bare = CliSessionSpec(model: "", system: "", tools: const []);

  static Future<AcpSession> start(AcpProvider provider, CliSessionSpec spec) {
    // Looked for now, so a program that is not there fails the start with
    // where it was looked for.
    provider.executable();
    final session = AcpSession._(spec, provider.config.displayName);
    return opened(provider, session, () async {
      final cwd = await provider.workDirectory();
      await provider.prepare();
      await session.run(
        provider,
        provider.acpArguments(spec),
        environment: provider.acpEnvironment(spec),
      );
      await session._initialize();
      await session._open(provider, cwd);
    });
  }

  /// How long an agent is given to list its models: under the registry's ten
  /// seconds, so an agent too slow to answer in time leaves the provider its
  /// `knownModels` rather than nothing.
  static const _offersWithin = Duration(seconds: 8);

  /// What `session/new` says the account may pick, asked of a bare session
  /// closed once it has answered: each model, and the one it starts on. Null
  /// where the program opens no session, which is signed out or offline.
  static Future<List<AcpOffer>?> offers(AcpProvider provider) async {
    final session = AcpSession._(bare, provider.config.displayName);
    try {
      return await _offered(provider, session).timeout(_offersWithin);
    } catch (e) {
      logFailure(
        "llm",
        "asking ${provider.config.displayName} its models failed",
        e,
      );
      return null;
    } finally {
      unawaited(session.close().catchError((Object _) {}));
    }
  }

  static Future<List<AcpOffer>?> _offered(
    AcpProvider provider,
    AcpSession session,
  ) async {
    provider.executable();
    final cwd = await provider.workDirectory();
    await provider.prepare();
    await session.run(
      provider,
      provider.acpArguments(bare),
      environment: provider.acpEnvironment(bare),
    );
    await session._initialize();
    final opened = await session._request("session/new", {
      "cwd": cwd,
      "mcpServers": const <Object>[],
    });
    return offersOf(opened);
  }

  /// [opened], `session/new`'s answer, as the models it offers: the `model`
  /// config option where the agent has one, else the older `models`. Null
  /// where it names no list at all, which is an agent that picks its model
  /// another way — Copilot by `COPILOT_MODEL` — or one whose answer this does
  /// not read, and not the same as a list that is empty.
  static List<AcpOffer>? offersOf(Object? opened) {
    if (opened is! Map) return null;
    final options = opened["configOptions"];
    if (options is List) {
      final option = options
          .whereType<Map<dynamic, dynamic>>()
          .where((o) => o["category"] == "model")
          .firstOrNull;
      if (option != null) {
        final current = option["currentValue"];
        return _namesOf(option["options"], "value", "name", current);
      }
    }
    final models = opened["models"];
    if (models is Map) {
      return _namesOf(
        models["availableModels"],
        "modelId",
        "name",
        models["currentModelId"],
      );
    }
    return null;
  }

  /// [offerings] as [AcpOffer]s, each read from [idKey] and [nameKey], with
  /// [current] marked — added beside them where they do not name it, since a
  /// list that has not caught up is still an answer about the default.
  static List<AcpOffer> _namesOf(
    Object? offerings,
    String idKey,
    String nameKey,
    Object? current,
  ) {
    final ids = <String>{};
    final offers = [
      if (offerings is List)
        for (final o in offerings.whereType<Map<dynamic, dynamic>>())
          if (o[idKey] case final String id when id.isNotEmpty)
            if (ids.add(id))
              AcpOffer(
                id,
                name: switch (o[nameKey]) {
                  final String name when name.isNotEmpty => name,
                  _ => null,
                },
                isCurrent: id == current,
              ),
    ];
    if (current case final String id when id.isNotEmpty && ids.add(id)) {
      offers.add(AcpOffer(id, isCurrent: true));
    }
    return offers;
  }

  /// Signs [provider]'s program out by the protocol, where it offers that:
  /// true where it did.
  static Future<bool> logOut(AcpProvider provider) async {
    final session = AcpSession._(bare, provider.config.displayName);
    try {
      await session.run(provider, provider.acpArguments(session.spec));
      await session._initialize();
      if (session._capability("auth")["logout"] == null) return false;
      await session._request("logout", const {});
      return true;
    } finally {
      await session.close();
    }
  }

  Future<void> _initialize() async {
    final result = await _request("initialize", {
      "protocolVersion": 1,
      // No file system and no terminal of Entoli's: its tools are the only
      // way out, and they arrive over MCP.
      "clientCapabilities": const <String, dynamic>{},
      "clientInfo": {"name": "entoli", "title": "Entoli", "version": "1"},
    });
    final capabilities = result is Map ? result["agentCapabilities"] : null;
    if (capabilities is Map<String, dynamic>) _capabilities = capabilities;
  }

  Map<String, dynamic> _capability(String name) =>
      switch (_capabilities[name]) {
        final Map<String, dynamic> map => map,
        _ => const {},
      };

  Future<void> _open(AcpProvider provider, String cwd) async {
    final tools = spec.tools;
    if (tools.isNotEmpty && _capability("mcpCapabilities")["http"] != true) {
      throw LlmException(
        "It cannot reach Entoli's tools: it takes no MCP server over HTTP",
      );
    }
    final bridge = tools.isEmpty
        ? null
        : await provider.bindBridge(tools, _held);
    _bridge = bridge;
    final prompt = _capability("sessionCapabilities")["systemPrompt"];
    final override =
        prompt is Map &&
        prompt["mode"] is Map &&
        (prompt["mode"] as Map).containsKey("override");
    _systemSent = prompt != null && spec.system.isNotEmpty;
    final opened = await _request("session/new", {
      "cwd": cwd,
      "mcpServers": [if (bridge != null) serverOf(bridge.config)],
      if (_systemSent)
        "systemPrompt": {
          "mode": override ? "override" : "append",
          "content": [
            {"type": "text", "text": spec.system},
          ],
        },
    });
    if (opened is! Map || opened["sessionId"] is! String) {
      throw const LlmException("It opened no session");
    }
    _session = opened["sessionId"] as String;
    if (spec.model.isNotEmpty) {
      await _pick(
        opened,
        "model",
        spec.model,
        byEnvironment: provider.modelByEnvironment,
      );
    }
    if (effortOf(spec.reasoningEffort) case final effort?) {
      await _pick(opened, "thought_level", effort);
    }
  }

  /// [value] chosen for the session's option of [category]: by its config
  /// options where it has them, else by the older `models` and
  /// `session/set_model` for a model. Where nothing offers it, a model
  /// fails the session saying what is offered, and anything else is left to
  /// the agent; a model the program was given [byEnvironment] is its own.
  Future<void> _pick(
    Map<dynamic, dynamic> opened,
    String category,
    String value, {
    bool byEnvironment = false,
  }) async {
    final required = category == "model";
    final options = opened["configOptions"];
    final option = options is List
        ? options
              .whereType<Map<dynamic, dynamic>>()
              .where((o) => o["category"] == category)
              .firstOrNull
        : null;
    if (option != null) {
      final values = _each(option["options"], "value");
      if (option["currentValue"] == value) return;
      if (values.contains(value)) {
        await _request("session/set_config_option", {
          "sessionId": _session,
          "configId": option["id"],
          "value": value,
        });
        return;
      }
      if (required) _refuse(category, value, values);
      return;
    }
    final models = opened["models"];
    if (!required || models is! Map) {
      if (required && !byEnvironment) {
        logFailure("llm", "$name offers no choice of $category");
      }
      return;
    }
    if (models["currentModelId"] == value) return;
    final ids = _each(models["availableModels"], "modelId");
    if (!ids.contains(value)) _refuse(category, value, ids);
    await _request("session/set_model", {
      "sessionId": _session,
      "modelId": value,
    });
  }

  static List<String> _each(Object? list, String key) => [
    if (list is List)
      for (final item in list.whereType<Map<dynamic, dynamic>>())
        "${item[key]}",
  ];

  Never _refuse(String category, String value, List<String> offered) =>
      throw LlmException(
        "It offers no $category $value, only ${offered.join(", ")}.",
      );

  /// A bridge's `mcpServers` entry as ACP takes one: named, and its headers
  /// a list of name and value.
  static Map<String, dynamic> serverOf(Map<String, dynamic> config) => {
    "type": "http",
    "name": McpToolRoutes.serverName,
    "url": config["url"],
    "headers": [
      for (final MapEntry(:key, :value)
          in (config["headers"] as Map? ?? const {}).entries)
        {"name": "$key", "value": "$value"},
    ],
  };

  @override
  List<String> get held => [..._reported.keys];

  @override
  bool takes(List<LlmMessage> rest) => !_turnOpen && super.takes(rest);

  @override
  void answer(List<LlmMessage> results) {
    final out = current!;
    for (final chunk in _late) {
      out.add(chunk);
    }
    _late.clear();
    for (final result in results) {
      _reported.remove(result.toolCallId)!.answer(result);
    }
    _handOutSoon();
  }

  @override
  void begin(List<LlmMessage> rest) {
    _turnOpen = true;
    // A prompt turn runs as long as the work does.
    _request("session/prompt", {
      "sessionId": _session,
      "prompt": _prompt(rest),
    }, within: null).then(
      _turnEnded,
      onError: (Object e) {
        _turnEnded(null);
        end(error: e);
      },
    );
  }

  /// [rest] as a prompt's content. A fresh session handed a history is told
  /// it as a transcript, with the trailing user turns as themselves; the
  /// system text goes first where the session could not take it.
  List<Map<String, dynamic>> _prompt(List<LlmMessage> rest) {
    final (:history, :tail) = splitTail(rest);
    final images = _capability("promptCapabilities")["image"] == true;
    Map<String, dynamic> text(String text) => {"type": "text", "text": text};
    final system = !_systemSent && spec.system.isNotEmpty;
    _systemSent = true;
    return [
      if (system) text("<system>\n${spec.system}\n</system>"),
      if (history.isNotEmpty) text(transcriptOf(history)),
      for (final message in tail) ...[
        text(inlineText(message)),
        for (final file in message.attachments)
          if (file.isImage && images)
            {"type": "image", "mimeType": file.mimeType, "data": file.base64}
          else if (file.isBlock)
            text("(attached: ${file.filename}, ${file.mimeType})"),
      ],
      if (tail.isEmpty) text(carryOn),
    ];
  }

  @override
  void line(Map<String, dynamic> message) {
    final method = message["method"] as String?;
    final id = message["id"];
    final params = message["params"];
    if (method == null) {
      _answered(id, message);
    } else if (id != null) {
      _asked(id, method, params is Map<String, dynamic> ? params : const {});
    } else if (method == "session/update" && params is Map) {
      final update = params["update"];
      if (update is Map<String, dynamic>) _updated(update);
    }
  }

  void _answered(Object? id, Map<String, dynamic> message) {
    final waiting = _waiting.remove(id);
    if (waiting == null) return;
    final error = message["error"];
    if (error != null) {
      waiting.completeError(AcpRefused.of(error));
    } else {
      waiting.complete(message["result"]);
    }
  }

  /// A request from the agent. A permission is for one of its own tools —
  /// Entoli's are let through by the subclass's flags — and is refused;
  /// anything else is not Entoli's to answer, there being nobody to ask.
  void _asked(Object id, String method, Map<String, dynamic> params) {
    if (method == "session/request_permission") {
      final options = params["options"];
      final reject = options is List
          ? options
                .whereType<Map<dynamic, dynamic>>()
                .where(
                  (o) =>
                      o["kind"] == "reject_once" ||
                      o["kind"] == "reject_always",
                )
                .firstOrNull
          : null;
      write({
        "jsonrpc": "2.0",
        "id": id,
        "result": {
          "outcome": reject == null
              ? {"outcome": "cancelled"}
              : {"outcome": "selected", "optionId": reject["optionId"]},
        },
      });
      return;
    }
    write({
      "jsonrpc": "2.0",
      "id": id,
      "error": {"code": -32601, "message": "Entoli does not answer $method"},
    });
  }

  void _updated(Map<String, dynamic> update) {
    switch (update["sessionUpdate"]) {
      case "agent_message_chunk":
        if (_textOf(update) case final text?) {
          _say(_text, text, LlmTextChunk.new);
        }
      case "agent_thought_chunk":
        if (_textOf(update) case final text?) {
          _say(_reasoning, text, LlmReasoningChunk.new);
        }
      case "usage_update":
        // What the conversation fills of the window, which is what
        // compaction reads a reply's input as.
        if (update["used"] case final num used) {
          _usage = LlmUsage(inputTokens: used.toInt(), outputTokens: 0);
        }
    }
  }

  static String? _textOf(Map<String, dynamic> update) =>
      switch (update["content"]) {
        {"type": "text", "text": final String text} => text,
        _ => null,
      };

  /// Adds [delta] to [said] and streams it, where an exchange is open; held
  /// for the next where the turn is open on calls handed out. Output with no
  /// turn open is the agent going on without Entoli's loop.
  void _say(StringBuffer said, String delta, LlmChunk Function(String) chunk) {
    final out = current;
    said.write(delta);
    if (out != null) return out.add(chunk(delta));
    if (_turnOpen && _reported.isNotEmpty) return _late.add(chunk(delta));
    strayed();
  }

  /// A call from the agent over the bridge: queued for the reply it ends.
  void _held(HeldToolCall call) {
    if (!alive) {
      call.fail(HeldToolCall.stopped);
      return;
    }
    _queued["acp_${_tag}_${++_nextCall}"] = call;
    _handOutSoon();
  }

  /// The prompt turn's end, with its response where it answered one.
  void _turnEnded(Object? result) {
    _turnOpen = false;
    _dropHeld();
    _late.clear();
    if (result is! Map) return;
    final stop = switch (result["stopReason"]) {
      "max_tokens" => LlmStop.truncated,
      "refusal" => LlmStop.refused,
      "max_turn_requests" || "cancelled" => LlmStop.unfinished,
      _ => LlmStop.answered,
    };
    end(
      last: LlmCompletion(stop: stop, usage: _usage, message: _reply(const [])),
    );
  }

  /// Hands out the calls that have arrived, once whatever else arrived with
  /// them has been read: calls made together are one reply.
  void _handOutSoon() {
    if (current == null) return;
    Timer.run(() {
      if (current == null || _queued.isEmpty) return;
      final calls = {..._queued};
      _queued.clear();
      _reported.addAll(calls);
      end(
        last: LlmCompletion(
          stop: LlmStop.toolUse,
          usage: _usage,
          message: _reply([
            for (final MapEntry(key: id, value: call) in calls.entries)
              LlmToolCall(
                id: id,
                name: call.name,
                argumentsJson: jsonEncode(call.arguments ?? const {}),
              ),
          ]),
        ),
      );
    });
  }

  LlmMessage _reply(List<LlmToolCall> calls) => LlmMessage(
    role: LlmRole.assistant,
    text: _text.toString(),
    reasoning: _reasoning.isEmpty ? null : _reasoning.toString(),
    toolCalls: calls,
  );

  /// [method] asked, its answer waited on for [within]; null waits as long
  /// as it takes.
  Future<Object?> _request(
    String method,
    Map<String, dynamic> params, {
    Duration? within = _answerWithin,
  }) {
    if (!alive) return Future.error(const LlmException("The program is gone"));
    final id = ++_nextId;
    final done = Completer<Object?>();
    _waiting[id] = done;
    write({"jsonrpc": "2.0", "id": id, "method": method, "params": params});
    if (within == null) return done.future;
    return done.future.timeout(
      within,
      onTimeout: () {
        _waiting.remove(id);
        throw LlmException("It did not answer $method");
      },
    );
  }

  /// Clears what the exchange has said, with it.
  @override
  void end({LlmChunk? last, Object? error}) {
    _text.clear();
    _reasoning.clear();
    _usage = null;
    super.end(last: last, error: error);
  }

  @override
  void gone(String reason) {
    for (final waiting in _waiting.values) {
      waiting.completeError(LlmException(reason));
    }
    _waiting.clear();
  }

  @override
  Future<void> release() async {
    _dropHeld();
    await _bridge?.close();
  }

  void _dropHeld() {
    for (final call in [..._queued.values, ..._reported.values]) {
      call.fail(HeldToolCall.stopped);
    }
    _queued.clear();
    _reported.clear();
  }
}
