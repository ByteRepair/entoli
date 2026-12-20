import SafariServices
import UIKit

/// An SFSafariViewController under a line saying what its page is for, since
/// its own bar shows the page's host and takes no title.
final class TitledSafariController: UIViewController, SFSafariViewControllerDelegate {
  private let safari: SFSafariViewController

  init(url: URL, title: String) {
    safari = SFSafariViewController(url: url)
    super.init(nibName: nil, bundle: nil)
    self.title = title
    modalPresentationStyle = .fullScreen
    safari.delegate = self
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not in a storyboard") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground

    let label = UILabel()
    label.text = title
    label.font = .preferredFont(forTextStyle: .headline)
    label.adjustsFontForContentSizeCategory = true
    label.textAlignment = .center
    label.numberOfLines = 0
    label.accessibilityTraits = .header

    addChild(safari)
    for shown in [label, safari.view!] {
      shown.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(shown)
    }
    let safe = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
      label.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
      label.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
      safari.view.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
      safari.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      safari.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      safari.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    label.setContentHuggingPriority(.required, for: .vertical)
    label.setContentCompressionResistancePriority(.required, for: .vertical)
    safari.didMove(toParent: self)
  }

  func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
    dismiss(animated: true)
  }
}
