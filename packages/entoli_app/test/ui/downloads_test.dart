import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/installable.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/downloads/model_downloads.dart";
import "package:entoli_app/app/downloads/rootfs_downloads.dart";

import "../harness.dart";

/// The first entry in each catalog, named once so the assertions below read as
/// being about a download rather than about which model it is.
final tiny = tinyAsrPacks.first;
final aVoice = speechModels.first;

/// What both catalogs get from `Downloads`, asserted through each of them.
void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  DownloadNotice? lastNotice() => app.work.downloads.last;
  Installable voice(VoiceModel model) =>
      InstallableVoiceModel(model, app.voiceModels);

  group("the notification", () {
    testWidgets("names the one thing being fetched", (tester) async {
      app = TestApp.create();
      app.voiceModels.installing = Completer<void>();
      await app.pump(tester, const SizedBox());

      app.container.read(modelDownloadsProvider.notifier).install(voice(tiny));
      await settleIo(tester);

      expect(lastNotice()?.label, tiny.name);
      expect(lastNotice()?.total, tiny.bytes + tinyAsrLid.bytes);

      // Where there are several, the count is in the catalog's own words,
      // and the total is the pair of them.
      final downloads = app.container.read(modelDownloadsProvider.notifier);
      downloads.install(voice(aVoice));
      await settleIo(tester);

      expect(lastNotice()?.label, "2 models");
      expect(lastNotice()?.total, tiny.bytes + tinyAsrLid.bytes + aVoice.bytes);
    });

    testWidgets("the shared tinylid is fetched once, with the first pack", (
      tester,
    ) async {
      app = TestApp.create();
      await app.pump(tester, const SizedBox());
      final downloads = app.container.read(modelDownloadsProvider.notifier);
      final lid = tinyAsrLid.bytes;
      expect(downloads.begin(voice(tiny))!.bytes, tiny.bytes + lid);

      downloads.install(voice(tiny));
      await settleIo(tester);
      expect(
        app.container.read(installedVoiceModelsProvider),
        contains(tinyAsrModelId),
      );

      // The lid is on disk now: the next pack counts only itself.
      final second = tinyAsrPacks[1];
      expect(downloads.begin(voice(second))!.bytes, second.bytes);
    });

    testWidgets("says systems rather than models for the other catalog", (
      tester,
    ) async {
      app = TestApp.create(linuxHost: const ProotLinux("arm64-v8a"));
      app.rootfs.installing = Completer<void>();
      await app.pump(tester, const SizedBox());

      app.container.read(rootfsDownloadsProvider.notifier).install(alpine);
      await settleIo(tester);

      expect(lastNotice()?.label, alpine.name);
    });

    testWidgets(
      "is taken away when the last one finishes, and by its own Stop",
      (tester) async {
        // Nothing held: the download settles at once and the notice is gone.
        app = TestApp.create();
        await app.pump(tester, const SizedBox());

        app.container
            .read(modelDownloadsProvider.notifier)
            .install(voice(tiny));
        await settleIo(tester);

        expect(lastNotice(), isNull);

        // Held, then stopped from the notification: the button asks rather than
        // acts — whoever owns the work stops it, and that is what takes the
        // notification away.
        app = TestApp.create();
        app.voiceModels.installing = Completer<void>();
        await app.pump(tester, const SizedBox());
        app.container
            .read(modelDownloadsProvider.notifier)
            .install(voice(tiny));
        await settleIo(tester);

        app.work.stop(BackgroundJob.download);
        await settleIo(tester);

        expect(lastNotice(), isNull);
        expect(app.container.read(modelDownloadsProvider).active, isEmpty);
      },
    );
  });

  testWidgets("a run of events that would say the same thing is told to the "
      "platform once", (tester) async {
    app = TestApp.create();
    app.voiceModels
      ..repeats = 40
      ..installing = Completer<void>();
    await app.pump(tester, const SizedBox());

    app.container.read(modelDownloadsProvider.notifier).install(voice(tiny));
    await settleIo(tester);

    // Forty events, one notification: a channel call and five binder calls per
    // megabyte is what this rule exists to avoid.
    expect(app.work.downloads, hasLength(1));
    expect(app.container.read(modelDownloadsProvider).active, hasLength(1));
  });

  testWidgets(
    "a download this device has nothing to fetch for starts nothing",
    (tester) async {
      app = TestApp.create(linuxHost: const ProotLinux("riscv64"));
      await app.pump(tester, const SizedBox());

      app.container.read(rootfsDownloadsProvider.notifier).install(alpine);
      await settleIo(tester);

      expect(app.container.read(rootfsDownloadsProvider).active, isEmpty);
      expect(app.container.read(installedRootfsProvider), isEmpty);
      expect(app.work.downloads, isEmpty);
    },
  );

  testWidgets("a failure is remembered against the row, and cleared when it is "
      "tried again", (tester) async {
    app = TestApp.create();
    app.voiceModels.failWith = "the server said no";
    await app.pump(tester, const SizedBox());

    app.container.read(modelDownloadsProvider.notifier).install(voice(tiny));
    await settleIo(tester);
    expect(
      app.container.read(modelDownloadsProvider).failures[tiny.id],
      contains("the server said no"),
    );

    app.voiceModels.failWith = null;
    app.container.read(modelDownloadsProvider.notifier).install(voice(tiny));
    await settleIo(tester);

    expect(app.container.read(modelDownloadsProvider).failures, isEmpty);
    expect(app.container.read(installedVoiceModelsProvider), contains(tiny.id));
  });
}
