import "../../../model/date_words.dart" show describeFire;
import "../../../model/l10n/translation.dart" show englishWords;
import "../../connectors/tool_args.dart";

/// What a type reads from: the integration, named here so the types need
/// not import it.
abstract interface class HealthStore {
  /// The entries of [type] between [from] and [to], the newest [limit].
  Future<List<HealthEntry>> entries(
    SampledType type,
    DateTime from,
    DateTime to, {
    required int limit,
  });

  /// One sum per local day from [from], a local midnight, the store
  /// taking out what two sources counted twice.
  Future<List<HealthTotal>> dailyTotals(
    TotalType type,
    DateTime from,
    DateTime to,
  );
}

/// A type of health data both stores hold, named by [id] to the model and
/// to both platforms, in one unit each so the model never converts. A type
/// knows what reading it answers and what logging it takes.
sealed class HealthType {
  const HealthType(this.id, [this.unit]);

  final String id;
  final String? unit;

  static const values = <HealthType>[
    TotalType("steps", "count"),
    TotalType("distance", "m"),
    TotalType("active_energy", "kcal"),
    TotalType("dietary_energy", "kcal"),
    TotalType("water", "L"),
    TotalType("floors", "count"),
    MeasuredType("heart_rate", "bpm"),
    MeasuredType("resting_heart_rate", "bpm"),
    MeasuredType("oxygen_saturation", "%"),
    MeasuredType("respiratory_rate", "breaths/min"),
    MeasuredType("body_temperature", "°C"),
    MeasuredType("blood_glucose", "mmol/L"),
    MeasuredType("weight", "kg"),
    MeasuredType("height", "m"),
    MeasuredType("body_fat", "%"),
    BloodPressureType(),
    SleepType(),
    WorkoutType(),
  ];

  static final ids = [for (final type in values) type.id];

  static final units = [
    for (final type in values)
      if (type.unit != null) "${type.id} ${type.unit}",
  ].join(", ");

  static HealthType? named(String id) =>
      values.where((type) => type.id == id).firstOrNull;

  /// The type a call's `type` names.
  static HealthType from(ToolArgs args) =>
      named(args.requireString("type")) ??
      (throw ToolArgError("`type` takes: ${ids.join(", ")}."));

  /// What `health_read` answers for this type between [from] and [to].
  Future<Map<String, Object?>> read(
    HealthStore store,
    DateTime from,
    DateTime to,
  );

  /// The entry a `health_log` call's [args] describe.
  HealthEntry parse(ToolArgs args);
}

/// Summed over time, like steps: read as daily totals, logged over a span.
final class TotalType extends HealthType {
  const TotalType(super.id, String super.unit);

  @override
  Future<Map<String, Object?>> read(
    HealthStore store,
    DateTime from,
    DateTime to,
  ) async {
    final midnight = DateTime(from.year, from.month, from.day);
    return {
      "unit": unit,
      "days": [
        for (final total in await store.dailyTotals(this, midnight, to))
          total.toJson(),
      ],
    };
  }

  @override
  Amount parse(ToolArgs args) {
    final (:start, :end) = _span(args, optional: true);
    return Amount(this, start, end, _amount(args, "value"));
  }
}

/// Read as each entry, the newest [limit].
sealed class SampledType extends HealthType {
  const SampledType(super.id, [super.unit]);

  static const limit = 300;

  /// What the answer says before its samples.
  Map<String, Object?> get header => {"unit": ?unit};

  @override
  Future<Map<String, Object?>> read(
    HealthStore store,
    DateTime from,
    DateTime to,
  ) async {
    final found = await store.entries(this, from, to, limit: limit + 1);
    final entries = [...found]..sort((a, b) => a.start.compareTo(b.start));
    final kept = entries.length > limit
        ? entries.sublist(entries.length - limit)
        : entries;
    return {
      ...header,
      "samples": [for (final entry in kept) entry.toJson()],
      if (entries.length > limit)
        "note": "Only the newest $limit; ask for a shorter span for more.",
    };
  }
}

/// One number at a moment, like weight.
final class MeasuredType extends SampledType {
  const MeasuredType(super.id, String super.unit);

  @override
  Measurement parse(ToolArgs args) =>
      Measurement(this, _moment(args), _amount(args, "value"));
}

final class BloodPressureType extends SampledType {
  const BloodPressureType() : super("blood_pressure", "mmHg");

  @override
  BloodPressure parse(ToolArgs args) => BloodPressure(
    _moment(args),
    systolic: _amount(args, "value"),
    diastolic: _amount(args, "diastolic"),
  );
}

final class SleepType extends SampledType {
  const SleepType() : super("sleep");

  @override
  Map<String, Object?> get header => {
    "stages": [for (final stage in SleepStage.values) stage.id],
  };

  /// What the user logs is time asleep; the stages are a tracker's.
  @override
  Sleep parse(ToolArgs args) {
    final (:start, :end) = _span(args);
    return Sleep(start, end, SleepStage.asleep);
  }
}

final class WorkoutType extends SampledType {
  const WorkoutType() : super("workouts");

  @override
  Workout parse(ToolArgs args) {
    final (:start, :end) = _span(args);
    return Workout(
      start,
      end,
      WorkoutActivity.from(args),
      energy: _optionalAmount(args, "energy"),
      distance: _optionalAmount(args, "distance"),
    );
  }
}

/// A stage of sleep, as both platforms' trackers name it: Apple's "core"
/// is Health Connect's light.
enum SleepStage {
  asleep("asleep"),
  inBed("in_bed"),
  awake("awake"),
  light("light"),
  deep("deep"),
  rem("rem");

  const SleepStage(this.id);

  final String id;

  static SleepStage named(String? id) =>
      values.where((stage) => stage.id == id).firstOrNull ?? asleep;
}

/// The activities both platforms name; any other reads as [other].
enum WorkoutActivity {
  running("running"),
  walking("walking"),
  hiking("hiking"),
  cycling("cycling"),
  swimming("swimming"),
  strengthTraining("strength_training"),
  hiit("hiit"),
  yoga("yoga"),
  pilates("pilates"),
  rowing("rowing"),
  elliptical("elliptical"),
  stairClimbing("stair_climbing"),
  dancing("dancing"),
  tennis("tennis"),
  soccer("soccer"),
  basketball("basketball"),
  other("other");

  const WorkoutActivity(this.id);

  final String id;

  static final ids = [for (final activity in values) activity.id];

  static WorkoutActivity? _named(String? id) =>
      values.where((activity) => activity.id == id).firstOrNull;

  /// What a platform's [id] names, [other] where it names none of these.
  static WorkoutActivity named(String? id) => _named(id) ?? other;

  /// The activity a call's `activity` names.
  static WorkoutActivity from(ToolArgs args) =>
      _named(args.requireString("activity")) ??
      (throw ToolArgError("`activity` takes: ${ids.join(", ")}."));
}

/// One entry in the store, as read and as logged: what the model reads of
/// it and what the approval banner says logging it does.
sealed class HealthEntry {
  const HealthEntry();

  HealthType get type;
  DateTime get start;
  DateTime get end;
  Map<String, Object> toJson();
  String get banner;
}

final class Measurement extends HealthEntry {
  const Measurement(this.type, this.at, this.value);

  @override
  final MeasuredType type;
  final DateTime at;
  final double value;

  @override
  DateTime get start => at;

  @override
  DateTime get end => at;

  @override
  Map<String, Object> toJson() => {
    "time": wireTime(at),
    "value": _round(value),
  };

  @override
  String get banner =>
      "Log ${_spoken(type.id)} ${_round(value)} ${type.unit} at ${_momentWords(at)}";
}

final class BloodPressure extends HealthEntry {
  const BloodPressure(
    this.at, {
    required this.systolic,
    required this.diastolic,
  });

  final DateTime at;
  final double systolic;
  final double diastolic;

  @override
  BloodPressureType get type => const BloodPressureType();

  @override
  DateTime get start => at;

  @override
  DateTime get end => at;

  @override
  Map<String, Object> toJson() => {
    "time": wireTime(at),
    "systolic": _round(systolic),
    "diastolic": _round(diastolic),
  };

  @override
  String get banner =>
      "Log blood pressure ${_round(systolic)}/${_round(diastolic)} mmHg at "
      "${_momentWords(at)}";
}

/// An amount of a total over a span: a glass of water, a walk's steps.
/// Read back only as part of a day's total.
final class Amount extends HealthEntry {
  const Amount(this.type, this.start, this.end, this.value);

  @override
  final TotalType type;
  @override
  final DateTime start;
  @override
  final DateTime end;
  final double value;

  @override
  Map<String, Object> toJson() => {
    "start": wireTime(start),
    "end": wireTime(end),
    "value": _round(value),
  };

  @override
  String get banner =>
      "Log ${_spoken(type.id)} ${_round(value)} ${type.unit} ${_between(start, end)}";
}

final class Sleep extends HealthEntry {
  const Sleep(this.start, this.end, this.stage);

  @override
  final DateTime start;
  @override
  final DateTime end;
  final SleepStage stage;

  @override
  SleepType get type => const SleepType();

  @override
  Map<String, Object> toJson() => {
    "start": wireTime(start),
    "end": wireTime(end),
    "stage": stage.id,
  };

  @override
  String get banner => "Log sleep ${_between(start, end)}";
}

final class Workout extends HealthEntry {
  const Workout(
    this.start,
    this.end,
    this.activity, {
    this.energy,
    this.distance,
  });

  @override
  final DateTime start;
  @override
  final DateTime end;
  final WorkoutActivity activity;

  /// Burned, in kcal.
  final double? energy;

  /// Covered, in metres.
  final double? distance;

  @override
  WorkoutType get type => const WorkoutType();

  @override
  Map<String, Object> toJson() => {
    "start": wireTime(start),
    "end": wireTime(end),
    "activity": activity.id,
    if (energy case final kcal?) "energy_kcal": _round(kcal),
    if (distance case final metres?) "distance_m": _round(metres),
  };

  @override
  String get banner => [
    "Log a ${_spoken(activity.id)} workout",
    if (energy case final kcal?) "${_round(kcal)} kcal",
    if (distance case final metres?) "${_round(metres)} m",
    _between(start, end),
  ].join(", ");
}

/// What a [TotalType] summed to over one local day.
class HealthTotal {
  const HealthTotal(this.day, this.value);

  final DateTime day;
  final double value;

  Map<String, Object> toJson() => {
    "date": wireDate(day),
    "total": _round(value),
  };
}

String _momentWords(DateTime at) =>
    describeFire(at, DateTime.now(), englishWords);

String _between(DateTime start, DateTime end) =>
    "from ${_momentWords(start)} to ${_momentWords(end)}";

String _spoken(String id) => id.replaceAll("_", " ");

/// Two decimals at most, and a whole number as one.
num _round(double value) {
  final rounded = (value * 100).round() / 100;
  return rounded == rounded.roundToDouble() ? rounded.toInt() : rounded;
}

/// No amount here is below zero.
double? _optionalAmount(ToolArgs args, String key) => args.number(key, min: 0);

double _amount(ToolArgs args, String key) =>
    _optionalAmount(args, key) ?? (throw ToolArgError("Say `$key`."));

/// `start`, or now.
DateTime _moment(ToolArgs args) => args.time("start") ?? DateTime.now();

/// `start` to `end`. Where [optional], a missing `end` is the minute after
/// `start`, and neither is the minute before now.
({DateTime start, DateTime end}) _span(ToolArgs args, {bool optional = false}) {
  var start = args.time("start");
  var end = args.time("end");
  if (!optional && (start == null || end == null)) {
    throw const ToolArgError("Say `start` and `end`.");
  }
  const minute = Duration(minutes: 1);
  end ??= start?.add(minute) ?? DateTime.now();
  start ??= end.subtract(minute);
  if (!end.isAfter(start)) throw const ToolArgError("`end` is after `start`.");
  return (start: start, end: end);
}
