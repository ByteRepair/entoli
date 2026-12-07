import "package:flutter/material.dart";
import "package:entoli_core/view/widgets/unfold.dart";

/// A switch over a set of rows that starts folded. The switch sets the whole
/// set; the chevron only shows or hides the rows, and works with the switch
/// disabled, so a read-only page can still be looked through.
class UnfoldingSwitchTile extends StatefulWidget {
  const UnfoldingSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    required this.children,
  });

  final String title;
  final bool value;

  /// Null draws the switch disabled.
  final ValueChanged<bool>? onChanged;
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
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(widget.title),
        value: widget.value,
        onChanged: widget.onChanged,
        secondary: IconButton(
          tooltip: _open
              ? "Collapse ${widget.title}"
              : "Expand ${widget.title}",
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
