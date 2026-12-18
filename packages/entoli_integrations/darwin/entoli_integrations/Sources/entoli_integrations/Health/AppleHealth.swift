#if os(iOS)
  import HealthKit
  import UIKit

  /// The health integration over HealthKit. HealthKit never says whether
  /// reading was allowed, so as not to reveal what the user keeps: a type
  /// the user refused reads as empty, and access is granted once the sheet
  /// has been shown. Writing it does say. Every answer is sent on the main
  /// thread, HealthKit answering on its own.
  final class AppleHealth: HealthApi {
    private let store = HKHealthStore()

    func available() throws -> Bool { HKHealthStore.isHealthDataAvailable() }

    func access(completion: @escaping (Result<HealthAccessMessage, Error>) -> Void) {
      store.getRequestStatusForAuthorization(toShare: Self.writes, read: Self.reads) {
        status, error in
        Self.answer(completion) {
          if let error { throw error }
          return status == .unnecessary ? .granted : .notAsked
        }
      }
    }

    func requestAccess(completion: @escaping (Result<HealthAccessMessage, Error>) -> Void) {
      store.requestAuthorization(toShare: Self.writes, read: Self.reads) { _, error in
        if let error {
          return Self.answer(completion) { throw error }
        }
        self.access(completion: completion)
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
      let sampleType: HKSampleType
      do {
        sampleType = try Self.sampleType(type)
      } catch {
        return Self.answer(completion) { throw error }
      }
      let query = HKSampleQuery(
        sampleType: sampleType,
        predicate: Self.between(fromMs, toMs),
        limit: Int(limit),
        sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]
      ) { _, found, error in
        Self.answer(completion) {
          if let error { throw Self.said(error, type) }
          return (found ?? []).compactMap { Self.wire($0, type) }
        }
      }
      store.execute(query)
    }

    func dailyTotals(
      type: String, fromMs: Int64, toMs: Int64,
      completion: @escaping (Result<[HealthTotalMessage], Error>) -> Void
    ) {
      guard let (identifier, unit, scale) = Self.quantities[type], Self.totals.contains(type) else {
        return Self.answer(completion) { throw Self.unknown(type) }
      }
      let from = Self.date(fromMs)
      let to = Self.date(toMs)
      let query = HKStatisticsCollectionQuery(
        quantityType: HKQuantityType(identifier),
        quantitySamplePredicate: Self.between(fromMs, toMs),
        options: .cumulativeSum,
        anchorDate: Calendar.current.startOfDay(for: from),
        intervalComponents: DateComponents(day: 1))
      query.initialResultsHandler = { _, results, error in
        Self.answer(completion) {
          if let error { throw Self.said(error, type) }
          var days: [HealthTotalMessage] = []
          results?.enumerateStatistics(from: from, to: to) { statistics, _ in
            guard let sum = statistics.sumQuantity() else { return }
            days.append(
              HealthTotalMessage(
                dayStartMs: Self.ms(statistics.startDate),
                value: sum.doubleValue(for: unit) * scale))
          }
          return days
        }
      }
      store.execute(query)
    }

    func log(
      type: String, sample: HealthSampleMessage,
      completion: @escaping (Result<Void, Error>) -> Void
    ) {
      if type == "workouts" { return logWorkout(sample, completion: completion) }
      let object: HKSample
      do {
        object = try Self.object(type, sample)
      } catch {
        return Self.answer(completion) { throw error }
      }
      let checked: HKObjectType =
        type == "blood_pressure" ? HKQuantityType(.bloodPressureSystolic) : object.sampleType
      if store.authorizationStatus(for: checked) != .sharingAuthorized {
        return Self.answer(completion) { throw Self.refused("log", type) }
      }
      store.save(object) { _, error in
        Self.answer(completion) {
          if let error { throw Self.said(error, type, "log") }
        }
      }
    }

    /// A workout is built, so what it burned and covered is its own: the
    /// samples added during it are its statistics, as a watch's are.
    private func logWorkout(
      _ sample: HealthSampleMessage, completion: @escaping (Result<Void, Error>) -> Void
    ) {
      guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
        return Self.answer(completion) { throw Self.refused("log", "workouts") }
      }
      let activity = Self.activityType(sample.label)
      let configuration = HKWorkoutConfiguration()
      configuration.activityType = activity
      let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
      let start = Self.date(sample.startMs)
      let end = Self.date(sample.endMs)
      var samples: [HKSample] = []
      if let kcal = sample.energyKcal {
        samples.append(
          HKQuantitySample(
            type: HKQuantityType(.activeEnergyBurned),
            quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: start, end: end))
      }
      if let meters = sample.distanceM {
        samples.append(
          HKQuantitySample(
            type: HKQuantityType(Self.distanceType(activity)),
            quantity: HKQuantity(unit: .meter(), doubleValue: meters), start: start, end: end))
      }
      Task {
        do {
          try await builder.beginCollection(at: start)
          if !samples.isEmpty { try await builder.addSamples(samples) }
          try await builder.endCollection(at: end)
          _ = try await builder.finishWorkout()
          Self.answer(completion) {}
        } catch {
          builder.discardWorkout()
          Self.answer(completion) { throw Self.said(error, "workouts", "log") }
        }
      }
    }

    // MARK: The types

    /// The core's type ids, each a HealthKit quantity in the core's unit;
    /// a percentage is kept 0 to 1 by HealthKit and crosses 0 to 100.
    private static let quantities: [String: (HKQuantityTypeIdentifier, HKUnit, Double)] = [
      "steps": (.stepCount, .count(), 1),
      "distance": (.distanceWalkingRunning, .meter(), 1),
      "active_energy": (.activeEnergyBurned, .kilocalorie(), 1),
      "dietary_energy": (.dietaryEnergyConsumed, .kilocalorie(), 1),
      "water": (.dietaryWater, .liter(), 1),
      "floors": (.flightsClimbed, .count(), 1),
      "heart_rate": (.heartRate, perMinute, 1),
      "resting_heart_rate": (.restingHeartRate, perMinute, 1),
      "oxygen_saturation": (.oxygenSaturation, .percent(), 100),
      "respiratory_rate": (.respiratoryRate, perMinute, 1),
      "body_temperature": (.bodyTemperature, .degreeCelsius(), 1),
      "blood_glucose": (.bloodGlucose, mmolPerLiter, 1),
      "weight": (.bodyMass, .gramUnit(with: .kilo), 1),
      "height": (.height, .meter(), 1),
      "body_fat": (.bodyFatPercentage, .percent(), 100),
    ]

    private static let totals: Set<String> = [
      "steps", "distance", "active_energy", "dietary_energy", "water", "floors",
    ]

    private static let perMinute = HKUnit.count().unitDivided(by: .minute())
    private static let mmHg = HKUnit.millimeterOfMercury()
    private static let mmolPerLiter = HKUnit.moleUnit(
      with: .milli, molarMass: HKUnitMolarMassBloodGlucose
    ).unitDivided(by: .liter())

    private static let pressure: Set<HKSampleType> = [
      HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic),
    ]

    private static let writes: Set<HKSampleType> = Set(
      quantities.values.map { HKQuantityType($0.0) }
    ).union(pressure).union([
      HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(),
      HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming),
    ])

    private static let reads: Set<HKObjectType> = Set(writes.map { $0 as HKObjectType })

    private static func sampleType(_ type: String) throws -> HKSampleType {
      if let (identifier, _, _) = quantities[type] { return HKQuantityType(identifier) }
      switch type {
      case "blood_pressure": return HKCorrelationType(.bloodPressure)
      case "sleep": return HKCategoryType(.sleepAnalysis)
      case "workouts": return HKObjectType.workoutType()
      default: throw unknown(type)
      }
    }

    private static func wire(_ sample: HKSample, _ type: String) -> HealthSampleMessage? {
      let start = ms(sample.startDate)
      let end = ms(sample.endDate)
      switch sample {
      case let quantity as HKQuantitySample:
        guard let (_, unit, scale) = quantities[type] else { return nil }
        return HealthSampleMessage(
          startMs: start, endMs: end, value: quantity.quantity.doubleValue(for: unit) * scale)
      case let correlation as HKCorrelation:
        let systolic = correlation.objects(for: HKQuantityType(.bloodPressureSystolic)).first
        let diastolic = correlation.objects(for: HKQuantityType(.bloodPressureDiastolic)).first
        return HealthSampleMessage(
          startMs: start, endMs: end,
          value: (systolic as? HKQuantitySample)?.quantity.doubleValue(for: mmHg),
          diastolic: (diastolic as? HKQuantitySample)?.quantity.doubleValue(for: mmHg))
      case let workout as HKWorkout:
        let distance = [HKQuantityTypeIdentifier.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
          .lazy.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity() }.first
        return HealthSampleMessage(
          startMs: start, endMs: end, label: activity(workout.workoutActivityType),
          energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?
            .doubleValue(for: .kilocalorie()),
          distanceM: distance?.doubleValue(for: .meter()))
      case let category as HKCategorySample:
        return HealthSampleMessage(startMs: start, endMs: end, label: stage(category.value))
      default:
        return nil
      }
    }

    private static func object(_ type: String, _ sample: HealthSampleMessage) throws -> HKSample {
      let start = date(sample.startMs)
      let end = date(sample.endMs)
      let value = sample.value ?? 0
      if let (identifier, unit, scale) = quantities[type] {
        return HKQuantitySample(
          type: HKQuantityType(identifier),
          quantity: HKQuantity(unit: unit, doubleValue: value / scale),
          start: start, end: end)
      }
      switch type {
      case "blood_pressure":
        let systolic = HKQuantitySample(
          type: HKQuantityType(.bloodPressureSystolic),
          quantity: HKQuantity(unit: mmHg, doubleValue: value), start: start, end: end)
        let diastolic = HKQuantitySample(
          type: HKQuantityType(.bloodPressureDiastolic),
          quantity: HKQuantity(unit: mmHg, doubleValue: sample.diastolic ?? 0),
          start: start, end: end)
        return HKCorrelation(
          type: HKCorrelationType(.bloodPressure), start: start, end: end,
          objects: [systolic, diastolic])
      case "sleep":
        return HKCategorySample(
          type: HKCategoryType(.sleepAnalysis),
          value: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
          start: start, end: end)
      default:
        throw unknown(type)
      }
    }

    /// The core's names, shared with Health Connect's: Apple's "core" is
    /// light sleep.
    private static func stage(_ value: Int) -> String {
      switch HKCategoryValueSleepAnalysis(rawValue: value) {
      case .inBed: "in_bed"
      case .awake: "awake"
      case .asleepCore: "light"
      case .asleepDeep: "deep"
      case .asleepREM: "rem"
      default: "asleep"
      }
    }

    /// The core's activity names, each with the types it reads from; the
    /// first is the one it is logged as.
    private static let activities: [(String, [HKWorkoutActivityType])] = [
      ("running", [.running]),
      ("walking", [.walking]),
      ("hiking", [.hiking]),
      ("cycling", [.cycling]),
      ("swimming", [.swimming]),
      ("strength_training", [.traditionalStrengthTraining, .functionalStrengthTraining]),
      ("hiit", [.highIntensityIntervalTraining]),
      ("yoga", [.yoga]),
      ("pilates", [.pilates]),
      ("rowing", [.rowing]),
      ("elliptical", [.elliptical]),
      ("stair_climbing", [.stairClimbing, .stairs]),
      ("dancing", [.cardioDance, .socialDance]),
      ("tennis", [.tennis]),
      ("soccer", [.soccer]),
      ("basketball", [.basketball]),
    ]

    private static func activity(_ type: HKWorkoutActivityType) -> String {
      activities.first { $0.1.contains(type) }?.0 ?? "other"
    }

    private static func activityType(_ name: String?) -> HKWorkoutActivityType {
      activities.first { $0.0 == name }?.1.first ?? .other
    }

    private static func distanceType(_ activity: HKWorkoutActivityType) -> HKQuantityTypeIdentifier {
      switch activity {
      case .cycling: .distanceCycling
      case .swimming: .distanceSwimming
      default: .distanceWalkingRunning
      }
    }

    // MARK: Answers

    private static func answer<T>(
      _ completion: @escaping (Result<T, Error>) -> Void, _ work: () throws -> T
    ) {
      let result = Result { try work() }
      DispatchQueue.main.async { completion(result) }
    }

    private static func said(_ error: Error, _ type: String, _ verb: String = "read") -> Error {
      if (error as? HKError)?.code == .errorAuthorizationDenied { return refused(verb, type) }
      return error
    }

    private static func refused(_ verb: String, _ type: String) -> HealthError {
      HealthError(
        code: "denied",
        message: "Entoli may not \(verb) \(type): the user can allow it in the Health app, under Entoli.",
        details: nil)
    }

    private static func unknown(_ type: String) -> HealthError {
      HealthError(code: "unknown", message: "This device cannot do that with \(type).", details: nil)
    }

    private static func between(_ fromMs: Int64, _ toMs: Int64) -> NSPredicate {
      HKQuery.predicateForSamples(withStart: date(fromMs), end: date(toMs), options: [])
    }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    private static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
  }
#endif
