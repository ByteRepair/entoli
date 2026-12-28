import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/paper.dart";

import "../../../core/l10n/translation.dart";
import "../../../app/chat_find.dart";

/// Finding in the conversation, standing where the composer does: the same
/// card, width and corner, with the field on the left and how many matches
/// there are, the two steps and Close on the right.
///
/// Find is the one field that asks for the focus — opening it is asking to
/// type, unlike the composer, which never does.
class FindBar extends StatefulWidget {
  const FindBar({
    super.key,
    required this.find,
    required this.matches,
    required this.onQuery,
    required this.onNext,
    required this.onPrevious,
  });

  final ChatFind find;

  /// How many places the query matched, which the counter and the step
  /// buttons go by.
  final int matches;

  final ValueChanged<String> onQuery;
  final VoidCallback onNext;
  final VoidCallback onPrevious;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  /// Seeded from the state, so reopening starts from the last query.
  late final _text = TextEditingController(text: widget.find.query);
  final _focus = FocusNode();
  late int _tick = widget.find.focusTick;

  @override
  void initState() {
    super.initState();
    widget.find.addListener(_onFind);
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
  }

  @override
  void didUpdateWidget(FindBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.find != widget.find) {
      oldWidget.find.removeListener(_onFind);
      widget.find.addListener(_onFind);
      _tick = widget.find.focusTick;
      _text.text = widget.find.query;
    }
  }

  @override
  void dispose() {
    widget.find.removeListener(_onFind);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFind() {
    if (widget.find.focusTick == _tick) return;
    _tick = widget.find.focusTick;
    _takeFocus();
  }

  /// Cmd/Ctrl+F again while the bar is up: take the field and pick what is
  /// in it, so typing starts the query again.
  void _takeFocus() {
    if (!mounted) return;
    _focus.requestFocus();
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _text.text;
    final has = widget.matches > 0;
    final current = widget.find.current;
    final count = query.isEmpty
        ? null
        : has
        ? "${current < 0 ? 1 : current + 1}/${widget.matches}"
        : context.tr.chat.noMatches;
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Paper(
        radius: Corners.composer,
        outlined: true,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            children: [
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter):
                        widget.onNext,
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      shift: true,
                    ): widget.onPrevious,
                    const SingleActivator(LogicalKeyboardKey.escape):
                        widget.find.close,
                  },
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.search,
                    onChanged: widget.onQuery,
                    onSubmitted: (_) => widget.onNext(),
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      hintText: context.tr.chat.findInConversation,
                    ),
                  ),
                ),
              ),
              if (count != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4),
                  child: Text(count, style: muted),
                ),
              _step(
                icon: Icons.keyboard_arrow_up,
                tooltip: context.tr.chat.previousMatch,
                onPressed: has ? widget.onPrevious : null,
              ),
              _step(
                icon: Icons.keyboard_arrow_down,
                tooltip: context.tr.chat.nextMatch,
                onPressed: has ? widget.onNext : null,
              ),
              _step(
                icon: Icons.close,
                tooltip: context.tr.chat.closeFind,
                onPressed: widget.find.close,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _step({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) => IconButton(
    icon: Icon(icon, size: 20),
    tooltip: tooltip,
    onPressed: onPressed,
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
  );
}
