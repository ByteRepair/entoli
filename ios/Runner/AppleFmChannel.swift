#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif
// Only for whether this device can run MLX models, which the handshake
// says: the models themselves are `MlxChannel`'s.
import EntoliMLX
import Metal
#if os(iOS)
import os
#endif

/// The Apple half of the `agent_chat/apple_fm` channel, compiled into both
/// Runners; the handshake also says what this device offers MLX, since those
/// answers are the device's, the same whichever process asks.
///
/// **A tool call is reported and ended, not run**: the agent in Dart owns the
/// loop, so `BridgeTool` forwards the call and throws.
///
/// **The history is seeded as text**, since replaying the framework's own tool
/// segments would owe their pairing semantics to a hand-run.
final class AppleFmChannel: GenerationChannel {
  private static var instance: AppleFmChannel?

  static func register(with messenger: FlutterBinaryMessenger) {
    instance = AppleFmChannel(name: "agent_chat/apple_fm", messenger: messenger)
  }

  /// What the device can give a model, as Dart's `ModelBudget` reads it:
  /// Metal's working set, and on iOS how much more the OS lets this process
  /// grow by.
  private func memory() -> [String: Any] {
    var memory: [String: Any] = [:]
    if let workingSet = Self.workingSet { memory["workingSet"] = workingSet }
    #if os(iOS)
    memory["available"] = Int(os_proc_available_memory())
    #endif
    return memory
  }

  /// Fixed per device, and the page polls `memory`: one Metal device, once.
  private static let workingSet: Int? = MTLCreateSystemDefaultDevice().map {
    Int($0.recommendedMaxWorkingSetSize)
  }

  private func availabilityReason() -> String {
    guard #available(iOS 26.0, macOS 26.0, *) else { return "os" }
    switch SystemLanguageModel.default.availability {
    case .available: return "available"
    case .unavailable(.deviceNotEligible): return "device-not-eligible"
    case .unavailable(.appleIntelligenceNotEnabled): return "not-enabled"
    case .unavailable(.modelNotReady): return "not-ready"
    case .unavailable: return "other"
    }
  }

  override func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "handshake":
      result(["reason": availabilityReason(), "mlx": Mlx.isAvailable, "memory": memory()])
    case "memory":
      result(memory())
    case "generate":
      startGeneration(call, result, generate)
    default:
      super.handle(call: call, result: result)
    }
  }

  /// One generation: the history as the transcript, the prompt on top, and the
  /// text streamed out as it is produced; nothing is held here between asks.
  private func generate(_ id: String, _ args: [String: Any]) async {
    guard #available(iOS 26.0, macOS 26.0, *) else {
      sendError(id, "os", "This OS carries no Foundation Models framework.")
      return
    }
    do {
      try await runGeneration(id, args)
    } catch is BridgeHandoff {
      // The tool's own throw racing its cancellation below it; the client has
      // already ended its stream on the report.
    } catch is CancellationError {
      // A stop, or the tool that reported and stopped the generation:
      // cancelled, not failed, so nothing is said.
    } catch {
      if #available(iOS 27.0, macOS 27.0, *) {
        // The typed failures the framework throws now; a `false` is the
        // untyped ones, said as they are.
        if mapError(id, error) { return }
      }
      sendError(id, "other", "\(error)")
    }
  }

  @available(iOS 26.0, macOS 26.0, *)
  private func runGeneration(_ id: String, _ args: [String: Any]) async throws {
    let instructions = args["instructions"] as? String ?? ""
    let prompt = args["prompt"] as? String ?? ""
    let temperature = args["temperature"] as? Double
    // The user's cap, sent only where they set one.
    let maxTokens = args["maxTokens"] as? Int

    var tools = [any Tool]()
    for spec in (args["tools"] as? [[String: Any]]) ?? [] {
      // A tool whose schema will not convert is left out rather than
      // half-offered: a call the framework cannot decode is the worse
      // failure of the two.
      guard let name = spec["name"] as? String,
            let dynamic = schema(spec["schema"] as? [String: Any] ?? [:], name),
            let parameters = try? GenerationSchema(root: dynamic, dependencies: [])
      else { continue }
      tools.append(BridgeTool(
        name: name,
        description: spec["description"] as? String ?? "",
        parameters: parameters,
        report: { [weak self] name, json in
          self?.toolCall(id, name, json)
        }))
    }

    var entries = [Transcript.Entry]()
    // A seeded transcript's instructions are where the session reads its
    // tools' definitions from, so the entry is owed wherever there are tools.
    if !instructions.isEmpty || !tools.isEmpty {
      entries.append(.instructions(Transcript.Instructions(
        segments: instructions.isEmpty
          ? [] : [.text(Transcript.TextSegment(content: instructions))],
        toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) })))
    }
    for entry in (args["history"] as? [[String: Any]]) ?? [] {
      guard let text = entry["text"] as? String, !text.isEmpty else { continue }
      let isAssistant = entry["role"] as? String == "assistant"
      let segment = Transcript.Segment.text(
        Transcript.TextSegment(content: text))
      entries.append(isAssistant
          ? .response(Transcript.Response(assetIDs: [], segments: [segment]))
          : .prompt(Transcript.Prompt(segments: [segment])))
    }

    let session = LanguageModelSession(
      model: .default, tools: tools, transcript: Transcript(entries: entries))
    let stream = session.streamResponse(
      to: prompt,
      options: GenerationOptions(
        temperature: temperature, maximumResponseTokens: maxTokens))
    // The snapshots arrive cumulative, and the client appends frames as deltas,
    // so only the suffix past what was last said crosses the channel; the
    // framework's content only grows.
    var sent = ""
    for try await part in stream {
      let text: String = part.content
      guard text.hasPrefix(sent), text != sent else { continue }
      send("text", ["id": id, "text": String(text.dropFirst(sent.count))])
      sent = text
    }

    // The session keeps the request's counts from iOS 27 on; a turn's compact
    // threshold reads them off the done frame, and below 27 the estimate
    // stands.
    var usage = [String: Any]()
    if #available(iOS 27.0, macOS 27.0, *) {
      let counts = session.usage
      let input = counts.input.totalTokenCount
      let output = counts.output.totalTokenCount
      if input > 0 || output > 0 {
        usage = [
          "inputTokens": input,
          "outputTokens": output,
          "cachedTokens": counts.input.cachedTokenCount,
          "reasoningTokens": counts.output.reasoningTokenCount,
        ]
      }
    }
    var done = ["id": id, "finish": "stop"] as [String: Any]
    done.merge(usage) { first, _ in first }
    send("done", done)
  }

  private func toolCall(_ id: String, _ name: String, _ arguments: String) {
    send("toolCall", ["id": id, "name": name, "arguments": arguments])
    // The generation ends here even where the framework would have carried on,
    // and says so with `done`: what makes the reported call the only one a turn
    // answers.
    send("done", ["id": id, "finish": "tool_calls"])
    finishGeneration(id)
  }

  @available(iOS 27.0, macOS 27.0, *)
  /// `true` when the error was one of the framework's typed failures and has
  /// been said.
  private func mapError(_ id: String, _ error: Error) -> Bool {
    switch error {
    case let modelError as LanguageModelError:
      sendError(id, code(of: modelError), "\(modelError)")
      return true
    case let assets as SystemLanguageModel.Error:
      sendError(id, "assets", "\(assets)")
      return true
    default:
      return false
    }
  }
}

/// What `BridgeTool` throws the moment it has forwarded its call.
struct BridgeHandoff: Error {}

/// One of the agent's tools, as the framework sees it: the arguments are the
/// `schema` the Dart side sent, converted below into the framework's dynamic
/// schema.
@available(iOS 26.0, macOS 26.0, *)
struct BridgeTool: Tool {
  let name: String
  let description: String
  var parameters: GenerationSchema

  typealias Arguments = GeneratedContent

  let report: @Sendable (_ name: String, _ arguments: String) -> Void

  func call(arguments: GeneratedContent) async throws -> String {
    report(name, arguments.jsonString)
    throw BridgeHandoff()
  }
}

@available(iOS 26.0, macOS 26.0, *)
extension AppleFmChannel {
  /// The framework's failures, in the words the Dart side's error map acts
  /// on — short tokens, no prose, the model's own `\(error)` riding beside.
  @available(iOS 27.0, macOS 27.0, *)
  private func code(of error: LanguageModelError) -> String {
    switch error {
    case .contextSizeExceeded: return "context"
    case .rateLimited: return "rate-limit"
    case .guardrailViolation: return "guardrail"
    case .refusal: return "guardrail"
    case .unsupportedLanguageOrLocale: return "language"
    case .timeout: return "resources"
    default: return "other"
    }
  }

  /// A JSON schema, as the agent's tools carry it, into the framework's dynamic
  /// schema: objects, the scalar leaves, arrays and enums; a shape outside
  /// those degrades to a String leaf.
  /// shortcut: no numeric/length guides, when a tool's quality says one is
  /// wanted.
  ///
  /// **Every named node is named by its path**, rooted at the tool's name: the
  /// framework compiles all the tools' schemas into one grammar, and a nested
  /// object or enum sharing a name with a root is read as a reference back to
  /// that root. The `title` a schema carries is not unique, so it is not used.
  private func schema(_ json: [String: Any], _ path: String) -> DynamicGenerationSchema? {
    switch json["type"] as? String {
    case "object":
      let required = Set((json["required"] as? [String]) ?? [])
      var properties = [DynamicGenerationSchema.Property]()
      for (name, spec) in (json["properties"] as? [String: Any]) ?? [:] {
        guard let spec = spec as? [String: Any],
              let schema = self.schema(spec, "\(path)_\(name)")
        else { continue }
        properties.append(DynamicGenerationSchema.Property(
          name: name,
          description: spec["description"] as? String,
          schema: schema,
          isOptional: !required.contains(name)))
      }
      return DynamicGenerationSchema(
        name: path,
        description: json["description"] as? String,
        properties: properties)
    case "array":
      if let items = json["items"] as? [String: Any],
         let element = schema(items, "\(path)_item") {
        return DynamicGenerationSchema(arrayOf: element)
      }
      return DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self))
    case "integer":
      return DynamicGenerationSchema(type: Int.self)
    case "number":
      return DynamicGenerationSchema(type: Double.self)
    case "boolean":
      return DynamicGenerationSchema(type: Bool.self)
    case "string":
      // An enum is the model's list of answers, which is what the guide is
      // for; anything else is one free string.
      let choices = (json["enum"] as? [String] ?? []).filter { !$0.isEmpty }
      if choices.count > 1 {
        return DynamicGenerationSchema(name: path, anyOf: choices)
      }
      return DynamicGenerationSchema(type: String.self)
    default:
      return DynamicGenerationSchema(type: String.self)
    }
  }
}
