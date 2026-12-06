#if os(macOS)
  import AppKit
  import SQLite3

  /// What was said in Messages, read from its own database,
  /// `~/Library/Messages/chat.db`, which macOS opens to an app only with Full
  /// Disk Access. Opened read-only for each call and closed after, so
  /// Messages' own writes are never held up.
  final class MacMessageHistory: AppleMessageHistoryApi {
    private static let path = NSHomeDirectory() + "/Library/Messages/chat.db"

    /// Full Disk Access cannot be asked for, only found: the file opens, or
    /// the system refuses it.
    func access() throws -> AppleMessagesAccess {
      FileHandle(forReadingAtPath: Self.path) != nil ? .granted : .inSettings
    }

    func openSystemSettings() throws {
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
      {
        NSWorkspace.shared.open(url)
      }
    }

    func messages(
      chatId: String?, text: String?, beforeMs: Int64?, limit: Int64,
      completion: @escaping (Result<[AppleChatMessage], Error>) -> Void
    ) {
      DispatchQueue.global(qos: .userInitiated).async {
        let result = Result {
          try Self.read(chatId: chatId, text: text, beforeMs: beforeMs, limit: Int(limit))
        }
        DispatchQueue.main.async { completion(result) }
      }
    }

    /// Messages' dates are nanoseconds since 2001.
    private static let epoch2001: Int64 = 978_307_200

    private static func read(chatId: String?, text: String?, beforeMs: Int64?, limit: Int)
      throws -> [AppleChatMessage]
    {
      var db: OpaquePointer?
      guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
        sqlite3_close(db)
        throw failure("Messages' history could not be opened: Full Disk Access is off.")
      }
      defer { sqlite3_close(db) }
      let sql = """
        SELECT c.guid, m.is_from_me, h.id, m.text, m.attributedBody, m.date
        FROM message m
        JOIN chat_message_join j ON j.message_id = m.ROWID
        JOIN chat c ON c.ROWID = j.chat_id
        LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE (?1 IS NULL OR c.guid = ?1 OR c.chat_identifier = ?2)
          AND (?3 IS NULL OR m.date < ?3)
        ORDER BY m.date DESC
        LIMIT ?4
        """
      var statement: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
        throw failure(String(cString: sqlite3_errmsg(db)))
      }
      defer { sqlite3_finalize(statement) }
      let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      if let chatId {
        sqlite3_bind_text(statement, 1, chatId, -1, transient)
        // A conversation's id differs between the scripting and the
        // database by its prefix; what follows it is the same.
        let identifier = chatId.components(separatedBy: ";").last ?? chatId
        sqlite3_bind_text(statement, 2, identifier, -1, transient)
      }
      if let beforeMs {
        sqlite3_bind_int64(statement, 3, (beforeMs / 1000 - epoch2001) * 1_000_000_000)
      }
      // A query is matched after decoding, so it reads further.
      sqlite3_bind_int64(statement, 4, Int64(text == nil ? limit : 5000))
      let needle = text?.lowercased()
      var found: [AppleChatMessage] = []
      while found.count < limit, sqlite3_step(statement) == SQLITE_ROW {
        guard let body = Self.body(statement), !body.isEmpty else { continue }
        if let needle, !body.lowercased().contains(needle) { continue }
        let date = sqlite3_column_int64(statement, 5) / 1_000_000_000 + epoch2001
        found.append(
          AppleChatMessage(
            chatId: column(statement, 0) ?? "",
            fromMe: sqlite3_column_int(statement, 1) != 0,
            sender: column(statement, 2),
            text: body,
            dateMs: date * 1000))
      }
      return found
    }

    /// The text, or where newer macOS keeps it only in `attributedBody`, the
    /// archived attributed string's characters.
    private static func body(_ statement: OpaquePointer?) -> String? {
      if let text = column(statement, 3), !text.isEmpty { return text }
      guard let bytes = sqlite3_column_blob(statement, 4) else { return nil }
      let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 4)))
      // A typedstream, which NSKeyedUnarchiver cannot read.
      let archived = NSUnarchiver.unarchiveObject(with: data)
      return (archived as? NSAttributedString)?.string
    }

    private static func column(_ statement: OpaquePointer?, _ index: Int32) -> String? {
      guard let text = sqlite3_column_text(statement, index) else { return nil }
      return String(cString: text)
    }

    private static func failure(_ message: String) -> AppleMessagesError {
      AppleMessagesError(code: "history", message: message, details: nil)
    }
  }
#endif
