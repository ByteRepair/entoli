import "package:entoli_app/app/cephalon/cephalon_desktop.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_app/ui/cephalon/cephalon_bar.dart";
import "package:entoli_app/ui/voice/voice_dock.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../cephalon_fakes.dart";
import "../harness.dart";

void main() {
  late FakeCephalonWindow window;
  late FakeHotkey hotkey;
  late FakeCephalonDriver driver;
  late TestApp app;

  setUp(() {
    window = FakeCephalonWindow();
    hotkey = FakeHotkey();
    driver = FakeCephalonDriver();
    app = TestApp.create(
      cephalon: fakeCephalon(FakeDesktopHost(), window, hotkey),
      cephalonDrivers: FakeCephalonDrivers(driver),
    );
  });
  tearDown(() => app.dispose());

  /// Cephalon running, drawn as the window is.
  Future<void> pumpBar(WidgetTester tester) async {
    await io(tester, () => pickLiveCephalon(app));
    await io(tester, () => openCephalonOver(app, null));
    useWindow(tester, const Size(1200, cephalonBarHeight));
    await app.pump(
      tester,
      Consumer(
        builder: (_, ref, _) => switch (ref.watch(voiceSeatProvider)) {
          final seated? => CephalonBar(seated: seated),
          null => const Text("window restored"),
        },
      ),
      settle: false,
    );
    await tester.pump();
  }

  testWidgets("is voice mode's dock, whole in the bar", (tester) async {
    await pumpBar(tester);
    expect(find.byType(VoiceDock), findsOneWidget);
    expect(tester.takeException(), isNull, reason: "it fits");

    await tester.tap(find.byTooltip("Shut the microphone").hitTestable());
    await tester.pump();
    expect(driver.microphone, isFalse);
  });

  testWidgets("Done ends Cephalon and restores the window", (tester) async {
    await pumpBar(tester);
    expect(window.inBar, isTrue);

    await tester.tap(find.byTooltip("Back to typing"));
    await settleIo(tester);

    expect(app.container.read(voiceSeatProvider), isNull);
    expect(find.text("window restored"), findsOneWidget);
    expect(window.inBar, isFalse);
    expect(hotkey.registered, isNull);
    expect(driver.closed, isTrue);
  });
}
