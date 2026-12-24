import "dart:async";

import "package:flutter/foundation.dart" show defaultTargetPlatform;
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";

import "../rich_clipboard.dart";
import "../translation.dart";
import "copied_document.dart";
import "copy_format.dart";
import "selection_reader.dart";

/// A selection over rendered markdown that copies as both of what it is: the
/// formatted text, and the markdown. One area and one container for all of
/// [child], so a drag runs from the first paragraph to the last; anything
/// inside that is chrome rather than what was said wraps itself in
/// `SelectionContainer.disabled`.
class RichSelectionArea extends StatefulWidget {
  const RichSelectionArea({
    super.key,
    required this.markdown,
    this.onReply,
    required this.child,
  });

  /// What [child] rendered, read only when a copy asks: a streamed reply
  /// rebuilds every frame and building it is a join over the whole reply.
  final String Function() markdown;

  /// The selection as markdown, for the menu's Reply; null offers no Reply.
  final ValueChanged<String>? onReply;

  final Widget child;

  @override
  State<RichSelectionArea> createState() => _RichSelectionAreaState();
}

class _RichSelectionAreaState extends State<RichSelectionArea> {
  /// Held across rebuilds: a streamed reply rebuilds every frame, and a
  /// delegate per build would drop the selection under the drag making it.
  late final _selection = RichSelectionDelegate(
    markdown: () => widget.markdown(),
    root: () => mounted ? context.findRenderObject() : null,
  );

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  /// Read before anything is awaited: the menu clears the selection as soon
  /// as its item returns.
  Future<void> _copy() async {
    final content = await _selection.clipboardContent();
    if (content != null) await writeClipboard(content);
  }

  /// Copy Text: the words alone, without the marks or HTML a formatted copy
  /// carries.
  Future<void> _copyText() async {
    final content = _selection.textClipboardContent();
    if (content != null) await writeClipboard(content);
  }

  /// What the framework's own Copy does after it sets the clipboard.
  void _dismiss(SelectableRegionState region) {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android || TargetPlatform.fuchsia:
        region.clearSelection();
      case TargetPlatform.iOS:
        region.hideToolbar(false);
      case TargetPlatform.linux ||
          TargetPlatform.macOS ||
          TargetPlatform.windows:
        region.hideToolbar();
    }
  }

  /// The framework's menu with its Copy swapped for [_copy] and a Copy Text
  /// added beside it; what follows a copy is what the framework's own does.
  /// Reply follows Copy Text, on offer wherever Copy is.
  Widget _menu(BuildContext context, SelectableRegionState region) =>
      AdaptiveTextSelectionToolbar.buttonItems(
        anchors: region.contextMenuAnchors,
        buttonItems: [
          for (final item in region.contextMenuButtonItems)
            if (item.type == ContextMenuButtonType.copy) ...[
              item.copyWith(
                onPressed: () {
                  unawaited(_copy());
                  _dismiss(region);
                },
              ),
              ContextMenuButtonItem(
                label: context.tr.view.copyText,
                onPressed: () {
                  unawaited(_copyText());
                  _dismiss(region);
                },
              ),
              if (widget.onReply case final reply?)
                ContextMenuButtonItem(
                  label: context.tr.view.reply,
                  onPressed: () {
                    // Read before the selection is cleared: the passage has
                    // gone to the composer.
                    final document = _selection.selectedDocument();
                    region.clearSelection();
                    region.hideToolbar();
                    if (document != null) {
                      reply(const MarkdownCopyFormat().write(document));
                    }
                  },
                ),
            ] else
              item,
        ],
      );

  // The region's own copy writes plain text, so Ctrl+C is taken over here —
  // its copy action defers to one above it — and the menu's in [_menu].
  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
        onInvoke: (_) => unawaited(_copy()),
      ),
    },
    child: SelectionArea(
      contextMenuBuilder: _menu,
      child: SelectionContainer(delegate: _selection, child: widget.child),
    ),
  );
}

/// The one container between the area and every fragment, so the drag, the
/// handles and the edges are the framework's own, and a copy reads the same
/// fragments the highlight is drawn on.
class RichSelectionDelegate extends StaticSelectionContainerDelegate {
  RichSelectionDelegate({required this.markdown, required this.root});

  final String Function() markdown;
  final RenderObject? Function() root;

  /// What is selected into a document; null where nothing is, since an empty
  /// clipboard is a copy reporting success over nothing.
  CopiedDocument? selectedDocument() {
    final fragments = _fragments();
    if (fragments.isEmpty) return null;
    final document = SelectionReader(
      root: root(),
      markdown: markdown(),
    ).read(fragments);
    return document.isEmpty ? null : document;
  }

  /// Both halves of a copy; the selection is read before anything is awaited,
  /// and only drawing its formulas waits.
  Future<ClipboardContent?> clipboardContent() async {
    final document = selectedDocument();
    return document == null ? null : clipboardContentOf(document);
  }

  /// The plain half alone, for Copy Text: the words with no formatting and no
  /// HTML beside them.
  ClipboardContent? textClipboardContent() {
    final document = selectedDocument();
    return document == null
        ? null
        : ClipboardContent(plain: const PlainTextCopyFormat().write(document));
  }

  @override
  SelectedContent? getSelectedContent() {
    final document = selectedDocument();
    return document == null
        ? null
        : SelectedContent(
            plainText: const MarkdownCopyFormat().write(document),
          );
  }

  /// Each selectable with something selected, in order, and whether it shares
  /// a rendered line with what went before.
  List<SelectedFragment> _fragments() {
    final found = <SelectedFragment>[];
    Rect? covered;
    for (final Selectable selectable in selectables) {
      final selected = selectable.getSelectedContent();
      if (selected == null || selected.plainText.isEmpty) continue;
      final line = MatrixUtils.transformRect(
        selectable.getTransformTo(null),
        selectable.boundingBoxes.first,
      );
      final sameLine =
          covered != null &&
          line.top <= covered.bottom &&
          line.bottom >= covered.top;
      found.add((
        selectable: selectable,
        selected: selected.plainText,
        sameLine: sameLine,
      ));
      covered = covered?.expandToInclude(line) ?? line;
    }
    return found;
  }
}
