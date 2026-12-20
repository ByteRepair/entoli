import "package:entoli_cephalon/src/cephalon_api.g.dart";
import "package:entoli_cephalon/src/channel_host.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

/// A native half whose frames start.
class _FramesApi extends CephalonHostApi {
  int starts = 0;
  int stops = 0;

  @override
  Future<void> startFrames(int? display, int? maxWidth, double fps) async {
    starts++;
  }

  @override
  Future<void> stopFrames() async {
    stops++;
  }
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

  test("concurrent frame listeners share one native feed", () async {
    final callbacks = CephalonCallbacks();
    final api = _FramesApi();
    final host = ChannelDesktopHost(api, callbacks);
    final first = host.frames().listen((_) {});
    final second = host.frames().listen((_) {});
    await pumpEventQueue();
    expect(api.starts, 1);

    await first.cancel();
    await pumpEventQueue();
    expect(api.stops, 0);

    await second.cancel();
    await pumpEventQueue();
    expect(api.stops, 1);
  });

  test("paths, buttons and permissions map explicitly", () {
    expect(pathOf(ActPath.accessibility), CephalonPath.accessibility);
    expect(pathOf(ActPath.targeted), CephalonPath.targeted);
    expect(pathOf(ActPath.realPointer), CephalonPath.realPointer);
    expect(actPathOf(CephalonPath.realPointer), ActPath.realPointer);
    expect(buttonOf(MouseButton.right), CephalonButton.right);
    expect(permissionOf(DesktopPermission.input), CephalonPermission.input);
  });
}
