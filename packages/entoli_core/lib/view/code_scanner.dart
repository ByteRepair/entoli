import "package:flutter/widgets.dart";

abstract interface class CodeScanner {
  /// A live camera view calling [onCode] with the text of each code it reads
  /// until [onCode] returns true, which stops the camera.
  Widget view({
    required bool Function(String code) onCode,
    required WidgetBuilder refused,
    required Widget Function(BuildContext context, String reason) failed,
  });
}
