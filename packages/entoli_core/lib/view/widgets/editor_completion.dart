/// Autocomplete for the document editor, the way a customisable editor takes
/// a completion provider: a [CompletionSource] says what to offer where the
/// caret is, [EditorCompletion] runs it against the editor, and
/// [CompletionMenu] draws what it offers. The editor knows nothing of what is
/// being completed; a source knows nothing of the editor.
library;

import "package:flutter/material.dart";
import "package:re_editor/re_editor.dart";

import "unfold.dart";

/// Where the caret is when a source is asked: the whole document, and the
/// caret as an offset into it.
typedef CompletionRequest = ({String text, int caret});

/// One change to the document: [replacement] over `[start, end)`, the caret
/// left at [caret]. Offsets are into the text before the change, except
/// [caret], which is into the text after it.
class TextEdit {
  const TextEdit({
    required this.start,
    required this.end,
    required this.replacement,
    required this.caret,
  });

  /// The one replacement that turns [before] into [after]: whatever lies
  /// between the longest prefix and suffix the two share. Lets a source
  /// that thinks in whole texts hand back an edit.
  factory TextEdit.between(String before, String after, {required int caret}) {
    var prefix = 0;
    while (prefix < before.length &&
        prefix < after.length &&
        before.codeUnitAt(prefix) == after.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < before.length - prefix &&
        suffix < after.length - prefix &&
        before.codeUnitAt(before.length - 1 - suffix) ==
            after.codeUnitAt(after.length - 1 - suffix)) {
      suffix++;
    }
    return TextEdit(
      start: prefix,
      end: before.length - suffix,
      replacement: after.substring(prefix, after.length - suffix),
      caret: caret,
    );
  }

  final int start;
  final int end;
  final String replacement;
  final int caret;
}

/// One row of the menu, and what taking it does.
class CompletionItem {
  const CompletionItem({
    required this.label,
    required this.edit,
    this.detail,
    this.description,
    this.leading,
  });

  /// What the row says, in bold.
  final String label;

  /// Beside [label], in italics: what follows it, such as an argument.
  final String? detail;

  /// What it is, in what is left of the row.
  final String? description;

  /// Before [label]: a face, an icon.
  final Widget? leading;

  final TextEdit edit;
}

/// A way to start a completion without typing its trigger: an entry in the
/// editor's Insert menu.
class CompletionStarter {
  const CompletionStarter({required this.label, required this.edit, this.hint});

  final String label;

  /// Beside [label] in the menu: the trigger it types.
  final String? hint;

  /// What starting it does to the document, given where the caret is.
  final TextEdit Function(CompletionRequest request) edit;
}

/// What a kind of document completes. Implement it to give the editor a
/// menu; the editor asks it again on every edit and every caret move.
abstract class CompletionSource {
  const CompletionSource();

  /// What to offer for [request], or nothing where the caret is not in
  /// something this source completes.
  List<CompletionItem> complete(CompletionRequest request);

  /// The Insert menu's entries. None by default.
  List<CompletionStarter> get starters => const [];
}

/// A [CompletionSource] run against one editor: asks it on every change,
/// keeps what it offered and which row is highlighted, and applies the row
/// taken. While the menu is open it answers the arrow keys, return, tab and
/// escape in the editor's place ([keyActions]).
class EditorCompletion extends ChangeNotifier {
  EditorCompletion(this._editor, this._source) {
    _editor.addListener(_refresh);
  }

  final CodeLineEditingController _editor;
  CompletionSource _source;

  List<CompletionItem> _items = const [];
  int _highlighted = 0;
  CompletionRequest? _asked;

  /// Escape closes the menu until the caret moves or the text changes.
  CompletionRequest? _dismissed;

  /// A new source, such as one whose library has since loaded, asked at
  /// once.
  set source(CompletionSource source) {
    if (identical(source, _source)) return;
    _source = source;
    _asked = null;
    _refresh();
  }

  bool get isOpen => _items.isNotEmpty;

  /// Whether the menu is open, told only when that changes: what the
  /// editor's keys depend on, rather than every move of the highlight.
  final opened = ValueNotifier(false);
  List<CompletionItem> get items => _items;
  int get highlighted => _highlighted;
  List<CompletionStarter> get starters => _source.starters;

  void move(int delta) {
    if (!isOpen) return;
    _highlighted = (_highlighted + delta) % _items.length;
    notifyListeners();
  }

  /// Take [item], or the highlighted row.
  void accept([CompletionItem? item]) {
    if (!isOpen) return;
    _apply((item ?? _items[_highlighted]).edit);
  }

  void dismiss() {
    if (!isOpen) return;
    _dismissed = _asked;
    _show(const []);
  }

  /// Type [starter]'s trigger, which opens its menu.
  void start(CompletionStarter starter) {
    _dismissed = null;
    _asked = null;
    final request =
        _request() ?? (text: _editor.text, caret: _editor.text.length);
    _apply(starter.edit(request));
  }

  /// What the editor's shortcuts run instead while the menu is open, for
  /// `CodeEditor.shortcutOverrideActions`; null while it is shut, which
  /// leaves every key to the editor.
  Map<Type, Action<Intent>>? get keyActions => isOpen ? _keyActions : null;

  late final Map<Type, Action<Intent>> _keyActions = {
    CodeShortcutCursorMoveIntent: CallbackAction<CodeShortcutCursorMoveIntent>(
      onInvoke: (intent) => switch (intent.direction) {
        AxisDirection.up => move(-1),
        AxisDirection.down => move(1),
        final sideways => _editor.moveCursor(sideways),
      },
    ),
    CodeShortcutNewLineIntent: CallbackAction<CodeShortcutNewLineIntent>(
      onInvoke: (_) => accept(),
    ),
    CodeShortcutIndentIntent: CallbackAction<CodeShortcutIndentIntent>(
      onInvoke: (_) => accept(),
    ),
    CodeShortcutEscIntent: CallbackAction<CodeShortcutEscIntent>(
      onInvoke: (_) => dismiss(),
    ),
  };

  @override
  void dispose() {
    _editor.removeListener(_refresh);
    opened.dispose();
    super.dispose();
  }

  void _refresh() {
    final request = _request();
    if (request == _asked) return;
    _asked = request;
    _show(
      request == null || request == _dismissed
          ? const []
          : _source.complete(request),
    );
  }

  void _show(List<CompletionItem> items) {
    if (items.isEmpty && _items.isEmpty) return;
    _items = items;
    _highlighted = 0;
    opened.value = isOpen;
    notifyListeners();
  }

  /// None while a word is being composed or a range is selected: there is
  /// no one place to complete at.
  CompletionRequest? _request() {
    final selection = _editor.selection;
    if (_editor.isComposing || !selection.isCollapsed) return null;
    return (
      text: _editor.text,
      caret: _offsetOf(selection.extentIndex, selection.extentOffset),
    );
  }

  void _apply(TextEdit edit) {
    final start = _positionOf(edit.start);
    final end = _positionOf(edit.end);
    _editor.replaceSelection(
      edit.replacement,
      CodeLineSelection(
        baseIndex: start.index,
        baseOffset: start.offset,
        extentIndex: end.index,
        extentOffset: end.offset,
      ),
    );
    final caret = _positionOf(edit.caret);
    _editor.selection = CodeLineSelection.collapsed(
      index: caret.index,
      offset: caret.offset,
    );
  }

  int get _breakLength => _editor.options.lineBreak.value.length;

  int _offsetOf(int line, int column) {
    var offset = column;
    for (var i = 0; i < line; i++) {
      offset += _editor.codeLines[i].text.length + _breakLength;
    }
    return offset;
  }

  ({int index, int offset}) _positionOf(int offset) {
    final lines = _editor.codeLines;
    var left = offset;
    for (var i = 0; i < lines.length; i++) {
      final length = lines[i].text.length;
      if (left <= length) return (index: i, offset: left);
      left -= length + _breakLength;
    }
    final last = lines.length - 1;
    return (index: last, offset: lines[last].text.length);
  }
}

/// [completion]'s menu, unfolding from the edge it is placed against. A row
/// is taken by a tap as well as by return.
class CompletionMenu extends StatefulWidget {
  const CompletionMenu({super.key, required this.completion});

  final EditorCompletion completion;

  @override
  State<CompletionMenu> createState() => _CompletionMenuState();
}

class _CompletionMenuState extends State<CompletionMenu> {
  static const _rowHeight = 40.0;
  static const _visibleRows = 5;

  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.completion.addListener(_changed);
  }

  @override
  void didUpdateWidget(CompletionMenu old) {
    super.didUpdateWidget(old);
    if (old.completion == widget.completion) return;
    old.completion.removeListener(_changed);
    widget.completion.addListener(_changed);
  }

  @override
  void dispose() {
    widget.completion.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {});
    _revealHighlighted();
  }

  void _revealHighlighted() {
    if (!_scroll.hasClients) return;
    final top = widget.completion.highlighted * _rowHeight;
    final viewport = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + _rowHeight > _scroll.offset + viewport) {
      _scroll.jumpTo(top + _rowHeight - viewport);
    }
  }

  @override
  Widget build(BuildContext context) {
    final completion = widget.completion;
    final scheme = Theme.of(context).colorScheme;
    return Unfold(
      open: completion.isOpen,
      anchor: UnfoldAnchor.bottom,
      builder: (_) => Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        constraints: const BoxConstraints(maxHeight: _rowHeight * _visibleRows),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListView.builder(
          controller: _scroll,
          shrinkWrap: true,
          itemExtent: _rowHeight,
          itemCount: completion.items.length,
          itemBuilder: (context, i) => _CompletionRow(
            item: completion.items[i],
            highlighted: i == completion.highlighted,
            onTap: () => completion.accept(completion.items[i]),
          ),
        ),
      ),
    );
  }
}

class _CompletionRow extends StatelessWidget {
  const _CompletionRow({
    required this.item,
    required this.highlighted,
    required this.onTap,
  });

  final CompletionItem item;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return InkWell(
      onTap: onTap,
      child: Container(
        color: highlighted ? theme.colorScheme.primaryContainer : null,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.centerLeft,
        // The label and detail keep up to most of the row; the description
        // has what is left.
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              if (item.leading case final leading?) ...[
                leading,
                const SizedBox(width: 10),
              ],
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (item.detail case final detail?) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted?.copyWith(fontStyle: FontStyle.italic),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (item.description case final description?) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
