import "package:flutter/material.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/unfold.dart";

import "../../core/l10n/phrases.dart";
import "tristate_switch.dart";

/// A switch over a set of rows that starts folded. The switch sets the whole
/// set and sits in the middle while the set is partly on, so a folded set
/// does not hide that; the chevron only shows or hides the rows.
class UnfoldingSwitchTile extends StatefulWidget {
  const UnfoldingSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    required this.children,
  });

  final String title;

  /// Null is partly on.
  final bool? value;

  final ValueChanged<bool> onChanged;
  final List<Widget> children;

  @override
  State<UnfoldingSwitchTile> createState() => _UnfoldingSwitchTileState();
}

class _UnfoldingSwitchTileState extends State<UnfoldingSwitchTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(widget.title),
        onTap: () => widget.onChanged(widget.value != true),
        trailing: TristateSwitch(
          value: widget.value,
          onChanged: widget.onChanged,
        ),
        leading: IconButton(
          tooltip: _open
              ? context.tr(SettingsPhrase.collapseTitle, {
                  "title": widget.title,
                })
              : context.tr(SettingsPhrase.expandTitle, {"title": widget.title}),
          icon: UnfoldTurn(
            open: _open,
            turns: 0.25,
            child: const Icon(Icons.chevron_right),
          ),
          onPressed: () => setState(() => _open = !_open),
        ),
      ),
      Unfold(
        open: _open,
        builder: (_) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: widget.children,
        ),
      ),
    ],
  );
}
