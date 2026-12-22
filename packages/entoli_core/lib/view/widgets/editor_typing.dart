import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

import "../../model/editor_preferences.dart";
import "../../transcript/editor_preferences.dart";
import "editor_toolbar.dart";

sealed class EditorTyping {
  const EditorTyping();

  bool wraps(EditorPreferences preferences);

  bool autocorrects(EditorPreferences preferences);

  List<EditorItemTool> get tools;

  Map<ShortcutActivator, VoidCallback> shortcuts(
    EditorPreferencesNotifier preferences,
  );
}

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
