import "../../../model/cards/countdown.dart";
import "../../../model/date_words.dart" show timeOfDay;
import "../../../model/formatting.dart" show plural;
import "../../../model/l10n/translation.dart";
import "../../tools/agent_tool.dart";
import "../integration.dart";
import "../tool_answer.dart";

final clockKind = IntegrationKind(
  id: "clock",
  label: Phrase((tr) => tr.catalog.clock),
  description: Phrase((tr) => tr.catalog.letsTheAgentSetAlarms),
);

enum Weekday { monday, tuesday, wednesday, thursday, friday, saturday, sunday }

/// A time of day as the model reads and writes it: 24-hour HH:MM.
String _hhmm(int hour, int minute) =>
    "${hour.toString().padLeft(2, "0")}:${minute.toString().padLeft(2, "0")}";

/// An alarm or a timer as the clock holds it.
class ClockAlarm {
  const ClockAlarm({
    this.id,
    required this.timer,
    this.firesAt,
    this.hour,
    this.minute,
    this.label,
    this.days = const {},
  });

  /// What cancelling it names; null where the platform does not say.
  final String? id;
  final bool timer;
  final DateTime? firesAt;

  /// The time of day of an alarm that repeats, or that the platform names
  /// no date for.
  final int? hour;
  final int? minute;
  final String? label;
  final Set<Weekday> days;

  Map<String, Object> toJson() => {
    "id": ?id,
    "kind": timer ? "timer" : "alarm",
    "fires_at": ?(firesAt == null ? null : wireTime(firesAt!)),
    if (firesAt == null && hour != null) "time": _hhmm(hour!, minute ?? 0),
    "label": ?label,
    if (days.isNotEmpty) "repeats": [for (final day in days) day.name],
  };
}

/// The device's clock: alarms and timers the agent sets, each once the user
/// approves. AlarmKit on iOS, the Clock app's intents on Android. What a
/// platform can do past setting them is an interface its class implements
/// — [ListsAlarms], [ReadsNextAlarm] — and a tool is offered for each it
/// does.
abstract class ClockIntegration extends Integration {
  @override
  IntegrationKind get kind => clockKind;

  @override
  bool get trusted => true;

  /// Sets an alarm at [hour]:[minute], on [days] or once, and answers it as
  /// the clock holds it, or null where the clock takes it without saying.
  Future<ClockAlarm?> setAlarm(
    int hour,
    int minute, {
    String? label,
    Set<Weekday> days = const {},
  });

  Future<ClockAlarm?> setTimer(Duration duration, {String? label});

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    ClockSetAlarmTool(offer, this),
    ClockSetTimerTool(offer, this),
    if (this case final ListsAlarms clock) ...[
      ClockAlarmsTool(offer, this, clock),
      ClockCancelTool(offer, this, clock),
    ] else if (this case final ReadsNextAlarm clock)
      ClockNextAlarmTool(offer, this, clock),
  ];
}

/// A clock that lists, and cancels, the alarms and timers Entoli set.
abstract interface class ListsAlarms {
  Future<List<ClockAlarm>> alarms();

  Future<void> cancel(String id);
}

/// A clock that says when the device's next alarm rings, whoever set it:
/// all Android lets an app read.
abstract interface class ReadsNextAlarm {
  Future<DateTime?> nextAlarm();
}

typedef AlarmRequest = ({
  int hour,
  int minute,
  String? label,
  Set<Weekday> days,
});

class ClockSetAlarmTool extends IntegrationCallTool<AlarmRequest> {
  ClockSetAlarmTool(super.offer, this.integration);

  @override
  final ClockIntegration integration;

  @override
  String get name => "clock_set_alarm";

  @override
  bool get changes => true;

  @override
  String get failure => "The alarm could not be set";

  @override
  String get fragment =>
      "`clock_set_alarm` and `clock_set_timer` to wake or "
      "remind the user on this device";

  @override
  String get description =>
      "Set an alarm on the user's device at a time of day, in its local "
      "time: once, at the next such time, or on the `repeats` days.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "time": {"type": "string", "description": "24-hour HH:MM."},
      "label": {"type": "string"},
      "repeats": {
        "type": "array",
        "items": {
          "type": "string",
          "enum": [for (final day in Weekday.values) day.name],
        },
      },
    },
    "required": ["time"],
  };

  @override
  AlarmRequest parse(ToolArgs args) {
    final time = args.requireString("time");
    final match = RegExp(r"^(\d{1,2}):(\d{2})$").firstMatch(time);
    final hour = int.tryParse(match?.group(1) ?? "");
    final minute = int.tryParse(match?.group(2) ?? "");
    if (hour == null || minute == null || hour > 23 || minute > 59) {
      throw const ToolArgError("`time` is 24-hour HH:MM, like 07:30.");
    }
    final days = args.choices("repeats", Weekday.values).toSet();
    return (
      hour: hour,
      minute: minute,
      label: args.string("label"),
      days: days,
    );
  }

  @override
  Future<String> describe(AlarmRequest request) async {
    final time = timeOfDay(
      DateTime(2000, 1, 1, request.hour, request.minute),
      englishWords,
    );
    final label = request.label == null ? "" : " “${request.label}”";
    final days = request.days.isEmpty
        ? ""
        : " on ${request.days.map((d) => d.name).join(", ")}";
    return "Alarm$label at $time$days";
  }

  @override
  Future<Object?> perform(AlarmRequest request) async {
    final alarm = await integration.setAlarm(
      request.hour,
      request.minute,
      label: request.label,
      days: request.days,
    );
    return alarm?.toJson() ?? "Handed to the Clock app.";
  }
}

typedef TimerRequest = ({Duration duration, String? label});

class ClockSetTimerTool extends IntegrationCallTool<TimerRequest> {
  ClockSetTimerTool(super.offer, this.integration);

  @override
  final ClockIntegration integration;

  @override
  String get name => "clock_set_timer";

  @override
  bool get changes => true;

  @override
  String get failure => "The timer could not be set";

  @override
  String get description =>
      "Start a timer on the user's device that rings once `seconds` have "
      "passed.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "seconds": {"type": "integer", "minimum": 1},
      "label": {"type": "string"},
    },
    "required": ["seconds"],
  };

  @override
  TimerRequest parse(ToolArgs args) {
    final seconds = args.integer("seconds", min: 1, max: 86400);
    if (seconds == null) throw const ToolArgError("Say `seconds`.");
    return (duration: Duration(seconds: seconds), label: args.string("label"));
  }

  @override
  Future<String> describe(TimerRequest request) async {
    final d = request.duration;
    final parts = [
      if (d.inHours > 0) plural(d.inHours, "hour"),
      if (d.inMinutes % 60 > 0) plural(d.inMinutes % 60, "minute"),
      if (d.inSeconds % 60 > 0) plural(d.inSeconds % 60, "second"),
    ];
    final label = request.label == null ? "" : " “${request.label}”";
    return "Timer$label for ${parts.join(" ")}";
  }

  @override
  Future<Object?> perform(TimerRequest request) async {
    final timer = await integration.setTimer(
      request.duration,
      label: request.label,
    );
    final countdown = Countdown(
      endsAt: timer?.firesAt ?? DateTime.now().add(request.duration),
      length: request.duration,
      label: request.label,
    );
    return ToolAnswer(
      timer?.toJson() ?? "Handed to the Clock app.",
      card: countdown,
    );
  }
}

class ClockAlarmsTool extends IntegrationReadTool {
  ClockAlarmsTool(super.offer, this.integration, this._clock);

  @override
  final ClockIntegration integration;
  final ListsAlarms _clock;

  @override
  String get name => "clock_alarms";

  @override
  String get failure => "The alarms could not be read";

  @override
  String get description =>
      "List the alarms and timers Entoli set on the user's device, with the "
      "ids `clock_cancel` takes. Alarms set in other apps are not listed.";

  @override
  Future<Object?> perform(void request) async => [
    for (final alarm in await _clock.alarms()) alarm.toJson(),
  ];
}

class ClockNextAlarmTool extends IntegrationReadTool {
  ClockNextAlarmTool(super.offer, this.integration, this._clock);

  @override
  final ClockIntegration integration;
  final ReadsNextAlarm _clock;

  @override
  String get name => "clock_next_alarm";

  @override
  String get failure => "The next alarm could not be read";

  @override
  String get description =>
      "Say when the user's next alarm rings, whichever app set it. This "
      "device lets no app read more of its alarms than that.";

  @override
  Future<Object?> perform(void request) async {
    final next = await _clock.nextAlarm();
    return {"next_alarm": next == null ? null : wireTime(next)};
  }
}

class ClockCancelTool extends IntegrationCallTool<String> {
  ClockCancelTool(super.offer, this.integration, this._clock);

  @override
  final ClockIntegration integration;
  final ListsAlarms _clock;

  @override
  String get name => "clock_cancel";

  @override
  bool get changes => true;

  @override
  String get failure => "It could not be cancelled";

  @override
  String get description =>
      "Cancel an alarm or timer Entoli set, by its id from `clock_alarms`.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string"},
    },
    "required": ["id"],
  };

  @override
  String parse(ToolArgs args) => args.requireString("id");

  @override
  Future<String> describe(String request) async {
    final alarm = (await _clock.alarms())
        .where((a) => a.id == request)
        .firstOrNull;
    if (alarm == null) {
      throw ToolArgError("No alarm or timer Entoli set has the id $request.");
    }
    final what = alarm.timer ? "timer" : "alarm";
    final label = alarm.label == null ? "" : " “${alarm.label}”";
    return "Cancel the $what$label";
  }

  @override
  Future<Object?> perform(String request) async {
    await _clock.cancel(request);
    return "Cancelled.";
  }
}
