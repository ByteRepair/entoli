import "package:entoli_app/core/platform/host.dart";
import "package:entoli_app/data/local/apple_fm.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "../../data/local/channel_mock.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final channel = ChannelMock(appleChannel);
  setUp(channel.install);
  tearDown(channel.uninstall);

  test("the handshake says what the device has", () async {
    channel.answer = (_) => {"reason": "available", "mlx": false};
    final probe = await askAppleHandshake();
    expect(probe.reason, "available");
    expect(probe.mlx, isFalse);
  });

  test("a failed handshake rules no model out", () async {
    channel.answer = (_) => throw PlatformException(code: "broken");
    final probe = await askAppleHandshake();
    expect(probe.reason, "other");
    expect(probe.mlx, isTrue);
  });
}
