/// A phone keyboard's auto-correct, for `re_editor`, which asks for a keyboard
/// with it off and takes no say. [KeyboardAutocorrect] says whether the field
/// below it wants it, and [AutocorrectMessenger], which the app's binding
/// installs, puts that in what the field asks the platform for.
library;

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

/// Whether the keyboard corrects what is typed in [child], which must be a
/// field that asks for one with auto-correct off. A keyboard already open
/// keeps what it was opened with.
class KeyboardAutocorrect extends StatelessWidget {
  const KeyboardAutocorrect({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  /// Whether this device's keyboard corrects anything.
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether the focused field is below one that is [enabled].
  static bool get wanted {
    final field = FocusManager.instance.primaryFocus?.context;
    if (!supported || field == null || !field.mounted) return false;
    return field
            .findAncestorWidgetOfExactType<KeyboardAutocorrect>()
            ?.enabled ??
        false;
  }

  @override
  Widget build(BuildContext context) => child;
}

/// Passes every message on, with auto-correct turned on in a field's request
/// for a keyboard where [KeyboardAutocorrect.wanted].
class AutocorrectMessenger extends BinaryMessenger {
  const AutocorrectMessenger(this._inner);

  static const _codec = JSONMethodCodec();

  final BinaryMessenger _inner;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) => _inner.send(
    channel,
    channel == SystemChannels.textInput.name &&
            message != null &&
            KeyboardAutocorrect.wanted
        ? _corrected(message)
        : message,
  );

  ByteData _corrected(ByteData message) {
    final call = _codec.decodeMethodCall(message);
    if (call.arguments case [
      final client,
      final Map<String, dynamic> keyboard,
    ] when call.method == "TextInput.setClient") {
      return _codec.encodeMethodCall(
        MethodCall(call.method, [
          client,
          {...keyboard, "autocorrect": true},
        ]),
      );
    }
    return message;
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      _inner.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);
}
