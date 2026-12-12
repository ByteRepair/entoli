import "package:entoli_core/view/widgets/context_menu_region.dart";
import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/semantics.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

/// A region over a focusable row near the bottom right, so a menu opened at
/// the top left corner is told apart from one opened over it.
Widget _region({required ValueChanged<String> onSelected, bool menu = true}) =>
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
            width: 200,
            child: ContextMenuRegion<String>(
              items: menu
                  ? const [
                      PopupMenuItem(value: "rename", child: Text("Rename")),
                    ]
                  : null,
              onSelected: onSelected,
              child: ListTile(title: const Text("row"), onTap: () {}),
            ),
          ),
        ),
      ),
    );

void main() {
  final row = find.text("row");
  final rename = find.text("Rename");

  Future<void> pick(WidgetTester tester) async {
    await tester.tap(rename);
    await tester.pumpAndSettle();
  }

  testWidgets("a right-click opens the menu and runs the pick", (tester) async {
    final picked = <String>[];
    await tester.pumpWidget(_region(onSelected: picked.add));

    await tester.tapAt(
      tester.getCenter(row),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await pick(tester);

    expect(picked, ["rename"]);
  });

  testWidgets("a held finger opens it", (tester) async {
    await tester.pumpWidget(_region(onSelected: (_) {}));

    await tester.longPress(row);
    await tester.pumpAndSettle();

    expect(rename, findsOneWidget);
  });

  testWidgets("a held mouse button does not", (tester) async {
    await tester.pumpWidget(_region(onSelected: (_) {}));

    await tester.longPress(row, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();

    expect(rename, findsNothing);
  });

  testWidgets("a screen reader's long press opens it over the row", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_region(onSelected: (_) {}));

    // What a screen reader is given: the row's node after merging.
    final node = tester.getSemantics(row);
    expect(
      node.getSemanticsData().hasAction(SemanticsAction.longPress),
      isTrue,
    );
    tester.binding.pipelineOwner.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.longPress,
    );
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.byType(ListTile)).overlaps(tester.getRect(rename)),
      isTrue,
    );
    semantics.dispose();
  });

  for (final (name, key, shift) in [
    ("the Menu key", LogicalKeyboardKey.contextMenu, false),
    ("Shift+F10", LogicalKeyboardKey.f10, true),
  ]) {
    testWidgets("$name opens it while the row has focus", (tester) async {
      await tester.pumpWidget(_region(onSelected: (_) {}));
      Focus.of(tester.element(row)).requestFocus();
      await tester.pump();

      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(rename, findsOneWidget);
    });
  }

  testWidgets("no items, no menu", (tester) async {
    await tester.pumpWidget(_region(onSelected: (_) {}, menu: false));

    await tester.longPress(row);
    await tester.tapAt(
      tester.getCenter(row),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(rename, findsNothing);
  });
}
