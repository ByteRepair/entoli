import "llm_provider.dart";
import "local_model.dart";

/// The models on this device, text and voice, as one provider.
const onDeviceConfig = LlmProviderConfig(
  id: localProviderId,
  name: "On-device",
  api: LlmApi.openai,
  // Empty, and it has to be: there is no one server behind this entry, and each
  // text model is its own process on a port of its own. The endpoint carries
  // the client that routes between them, so nothing reads this — and an empty
  // string keeps the registry's cache signature still while servers come and go
  // under it.
  baseUrl: "",
);

enum LocalLlmPhase { starting, ready, failed }

class LocalLlmState {
  const LocalLlmState({
    required this.modelId,
    required this.phase,
    this.device,
    this.contextLength,
    this.failure,
  });

  final String modelId;

  final LocalLlmPhase phase;

  /// The device it ended up on, named the way the picker names one; resolved
  /// rather than chosen, which is the one thing the picker cannot show. It is
  /// [LocalDevice.cpu] where it offloads nothing.
  final String? device;

  final int? contextLength;

  /// Why it is not running, where [phase] is [LocalLlmPhase.failed]: the
  /// server's own last words, which for a model too large to fit is the only
  /// place that is said.
  final String? failure;
}

/// Why the model is not answering, worded by whatever loaded it; its own type so
/// the agent's error arm does not report a refused localhost connection.
class LocalLlmFailure implements Exception {
  const LocalLlmFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// How many models may be resident at once; each is its own process with its own
/// weights and [kvBudgetBytes] of KV cache, and two is worth having because the
/// pair is not symmetric — a small model naming chats beside a large one. Two
/// is the ceiling: a phone that could hold three is not the phone this is
/// written for.
const maxLocalModelsAllowed = 2;
