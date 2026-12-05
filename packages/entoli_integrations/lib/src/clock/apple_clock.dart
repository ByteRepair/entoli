import "package:entoli_core/agent/integrations/clock/clock_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";

import "apple_clock.g.dart";

/// Alarms and timers from AlarmKit, on iOS: they ring like the Clock app's,
/// silent mode or not, and list and cancel because they are Entoli's own.
class AppleClock extends ClockIntegration implements ListsAlarms {
  final _api = AppleClockApi();

  @override
  Future<IntegrationAccess> access() async => _access(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      _access(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<ClockAlarm> setAlarm(
    int hour,
    int minute, {
    String? label,
    Set<Weekday> days = const {},
  }) async => _alarm(
    await _api.setAlarm(hour, minute, label, [
      for (final day in days) day.index + 1,
    ]),
  );

  @override
  Future<ClockAlarm> setTimer(Duration duration, {String? label}) async =>
      _alarm(await _api.setTimer(duration.inSeconds, label));

  @override
  Future<List<ClockAlarm>> alarms() async => [
    for (final alarm in await _api.alarms()) _alarm(alarm),
  ];

  @override
  Future<void> cancel(String id) => _api.cancel(id);

  static ClockAlarm _alarm(AppleAlarm a) => ClockAlarm(
    id: a.id,
    timer: a.timer,
    firesAt: a.firesAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(a.firesAtMs!),
    hour: a.hour,
    minute: a.minute,
    label: a.label,
    days: {for (final day in a.days) Weekday.values[day - 1]},
  );

  static IntegrationAccess _access(AppleClockAccess access) => switch (access) {
    AppleClockAccess.granted => IntegrationAccess.granted,
    AppleClockAccess.notAsked => IntegrationAccess.notAsked,
    AppleClockAccess.denied => IntegrationAccess.denied,
  };
}
