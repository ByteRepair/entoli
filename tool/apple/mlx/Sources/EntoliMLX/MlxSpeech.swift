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

  /// What `samples` — mono, at `rate` — say, in the language Whisper hears.
  public static func transcribe(_ id: String, samples: [Float], rate: Int) async throws -> String {
    try await MlxVoices.shared.run(id) { loaded in
      guard case .recognizer(let model) = loaded else { throw MlxNotLoaded() }
      return try await catchingMlx { _ in
        let audio = MLXArray(resampled(samples, from: rate, to: model.sampleRate))
        return model.generate(audio: audio, generationParameters: model.defaultGenerationParameters)
          .text.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
  }

  /// `text` spoken, as mono samples at the rate it answers with. `voice` is
  /// one of the model's own, nil for its default.
  public static func synthesize(_ id: String, text: String, voice: String?)
    async throws -> (samples: [Float], rate: Int)
  {
    try await MlxVoices.shared.run(id) { loaded in
      guard case .synthesizer(let model) = loaded else { throw MlxNotLoaded() }
      return try await catchingMlx { _ in
        let audio = try await model.generate(
          text: text, voice: voice, refAudio: nil, refText: nil, language: nil,
          generationParameters: model.defaultGenerationParameters)
        return (audio.asArray(Float.self), model.sampleRate)
      }
    }
  }
}

/// A loaded voice model. Unchecked because mlx-audio's models hold state
/// between calls: `MlxVoices.run` asks each one thing at a time.
enum MlxVoice: @unchecked Sendable {
  case recognizer(any STTGenerationModel)
  case synthesizer(any SpeechGenerationModel)
}

/// The voice models loaded now, by catalog id, and how many halves hold
/// each: a session starting while the last one is still being let go of
/// loads nothing and is not unloaded from under it. Generation runs off the
/// actor, queued per model, so one model's work never waits on another's and
/// two sessions sharing a model never ask it two things at once.
actor MlxVoices {
  static let shared = MlxVoices()

  /// Recorded before the weights are read, since the actor gives way at that
  /// await: a second load waits on the first, an evict mid-load drops it.
  private var models: [String: (loading: Task<MlxVoice, Error>, holders: Int)] = [:]

  func load(_ id: String, _ kind: MlxSpeech.Kind, type: String, _ directory: String, budget: Int?)
    async throws
  {
    if models[id] == nil {
      MlxBudget.shared.admit(id, budget.map { MlxLimits(budget: $0) })
      // Behind what an evicted copy is still generating, so the budget never
      // holds two copies' weights.
      let draining = queues[id]
      // A local directory, so neither loader reaches the network: the
      // catalog downloads every file a model reads. The type is given because
      // a checkpoint's own `model_type` may be one the loader does not know
      // (Phonon's `gradium_phonon_tts` is PocketTTS).
      let loading = Task.detached {
        await draining?.value
        return try await catchingMlx { _ -> MlxVoice in
          switch kind {
          case .recognizer:
            .recognizer(try await STT.loadModel(modelRepo: directory, modelType: type))
          case .synthesizer:
            .synthesizer(try await TTS.loadModel(modelRepo: directory, modelType: type))
          }
        }
      }
      models[id] = (loading, 0)
    }
    models[id]!.holders += 1
    let loading = models[id]!.loading
    do {
      _ = try await loading.value
    } catch {
      // A failed load holds nothing, for this caller or any other.
      if models[id]?.loading == loading {
        models[id] = nil
        MlxBudget.shared.release(id)
      }
      throw error
    }
  }

  func evict(_ id: String) {
    guard let entry = models[id] else { return }
    guard entry.holders <= 1 else {
      models[id]!.holders -= 1
      return
    }
    // The queue stays: a reload waits for it, and what is queued on it finds
    // its model gone.
    models[id] = nil
    entry.loading.cancel()
    MlxBudget.shared.release(id)
    Memory.clearCache()
  }

  /// The last call asked of each model, which the next waits behind.
  private var queues: [String: Task<Void, Never>] = [:]

  func run<T>(_ id: String, _ body: @escaping (MlxVoice) async throws -> T) async throws -> T {
    guard let loading = models[id]?.loading else { throw MlxNotLoaded() }
    let previous = queues[id]
    let work = Task.detached { () async throws -> T in
      await previous?.value
      guard await self.holds(id, loading) else { throw MlxNotLoaded() }
      return try await body(try await loading.value)
    }
    queues[id] = Task.detached { _ = await work.result }
    return try await work.value
  }

  private func holds(_ id: String, _ loading: Task<MlxVoice, Error>) -> Bool {
    models[id]?.loading == loading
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
