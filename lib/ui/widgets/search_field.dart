import "package:flutter/material.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";

import "../../core/l10n/phrases.dart";

/// The rounded search box over a list: the sidebar's chats, the marketplace's
/// entries and the project palette's choices. The clear button comes and goes
/// with whether the controller holds anything, listened to here so the field is
/// not rebuilt from above for it — and only when that flips, not on every caret
/// move the controller also reports. [trailing] is drawn beside the field from
/// the same flag, in place of the clear button.
class SearchField extends StatefulWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.padding = inset,
    this.autofocus = false,
    this.textInputAction = TextInputAction.search,
    this.onSubmitted,
    this.onChanged,
    this.trailing,
  });

  /// The default [padding], for a caller lining something up with the field.
  static const inset = EdgeInsets.fromLTRB(12, 0, 12, 8);

  final TextEditingController controller;
  final String hint;
  final EdgeInsets padding;
  final bool autofocus;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;

  /// Told each change of the text, the clear button's included.
  final ValueChanged<String>? onChanged;
  final Widget Function(bool empty)? trailing;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late String _text = widget.controller.text;

  bool get _empty => _text.isEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(SearchField old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller.removeListener(_changed);
    widget.controller.addListener(_changed);
    _text = widget.controller.text;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final text = widget.controller.text;
    // The controller also notifies a moved caret.
    if (text == _text) return;
    final emptied = text.isEmpty != _empty;
    _text = text;
    widget.onChanged?.call(text);
    if (emptied) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trailing = widget.trailing;
    final hairline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corners.row),
      borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
    );
    final field = TextField(
      controller: widget.controller,
      autofocus: widget.autofocus,
      textInputAction: widget.textInputAction,
      onSubmitted: widget.onSubmitted,
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        // Between the desk and the paper, so it reads as a field on either.
        fillColor: theme.colorScheme.surfaceContainerLow,
        hintText: widget.hint,
        prefixIcon: const Icon(Icons.search, size: 20),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 36,
        ),
        suffixIcon: _empty || trailing != null
            ? null
            : IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: context.tr(ShellPhrase.clearSearch),
                onPressed: widget.controller.clear,
              ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 36,
          minHeight: 36,
        ),
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        border: hairline,
        enabledBorder: hairline,
      ),
    );
    return Padding(
      padding: widget.padding,
      child: trailing == null
          ? field
          : Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: 8),
                trailing(_empty),
              ],
            ),
    );
  }
}

/// The small caption a list's groups sit under: the sidebar's dates and the
/// palette's sections.
class ListHeading extends StatelessWidget {
  const ListHeading(this.text, {super.key, this.top = 16});

  final String text;

  /// The gap above, which is the one thing the lists differ on.
  final double top;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, top, 20, 6),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
