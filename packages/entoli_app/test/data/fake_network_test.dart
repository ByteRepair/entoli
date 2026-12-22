import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;

import "fake_network.dart";

/// The store tests stand cancelled downloads on this seam: closing the client
/// must end the response whenever it next waits on the hold, not only when it
/// was already there — the other order deadlocked a cancelled download.
void main() {
  test(
    "a response reaching its hold after the client is closed ends there",
    () async {
      final net = FakeNetwork.inHalves({"/f": List.filled(64, 1)});
      net.hold = Completer<void>();
      final response = await net.send(
        http.Request("GET", Uri.parse("${FakeNetwork.host}/f")),
      );

      // Paused before the first half is delivered, so the generator is parked
      // on the yield, not yet at the hold, while the client closes.
      final done = Completer<void>();
      final received = <int>[];
      final sub = response.stream.listen(
        received.addAll,
        onDone: done.complete,
      );
      sub.pause();
      net.close();
      sub.resume();
      await done.future;

      expect(received, List.filled(32, 1));
    },
  );
}
