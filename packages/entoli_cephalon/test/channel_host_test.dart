import "package:entoli_cephalon/src/cephalon_api.g.dart";
import "package:entoli_cephalon/src/channel_host.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

/// A native half whose frames start.
class _FramesApi extends CephalonHostApi {
  @override
  Future<void> startFrames(int? display, int? maxWidth, double fps) async {}

  @override
  Future<void> stopFrames() async {}
}

/// A native half that cannot start the frames.
class _NoFramesApi extends _FramesApi {
  @override
  Future<void> startFrames(int? display, int? maxWidth, double fps) async =>
      throw PlatformException(code: "capture", message: "no screen");
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("frames that cannot start fail on the stream", () async {
    final host = ChannelDesktopHost(_NoFramesApi(), CephalonCallbacks());

    await expectLater(
      host.frames(),
      emitsError(
        isA<PlatformException>().having((e) => e.code, "code", "capture"),
      ),
    );
  });

  test("frames that fail after starting fail on the stream", () async {
    final callbacks = CephalonCallbacks();
    final host = ChannelDesktopHost(_FramesApi(), callbacks);
    final frames = expectLater(
      host.frames(),
      emitsError(
        isA<PlatformException>().having((e) => e.message, "message", "gone"),
      ),
    );
    await pumpEventQueue();

    callbacks.frameError("gone");
    await frames;
  });
}
