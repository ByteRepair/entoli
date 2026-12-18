import "dart:io" show Platform;

import "package:entoli_core/agent/integrations/health/health_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:flutter/services.dart" show PlatformException;

import "health.g.dart";

/// Health on the phones, over one contract both answer: Health Connect on
/// Android, HealthKit on iOS. An entry crosses as one flat message, which
/// the two switches below are the only readers and writers of; a failure
/// crosses as words for the model.
class PhoneHealth extends HealthIntegration {
  PhoneHealth([HealthApi? api]) : _api = api ?? HealthApi();

  final HealthApi _api;

  @override
  Future<bool> available() => _api.available();

  @override
  Future<IntegrationAccess> access() async => _access(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      _access(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<List<HealthEntry>> entries(
    SampledType type,
    DateTime from,
    DateTime to, {
    required int limit,
  }) => _said(() async {
    final messages = await _api.samples(type.id, _ms(from), _ms(to), limit);
    return [for (final message in messages) ?_entry(type, message)];
  });

  @override
  Future<List<HealthTotal>> dailyTotals(
    TotalType type,
    DateTime from,
    DateTime to,
  ) => _said(() async {
    final totals = await _api.dailyTotals(type.id, _ms(from), _ms(to));
    return [
      for (final total in totals)
        HealthTotal(_time(total.dayStartMs), total.value),
    ];
  });

  @override
  Future<void> log(HealthEntry entry) =>
      _said(() => _api.log(entry.type.id, _message(entry)));

  /// Null where a store kept an entry without the numbers it needs, as a
  /// blood pressure correlation another app wrote with one reading.
  static HealthEntry? _entry(SampledType type, HealthSampleMessage m) {
    final start = _time(m.startMs);
    final end = _time(m.endMs);
    return switch (type) {
      MeasuredType() => switch (m.value) {
        final value? => Measurement(type, start, value),
        null => null,
      },
      BloodPressureType() => switch ((m.value, m.diastolic)) {
        (final systolic?, final diastolic?) => BloodPressure(
          start,
          systolic: systolic,
          diastolic: diastolic,
        ),
        _ => null,
      },
      SleepType() => Sleep(start, end, SleepStage.named(m.label)),
      WorkoutType() => Workout(
        start,
        end,
        WorkoutActivity.named(m.label),
        energy: m.energyKcal,
        distance: m.distanceM,
      ),
    };
  }

  static HealthSampleMessage _message(HealthEntry entry) {
    final m = HealthSampleMessage(
      startMs: _ms(entry.start),
      endMs: _ms(entry.end),
    );
    switch (entry) {
      case Measurement(:final value) || Amount(:final value):
        m.value = value;
      case BloodPressure(:final systolic, :final diastolic):
        m
          ..value = systolic
          ..diastolic = diastolic;
      case Sleep(:final stage):
        m.label = stage.id;
      case Workout(:final activity, :final energy, :final distance):
        m
          ..label = activity.id
          ..energyKcal = energy
          ..distanceM = distance;
    }
    return m;
  }

  static int _ms(DateTime time) => time.millisecondsSinceEpoch;

  static DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

  /// The platform says what failed as a code and what it was doing; the
  /// words are the adapter's, one place for both phones.
  static Future<T> _said<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      final doing = e.message ?? "reach health data";
      throw HealthError(switch (e.code) {
        "denied" =>
          "Entoli may not $doing: the user can allow it in $_settings.",
        "unknown" => "This device cannot $doing.",
        "busy" => "$_store is already asking.",
        "no-activity" => "Entoli is not on screen to ask.",
        _ => doing,
      });
    }
  }

  static String get _store =>
      Platform.isIOS ? "Apple Health" : "Health Connect";

  static String get _settings => Platform.isIOS
      ? "the Health app, under Entoli"
      : "Health Connect's settings";

  static IntegrationAccess _access(HealthAccessMessage access) =>
      switch (access) {
        HealthAccessMessage.granted => IntegrationAccess.granted,
        HealthAccessMessage.notAsked => IntegrationAccess.notAsked,
        HealthAccessMessage.denied => IntegrationAccess.denied,
      };
}
