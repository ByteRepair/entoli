import Foundation
internal import MLX
internal import MLXAudioSTT
internal import MLXAudioTTS

/// The MLX voice models, as the channel reaches them: load a recognizer or
/// a synthesizer from a downloaded directory, hear or speak with it, unload.
/// Gated as `Mlx` is, by `Mlx.isAvailable`.
///
/// Speech does not wait for a text reply: voice mode speaks a reply while it
/// is still being written. Each model is its own graph on its own task, and
/// no array crosses between them.
public enum MlxSpeech {
  public enum Kind: String, Sendable { case recognizer, synthesizer }

  /// Loads the model in `directory` as `id` with mlx-audio's `type` loader.
  /// `budget` is the bytes the app counted for it, held against MLX's share
  /// beside the text models'.
  public static func load(_ id: String, _ kind: Kind, type: String, _ directory: String, budget: Int?)
    async throws
  {
    try await MlxVoices.shared.load(id, kind, type: type, directory, budget: budget)
  }

  public static func evict(_ id: String) async {
    await MlxVoices.shared.evict(id)
  }

  /// What `samples` — mono, at `rate` — say. `language` is a BCP-47 tag, nil
  /// for the model to tell.
  public static func transcribe(_ id: String, samples: [Float], rate: Int, language: String?)
    async throws -> String
  {
    try await MlxVoices.shared.transcribe(id, samples: samples, rate: rate, language: language)
  }

  /// `text` spoken, as mono samples at the rate it answers with. `voice` is
  /// one of the model's own, nil for its default.
  public static func synthesize(_ id: String, text: String, voice: String?)
    async throws -> (samples: [Float], rate: Int)
  {
    try await MlxVoices.shared.synthesize(id, text: text, voice: voice)
  }
}

/// The voice models loaded now, by catalog id. As with `MlxModels`, Dart's
/// residency decides what is loaded; this only keeps it. An actor, so one
/// model is never asked two things at once — mlx-audio's models hold their
/// state between calls.
actor MlxVoices {
  static let shared = MlxVoices()

  private enum Loaded {
    case recognizer(any STTGenerationModel)
    case synthesizer(any SpeechGenerationModel)
  }

  private var models: [String: Loaded] = [:]

  func load(_ id: String, _ kind: MlxSpeech.Kind, type: String, _ directory: String, budget: Int?)
    async throws
  {
    guard models[id] == nil else { return }
    MlxBudget.shared.admit(id, budget.map { MlxLimits(budget: $0) })
    do {
      // A local directory, so neither loader reaches the network: the
      // catalog downloads every file a model reads. The type is given because
      // a checkpoint's own `model_type` may be one the loader does not know
      // (Phonon's `gradium_phonon_tts` is PocketTTS).
      models[id] = try await catchingMlx { _ in
        switch kind {
        case .recognizer:
          .recognizer(try await STT.loadModel(modelRepo: directory, modelType: type))
        case .synthesizer:
          .synthesizer(try await TTS.loadModel(modelRepo: directory, modelType: type))
        }
      }
    } catch {
      MlxBudget.shared.release(id)
      throw error
    }
  }

  func evict(_ id: String) {
    guard models.removeValue(forKey: id) != nil else { return }
    MlxBudget.shared.release(id)
    Memory.clearCache()
  }

  func transcribe(_ id: String, samples: [Float], rate: Int, language: String?) async throws -> String {
    guard case .recognizer(let model) = models[id] else { throw MlxNotLoaded() }
    return try await catchingMlx { _ in
      let audio = MLXArray(resampled(samples, from: rate, to: model.sampleRate))
      let defaults = model.defaultGenerationParameters
      let parameters = STTGenerateParameters(
        maxTokens: defaults.maxTokens, temperature: defaults.temperature, topP: defaults.topP,
        topK: defaults.topK, language: language.map(baseLanguage) ?? defaults.language,
        chunkDuration: defaults.chunkDuration, minChunkDuration: defaults.minChunkDuration,
        repetitionPenalty: defaults.repetitionPenalty,
        repetitionContextSize: defaults.repetitionContextSize, kvBits: defaults.kvBits,
        kvGroupSize: defaults.kvGroupSize, quantizedKVStart: defaults.quantizedKVStart,
        task: defaults.task)
      return model.generate(audio: audio, generationParameters: parameters).text
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }

  func synthesize(_ id: String, text: String, voice: String?) async throws -> (samples: [Float], rate: Int) {
    guard case .synthesizer(let model) = models[id] else { throw MlxNotLoaded() }
    return try await catchingMlx { _ in
      let audio = try await model.generate(
        text: text, voice: voice, refAudio: nil, refText: nil, language: nil,
        generationParameters: model.defaultGenerationParameters)
      return (audio.asArray(Float.self), model.sampleRate)
    }
  }

  /// Whisper takes a language as its code alone.
  private func baseLanguage(_ tag: String) -> String {
    String(tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "").lowercased()
  }
}

/// Linear resampling: the microphone's rate is the app's, the model's its
/// own, and speech survives the difference.
func resampled(_ samples: [Float], from rate: Int, to target: Int) -> [Float] {
  guard rate != target, rate > 0, !samples.isEmpty else { return samples }
  let count = Int((Double(samples.count) * Double(target) / Double(rate)).rounded())
  let step = Double(rate) / Double(target)
  return (0..<count).map { i in
    let position = Double(i) * step
    let low = min(Int(position), samples.count - 1)
    let high = min(low + 1, samples.count - 1)
    let fraction = Float(position - Double(low))
    return samples[low] + (samples[high] - samples[low]) * fraction
  }
}
