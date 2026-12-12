import "dart:async";

import "package:entoli_core/model/editor_preferences.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/editor_preferences.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../providers.dart" show appSettingsProvider;

/// The editor's preferences, kept in the app's settings.
class SavedEditorPreferences extends EditorPreferencesNotifier {
  @override
  EditorPreferences build() =>
      ref.watch(appSettingsProvider.select((s) => s.editor));

  @override
  void save(EditorPreferences preferences) {
    super.save(preferences);
    if (preferences == ref.read(appSettingsProvider).editor) return;
    unawaited(
      ref
          .read(appSettingsProvider.notifier)
          .put(SettingKeys.editor, preferences),
    );
  }
}
