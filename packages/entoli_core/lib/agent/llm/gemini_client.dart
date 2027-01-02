import "dart:convert";
import "dart:typed_data";

import "../../model/live_voice.dart";
import "../../model/log.dart";
import "../../model/voice.dart";
import "../../model/wav.dart";
import "gemini_live_session.dart";
import "gemini_live_socket.dart";
import "gemini_transcription.dart";
import "http_stream.dart";
import "live_socket.dart";
import "llm_client.dart";
import "openai_client.dart";

/// Gemini through its OpenAI-compatible surface, and where that surface is not
/// enough.
class GeminiClient extends OpenAiClient {
  GeminiClient({required super.baseUrl, super.apiKey, super.httpClient});

  static const retired =
      "Google has retired this model, please select a newer model.";

  /// By status alone: the wording is Google's to change; a key without access
  /// to a model is answered with a 404 too, so it is logged.
  @override
  LlmException refused(LlmException e) {
    if (e.statusCode != 404) return e;
    logFailure("gemini", "model refused: ${e.message}");
    return const LlmException(retired);
  }

  /// Gemini signs the first call of a reply and refuses the reply back
  /// unsigned; one with none — logged before signatures were kept, or made by
  /// another model — gets this instead.
  // shortcut: the placeholder is LiteLLM's, not in Google's docs; replace it
  // if Google documents one or stops taking it.
  @override
  String? get unsignedCallSignature => "skip_thought_signature_validator";

  /// Over the Live API, which writes down what it hears by itself.
  @override
  LiveSession converse(
    LiveDevices devices, {
    required String model,
    String? transcriber,
    String? voice,
  }) => GeminiLiveSession(
    devices.audio(),
    dial: devices.dial,
    model: model,
    voice: voice,
    endpoint: _liveEndpoint,
  );

  @override
  StreamingSession listen(
    LiveDevices devices, {
    required String model,
    String? context,
  }) => GeminiTranscription(
    devices.audio(),
    dial: devices.dial,
    model: model,
    context: context,
    endpoint: _liveEndpoint,
  );

  Uri get _liveEndpoint => baseUrl.replace(
    scheme: LiveSocket.schemeAt(baseUrl),
    path: GeminiLiveSocket.path,
    // The one place the Live API takes a key.
    queryParameters: {"key": ?apiKey},
  );

  /// Native, because neither compat route takes every Gemini image model.
  @override
  Future<List<LlmAttachment>> generateImage(
    String prompt, {
    required String model,
    String? quality,
    List<LlmAttachment> references = const [],
  }) async {
    final parts = await _generate(model, {
      "contents": [
        {
          "parts": [
            {"text": prompt},
            for (final image in references)
              {
                "inlineData": {
                  "mimeType": image.mimeType,
                  "data": base64Encode(image.bytes),
                },
              },
          ],
        },
      ],
      "generationConfig": {
        "responseModalities": ["TEXT", "IMAGE"],
      },
    });
    final out = <LlmAttachment>[];
    for (final part in parts) {
      final data = part["inlineData"];
      if (data is Map && data["data"] is String && data["mimeType"] is String) {
        final mime = data["mimeType"] as String;
        out.add(
          LlmAttachment(
            filename: "image-${out.length}.${mime.split("/").last}",
            mimeType: mime,
            bytes: base64Decode(data["data"] as String),
          ),
        );
      }
    }
    return out;
  }

  /// Native: the compat surface has no `/audio/transcriptions`; Gemini hears
  /// audio in an ordinary request, so the model is asked to write it down.
  @override
  Future<String> transcribe(
    Uint8List wav, {
    required String model,
    String? context,
  }) async {
    final parts = await _generate(model, {
      "contents": [
        {
          "parts": [
            {"text": transcribeInstruction},
            if (context != null) {"text": "$contextInstruction\n\n$context"},
            {
              "inlineData": {
                "mimeType": "audio/wav",
                "data": base64Encode(wav),
              },
            },
          ],
        },
      ],
    });
    return [
      for (final part in parts)
        if (part["text"] is String && part["thought"] != true)
          part["text"] as String,
    ].join().trim();
  }

  static const transcribeInstruction =
      "Transcribe this recording verbatim, in the language it is spoken in. "
      "Reply with the transcript alone, or with nothing if no one speaks.";

  static const contextInstruction =
      "The recording carries on from the text below. It is there for the sense "
      "and the spelling of names, and is no part of the transcript.";

  /// Native: the compat surface has no `/audio/speech`; what comes back is raw
  /// 16-bit PCM, its rate in the MIME type, wrapped as a WAV here.
  @override
  Future<Uint8List> speak(
    String text, {
    required String model,
    String? voice,
  }) async {
    final parts = await _generate(model, {
      "contents": [
        {
          "parts": [
            {"text": text},
          ],
        },
      ],
      "generationConfig": {
        "responseModalities": ["AUDIO"],
        if (voice != null)
          "speechConfig": {
            "voiceConfig": {
              "prebuiltVoiceConfig": {"voiceName": voice},
            },
          },
      },
    });
    final pcm = BytesBuilder(copy: false);
    var rate = 24000;
    for (final part in parts) {
      final data = part["inlineData"];
      if (data is! Map || data["data"] is! String) continue;
      final mime = data["mimeType"];
      final declared = mime is String ? _rate.firstMatch(mime) : null;
      if (declared != null) rate = int.parse(declared.group(1)!);
      // Raw samples, or a WAV of its own, by the model.
      pcm.add(samplesOf(base64Decode(data["data"] as String)));
    }
    if (pcm.isEmpty) throw const LlmException("Gemini returned no audio.");
    // A sentence is played by itself.
    return wavOfPcm16(easedPcm16(pcm.takeBytes(), rate), rate);
  }

  static final _rate = RegExp(r"rate=(\d+)");

  /// Where native `generateContent` lives: one level up from the compat
  /// surface.
  late final Uri _native = baseUrl.replace(
    path: baseUrl.path.replaceFirst(RegExp(r"/openai/?$"), ""),
  );

  /// The parts of the first candidate of a native `generateContent`, decoded as
  /// it streams since a spoken sentence is megabytes of base64.
  Future<List<Map<String, dynamic>>> _generate(
    String model,
    Map<String, dynamic> body,
  ) async {
    final response = await postStream(
      httpClient,
      under(_native, "models/$model:generateContent"),
      headers: {"content-type": "application/json", "x-goog-api-key": ?apiKey},
      body: body,
    ).onError<LlmException>((e, _) => throw refused(e));
    final json = await response.stream
        .transform(utf8.decoder.fuse(const JsonDecoder()))
        .first;
    final candidates = json is Map ? json["candidates"] : null;
    final content = candidates is List && candidates.isNotEmpty
        ? (candidates.first as Map)["content"]
        : null;
    final parts = content is Map ? content["parts"] : null;
    return [
      for (final part in parts is List ? parts : const [])
        if (part is Map<String, dynamic>) part,
    ];
  }
}
