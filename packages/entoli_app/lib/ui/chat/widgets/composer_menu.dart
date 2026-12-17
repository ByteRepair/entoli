import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../providers.dart";

/// The composer's long-press or right-click menu: the field's own, except that
/// with files copied its Paste attaches them the way Ctrl/Cmd+V does, and is
/// there even where the field, which counts text alone, would leave it out.
class ComposerMenu extends ConsumerStatefulWidget {
  const ComposerMenu({super.key, required this.field});

  final EditableTextState field;

  @override
  ConsumerState<ComposerMenu> createState() => _ComposerMenuState();
}

class _ComposerMenuState extends ConsumerState<ComposerMenu> {
  late final Future<bool> _files = ref.read(clipboardFilesProvider).hasFiles();

  EditableTextState get _field => widget.field;

  /// From the field's focus, where Ctrl/Cmd+V starts too, so the composer's
  /// paste runs over the field's.
  void _paste() {
    _field.hideToolbar();
    if (_field.widget.focusNode.context case final context?) {
      Actions.maybeInvoke(
        context,
        const PasteTextIntent(SelectionChangedCause.toolbar),
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _files,
    builder: (context, files) => switch (files.data) {
      // Not drawn until it is known, rather than redrawn under a finger.
      null => const SizedBox.shrink(),
      final files when SystemContextMenu.isSupportedByField(_field) => _system(
        context,
        files: files,
      ),
      final files => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: _field.contextMenuAnchors,
        buttonItems: _buttons(files: files),
      ),
    },
  );

  /// iOS's own menu. Its Paste puts in text without asking the user whether
  /// Entoli may read the clipboard, so it stays wherever there is only text.
  Widget _system(BuildContext context, {required bool files}) {
    final items = SystemContextMenu.getDefaultItems(_field);
    return SystemContextMenu.editableText(
      editableTextState: _field,
      items: !files
          ? items
          : [
              IOSSystemContextMenuItemCustom(
                title: MaterialLocalizations.of(context).pasteButtonLabel,
                onPressed: _paste,
              ),
              for (final item in items)
                if (item is! IOSSystemContextMenuItemPaste) item,
            ],
    );
  }

  List<ContextMenuButtonItem> _buttons({required bool files}) {
    const paste = ContextMenuButtonType.paste;
    final items = _field.contextMenuButtonItems;
    if (!files) return items;
    return [
      if (!items.any((i) => i.type == paste))
        ContextMenuButtonItem(type: paste, onPressed: _paste),
      for (final i in items)
        i.type == paste ? i.copyWith(onPressed: _paste) : i,
    ];
  }
}
