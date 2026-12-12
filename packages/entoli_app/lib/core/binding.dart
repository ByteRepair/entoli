import "package:entoli_core/view/widgets/keyboard_autocorrect.dart";
import "package:flutter/services.dart" show BinaryMessenger;
import "package:flutter/widgets.dart";

/// The app's binding: Flutter's, with the editor's say over a phone
/// keyboard's auto-correct.
class EntoliBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() =>
      AutocorrectMessenger(super.createBinaryMessenger());
}
