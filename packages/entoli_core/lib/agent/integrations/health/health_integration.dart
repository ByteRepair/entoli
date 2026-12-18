import "../../../model/date_words.dart" show shortDate, timeOfDay;
import "../../../model/l10n/translation.dart";
import "../../tools/agent_tool.dart";
import "../integration.dart";

final healthKind = IntegrationKind(
  id: "health",
  skill: "device-health",
  label: Phrase((tr) => tr.catalog.health),
  description: Phrase((tr) => tr.catalog.letsTheAgentReadHealth),
);

/// How a type's data is shaped, which decides what reading it answers and
/// what logging it takes.
enum HealthShape {
  /// Summed over time, like steps: read as daily totals, logged over a span.
  total,

  /// One measurement at a moment, like weight.
  sample,

  /// A span with a name, like a night's sleep stage or a workout.
  span,
}

/// What the health store holds that every platform shares, in one unit
/// each, so the model never converts. [id] is what the model and both
/// platforms name it by.
enum HealthType {
  steps("steps", HealthShape.total, "count"),
  distance("distance", HealthShape.total, "m"),
  activeEnergy("active_energy", HealthShape.total, "kcal"),
  dietaryEnergy("dietary_energy", HealthShape.total, "kcal"),
  water("water", HealthShape.total, "L"),
  floors("floors", HealthShape.total, "count"),
  heartRate("heart_rate", HealthShape.sample, "bpm"),
  restingHeartRate("resting_heart_rate", HealthShape.sample, "bpm"),
  oxygenSaturation("oxygen_saturation", HealthShape.sample, "%"),
  respiratoryRate("respiratory_rate", HealthShape.sample, "breaths/min"),
  bodyTemperature("body_temperature", HealthShape.sample, "°C"),
  bloodPressure("blood_pressure", HealthShape.sample, "mmHg"),
  bloodGlucose("blood_glucose", HealthShape.sample, "mmol/L"),
  weight("weight", HealthShape.sample, "kg"),
  height("height", HealthShape.sample, "m"),
  bodyFat("body_fat", HealthShape.sample, "%"),
  sleep("sleep", HealthShape.span, null),
  workouts("workouts", HealthShape.span, null);

  const HealthType(this.id, this.shape, this.unit);

  final String id;
  final HealthShape shape;
  final String? unit;

  static HealthType? named(String id) =>
      values.where((type) => type.id == id).firstOrNull;
}

/// One measurement or span. [value] is in its type's unit; [diastolic] is
/// a blood pressure's second number; [label] names a sleep stage or a
/// workout's activity, whose [energy] burned is in kcal and [distance] in
/// metres.
class HealthSample {
  const HealthSample({
    required this.start,
    required this.end,
    this.value,
    this.diastolic,
    this.label,
    this.energy,
    this.distance,
  });

  final DateTime start;
  final DateTime end;
  final double? value;
  final double? diastolic;
  final String? label;
  final double? energy;
  final double? distance;

  Map<String, Object> toJson(HealthType type) => {
    if (type.shape == HealthShape.sample)
      "time": wireTime(start)
    else ...{
      "start": wireTime(start),
      "end": wireTime(end),
    },
    if (type == HealthType.bloodPressure) ...{
      "systolic": ?_round(value),
      "diastolic": ?_round(diastolic),
    } else
      "value": ?_round(value),
    "stage": ?(type == HealthType.sleep ? label : null),
    "activity": ?(type == HealthType.workouts ? label : null),
    "energy_kcal": ?_round(energy),
    "distance_m": ?_round(distance),
  };
}

/// What a [HealthShape.total] type summed to over one local day.
class HealthTotal {
  const HealthTotal(this.day, this.value);

  final DateTime day;
  final double value;

  Map<String, Object> toJson() => {
    "date": wireDate(day),
    "total": _round(value)!,
  };
}

num? _round(double? value) {
  if (value == null) return null;
  final rounded = (value * 100).round() / 100;
  return rounded == rounded.roundToDouble() ? rounded.toInt() : rounded;
}

/// The sleep stages both platforms name, as the model reads them.
const sleepStages = ["asleep", "in_bed", "awake", "light", "deep", "rem"];

/// The workout activities both platforms name; any other reads as `other`.
const workoutActivities = [
  "running",
  "walking",
  "hiking",
  "cycling",
  "swimming",
  "strength_training",
  "hiit",
  "yoga",
  "pilates",
  "rowing",
  "elliptical",
  "stair_climbing",
  "dancing",
  "tennis",
  "soccer",
  "basketball",
  "other",
];

/// The device's health store: Health Connect on Android, HealthKit on
/// iOS. The agent reads what the user allowed, and logs a measurement or a
/// workout once the user approves it.
abstract class HealthIntegration extends Integration {
  @override
  IntegrationKind get kind => healthKind;

  /// Numbers and the app's own words: nothing anyone wrote reaches the
  /// model through it.
  @override
  bool get trusted => true;

  /// The measurements or spans of [type] between [from] and [to], the
  /// newest [limit] of them.
  Future<List<HealthSample>> samples(
    HealthType type,
    DateTime from,
    DateTime to, {
    required int limit,
  });

  /// The daily totals of a [HealthShape.total] type, the platform taking
  /// out what two sources counted twice.
  Future<List<HealthTotal>> dailyTotals(
    HealthType type,
    DateTime from,
    DateTime to,
  );

  Future<void> log(HealthType type, HealthSample sample);

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    HealthReadTool(offer, this),
    HealthLogTool(offer, this),
  ];
}

/// What the store refused or could not do, worded for the model.
class HealthError implements Exception {
  const HealthError(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef HealthQuery = ({HealthType type, DateTime from, DateTime to});

class HealthReadTool extends IntegrationCallTool<HealthQuery> {
  HealthReadTool(super.offer, this.integration);

  @override
  final HealthIntegration integration;

  static const _limit = 300;

  @override
  String get name => "health_read";

  @override
  Phrase? get runningLabel => Phrase((tr) => tr.transcript.readingHealthData);

  @override
  String get failure => "The health data could not be read";

  @override
  String get description =>
      "Read one type of the user's health data between two times. Totals "
      "(steps, distance, energy, water, floors) come as one sum per local "
      "day; measurements as each reading, the newest $_limit at most; sleep "
      "and workouts as spans, a workout with its energy and distance "
      "where recorded. Without `from` it starts a week ago; without "
      "`to` it runs to now. Units: $_units.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "type": {
        "type": "string",
        "enum": [for (final type in HealthType.values) type.id],
      },
      "from": {"type": "string", "description": "ISO 8601 start."},
      "to": {"type": "string", "description": "ISO 8601 end."},
    },
    "required": ["type"],
  };

  @override
  HealthQuery parse(ToolArgs args) {
    final type = _type(args);
    final to = args.time("to") ?? DateTime.now();
    final from = args.time("from") ?? to.subtract(const Duration(days: 7));
    if (!to.isAfter(from)) throw const ToolArgError("`to` is after `from`.");
    return (type: type, from: from, to: to);
  }

  @override
  Future<String> describe(HealthQuery request) async =>
      "${request.type.id} from ${shortDate(request.from, englishWords)} to "
      "${shortDate(request.to, englishWords)}";

  @override
  Future<Object?> perform(HealthQuery request) async {
    final type = request.type;
    if (type.shape == HealthShape.total) {
      final totals = await integration.dailyTotals(
        type,
        request.from,
        request.to,
      );
      return {
        "unit": type.unit,
        "days": [for (final total in totals) total.toJson()],
      };
    }
    final found = await integration.samples(
      type,
      request.from,
      request.to,
      limit: _limit + 1,
    );
    final samples = [...found]..sort((a, b) => a.start.compareTo(b.start));
    final kept = samples.length > _limit
        ? samples.sublist(samples.length - _limit)
        : samples;
    return {
      "unit": ?type.unit,
      if (type == HealthType.sleep) "stages": sleepStages,
      "samples": [for (final sample in kept) sample.toJson(type)],
      if (samples.length > _limit)
        "note": "Only the newest $_limit; ask for a shorter span for more.",
    };
  }
}

typedef HealthEntry = ({HealthType type, HealthSample sample});

class HealthLogTool extends IntegrationCallTool<HealthEntry> {
  HealthLogTool(super.offer, this.integration);

  @override
  final HealthIntegration integration;

  @override
  String get name => "health_log";

  @override
  bool get changes => true;

  @override
  String get failure => "It could not be logged";

  @override
  String get description =>
      "Log one entry in the user's health data. A measurement is at `start`, now without it. A "
      "total (steps, water…) or sleep spans `start` to `end`; without "
      "them it is the minute before now. Blood pressure is `value` "
      "systolic and `diastolic`. Sleep logs a span asleep. A workout spans "
      "`start` to `end` and names its `activity`, with the `energy` burned "
      "in kcal and the `distance` in metres where known. Units: $_units.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "type": {
        "type": "string",
        "enum": [for (final type in HealthType.values) type.id],
      },
      "value": {"type": "number"},
      "activity": {"type": "string", "enum": workoutActivities},
      "energy": {"type": "number", "description": "kcal, a workout's."},
      "distance": {"type": "number", "description": "Metres, a workout's."},
      "diastolic": {"type": "number"},
      "start": {"type": "string", "description": "ISO 8601."},
      "end": {"type": "string", "description": "ISO 8601."},
    },
    "required": ["type"],
  };

  @override
  HealthEntry parse(ToolArgs args) {
    final type = _type(args);
    final value = args.number("value");
    final diastolic = args.number("diastolic");
    final energy = args.number("energy");
    final distance = args.number("distance");
    final spanOnly = type == HealthType.sleep || type == HealthType.workouts;
    if (!spanOnly && value == null) throw const ToolArgError("Say `value`.");
    for (final (key, number) in [
      ("value", value),
      ("energy", energy),
      ("distance", distance),
    ]) {
      if (number != null && number < 0) {
        throw ToolArgError("`$key` is not negative.");
      }
    }
    final activity = args.string("activity");
    if (type == HealthType.workouts) {
      if (activity == null) throw const ToolArgError("Say `activity`.");
      if (!workoutActivities.contains(activity)) {
        throw ToolArgError(
          "`activity` takes: ${workoutActivities.join(", ")}.",
        );
      }
    }
    if (type == HealthType.bloodPressure && diastolic == null) {
      throw const ToolArgError("Say `diastolic` with blood pressure.");
    }
    final start = args.time("start");
    final end = args.time("end");
    if (type.shape == HealthShape.sample) {
      final at = start ?? DateTime.now();
      return (
        type: type,
        sample: HealthSample(
          start: at,
          end: at,
          value: value,
          diastolic: diastolic,
        ),
      );
    }
    if (spanOnly && (start == null || end == null)) {
      throw ToolArgError("${type.id} needs `start` and `end`.");
    }
    const minute = Duration(minutes: 1);
    final to = start == null ? end ?? DateTime.now() : end ?? start.add(minute);
    final from = start ?? to.subtract(minute);
    if (!to.isAfter(from)) throw const ToolArgError("`end` is after `start`.");
    return (
      type: type,
      sample: HealthSample(
        start: from,
        end: to,
        value: spanOnly ? null : value,
        label: switch (type) {
          HealthType.sleep => "asleep",
          HealthType.workouts => activity,
          _ => null,
        },
        energy: type == HealthType.workouts ? energy : null,
        distance: type == HealthType.workouts ? distance : null,
      ),
    );
  }

  @override
  Future<String> describe(HealthEntry request) async {
    final type = request.type;
    final sample = request.sample;
    final words = type == HealthType.workouts
        ? "${sample.label!.replaceAll("_", " ")} workout"
        : type.id.replaceAll("_", " ");
    final amount = switch (type) {
      HealthType.sleep => "",
      HealthType.workouts => [
        if (sample.energy != null) " ${_round(sample.energy)} kcal",
        if (sample.distance != null) " ${_round(sample.distance)} m",
      ].join(","),
      HealthType.bloodPressure =>
        " ${_round(sample.value)}/${_round(sample.diastolic)} ${type.unit}",
      _ => " ${_round(sample.value)} ${type.unit}",
    };
    final when = type.shape == HealthShape.sample
        ? "at ${_moment(sample.start)}"
        : "from ${_moment(sample.start)} to ${_moment(sample.end)}";
    return "Log $words$amount $when";
  }

  static String _moment(DateTime at) =>
      "${shortDate(at, englishWords)} ${timeOfDay(at, englishWords)}";

  @override
  Future<Object?> perform(HealthEntry request) async {
    await integration.log(request.type, request.sample);
    return "Logged.";
  }
}

final _units = [
  for (final type in HealthType.values)
    if (type.unit != null) "${type.id} ${type.unit}",
].join(", ");

HealthType _type(ToolArgs args) {
  final id = args.requireString("type");
  return HealthType.named(id) ??
      (throw ToolArgError(
        "`type` takes: ${HealthType.values.map((t) => t.id).join(", ")}.",
      ));
}
