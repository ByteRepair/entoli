import "dart:async";
import "dart:math";

import "package:flutter/services.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/agent/llm/llm_client.dart";

/// One generation over a channel whose native half answers in frames carrying
/// the id they were asked under — `text`, `reasoning`, `toolCall`, then
/// `done` or `error` — as a stream of [LlmChunk]s.
class ChannelGeneration {
  ChannelGeneration(this.channel, {required this.label, this.onDone});

  /// One counter for the whole process: a generation id must not mean two
  /// things to one channel.
  static var _generations = 0;

  final ModelChannel channel;

  /// What the model is called in an error, after "the".
  final String label;

  /// Handed the `done` frame's arguments.
  final void Function(Map<Object?, Object?> done)? onDone;

  Stream<LlmChunk> run(String method, Map<String, Object?> arguments) async* {
    final generation = "fm${++_generations}";

    final textSoFar = StringBuffer();
    final thought = StringBuffer();
    final calls = <LlmToolCall>[];
    // The length the reply was held to: reaching it means the reply was cut
    // off there.
    final maxTokens = arguments["maxTokens"] as int?;

    LlmCompletion completion(String finish, [LlmUsage? usage]) {
      final stop = stopOf(finish);
      final reachedCap =
          maxTokens != null && usage != null && usage.outputTokens >= maxTokens;
      return LlmCompletion(
        message: LlmMessage(
          role: LlmRole.assistant,
          text: textSoFar.toString(),
          toolCalls: List.of(calls),
          reasoning: thought.isEmpty ? null : thought.toString(),
        ),
        stop: stop == LlmStop.answered && reachedCap ? LlmStop.truncated : stop,
        usage: usage,
      );
    }

    // Registered before the request goes out, so a frame the platform sent
    // early cannot fall between the request and its listener.
    final events = StreamController<MethodCall>();
    final subscription = channel.calls
        .where((call) => (call.arguments as Map?)?["id"] == generation)
        .listen(events.add, onError: events.addError);
    var finished = false;
    try {
      await channel.invokeMethod(method, {"id": generation, ...arguments});

      await for (final call in events.stream) {
        final args = call.arguments as Map?;
        switch (call.method) {
          case "text":
            final text = args?["text"] as String?;
            if (text != null && text.isNotEmpty) {
              textSoFar.write(text);
              yield LlmTextChunk(text);
            }
          case "reasoning":
            final text = args?["text"] as String?;
            if (text != null && text.isNotEmpty) {
              thought.write(text);
              yield LlmReasoningChunk(text);
            }
          case "toolCall":
            calls.add(
              LlmToolCall(
                id: args?["callId"] as String? ?? freshCallId("c"),
                name: args?["name"] as String? ?? "",
                argumentsJson: args?["arguments"] as String? ?? "{}",
              ),
            );
          case "done":
            finished = true;
            onDone?.call(args ?? const {});
            final input = (args?["inputTokens"] as num?)?.toInt();
            final output = (args?["outputTokens"] as num?)?.toInt();
            final prompt = max(0, input ?? 0);
            // Apple's cachedTokenCount sits inside totalTokenCount, which
            // LlmUsage adds the cache back onto; held to the prompt it came
            // in, a cached count past it cannot inflate the total.
            final cached = ((args?["cachedTokens"] as num?)?.toInt() ?? 0)
                .clamp(0, prompt);
            yield completion(
              calls.isEmpty
                  ? (args?["finish"] as String?) ?? "stop"
                  : "tool_calls",
              // Real counts where the native half keeps them; null lets the
              // estimate path stand in.
              input == null && output == null
                  ? null
                  : LlmUsage(
                      inputTokens: prompt - cached,
                      outputTokens: output ?? 0,
                      cacheReadTokens: cached,
                    ),
            );
            return;
          case "error":
            throw _errorOf(
              label,
              args?["code"] as String? ?? "other",
              args?["message"] as String? ?? "",
            );
        }
      }
      throw LlmException("The $label never answered.", statusCode: 502);
    } on ModelProcessGone {
      // Its process went mid-turn, so a retry starts another: worth the retry
      // a dropped connection to a provider gets.
      finished = true;
      throw LlmException("The $label stopped.", retryable: true);
    } finally {
      // Unsubscribe first: a cancel arriving at the native half cannot race
      // this generation.
      await subscription.cancel();
      await events.close();
      if (!finished) {
        try {
          await channel.invokeMethod("cancel", {"id": generation});
        } catch (_) {
          // Best-effort: an engine mid-teardown, or a test host with nothing
          // behind the channel.
        }
      }
    }
  }

  /// The `stop` or `tool_calls` the native half ends a generation with, as an
  /// [LlmStop]; truncation is decided in `run`.
  LlmStop stopOf(String finish) {
    switch (finish) {
      case "stop":
        return LlmStop.answered;
      case "tool_calls":
        return LlmStop.toolUse;
      default:
        logFailure("llm", "unknown finish $finish from the $label");
        return LlmStop.answered;
    }
  }
}

/// A message for a model that reads text alone: text attachments are inlined,
/// anything else is named rather than handed over as bytes.
String channelText(LlmMessage message) {
  final text = StringBuffer(message.text);
  for (final attachment in message.attachments) {
    if (attachment.isText) {
      text.writeln("\n${attachment.filename}:\n${attachment.asText}");
    } else {
      text.writeln(
        "\n[Attached file, not readable by this model: ${attachment.filename}]",
      );
    }
  }
  return text.toString().trim();
}

Map<String, Object?> channelTool(LlmTool tool) => {
  "name": tool.name,
  "description": tool.description,
  "schema": tool.schema,
};

/// The framework's failures, in the words the agent's retry machinery acts
/// on. `context` is deliberately not retryable: re-sending the same oversized
/// request is the same refusal, and compaction is what recovers the session.
LlmException _errorOf(
  String label,
  String code,
  String message,
) => switch (code) {
  "context" => LlmException(
    "The conversation has outgrown the $label's context window. Compact "
    "the chat, or lower Total Context under Settings > LLMs.",
  ),
  "guardrail" => LlmException("The $label's guardrails refused this request."),
  "rate-limit" => LlmException("The $label is rate limited.", retryable: true),
  "assets" => LlmException(
    "The $label's assets are not ready; the system is still fetching them.",
    retryable: true,
  ),
  "language" => LlmException(
    "The $label does not support this conversation's language.",
  ),
  "resources" => LlmException("The $label ran short of device resources."),
  // The GPU refused off screen; a retry there is refused the same way.
  "background" => LlmException(
    "The $label stopped when Entoli left the screen: the system lets only "
    "the app in front use the GPU.",
  ),
  // Unloaded from the settings page mid-reply: a retry would load it again.
  "unloaded" => LlmException("The $label was unloaded."),
  _ => LlmException(
    message.isEmpty ? "The $label failed." : "The $label failed: $message",
  ),
};
