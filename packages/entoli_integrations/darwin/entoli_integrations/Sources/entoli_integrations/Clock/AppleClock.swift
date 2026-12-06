#if os(iOS)
  import AlarmKit
  import SwiftUI
  import UIKit

  /// What an alarm carries; AlarmKit asks for a type even where there is
  /// nothing to carry.
  struct EntoliAlarm: AlarmMetadata {}

  /// Alarms and timers through AlarmKit: they ring over silent mode like the
  /// Clock app's, and are Entoli's own, so they list and cancel. A timer is
  /// an alarm at a fixed time rather than AlarmKit's countdown, which wants a
  /// Live Activity this app does not ship. AlarmKit keeps no label, so the
  /// labels are kept here, by the alarm's id.
  final class AppleClock: AppleClockApi {
    private var manager: AlarmManager { .shared }
    private static let labelsKey = "entoli.alarms"

    func access() throws -> AppleClockAccess { Self.access(manager.authorizationState) }

    func requestAccess(completion: @escaping (Result<AppleClockAccess, Error>) -> Void) {
      Task { @MainActor in
        do {
          completion(.success(Self.access(try await self.manager.requestAuthorization())))
        } catch {
          completion(.failure(error))
        }
      }
    }

    func openSystemSettings() throws {
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    }

    func setAlarm(
      hour: Int64, minute: Int64, label: String?, days: [Int64],
      completion: @escaping (Result<AppleAlarm, Error>) -> Void
    ) {
      let weekdays = days.compactMap(Self.weekday)
      let plan = Alarm.Schedule.relative(
        Alarm.Schedule.Relative(
          time: .init(hour: Int(hour), minute: Int(minute)),
          repeats: weekdays.isEmpty ? .never : .weekly(weekdays)))
      schedule(plan, label: label ?? "Alarm", timer: false, completion: completion)
    }

    func setTimer(
      seconds: Int64, label: String?, completion: @escaping (Result<AppleAlarm, Error>) -> Void
    ) {
      let plan = Alarm.Schedule.fixed(Date().addingTimeInterval(TimeInterval(seconds)))
      schedule(plan, label: label ?? "Timer", timer: true, completion: completion)
    }

    func alarms() throws -> [AppleAlarm] {
      let labels = Self.labels
      return try manager.alarms.map { Self.wire($0, labels[$0.id.uuidString]) }
    }

    func cancel(id: String) throws {
      guard let uuid = UUID(uuidString: id) else {
        throw AppleClockError(code: "clock", message: "No alarm has the id \(id).", details: nil)
      }
      try manager.cancel(id: uuid)
      var labels = Self.labels
      labels[id] = nil
      Self.labels = labels
    }

    private func schedule(
      _ schedule: Alarm.Schedule, label: String, timer: Bool,
      completion: @escaping (Result<AppleAlarm, Error>) -> Void
    ) {
      let alert = AlarmPresentation.Alert(
        title: LocalizedStringResource(stringLiteral: label),
        stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
      let attributes = AlarmAttributes<EntoliAlarm>(
        presentation: AlarmPresentation(alert: alert), tintColor: .orange)
      let configuration = AlarmManager.AlarmConfiguration<EntoliAlarm>(
        schedule: schedule, attributes: attributes)
      let id = UUID()
      Task { @MainActor in
        do {
          let alarm = try await self.manager.schedule(id: id, configuration: configuration)
          var labels = Self.labels
          labels[id.uuidString] = ["label": label, "timer": timer]
          Self.labels = labels
          completion(.success(Self.wire(alarm, labels[id.uuidString])))
        } catch {
          completion(.failure(error))
        }
      }
    }

    private static var labels: [String: [String: Any]] {
      get { UserDefaults.standard.dictionary(forKey: labelsKey) as? [String: [String: Any]] ?? [:] }
      set { UserDefaults.standard.set(newValue, forKey: labelsKey) }
    }

    private static func wire(_ alarm: Alarm, _ saved: [String: Any]?) -> AppleAlarm {
      var firesAt: Date?
      var hour: Int64?
      var minute: Int64?
      var days: [Int64] = []
      switch alarm.schedule {
      case .fixed(let date)?:
        firesAt = date
      case .relative(let relative)?:
        hour = Int64(relative.time.hour)
        minute = Int64(relative.time.minute)
        if case .weekly(let weekdays) = relative.repeats {
          days = weekdays.compactMap(isoDay)
        }
      default:
        break
      }
      return AppleAlarm(
        id: alarm.id.uuidString,
        timer: saved?["timer"] as? Bool ?? false,
        firesAtMs: firesAt.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) },
        hour: hour, minute: minute,
        label: saved?["label"] as? String,
        days: days)
    }

    private static let weekdays: [Locale.Weekday] = [
      .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
    ]

    private static func weekday(_ iso: Int64) -> Locale.Weekday? {
      (1...7).contains(iso) ? weekdays[Int(iso) - 1] : nil
    }

    private static func isoDay(_ weekday: Locale.Weekday) -> Int64? {
      weekdays.firstIndex(of: weekday).map { Int64($0 + 1) }
    }

    private static func access(_ state: AlarmManager.AuthorizationState) -> AppleClockAccess {
      switch state {
      case .authorized: .granted
      case .notDetermined: .notAsked
      case .denied: .denied
      @unknown default: .denied
      }
    }
  }
#endif
