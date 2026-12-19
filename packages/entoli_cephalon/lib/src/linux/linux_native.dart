import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter/services.dart";

/// A JPEG the GTK half made of a screenshot.
typedef EncodedPicture = ({Uint8List jpeg, int width, int height});

/// The GTK half (`linux/entoli_cephalon_plugin.cc`): the window, the
/// monitors, and turning a screenshot into a JPEG. The Pigeon contract is
/// not used on Linux; everything else is Dart over D-Bus.
class LinuxNative {
  LinuxNative([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel("agent_chat/cephalon_linux");

  final MethodChannel _channel;

  /// The monitors, in GDK's logical pixels.
  Future<List<DesktopDisplay>> displays() async {
    final monitors = await _channel.invokeListMethod<Map>("displays") ?? [];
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

  Future<void> enterBar(double height) =>
      _channel.invokeMethod("enterBar", {"height": height});

  Future<void> leaveBar() => _channel.invokeMethod("leaveBar");

  /// [token] is the activation token a shortcut press came with, which lets
  /// a Wayland compositor give the window focus.
  Future<void> focusBar([String? token]) =>
      _channel.invokeMethod("focusBar", {"token": token});

  Future<void> hideForCapture() => _channel.invokeMethod("hideForCapture");

  Future<void> showAfterCapture() => _channel.invokeMethod("showAfterCapture");

  /// The image at [path], cut to [crop] and at most [maxWidth] wide, with
  /// the ghost cursor drawn at [ghost]. [crop] is in fractions of the image
  /// and [ghost] in fractions of the crop.
  Future<EncodedPicture> encode(
    String path, {
    DesktopRect crop = const DesktopRect(0, 0, 1, 1),
    int? maxWidth,
    ({double x, double y})? ghost,
  }) async {
    final result = (await _channel.invokeMapMethod<String, Object?>("encode", {
      "path": path,
      "cropLeft": crop.left,
      "cropTop": crop.top,
      "cropWidth": crop.width,
      "cropHeight": crop.height,
      "maxWidth": maxWidth,
      "ghostX": ghost?.x,
      "ghostY": ghost?.y,
    }))!;
    return (
      jpeg: result["jpeg"]! as Uint8List,
      width: result["width"]! as int,
      height: result["height"]! as int,
    );
  }
}
