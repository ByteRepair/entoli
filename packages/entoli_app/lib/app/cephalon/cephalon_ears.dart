import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../voice/dictation.dart";
import "../voice/microphone.dart";

/// The user's microphone in a session: Listen and Mute.
abstract class CephalonEars {
  CephalonEars._();

  /// [driver]'s own hearing where it has any, else the voice recognition
  /// model's, whose every utterance goes to [heard]. [onChanged] is called
  /// as [listening] changes, and nothing begins once [isOn] is false.
  factory CephalonEars.of(
    CephalonDriver driver, {
    required Ref ref,
    required bool Function() isOn,
    required void Function(String words) heard,
    required void Function() onChanged,
  }) => driver.hears
      ? _DriverEars(ref, driver, isOn, onChanged)
      : _DictatedEars(ref, heard, onChanged);

  bool get listening;

  /// Why the last Listen did not begin, or ended by itself.
  Phrase? get error;

  Future<void> toggle();

  Future<void> close();
}

class _DriverEars extends CephalonEars implements MicrophoneHolder {
  _DriverEars(this._ref, this._driver, this._isOn, this._onChanged) : super._();

  final Ref _ref;
  final CephalonDriver _driver;
  final bool Function() _isOn;
  final void Function() _onChanged;

  @override
  bool listening = false;

  /// A microphone its driver cannot open ends the session, which says why.
  @override
  Phrase? get error => null;

  @override
  Future<void> toggle() async {
    if (listening) return handOver();
    await _ref.read(microphoneProvider).take(this);
    if (_isOn()) _listen(true);
  }

  /// Voice mode or dictation took the microphone: Cephalon goes on, muted.
  @override
  Future<void> handOver() async {
    if (listening && _isOn()) _listen(false);
  }

  void _listen(bool on) {
    _driver.setMicrophone(on);
    listening = on;
    _onChanged();
  }

  /// The driver's own close ends its hearing.
  @override
  Future<void> close() async => listening = false;
}

class _DictatedEars extends CephalonEars {
  _DictatedEars(this._ref, this._heard, this._onChanged) : super._();

  final Ref _ref;
  final void Function(String words) _heard;
  final void Function() _onChanged;

  /// Made by the first Listen.
  Dictation? _dictation;

  @override
  bool get listening => _dictation?.isOn ?? false;

  @override
  Phrase? get error => switch (_dictation?.state) {
    DictationOff(:final error) => error,
    _ => null,
  };

  @override
  Future<void> toggle() {
    final dictation = _dictation ??= Dictation(_ref, _EarsPad(_heard))
      ..addListener(_onChanged);
    return dictation.isOn ? dictation.stop() : dictation.start();
  }

  @override
  Future<void> close() async {
    final dictation = _dictation;
    if (dictation == null) return;
    await dictation.cancel();
    dictation.dispose();
  }
}

/// Where dictation's words go: each utterance, once said.
class _EarsPad implements DictationPad {
  _EarsPad(this._heard);

  final void Function(String words) _heard;

  @override
  String? get context => null;

  @override
  void hearing(String words) {}

  @override
  void heard(String words) => _heard(words);

  @override
  void settle() {}
}
