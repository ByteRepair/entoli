import "package:http/http.dart" as http;

import "../../model/live_voice.dart";
import "../../model/voice.dart";
import "mistral_transcription.dart";
import "openai_client.dart";
import "vocabulary.dart";

/// Mistral's `/chat/completions`, OpenAI's shape held strictly: a field it
/// does not know is refused with a 422 rather than ignored, and a tool
/// call's id must be nine letters and digits, which one made by another
/// provider earlier in the chat is not.
class MistralClient extends OpenAiClient {
  MistralClient({required super.baseUrl, super.apiKey, super.httpClient});

  static final _ownId = RegExp(r"^[A-Za-z0-9]{9}$");
  static const _digits =
      "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";

  /// As terms, each a part of its own: it takes no prompt.
  @override
  void addContext(http.MultipartRequest request, String context) =>
      request.files.addAll([
        for (final word in vocabularyOf(context))
          http.MultipartFile.fromString("context_bias", word),
      ]);

  @override
  StreamingSession listen(
    LiveDevices devices, {
    required String model,
    String? context,
  }) => MistralTranscription(
    devices.audio(),
    dial: devices.dial,
    model: model,
    context: context,
    client: httpClient,
    baseUrl: baseUrl,
    headers: OpenAiClient.authOf(apiKey),
  );

  /// An id of Mistral's own as it is; any other as nine characters of its
  /// FNV-1a hash, so a call and its result still pair.
  @override
  String callIdOf(String id) {
    if (_ownId.hasMatch(id)) return id;
    var hash = 0xcbf29ce484222325;
    for (final unit in id.codeUnits) {
      hash = (hash ^ unit) * 0x100000001b3;
    }
    final out = StringBuffer();
    for (var i = 0; i < 9; i++) {
      out.write(_digits[(hash >>> (i * 6)) % _digits.length]);
    }
    return "$out";
  }

  /// Usage comes on the last frame unasked, and `stream_options` is a field
  /// it does not know.
  @override
  bool get asksUsage => false;

  /// Its effort is low, medium or high.
  @override
  String? reasoningEffortOf(String? effort) => switch (effort) {
    "minimal" || "low" => "low",
    "medium" => "medium",
    "high" || "xhigh" || "max" => "high",
    _ => null,
  };

  /// A Gemini call's `extra_content`, replayed from earlier in the chat, is
  /// a field it does not know.
  @override
  bool get sendsCallSignatures => false;
}
