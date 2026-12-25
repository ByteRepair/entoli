import "package:flutter/widgets.dart";

/// The row an editable list ends on: the padding the rows above carry, and the
/// button that adds one more.
class AddButtonRow extends StatelessWidget {
  const AddButtonRow({super.key, required this.child, this.inset = 16});

  final Widget child;
  final double inset;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: EdgeInsets.fromLTRB(inset, 8, inset, 8), child: child);
}
