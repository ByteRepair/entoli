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
    return [for (final message in messages) _entry(type, message)];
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

  static HealthEntry _entry(SampledType type, HealthSampleMessage m) {
    final start = _time(m.startMs);
    final end = _time(m.endMs);
    return switch (type) {
      MeasuredType() => Measurement(type, start, m.value!),
      BloodPressureType() => BloodPressure(
        start,
        systolic: m.value!,
        diastolic: m.diastolic!,
      ),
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

  static HealthSampleMessage _message(HealthEntry entry) => switch (entry) {
    Measurement(:final at, :final value) => HealthSampleMessage(
      startMs: _ms(at),
      endMs: _ms(at),
      value: value,
    ),
    BloodPressure(:final at, :final systolic, :final diastolic) =>
      HealthSampleMessage(
        startMs: _ms(at),
        endMs: _ms(at),
        value: systolic,
        diastolic: diastolic,
      ),
    Amount(:final start, :final end, :final value) => HealthSampleMessage(
      startMs: _ms(start),
      endMs: _ms(end),
      value: value,
    ),
    Sleep(:final start, :final end, :final stage) => HealthSampleMessage(
      startMs: _ms(start),
      endMs: _ms(end),
      label: stage.id,
    ),
    Workout(
      :final start,
      :final end,
      :final activity,
      :final energy,
      :final distance,
    ) =>
      HealthSampleMessage(
        startMs: _ms(start),
        endMs: _ms(end),
        label: activity.id,
        energyKcal: energy,
        distanceM: distance,
      ),
  };

  static int _ms(DateTime time) => time.millisecondsSinceEpoch;

  static DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

  static Future<T> _said<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      throw HealthError(e.message ?? e.code);
    }
  }

  static IntegrationAccess _access(HealthAccessMessage access) =>
      switch (access) {
        HealthAccessMessage.granted => IntegrationAccess.granted,
        HealthAccessMessage.notAsked => IntegrationAccess.notAsked,
        HealthAccessMessage.denied => IntegrationAccess.denied,
      };
}
