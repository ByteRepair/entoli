import "package:entoli_cephalon/src/linux/linux_native.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("the GTK channel maps monitors, crops and encoded pictures", () async {
    const channel = MethodChannel("test/cephalon_linux");
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case LinuxChannel.displays:
          return [
            {
              "id": 2,
              "left": 1.5,
              "top": 2.5,
              "width": 3.5,
              "height": 4.5,
              "scale": 2.0,
              "primary": true,
            },
          ];
        case LinuxChannel.encode:
          return {
            "jpeg": Uint8List.fromList([1, 2, 3]),
            "width": 640,
            "height": 480,
          };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final native = LinuxNative(channel);
    final displays = await native.displays();
    expect(displays.single.id, 2);
    expect(displays.single.bounds.left, 1.5);
    expect(displays.single.bounds.width, 3.5);
    expect(displays.single.scale, 2.0);

    final picture = await native.encode(
      "/tmp/shot.png",
      crop: const Crop(0.25, 0.5, 0.25, 0.5),
      maxWidth: 640,
      ghost: (x: 0.1, y: 0.2),
    );
    expect(picture.jpeg, [1, 2, 3]);
    expect(picture.width, 640);
    expect(picture.height, 480);

    final encode = calls.last;
    expect(encode.method, LinuxChannel.encode);
    final args = encode.arguments as Map;
    expect(args[LinuxChannel.path], "/tmp/shot.png");
    expect(args[LinuxChannel.cropLeft], 0.25);
    expect(args[LinuxChannel.cropTop], 0.5);
    expect(args[LinuxChannel.cropWidth], 0.25);
    expect(args[LinuxChannel.cropHeight], 0.5);
    expect(args[LinuxChannel.maxWidth], 640);
    expect(args[LinuxChannel.ghostX], 0.1);
    expect(args[LinuxChannel.ghostY], 0.2);
  });
}
