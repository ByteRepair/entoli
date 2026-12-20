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
        isA<DesktopFailure>().having((e) => e.code, "code", "capture"),
      ),
    );
  });

  test("frames that fail after starting fail on the stream", () async {
    final callbacks = CephalonCallbacks();
    final host = ChannelDesktopHost(_FramesApi(), callbacks);
    final frames = expectLater(
      host.frames(),
      emitsError(
        isA<DesktopFailure>().having((e) => e.message, "message", "gone"),
      ),
    );
    await pumpEventQueue();

    callbacks.frameError("gone");
    await frames;
  });

  test("the native feed runs while it is listened to", () async {
    final api = _FramesApi();
    final host = ChannelDesktopHost(api, CephalonCallbacks());
    final frames = host.frames().listen((_) {});
    await pumpEventQueue();
    expect((api.starts, api.stops), (1, 0));

    await frames.cancel();
    expect((api.starts, api.stops), (1, 1));
  });

  test("the channel's enums are named as the core's", () {
    Iterable<String> names(List<Enum> values) => values.map((v) => v.name);
    expect(names(CephalonPath.values), names(ActPath.values));
    expect(names(CephalonButton.values), names(MouseButton.values));
    expect(names(CephalonPermission.values), names(DesktopPermission.values));
  });
}
