import "package:entoli_core/agent/integrations/health/health_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:flutter/services.dart" show PlatformException;

import "health.g.dart";

/// Health on the phones, over one contract both answer: Health Connect on
/// Android, HealthKit on iOS. A failure crosses as words for the model.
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
  Future<List<HealthSample>> samples(
    HealthType type,
    DateTime from,
    DateTime to, {
    required int limit,
  }) => _said(
    () async => [
      for (final sample in await _api.samples(
        type.id,
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
        limit,
      ))
        HealthSample(
          start: _time(sample.startMs),
          end: _time(sample.endMs),
          value: sample.value,
          diastolic: sample.diastolic,
          label: sample.label,
          energy: sample.energyKcal,
          distance: sample.distanceM,
        ),
    ],
  );

  @override
  Future<List<HealthTotal>> dailyTotals(
    HealthType type,
    DateTime from,
    DateTime to,
  ) => _said(
    () async => [
      for (final total in await _api.dailyTotals(
        type.id,
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
      ))
        HealthTotal(_time(total.dayStartMs), total.value),
    ],
  );

  @override
  Future<void> log(HealthType type, HealthSample sample) => _said(
    () => _api.log(
      type.id,
      HealthSampleMessage(
        startMs: sample.start.millisecondsSinceEpoch,
        endMs: sample.end.millisecondsSinceEpoch,
        value: sample.value,
        diastolic: sample.diastolic,
        label: sample.label,
        energyKcal: sample.energy,
        distanceM: sample.distance,
      ),
    ),
  );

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
