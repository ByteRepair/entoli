import "dart:math";

import "local_model.dart";

/// How much of this device a downloaded model may take, measured rather than
/// looked up: what it decides is which catalog entries are offered, never
/// whether one already downloaded runs. The share differs by platform because
/// what runs out first does: Apple's GPU is the model's and the window's at
/// once, an iPhone ends an app that grows past its own entitlement whatever the
/// phone has, and Android's low-memory killer starts on apps well short of
/// three fifths of the RAM. llama.cpp on Android and Linux is bounded by
/// memory, reading the weights into RAM whichever device runs them.
class ModelBudget {
  const ModelBudget(this.bytes);

  /// No measure, which offers everything: a device that would not say is not
  /// one to second-guess.
  const ModelBudget.unknown() : bytes = null;

  /// A Mac: three quarters of Metal's [workingSet].
  factory ModelBudget.mac(int workingSet) => ModelBudget(workingSet * 3 ~/ 4);

  /// An iPhone or iPad: seven tenths of the smaller of Metal's [workingSet]
  /// and [available], what the OS still lets this process grow by — the limit
  /// that binds there.
  factory ModelBudget.phone({
    required int workingSet,
    required int available,
  }) => ModelBudget(min(workingSet, available) * 7 ~/ 10);

  /// An Android phone: half of its [total] bytes of RAM.
  factory ModelBudget.android(int total) => ModelBudget(total ~/ 2);

  /// A Linux machine: three fifths of its [total] bytes of RAM.
  factory ModelBudget.linux(int total) => ModelBudget(total * 3 ~/ 5);

  final int? bytes;

  /// What [model] holds while it is loaded: its weights, and the KV cache each
  /// loaded model is allowed ([kvBudgetBytes]).
  static int footprintOf(LocalModel model) => footprintOfBytes(model.bytes);

  /// [footprintOf] for weights of [bytes].
  static int footprintOfBytes(int? bytes) => (bytes ?? 0) + kvBudgetBytes;

  /// Whether [model] runs here: a model whose size is not known is offered,
  /// since there is nothing to hold it to.
  bool fits(LocalModel model) =>
      model.bytes == null || holds(footprintOf(model));

  /// Whether [more] bytes fit beside the [held] ones already loaded.
  bool holds(int more, {int held = 0}) {
    final budget = bytes;
    return budget == null || held + more <= budget;
  }
}
