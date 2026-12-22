import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_client.dart";

import "local_instance.dart";
import "prompt_cache.dart";
import "residency.dart";

/// The on-device provider, as one client over whichever models are loaded.
///
/// Every model on disk is one entry in one provider, so the model named in a
/// request decides where it goes and asking is what loads it. A turn is the
/// same for every runtime: serve the model, restore its longest saved prefix,
/// generate, save; what a runtime does differently is inside its
/// [LocalInstance].
class LocalClient implements LlmClient {
  LocalClient(this._residency, this._options, {this._prompts});

  final Residency _residency;
  final LocalOptions Function() _options;

  final PromptCache? _prompts;

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    final options = _options();
    final instance = await _serve(model, options);

    // Restore before, save after. Content-addressed, so no chat id is anywhere
    // in it; best-effort, so a miss just pays the prompt it did before. Keyed
    // on the messages as the agent sent them, the two system messages apart,
    // so the body every chat shares is a key of its own.
    final entry = _prompts?.lookup(instance, options, messages, tools);
    await entry?.warm();

    LlmStop? stop;
    var finished = false;
    try {
      // One system message to the model: a chat template refuses a second.
      await for (final chunk in instance.generate(
        mergeLeadingSystem(messages),
        tools: tools,
        temperature: temperature,
        reasoningEffort: reasoningEffort,
        outputLimit: outputLimit,
      )) {
        if (chunk is LlmCompletion) stop = chunk.stop;
        yield chunk;
      }
      finished = true;
    } finally {
      // Stopped by whoever was reading, or failed: what the model holds now
      // is the runtime's to say, not the cache's to remember.
      if (!finished) entry?.unfinished();
    }

    // Saved where the turn ends, not at every step: the next step is served by
    // what the model still holds, and a write per tool round would hold each
    // one up for nothing.
    if (stop != LlmStop.toolUse) await entry?.keep();
  }

  @override
  void close() {}

  /// Why it will never answer, as an [LlmException]: otherwise the agent's
  /// error arm reports a bare exception without the reason the model would not
  /// load.
  Future<LocalInstance> _serve(String model, LocalOptions options) async {
    try {
      return await _residency.serve(model, options);
    } on LocalLlmFailure catch (e) {
      throw LlmException(e.message);
    }
  }
}
