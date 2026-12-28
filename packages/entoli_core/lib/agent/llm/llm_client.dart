import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../../model/app_settings.dart";
import "../../model/provider_usage.dart";

/// The conversation as a provider sees it, deliberately not the domain
/// `Message`: this goes over the wire, and a tool result is a message here, a
/// part there.
enum LlmRole { system, user, assistant, tool }

/// An id for a tool call whose provider sent none. Unique across the
/// conversation, not the message: a call's id names a sub-agent for good.
String freshCallId(String prefix) =>
    "${prefix}_${const Uuid().v4().replaceAll("-", "").substring(0, 24)}";

class LlmToolCall {
  const LlmToolCall({
    required this.id,
    required this.name,
    required this.argumentsJson,
    this.signature,
  });

  final String id;
  final String name;
  final String argumentsJson;

  /// Gemini's thought signature for the call, which it rejects the call's
  /// replay without. See [ToolCall.signature].
  final String? signature;

  /// By field: the session's wordings are built twice over the same records,
  /// and parity checks between them compare these by value.
  @override
  bool operator ==(Object other) =>
      other is LlmToolCall &&
      id == other.id &&
      name == other.name &&
      argumentsJson == other.argumentsJson &&
      signature == other.signature;

  @override
  int get hashCode => Object.hash(id, name, argumentsJson, signature);
}

/// A file the user attached, as the provider takes it: text is inlined into the
/// prompt, an image or PDF goes as its own block, and anything else is named.
class LlmAttachment {
  LlmAttachment({
    required this.filename,
    required this.mimeType,
    required this.bytes,
  });

  final String filename;
  final String mimeType;
  final Uint8List bytes;

  bool get isImage => mimeType.startsWith("image/");

  bool get isPdf => mimeType == "application/pdf";

  /// Sent as a block of its own rather than folded into the text.
  bool get isBlock => isImage || isPdf;

  /// Roughly: page objects counted in the raw bytes. One kept in a compressed
  /// object stream is invisible to this, so a file showing none is guessed at
  /// a page per 100 KB instead.
  late final int pdfPages = () {
    final pages = _pageObjects(bytes);
    return pages > 0 ? pages : bytes.length ~/ 100000 + 1;
  }();

  bool get isText =>
      mimeType.startsWith("text/") || mimeType == "application/json";

  /// Encoded once and kept, since every step of every later turn resends the
  /// whole conversation and would otherwise re-encode the same megabytes.
  late final String base64 = base64Encode(bytes);

  /// The file as a `data:` URL, the way an image is inlined into a request.
  String get dataUrl => "data:$mimeType;base64,$base64";

  late final String asText = utf8.decode(bytes, allowMalformed: true);

  /// By field, as [LlmToolCall]'s — the bytes read back from the same file
  /// are the same bytes, two instances or not.
  @override
  bool operator ==(Object other) =>
      other is LlmAttachment &&
      filename == other.filename &&
      mimeType == other.mimeType &&
      const ListEquality<int>().equals(bytes, other.bytes);

  @override
  int get hashCode =>
      Object.hash(filename, mimeType, const ListEquality<int>().hash(bytes));
}

/// `/Type /Page` and not `/Pages`, over the bytes as they are: a decode
/// would copy the whole file to find a few dozen markers.
int _pageObjects(Uint8List bytes) {
  const type = [0x2f, 0x54, 0x79, 0x70, 0x65]; // /Type
  const page = [0x2f, 0x50, 0x61, 0x67, 0x65]; // /Page
  bool at(int i, List<int> word) {
    if (i + word.length > bytes.length) return false;
    for (var k = 0; k < word.length; k++) {
      if (bytes[i + k] != word[k]) return false;
    }
    return true;
  }

  var count = 0;
  for (var i = bytes.indexOf(0x2f); i >= 0; i = bytes.indexOf(0x2f, i + 1)) {
    if (!at(i, type)) continue;
    var j = i + type.length;
    while (j < bytes.length &&
        const [0x20, 0x0a, 0x0d, 0x09].contains(bytes[j])) {
      j++;
    }
    if (!at(j, page)) continue;
    final next = j + page.length;
    final letter =
        next < bytes.length &&
        (bytes[next] | 0x20) >= 0x61 &&
        (bytes[next] | 0x20) <= 0x7a;
    if (!letter) count++;
  }
  return count;
}

class LlmMessage {
  const LlmMessage({
    required this.role,
    this.text = "",
    this.toolCalls = const [],
    this.toolCallId,
    this.reasoning,
    this.reasoningSignature,
    this.attachments = const [],
    this.skill,
  });

  final LlmRole role;
  final String text;
  final List<LlmToolCall> toolCalls;

  /// Set on a [LlmRole.tool] message: which call it answers.
  final String? toolCallId;

  /// What the model thought before replying, kept because Anthropic rejects a
  /// tool-use turn whose thinking was dropped; [reasoningSignature] is what it
  /// checks that against.
  final String? reasoning;
  final String? reasoningSignature;

  final List<LlmAttachment> attachments;

  /// The skill a user message sent as `/name`, whose words [text] holds.
  /// Never sent to a provider.
  final String? skill;

  LlmMessage copyWith({
    String? text,
    List<LlmToolCall>? toolCalls,
    List<LlmAttachment>? attachments,
  }) => LlmMessage(
    role: role,
    text: text ?? this.text,
    toolCalls: toolCalls ?? this.toolCalls,
    toolCallId: toolCallId,
    reasoning: reasoning,
    reasoningSignature: reasoningSignature,
    attachments: attachments ?? this.attachments,
    skill: skill,
  );
}

/// The system messages as one standing prompt, the join Anthropic's `system`
/// parameter and the Apple bridge's instructions both make.
String joinedSystemText(List<LlmMessage> messages) => [
  for (final message in messages)
    if (message.role == LlmRole.system && message.text.isNotEmpty) message.text,
].join("\n\n");

class LlmTool {
  const LlmTool({
    required this.name,
    required this.description,
    required this.schema,
  });

  final String name;
  final String description;
  final Map<String, dynamic> schema;
}

/// Streamed output; [LlmCompletion] closes the turn with the assembled message,
/// so a provider that streams nothing still reports one.
sealed class LlmChunk {
  const LlmChunk();
}

class LlmTextChunk extends LlmChunk {
  const LlmTextChunk(this.text);
  final String text;
}

class LlmReasoningChunk extends LlmChunk {
  const LlmReasoningChunk(this.text);
  final String text;
}

/// The signature Anthropic stamps a thinking block with; its own chunk because
/// it arrives while the block is still open.
class LlmReasoningSignature extends LlmChunk {
  const LlmReasoningSignature(this.signature);
  final String signature;
}

/// How far the provider has got through the prompt, before it has generated
/// anything at all: llama.cpp's `prompt_progress`, since prefill on a phone is
/// minutes. [cache] is the part of [total] already in the KV cache, which is
/// why a second turn starts most of the way through.
class LlmPromptProgress extends LlmChunk {
  const LlmPromptProgress({
    required this.processed,
    required this.total,
    required this.cache,
  });

  final int processed;
  final int total;
  final int cache;

  /// Null where the provider said the prompt was empty, rather than a division
  /// by zero or a confident 100%.
  double? get fraction =>
      total <= 0 ? null : (processed / total).clamp(0.0, 1.0);
}

/// Why a reply ended, in one vocabulary whatever the provider calls it; an
/// unknown word is logged and read as [answered].
enum LlmStop {
  answered,

  toolUse,

  /// Cut off at the output limit, mid-thought or mid-call.
  truncated,

  /// The provider withheld the reply or the model refused it.
  refused,

  /// The model ended with no tool call on words it marked as not its answer;
  /// only a provider that labels its words says this — Codex, whose messages
  /// carry a `phase`.
  unfinished,
}

class LlmCompletion extends LlmChunk {
  const LlmCompletion({
    required this.message,
    this.stop = LlmStop.answered,
    this.usage,
  });

  final LlmMessage message;

  /// Why the reply ended; [LlmStop.truncated] is cut off mid-thought, which
  /// reads as a missing tool call and would otherwise be blamed on the model.
  final LlmStop stop;

  /// What the provider said the request cost, where it did; the auto-compact
  /// threshold reads it, and null leaves the estimate to stand in.
  final LlmUsage? usage;
}

/// What a provider said one request and its answer cost. The cached parts ride
/// apart from [inputTokens] and are added back in [totalInputTokens], so a host
/// counting them inside its prompt (OpenAI's shape) subtracts them first and
/// one naming them on their own (Anthropic) does not.
class LlmUsage {
  const LlmUsage({
    required this.inputTokens,
    required this.outputTokens,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
  });

  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;

  /// What the request put in front of the model, cached tokens included —
  /// they occupy the context window whether or not they cost anything.
  int get totalInputTokens => inputTokens + cacheReadTokens + cacheWriteTokens;

  int get contextTokens => totalInputTokens + outputTokens;
}

/// A provider said no. [retryable] is the difference between waiting and
/// giving up: a rate limit clears, a bad key does not.
class LlmException implements Exception {
  const LlmException(
    this.message, {
    this.statusCode,
    this.retryable = false,
    this.provider,
  });

  final String message;
  final int? statusCode;
  final bool retryable;

  /// The provider that said it, as `LlmProvider.named` names it; null until
  /// the error has left one.
  final String? provider;

  LlmException from(String provider) => LlmException(
    message,
    statusCode: statusCode,
    retryable: retryable,
    provider: provider,
  );

  @override
  String toString() => [
    ?provider,
    if (statusCode != null) "HTTP $statusCode",
    message,
  ].join(": ");
}

/// Any other failure out of a provider's client, named the same way. Not an
/// [LlmException], so it is still the bug it was rather than a provider's no.
class ProviderFailure implements Exception {
  const ProviderFailure(this.provider, this.error);

  final String provider;
  final Object error;

  @override
  String toString() => "$provider: $error";
}

/// A client that says whose a failure is: a provider's client, which names
/// it as that provider's.
abstract interface class NamesFailures {
  Object named(Object error);
}

extension FailureOf on LlmClient {
  /// [error] named as this client's, where it names its failures.
  Object named(Object error) => switch (this) {
    final NamesFailures client => client.named(error),
    _ => error,
  };
}

/// How long a reply may be, as the facts behind it rather than one number,
/// since each client decides what its API is sent.
class LlmOutputLimit {
  /// The bare default, which a request with no turn behind it — a title, a
  /// classifier's verdict — runs under.
  const LlmOutputLimit({
    this.length = AppSettings.defaultResponseLength,
    this.capped = false,
    this.modelLimit,
  });

  /// The user's Maximum response length: the cap where [capped], and the
  /// fallback for a model with no known limit where not.
  final int length;

  /// Whether every reply is held to [length], over the model's own limit.
  final bool capped;

  /// What models.dev says this model can write in one reply, where it says.
  final int? modelLimit;

  /// The most the reply may run to where a client must name a number: the
  /// cap, else the model's own, else the fallback.
  int get tokens => capped ? length : modelLimit ?? length;

  /// The user's cap, where they set one: what a client sends that would
  /// otherwise leave the length to the model.
  int? get cap => capped ? length : null;

  /// Whether [tokens] is a guess rather than the cap or the model's own — a
  /// client that gives thinking its own room on top does so only here.
  bool get isFallback => !capped && modelLimit == null;
}

abstract class LlmClient {
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  });

  void close();
}

/// One answer, with no tools and nothing streamed, within [timeout], trimmed,
/// or null where none came; the timeout is on the stream, since a timed-out
/// future leaves the response being read to nobody.
extension OneCompletion on LlmClient {
  Future<String?> complete(
    List<LlmMessage> messages, {
    required String model,
    required Duration timeout,
  }) async {
    final List<LlmChunk> chunks;
    try {
      chunks = await stream(messages, model: model).timeout(timeout).toList();
    } on TimeoutException catch (e, trace) {
      // Raised here rather than by the client, so it is named here.
      Error.throwWithStackTrace(named(e), trace);
    }
    return chunks.whereType<LlmCompletion>().lastOrNull?.message.text.trim();
  }
}

/// A client that learns how much of an allowance is spent from the replies it
/// receives, where its provider has nothing to ask.
abstract interface class ReportsUsage {
  /// What the last reply said, while it is still true. Empty before one.
  List<ProviderUsage> get reportedUsage;
}

/// Clients kept by name, rebuilt when what they were built from changes, and
/// closed on eviction since a dropped `http.Client` holds its connections until
/// the isolate ends; [signature] is whatever "still the same client" means.
class LlmClientCache {
  final _entries = <String, ({String signature, LlmClient client})>{};

  LlmClient of(String name, String signature, LlmClient Function() build) {
    final cached = _entries[name];
    if (cached != null && cached.signature == signature) return cached.client;
    cached?.client.close();
    final client = build();
    _entries[name] = (signature: signature, client: client);
    return client;
  }

  /// The client already built under [name] for [signature], without building
  /// one.
  LlmClient? peek(String name, String signature) {
    final cached = _entries[name];
    return cached?.signature == signature ? cached!.client : null;
  }

  void close() {
    for (final entry in _entries.values) {
      entry.client.close();
    }
    _entries.clear();
  }
}
