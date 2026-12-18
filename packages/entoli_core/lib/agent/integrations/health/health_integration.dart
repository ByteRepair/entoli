import "../../../model/l10n/translation.dart";
import "../../tools/agent_tool.dart";
import "../integration.dart";
import "health_data.dart";

export "health_data.dart";

final healthKind = IntegrationKind(
  id: "health",
  skill: "device-health",
  label: Phrase((tr) => tr.catalog.health),
  description: Phrase((tr) => tr.catalog.letsTheAgentReadHealth),
);

/// The device's health store: Health Connect on Android, HealthKit on iOS.
/// The agent reads what the user allowed, and logs an entry once the user
/// approves it. What each type reads and takes is its [HealthType]'s; a
/// platform only moves entries in and out of its store.
abstract class HealthIntegration extends Integration implements HealthStore {
  @override
  IntegrationKind get kind => healthKind;

  /// Numbers and the app's own words: nothing anyone wrote reaches the
  /// model through it.
  @override
  bool get trusted => true;

  /// The entries of [type] between [from] and [to], the newest [limit].
  @override
  Future<List<HealthEntry>> entries(
    SampledType type,
    DateTime from,
    DateTime to, {
    required int limit,
  });

  /// One sum per local day, the store taking out what two sources counted
  /// twice.
  @override
  Future<List<HealthTotal>> dailyTotals(
    TotalType type,
    DateTime from,
    DateTime to,
  );

  Future<void> log(HealthEntry entry);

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
      "day; measurements as each reading, the newest ${SampledType.limit} "
      "at most; sleep and workouts as spans, a workout with its energy and "
      "distance where recorded. Without `from` it starts a week ago; "
      "without `to` it runs to now. Units: ${HealthType.units}.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "type": {"type": "string", "enum": HealthType.ids},
      "from": {"type": "string", "description": "ISO 8601 start."},
      "to": {"type": "string", "description": "ISO 8601 end."},
    },
    "required": ["type"],
  };

  @override
  HealthQuery parse(ToolArgs args) {
    final type = HealthType.from(args);
    final to = args.time("to") ?? DateTime.now();
    final from = args.time("from") ?? to.subtract(const Duration(days: 7));
    if (!to.isAfter(from)) throw const ToolArgError("`to` is after `from`.");
    return (type: type, from: from, to: to);
  }

  @override
  Future<String> describe(HealthQuery request) async =>
      "${request.type.id} from ${dayWords(request.from)} to "
      "${dayWords(request.to)}";

  @override
  Future<Object?> perform(HealthQuery request) =>
      request.type.read(integration, request.from, request.to);
}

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
      "Log one entry in the user's health data. A measurement is at "
      "`start`, now without it. A total (steps, water…) spans `start` to "
      "`end`, the minute before now without them. Blood pressure is "
      "`value` systolic and `diastolic`. Sleep spans `start` to `end`, "
      "asleep. A workout spans `start` to `end` and names its `activity`, "
      "with the `energy` burned in kcal and the `distance` in metres where "
      "known. Units: ${HealthType.units}.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "type": {"type": "string", "enum": HealthType.ids},
      "value": {"type": "number"},
      "diastolic": {"type": "number"},
      "activity": {
        "type": "string",
        "enum": [for (final activity in WorkoutActivity.values) activity.id],
      },
      "energy": {"type": "number", "description": "kcal, a workout's."},
      "distance": {"type": "number", "description": "Metres, a workout's."},
      "start": {"type": "string", "description": "ISO 8601."},
      "end": {"type": "string", "description": "ISO 8601."},
    },
    "required": ["type"],
  };

  @override
  HealthEntry parse(ToolArgs args) => HealthType.from(args).parse(args);

  @override
  Future<String> describe(HealthEntry request) async => request.banner;

  @override
  Future<Object?> perform(HealthEntry request) async {
    await integration.log(request);
    return "Logged.";
  }
}
