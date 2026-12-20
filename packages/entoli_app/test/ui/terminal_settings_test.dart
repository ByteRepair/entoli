import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_shell/local_shell.dart";
import "package:entoli_core/model/confinement.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/settings/scope.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_app/ui/settings/terminal_settings.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart";
import "package:entoli_core/model/rootfs.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  // What the picker names each environment, and what it reads with none
  // picked: a phone has no shell of its own to offer in its place. Whether
  // one enforces the sandbox is the status card's alone; the tests' host
  // enforces nothing unless told.
  const none = "None";
  const host = "Host";
  const alpine = "Alpine Linux";

  tearDown(() => app.dispose());

  Future<void> pumpTerminal(WidgetTester tester) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.terminal);
  }

  testWidgets("a platform with no shell says so, and offers nothing to "
      "download", (tester) async {
    app = TestApp.create();
    await pumpTerminal(tester);

    expect(find.textContaining("no terminal"), findsOneWidget);
    expect(find.text("Alpine Linux 3.24.1"), findsNothing);
    expect(find.text("Commands run on"), findsNothing);
    expect(find.textContaining("tool/android/build.sh"), findsNothing);
  });

  testWidgets("a phone whose build has no proot in it blames the build, not "
      "the device", (tester) async {
    app = TestApp.create(linuxHost: const MissingProotLinux("arm64-v8a"));
    await pumpTerminal(tester);

    expect(find.textContaining("no proot in it for arm64-v8a"), findsOneWidget);
    expect(
      find.textContaining("tool/android/build.sh arm64-v8a"),
      findsOneWidget,
    );
    // No shell of its own offered in the Linux's place, even here.
    expect(find.text(host), findsNothing);
    expect(find.textContaining("What driver to use"), findsOneWidget);
    expect(find.text("Alpine Linux 3.24.1"), findsNothing);
  });

  testWidgets("a build that cannot read the device's ABI says that, with no "
      "blank in the build command", (tester) async {
    app = TestApp.create(linuxHost: const MissingProotLinux(null));
    await pumpTerminal(tester);

    expect(
      find.textContaining("could not read the device's ABI"),
      findsOneWidget,
    );
    expect(find.textContaining("tool/android/build.sh"), findsNothing);
  });

  testWidgets("where it can run one, the catalog is offered with its size", (
    tester,
  ) async {
    app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
    await pumpTerminal(tester);

    expect(find.text("Alpine Linux 3.24.1"), findsOneWidget);
    expect(find.textContaining("aarch64"), findsOneWidget);
    expect(find.byTooltip("Download"), findsOneWidget);
    expect(find.byTooltip("Delete"), findsNothing);
    expect(find.textContaining("tool/android/build.sh"), findsNothing);

    // Nothing installed yet, so nothing to pick, and no shell of the
    // device's own offered in its place.
    expect(find.text("Commands run on"), findsOneWidget);
    expect(find.text("Nothing downloaded yet."), findsOneWidget);
    expect(find.text("Host"), findsNothing);
    expect(find.text(alpine), findsNothing);
  });

  testWidgets("an architecture this build has no image for is said rather than "
      "offered", (tester) async {
    app = TestApp.create(linuxHost: const ProotLinux("riscv64"));
    await pumpTerminal(tester);

    expect(find.text("No build for this device"), findsOneWidget);
    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.download_outlined),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets("downloading one adds it to the picker and leaves it unpicked", (
    tester,
  ) async {
    app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
    await pumpTerminal(tester);

    await tester.tap(find.byTooltip("Download"));
    await settleUntil(
      tester,
      () => app.container.read(installedRootfsProvider).isNotEmpty,
      what: "the download",
    );

    expect(app.container.read(installedRootfsProvider), {"alpine"});
    expect(find.byTooltip("Delete"), findsOneWidget);
    // Installed is not the same as chosen: what commands run on is the user's
    // to say, and a download is not that.
    expect(app.container.read(appSettingsProvider).rootfsId, isNull);
    await tester.tap(find.text(none));
    await settleIo(tester);
    expect(find.text(alpine), findsWidgets);
  });

  testWidgets("picking one is what makes commands run inside it", (
    tester,
  ) async {
    app = TestApp.create(
      linuxHost: const ProotLinux("arm64-v8a"),
      linuxes: const {"alpine"},
    );
    await pumpTerminal(tester);

    await tester.tap(find.text(none));
    await settleIo(tester);
    await tester.tap(find.text(alpine).last);
    await settleUntil(
      tester,
      () => app.container.read(appSettingsProvider).rootfsId != null,
      what: "the pick",
    );

    expect(app.container.read(appSettingsProvider).rootfsId, "alpine");
  });

  testWidgets("deleting the one commands run in leaves none picked", (
    tester,
  ) async {
    app = TestApp.create(
      linuxHost: const ProotLinux("arm64-v8a"),
      linuxes: const {"alpine"},
    );
    await io(
      tester,
      () =>
          app.container.read(appSettingsProvider.notifier).setRootfs("alpine"),
    );
    await pumpTerminal(tester);

    await tester.tap(find.byTooltip("Delete"));
    await settleIo(tester);
    await tester.tap(find.text("Delete").last);
    // The rescan is the delete's last step, after the unpick's settings write.
    await settleUntil(
      tester,
      () => app.container.read(installedRootfsProvider).isEmpty,
      what: "the delete",
    );

    expect(app.rootfs.deleted, ["alpine"]);
    // Unpicked in the same breath: a setting naming a deleted rootfs would
    // reach proot with nothing to chroot into, mid-turn.
    expect(app.container.read(appSettingsProvider).rootfsId, isNull);
    expect(app.container.read(installedRootfsProvider), isEmpty);
  });

  testWidgets(
    "a download in flight shows what it is doing, and can be stopped",
    (tester) async {
      app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
      app.rootfs.installing = Completer<void>();
      await pumpTerminal(tester);

      await tester.tap(find.byTooltip("Download"));
      await settleIo(tester);

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byTooltip("Cancel"), findsOneWidget);

      await tester.tap(find.byTooltip("Cancel"));
      await settleIo(tester);

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(app.container.read(installedRootfsProvider), isEmpty);
    },
  );

  testWidgets("a desktop with a host shell and no proot shows the picker with "
      "only the host, and no catalog", (tester) async {
    app = TestApp.create(shell: LocalShell(environment: () => const {}));
    await pumpTerminal(tester);

    expect(find.text("Commands run on"), findsOneWidget);
    expect(find.text(host), findsOneWidget);
    expect(find.textContaining("What driver to use"), findsOneWidget);
    // No proot, so no catalog and no build-fault warning.
    expect(find.text("Alpine Linux 3.24.1"), findsNothing);
    expect(find.textContaining("tool/android/build.sh"), findsNothing);
    expect(find.byTooltip("Download"), findsNothing);
  });

  group("the sandbox status card", () {
    const unsupported =
        "This environment does not support sandboxing. Sandbox is not "
        "enforced.";
    const disabled =
        "This environment supports sandboxing, but it is disabled. "
        "Enable it in Settings > Terminal > Sandbox.";
    const enforced = "Sandboxing is enforced.";

    testWidgets("a host that implements no sandbox does not support one, and "
        "offers no switch for it", (tester) async {
      app = TestApp.create(shell: LocalShell(environment: () => const {}));
      await pumpTerminal(tester);

      expect(find.text(unsupported), findsOneWidget);
      expect(settingSwitch("Sandbox"), findsNothing);
      expect(find.text("Package and build caches"), findsNothing);
    });

    for (final confinement in [Confinement.landlock, Confinement.seatbelt]) {
      testWidgets("${confinement.name} on the host is enforced", (
        tester,
      ) async {
        app = TestApp.create(
          shell: LocalShell(environment: () => const {}),
          hostConfinement: confinement,
        );
        await pumpTerminal(tester);

        expect(find.text(enforced), findsOneWidget);
      });
    }

    testWidgets("a supporting host with the switch off says where to turn it "
        "on, and the switch does", (tester) async {
      app = TestApp.create(
        shell: LocalShell(environment: () => const {}),
        hostConfinement: Confinement.seatbelt,
      );
      await io(
        tester,
        () => app.container
            .read(projectSettingsProvider(null).notifier)
            .setProjectSandbox(false),
      );
      await pumpTerminal(tester);
      expect(find.text(disabled), findsOneWidget);

      await tester.tap(settingSwitch("Sandbox"));
      await settleIo(tester);

      expect(find.text(enforced), findsOneWidget);
    });

    testWidgets("a picked Linux is held by the phone, whatever the host can", (
      tester,
    ) async {
      app = TestApp.create(
        linuxHost: const ProotLinux("arm64-v8a"),
        linuxes: const {"alpine"},
        hostConfinement: Confinement.landlock,
      );
      await io(
        tester,
        () => app.container
            .read(appSettingsProvider.notifier)
            .setRootfs("alpine"),
      );
      await pumpTerminal(tester);

      expect(
        find.textContaining("The phone's own sandbox holds every command"),
        findsOneWidget,
      );
    });
  });

  group("the sandbox's grants", () {
    testWidgets("each is on by default and its switch turns it off", (
      tester,
    ) async {
      app = TestApp.create(
        shell: LocalShell(environment: () => const {}),
        hostConfinement: Confinement.landlock,
      );
      await pumpTerminal(tester);

      final caches = settingSwitch("Package and build caches");
      await scrollTo(tester, caches);
      expect(switchOn(tester, caches).value, isTrue);
      await tester.tap(caches);
      await settleIo(tester);

      expect(
        app.container
            .read(projectSettingsProvider(null))
            .doc
            .read(SettingKeys.sandboxCaches),
        isFalse,
      );
      expect(switchOn(tester, caches).value, isFalse);
    });

    /// The live reset on the switch row titled [title].
    Finder resetOf(String title) => find.descendant(
      of: settingSwitch(title),
      matching: find.byWidgetPredicate(
        (widget) => widget is ResetButton && widget.reset != null,
      ),
    );

    bool? heldCaches() => app.container
        .read(projectSettingsProvider(null))
        .doc
        .read(SettingKeys.sandboxCaches);

    testWidgets("one held at its default offers no reset: there is nothing "
        "to change", (tester) async {
      app = TestApp.create(
        shell: LocalShell(environment: () => const {}),
        hostConfinement: Confinement.landlock,
      );
      await io(
        tester,
        () => app.container.read(projectSettingsProvider(null).notifier).putAll(
          {SettingKeys.sandboxCaches: true},
        ),
      );
      await pumpTerminal(tester);

      expect(resetOf("Package and build caches"), findsNothing);
    });

    testWidgets("a reset says what it went back to, and Undo takes it back", (
      tester,
    ) async {
      app = TestApp.create(
        shell: LocalShell(environment: () => const {}),
        hostConfinement: Confinement.landlock,
      );
      await io(
        tester,
        () => app.container.read(projectSettingsProvider(null).notifier).putAll(
          {SettingKeys.sandboxCaches: false},
        ),
      );
      await pumpTerminal(tester);
      const caches = "Package and build caches";
      await scrollTo(tester, settingSwitch(caches));
      expect(find.byTooltip("Reset to the default (on)"), findsOneWidget);

      await tester.tap(resetOf(caches));
      await settleIo(tester);
      expect(heldCaches(), isNull);
      expect(resetOf(caches), findsNothing);
      expect(find.text("$caches is back to the default (on)."), findsOneWidget);

      await tester.tap(find.text("Undo"));
      await settleIo(tester);
      expect(heldCaches(), isFalse);
      expect(resetOf(caches), findsOneWidget);
    });

    testWidgets("one holding nothing offers no reset", (tester) async {
      app = TestApp.create(
        shell: LocalShell(environment: () => const {}),
        hostConfinement: Confinement.landlock,
      );
      await pumpTerminal(tester);

      expect(resetOf("Sandbox"), findsNothing);
    });

    testWidgets("a project's inherit the default project's until set", (
      tester,
    ) async {
      app = TestApp.create(
        shell: LocalShell(environment: () => const {}),
        hostConfinement: Confinement.landlock,
      );
      await io(tester, () async {
        await app.repo.createProject("work");
        await app.container
            .read(projectSettingsProvider(null).notifier)
            .setProjectSandbox(false);
      });
      await app.pump(
        tester,
        const Scaffold(
          body: SingleChildScrollView(
            child: SandboxSettings(at: ProjectAddress("work")),
          ),
        ),
      );
      await settleIo(tester);

      final sandbox = settingSwitch("Sandbox");
      expect(switchOn(tester, sandbox).value, isFalse);
      expect(resetOf("Sandbox"), findsNothing);
      await tester.tap(settingSwitch("Sandbox"));
      await settleIo(tester);
      expect(
        app.container.read(projectSettingsProvider("work")).sandbox,
        isTrue,
      );
      expect(
        find.byTooltip("Use the default project's setting (off)"),
        findsOneWidget,
      );
    });
  });
}
