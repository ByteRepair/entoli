#if os(iOS)
  import HealthKit
  import UIKit

  /// The health integration over HealthKit: each call finds the type's
  /// `HealthKind` and hands it the work. HealthKit never says whether
  /// reading was allowed, so as not to reveal what the user keeps: a type
  /// the user refused reads as empty, and access is granted once the sheet
  /// has been shown. Every answer is sent on the main thread.
  final class AppleHealth: HealthApi {
    private let store = HKHealthStore()

    func available() throws -> Bool { HKHealthStore.isHealthDataAvailable() }

    func access(completion: @escaping (Result<HealthAccessMessage, Error>) -> Void) {
      answer(completion) { try await self.access() }
    }

    func requestAccess(completion: @escaping (Result<HealthAccessMessage, Error>) -> Void) {
      answer(completion) {
        let types = HealthKinds.permissions
        try await self.store.requestAuthorization(toShare: types, read: types)
        return try await self.access()
      }
    }

    func openSystemSettings() throws {
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    }

    func samples(
      type: String, fromMs: Int64, toMs: Int64, limit: Int64,
      completion: @escaping (Result<[HealthSampleMessage], Error>) -> Void
    ) {
      answer(completion, doing: "read \(type)") {
        let kind = try Self.kind(type)
        let query = HKSampleQueryDescriptor(
          predicates: [.sample(type: kind.sampleType, predicate: .between(Date(ms: fromMs), Date(ms: toMs)))],
          sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
          limit: Int(limit))
        return try await query.result(for: self.store).compactMap(kind.message)
      }
    }

    func dailyTotals(
      type: String, fromMs: Int64, toMs: Int64,
      completion: @escaping (Result<[HealthTotalMessage], Error>) -> Void
    ) {
      answer(completion, doing: "read \(type)") {
        guard let kind = try Self.kind(type) as? Quantity else {
          throw HealthError.unknown(type)
        }
        return try await kind.dailyTotals(from: Date(ms: fromMs), to: Date(ms: toMs), in: self.store)
      }
    }

    func log(
      type: String, sample: HealthSampleMessage,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      answer(completion, doing: "log \(type)") {
        try await Self.kind(type).log(sample, in: self.store)
      }
    }

    private func access() async throws -> HealthAccessMessage {
      let types = HealthKinds.permissions
      let status = try await store.statusForAuthorizationRequest(toShare: types, read: types)
      return status == .unnecessary ? .granted : .notAsked
    }

    private static func kind(_ id: String) throws -> HealthKind {
      guard let kind = HealthKinds.named(id) else { throw HealthError.unknown(id) }
      return kind
    }

    /// [work]'s answer, sent on the main thread; a write HealthKit refused
    /// is said as what the user can do about it.
    private func answer<T>(
      _ completion: @escaping (Result<T, Error>) -> Void, doing: String? = nil,
      _ work: @escaping () async throws -> T
    ) {
      Task { @MainActor in
        do {
          completion(.success(try await work()))
        } catch let error as HKError where error.code == .errorAuthorizationDenied {
          completion(.failure(HealthError(code: "denied", message: doing, details: nil)))
        } catch {
          completion(.failure(error))
        }
      }
    }
  }
#endif
