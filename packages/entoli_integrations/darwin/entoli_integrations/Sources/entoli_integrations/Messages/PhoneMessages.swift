#if os(iOS)
  import MessageUI
  import UIKit

  /// Text messages on iOS: the system's compose sheet. iOS lets no app read
  /// or send texts itself.
  final class PhoneMessages: AppleMessagesApi {
    func available() throws -> Bool { MFMessageComposeViewController.canSendText() }

    func access() throws -> AppleMessagesAccess { .granted }

    func requestAccess(completion: @escaping (Result<AppleMessagesAccess, Error>) -> Void) {
      completion(.success(.granted))
    }

    func openSystemSettings() throws {}

    func draft(
      recipients: [String], text: String,
      completion: @escaping (Result<AppleMessageDraftOutcome, Error>) -> Void
    ) {
      let sheet = MFMessageComposeViewController()
      let delegate = MessageSheetDelegate(completion)
      sheet.messageComposeDelegate = delegate
      sheet.recipients = recipients
      sheet.body = text
      if !ComposeSheet.present(sheet, delegate: delegate) {
        completion(
          .failure(
            AppleMessagesError(
              code: "unsupported", message: "Entoli is not on screen to show the draft.",
              details: nil)))
      }
    }

    func chats(limit: Int64, completion: @escaping (Result<[AppleChat], Error>) -> Void) {
      completion(.failure(Self.unsupported))
    }

    func send(
      text: String, chatId: String?, recipient: String?,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      completion(.failure(Self.unsupported))
    }

    private static let unsupported = AppleMessagesError(
      code: "unsupported", message: "iOS lets no app do this.", details: nil)
  }

  private final class MessageSheetDelegate: NSObject, MFMessageComposeViewControllerDelegate {
    private let completion: (Result<AppleMessageDraftOutcome, Error>) -> Void

    init(_ completion: @escaping (Result<AppleMessageDraftOutcome, Error>) -> Void) {
      self.completion = completion
    }

    func messageComposeViewController(
      _ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult
    ) {
      ComposeSheet.finished(self, controller)
      completion(.success(result == .sent ? .sent : .cancelled))
    }
  }
#endif
