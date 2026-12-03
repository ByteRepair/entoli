import "package:flutter/material.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/widgets/paper.dart";

import "nav_drawer.dart" show navBreakpoint;

/// A pushed page in Morning Edition's two depths: where the window is wide,
/// its bar, [header] and [bottomNavigationBar] lie on the desk and [body] on
/// a sheet raised off it; where it is narrow, all of it is the paper. For a
/// page that is navigation over something to read — the marketplace — rather
/// than a form, which stays a plain page.
class DeskScaffold extends StatelessWidget {
  const DeskScaffold({
    super.key,
    required this.appBar,
    this.header,
    required this.body,
    this.bottomNavigationBar,
  });

  final PreferredSizeWidget appBar;

  /// What navigates the body — a search box — on the desk above the sheet.
  final Widget? header;
  final Widget body;
  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= navBreakpoint;
      return Scaffold(
        backgroundColor: wide ? Edition.of(context).desk : null,
        appBar: DeskBar(onDesk: wide, bar: appBar),
        body: Column(
          children: [
            ?header,
            Expanded(
              child: Sheet(raised: wide, child: body),
            ),
          ],
        ),
        bottomNavigationBar: bottomNavigationBar,
      );
    },
  );
}

/// The paper [child] is drawn on: raised off the desk by a margin, a shadow
/// and [Corners.sheet], or flat and edge to edge. One shape in both, so
/// crossing the breakpoint rebuilds nothing below it; the margin on the
/// panel's side is the panel's own gap while it is [besidePanel].
class Sheet extends StatelessWidget {
  const Sheet({
    super.key,
    required this.raised,
    this.besidePanel = false,
    required this.child,
  });

  final bool raised;
  final bool besidePanel;
  final Widget child;

  static const _margin = 10.0;

  @override
  Widget build(BuildContext context) => Padding(
    padding: raised
        ? EdgeInsetsDirectional.fromSTEB(
            besidePanel ? 0 : _margin,
            _margin,
            _margin,
            _margin,
          )
        : EdgeInsets.zero,
    child: Paper(
      radius: raised ? Corners.sheet : 0,
      lifted: raised,
      child: child,
    ),
  );
}

/// [bar] on the desk beside the sheet while [onDesk], and on the page's own
/// surface otherwise.
class DeskBar extends StatelessWidget implements PreferredSizeWidget {
  const DeskBar({super.key, required this.onDesk, required this.bar});

  final bool onDesk;
  final PreferredSizeWidget bar;

  @override
  Size get preferredSize => bar.preferredSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: onDesk
          ? theme.copyWith(
              appBarTheme: theme.appBarTheme.copyWith(
                backgroundColor: Edition.of(context).desk,
              ),
            )
          : theme,
      child: bar,
    );
  }
}
