#if os(macOS)
  import AppKit

  /// Mail over Apple Events: its mailboxes read, a draft opened in its own
  /// window, a message sent. A message is named by its account, its mailbox
  /// and Mail's id for it, which is unique only within a mailbox.
  final class MacMail: AppleMailApi {
    private let automation = Automation("com.apple.mail")
    private let script = Script(
      #"""
      on listmailboxes()
        set out to {}
        tell application "Mail"
          repeat with a in accounts
            repeat with m in mailboxes of a
              set end of out to {name of a, name of m, unread count of m}
            end repeat
          end repeat
        end tell
        return out
      end listmailboxes

      on inboxof(a)
        tell application "Mail"
          repeat with candidate in {"INBOX", "Inbox"}
            try
              return mailbox (candidate as text) of a
            end try
          end repeat
        end tell
        error "The account " & (name of a) & " has no inbox."
      end inboxof

      -- Each mailbox's messages newer than sinceDate, or its newest few, with
      -- what a listing shows, read in one event per property.
      -- (Not `since`: AppleScript reserves it, and the whole script then fails to compile.)
      on searchmail(acct, mbox, fromText, subj, unreadOnly, sinceDate, lim)
        set out to {}
        tell application "Mail"
          if acct is "" then
            set targets to accounts
          else
            set targets to {account acct}
          end if
          repeat with a in targets
            if mbox is "" then
              set box to my inboxof(a)
            else
              set box to mailbox mbox of a
            end if
            if sinceDate is missing value then
              set total to count of messages of box
              set n to lim * 4
              if n > total then set n to total
              if n is 0 then
                set spec to {}
              else
                set spec to a reference to (messages 1 thru n of box)
              end if
            else
              set spec to a reference to (messages of box whose date received ≥ sinceDate)
            end if
            if spec is not {} then
              set {ids, senders, subjects, dates, reads} to {id, sender, subject, date received, read status} of spec
              repeat with i from 1 to count of ids
                set keep to true
                if fromText is not "" and (item i of senders) does not contain fromText then set keep to false
                if subj is not "" and (item i of subjects) does not contain subj then set keep to false
                if unreadOnly and (item i of reads) then set keep to false
                if keep then
                  set end of out to {(item i of ids) as text, name of a, name of box, item i of senders, item i of subjects, item i of dates, item i of reads}
                end if
              end repeat
            end if
          end repeat
        end tell
        return out
      end searchmail

      on readmessage(acct, mbox, mid)
        tell application "Mail"
          set m to first message of mailbox mbox of account acct whose id is (mid as integer)
          set tos to {}
          repeat with r in to recipients of m
            set end of tos to address of r
          end repeat
          set ccs to {}
          repeat with r in cc recipients of m
            set end of ccs to address of r
          end repeat
          return {mid, acct, mbox, sender of m, subject of m, date received of m, read status of m, tos, ccs, content of m}
        end tell
      end readmessage

      on compose(toList, ccList, bccList, subj, body, sendNow)
        tell application "Mail"
          set m to make new outgoing message with properties {subject:subj, content:body, visible:(not sendNow)}
          tell m
            repeat with a in toList
              make new to recipient at end of to recipients with properties {address:a}
            end repeat
            repeat with a in ccList
              make new cc recipient at end of cc recipients with properties {address:a}
            end repeat
            repeat with a in bccList
              make new bcc recipient at end of bcc recipients with properties {address:a}
            end repeat
          end tell
          if sendNow then
            send m
          else
            activate
          end if
        end tell
      end compose
      """#)

    func available() throws -> Bool {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") != nil
    }

    func access() throws -> AppleMailAccess { Self.access(automation.access()) }

    func requestAccess(completion: @escaping (Result<AppleMailAccess, Error>) -> Void) {
      automation.request { completion(.success(Self.access($0))) }
    }

    func openSystemSettings() throws { Automation.openSettings() }

    func mailboxes(completion: @escaping (Result<[AppleMailbox], Error>) -> Void) {
      script.call("listmailboxes") { result in
        completion(
          result.map { reply in
            reply.items.compactMap { row in
              let f = row.items
              guard f.count == 3 else { return nil }
              return AppleMailbox(
                account: f[0].text ?? "", name: f[1].text ?? "",
                unread: Int64(f[2].int32Value))
            }
          })
      }
    }

    func search(
      query: AppleMailQuery, completion: @escaping (Result<[AppleMailSummary], Error>) -> Void
    ) {
      let since =
        query.sinceMs.map {
          NSAppleEventDescriptor(date: Date(timeIntervalSince1970: Double($0) / 1000))
        } ?? .missingValue
      script.call(
        "searchmail",
        [
          NSAppleEventDescriptor(string: query.account ?? ""),
          NSAppleEventDescriptor(string: query.mailbox ?? ""),
          NSAppleEventDescriptor(string: query.from ?? ""),
          NSAppleEventDescriptor(string: query.subject ?? ""),
          NSAppleEventDescriptor(boolean: query.unreadOnly),
          since,
          NSAppleEventDescriptor(int32: Int32(query.limit)),
        ]
      ) { result in
        completion(
          result.map { reply in
            let summaries = reply.items.compactMap(Self.summary)
            return Array(
              summaries.sorted { $0.dateMs > $1.dateMs }.prefix(Int(query.limit)))
          })
      }
    }

    func message(id: String, completion: @escaping (Result<AppleMailMessage, Error>) -> Void) {
      let parts = id.components(separatedBy: "\u{1F}")
      guard parts.count == 3 else {
        return completion(.failure(Self.failure("There is no message with the id \(id).")))
      }
      script.call(
        "readmessage",
        [
          NSAppleEventDescriptor(string: parts[0]), NSAppleEventDescriptor(string: parts[1]),
          NSAppleEventDescriptor(string: parts[2]),
        ]
      ) { result in
        completion(
          result.flatMap { reply in
            let f = reply.items
            guard f.count == 10, let summary = Self.summary(fields: Array(f[0..<7])) else {
              return .failure(Self.failure("There is no message with the id \(id)."))
            }
            return .success(
              AppleMailMessage(
                summary: summary, to: f[7].items.compactMap(\.text),
                cc: f[8].items.compactMap(\.text), body: f[9].text ?? ""))
          })
      }
    }

    func draft(
      draft: AppleMailDraft, completion: @escaping (Result<AppleDraftOutcome, Error>) -> Void
    ) {
      compose(draft, sendNow: false) { completion($0.map { .opened }) }
    }

    func send(draft: AppleMailDraft, completion: @escaping (Result<Void, Error>) -> Void) {
      compose(draft, sendNow: true, completion)
    }

    private func compose(
      _ draft: AppleMailDraft, sendNow: Bool, _ completion: @escaping (Result<Void, Error>) -> Void
    ) {
      script.call(
        "compose",
        [
          .strings(draft.to), .strings(draft.cc), .strings(draft.bcc),
          NSAppleEventDescriptor(string: draft.subject),
          NSAppleEventDescriptor(string: draft.body),
          NSAppleEventDescriptor(boolean: sendNow),
        ]
      ) { completion($0.map { _ in () }) }
    }

    private static func summary(_ row: NSAppleEventDescriptor) -> AppleMailSummary? {
      summary(fields: row.items)
    }

    /// id, account, mailbox, sender, subject, date, read.
    private static func summary(fields f: [NSAppleEventDescriptor]) -> AppleMailSummary? {
      guard f.count == 7, let id = f[0].stringValue, let account = f[1].text,
        let mailbox = f[2].text
      else { return nil }
      return AppleMailSummary(
        id: [account, mailbox, id].joined(separator: "\u{1F}"),
        account: account, mailbox: mailbox, from: f[3].text ?? "", subject: f[4].text ?? "",
        dateMs: Int64(((f[5].dateValue ?? Date()).timeIntervalSince1970 * 1000).rounded()),
        read: f[6].booleanValue)
    }

    private static func failure(_ message: String) -> AppleMailError {
      AppleMailError(code: "mail", message: message, details: nil)
    }

    private static func access(_ access: Automation.Access) -> AppleMailAccess {
      switch access {
      case .granted: .granted
      case .notAsked: .notAsked
      case .denied: .denied
      }
    }
  }
#endif
