import "package:agent_chat/data/sync/auto_connect.dart";
import "package:agent_chat/data/sync/peers.dart";
import "package:fake_async/fake_async.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  late ValueNotifier<Map<String, PeerState>> peers;
  late List<String> dialled;
  late bool enabled;

  setUp(() {
    peers = ValueNotifier({});
    dialled = [];
    enabled = true;
  });

  void becomes(PeerStatus status) => peers.value = {
    "mac": PeerState(deviceId: "mac", name: "Mac", status: status),
  };

  /// Runs [body] over an [AutoConnect] whose dials find nobody.
  void connecting(void Function(AutoConnect auto, FakeAsync time) body) =>
      fakeAsync((time) {
        final auto = AutoConnect(
          peers: peers,
          dial: (id) async {
            dialled.add(id);
            throw StateError("out of reach");
          },
          enabled: () => enabled,
        );
        time.flushMicrotasks();
        body(auto, time);
        auto.dispose();
        expect(time.pendingTimers, isEmpty);
      });

  test("a device out of reach at launch is dialled at once", () {
    becomes(PeerStatus.offline);
    connecting((_, _) => expect(dialled, ["mac"]));
  });

  test("a device that drops is dialled again, less and less often", () {
    becomes(PeerStatus.online);
    connecting((_, time) {
      expect(dialled, isEmpty);

      becomes(PeerStatus.offline);
      for (final (wait, dials) in [(2, 1), (4, 2), (8, 3), (16, 4)]) {
        time.elapse(Duration(seconds: wait));
        expect(dialled, hasLength(dials));
      }
      time.elapse(const Duration(hours: 1));
      final settled = dialled.length;
      time.elapse(const Duration(minutes: 5));
      expect(dialled, hasLength(settled + 1));
    });
  });

  for (final status in [
    PeerStatus.online,
    PeerStatus.connecting,
    PeerStatus.disconnected,
  ]) {
    test("a device that is ${status.name} is left alone", () {
      becomes(status);
      connecting((_, time) {
        time.elapse(const Duration(hours: 1));
        expect(dialled, isEmpty);
      });
    });
  }

  test("disconnecting one stops its dials", () {
    becomes(PeerStatus.offline);
    connecting((_, time) {
      becomes(PeerStatus.disconnected);
      time.elapse(const Duration(hours: 1));
      expect(dialled, hasLength(1));
    });
  });

  test("coming back to the app dials without waiting", () {
    becomes(PeerStatus.offline);
    connecting((auto, time) {
      time.elapse(const Duration(minutes: 30));
      dialled.clear();
      auto.wake();
      time.flushMicrotasks();
      expect(dialled, ["mac"]);
      time.elapse(const Duration(seconds: 2));
      expect(dialled, hasLength(2));
    });
  });

  test("the switch stops and starts it", () {
    becomes(PeerStatus.offline);
    connecting((auto, time) {
      dialled.clear();
      enabled = false;
      auto.refresh();
      time.elapse(const Duration(hours: 1));
      expect(dialled, isEmpty);

      enabled = true;
      auto.refresh();
      time.elapse(const Duration(seconds: 2));
      expect(dialled, ["mac"]);
    });
  });
}
