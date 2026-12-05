#if os(iOS)
  import MessageUI
  import UIKit

  /// Shows a system compose sheet over whatever is on screen and answers how
  /// it was closed. The sheet holds its delegate weakly, so this holds each
  /// one until its sheet is gone.
  enum ComposeSheet {
    private static var open: [NSObject] = []

    static func present(_ sheet: UIViewController, delegate: NSObject) -> Bool {
      guard let top = topController() else { return false }
      open.append(delegate)
      top.present(sheet, animated: true)
      return true
    }

    static func finished(_ delegate: NSObject, _ sheet: UIViewController) {
      sheet.dismiss(animated: true)
      open.removeAll { $0 === delegate }
    }

    private static func topController() -> UIViewController? {
      let window = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)
      var top = window?.rootViewController
      while let presented = top?.presentedViewController { top = presented }
      return top
    }
  }
#endif
