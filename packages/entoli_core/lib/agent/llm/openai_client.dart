import "dart:async";
import "dart:convert";
import "dart:math";
import "dart:typed_data";

import "package:flutter/foundation.dart" show protected;
import "package:http/http.dart" as http;
import "package:http_parser/http_parser.dart" show MediaType;

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/voice.dart";
import "http_stream.dart";
import "llm_client.dart";
import "realtime_session.dart";
import "realtime_transcription.dart";

/// `/chat/completions` — OpenAI's shape, and everything that copied it; the
/// base URL and key are all that differ, and a host that bends the shape is a
/// subclass overriding the protected hooks.
class OpenAiClient implements LlmClient {
  OpenAiClient({
    required this.baseUrl,
    this.apiKey,
    this.returnProgress = false,
    this.reasoningFieldOf,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final Uri baseUrl;
  final String? apiKey;

  /// Ask for `prompt_progress` frames, llama.cpp's own extension, so off unless
  /// the endpoint is known to be one; strict hosts reject unknown fields.
  final bool returnProgress;

  /// The assistant-message field a model's earlier reasoning goes back to it
  /// in, or null for one it is not sent on; a thinking model that interleaves
  /// reasoning with tool calls reads its own earlier thoughts on every step.
  final String? Function(String model, {required bool tools})? reasoningFieldOf;

  final http.Client _http;

  @protected
  http.Client get httpClient => _http;

  Map<String, String> get _auth => authOf(apiKey);

  static Map<String, String> authOf(String? apiKey) => {
    if (apiKey != null && apiKey.isNotEmpty) "authorization": "Bearer $apiKey",
  };

  Map<String, String> get _headers => {
    "content-type": "application/json",
    "accept": "text/event-stream",
    ..._auth,
  };

  @override
  void close() => _http.close();

  /// What a refused request reports, for a host whose status means more than
  /// its message says.
  @protected
  LlmException refused(LlmException e) => e;

  /// Put on the first tool call of a replayed reply that carries no signature
  /// of its own, for a host that refuses one unsigned. Null sends none.
  @protected
  String? get unsignedCallSignature => null;

  /// The headers a reply arrived with, for a host that says something on
  /// them worth keeping — a `RateLimitClient`'s limits. Called before the
  /// body is read.
  @protected
  void responded(Map<String, String> headers) {}

  /// [id], a tool call's, as this host is sent it. A host that holds ids to
  /// a shape of its own rewrites one made elsewhere, the same way each time.
  @protected
  String callIdOf(String id) => id;

  /// Whether the request asks for usage on the last frame, which a host
  /// refusing `stream_options` sends unasked.
  @protected
  bool get asksUsage => true;

  /// [effort] as this host's `reasoning_effort` takes it; null sends none.
  @protected
  String? reasoningEffortOf(String? effort) => effort;

  /// Whether a replayed tool call carries Gemini's signature, a field a
  /// strict host refuses.
  @protected
  bool get sendsCallSignatures => true;

  /// The field a reply's length is capped by. The shape's own is
  /// `max_tokens`; a host that renamed it overrides this.
  @protected
  String get maxTokensField => "max_tokens";

  /// The shape's `finish_reason` as an [LlmStop]. A host that words it
  /// differently overrides this.
  @protected
  LlmStop stopOf(String? reason) {
    switch (reason) {
      case "stop" || null:
        return LlmStop.answered;
      case "tool_calls" || "function_call":
        return LlmStop.toolUse;
      case "length":
        return LlmStop.truncated;
      case "content_filter":
        return LlmStop.refused;
      default:
        logFailure("llm", "unknown finish_reason $reason from $baseUrl");
        return LlmStop.answered;
    }
  }

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    final response = await postStream(
      _http,
      under(baseUrl, "chat/completions"),
      headers: _headers,
      body: {
        "model": model,
        "messages": _encodeAll(
          mergeLeadingSystem(messages),
          reasoningField: reasoningFieldOf?.call(
            model,
            tools: tools.isNotEmpty,
          ),
        ),
        "stream": true,
        // Ask for the usage object on the final frame, which the shape sends
        // only when asked; a gateway that drops the field degrades to no usage.
        if (asksUsage) "stream_options": {"include_usage": true},
        if (returnProgress) "return_progress": true,
        if (tools.isNotEmpty) ...{
          "tools": tools.map(_encodeTool).toList(),
          "tool_choice": "auto",
        },
        "temperature": ?temperature,
        "reasoning_effort": ?reasoningEffortOf(reasoningEffort),
        // Only the user's cap: unasked, the model writes to its own limit,
        // which this shape lets it — there is no number to guess.
        maxTokensField: ?outputLimit.cap,
      },
    ).onError<LlmException>((e, _) => throw refused(e));
    responded(response.headers);

    final text = StringBuffer();
    final reasoning = StringBuffer();
    final calls = <_PartialCall>[];
    // The call each stream index is currently adding to.
    final open = <int, _PartialCall>{};
    final images = <LlmAttachment>[];
    String? finishReason;
    LlmUsage? usage;

    await for (final payload in decodeSse(response.stream)) {
      if (payload == "[DONE]") break;
      final Map<String, dynamic> event;
      try {
        event = jsonDecode(payload) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      // Some gateways report a mid-stream failure as a frame rather than a
      // status code, which would otherwise look like an empty reply.
      final error = event["error"];
      if (error != null) {
        throw LlmException(
          error is Map ? "${error["message"] ?? error}" : "$error",
        );
      }

      // Its own frame rather than something on a delta: it arrives while the
      // prompt is still being read, so there are no choices on it at all and
      // the check below would drop it.
      final progress = event["prompt_progress"];
      if (progress is Map<String, dynamic>) {
        yield LlmPromptProgress(
          processed: (progress["processed"] as num?)?.toInt() ?? 0,
          total: (progress["total"] as num?)?.toInt() ?? 0,
          cache: (progress["cache"] as num?)?.toInt() ?? 0,
        );
      }

      final choices = event["choices"];
      // The usage object rides the final frame, often with `choices` empty,
      // so it is read before the guard that skips such a frame.
      final rawUsage = event["usage"];
      if (rawUsage is Map<String, dynamic>) {
        final promptTokens = (rawUsage["prompt_tokens"] as num?)?.toInt();
        final completionTokens = (rawUsage["completion_tokens"] as num?)
            ?.toInt();
        if (promptTokens != null || completionTokens != null) {
          final details =
              rawUsage["prompt_tokens_details"] as Map<String, dynamic>?;
          final prompt = max(0, promptTokens ?? 0);
          // prompt_tokens counts the cached part too, which LlmUsage adds back
          // to get the whole prompt; held to the prompt it came in, a host
          // counting more cached tokens than it sent cannot inflate the total.
          final cached = ((details?["cached_tokens"] as num?)?.toInt() ?? 0)
              .clamp(0, prompt);
          usage = LlmUsage(
            inputTokens: prompt - cached,
            outputTokens: completionTokens ?? 0,
            cacheReadTokens: cached,
          );
        }
      }
      if (choices is! List || choices.isEmpty) continue;
      final choice = choices.first as Map<String, dynamic>;
      finishReason = choice["finish_reason"] as String? ?? finishReason;

      final delta = choice["delta"] as Map<String, dynamic>?;
      if (delta == null) continue;

      final content = delta["content"];
      if (content is String && content.isNotEmpty) {
        text.write(content);
        yield LlmTextChunk(content);
      }

      // `reasoning_content` is DeepSeek's and ollama's, `reasoning` is
      // OpenRouter's. Neither is in the OpenAI spec, so both are checked.
      final thought = delta["reasoning_content"] ?? delta["reasoning"];
      if (thought is String && thought.isNotEmpty) {
        reasoning.write(thought);
        yield LlmReasoningChunk(thought);
      }

      images.addAll(imagesIn(delta["images"], start: images.length));

      final toolCalls = delta["tool_calls"];
      if (toolCalls is List) {
        for (final raw in toolCalls) {
          if (raw is! Map<String, dynamic>) continue;
          final index = (raw["index"] as num?)?.toInt() ?? 0;
          final id = raw["id"] is String ? raw["id"] as String : null;
          // Gemini sends parallel calls whole, one per frame, each at index 0
          // with its own id: a new id at a taken index is a new call, or
          // their arguments run together into something no tool parses.
          var call = open[index];
          if (call == null ||
              (id != null && call.id != null && call.id != id)) {
            call = open[index] = _PartialCall();
            calls.add(call);
          }
          if (id != null) call.id = id;
          call.signature ??= _thoughtSignature(raw);
          final function = raw["function"] as Map<String, dynamic>?;
          if (function == null) continue;
          if (function["name"] is String) {
            call.name = function["name"] as String;
          }
          // Arguments stream a character at a time; only the whole of it parses.
          if (function["arguments"] is String) {
            call.arguments.write(function["arguments"] as String);
          }
        }
      }
    }

    yield LlmCompletion(
      stop: stopOf(finishReason),
      usage: usage,
      message: LlmMessage(
        role: LlmRole.assistant,
        text: text.toString(),
        reasoning: reasoning.isEmpty ? null : reasoning.toString(),
        attachments: images,
        toolCalls: [
          for (final call in calls)
            LlmToolCall(
              id: call.id ?? freshCallId("call"),
              name: call.name ?? "",
              argumentsJson: call.arguments.toString(),
              signature: call.signature,
            ),
        ],
      ),
    );
  }

  /// One image from [prompt], drawn after [references] where given: OpenAI's
  /// own image models answer only the Images API (`images/edits` for a
  /// reference), and everything else that makes images through this shape
  /// answers `/chat/completions` asked for the image modality.
  Future<List<LlmAttachment>> generateImage(
    String prompt, {
    required String model,
    String? quality,
    List<LlmAttachment> references = const [],
  }) async {
    final route = _ImageRoute.of(model);
    switch (route) {
      case _ImageRoute.chat:
        return _chatImage(prompt, model: model, references: references);
      case _ImageRoute.dallE when references.isNotEmpty:
        throw UnsupportedError(
          "$model takes no reference image; pick a gpt-image model in "
          "Settings > Image Generation, or leave references out.",
        );
      case _ImageRoute.gptImage when references.isNotEmpty:
        return _edit(
          prompt,
          model: model,
          quality: quality,
          images: references,
        );
      case _ImageRoute.dallE || _ImageRoute.gptImage:
        break;
    }
    final dallE = route == _ImageRoute.dallE;
    final json = await postJson(
      _http,
      under(baseUrl, "images/generations"),
      headers: _auth,
      body: {
        "model": model,
        "prompt": prompt,
        // gpt-image always answers base64 and rejects the field.
        if (dallE) "response_format": "b64_json",
        // DALL·E has two grades rather than three.
        if (quality != null)
          "quality": dallE ? (quality == "high" ? "hd" : "standard") : quality,
      },
    );
    return json is Map<String, dynamic> ? _imagesIn(json) : const [];
  }

  Future<List<LlmAttachment>> _chatImage(
    String prompt, {
    required String model,
    required List<LlmAttachment> references,
  }) async {
    final json = await postJson(
      _http,
      under(baseUrl, "chat/completions"),
      headers: _auth,
      body: {
        "model": model,
        "messages": [
          {
            "role": "user",
            "content": references.isEmpty
                ? prompt
                : [
                    {"type": "text", "text": prompt},
                    ...references.map(_block),
                  ],
          },
        ],
        "modalities": ["image", "text"],
      },
    );
    if (json is! Map<String, dynamic>) return const [];
    final choices = json["choices"];
    if (choices is! List || choices.isEmpty) return const [];
    final message = (choices.first as Map)["message"];
    return message is Map ? imagesIn(message["images"]) : const [];
  }

  Future<List<LlmAttachment>> _edit(
    String prompt, {
    required String model,
    required String? quality,
    required List<LlmAttachment> images,
  }) async {
    final request =
        http.MultipartRequest("POST", under(baseUrl, "images/edits"))
          ..headers.addAll(_auth)
          ..fields["model"] = model
          ..fields["prompt"] = prompt;
    if (quality != null) request.fields["quality"] = quality;
    for (final image in images) {
      request.files.add(
        http.MultipartFile.fromBytes(
          "image[]",
          image.bytes,
          filename: image.filename,
          contentType: MediaType.parse(image.mimeType),
        ),
      );
    }
    final response = await sendChecked(_http, request);
    final json = jsonDecode(await response.stream.bytesToString());
    return json is Map<String, dynamic> ? _imagesIn(json) : const [];
  }

  /// The Images API's answer, always base64 PNG here.
  static List<LlmAttachment> _imagesIn(Map<String, dynamic> json) {
    final data = json["data"];
    return [
      if (data is List)
        for (final (i, item) in data.indexed)
          if (item is Map && item["b64_json"] is String)
            LlmAttachment(
              filename: "image-$i.png",
              mimeType: "image/png",
              bytes: base64Decode(item["b64_json"] as String),
            ),
    ];
  }

  /// What [wav] says, through `/audio/transcriptions`; [context] is what was
  /// written before it.
  Future<String> transcribe(
    Uint8List wav, {
    required String model,
    String? context,
  }) async {
    final request =
        http.MultipartRequest("POST", under(baseUrl, "audio/transcriptions"))
          ..headers.addAll(_auth)
          ..fields["model"] = model
          ..fields["response_format"] = "json"
          ..files.add(
            http.MultipartFile.fromBytes("file", wav, filename: "speech.wav"),
          );
    if (context != null) addContext(request, context);
    final response = await sendChecked(_http, request);
    final json = jsonDecode(await response.stream.bytesToString());
    return json is Map && json["text"] is String ? json["text"] as String : "";
  }

  /// Puts [context] on a transcription's [request], as this API takes it.
  @protected
  void addContext(http.MultipartRequest request, String context) =>
      request.fields["prompt"] = context;

  /// A live conversation with [model] through [devices]; [transcriber] is what
  /// writes the user's words down, and null asks for OpenAI's usual one.
  LiveSession converse(
    LiveDevices devices, {
    required String model,
    String? transcriber,
    String? voice,
  }) => RealtimeSession(
    devices.call(),
    model: model,
    transcriber: transcriber ?? "whisper-1",
    voice: voice,
    client: _http,
    baseUrl: baseUrl,
    headers: _auth,
  );

  /// [model] writing down what it hears through [devices] as it is said.
  /// [context] as for [transcribe].
  StreamingSession listen(
    LiveDevices devices, {
    required String model,
    String? context,
  }) => RealtimeTranscription(
    devices.call(),
    model: model,
    context: context,
    client: _http,
    baseUrl: baseUrl,
    headers: _auth,
  );

  /// [text] spoken through `/audio/speech`; WAV is asked for, since every
  /// player here takes it, and [voice] is the provider's own name or left out.
  Future<Uint8List> speak(
    String text, {
    required String model,
    String? voice,
  }) async {
    final response = await postStream(
      _http,
      under(baseUrl, "audio/speech"),
      headers: {"content-type": "application/json", ..._auth},
      body: {
        "model": model,
        "input": text,
        "voice": ?voice,
        "response_format": "wav",
      },
    );
    return response.stream.toBytes();
  }

  Map<String, dynamic> _encodeTool(LlmTool tool) => {
    "type": "function",
    "function": {
      "name": tool.name,
      "description": tool.description,
      "parameters": tool.schema,
    },
  };

  /// A tool message takes text alone, so the images and PDFs on a run of
  /// results go in one user message straight after it.
  List<Map<String, dynamic>> _encodeAll(
    List<LlmMessage> messages, {
    String? reasoningField,
  }) {
    final out = <Map<String, dynamic>>[];
    final files = <LlmAttachment>[];
    for (final (i, message) in messages.indexed) {
      out.add(_encodeMessage(message, reasoningField: reasoningField));
      if (message.role == LlmRole.tool) {
        files.addAll(message.attachments.where((a) => a.isBlock));
      }
      final runEnds =
          i + 1 == messages.length || messages[i + 1].role != LlmRole.tool;
      if (files.isNotEmpty && runEnds) {
        out.add({
          "role": "user",
          "content": [
            {
              "type": "text",
              "text": "The files the tool results above returned.",
            },
            ...files.map(_block),
          ],
        });
        files.clear();
      }
    }
    return out;
  }

  Map<String, dynamic> _block(LlmAttachment file) => file.isPdf
      ? {
          "type": "file",
          "file": {
            "filename": file.filename,
            "file_data": "data:application/pdf;base64,${file.base64}",
          },
        }
      : {
          "type": "image_url",
          "image_url": {"url": file.dataUrl},
        };

  Map<String, dynamic> _encodeMessage(
    LlmMessage message, {
    String? reasoningField,
  }) {
    switch (message.role) {
      case LlmRole.tool:
        return {
          "role": "tool",
          "tool_call_id": callIdOf(message.toolCallId ?? ""),
          "content": message.text,
        };
      case LlmRole.assistant:
        final placeholder = message.toolCalls.every((c) => c.signature == null)
            ? unsignedCallSignature
            : null;
        return {
          "role": "assistant",
          "content": message.text,
          if ((reasoningField, message.reasoning) case (
            final field?,
            final reasoning?,
          ))
            field: reasoning,
          if (message.toolCalls.isNotEmpty)
            "tool_calls": [
              for (final (i, call) in message.toolCalls.indexed)
                {
                  "id": callIdOf(call.id),
                  "type": "function",
                  "function": {
                    "name": call.name,
                    "arguments": _replayable(call.argumentsJson),
                  },
                  if (sendsCallSignatures)
                    if ((call.signature ?? (i == 0 ? placeholder : null))
                        case final signature?)
                      "extra_content": {
                        "google": {"thought_signature": signature},
                      },
                },
            ],
        };
      case LlmRole.system:
      case LlmRole.user:
        return {"role": message.role.name, "content": _encodeContent(message)};
    }
  }

  /// A plain string unless there is an image or PDF to send, since fewer
  /// compatible servers accept the array form.
  Object _encodeContent(LlmMessage message) {
    final text = inlineText(message);
    final files = message.attachments.where((a) => a.isBlock).toList();
    if (files.isEmpty) return text;
    return [
      if (text.isNotEmpty) {"type": "text", "text": text},
      ...files.map(_block),
    ];
  }
}

/// OpenRouter's `images`, on a message or a streamed delta; not in the OpenAI
/// spec, so anything that is not a data URL is skipped rather than fetched.
List<LlmAttachment> imagesIn(Object? images, {int start = 0}) {
  if (images is! List) return const [];
  final out = <LlmAttachment>[];
  for (final image in images) {
    final ref = image is Map ? image["image_url"] : null;
    final url = ref is Map ? ref["url"] : null;
    if (url is! String || !url.startsWith("data:")) continue;
    try {
      final data = UriData.parse(url);
      // `image/svg+xml` is an `.svg`.
      final ext = data.mimeType.split("/").last.split("+").first;
      out.add(
        LlmAttachment(
          filename: "image-${start + out.length}.$ext",
          mimeType: data.mimeType,
          bytes: data.contentAsBytes(),
        ),
      );
    } on FormatException {
      continue;
    }
  }
  return out;
}

/// `extra_content.google.thought_signature`, Gemini's addition to a tool call.
String? _thoughtSignature(Map<String, dynamic> call) {
  final extra = call["extra_content"];
  final google = extra is Map ? extra["google"] : null;
  final signature = google is Map ? google["thought_signature"] : null;
  return signature is String && signature.isNotEmpty ? signature : null;
}

/// [arguments] as they can go back in a request; Gemini refuses a whole request
/// over one past call whose arguments are not a JSON object, and since the log
/// keeps it, every turn after would fail too.
String _replayable(String arguments) {
  try {
    if (jsonDecode(arguments) is Map) return arguments;
  } on FormatException {
    // Below.
  }
  return "{}";
}

class _PartialCall {
  String? id;
  String? name;
  String? signature;
  final StringBuffer arguments = StringBuffer();
}

/// The system messages at the head of a request as one message: a chat template
/// renders `messages[0]` as the system block and nothing else, so the agent's
/// two would be fatal, and a blank line between them keeps the body a token
/// prefix of the rendered prompt. Done here rather than where the two are
/// built, since `promptPrefixKeys` hashes per message: merged earlier, the
/// prefill would warm a prefix no turn looks for.
List<LlmMessage> mergeLeadingSystem(List<LlmMessage> messages) {
  final head = messages.takeWhile((m) => m.role == LlmRole.system).toList();
  if (head.length < 2) return messages;
  return [
    LlmMessage(
      role: LlmRole.system,
      text: head.map((m) => m.text).where((t) => t.isNotEmpty).join("\n\n"),
      attachments: [for (final m in head) ...m.attachments],
    ),
    ...messages.skip(head.length),
  ];
}

/// The message's text with the attachments that go as no block of their own
/// folded in; text files are inlined, anything else is named so the model knows
/// to open it off disk.
String inlineText(LlmMessage message) {
  // The common case by far — every system message and every plain prompt — so
  // it does not pay for a buffer that would copy it back unchanged.
  if (message.attachments.isEmpty) return message.text;
  final buffer = StringBuffer(message.text);
  for (final attachment in message.attachments) {
    if (attachment.isBlock) continue;
    buffer.write("\n\n");
    if (attachment.isText) {
      buffer.writeln("--- ${attachment.filename} ---");
      buffer.writeln(attachment.asText);
      buffer.write("--- end of ${attachment.filename} ---");
    } else {
      buffer.write(
        "(attached: ${attachment.filename}, ${attachment.mimeType})",
      );
    }
  }
  return buffer.toString();
}

/// Which endpoint a model makes images through, told by its name.
enum _ImageRoute {
  dallE,
  gptImage,
  chat;

  static _ImageRoute of(String model) => model.startsWith("dall-e")
      ? dallE
      : model.startsWith("gpt-image")
      ? gptImage
      : chat;
}
