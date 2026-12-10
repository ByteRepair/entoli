import "dart:async";

import "package:agent_chat/data/sync/attempts.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  late Attempts attempts;

  setUp(() => attempts = Attempts());

  Future<void> never(Attempt _) => Completer<void>().future;

  final isCancelled = throwsA(isA<AttemptCancelled>());

  test("a second dial joins the first", () async {
    final found = Completer<void>();
    var dials = 0;
    Future<void> dial(Attempt _) {
      dials++;
      return found.future;
    }

    final first = attempts.dial("phone", dial);
    final second = attempts.dial("phone", dial);
    found.complete();

    await Future.wait([first, second]);
    expect(dials, 1);
  });

  test("a dial that wakes takes the place of one that does not", () async {
    final first = attempts.dial("phone", never);
    final second = attempts.dial("phone", (_) async {}, wakes: true);

    await Future.wait([first, second]);
  });

  group("cancelled", () {
    test("it closes what it opened and reports no failure", () async {
      var closed = false;
      final dial = attempts.dial("phone", (attempt) {
        attempt.closeOnStop(() async => closed = true);
        return never(attempt);
      });

      attempts.cancel("phone");

      await expectLater(dial, isCancelled);
      expect(closed, isTrue);
    });

    test("what got through is refused at its check", () async {
      final through = Completer<void>();
      late final Attempt attempt;
      final dial = attempts.dial("phone", (it) {
        attempt = it;
        return through.future;
      });

      attempts.cancel("phone");
      through.complete();

      await expectLater(dial, isCancelled);
      expect(attempt.check, isCancelled);
    });

    test("what it opens afterwards is closed at once", () async {
      late final Attempt attempt;
      attempts.dial("phone", (it) => never(attempt = it)).ignore();
      attempts.cancel("phone");

      var closed = false;
      expect(() => attempt.closeOnStop(() async => closed = true), isCancelled);
      expect(closed, isTrue);
    });
  });

  group("dialled by the device it is dialling", () {
    /// A dial under way, and the other device's answered.
    ({Future<void> dial, Future<void> answer, Completer<void> ours}) both({
      required bool reached,
      required bool ourDialStands,
      required Future<void> Function(Attempt) work,
    }) {
      final ours = Completer<void>();
      final dial = attempts.dial("phone", (attempt) {
        if (reached) attempt.reached();
        return ours.future;
      });
      final answer = attempts.answer(
        "phone",
        work,
        ourDialStands: ourDialStands,
      );
      return (dial: dial..ignore(), answer: answer..ignore(), ours: ours);
    }

    for (final (reached, ourDialStands) in [(true, false), (false, true)]) {
      test("a dial that ${reached ? "gives way" : "found nobody yet"} takes "
          "the answer's outcome", () async {
        final calls = both(
          reached: reached,
          ourDialStands: ourDialStands,
          work: (_) async => throw StateError("answered"),
        );

        await expectLater(calls.dial, throwsStateError);
      });
    }

    test("a dial that stands is not answered over", () async {
      var answered = false;
      final calls = both(
        reached: true,
        ourDialStands: true,
        work: (_) async => answered = true,
      );
      calls.ours.complete();

      await calls.answer;
      expect(answered, isFalse);
    });

    test("a dial that stands and fails is", () async {
      var answered = false;
      final calls = both(
        reached: true,
        ourDialStands: true,
        work: (_) async => answered = true,
      );
      calls.ours.completeError("lost");

      await calls.answer;
      expect(answered, isTrue);
    });

    test("a cancel reaches the dial and the answer", () async {
      final calls = both(reached: true, ourDialStands: false, work: never);

      attempts.cancel("phone");

      await expectLater(calls.dial, isCancelled);
      await expectLater(calls.answer, isCancelled);
    });
  });
}
