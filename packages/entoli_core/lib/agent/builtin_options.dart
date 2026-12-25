import "../model/settings/keys.dart" show SettingKeys;

/// Limits of a built-in agent turn, one value for a parent and its sub-agents
/// alike.
class BuiltinOptions {
  const BuiltinOptions({
    this.stepLimit = SettingKeys.defaultTurnMaxSteps,
    this.commandTimeout = BuiltinOptions.defaultCommandTimeout,
    this.maxCommandTimeout = BuiltinOptions.defaultMaxCommandTimeout,
    this.maxAttempts = 4,
    this.retryBackoff = const Duration(seconds: 1),
    this.maxConcurrentSubAgents = 8,
    this.maxConcurrentLlmRequests = 4,
    this.rateLimitRetryBudget = const Duration(minutes: 5),
  });

  /// How many model calls one turn may make; [SettingKeys.turnMaxStepsOff]
  /// removes the limit. Upstream leans on a cost limit instead, but a chat
  /// has someone waiting.
  final int stepLimit;

  /// Whether [stepLimit] bounds the turn.
  bool get hasStepLimit => stepLimit != SettingKeys.turnMaxStepsOff;

  /// How long a foreground command may run: [commandTimeout] where the call
  /// names no `timeout`, and never longer than [maxCommandTimeout] whatever it
  /// names, Claude Code's own two and ten; a longer run is a background job's.
  /// See "Running the commands".
  final Duration commandTimeout;
  final Duration maxCommandTimeout;

  /// The defaults, named for the `bash` schema, which says them.
  static const defaultCommandTimeout = Duration(minutes: 2);
  static const defaultMaxCommandTimeout = Duration(minutes: 10);

  /// Retries for a failed request other than a 429, the wait doubling from
  /// [retryBackoff]; short for the parent because the controller carries a
  /// failed turn on itself, while sub-agents keep the default.
  final int maxAttempts;
  final Duration retryBackoff;

  /// How many `task` calls in one message run at once: a deep-research turn
  /// can fan out to 75 sub-agents, and 8 keeps provider rate limits in reach.
  final int maxConcurrentSubAgents;

  /// How many [LlmClient.stream] calls may be in flight across the parent and
  /// every sub-agent; a [RateLimitGate] enforces it per turn and coordinates
  /// 429 backoff.
  final int maxConcurrentLlmRequests;

  /// How long 429 retries continue through the shared cooldown; other
  /// retryables keep [maxAttempts].
  final Duration rateLimitRetryBudget;

  BuiltinOptions copyWith({int? stepLimit, int? maxAttempts}) => BuiltinOptions(
    stepLimit: stepLimit ?? this.stepLimit,
    commandTimeout: commandTimeout,
    maxCommandTimeout: maxCommandTimeout,
    maxAttempts: maxAttempts ?? this.maxAttempts,
    retryBackoff: retryBackoff,
    maxConcurrentSubAgents: maxConcurrentSubAgents,
    maxConcurrentLlmRequests: maxConcurrentLlmRequests,
    rateLimitRetryBudget: rateLimitRetryBudget,
  );
}
