import FileProvider
import Flutter
import UIKit

/// The app's half of the workspaces in the Files app: it adds the provider's
/// domain, tells the provider when to look again, and opens Files at a
/// folder; and the share sheet a backup or an exported chat leaves through.
/// See "The workspaces in the Files app" in ios/AGENTS.md.
enum FilesChannel {
  static func register(with messenger: FlutterBinaryMessenger) {
    // Added on every launch, which is a no-op for a domain already there and
    // brings back one the user removed by reinstalling.
    NSFileProviderManager.add(workspaceDomain) { error in
      if let error { NSLog("[files] adding the Files domain failed: %@", "\(error)") }
    }
    // Leaving the app is when Files is about to be opened, and nothing else
    // tells the provider a command changed a workspace.
    _ = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in signal() }

    let channel = FlutterMethodChannel(name: "agent_chat/files", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "reveal":
        guard let path = (call.arguments as? [String: Any])?["path"] as? String else {
          return result(FlutterError(code: "bad-args", message: "path", details: nil))
        }
        Task { @MainActor in
          await reveal(URL(fileURLWithPath: path, isDirectory: true))
          result(nil)
        }
      case "export":
        guard let path = (call.arguments as? [String: Any])?["path"] as? String else {
          return result(FlutterError(code: "bad-args", message: "path", details: nil))
        }
        Task { @MainActor in
          result(await export(URL(fileURLWithPath: path)))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func signal() {
    NSFileProviderManager(for: workspaceDomain)?.signalEnumerator(for: .workingSet) { error in
      if let error { NSLog("[files] signalling the Files domain failed: %@", "\(error)") }
    }
  }

  /// Files at [dir], or at the nearest folder above it the tree holds.
  /// `shareddocuments://` is the scheme Files answers, with the path its
  /// user-visible URL has; where no URL comes back, Files opens where it was.
  @MainActor private static func reveal(_ dir: URL) async {
    signal()
    var target = URL(string: "shareddocuments://")!
    if let dataDir = workspaceDataDir, let manager = NSFileProviderManager(for: workspaceDomain) {
      let node = WorkspaceNode.of(dir, in: dataDir)
      for id in [node.identifier, .rootContainer] {
        guard let visible = try? await manager.getUserVisibleURL(for: id),
          var parts = URLComponents(url: visible, resolvingAgainstBaseURL: false)
        else { continue }
        parts.scheme = "shareddocuments"
        if let url = parts.url { target = url }
        break
      }
    }
    if !(await UIApplication.shared.open(target)) {
      NSLog("[files] Files would not open")
    }
  }

  /// The share sheet over [file], answering whether it went anywhere once the
  /// sheet is done with it: Dart deletes the file on the answer.
  @MainActor private static func export(_ file: URL) async -> Bool {
    // The window the user is in, where an iPad has several.
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    guard var top = scene?.keyWindow?.rootViewController else {
      NSLog("[files] no window to show the share sheet in")
      return false
    }
    while let next = top.presentedViewController { top = next }
    // A controller on its way out presents nothing and never calls back.
    guard !top.isBeingDismissed else {
      NSLog("[files] the share sheet had nowhere to open")
      return false
    }
    let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    // An iPad's popover needs an anchor; there is no button, so the middle.
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = top.view
      popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
      popover.permittedArrowDirections = []
    }
    return await withCheckedContinuation { done in
      let answer = Answer(done)
      sheet.completionWithItemsHandler = { [weak sheet] activity, completed, _, _ in
        MainActor.assumeIsolated {
          if completed || activity == nil { return answer(completed) }
          // Backing out of one activity, Mail say, leaves the sheet up on some
          // iOS versions and closes it on others: look once it has settled.
          DispatchQueue.main.async {
            MainActor.assumeIsolated {
              if sheet?.presentingViewController == nil || sheet?.isBeingDismissed == true {
                answer(false)
              }
            }
          }
        }
      }
      top.present(sheet, animated: true)
    }
  }
}

/// The share sheet's answer, given once however often the sheet calls back.
@MainActor private final class Answer {
  private var done: CheckedContinuation<Bool, Never>?

  init(_ done: CheckedContinuation<Bool, Never>) { self.done = done }

  func callAsFunction(_ sent: Bool) {
    done?.resume(returning: sent)
    done = nil
  }
}
