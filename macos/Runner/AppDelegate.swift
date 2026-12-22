import Cocoa
import FlutterMacOS
import SwiftUI
import entoli_menu

/// The process's one fork in the road: a model host launch — the app started
/// this copy of its own executable with `entoli-models` — runs `ModelHost`
/// alone, and everything else is the app. See "The model host" in
/// macos/AGENTS.md.
@main
enum Launch {
  static func main() {
    if ProcessInfo.processInfo.arguments.contains("entoli-models") {
      let app = NSApplication.shared
      app.setActivationPolicy(.prohibited)
      ModelHost.start()
      app.run()
    } else {
      EntoliApp.main()
    }
  }
}

/// The app: its one window, whose content is the Flutter view, and the app's
/// menus. The engine is the delegate's, started before the window is asked for.
struct EntoliApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    Window("Entoli", id: "main") {
      FlutterPane(controller: delegate.flutter)
    }
    .defaultSize(width: 1100, height: 760)
    .windowToolbarStyle(.unified)
    .commands { AppCommands() }
  }
}

/// The Flutter view controller inside SwiftUI, held by a container rather than
/// handed to SwiftUI: the window reopened after a close during a turn makes a
/// new container, and the one Flutter controller can have one parent at a time.
struct FlutterPane: NSViewControllerRepresentable {
  let controller: NSViewController

  func makeNSViewController(context: Context) -> FlutterContainer {
    FlutterContainer(flutter: controller)
  }

  func updateNSViewController(_ container: FlutterContainer, context: Context) {}
}

final class FlutterContainer: NSViewController {
  private let flutter: NSViewController

  init(flutter: NSViewController) {
    self.flutter = flutter
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError("not from a nib") }

  override func loadView() {
    view = NSView()
    adopt()
  }

  override func viewWillAppear() {
    super.viewWillAppear()
    adopt()
  }

  private func adopt() {
    guard flutter.parent !== self else { return }
    flutter.view.removeFromSuperview()
    flutter.removeFromParent()
    addChild(flutter)
    flutter.view.frame = view.bounds
    flutter.view.autoresizingMask = [.width, .height]
    view.addSubview(flutter.view)
  }
}

/// A `FlutterAppDelegate` still, which is how plugins hear the app's events.
final class AppDelegate: FlutterAppDelegate {
  /// A wake launch: the trigger's launchd job started this process, so the app
  /// hides at launch. See `doneFiring`.
  static let wake = ProcessInfo.processInfo.arguments.contains("entoli-wake")

  /// Someone has looked at the app since it last went unwatched — a wake launch
  /// starts unwatched, and so does a close during a turn.
  static var watched = !wake

  /// The wake's own work has not drained yet: until `doneFiring` says so, a
  /// wake session stays even with nothing else running.
  static var wakePending = wake

  /// The one way an unwatched session ends: nobody has looked, no turn runs
  /// (`TurnHold`) and a wake's work has drained, so neither ends the app under
  /// the other. The quit waits behind the launchd queue, so no rewrite is cut
  /// between its bootout and its bootstrap; a short delay lets the caller's
  /// reply reach Dart before the process goes; the delayed quit asks again,
  /// someone having perhaps looked or a turn started in the meantime.
  static func quitIfUnwatched() {
    guard canQuit else { return }
    RemindersPlugin.launchd.async {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        if canQuit { NSApp.terminate(nil) }
      }
    }
  }

  private static var canQuit: Bool { !watched && !TurnHold.isRunning && !wakePending }

  let engine = FlutterEngine(name: "entoli", project: nil)

  /// The engine's view, with the engine running and every plugin and channel on
  /// it, made the first time anything asks: the window or the launch.
  @MainActor private(set) lazy var flutter: FlutterViewController = {
    let flutter = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    // Until Flutter's first frame the view is its own background, black
    // unless told otherwise: the window's colour instead.
    flutter.backgroundColor = .windowBackgroundColor
    engine.run(withEntrypoint: nil)
    RegisterGeneratedPlugins(registry: engine)
    let messenger = engine.binaryMessenger
    ModelHostLauncher.register(with: messenger)
    RemindersPlugin.register(with: messenger)
    ClipboardChannel.register(with: messenger)
    VoiceChannel.register(with: messenger)
    AppleFmChannel.register(with: messenger)
    IntentBridge.shared.register(with: messenger)
    TurnHold.register(with: messenger)
    return flutter
  }()

  /// Before AppKit says it finished launching: a plugin hears the launch
  /// through the delegate (`app_links` installs its URL handler here).
  override func applicationWillFinishLaunching(_ notification: Notification) {
    // A wake whose app already runs leaves at once: no second engine over one
    // store. Direct-exec launches are not deduplicated by launch services, so
    // this compares the executable itself, not just the bundle id.
    if Self.wake {
      let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
      let others = NSWorkspace.shared.runningApplications.contains {
        $0.bundleIdentifier == Bundle.main.bundleIdentifier
          && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
          && $0.executableURL?.resolvingSymlinksInPath() == executable
      }
      if others { exit(0) }
    }
    // One window, so no tabs: AppKit would otherwise put Show Tab Bar and
    // Show All Tabs in the View menu.
    NSWindow.allowsAutomaticWindowTabbing = false
    _ = flutter

    // An activation is the user's — a wake's launch and a close during a turn
    // never activate — so it makes the session watched and unhides the app.
    NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { _ in
      Self.watched = true
      NSApp.unhide(nil)
    }
    super.applicationWillFinishLaunching(notification)
  }

  /// A wake session is not an opening anyone is watching: the whole app hides,
  /// since a window ordered out alone loses to AppKit's visible-at-launch
  /// ordering. No `super`: `FlutterAppDelegate` has no such method, and the
  /// call throws.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    if Self.wake { NSApp.hide(nil) }
  }

  /// The last window closing quits the app, unless a turn is running: then the
  /// app stays windowless and goes unwatched, so the turn's end quits it. Asked
  /// here rather than of the window's close, since SwiftUI closes the window
  /// without `performClose`.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    guard TurnHold.isRunning else { return true }
    Self.watched = false
    return false
  }

  /// The Dock icon, or opening the app again, brings back the window a
  /// close during a turn left closed: SwiftUI reopens its `Window`.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool { true }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// An exported chat opened from Finder. `app_links` passes on no file URL,
  /// so it reaches Dart as `entoli://open?path=`, which `AppLink.parse` reads.
  override func application(_ application: NSApplication, open urls: [URL]) {
    super.application(application, open: urls.map(Self.link(for:)))
  }

  private static func link(for url: URL) -> URL {
    guard url.isFileURL, url.pathExtension == "entoli_chat" else { return url }
    var link = URLComponents()
    link.scheme = "entoli"
    link.host = "open"
    link.queryItems = [URLQueryItem(name: "path", value: url.path)]
    // Left as it is, a `+` in the path reads as a space in a query.
    link.percentEncodedQuery = link.percentEncodedQuery?
      .replacingOccurrences(of: "+", with: "%2B")
    return link.url ?? url
  }
}