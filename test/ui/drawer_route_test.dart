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
  Future<void> openOver(WidgetTester tester, Size window) async {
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
                  (_) => Scaffold(
                    appBar: const PageBar(title: "Drawer"),
                    body: const Text("inside"),
                  ),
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
    expect(tester.getTopLeft(find.byType(Paper)).dx, 800 - DrawerRoute.width);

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

    await tester.tap(find.text("page"));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);
  });

  testWidgets("wide it is a raised sheet, narrow paper to the edge", (
    tester,
  ) async {
    await openOver(tester, const Size(1200, 800));
    var paper = tester.widget<Paper>(find.byType(Paper));
    expect(paper.radius, Corners.sheet);
    expect(tester.getTopRight(find.byType(Paper)), const Offset(1190, 10));

    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    await openOver(tester, const Size(360, 700));
    paper = tester.widget<Paper>(find.byType(Paper));
    expect(paper.radius, 0);
    expect(
      tester.getRect(find.byType(Paper)),
      const Rect.fromLTRB(kMinInteractiveDimension, 0, 360, 700),
    );
  });
}
