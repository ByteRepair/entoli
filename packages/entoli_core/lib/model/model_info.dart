/// What the app knows of one model: the fields of models.dev it reads, in
/// models.dev's own JSON shape, which is also how a model the user adds by
/// hand is stored.
class ModelInfo {
  const ModelInfo({
    required this.id,
    this.name,
    this.readsImages = false,
    this.readsPdfs = false,
    this.makesImages = false,
    this.context,
    this.output,
    this.reasoning = false,
    this.toolCall = false,
    this.interleavedField,
    this.talks = true,
    this.transcribes = false,
    this.speaks = false,
    this.converses = false,
    this.inputCost,
    this.outputCost,
  });

  factory ModelInfo.fromJson(String id, Map json) {
    final modalities = json["modalities"];
    // A side not named is text, the ordinary case.
    bool has(String side, String kind) =>
        (modalities is Map ? modalities[side] as List? : null)?.contains(
          kind,
        ) ??
        kind == "text";
    final limit = json["limit"] is Map ? json["limit"] as Map : const {};
    final cost = json["cost"] is Map ? json["cost"] as Map : const {};
    // models.dev writes 0 for a model with no window to speak of (an image
    // model), which is no answer rather than a window of nothing.
    int? positive(Object? n) => n is num && n > 0 ? n.toInt() : null;
    double? price(Object? n) => n is num ? n.toDouble() : null;
    final interleaved = json["interleaved"];
    return ModelInfo(
      id: id,
      name: json["name"] is String ? json["name"] as String : null,
      readsImages: has("input", "image"),
      readsPdfs: has("input", "pdf"),
      makesImages: has("output", "image"),
      talks: has("input", "text") && has("output", "text"),
      // Speech in, text out, and nothing else in: a chat model that also hears
      // (Gemini, gpt-audio) answers chat completions, not transcriptions.
      transcribes:
          has("input", "audio") &&
          !has("input", "text") &&
          has("output", "text"),
      speaks:
          has("output", "audio") &&
          !has("output", "text") &&
          has("input", "text"),
      converses: has("input", "audio") && has("output", "audio"),
      context: positive(limit["context"]),
      output: positive(limit["output"]),
      reasoning: json["reasoning"] == true,
      toolCall: json["tool_call"] == true,
      interleavedField: interleaved is Map && interleaved["field"] is String
          ? interleaved["field"] as String
          : null,
      inputCost: price(cost["input"]),
      outputCost: price(cost["output"]),
    );
  }

  final String id;
  final String? name;

  /// Whether an image may be sent to it. A listed model that does not say is
  /// false, since an image a model cannot take fails the whole request.
  final bool readsImages;

  /// Whether a PDF may be sent to it, which is the model's half of the
  /// question: the endpoint has to take one too (`LlmProvider.takesPdfs`).
  final bool readsPdfs;
  final bool makesImages;

  /// The context window in tokens, null where unknown — read as
  /// `AppSettings.totalContext`, the app-wide guess.
  final int? context;
  final int? output;
  final bool reasoning;
  final bool toolCall;

  /// The assistant-message field this model's reasoning goes back to it in,
  /// where it reads its earlier reasoning between tool calls: models.dev's
  /// `interleaved.field`. Null where models.dev does not name one.
  final String? interleavedField;

  /// Takes text in and gives text out: a chat model, rather than a speech,
  /// transcription or image-only one.
  final bool talks;

  /// Answers `/audio/transcriptions`: speech in, text out.
  final bool transcribes;

  /// Answers `/audio/speech`: text in, speech out.
  final bool speaks;

  /// Holds a spoken conversation: speech in, speech out.
  final bool converses;

  /// US dollars per million tokens.
  final double? inputCost;
  final double? outputCost;

  String get displayName => name ?? id;

  /// What the agent needs of a model that answers turns: it works through
  /// tools. The background roles — title, classifier, memory — need only
  /// [talks].
  bool get answersTurns => talks && toolCall;

  /// Whether its window, where known, holds the agent's own prompt and tools
  /// with room to work, which a chat, a memory pass or a sub-agent needs. A
  /// title or a verdict is one short ask and needs none of it.
  bool get holdsTurns => (context ?? turnContext) >= turnContext;

  /// The window [holdsTurns] asks for: the agent's prompt and tools are about
  /// 6k tokens before the first message, so less would compact every turn.
  static const turnContext = 16384;

  /// This, with what is given in place of what it says.
  ModelInfo copyWith({
    String? id,
    String? name,
    bool? readsImages,
    bool? readsPdfs,
    bool? makesImages,
    int? context,
    int? output,
    bool? reasoning,
    bool? toolCall,
    String? interleavedField,
    bool? talks,
    bool? transcribes,
    bool? speaks,
    bool? converses,
    double? inputCost,
    double? outputCost,
  }) => ModelInfo(
    id: id ?? this.id,
    name: name ?? this.name,
    readsImages: readsImages ?? this.readsImages,
    readsPdfs: readsPdfs ?? this.readsPdfs,
    makesImages: makesImages ?? this.makesImages,
    context: context ?? this.context,
    output: output ?? this.output,
    reasoning: reasoning ?? this.reasoning,
    toolCall: toolCall ?? this.toolCall,
    interleavedField: interleavedField ?? this.interleavedField,
    talks: talks ?? this.talks,
    transcribes: transcribes ?? this.transcribes,
    speaks: speaks ?? this.speaks,
    converses: converses ?? this.converses,
    inputCost: inputCost ?? this.inputCost,
    outputCost: outputCost ?? this.outputCost,
  );

  Map<String, dynamic> toJson() => {
    if (name != null) "name": name,
    "reasoning": reasoning,
    "tool_call": toolCall,
    if (interleavedField != null) "interleaved": {"field": interleavedField},
    "modalities": {
      "input": [
        if (talks || speaks) "text",
        if (transcribes || converses) "audio",
        if (readsImages) "image",
        if (readsPdfs) "pdf",
      ],
      "output": [
        if (talks || transcribes) "text",
        if (speaks || converses) "audio",
        if (makesImages) "image",
      ],
    },
    "limit": {"context": ?context, "output": ?output},
    if (inputCost != null || outputCost != null)
      "cost": {"input": ?inputCost, "output": ?outputCost},
  };
}
