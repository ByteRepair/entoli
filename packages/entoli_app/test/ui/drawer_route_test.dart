import "package:entoli_app/ui/widgets/palette_drawer.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/paper.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late TestApp app;
  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  var underneath = 0;

  /// A page whose whole body is a button, so a tap anywhere beside the
  /// drawer would land on it were the drawer to let it through.
  Future<void> openOver(
    WidgetTester tester,
    Size window, {
    DrawerAnchor anchor = DrawerAnchor.right,
  }) async {
    useWindow(tester, window);
    underneath = 0;
    await app.pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: SizedBox.expand(
            child: TextButton(
              onPressed: () {
                underneath++;
                openDrawer<void>(
                  context,
                  (_) => const Scaffold(
                    appBar: PageBar(title: "Drawer"),
                    body: Column(children: [Text("inside"), TextField()]),
                  ),
                  anchor: anchor,
                );
              },
              child: const Text("page"),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("page"));
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsOneWidget);
  }

  testWidgets("a tap beside the drawer closes it and reaches nothing under", (
    tester,
  ) async {
    await openOver(tester, const Size(800, 600));
    expect(
      tester.getTopLeft(find.byType(Paper)).dx,
      800 - DrawerAnchor.right.width,
    );

    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);
    expect(underneath, 1);
  });

  testWidgets("its bar closes it, and so does Escape", (tester) async {
    await openOver(tester, const Size(800, 600));
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);

    // With a field focused, which a Scaffold's own Escape would otherwise
    // swallow.
    await tester.tap(find.text("page"));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);
  });

  testWidgets("wide it is a raised sheet, narrower paper to the edge", (
    tester,
  ) async {
    await openOver(tester, const Size(1200, 800));
    expect(tester.widget<Paper>(find.byType(Paper)).radius, Corners.sheet);
    expect(tester.getTopRight(find.byType(Paper)), const Offset(1190, 10));

    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    await openOver(tester, const Size(700, 700));
    expect(tester.widget<Paper>(find.byType(Paper)).radius, 0);
    expect(
      tester.getRect(find.byType(Paper)),
      Rect.fromLTRB(700 - DrawerAnchor.right.width, 0, 700, 700),
    );
  });

  testWidgets("centred, it is a box in the middle a tap beside closes", (
    tester,
  ) async {
    await openOver(tester, const Size(1200, 800), anchor: DrawerAnchor.center);
    expect(
      tester.getRect(find.byType(Paper)),
      Rect.fromCenter(
        center: const Offset(600, 400),
        width: CenterAnchor.size.width,
        height: CenterAnchor.size.height,
      ),
    );

    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);
    expect(underneath, 1);
  });

  testWidgets("a centred box spans the height where it cannot float", (
    tester,
  ) async {
    await openOver(tester, const Size(800, 900), anchor: DrawerAnchor.center);
    expect(
      tester.getRect(find.byType(Paper)),
      const Rect.fromLTRB(120, 0, 680, 900),
    );
    expect(tester.widget<Paper>(find.byType(Paper)).radius, 0);

    // Dragged within fill mode, the box keeps to the window on the same frame.
    useWindow(tester, const Size(800, 700));
    await tester.pump();
    expect(tester.getRect(find.byType(Paper)).height, 700);

    useWindow(tester, const Size(1200, 500));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(Paper)),
      const Rect.fromLTRB(320, 0, 880, 500),
    );

    useWindow(tester, const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(Paper)),
      const Rect.fromLTRB(320, 120, 880, 680),
    );
    expect(tester.widget<Paper>(find.byType(Paper)).radius, Corners.sheet);
  });

  testWidgets("a centred box is a page on a phone, and back when wider", (
    tester,
  ) async {
    await openOver(tester, const Size(800, 600), anchor: DrawerAnchor.center);
    await tester.enterText(find.byType(TextField), "typed");

    useWindow(tester, const Size(360, 700));
    await tester.pumpAndSettle();
    expect(find.byType(Paper), findsNothing);
    expect(tester.getRect(find.byType(TextField)).width, 360);
    expect(find.text("typed"), findsOneWidget);

    useWindow(tester, const Size(800, 600));
    await tester.pumpAndSettle();
    expect(find.byType(Paper), findsOneWidget);
    expect(find.text("typed"), findsOneWidget);
  });

  testWidgets("a centred box over a right drawer dims it and closes", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 800));
    await app.pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => openDrawer<void>(
            context,
            (context) => Scaffold(
              appBar: const PageBar(title: "Right"),
              body: TextButton(
                onPressed: () => openDrawer<void>(
                  context,
                  (_) => const Scaffold(body: Text("box")),
                  anchor: DrawerAnchor.center,
                ),
                child: const Text("open box"),
              ),
            ),
          ),
          child: const Text("open right"),
        ),
      ),
    );
    await tester.tap(find.text("open right"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("open box"));
    await tester.pumpAndSettle();
    final box = ModalRoute.of(tester.element(find.text("box")))!;
    expect(box.barrierColor, isNotNull);
    expect(InDrawer.of(tester.element(find.text("box"))), isTrue);
  });

  testWidgets("a palette carries a back arrow only as a page", (tester) async {
    useWindow(tester, const Size(800, 600));
    await app.pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => openPalette<void>(context, const PaletteBack()),
          child: const Text("open"),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);

    useWindow(tester, const Size(360, 700));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets(
    "on an iPhone a swipe from the edge goes back from a palette over another",
    (tester) async {
      useWindow(tester, const Size(390, 800));
      await app.pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => openPalette<void>(
              context,
              Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      openPalette<void>(context, const Text("top")),
                  child: const Text("list"),
                ),
              ),
            ),
            child: const Text("open"),
          ),
        ),
      );
      await tester.tap(find.text("open"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("list"));
      await tester.pumpAndSettle();
      expect(find.text("top"), findsOneWidget);

      await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(find.text("top"), findsNothing);
      expect(find.text("list"), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets("a phone's window gets a plain page instead", (tester) async {
    await openOver(tester, const Size(360, 700));
    expect(find.byType(Paper), findsNothing);
    expect(tester.getRect(find.byType(TextField)).width, 360);
    // A page, Escape leaves alone, as it does any other.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);
  });

  testWidgets("a resize moves between drawer and page, keeping what it holds", (
    tester,
  ) async {
    await openOver(tester, const Size(800, 600));
    await tester.enterText(find.byType(TextField), "typed");

    useWindow(tester, const Size(360, 700));
    await tester.pumpAndSettle();
    expect(find.byType(Paper), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.text("typed"), findsOneWidget);

    useWindow(tester, const Size(800, 600));
    await tester.pumpAndSettle();
    expect(find.byType(Paper), findsOneWidget);
    expect(find.byType(CloseButton), findsOneWidget);
    expect(find.text("typed"), findsOneWidget);
  });

  testWidgets("one stacked on another dims nothing more and goes back", (
    tester,
  ) async {
    useWindow(tester, const Size(800, 600));
    Widget page(String title, {void Function(BuildContext)? next}) => Builder(
      builder: (context) => Scaffold(
        appBar: PageBar(title: title),
        body: TextButton(
          onPressed: () => next?.call(context),
          child: Text("from $title"),
        ),
      ),
    );
    final last = page("Last");
    final full = page(
      "Full",
      next: (context) => openDrawer<void>(context, (_) => last),
    );
    final child = page(
      "Child",
      next: (context) => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => full)),
    );
    final first = page(
      "First",
      next: (context) => openDrawer<void>(context, (_) => child),
    );
    await app.pump(
      tester,
      page("Home", next: (context) => openDrawer<void>(context, (_) => first)),
    );

    /// Whether [title]'s route dims what is under it, and its bar closes.
    void expectDrawer(String title, {required bool closes}) {
      // Under the full page, the first two are offstage.
      final at = find.ancestor(
        of: find.text(title, skipOffstage: false),
        matching: find.byType(AppBar, skipOffstage: false),
      );
      final route = ModalRoute.of(tester.element(at))!;
      expect(route.barrierColor != null, closes, reason: title);
      expect(
        find.descendant(
          of: at,
          matching: find.byType(CloseButton, skipOffstage: false),
        ),
        closes ? findsOneWidget : findsNothing,
        reason: title,
      );
      expect(
        find.descendant(
          of: at,
          matching: find.byType(BackButton, skipOffstage: false),
        ),
        closes ? findsNothing : findsOneWidget,
        reason: title,
      );
    }

    for (final from in ["Home", "First", "Child", "Full"]) {
      await tester.tap(find.text("from $from"));
      await tester.pumpAndSettle();
    }
    expectDrawer("First", closes: true);
    expectDrawer("Child", closes: false);
    expectDrawer("Last", closes: true);

    // Back from the stacked one is to the drawer under it.
    Navigator.of(tester.element(find.text("from Last"))).pop();
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text("from Full"))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text("from Child"), findsNothing);
    expect(find.text("from First"), findsOneWidget);
  });
}
