import "package:entoli_core/model/attachment_picker.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../providers.dart";
import "composer.dart";
import "voice/dictated_words.dart";
import "voice/dictation.dart";

/// The composer over [text], with what this device has to fill it from.
ComposerModel sessionComposer(Ref ref, ComposerText text) {
  final files = ref.read(filePickerProvider);
  return ComposerModel(
    text,
    pick: (kind) => pickAttachments(files, kind),
    camera: files.canTakePhoto,
    dictation: Dictation(ref, DictatedWords(text)),
  );
}
