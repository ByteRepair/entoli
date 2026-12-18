import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

import "../../model/editor_preferences.dart";
import "../../transcript/editor_preferences.dart";
import "editor_toolbar.dart";

/// How an editor's text is typed: whether it wraps and is corrected.
sealed class EditorTyping {
  const EditorTyping();

  bool wraps(EditorPreferences preferences);

  bool autocorrects(EditorPreferences preferences);

  /// What the More menu offers for changing it.
  List<EditorItemTool> get tools;

  /// Its keys for changing [preferences].
  Map<ShortcutActivator, VoidCallback> shortcuts(
    EditorPreferencesNotifier preferences,
  );
}

/// As the user's editor preferences say, changed from the More menu or with
/// Alt+W for the wrapping.
final class PreferredTyping extends EditorTyping {
  const PreferredTyping();

  @override
  List<EditorItemTool> get tools => const [AutocorrectTool(), WrapTool()];

  @override
  bool wraps(EditorPreferences preferences) => preferences.wrap;

  @override
  bool autocorrects(EditorPreferences preferences) => preferences.autocorrect;

  @override
  Map<ShortcutActivator, VoidCallback> shortcuts(
    EditorPreferencesNotifier preferences,
  ) => {
    const SingleActivator(LogicalKeyboardKey.keyW, alt: true):
        preferences.toggleWrap,
  };
}

/// As the composer types: always wrapped and corrected, whatever files do.
final class ComposerTyping extends EditorTyping {
  const ComposerTyping();

  @override
  List<EditorItemTool> get tools => const [];

  @override
  bool wraps(EditorPreferences preferences) => true;

  @override
  bool autocorrects(EditorPreferences preferences) => true;

  @override
  Map<ShortcutActivator, VoidCallback> shortcuts(
    EditorPreferencesNotifier preferences,
  ) => const {};
}
