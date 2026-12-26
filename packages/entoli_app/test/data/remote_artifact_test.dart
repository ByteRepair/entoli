import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:entoli_app/core/platform/artifact_server.dart";
import "package:entoli_app/core/platform/remote_artifact.dart";
import "package:entoli_app/data/sync/artifact_bytes.dart";
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/config.dart";
import "package:archive/archive.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  Uint8List zipOf(Map<String, List<int>> files) {
    final archive = Archive();
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      archive.add(ArchiveFile.bytes(name, Uint8List.fromList(bytes)));
    }
    return ZipEncoder().encodeBytes(archive, autoClose: true);
  }

  test("entries land under the temp root, subdirectories included", () async {
    final dir = await unzipRemoteArtifact(
      zipOf({
        "index.html": utf8.encode("<p>hi</p>"),
        "assets/style.css": utf8.encode("body{}"),
      }),
    );
    addTearDown(() => Directory(dir).delete(recursive: true));

    expect(File("$dir/index.html").readAsStringSync(), "<p>hi</p>");
    expect(File("$dir/assets/style.css").readAsStringSync(), "body{}");
  });

  test("a member naming somewhere else is flattened inside", () async {
    final dir = await unzipRemoteArtifact(
      zipOf({"../escape.html": utf8.encode("no")}),
    );
    addTearDown(() => Directory(dir).delete(recursive: true));

    // The sanitiser keeps the segment it can, so the file writes inside the
    // temp root.
    expect(File("$dir/escape.html").existsSync(), isTrue);
    expect(File("$dir/../escape.html").existsSync(), isFalse);
  });

  /// The lifecycle [RemoteArtifacts] adds over the bare unzip.
  group("RemoteArtifacts", () {
    late _Hub hub;
    late RemoteArtifacts remote;

    setUp(() {
      hub = _Hub();
      remote = RemoteArtifacts(hub);
      addTearDown(remote.dispose);
    });

    test("answers null where the artifact is not there", () async {
      expect(await remote.fetch("c1", "gone", entryFile: "index.html"), isNull);

      hub.artifacts["c1/a1"] = zipOf({"other.html": utf8.encode("<p>")});
      final dir = await remote.fetch("c1", "a1", entryFile: "index.html");

      expect(dir, isNull);
    });

    test(
      "a re-fetch replaces the directory and takes the old one down",
      () async {
        hub.artifacts["c1/a1"] = zipOf({
          "index.html": utf8.encode("<p>v1</p>"),
        });
        final first = await remote.fetch("c1", "a1", entryFile: "index.html");

        hub.artifacts["c1/a1"] = zipOf({
          "index.html": utf8.encode("<p>v2</p>"),
        });
        final second = await remote.fetch("c1", "a1", entryFile: "index.html");
        expect(second, isNot(first));
        expect(File("$second/index.html").readAsStringSync(), "<p>v2</p>");

        // The delete is fire-and-forget.
        await waitFor(
          () => !Directory(first!).existsSync(),
          what: "the old one's delete",
        );
      },
    );

    test("a failed re-fetch leaves the staged directory standing", () async {
      hub.artifacts["c1/a1"] = zipOf({"index.html": utf8.encode("<p>v1</p>")});
      final first = await remote.fetch("c1", "a1", entryFile: "index.html");

      hub.artifacts["c1/a1"] = zipOf({"other.html": utf8.encode("<p>")});
      final second = await remote.fetch("c1", "a1", entryFile: "index.html");
      expect(second, isNull);

      expect(Directory(first!).existsSync(), isTrue);
    });

    test("dispose removes the staged directory", () async {
      hub.artifacts["c1/a1"] = zipOf({"index.html": utf8.encode("<p>hi</p>")});
      final dir = await remote.fetch("c1", "a1", entryFile: "index.html");

      await remote.dispose();

      expect(Directory(dir!).existsSync(), isFalse);
    });
  });

  group("MirroredArtifacts", () {
    const chatId = "c1";
    const artifactId = "a1";
    final key = ArtifactRevisions.key(chatId: chatId, artifactId: artifactId);

    late AppConfig config;
    late ArtifactRevisions revisions;
    late ArtifactServer server;
    late _Hub hub;
    late StreamController<RepublishedArtifact> republished;
    late MirroredArtifacts artifacts;

    setUp(() async {
      config = tempConfig();
      revisions = ArtifactRevisions();
      server = await ArtifactServer.start(config: config, revisions: revisions);
      hub = _Hub();
      republished = StreamController<RepublishedArtifact>.broadcast();
      artifacts = MirroredArtifacts(
        server,
        hub,
        republished: republished.stream,
      );
      addTearDown(() async {
        await artifacts.dispose();
        await republished.close();
        await server.stop();
      });
    });

    Future<void> open(String html) async {
      hub.artifacts["$chatId/$artifactId"] = zipOf({
        "index.html": utf8.encode(html),
      });
      final dir = await artifacts.open(
        chatId: chatId,
        artifactId: artifactId,
        entryFile: "index.html",
      );
      expect(dir, isNotNull);
    }

    String served() {
      final dir = server.mountOf(chatId: chatId, artifactId: artifactId)!.dir;
      return File("$dir/index.html").readAsStringSync();
    }

    test(
      "a republish of a mounted artifact refetches, remounts and bumps",
      () async {
        await open("<p>v1</p>");
        final before = revisions.versionOf(key);

        hub.artifacts["$chatId/$artifactId"] = zipOf({
          "index.html": utf8.encode("<p>v2</p>"),
        });
        republished.add((chatId: chatId, artifactId: artifactId));

        await waitFor(
          () => revisions.versionOf(key) != before,
          what: "the refreshed revision",
        );
        expect(served(), "<p>v2</p>");
      },
    );

    test(
      "an announcement for an artifact that is not mounted fetches nothing",
      () async {
        hub.artifacts["$chatId/unopened"] = zipOf({
          "index.html": utf8.encode("<p>x</p>"),
        });
        await artifacts.refresh(chatId, "unopened");
        expect(hub.calls, 0);
      },
    );

    test(
      "a failed refetch leaves the mount and revision as they were",
      () async {
        await open("<p>v1</p>");
        final before = revisions.versionOf(key);

        hub.artifacts["$chatId/$artifactId"] = zipOf({
          "other.html": utf8.encode("<p>no entry</p>"),
        });
        await artifacts.refresh(chatId, artifactId);

        expect(revisions.versionOf(key), before);
        expect(served(), "<p>v1</p>");
      },
    );

    test("rapid republishes coalesce and settle on the newest zip", () async {
      await open("<p>v1</p>");
      final first = Completer<Uint8List?>();
      final second = Completer<Uint8List?>();
      var refreshCalls = 0;
      hub.onFetch = (_, _) => (++refreshCalls == 1 ? first : second).future;

      republished.add((chatId: chatId, artifactId: artifactId));
      republished.add((chatId: chatId, artifactId: artifactId));
      await pumpEventQueue();
      expect(refreshCalls, 1);

      first.complete(zipOf({"index.html": utf8.encode("<p>v2</p>")}));
      await waitFor(() => refreshCalls == 2, what: "the follow-up fetch");
      second.complete(zipOf({"index.html": utf8.encode("<p>v3</p>")}));
      await waitFor(
        () => served() == "<p>v3</p>",
        what: "the newest zip mounted",
      );
    });

    test(
      "a republish during an open refreshes after the open mounts",
      () async {
        final first = Completer<Uint8List?>();
        final second = Completer<Uint8List?>();
        var calls = 0;
        hub.onFetch = (_, _) => (++calls == 1 ? first : second).future;

        final opening = artifacts.open(
          chatId: chatId,
          artifactId: artifactId,
          entryFile: "index.html",
        );
        await pumpEventQueue();
        expect(calls, 1);
        republished.add((chatId: chatId, artifactId: artifactId));
        await pumpEventQueue();

        first.complete(zipOf({"index.html": utf8.encode("<p>v1</p>")}));
        expect(await opening, isNotNull);
        await waitFor(() => calls == 2, what: "the refresh fetch");
        second.complete(zipOf({"index.html": utf8.encode("<p>v2</p>")}));
        await waitFor(
          () => served() == "<p>v2</p>",
          what: "the republished zip mounted",
        );
      },
    );
  });
}

/// What [RemoteArtifacts] asks its hub for, as a map a test writes into.
class _Hub implements ArtifactBytes {
  final artifacts = <String, Uint8List>{};
  int calls = 0;
  Future<Uint8List?> Function(String chatId, String artifactId)? onFetch;

  @override
  Future<Uint8List?> artifactBytes(String chatId, String artifactId) {
    calls++;
    return onFetch?.call(chatId, artifactId) ??
        Future.value(artifacts["$chatId/$artifactId"]);
  }
}
