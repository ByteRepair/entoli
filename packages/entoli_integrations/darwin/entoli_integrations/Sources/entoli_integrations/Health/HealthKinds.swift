#if os(iOS)
  import HealthKit

  /// One type the core names, as HealthKit holds it: what Entoli asks to
  /// read and write for it, how a sample of it reads, and what logging an
  /// entry of it saves. Adding a type is one entry in `HealthKinds.all`.
  protocol HealthKind {
    var id: String { get }
    /// What reading it queries.
    var sampleType: HKSampleType { get }
    var permissions: Set<HKSampleType> { get }
    func message(_ sample: HKSample) -> HealthSampleMessage?
    func log(_ entry: HealthSampleMessage, in store: HKHealthStore) async throws
  }

  enum HealthKinds {
    static let all: [HealthKind] = [
      Quantity("steps", .stepCount, .count(), summed: true),
      Quantity("distance", .distanceWalkingRunning, .meter(), summed: true),
      Quantity("active_energy", .activeEnergyBurned, .kilocalorie(), summed: true),
      Quantity("dietary_energy", .dietaryEnergyConsumed, .kilocalorie(), summed: true),
      Quantity("water", .dietaryWater, .liter(), summed: true),
      Quantity("floors", .flightsClimbed, .count(), summed: true),
      Quantity("heart_rate", .heartRate, .perMinute),
      Quantity("resting_heart_rate", .restingHeartRate, .perMinute),
      Quantity("oxygen_saturation", .oxygenSaturation, .percent(), scale: 100),
      Quantity("respiratory_rate", .respiratoryRate, .perMinute),
      Quantity("body_temperature", .bodyTemperature, .degreeCelsius()),
      Quantity("blood_glucose", .bloodGlucose, .millimolesPerLiterOfGlucose),
      Quantity("weight", .bodyMass, .gramUnit(with: .kilo)),
      Quantity("height", .height, .meter()),
      Quantity("body_fat", .bodyFatPercentage, .percent(), scale: 100),
      BloodPressureKind(),
      SleepKind(),
      WorkoutKind(),
    ]

    static func named(_ id: String) -> HealthKind? { all.first { $0.id == id } }

    static var permissions: Set<HKSampleType> { all.reduce([]) { $0.union($1.permissions) } }
  }

  /// A number HealthKit keeps as a quantity, in the core's unit. A
  /// percentage is 0 to 1 in HealthKit and 0 to 100 to the core, which
  /// [scale] says. One that is [summed] is read as daily totals.
  struct Quantity: HealthKind {
    let id: String
    let type: HKQuantityType
    let unit: HKUnit
    let scale: Double
    let summed: Bool

    init(
      _ id: String, _ identifier: HKQuantityTypeIdentifier, _ unit: HKUnit,
      scale: Double = 1, summed: Bool = false
    ) {
      self.id = id
      self.type = HKQuantityType(identifier)
      self.unit = unit
      self.scale = scale
      self.summed = summed
    }

    var sampleType: HKSampleType { type }
    var permissions: Set<HKSampleType> { [type] }

    func message(_ sample: HKSample) -> HealthSampleMessage? {
      guard let quantity = sample as? HKQuantitySample else { return nil }
      return HealthSampleMessage(
        startMs: sample.startDate.ms, endMs: sample.endDate.ms,
        value: quantity.quantity.doubleValue(for: unit) * scale)
    }

    func log(_ entry: HealthSampleMessage, in store: HKHealthStore) async throws {
      try store.requireSharing(type, for: id)
      try await store.save(
        HKQuantitySample(
          type: type, quantity: HKQuantity(unit: unit, doubleValue: (entry.value ?? 0) / scale),
          start: entry.start, end: entry.end))
    }

    /// One sum per local day, which HealthKit takes without what two
    /// sources both counted.
    func dailyTotals(from: Date, to: Date, in store: HKHealthStore) async throws
      -> [HealthTotalMessage]
    {
      let query = HKStatisticsCollectionQueryDescriptor(
        predicate: .quantitySample(type: type, predicate: .between(from, to)),
        options: .cumulativeSum,
        anchorDate: Calendar.current.startOfDay(for: from),
        intervalComponents: DateComponents(day: 1))
      var days: [HealthTotalMessage] = []
      try await query.result(for: store).enumerateStatistics(from: from, to: to) { day, _ in
        guard let sum = day.sumQuantity() else { return }
        days.append(HealthTotalMessage(dayStartMs: day.startDate.ms, value: sum.doubleValue(for: unit)))
      }
      return days
    }
  }

  /// Two quantities in one correlation, asked for and checked as the two.
  struct BloodPressureKind: HealthKind {
    let id = "blood_pressure"
    private let systolic = HKQuantityType(.bloodPressureSystolic)
    private let diastolic = HKQuantityType(.bloodPressureDiastolic)
    private let mmHg = HKUnit.millimeterOfMercury()

    var sampleType: HKSampleType { HKCorrelationType(.bloodPressure) }
    var permissions: Set<HKSampleType> { [systolic, diastolic] }

    func message(_ sample: HKSample) -> HealthSampleMessage? {
      guard let correlation = sample as? HKCorrelation else { return nil }
      func reading(_ type: HKQuantityType) -> Double? {
        (correlation.objects(for: type).first as? HKQuantitySample)?.quantity.doubleValue(for: mmHg)
      }
      return HealthSampleMessage(
        startMs: sample.startDate.ms, endMs: sample.endDate.ms,
        value: reading(systolic), diastolic: reading(diastolic))
    }

    func log(_ entry: HealthSampleMessage, in store: HKHealthStore) async throws {
      try store.requireSharing(systolic, for: id)
      func reading(_ type: HKQuantityType, _ value: Double?) -> HKQuantitySample {
        HKQuantitySample(
          type: type, quantity: HKQuantity(unit: mmHg, doubleValue: value ?? 0),
          start: entry.start, end: entry.end)
      }
      try await store.save(
        HKCorrelation(
          type: HKCorrelationType(.bloodPressure), start: entry.start, end: entry.end,
          objects: [reading(systolic, entry.value), reading(diastolic, entry.diastolic)]))
    }
  }

  /// Sleep as its stages, with the core's names: Apple's "core" sleep is
  /// Health Connect's light. What the user logs is time asleep.
  struct SleepKind: HealthKind {
    let id = "sleep"
    private let type = HKCategoryType(.sleepAnalysis)

    var sampleType: HKSampleType { type }
    var permissions: Set<HKSampleType> { [type] }

    func message(_ sample: HKSample) -> HealthSampleMessage? {
      guard let category = sample as? HKCategorySample else { return nil }
      return HealthSampleMessage(
        startMs: sample.startDate.ms, endMs: sample.endDate.ms, label: Self.stage(category.value))
    }

    func log(_ entry: HealthSampleMessage, in store: HKHealthStore) async throws {
      try store.requireSharing(type, for: id)
      try await store.save(
        HKCategorySample(
          type: type, value: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
          start: entry.start, end: entry.end))
    }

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
  }

  /// A workout is built, so what it burned and covered are its own
  /// statistics, as a watch's are.
  struct WorkoutKind: HealthKind {
    let id = "workouts"
    private let energy = HKQuantityType(.activeEnergyBurned)
    private let distances: [HKQuantityType] = [
      HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling),
      HKQuantityType(.distanceSwimming),
    ]

    var sampleType: HKSampleType { HKObjectType.workoutType() }
    var permissions: Set<HKSampleType> { Set([HKObjectType.workoutType(), energy] + distances) }

    func message(_ sample: HKSample) -> HealthSampleMessage? {
      guard let workout = sample as? HKWorkout else { return nil }
      let covered = distances.lazy.compactMap { workout.statistics(for: $0)?.sumQuantity() }.first
      return HealthSampleMessage(
        startMs: sample.startDate.ms, endMs: sample.endDate.ms,
        label: Self.activity(workout.workoutActivityType),
        energyKcal: workout.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()),
        distanceM: covered?.doubleValue(for: .meter()))
    }

    func log(_ entry: HealthSampleMessage, in store: HKHealthStore) async throws {
      try store.requireSharing(HKObjectType.workoutType(), for: id)
      let configuration = HKWorkoutConfiguration()
      configuration.activityType = Self.activityType(entry.label)
      let builder = HKWorkoutBuilder(
        healthStore: store, configuration: configuration, device: .local())
      do {
        try await builder.beginCollection(at: entry.start)
        let samples = covered(entry, configuration.activityType)
        if !samples.isEmpty { try await builder.addSamples(samples) }
        try await builder.endCollection(at: entry.end)
        _ = try await builder.finishWorkout()
      } catch {
        builder.discardWorkout()
        throw error
      }
    }

    private func covered(_ entry: HealthSampleMessage, _ activity: HKWorkoutActivityType)
      -> [HKSample]
    {
      var samples: [HKSample] = []
      if let kcal = entry.energyKcal {
        samples.append(
          HKQuantitySample(
            type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
            start: entry.start, end: entry.end))
      }
      if let meters = entry.distanceM {
        let type =
          switch activity {
          case .cycling: HKQuantityType(.distanceCycling)
          case .swimming: HKQuantityType(.distanceSwimming)
          default: HKQuantityType(.distanceWalkingRunning)
          }
        samples.append(
          HKQuantitySample(
            type: type, quantity: HKQuantity(unit: .meter(), doubleValue: meters),
            start: entry.start, end: entry.end))
      }
      return samples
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
  }

  extension HKHealthStore {
    /// HealthKit says whether writing was allowed, unlike reading.
    func requireSharing(_ type: HKObjectType, for id: String) throws {
      guard authorizationStatus(for: type) == .sharingAuthorized else {
        throw HealthError.refused("log \(id)")
      }
    }
  }

  extension HealthError {
    static func refused(_ doing: String) -> HealthError {
      HealthError(
        code: "denied",
        message: "Entoli may not \(doing): the user can allow it in the Health app, under Entoli.",
        details: nil)
    }

    static func unknown(_ id: String) -> HealthError {
      HealthError(code: "unknown", message: "This device cannot do that with \(id).", details: nil)
    }
  }

  extension HealthSampleMessage {
    var start: Date { Date(ms: startMs) }
    var end: Date { Date(ms: endMs) }
  }

  extension Date {
    init(ms: Int64) { self.init(timeIntervalSince1970: Double(ms) / 1000) }

    var ms: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
  }

  extension NSPredicate {
    static func between(_ from: Date, _ to: Date) -> NSPredicate {
      HKQuery.predicateForSamples(withStart: from, end: to, options: [])
    }
  }

  extension HKUnit {
    static let perMinute = HKUnit.count().unitDivided(by: .minute())
    static let millimolesPerLiterOfGlucose = HKUnit.moleUnit(
      with: .milli, molarMass: HKUnitMolarMassBloodGlucose
    ).unitDivided(by: .liter())
  }
#endif
