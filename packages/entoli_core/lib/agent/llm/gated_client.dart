import "dart:async";

import "llm_client.dart";
import "rate_limit_gate.dart";

/// Wraps an [LlmClient] so every [stream] call passes through a shared
/// [RateLimitGate]: bounded concurrency and a coordinated 429 cooldown.
///
/// Each turn's client is wrapped over its chat's gate, which the chat's
/// sub-agents' turns share, so a fan-out is held to one chat's slots. The [finally] block releases the slot on normal completion, a thrown
/// [LlmException], or cancel (the consumer stops listening).
class GatedLlmClient implements LlmClient, NamesFailures {
  GatedLlmClient(this.inner, this.gate);

  final LlmClient inner;
  final RateLimitGate gate;

  @override
  Object named(Object error) => inner.named(error);

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    await gate.acquire();
    try {
      yield* inner.stream(
        messages,
        model: model,
        tools: tools,
        temperature: temperature,
        reasoningEffort: reasoningEffort,
        outputLimit: outputLimit,
      );
    } finally {
      gate.release();
    }
  }

  @override
  void close() => inner.close();
}
