import "package:flutter_riverpod/flutter_riverpod.dart";

import "../model/editor_preferences.dart";

/// The editor's preferences, held for the session. A front end with somewhere
/// to keep them binds one that does.
class EditorPreferencesNotifier extends Notifier<EditorPreferences> {
  @override
  EditorPreferences build() => const EditorPreferences();

  void save(EditorPreferences preferences) => state = preferences;

  void toggleWrap() => save(state.copyWith(wrap: !state.wrap));

  void toggleAutocorrect() =>
      save(state.copyWith(autocorrect: !state.autocorrect));

  void scaleTo(double scale) => save(state.copyWith(textScale: scale));

  void scaleBy(double step) => scaleTo(state.textScale + step);

  /// [scaleTo] without saving it, while a slider is dragged.
  void previewScale(double scale) => state = state.copyWith(textScale: scale);
}

final editorPreferencesProvider =
    NotifierProvider<EditorPreferencesNotifier, EditorPreferences>(
      EditorPreferencesNotifier.new,
    );
