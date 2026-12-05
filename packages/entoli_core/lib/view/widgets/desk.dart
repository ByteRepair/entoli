import "package:flutter/material.dart";
import "../edition.dart";
import "paper.dart";

import "nav_drawer.dart" show navBreakpoint;

/// A pushed page in Morning Edition's two depths: where the window is wide,
/// its bar, [header] and [bottomNavigationBar] lie on the desk and [body] on
/// a sheet raised off it; where it is narrow, all of it is the paper. For a
/// page that is navigation over something to read — the marketplace, the
/// welcome tour — rather than a form, which stays a plain page.
class DeskScaffold extends StatelessWidget {
  const DeskScaffold({
    super.key,
    this.appBar,
    this.header,
    required this.body,
    this.bottomNavigationBar,
    this.breakpoint = navBreakpoint,
  });

  /// None where the page is the way in and has nowhere to go back to.
  final PreferredSizeWidget? appBar;

  /// What navigates the body — a search box — on the desk above the sheet,
  /// inset here, so it is drawn bare.
  final Widget? header;
  final Widget body;
  final Widget? bottomNavigationBar;

  /// Where the desk begins: the frame's, for a page pushed over the whole
  /// window, which is the only place this is meant to be.
  final double breakpoint;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= breakpoint;
      return Scaffold(
        backgroundColor: wide ? Edition.of(context).desk : null,
        appBar: appBar,
        // With no bar, the status bar's inset is the page's to keep the
        // sheet from under, not the sheet's to add inside its paper.
        body: SafeArea(
          left: false,
          right: false,
          bottom: false,
          child: Column(
            children: [
              if (header case final header?)
                // Wide, the sheet's own margin is the gap beneath.
                Padding(
                  padding: EdgeInsets.fromLTRB(12, 8, 12, wide ? 0 : 8),
                  child: header,
                ),
              Expanded(
                child: Sheet(raised: wide, child: body),
              ),
            ],
          ),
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

  /// How the margin beside a docked panel moves as the panel comes and goes.
  static const slide = Duration(milliseconds: 200);
  static const slideCurve = Curves.easeInOut;

  @override
  Widget build(BuildContext context) => AnimatedPadding(
    duration: slide,
    curve: slideCurve,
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
      // The sheet's shadow repaints while the panel slides; the page need not.
      child: RepaintBoundary(child: child),
    ),
  );
}
