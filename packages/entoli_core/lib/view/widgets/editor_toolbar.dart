/// The editor's toolbar, put together from tools. An [EditorToolbar] lists
/// the [EditorTool]s an editor has; each tool says what it looks like and acts
/// on the editor through [EditorControls]. A new button is a new tool.
library;

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../model/editor_preferences.dart";
import "../../transcript/editor_preferences.dart";
import "../translation.dart";
import "editor_completion.dart";
import "editor_document.dart";
import "keyboard_autocorrect.dart";
import "page_bar.dart";

/// What a tool may ask of the editor it is in, and do to it.
abstract interface class EditorControls {
  EditorDocument get document;
  EditorCompletion? get completion;

  bool get editable;
  bool get canSave;

  /// Whether the text itself is shown, rather than markdown rendered.
  bool get showsSource;

  /// Written in, rather than read.
  abstract bool editing;

  void save();
  void copy();
  void openElsewhere();
}

/// One button of an [EditorToolbar].
abstract class EditorTool {
  const EditorTool();

  /// Its button, or null while it has nothing to do.
  PageAction? action(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  );
}

/// A tool that does one thing, and so can be an entry of the More menu too.
abstract class EditorItemTool extends EditorTool {
  const EditorItemTool();

  /// Its entry, or null while it has nothing to do.
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  );

  @override
  PageAction? action(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => switch (item(context, ref, editor)) {
    final item? => PageAction.item(item),
    null => null,
  };
}

/// Which tools an editor has: [tools] as buttons, and [more] behind the More
/// menu, or beside them where the bar has the room. How its text is typed
/// adds the settings for that to the menu (`EditorKind.actions`).
class EditorToolbar {
  const EditorToolbar({required this.tools, this.more = const []});

  /// Everything a file can be read and edited with.
  static const file = EditorToolbar(
    tools: [InsertTool(), SaveTool(), PreviewTool(), EditTool()],
    more: [TextSizeTool(), CopyTool(), OpenElsewhereTool()],
  );

  /// A chat message, edited to be sent again.
  static const message = EditorToolbar(
    tools: [InsertTool(), CopyTool(), SendTool()],
  );

  final List<EditorTool> tools;
  final List<EditorItemTool> more;

  List<PageAction> actions(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor, {
    required bool spread,
    List<EditorItemTool> settings = const [],
  }) => [
    for (final tool in tools) ?tool.action(context, ref, editor),
    PageAction.overflow(
      items: [
        for (final tool in [...settings, ...more])
          ?tool.item(context, ref, editor),
      ],
      spread: spread,
    ),
  ];
}

/// What the document's completions can start, such as a skill or an agent.
class InsertTool extends EditorTool {
  const InsertTool();

  @override
  PageAction? action(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) {
    final completion = editor.completion;
    if (!editor.editing || completion == null) return null;
    if (completion.starters.isEmpty) return null;
    return PageAction.menu(
      icon: Icons.add,
      label: context.tr.view.insert,
      items: [
        for (final starter in completion.starters)
          PageMenuItem(
            label: starter.label,
            hint: starter.hint,
            onSelected: () => completion.start(starter),
          ),
      ],
    );
  }
}

class SaveTool extends EditorItemTool {
  const SaveTool();

  IconData get icon => Icons.save_outlined;

  String label(BuildContext context) => context.tr.common.save;

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => editor.editing
      ? PageMenuItem(
          label: label(context),
          icon: icon,
          enabled: editor.canSave,
          onSelected: editor.save,
        )
      : null;
}

/// [SaveTool] where the text goes on to the model.
class SendTool extends SaveTool {
  const SendTool();

  @override
  IconData get icon => Icons.send;

  @override
  String label(BuildContext context) => context.tr.common.send;
}

class PreviewTool extends EditorItemTool {
  const PreviewTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => editor.editing
      ? PageMenuItem(
          label: context.tr.view.preview,
          icon: Icons.visibility_outlined,
          onSelected: () => editor.editing = false,
        )
      : null;
}

class EditTool extends EditorItemTool {
  const EditTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => editor.editable && !editor.editing
      ? PageMenuItem(
          label: context.tr.common.edit,
          icon: Icons.edit_outlined,
          onSelected: () => editor.editing = true,
        )
      : null;
}

/// Whether a phone's keyboard corrects what is typed.
class AutocorrectTool extends EditorItemTool {
  const AutocorrectTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) {
    if (!editor.editing || !KeyboardAutocorrect.supported) return null;
    return PageMenuItem(
      label: context.tr.view.autocorrect,
      icon: Icons.spellcheck,
      checked: ref.watch(editorPreferencesProvider).autocorrect,
      onSelected: ref
          .read(editorPreferencesProvider.notifier)
          .toggleAutocorrect,
    );
  }
}

class WrapTool extends EditorItemTool {
  const WrapTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) {
    if (!editor.showsSource) return null;
    return PageMenuItem(
      label: context.tr.view.wrapLines,
      icon: Icons.wrap_text,
      checked: ref.watch(editorPreferencesProvider).wrap,
      onSelected: ref.read(editorPreferencesProvider.notifier).toggleWrap,
    );
  }
}

class TextSizeTool extends EditorItemTool {
  const TextSizeTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => PageMenuItem(
    label: context.tr.view.textSize,
    icon: Icons.format_size,
    // A sheet, since a menu closes on every step.
    onSelected: () => showModalBottomSheet<void>(
      context: context,
      builder: (_) => const _TextSizeSheet(),
    ),
  );
}

class CopyTool extends EditorItemTool {
  const CopyTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => PageMenuItem(
    label: context.tr.common.copy,
    icon: Icons.copy_all_outlined,
    onSelected: editor.copy,
  );
}

class OpenElsewhereTool extends EditorItemTool {
  const OpenElsewhereTool();

  @override
  PageMenuItem? item(
    BuildContext context,
    WidgetRef ref,
    EditorControls editor,
  ) => editor.document.opensElsewhere
      ? PageMenuItem(
          label: context.tr.view.openInAnotherApp,
          icon: Icons.open_in_new,
          onSelected: editor.openElsewhere,
        )
      : null;
}

class _TextSizeSheet extends ConsumerWidget {
  const _TextSizeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(editorPreferencesProvider).textScale;
    final preferences = ref.read(editorPreferencesProvider.notifier);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Row(
          children: [
            const Icon(Icons.text_decrease),
            Expanded(
              child: Slider(
                value: scale,
                min: EditorPreferences.minScale,
                max: EditorPreferences.maxScale,
                divisions: 18,
                label: "${(scale * 100).round()}%",
                onChanged: preferences.previewScale,
                onChangeEnd: preferences.scaleTo,
              ),
            ),
            const Icon(Icons.text_increase),
            TextButton(
              onPressed: () => preferences.scaleTo(1),
              child: Text(context.tr.common.reset),
            ),
          ],
        ),
      ),
    );
  }
}
