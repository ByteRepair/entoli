import "package:entoli_core/agent/integrations/clock/clock_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";

import "android_clock.g.dart";

/// Alarms and timers handed to the Clock app over Android's `AlarmClock`
/// intents. The Clock app keeps them, so Entoli cannot list or cancel them;
/// all Android lets an app read is when the next alarm rings.
class AndroidClock extends ClockIntegration implements ReadsNextAlarm {
  final _api = AndroidClockApi();

  @override
  Future<bool> available() => _api.available();

  /// Setting an alarm is a permission granted at install.
  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() => access();

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<ClockAlarm?> setAlarm(
    int hour,
    int minute, {
    String? label,
    Set<Weekday> days = const {},
  }) async {
    await _api.setAlarm(hour, minute, label, [
      for (final day in days) day.index + 1,
    ]);
    return null;
  }

  @override
  Future<ClockAlarm?> setTimer(Duration duration, {String? label}) async {
    await _api.setTimer(duration.inSeconds, label);
    return null;
  }

  @override
  Future<DateTime?> nextAlarm() async {
    final ms = await _api.nextAlarmMs();
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }
}
