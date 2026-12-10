import "dart:async";

import "package:agent_chat/data/sync/attempts.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  late Attempts attempts;

  setUp(() => attempts = Attempts());

  test("cancelling closes the route and reports no failure", () async {
    var closed = false;
    final work = Completer<void>();
    final outcome = attempts.start("phone", (attempt) {
      attempt.closeOnStop(() async => closed = true);
      return work.future;
    }, dialled: true);

    attempts.cancel("phone");

    await expectLater(outcome, throwsA(isA<AttemptCancelled>()));
    expect(closed, isTrue);
    expect(attempts["phone"], isNull);
    work.complete();
  });

  test(
    "work that got through after a cancel is refused at its check",
    () async {
      final reached = Completer<void>();
      final checked = Completer<void>();
      unawaited(
        attempts
            .start("phone", (attempt) async {
              await reached.future;
              try {
                attempt.check();
              } catch (error, stack) {
                checked.completeError(error, stack);
              }
            }, dialled: true)
            .catchError((_) {}),
      );

      attempts.cancel("phone");
      reached.complete();

      await expectLater(checked.future, throwsA(isA<AttemptCancelled>()));
    },
  );

  test("a route opened after a cancel is closed at once", () async {
    final reached = Completer<void>();
    final closed = Completer<void>();
    unawaited(
      attempts
          .start("phone", (attempt) async {
            await reached.future;
            attempt.closeOnStop(() async => closed.complete());
          }, dialled: true)
          .catchError((_) {}),
    );

    attempts.cancel("phone");
    reached.complete();

    await closed.future;
  });

  group("replaced by a newer attempt", () {
    test("whoever waited on the first gets the second's outcome", () async {
      var closed = false;
      final first = attempts.start("phone", (attempt) {
        attempt.closeOnStop(() async => closed = true);
        return Completer<void>().future;
      }, dialled: true);
      final answer = Completer<void>();
      attempts.start("phone", (_) => answer.future, dialled: false);

      expect(closed, isTrue);
      answer.completeError("out of reach");

      await expectLater(first, throwsA("out of reach"));
    });

    test("a cancel reaches both", () async {
      final first = attempts.start(
        "phone",
        (_) => Completer<void>().future,
        dialled: true,
      );
      attempts.start("phone", (_) => Completer<void>().future, dialled: false);

      attempts.cancel("phone");

      await expectLater(first, throwsA(isA<AttemptCancelled>()));
    });
  });
}
