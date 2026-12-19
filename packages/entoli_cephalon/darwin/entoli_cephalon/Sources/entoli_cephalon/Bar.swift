import AppKit
import FlutterMacOS

/// The main window as Cephalon's bar: chromeless, on top on every space,
/// bottom centre above the Dock, and out of capture. Leaving puts back all
/// it changed.
///
/// The window stays titled, its title bar hidden and see-through, rather
/// than borderless: it is SwiftUI's window, which cannot be subclassed
/// from here, and a borderless `NSWindow` cannot become key, so the bar
/// could not be typed into.
final class Bar {
  private struct Saved {
    let frame: NSRect
    let styleMask: NSWindow.StyleMask
    let level: NSWindow.Level
    let collectionBehavior: NSWindow.CollectionBehavior
    let titleVisibility: NSWindow.TitleVisibility
    let titlebarAppearsTransparent: Bool
    let toolbarVisible: Bool?
    let buttonsHidden: [Bool]
    let minSize: NSSize
    let maxSize: NSSize
    let contentMinSize: NSSize
    let contentMaxSize: NSSize
    let isMovable: Bool
    let sharingType: NSWindow.SharingType
    let autosaveName: NSWindow.FrameAutosaveName
    let isRestorable: Bool

    init(_ window: NSWindow) {
      frame = window.frame
      styleMask = window.styleMask
      level = window.level
      collectionBehavior = window.collectionBehavior
      titleVisibility = window.titleVisibility
      titlebarAppearsTransparent = window.titlebarAppearsTransparent
      toolbarVisible = window.toolbar?.isVisible
      buttonsHidden = Bar.buttons.map { window.standardWindowButton($0)?.isHidden ?? true }
      minSize = window.minSize
      maxSize = window.maxSize
      contentMinSize = window.contentMinSize
      contentMaxSize = window.contentMaxSize
      isMovable = window.isMovable
      sharingType = window.sharingType
      autosaveName = window.frameAutosaveName
      isRestorable = window.isRestorable
    }
  }

  private static let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
  private static let margin: CGFloat = 12
  private static let smallest = NSSize(width: 200, height: 32)

  private let registrar: FlutterPluginRegistrar
  private weak var window: NSWindow?
  private var saved: Saved?
  private var fullScreenExit: NSObjectProtocol?

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  func enter(height: Double) throws {
    guard let window = mainWindow() else { throw Self.noWindow }
    // A full-screen window keeps its own space and size, so it leaves
    // full screen first and becomes the bar once out.
    if window.styleMask.contains(.fullScreen) {
      fullScreenExit = NotificationCenter.default.addObserver(
        forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
      ) { [weak self] _ in
        guard let self else { return }
        self.fullScreenExit.map(NotificationCenter.default.removeObserver)
        self.fullScreenExit = nil
        self.becomeBar(window, height: height)
      }
      window.toggleFullScreen(nil)
      return
    }
    becomeBar(window, height: height)
  }

  func leave() {
    fullScreenExit.map(NotificationCenter.default.removeObserver)
    fullScreenExit = nil
    guard let saved, let window else { return }
    self.saved = nil
    window.styleMask = saved.styleMask
    window.titleVisibility = saved.titleVisibility
    window.titlebarAppearsTransparent = saved.titlebarAppearsTransparent
    if let visible = saved.toolbarVisible { window.toolbar?.isVisible = visible }
    for (button, hidden) in zip(Self.buttons, saved.buttonsHidden) {
      window.standardWindowButton(button)?.isHidden = hidden
    }
    window.level = saved.level
    window.collectionBehavior = saved.collectionBehavior
    window.isMovable = saved.isMovable
    window.sharingType = saved.sharingType
    window.minSize = saved.minSize
    window.maxSize = saved.maxSize
    window.contentMinSize = saved.contentMinSize
    window.contentMaxSize = saved.contentMaxSize
    window.setFrame(saved.frame, display: true)
    window.setFrameAutosaveName(saved.autosaveName)
    // Naming it may have loaded the frame saved under the name.
    window.setFrame(saved.frame, display: true)
    window.isRestorable = saved.isRestorable
  }

  func focus() throws {
    guard let window = self.window ?? mainWindow() else { throw Self.noWindow }
    NSApp.unhide(nil)
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }

  private func becomeBar(_ window: NSWindow, height: Double) {
    if saved == nil { saved = Saved(window) }
    self.window = window
    // A bar's frame must not become the window's saved size.
    window.setFrameAutosaveName("")
    window.isRestorable = false
    window.toolbar?.isVisible = false
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    // Not closable: Cmd-W would close the bar out from under Cephalon.
    window.styleMask = [.titled, .fullSizeContentView]
    for button in Self.buttons { window.standardWindowButton(button)?.isHidden = true }
    window.isMovable = false
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.sharingType = .none
    window.minSize = Self.smallest
    window.contentMinSize = Self.smallest
    window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    window.contentMaxSize = window.maxSize

    guard let screen = window.screen ?? NSScreen.main else { return }
    let visible = screen.visibleFrame
    let width = min(760, visible.width * 0.6)
    let content = NSRect(
      x: visible.midX - width / 2, y: visible.minY + Self.margin, width: width,
      height: max(height, Self.smallest.height))
    window.setFrame(window.frameRect(forContentRect: content), display: true)
  }

  private func mainWindow() -> NSWindow? {
    registrar.view?.window
      ?? NSApp.windows.first { !($0 is NSPanel) && $0.contentViewController != nil }
  }

  private static let noWindow = CephalonError(
    code: "noWindow", message: "Entoli's window is not open", details: nil)
}
