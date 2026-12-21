import "llm_client.dart";

/// [inner] for a model or endpoint that cannot take every file the
/// conversation holds: each image or PDF it cannot read is replaced by a line
/// naming it, as are the oldest past [fileBudgetBytes]. A provider rejects the
/// whole request over one file it cannot read, or one byte too many, and the
/// file stays in the history, so without this every later turn of the chat
/// fails the same way.
class ReadableClient implements LlmClient {
  ReadableClient(this.inner, {required this.images, required this.pdfs});

  final LlmClient inner;
  final bool images;
  final bool pdfs;

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) => inner.stream(
    readable(messages, images: images, pdfs: pdfs),
    model: model,
    tools: tools,
    temperature: temperature,
    reasoningEffort: reasoningEffort,
    outputLimit: outputLimit,
  );

  @override
  void close() => inner.close();
}

/// What the images and PDFs of one request may add up to, before base64.
/// Anthropic caps a request at 32 MB, as Ollama Cloud does with a 413, and
/// base64 is a third again, so this leaves room for the rest of the
/// conversation.
const fileBudgetBytes = 20 * 1024 * 1024;

/// [messages] with what the model cannot read named instead of sent. Images
/// and PDFs are kept newest first while they fit [fileBudgetBytes]: every
/// request resends all of them, and the older ones are the ones the model has
/// already seen.
List<LlmMessage> readable(
  List<LlmMessage> messages, {
  required bool images,
  required bool pdfs,
}) {
  // By identity: the bytes are megabytes, and hashing them per request is
  // what an equality set would do.
  final kept = Set<LlmAttachment>.identity();
  var budget = fileBudgetBytes;
  for (final m in messages.reversed) {
    for (final a in m.attachments.reversed) {
      final sendable = (a.isImage && images) || (a.isPdf && pdfs);
      if (!sendable || a.bytes.length > budget) continue;
      budget -= a.bytes.length;
      kept.add(a);
    }
  }
  bool unread(LlmAttachment a) => (a.isImage || a.isPdf) && !kept.contains(a);
  return [
    for (final m in messages)
      if (!m.attachments.any(unread))
        m
      else
        _named(
          m,
          m.attachments.where(unread).toList(),
          images: images,
          pdfs: pdfs,
        ),
  ];
}

LlmMessage _named(
  LlmMessage m,
  List<LlmAttachment> unread, {
  required bool images,
  required bool pdfs,
}) {
  String names(Iterable<LlmAttachment> files) =>
      files.map((a) => a.filename).join(", ");
  const overBudget =
      "the conversation's files are over the size a request can carry";
  final hiddenImages = unread.where((a) => a.isImage);
  final hiddenPdfs = unread.where((a) => a.isPdf);
  return m.copyWith(
    text: [
      m.text,
      if (hiddenImages.isNotEmpty)
        images
            ? "(Not sent, as $overBudget: ${names(hiddenImages)}. Read it again to see it.)"
            : "(Not shown, as this model cannot view images: ${names(hiddenImages)})",
      if (hiddenPdfs.isNotEmpty)
        "(Not sent, as ${pdfs ? overBudget : "this model cannot read PDFs here"}: ${names(hiddenPdfs)}. Read it with a command instead.)",
    ].join("\n\n"),
    attachments: [
      for (final a in m.attachments)
        if (!unread.any((u) => identical(u, a))) a,
    ],
  );
}
