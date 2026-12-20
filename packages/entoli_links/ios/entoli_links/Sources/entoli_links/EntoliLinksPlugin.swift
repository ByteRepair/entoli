import Flutter
import UIKit

public final class EntoliLinksPlugin: NSObject, FlutterPlugin, NativeSignInBrowser {
  public static func register(with registrar: FlutterPluginRegistrar) {
    // Held by the messenger for the life of the engine.
    NativeSignInBrowserSetup.setUp(
      binaryMessenger: registrar.messenger(), api: EntoliLinksPlugin(registrar))
  }

  private let registrar: FlutterPluginRegistrar
  private weak var shown: TitledSafariController?

  private init(_ registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
  }

  func open(url: String, title: String) throws -> Bool {
    guard let url = URL(string: url), var top = registrar.viewController else { return false }
    while let over = top.presentedViewController, !over.isBeingDismissed { top = over }
    let browser = TitledSafariController(url: url, title: title)
    top.present(browser, animated: true)
    shown = browser
    return true
  }

  func close() throws {
    // Asked of the browser itself, it would close only a sheet over it.
    shown?.presentingViewController?.dismiss(animated: true)
  }
}
