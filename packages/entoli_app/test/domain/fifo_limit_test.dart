import "dart:async";

import "package:entoli_core/model/fifo_limit.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test(
    "a freed place goes to the first waiter, ahead of a fresh ask",
    () async {
      final limit = FifoLimit<String>(1);
      final order = <String>[];
      final first = Completer<void>();

      final a = limit.hold("a", () async {
        order.add("a");
        await first.future;
      });
      final b = limit.hold("b", () async => order.add("b"));
      final c = limit.hold("c", () async => order.add("c"));
      expect([limit.isWaiting("b"), limit.isWaiting("c")], [true, true]);

      first.complete();
      await Future.wait([a, b, c]);

      expect(order, ["a", "b", "c"]);
    },
  );

  test("a dropped wait never runs, and the others keep their order", () async {
    final changed = <String>[];
    final limit = FifoLimit<String>(1, changed: changed.add);
    final first = Completer<void>();
    final ran = <String>[];

    final a = limit.hold("a", () => first.future);
    final b = limit.hold("b", () async => ran.add("b"));
    final c = limit.hold("c", () async => ran.add("c"));

    expect(limit.drop("b"), isTrue);
    expect(limit.drop("b"), isFalse);
    await expectLater(b, throwsA(isA<WaitDropped>()));
    first.complete();
    await Future.wait([a, c]);

    expect(ran, ["c"]);
    // Each began a wait; b's was dropped and c's ended with a place.
    expect(changed, ["b", "c", "b", "c"]);
  });

  test(
    "close drops every wait, and a run that holds a place finishes",
    () async {
      final limit = FifoLimit<int>(1);
      final first = Completer<void>();

      final a = limit.hold(1, () async {
        await first.future;
        return "done";
      });
      final waits = [
        limit.hold(2, () async => ""),
        limit.hold(3, () async => ""),
      ];

      limit.close();
      for (final wait in waits) {
        await expectLater(wait, throwsA(isA<WaitDropped>()));
      }
      first.complete();

      expect(await a, "done");
    },
  );
}
