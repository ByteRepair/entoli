import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter/services.dart";

import "../native_failure.dart";

/// A JPEG the GTK half made of a screenshot.
typedef EncodedPicture = ({Uint8List jpeg, int width, int height});

/// Names of the GTK half's channel, methods and arguments, matching
/// `linux/entoli_cephalon_plugin.cc`.
abstract final class LinuxChannel {
  static const name = "agent_chat/cephalon_linux";
  static const displays = "displays";
  static const enterBar = "enterBar";
  static const leaveBar = "leaveBar";
  static const focusBar = "focusBar";
  static const hideForCapture = "hideForCapture";
  static const showAfterCapture = "showAfterCapture";
  static const encode = "encode";
  static const path = "path";
  static const cropLeft = "cropLeft";
  static const cropTop = "cropTop";
  static const cropWidth = "cropWidth";
  static const cropHeight = "cropHeight";
  static const maxWidth = "maxWidth";
  static const ghostX = "ghostX";
  static const ghostY = "ghostY";
  static const height = "height";
  static const token = "token";
}

/// A rectangle in fractions of a picture: the part of a monitor shot to keep.
class Crop {
  const Crop(this.left, this.top, this.width, this.height);

  /// The whole picture.
  static const whole = Crop(0, 0, 1, 1);

  final double left;
  final double top;
  final double width;
  final double height;
}

/// The bar's window, through the GTK half.
abstract interface class LinuxBar {
  Future<void> enterBar(double height);

  Future<void> leaveBar();

  /// [token] is the activation token a shortcut press came with, which lets
  /// a Wayland compositor give the window focus.
  Future<void> focusBar([String? token]);
}

/// What the GTK half captures: the monitors and turning a screenshot into a
/// JPEG. The Pigeon contract is not used on Linux; everything else is Dart
/// over D-Bus.
abstract interface class LinuxCapture {
  /// The monitors, in GDK's logical pixels.
  Future<List<DesktopDisplay>> displays();

  Future<void> hideForCapture();

  Future<void> showAfterCapture();

  /// The image at [path], cut to [crop] and at most [maxWidth] wide, with
  /// the ghost cursor drawn at [ghost]. [crop] is in fractions of the image
  /// and [ghost] in fractions of the crop.
  Future<EncodedPicture> encode(
    String path, {
    Crop crop = Crop.whole,
    int? maxWidth,
    ({double x, double y})? ghost,
  });
}

/// The GTK half (`linux/entoli_cephalon_plugin.cc`) over its method channel.
class LinuxNative implements LinuxBar, LinuxCapture {
  LinuxNative([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel(LinuxChannel.name);

  final MethodChannel _channel;

  Future<void> _call(String method, [Map<String, Object?>? arguments]) =>
      _channel.invokeMethod<void>(method, arguments).orDesktopFailure;

  @override
  Future<List<DesktopDisplay>> displays() async {
    final monitors =
        await _channel
            .invokeListMethod<Map>(LinuxChannel.displays)
            .orDesktopFailure ??
        [];
    double number(Map monitor, String key) => (monitor[key] as num).toDouble();
    return [
      for (final monitor in monitors)
        DesktopDisplay(
          id: monitor["id"] as int,
          bounds: DesktopRect(
            number(monitor, "left"),
            number(monitor, "top"),
            number(monitor, "width"),
            number(monitor, "height"),
          ),
          scale: number(monitor, "scale"),
          primary: monitor["primary"] as bool,
        ),
    ];
  }

  @override
  Future<void> enterBar(double height) =>
      _call(LinuxChannel.enterBar, {LinuxChannel.height: height});

  @override
  Future<void> leaveBar() => _call(LinuxChannel.leaveBar);

  @override
  Future<void> focusBar([String? token]) =>
      _call(LinuxChannel.focusBar, {LinuxChannel.token: token});

  @override
  Future<void> hideForCapture() => _call(LinuxChannel.hideForCapture);

  @override
  Future<void> showAfterCapture() => _call(LinuxChannel.showAfterCapture);

  @override
  Future<EncodedPicture> encode(
    String path, {
    Crop crop = Crop.whole,
    int? maxWidth,
    ({double x, double y})? ghost,
  }) async {
    final result =
        (await _channel.invokeMapMethod<String, Object?>(LinuxChannel.encode, {
          LinuxChannel.path: path,
          LinuxChannel.cropLeft: crop.left,
          LinuxChannel.cropTop: crop.top,
          LinuxChannel.cropWidth: crop.width,
          LinuxChannel.cropHeight: crop.height,
          LinuxChannel.maxWidth: maxWidth,
          LinuxChannel.ghostX: ghost?.x,
          LinuxChannel.ghostY: ghost?.y,
        }).orDesktopFailure)!;
    return (
      jpeg: result["jpeg"]! as Uint8List,
      width: result["width"]! as int,
      height: result["height"]! as int,
    );
  }
}
