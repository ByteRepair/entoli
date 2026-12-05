#if os(iOS)
  import MessageUI
  import UIKit

  /// Email on iOS: the system's compose sheet. iOS lets no app read mail, so
  /// everything past a draft answers that it cannot.
  final class PhoneMail: AppleMailApi {
    func available() throws -> Bool { MFMailComposeViewController.canSendMail() }

    /// The sheet needs no permission: the user sends from it themselves.
    func access() throws -> AppleMailAccess { .granted }

    func requestAccess(completion: @escaping (Result<AppleMailAccess, Error>) -> Void) {
      completion(.success(.granted))
    }

    func openSystemSettings() throws {}

    func draft(
      draft: AppleMailDraft, completion: @escaping (Result<AppleDraftOutcome, Error>) -> Void
    ) {
      let sheet = MFMailComposeViewController()
      let delegate = MailSheetDelegate(completion)
      sheet.mailComposeDelegate = delegate
      sheet.setToRecipients(draft.to)
      sheet.setCcRecipients(draft.cc)
      sheet.setBccRecipients(draft.bcc)
      sheet.setSubject(draft.subject)
      sheet.setMessageBody(draft.body, isHTML: false)
      if !ComposeSheet.present(sheet, delegate: delegate) {
        completion(.failure(Self.unsupported("Entoli is not on screen to show the draft.")))
      }
    }

    func mailboxes(completion: @escaping (Result<[AppleMailbox], Error>) -> Void) {
      completion(.failure(Self.unsupported()))
    }

    func search(
      query: AppleMailQuery, completion: @escaping (Result<[AppleMailSummary], Error>) -> Void
    ) {
      completion(.failure(Self.unsupported()))
    }

    func message(id: String, completion: @escaping (Result<AppleMailMessage, Error>) -> Void) {
      completion(.failure(Self.unsupported()))
    }

    func send(draft: AppleMailDraft, completion: @escaping (Result<Void, Error>) -> Void) {
      completion(.failure(Self.unsupported()))
    }

    private static func unsupported(_ message: String = "iOS lets no app do this.")
      -> AppleMailError
    {
      AppleMailError(code: "unsupported", message: message, details: nil)
    }
  }

  private final class MailSheetDelegate: NSObject, MFMailComposeViewControllerDelegate {
    private let completion: (Result<AppleDraftOutcome, Error>) -> Void

    init(_ completion: @escaping (Result<AppleDraftOutcome, Error>) -> Void) {
      self.completion = completion
    }

    func mailComposeController(
      _ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
      error: Error?
    ) {
      ComposeSheet.finished(self, controller)
      if let error { return completion(.failure(error)) }
      let outcome: AppleDraftOutcome =
        switch result {
        case .sent: .sent
        case .saved: .saved
        default: .cancelled
        }
      completion(.success(outcome))
    }
  }
#endif
