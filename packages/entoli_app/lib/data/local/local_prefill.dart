import "dart:async";

import "package:flutter/foundation.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/agent/llm/llm_client.dart";

import "local_engine.dart";
import "local_instance.dart";

/// The whole of what to warm a model with, read together so the serve options
/// and the prompt cannot come from two different snapshots of the settings.
typedef Warmup = ({
  LocalOptions options,
  List<LlmMessage> messages,
  List<LlmTool> tools,
});

/// Warms an on-device model's system-prompt KV before a chat needs it.
///
/// It serves the model through the same [LocalEngine.serve] a turn does and
/// reads the prompt through the same [LocalInstance.generate], so no interface
/// every provider shares grew a method for this. [warmup] is the stable head of
/// what a real turn sends, so the model reads it into its state and the chat
/// that follows reuses it. See "Prefilling the system prompt" in
/// `packages/entoli_app/lib/data/local/AGENTS.md`.
class LocalPrefill {
  LocalPrefill({
    required this.engine,
    required this.background,
    required this.warmup,
  }) {
    // The Stop on its own notification.
    _stops = background.stopRequests
        .where((job) => job == BackgroundJob.prefill)
        .listen((_) => cancel());
  }

  /// What serves the model, keeping the warmed body where a reload and every
  /// chat's own warm find it — the same cache a turn uses.
  final LocalEngine engine;
  final BackgroundWork background;
  final Warmup Function() warmup;

  /// Which model is being warmed and how far it has got, or null when nothing
  /// is; a [ValueListenable] because the settings page draws it.
  final ValueNotifier<LocalPrefillState?> state = ValueNotifier(null);

  /// The model being warmed, if any: a request for the same one is a no-op,
  /// for another calls this one off first.
  String? _active;

  /// Bumped on every start and cancel; a run no longer on the current number
  /// has been superseded and stops where it notices.
  var _generation = 0;

  /// The warm-up's read of the prompt, so a cancel can end it at once:
  /// noticing the generation waits for the next chunk, which during a prompt
  /// read is minutes.
  StreamSubscription<LlmChunk>? _reading;
  Completer<void>? _read;

  late final StreamSubscription<BackgroundJob> _stops;

  /// Warm [modelId] unless it is already the one being warmed, cancelling a
  /// warm of any other first: two prefills would only evict each other.
  Future<void> warm(String modelId) async {
    if (_active == modelId) return;
    await cancel();
    final gen = ++_generation;
    _active = modelId;
    await _run(modelId, gen);
    if (_generation == gen) await _clear();
  }

  /// Stop warming, if anything is; the loaded models stay, and whatever reached
  /// the cache before the stop is that much a real turn saves.
  Future<void> cancel() async {
    if (_active == null) return;
    _generation++;
    _stopReading();
    await _clear();
  }

  Future<void> _clear() async {
    _active = null;
    state.value = null;
    await background.prefilling(null);
  }

  Future<void> _run(String modelId, int gen) async {
    final name = engine.nameOf(modelId);
    state.value = LocalPrefillState(name: name);
    await background.prefilling(name);

    // Armed before the serve rather than after it, so a model unloaded while it
    // is still coming up is noticed too. See [_whileServed].
    final unwatch = _whileServed(modelId, gen);
    try {
      await _warm(modelId, gen, name);
    } finally {
      unwatch();
    }
  }

  Future<void> _warm(String modelId, int gen, String name) async {
    final spec = warmup();
    final LocalInstance instance;
    try {
      // The same options a real turn serves with, or the first turn would load
      // the model again differently and throw this warm away.
      instance = await engine.serve(modelId, spec.options);
    } on LocalLlmFailure {
      // A model that will not load says so where a turn asks for it, not
      // here: the warm-up is silent, so its failure has to be too.
      return;
    }
    if (gen != _generation) return;

    final entry = engine.prompts?.lookup(
      instance,
      spec.options,
      spec.messages,
      spec.tools,
    );
    // An earlier run already wrote this body to disk, so restoring it is the
    // whole warm-up; without this every launch paid the prompt.
    if (await entry?.warm() ?? false) return;

    if (!await _readPrompt(instance, spec, gen, name)) return;
    // Persist the warmed body so it survives a reload.
    if (gen == _generation) await entry?.keepBody();
  }

  /// Reads the prompt into [instance] and stops at the first chunk that is not
  /// progress — a token, a tool call, the completion — since by then the
  /// prompt is in its state. True where the prompt was read to the end.
  Future<bool> _readPrompt(
    LocalInstance instance,
    Warmup spec,
    int gen,
    String name,
  ) async {
    final read = _read = Completer<void>();
    var whole = false;
    _reading = instance
        .generate(spec.messages, tools: spec.tools)
        .listen(
          (chunk) {
            if (gen != _generation) return _stopReading();
            if (chunk is LlmPromptProgress) {
              state.value = LocalPrefillState(
                name: name,
                fraction: chunk.fraction,
              );
              return;
            }
            whole = true;
            _stopReading();
          },
          // Best-effort: a warm-up that fails leaves the first real turn
          // paying the prompt the way it did before.
          onError: (Object _) => _stopReading(),
          onDone: _stopReading,
          cancelOnError: true,
        );
    await read.future;
    return whole;
  }

  void _stopReading() {
    unawaited(_reading?.cancel());
    _reading = null;
    final read = _read;
    if (read != null && !read.isCompleted) read.complete();
  }

  /// Cancels the warm-up if the model it is warming is unloaded, answering
  /// with how to stop watching.
  ///
  /// The invariant is here rather than at the button that broke it first:
  /// unload all, deleting a model, and a turn asking past `maxLocalModels` are
  /// all ways a warmed server goes, and what they share is
  /// [LocalEngine.running] losing the row, which [Residency] publishes before
  /// it stops anything. It fires only after the model has been seen running,
  /// since before that "not in the list" is a warm-up not yet started.
  VoidCallback _whileServed(String modelId, int gen) {
    var seen = false;
    void check() {
      if (engine.running.value.any((each) => each.modelId == modelId)) {
        seen = true;
      } else if (seen && gen == _generation) {
        unawaited(cancel());
      }
    }

    // Already loaded is already seen: serving a loaded model publishes
    // nothing, so the next change may be the one that drops it.
    check();
    engine.running.addListener(check);
    return () => engine.running.removeListener(check);
  }

  void dispose() {
    _generation++;
    _stopReading();
    _stops.cancel();
    state.dispose();
  }
}

/// What [LocalPrefill] is doing, for the settings page to draw.
class LocalPrefillState {
  const LocalPrefillState({required this.name, this.fraction});

  /// The model's catalog name, since a notification and a settings row both
  /// read better as "Qwen3.5 2B" than as the id.
  final String name;

  /// How far the prompt has been read, or null before the first progress frame.
  final double? fraction;
}
