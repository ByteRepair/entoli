import "package:flutter/material.dart";

/// A vertical scroll view with its own scrollbar, held to at most [maxHeight]
/// where one is given.
class CappedScroll extends StatefulWidget {
  const CappedScroll({super.key, this.maxHeight, required this.child});

  /// The most height it may take; null lets it take what it is given.
  final double? maxHeight;

  final Widget child;

  @override
  State<CappedScroll> createState() => _CappedScrollState();
}

class _CappedScrollState extends State<CappedScroll> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        primary: false,
        child: widget.child,
      ),
    );
    final maxHeight = widget.maxHeight;
    return maxHeight == null
        ? view
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: view,
          );
  }
}
