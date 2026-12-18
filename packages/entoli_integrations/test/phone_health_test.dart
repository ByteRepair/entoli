import "package:entoli_core/agent/integrations/health/health_integration.dart";
import "package:entoli_integrations/src/health/health.g.dart";
import "package:entoli_integrations/src/health/phone_health.dart";
import "package:flutter/services.dart" show PlatformException;
import "package:flutter_test/flutter_test.dart";

/// The platform half: what it was handed to log, and what it answers a
/// read with, or the failure it throws.
class _Store extends HealthApi {
  _Store({this.held = const [], this.refusal});

  final List<HealthSampleMessage> held;
  final PlatformException? refusal;
  final logged = <(String, HealthSampleMessage)>[];

  @override
  Future<List<HealthSampleMessage>> samples(
    String type,
    int fromMs,
    int toMs,
    int limit,
  ) async => refusal == null ? held : throw refusal!;

  @override
  Future<void> log(String type, HealthSampleMessage sample) async =>
      logged.add((type, sample));
}

final _workouts = HealthType.named("workouts")! as WorkoutType;

void main() {
  test("a workout crosses with its activity, energy and distance", () async {
    final store = _Store();
    final start = DateTime(2026, 12, 17, 7);
    final end = DateTime(2026, 12, 17, 7, 45);
    await PhoneHealth(store).log(
      Workout(
        start,
        end,
        WorkoutActivity.strengthTraining,
        energy: 420,
        distance: 0,
      ),
    );
    final (type, message) = store.logged.single;
    expect(type, "workouts");
    expect(message.label, "strength_training");
    expect(message.energyKcal, 420);
    expect(message.distanceM, 0);
    expect(message.startMs, start.millisecondsSinceEpoch);
    expect(message.endMs, end.millisecondsSinceEpoch);
  });

  test("a workout the core has no name for reads as other", () async {
    final store = _Store(
      held: [HealthSampleMessage(startMs: 0, endMs: 60000, label: "fencing")],
    );
    final entries = await PhoneHealth(
      store,
    ).entries(_workouts, DateTime(2026), DateTime(2027), limit: 10);
    final workout = entries.single as Workout;
    expect(workout.activity, WorkoutActivity.other);
    expect(workout.energy, isNull);
  });

  test("a refusal reaches the model as the platform's words", () async {
    final store = _Store(
      refusal: PlatformException(
        code: "denied",
        message: "Entoli may not read workouts.",
      ),
    );
    await expectLater(
      PhoneHealth(
        store,
      ).entries(_workouts, DateTime(2026), DateTime(2027), limit: 10),
      throwsA(
        isA<HealthError>().having(
          (e) => e.message,
          "message",
          "Entoli may not read workouts.",
        ),
      ),
    );
  });
}
