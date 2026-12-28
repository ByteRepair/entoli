import "package:entoli_core/view/widgets/notice.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  late BuildContext page;
  late int taps;

  Future<void> pumpPage(WidgetTester tester) async {
    taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return Scaffold(
              body: SizedBox.expand(
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text("under"),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  testWidgets("the page under a notice still takes taps", (tester) async {
    await pumpPage(tester);
    notify(page, "Copied");
    await tester.pumpAndSettle();
    expect(find.text("Copied"), findsOneWidget);

    await tester.tapAt(const Offset(400, 500));
    expect(taps, 1);
    expect(find.text("Copied"), findsOneWidget);
  });

  testWidgets("a tap on the notice dismisses it", (tester) async {
    await pumpPage(tester);
    notify(page, "Copied");
    await tester.pumpAndSettle();

    await tester.tap(find.text("Copied"));
    await tester.pumpAndSettle();
    expect(find.text("Copied"), findsNothing);
    expect(taps, 0);
  });

  testWidgets("it leaves on its own", (tester) async {
    await pumpPage(tester);
    notify(page, "Copied");
    await tester.pumpAndSettle();

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text("Copied"), findsNothing);
  });

  testWidgets("a newer notice replaces the last", (tester) async {
    await pumpPage(tester);
    notify(page, "First");
    await tester.pumpAndSettle();
    say(page, "Second");
    await tester.pumpAndSettle();

    expect(find.text("First"), findsNothing);
    expect(find.text("Second"), findsOneWidget);
    expect(find.byTooltip("Copy"), findsOneWidget);
  });

  testWidgets("a progress notice stays until closed, and takes updates", (
    tester,
  ) async {
    await pumpPage(tester);
    var gone = 0;
    final notice = showProgressNotice(
      page,
      message: "Working",
      progress: 0.25,
      onGone: () => gone++,
    )!;
    await tester.pumpAndSettle();

    expect(find.text("Working"), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.25,
    );

    notice.update(message: "Done", progress: 1);
    await tester.pump();
    expect(find.text("Done"), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1,
    );

    await tester.pump(const Duration(seconds: 20));
    expect(find.text("Done"), findsOneWidget);

    await tester.tap(find.byTooltip("Close"));
    await tester.pumpAndSettle();
    expect(find.text("Done"), findsNothing);
    expect(gone, 1);
  });

  testWidgets("another notice replacing a progress one does not dismiss it", (
    tester,
  ) async {
    await pumpPage(tester);
    var gone = 0;
    final notice = showProgressNotice(
      page,
      message: "Working",
      progress: 0.5,
      onGone: () => gone++,
    )!;
    await tester.pumpAndSettle();

    notify(page, "Copied");
    await tester.pumpAndSettle();

    expect(find.text("Working"), findsNothing);
    expect(find.text("Copied"), findsOneWidget);
    expect(gone, 0, reason: "the user did not dismiss it");
    expect(notice.isActive, isFalse);
  });

  testWidgets("a progress notice leaves on an upward swipe", (tester) async {
    await pumpPage(tester);
    var gone = 0;
    showProgressNotice(
      page,
      message: "Working",
      progress: 0.5,
      onGone: () => gone++,
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text("Working"), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(find.text("Working"), findsNothing);
    expect(gone, 1);
  });
}
