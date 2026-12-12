import CloudKit

#if os(iOS)
  import UIKit
#else
  import AppKit
#endif

/// The notes the user's devices leave each other, as records in a zone of
/// their private database.
final class CloudBoard: NSObject, NativeCloudBoard {
  private static let container = "iCloud.\(Bundle.main.bundleIdentifier ?? "")"
  private static let recordType = "Note"
  private static let textKey = "text"

  private let events: NativeCloudBoardEvents
  private let zone = CKRecordZone(zoneName: "Sync")
  private lazy var database = CKContainer(identifier: Self.container).privateCloudDatabase
  private var listener: CKSyncEngine?

  init(events: NativeCloudBoardEvents) {
    self.events = events
  }

  func isSupported() throws -> Bool {
    #if os(iOS)
      return true
    #else
      // A build without the entitlement is ended by touching its container.
      guard let task = SecTaskCreateFromSelf(nil) else { return false }
      let services = SecTaskCopyValueForEntitlement(
        task, "com.apple.developer.icloud-services" as CFString, nil)
      return (services as? [String])?.contains("CloudKit") ?? false
    #endif
  }

  func listen() throws {
    guard listener == nil else { return }
    #if os(iOS)
      UIApplication.shared.registerForRemoteNotifications()
    #else
      NSApplication.shared.registerForRemoteNotifications()
    #endif
    listener = CKSyncEngine(
      CKSyncEngine.Configuration(database: database, stateSerialization: nil, delegate: self))
  }

  func read(completion: @escaping (Result<[String: String], Error>) -> Void) {
    answer(completion) { try await self.notes() }
  }

  func post(
    name: String, text: String, completion: @escaping (Result<Void, Error>) -> Void
  ) {
    answer(completion) {
      let record = CKRecord(recordType: Self.recordType, recordID: self.id(of: name))
      record.encryptedValues[Self.textKey] = text
      do {
        try await self.save(record)
      } catch let error as CKError where error.hasNoZone {
        // Deleted first, as one whose encryption the user reset has to be.
        _ = try? await self.database.deleteRecordZone(withID: self.zone.zoneID)
        _ = try await self.database.save(self.zone)
        try await self.save(record)
      }
    }
  }

  func takeDown(names: [String], completion: @escaping (Result<Void, Error>) -> Void) {
    answer(completion) {
      do {
        let taken = try await self.database.modifyRecords(
          saving: [], deleting: names.map(self.id(of:)))
        for result in taken.deleteResults.values { try result.get() }
      } catch let error as CKError where error.hasNoZone || error.code == .unknownItem {}
    }
  }

  private func id(of name: String) -> CKRecord.ID {
    CKRecord.ID(recordName: name, zoneID: zone.zoneID)
  }

  /// Over whatever is there: a note is whole, and the last one posted stands.
  private func save(_ record: CKRecord) async throws {
    let saved = try await database.modifyRecords(
      saving: [record], deleting: [], savePolicy: .allKeys)
    for result in saved.saveResults.values { _ = try result.get() }
  }

  private func notes() async throws -> [String: String] {
    var notes: [String: String] = [:]
    var token: CKServerChangeToken?
    var more = true
    do {
      while more {
        let page = try await database.recordZoneChanges(inZoneWith: zone.zoneID, since: token)
        for (id, result) in page.modificationResultsByID {
          let record = try result.get().record
          notes[id.recordName] = record.encryptedValues[Self.textKey] as? String
        }
        for deletion in page.deletions { notes[deletion.recordID.recordName] = nil }
        token = page.changeToken
        more = page.moreComing
      }
    } catch let error as CKError where error.hasNoZone {
      return [:]
    }
    return notes
  }

  /// Runs [work] and hands Dart its result, on the thread Flutter wants.
  private func answer<T>(
    _ completion: @escaping (Result<T, Error>) -> Void,
    _ work: @escaping () async throws -> T
  ) {
    Task { @MainActor in
      do {
        completion(.success(try await work()))
      } catch {
        completion(.failure(error))
      }
    }
  }
}

extension CloudBoard: CKSyncEngineDelegate {
  func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
    guard case .fetchedRecordZoneChanges = event else { return }
    // Not awaited: the engine reports nothing else until this returns.
    Task { await tellDart() }
  }

  /// Nothing is sent through the engine.
  func nextRecordZoneChangeBatch(
    _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
  ) async -> CKSyncEngine.RecordZoneChangeBatch? { nil }

  @MainActor
  private func tellDart() async {
    #if os(iOS)
      var hold = UIBackgroundTaskIdentifier.invalid
      // Ended exactly once: iOS kills an app that holds on past its time.
      func letGo() {
        UIApplication.shared.endBackgroundTask(hold)
        hold = .invalid
      }
      hold = UIApplication.shared.beginBackgroundTask(withName: "sync") { letGo() }
      defer { letGo() }
    #endif
    await withCheckedContinuation { done in
      events.changed { _ in done.resume() }
    }
  }
}

extension CKError {
  /// The zone is made by the first note, and goes when the user deletes the
  /// app's data from iCloud.
  fileprivate var hasNoZone: Bool {
    if code == .zoneNotFound || code == .userDeletedZone { return true }
    return partialErrorsByItemID?.values.contains { ($0 as? CKError)?.hasNoZone ?? false } ?? false
  }
}
