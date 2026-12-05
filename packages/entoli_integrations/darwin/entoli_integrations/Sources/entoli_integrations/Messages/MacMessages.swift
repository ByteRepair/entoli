#if os(macOS)
  import AppKit

  /// Messages over Apple Events: its conversations listed and a text sent.
  /// Its scripting has no draft to hand over and no history to read; the
  /// history is `MacMessageHistory`'s.
  final class MacMessages: AppleMessagesApi {
    private let automation = Automation("com.apple.MobileSMS")
    private let script = Script(
      #"""
      on listchats(lim)
        set out to {}
        tell application "Messages"
          repeat with c in chats
            if (count of out) ≥ lim then exit repeat
            set handles to {}
            repeat with p in participants of c
              set end of handles to handle of p
            end repeat
            set chatName to ""
            try
              set chatName to name of c
            end try
            if chatName is missing value then set chatName to ""
            set svc to ""
            try
              set svc to (service type of account of c) as text
            end try
            set end of out to {id of c, chatName, handles, svc}
          end repeat
        end tell
        return out
      end listchats

      on sendtext(t, chatId, recipient)
        tell application "Messages"
          if chatId is not "" then
            send t to chat id chatId
          else
            set svc to first account whose service type is iMessage
            send t to participant recipient of svc
          end if
        end tell
      end sendtext
      """#)

    func available() throws -> Bool { true }

    func access() throws -> AppleMessagesAccess { Self.access(automation.access()) }

    func requestAccess(completion: @escaping (Result<AppleMessagesAccess, Error>) -> Void) {
      automation.request { completion(.success(Self.access($0))) }
    }

    func openSystemSettings() throws { Automation.openSettings() }

    func chats(limit: Int64, completion: @escaping (Result<[AppleChat], Error>) -> Void) {
      script.call("listchats", [NSAppleEventDescriptor(int32: Int32(limit))]) { result in
        completion(
          result.map { reply in
            reply.items.compactMap { row in
              let f = row.items
              guard f.count == 4, let id = f[0].text else { return nil }
              return AppleChat(
                id: id, name: f[1].text, participants: f[2].items.compactMap(\.text),
                service: f[3].text)
            }
          })
      }
    }

    func send(
      text: String, chatId: String?, recipient: String?,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      script.call(
        "sendtext",
        [
          NSAppleEventDescriptor(string: text), NSAppleEventDescriptor(string: chatId ?? ""),
          NSAppleEventDescriptor(string: recipient ?? ""),
        ]
      ) { completion($0.map { _ in () }) }
    }

    func draft(
      recipients: [String], text: String,
      completion: @escaping (Result<AppleMessageDraftOutcome, Error>) -> Void
    ) {
      completion(
        .failure(
          AppleMessagesError(
            code: "unsupported", message: "Messages on macOS has no draft to hand over.",
            details: nil)))
    }

    private static func access(_ access: Automation.Access) -> AppleMessagesAccess {
      switch access {
      case .granted: .granted
      case .notAsked: .notAsked
      case .denied: .denied
      }
    }
  }
#endif
