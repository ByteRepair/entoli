#if os(macOS)
  import AppKit
  import Carbon

  /// macOS's Automation permission for one app, which an integration that
  /// drives the app over Apple Events needs: the system's prompt is
  /// "Entoli wants to control Mail". The answer can only be read while the
  /// app runs, so the last one is remembered for when it does not.
  final class Automation {
    private let bundleId: String
    private var remembered: String { "entoli.automation.\(bundleId)" }

    init(_ bundleId: String) { self.bundleId = bundleId }

    enum Access: String { case granted, notAsked, denied }

    func access() -> Access {
      switch status(ask: false) {
      case noErr: return remember(.granted)
      case OSStatus(errAEEventNotPermitted): return remember(.denied)
      case OSStatus(errAEEventWouldRequireUserConsent): return remember(.notAsked)
      default:
        // Not running: what it said last.
        return UserDefaults.standard.string(forKey: remembered).flatMap(Access.init) ?? .notAsked
      }
    }

    /// Starts the app where it is not running, hidden, and asks: the prompt
    /// blocks, so off the main thread, answering on it.
    func request(_ completion: @escaping (Access) -> Void) {
      launch {
        DispatchQueue.global(qos: .userInitiated).async {
          let status = self.status(ask: true)
          DispatchQueue.main.async {
            switch status {
            case noErr: completion(self.remember(.granted))
            case OSStatus(errAEEventNotPermitted): completion(self.remember(.denied))
            default: completion(.notAsked)
            }
          }
        }
      }
    }

    static func openSettings() {
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
      {
        NSWorkspace.shared.open(url)
      }
    }

    var running: Bool {
      !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty
    }

    private func launch(_ then: @escaping () -> Void) {
      if running { return then() }
      guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
        return then()
      }
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      configuration.hides = true
      NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
        if let error { NSLog("[automation] %@ did not start: %@", self.bundleId, "\(error)") }
        DispatchQueue.main.async(execute: then)
      }
    }

    private func status(ask: Bool) -> OSStatus {
      let target = NSAppleEventDescriptor(bundleIdentifier: bundleId)
      guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
      return AEDeterminePermissionToAutomateTarget(
        desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    private func remember(_ access: Access) -> Access {
      if UserDefaults.standard.string(forKey: remembered) != access.rawValue {
        UserDefaults.standard.set(access.rawValue, forKey: remembered)
      }
      return access
    }
  }

  /// A compiled AppleScript whose handlers are called by name with their
  /// arguments as descriptors: nothing the model wrote is ever pasted into
  /// script source. Every call runs on one serial queue, NSAppleScript being
  /// safe on one thread at a time, and answers on the main thread.
  ///
  /// The source compiles as one unit, so a variable named after an
  /// AppleScript word (`since`, `st`, `named`) or a term of the target's
  /// dictionary (`kind`) fails every handler; multi-word camelCase avoids both.
  final class Script {
    private static let queue = DispatchQueue(label: "io.byterepair.entoli.scripting")
    private let script: NSAppleScript
    /// Read and written on `queue` only.
    private var compileError: ScriptError?

    init(_ source: String) {
      script = NSAppleScript(source: source)!
      Script.queue.async {
        var error: NSDictionary?
        if !self.script.compileAndReturnError(&error) {
          let message = error?[NSAppleScript.errorMessage] as? String ?? "unknown error"
          NSLog("[automation] a script did not compile: %@", "\(error ?? [:])")
          self.compileError = ScriptError("The integration's script did not compile: \(message)")
        }
      }
    }

    func call(
      _ handler: String, _ arguments: [NSAppleEventDescriptor] = [],
      completion: @escaping (Result<NSAppleEventDescriptor, Error>) -> Void
    ) {
      Script.queue.async {
        if let compileError = self.compileError {
          return DispatchQueue.main.async { completion(.failure(compileError)) }
        }
        let event = NSAppleEventDescriptor(
          eventClass: AEEventClass(kASAppleScriptSuite),
          eventID: AEEventID(kASSubroutineEvent),
          targetDescriptor: .currentProcess(),
          returnID: AEReturnID(kAutoGenerateReturnID),
          transactionID: AETransactionID(kAnyTransactionID))
        event.setDescriptor(
          NSAppleEventDescriptor(string: handler.lowercased()),
          forKeyword: AEKeyword(keyASSubroutineName))
        let list = NSAppleEventDescriptor.list()
        for (index, argument) in arguments.enumerated() {
          list.insert(argument, at: index + 1)
        }
        event.setParam(list, forKeyword: keyDirectObject)
        var error: NSDictionary?
        let result = self.script.executeAppleEvent(event, error: &error)
        let message = error?[NSAppleScript.errorMessage] as? String
        DispatchQueue.main.async {
          if let message {
            completion(.failure(ScriptError(message)))
          } else {
            completion(.success(result))
          }
        }
      }
    }
  }

  struct ScriptError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
  }

  extension NSAppleEventDescriptor {
    /// A list's items; a list's items are counted from one.
    var items: [NSAppleEventDescriptor] {
      guard numberOfItems > 0 else { return [] }
      return (1...numberOfItems).compactMap { atIndex($0) }
    }

    /// Text, or nil for AppleScript's `missing value` and the empty string.
    var text: String? {
      guard descriptorType != typeType, let value = stringValue, !value.isEmpty else {
        return nil
      }
      return value
    }

    /// AppleScript's `missing value`. A null descriptor is not it: a handler
    /// reads that as neither `missing value` nor `null`.
    static let missingValue = NSAppleEventDescriptor(typeCode: OSType(cMissingValue))

    static func strings(_ values: [String]) -> NSAppleEventDescriptor {
      let list = NSAppleEventDescriptor.list()
      for (index, value) in values.enumerated() {
        list.insert(NSAppleEventDescriptor(string: value), at: index + 1)
      }
      return list
    }
  }
#endif
