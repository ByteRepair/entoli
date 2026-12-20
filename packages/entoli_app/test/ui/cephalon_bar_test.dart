import "package:entoli_app/app/cephalon/cephalon_seat.dart";
import "package:entoli_app/ui/cephalon/cephalon_bar.dart";
import "package:entoli_core/agent/llm/providers/google.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../cephalon_fakes.dart";
import "../harness.dart";

void main() {
  late FakeDesktopHost host;
  late FakeCephalonWindow window;
  late FakeHotkey hotkey;
  late FakeCephalonDriver driver;
  late TestApp app;

  setUp(() {
    host = FakeDesktopHost();
    window = FakeCephalonWindow();
    hotkey = FakeHotkey();
    driver = FakeCephalonDriver();
    app = TestApp.create(
      cephalon: fakeCephalon(host, window, hotkey),
      cephalonDrivers: FakeCephalonDrivers(driver),
    );
  });
  tearDown(() => app.dispose());

  SeatedCephalon? seated() => app.container.read(cephalonSeatProvider);

  /// Cephalon running over the new-chat screen, or [existingChat], drawn as
  /// the window is.
  Future<void> pumpBar(WidgetTester tester, {bool existingChat = false}) async {
    final config = GoogleProvider.preset.copyWith(id: "google");
    final google = WatchingGoogle(config);
    final settings = AppSettings(llmProviders: [config])
      ..cephalonStyle = CephalonStyle.live;
    settings.doc
      ..set(SettingKeys.cephalonVideoProviderId, "google")
      ..set(SettingKeys.cephalonVideoModelId, google.liveModel);
    await io(tester, () => app.seedSettings(settings));
    app.backend.providers = () => [google];
    String? chatId;
    if (existingChat) {
      final made = await io(tester, () => app.seedChat());
      chatId = made.state.id;
    }
    await io(
      tester,
      () => app.container.read(cephalonSeatProvider.notifier).open(chatId),
    );
    await app.pump(
      tester,
      Consumer(
        builder: (_, ref, _) => switch (ref.watch(cephalonSeatProvider)) {
          final seated? => CephalonBar(seated: seated),
          null => const Text("window restored"),
        },
      ),
      settle: false,
    );
    await tester.pump();
  }

  Finder field() => find.byType(TextField);
  bool fieldEnabled(WidgetTester tester) =>
      tester.widget<TextField>(field()).enabled ?? true;
  bool sendEnabled(WidgetTester tester) =>
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byIcon(Icons.send),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed !=
      null;

  testWidgets("Listen takes typing and Send away, Mute gives them back", (
    tester,
  ) async {
    await pumpBar(tester);
    await tester.enterText(field(), "open the mail");
    await tester.pump();
    expect(fieldEnabled(tester), isTrue);
    expect(sendEnabled(tester), isTrue);

    await tester.tap(find.byTooltip("Listen"));
    await tester.pump();
    expect(driver.microphone, isTrue);
    expect(fieldEnabled(tester), isFalse);
    expect(sendEnabled(tester), isFalse);

    await tester.tap(find.byTooltip("Mute"));
    await tester.pump();
    expect(driver.microphone, isFalse);
    expect(fieldEnabled(tester), isTrue);
  });

  testWidgets("Send tells the driver", (tester) async {
    await pumpBar(tester);
    await tester.enterText(field(), "open the mail");
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await settleIo(tester);

    expect(driver.told, ["open the mail"]);
  });

  testWidgets(
    "over an existing chat the bar is text-only with one microphone",
    (tester) async {
      await pumpBar(tester, existingChat: true);
      expect(find.byIcon(Icons.add), findsNothing);
      expect(find.byIcon(Icons.mic_none), findsOneWidget);

      await tester.enterText(field(), "open the mail");
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await settleIo(tester);

      expect(driver.told, ["open the mail"]);
      expect(seated()?.state.chatId, isNotNull);
    },
  );

  for (final (label, allowed) in [("Allow", true), ("Deny", false)]) {
    testWidgets("an action waits on $label", (tester) async {
      await pumpBar(tester);
      bool? answer;
      driver
          .approve(const CephalonRequest("click 10,20", realPointer: false))
          .then((a) => answer = a);
      await tester.pump();

      expect(find.text("Cephalon wants to act"), findsOneWidget);
      expect(find.text("click 10,20"), findsOneWidget);
      expect(find.textContaining("takes over your own mouse"), findsNothing);

      await tester.tap(find.text(label));
      await tester.pump();
      expect(answer, allowed);
      expect(find.text("Cephalon wants to act"), findsNothing);
    });
  }

  testWidgets("taking the real pointer says so", (tester) async {
    await pumpBar(tester);
    driver.approve(const CephalonRequest("click 10,20", realPointer: true));
    await tester.pump();

    expect(find.textContaining("takes over your own mouse"), findsOneWidget);
  });

  testWidgets("Stop ends the session and restores the window", (tester) async {
    await pumpBar(tester);
    expect(window.inBar, isTrue);

    await tester.tap(find.byTooltip("Stop"));
    await settleIo(tester);

    expect(seated(), isNull);
    expect(find.text("window restored"), findsOneWidget);
    expect(window.inBar, isFalse);
    expect(hotkey.registered, isNull);
    expect(driver.closed, isTrue);
  });
}
