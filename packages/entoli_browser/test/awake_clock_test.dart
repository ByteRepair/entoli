import "package:entoli_browser/awake_clock.dart";
import "package:entoli_browser/tab_demand.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  group("AwakeClock", () {
    test("counts awake ticks", () {
      var now = DateTime(2026, 1, 1, 12);
      final clock = AwakeClock(now: () => now, tick: const Duration(hours: 1));
      clock.sample();
      now = now.add(const Duration(seconds: 1));
      clock.sample();
      now = now.add(const Duration(seconds: 2));
      clock.sample();
      expect(clock.elapsed, const Duration(seconds: 3));
    });

    test("drops a sleep gap and reports it", () {
      var now = DateTime(2026, 1, 1, 12);
      final resumes = <Duration>[];
      final clock = AwakeClock(now: () => now, onResume: resumes.add);
      clock.sample();
      now = now.add(const Duration(seconds: 2));
      clock.sample();
      now = now.add(const Duration(minutes: 30));
      clock.sample();
      expect(clock.elapsed, const Duration(seconds: 2));
      expect(resumes, [const Duration(minutes: 30)]);
      now = now.add(const Duration(seconds: 1));
      clock.sample();
      expect(clock.elapsed, const Duration(seconds: 3));
    });

    test("a backwards clock adds nothing", () {
      var now = DateTime(2026, 1, 1, 12);
      final clock = AwakeClock(now: () => now);
      clock.sample();
      now = now.subtract(const Duration(seconds: 10));
      clock.sample();
      expect(clock.elapsed, Duration.zero);
      now = now.add(const Duration(seconds: 2));
      clock.sample();
      expect(clock.elapsed, const Duration(seconds: 2));
    });
  });

  group("TabDemand", () {
    const idle = Duration(minutes: 10);

    test("a held tab has no deadline", () {
      final demand = TabDemand(Duration.zero)
        ..calls = 1
        ..turns = 1
        ..viewers = 1;
      expect(demand.remaining(const Duration(hours: 1), idle), isNull);
      expect(demand.expired(const Duration(hours: 1), idle), isFalse);
    });

    test("a released tab is reclaimed once the grace passes", () {
      final demand = TabDemand(Duration.zero);
      expect(
        demand.remaining(const Duration(minutes: 4), idle),
        const Duration(minutes: 6),
      );
      expect(
        demand.expired(const Duration(minutes: 9, seconds: 59), idle),
        isFalse,
      );
      expect(demand.expired(const Duration(minutes: 10), idle), isTrue);
      expect(
        demand.remaining(const Duration(minutes: 12), idle),
        Duration.zero,
      );
      demand.touch(const Duration(minutes: 12));
      expect(demand.remaining(const Duration(minutes: 12), idle), idle);
    });

    test("never idle means no deadline", () {
      expect(
        TabDemand(Duration.zero).remaining(const Duration(days: 1), null),
        isNull,
      );
    });
  });
}
