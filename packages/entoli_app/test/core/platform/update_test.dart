import "dart:async";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:entoli_app/core/platform/update.dart";
import "package:entoli_core/model/app_update.dart";

import "../../data/fake_network.dart";

/// The macOS halves want hdiutil and ditto, so they run where those do;
/// everything else runs wherever dart:io does.
void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync("entoli-update"));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// The release the page answers with: the redirect's tag, and past it the
  /// asset under that tag.
  FakeNetwork release(String tag, String asset, List<int> body) => FakeNetwork(
    {
      "/$updateRepo/releases/latest": const [<int>[]],
      "/$updateRepo/releases/download/$tag/$asset": [body],
    },
    headers: {"location": "https://github.com/$updateRepo/releases/tag/$tag"},
  );

  DesktopUpdater linuxUpdater(
    String image,
    FakeNetwork network, {
    bool? debug = false,
  }) => DesktopUpdater(
    flavour: UpdateFlavour.linux,
    cacheDir: tmp.path,
    appImage: image,
    // A test run is a debug build to kDebugMode; the check is what is
    // under test, so by default it runs anyway.
    debug: debug,
    httpClient: network,
  );

  group("the check", () {
    test(
      "puts a newer, executable AppImage over the file the build runs from",
      () async {
        final image = File("${tmp.path}/entoli-x86_64.AppImage")
          ..writeAsStringSync("old");
        final network = release("v1.3.0", appImageAsset, "new".codeUnits);

        await linuxUpdater(
          image.path,
          network,
        ).check(version: "1.2.3", enabled: true);

        expect(image.readAsStringSync(), "new");
        expect(network.asked, 2, reason: "the redirect and the download");
        expect(
          image.statSync().mode & 0x40 != 0,
          isTrue,
          reason: "chmod ran before the rename",
        );
        expect(
          tmp.listSync().where((e) => e.path.contains(".entoli-")),
          isEmpty,
          reason: "the staged file was renamed in, not copied",
        );
      },
      skip: Platform.isWindows ? "POSIX only" : null,
    );

    test("reports the download and its completion", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      final network = release("v1.3.0", appImageAsset, "new".codeUnits);
      final seen = <UpdateStatus>[];

      await linuxUpdater(
        image.path,
        network,
      ).check(version: "1.2.3", enabled: true, onStatus: seen.add);

      expect(
        seen.first,
        const UpdateStatus(UpdateStage.downloading, progress: 0),
      );
      expect(
        seen.last,
        const UpdateStatus(UpdateStage.done, progress: 1, received: 3),
        reason: "the bytes downloaded ride along for the label beside the bar",
      );
    });

    test("a check asked for by hand answers what came of it", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      final network = release("v1.3.0", appImageAsset, "new".codeUnits);
      expect(
        await linuxUpdater(image.path, network).checkNow(version: "1.2.3"),
        UpdateOutcome.updated,
      );
      expect(
        await linuxUpdater(
          image.path,
          release("v1.3.0", appImageAsset, "new".codeUnits),
        ).checkNow(version: "9.9.9"),
        UpdateOutcome.upToDate,
      );
      expect(
        await linuxUpdater(
          image.path,
          FakeNetwork(
            {},
            missingAs404: true,
            headers: {
              "location": "https://github.com/$updateRepo/releases/tag/v1.3.0",
            },
          ),
        ).checkNow(version: "1.2.3"),
        UpdateOutcome.failed,
        reason: "the asset is missing from the fake network",
      );
      expect(
        await linuxUpdater(
          image.path,
          release("v1.3.0", appImageAsset, "new".codeUnits),
          debug: null,
        ).checkNow(version: "1.2.3"),
        UpdateOutcome.unavailable,
        reason: "a debug build checks nothing",
      );
    });

    test("a check asked for while one runs joins it", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      final network = FakeNetwork(
        {
          "/$updateRepo/releases/latest": const [<int>[]],
          "/$updateRepo/releases/download/v1.3.0/$appImageAsset": [
            [1, 2],
            [3],
          ],
        },
        headers: {
          "location": "https://github.com/$updateRepo/releases/tag/v1.3.0",
        },
      )..hold = Completer<void>();
      final updater = linuxUpdater(image.path, network);

      final first = updater.checkNow(version: "1.2.3");
      final second = updater.checkNow(version: "1.2.3");
      network.hold!.complete();

      expect(await first, UpdateOutcome.updated);
      expect(await second, UpdateOutcome.updated);
      expect(
        network.asked,
        2,
        reason: "one redirect and one download between the two of them",
      );
      expect(image.readAsBytesSync(), [1, 2, 3]);
    });

    test("reports a failed update", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      final network = FakeNetwork(
        {},
        missingAs404: true,
        headers: {
          "location": "https://github.com/$updateRepo/releases/tag/v1.3.0",
        },
      );
      final seen = <UpdateStatus>[];

      await linuxUpdater(
        image.path,
        network,
      ).check(version: "1.2.3", enabled: true, onStatus: seen.add);

      expect(seen, contains(const UpdateStatus(UpdateStage.failed)));
    });

    test("stops at the redirect when the tag is not newer", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      for (final running in ["2.0.0", "1.3.0"]) {
        final network = release("v1.3.0", appImageAsset, "new".codeUnits);

        await linuxUpdater(
          image.path,
          network,
        ).check(version: running, enabled: true);

        expect(network.asked, 1, reason: "the redirect, and not the asset");
      }
      expect(image.readAsStringSync(), "old");
    });

    test(
      "off, an unknown version, or a debug run asks nothing at all",
      () async {
        final network = release("v1.3.0", appImageAsset, "new".codeUnits);
        final image = "${tmp.path}/entoli-x86_64.AppImage";

        await linuxUpdater(
          image,
          network,
        ).check(version: "1.2.3", enabled: false);
        await linuxUpdater(image, network).check(version: null, enabled: true);
        await DesktopUpdater(
          flavour: UpdateFlavour.linux,
          cacheDir: tmp.path,
          appImage: image,
          debug: true,
          httpClient: network,
        ).check(version: "1.2.3", enabled: true);

        expect(network.asked, 0);
      },
    );

    test("a missing asset is a change of nothing", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      // The redirect stands and nothing is at the download path — the way a
      // release that carries one asset fewer answers.
      final network = FakeNetwork(
        {},
        missingAs404: true,
        headers: {
          "location": "https://github.com/$updateRepo/releases/tag/v1.3.0",
        },
      );

      await linuxUpdater(
        image.path,
        network,
      ).check(version: "1.2.3", enabled: true);

      expect(image.readAsStringSync(), "old");
    });

    test("a network that is not there takes nothing down", () async {
      final image = File("${tmp.path}/entoli-x86_64.AppImage")
        ..writeAsStringSync("old");
      // With none, the release page itself refuses, which is what a dead dial
      // fails at.
      final network = FakeNetwork({});

      await linuxUpdater(
        image.path,
        network,
      ).check(version: "1.2.3", enabled: true);

      expect(image.readAsStringSync(), "old");
    });

    test(
      "a body that arrives short of its declared length is refused",
      () async {
        final image = File("${tmp.path}/entoli-x86_64.AppImage")
          ..writeAsStringSync("old");
        // Three of the four bytes the response declares, and no error — the
        // eof a broken CDN hands over, which reads as a whole file.
        await DesktopUpdater(
          flavour: UpdateFlavour.linux,
          cacheDir: tmp.path,
          appImage: image.path,
          debug: false,
          httpClient: _ShortBody("fresh".codeUnits.sublist(0, 3), 4),
        ).check(version: "1.2.3", enabled: true);

        expect(
          image.readAsStringSync(),
          "old",
          reason: "a partial build is never put in place",
        );
        expect(
          tmp.listSync().where((e) => e.path.contains(".entoli-")),
          isEmpty,
          reason: "the partial download goes with the refusal",
        );
      },
    );
  });

  group("Windows", () {
    test("arms the exit-armed installer and keeps the download", () async {
      final network = release("v1.3.0", msiAsset, "installer".codeUnits);
      final scripts = <String>[];
      final updater = DesktopUpdater(
        flavour: UpdateFlavour.windows,
        cacheDir: tmp.path,
        httpClient: network,
        installedExe: r"C:\Program Files\Entoli\entoli.exe",
        spawn: (script) async => scripts.add(script),
        debug: false,
      );

      await updater.check(version: "1.2.3", enabled: true);

      final msi = File("${tmp.path}/updates/$pid-$msiAsset");
      expect(
        msi.readAsBytesSync(),
        "installer".codeUnits,
        reason: "the waiter installs this once the process is gone",
      );
      expect(scripts, hasLength(1));
      expect(scripts.single, contains("Wait-Process -Id"));
      expect(
        scripts.single,
        contains("-Verb RunAs"),
        reason: "silent mode suppresses the elevation prompt; RunAs asks",
      );
      expect(scripts.single, contains("'/qn'"));
      expect(scripts.single, contains("'\"${msi.path}\"'"));
    });

    test(
      "the waiter waits for the app and installs the quoted path silently",
      () {
        final script = windowsUpdateCommand(
          4242,
          r"C:\Users\a b\entoli.msi",
          r"C:\Users\a b\msi.log",
        );
        expect(script, startsWith("Wait-Process -Id 4242 "));
        expect(
          script,
          contains("-Verb RunAs"),
          reason:
              "the per-machine install cannot elevate itself; RunAs "
              "is the prompt the user answers at quit",
        );
        expect(script, contains("'/i'"));
        expect(script, contains("'/qn'"));
        expect(script, contains("'/norestart'"));
        // Start-Process joins -ArgumentList with bare spaces, so the double
        // quotes msiexec needs ride inside each PowerShell string.
        expect(
          script,
          contains(r"""'"C:\Users\a b\entoli.msi"'"""),
          reason: "an unquoted path with a space is two arguments",
        );
        expect(script, endsWith(r"""'/l*v', '"C:\Users\a b\msi.log"'"""));
        expect(
          windowsUpdateCommand(1, r"C:\Users\a'b\entoli.msi", "x"),
          contains(r"""'"C:\Users\a''b\entoli.msi"'"""),
        );
      },
    );

    test("only the installed folder's exe is an installed app", () {
      const env = {"ProgramFiles": r"C:\Program Files"};
      expect(
        installedWindowsExe(r"c:\program files\ENTOLI\entoli.exe", env),
        isNotNull,
      );
      expect(
        installedWindowsExe(
          r"C:\src\entoli\build\windows\x64\runner\"
          r"Release\entoli.exe",
          env,
        ),
        isNull,
      );
      expect(
        installedWindowsExe(r"C:\Program Files\Other\entoli.exe", env),
        isNull,
      );
      expect(
        installedWindowsExe(r"C:\Program Files\Entoli\entoli.exe", {}),
        isNull,
      );
    });

    test(
      "a build that is not the installed one asks nothing",
      () async {
        final network = release("v1.3.0", msiAsset, "installer".codeUnits);
        await DesktopUpdater(
          flavour: UpdateFlavour.windows,
          cacheDir: tmp.path,
          httpClient: network,
          spawn: (_) async => fail("armed a non-installed build"),
          debug: false,
        ).check(version: "1.2.3", enabled: true);
        expect(network.asked, 0);
      },
      skip: Platform.isWindows ? "the runner may be under Program Files" : null,
    );
  });

  group("macOS", () {
    /// A bundle at [name] with the engine whose contents tell old from new —
    /// the two files the swap's own check looks at.
    void bundle(String at, String name, String engine) {
      final macos = Directory("$at/$name/Contents/MacOS")
        ..createSync(recursive: true);
      File("${macos.path}/entoli").writeAsStringSync(engine);
      File("${macos.parent.path}/Info.plist").writeAsStringSync("<plist/>");
    }

    /// The volume the release ships: the staged tree, and the image made of
    /// it the way `make-dmg.sh` makes the release's.
    File package(String tree) {
      final dmg = File("${tmp.path}/release.dmg");
      final run = Process.runSync("hdiutil", [
        "create",
        "-ov",
        "-volname",
        "Entoli",
        "-srcfolder",
        tree,
        "-format",
        "UDZO",
        dmg.path,
      ]);
      expect(run.exitCode, 0, reason: run.stderr.toString());
      return dmg;
    }

    // Real images, made and mounted by a daemon the whole machine shares.
    const imaging = Timeout.factor(4);

    DesktopUpdater appUpdater(FakeNetwork network) => DesktopUpdater(
      flavour: UpdateFlavour.macos,
      cacheDir: "${tmp.path}/cache",
      bundle: "${tmp.path}/Applications/Entoli.app",
      httpClient: network,
      debug: false,
    );

    test(
      "a newer release swaps the bundle under the running one",
      timeout: imaging,
      () async {
        // The staged tree is the volume's root: what the image mounts as.
        final tree = Directory("${tmp.path}/volume/")..createSync();
        bundle(tree.path, "Entoli.app", "new-engine");
        final dmg = package(tree.path);
        bundle("${tmp.path}/Applications", "Entoli.app", "old-engine");
        final applications = Directory("${tmp.path}/Applications");

        await appUpdater(
          release("v1.3.0", dmgAsset, dmg.readAsBytesSync()),
        ).check(version: "1.2.3", enabled: true);

        expect(
          File(
            "${applications.path}/Entoli.app/Contents/MacOS/entoli",
          ).readAsStringSync(),
          "new-engine",
        );
        expect(
          File("${tmp.path}/cache/updates/$pid-$dmgAsset").existsSync(),
          isFalse,
          reason: "put in place is not keep a copy",
        );
        expect(
          Directory("${tmp.path}/cache/updates/mount-$pid").existsSync(),
          isFalse,
        );
        expect(
          applications.listSync().where(
            (e) => e.path.contains(".entoli-update"),
          ),
          isEmpty,
        );
        // The old build waits under `.entoli-old-` for the sweep a day out:
        // this process may still read from the bundle it just left.
        expect(
          File(
            "${applications.path}/.entoli-old-$pid/"
            "Entoli.app/Contents/MacOS/entoli",
          ).readAsStringSync(),
          "old-engine",
        );
      },
    );

    test(
      "refuses a download that is not an app, and keeps the old one",
      timeout: imaging,
      () async {
        // The staged tree has the bundle's shape and nothing in the engine
        // directory, which is the whole of what "the app came over whole"
        // means to a check.
        final tree = Directory("${tmp.path}/volume/")..createSync();
        final noEngine = Directory("${tree.path}/Entoli.app/Contents")
          ..createSync(recursive: true);
        File("${noEngine.path}/Info.plist").writeAsStringSync("<plist/>");
        final dmg = package(tree.path);
        bundle("${tmp.path}/Applications", "Entoli.app", "old-engine");
        final applications = Directory("${tmp.path}/Applications");

        await appUpdater(
          release("v1.3.0", dmgAsset, dmg.readAsBytesSync()),
        ).check(version: "1.2.3", enabled: true);

        expect(
          File(
            "${applications.path}/Entoli.app/Contents/MacOS/entoli",
          ).readAsStringSync(),
          "old-engine",
        );
        expect(
          applications.listSync().where((e) => e.path.contains(".entoli-")),
          isEmpty,
          reason: "the check takes its staging back",
        );
        expect(
          File("${tmp.path}/cache/updates/$pid-$dmgAsset").existsSync(),
          isFalse,
          reason: "the refused download goes with the refusal",
        );
      },
    );

    test(
      "refuses a release image that holds two apps",
      timeout: imaging,
      () async {
        final tree = Directory("${tmp.path}/volume/")..createSync();
        bundle(tree.path, "Entoli.app", "new-engine");
        bundle(tree.path, "Second.app", "other-engine");
        final dmg = package(tree.path);
        bundle("${tmp.path}/Applications", "Entoli.app", "old-engine");
        final applications = Directory("${tmp.path}/Applications");

        await appUpdater(
          release("v1.3.0", dmgAsset, dmg.readAsBytesSync()),
        ).check(version: "1.2.3", enabled: true);

        expect(
          File(
            "${applications.path}/Entoli.app/Contents/MacOS/entoli",
          ).readAsStringSync(),
          "old-engine",
        );
        expect(
          File("${tmp.path}/cache/updates/$pid-$dmgAsset").existsSync(),
          isFalse,
          reason: "the refused download goes with the refusal",
        );
      },
    );
  }, skip: !Platform.isMacOS ? "hdiutil and ditto" : null);
}

/// The release page for the one case FakeNetwork cannot play: a body that
/// ends cleanly short of the length its response declared, which is what a
/// broken CDN hands a download that "succeeds".
class _ShortBody extends http.BaseClient {
  _ShortBody(this.body, this.declared);

  final List<int> body;
  final int? declared;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith("releases/latest")) {
      return http.StreamedResponse(
        Stream.empty(),
        302,
        headers: {
          "location": "https://github.com/$updateRepo/releases/tag/v1.3.0",
        },
        request: request,
      );
    }
    return http.StreamedResponse(
      Stream.value(body),
      200,
      contentLength: declared,
      request: request,
    );
  }
}
