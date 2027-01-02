import "dart:io";

import "package:entoli_app/core/platform/artifact_server.dart";
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/config.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

void main() {
  late Directory tmp;
  late AppConfig config;
  late ArtifactRevisions revisions;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("artifact-server-");
    config = AppConfig.forDirectory(const LocalFileSystem(), tmp.path);
    revisions = ArtifactRevisions();
    final dir = Directory(config.artifactDir("c1", "a1"))
      ..createSync(recursive: true);
    File(p.join(dir.path, "index.html")).writeAsStringSync("<p>hi</p>");
    Directory(p.join(dir.path, "css")).createSync();
    File(p.join(dir.path, "css", "style.css")).writeAsStringSync("body{}");
    File(p.join(tmp.path, "secret.txt")).writeAsStringSync("secret");
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(int, String, HttpHeaders)> get(Uri url) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(url);
      final res = await req.close();
      final body = await res.transform(const SystemEncoding().decoder).join();
      return (res.statusCode, body, res.headers);
    } finally {
      client.close(force: true);
    }
  }

  Future<ArtifactServer> start() =>
      ArtifactServer.start(config: config, revisions: revisions);

  test("serves an artifact by project, chat and artifact id", () async {
    final server = await start();
    addTearDown(server.stop);
    final url = Uri.parse(
      server.urlFor(chatId: "c1", artifactId: "a1", entryFile: "index.html"),
    );
    expect(url.toString(), startsWith("http://127.0.0.1:"));
    expect(url.path, "/default/c1/a1/index.html");

    final (status, body, headers) = await get(url);
    expect(status, 200);
    expect(body, contains("hi"));
    expect(body, contains("entoli-base-css"));
    expect(body, contains("entoli-live-reload"));
    expect(headers.value(HttpHeaders.cacheControlHeader), "no-store");
    expect(headers.contentType?.mimeType, "text/html");
  });

  test("serves an htm entry as HTML and injects the viewer", () async {
    final dir = Directory(config.artifactDir("c1", "htm"))
      ..createSync(recursive: true);
    File(p.join(dir.path, "report.HTM")).writeAsStringSync("<p>upper</p>");
    final server = await start();
    addTearDown(server.stop);
    final url = server.urlFor(
      chatId: "c1",
      artifactId: "htm",
      entryFile: "report.HTM",
    );
    final (status, body, headers) = await get(Uri.parse(url));
    expect(status, 200);
    expect(headers.contentType?.mimeType, "text/html");
    expect(body, contains("entoli-base-css"));
    expect(body, contains("entoli-live-reload"));
  });

  test("injects at serve time without altering the stored artifact", () async {
    final server = await start();
    addTearDown(server.stop);
    final url = server.urlFor(
      chatId: "c1",
      artifactId: "a1",
      entryFile: "index.html",
    );
    await get(Uri.parse(url));

    final stored = File(
      p.join(config.artifactDir("c1", "a1"), "index.html"),
    ).readAsStringSync();
    expect(stored, "<p>hi</p>");
  });

  test("serves a supporting file from the same artifact route", () async {
    final server = await start();
    addTearDown(server.stop);
    final url = Uri.parse(
      server.urlFor(chatId: "c1", artifactId: "a1", entryFile: "css/style.css"),
    );
    final (status, body, _) = await get(url);
    expect(status, 200);
    expect(body, "body{}");
  });

  test("unmount returns an artifact to its local directory", () async {
    final server = await start();
    addTearDown(server.stop);
    final staged = Directory(p.join(tmp.path, "staged"))..createSync();
    File(p.join(staged.path, "index.html")).writeAsStringSync("<p>staged</p>");
    server.mount(
      chatId: "c1",
      artifactId: "a1",
      dir: staged.path,
      entryFile: "index.html",
    );
    final url = Uri.parse(
      server.urlFor(chatId: "c1", artifactId: "a1", entryFile: "index.html"),
    );
    expect((await get(url)).$2, contains("staged"));

    server.unmount(chatId: "c1", artifactId: "a1");
    expect(server.mountOf(chatId: "c1", artifactId: "a1"), isNull);
    expect((await get(url)).$2, contains("<p>hi</p>"));
  });

  test("the version endpoint reflects a republish bump", () async {
    final server = await start();
    addTearDown(server.stop);
    final url = Uri.parse(
      server.urlFor(chatId: "c1", artifactId: "a1", entryFile: "index.html"),
    ).replace(queryParameters: {"__entoli_version": "1"});
    expect((await get(url)).$2, "0");

    revisions.bump(ArtifactRevisions.key(chatId: "c1", artifactId: "a1"));
    expect((await get(url)).$2, "1");
  });

  test("mount serves a staged directory and bumps its revision", () async {
    final server = await start();
    addTearDown(server.stop);
    final staged = Directory(p.join(tmp.path, "staged"))..createSync();
    File(p.join(staged.path, "remote.html")).writeAsStringSync("<p>remote</p>");
    server.mount(
      chatId: "c1",
      artifactId: "remote",
      dir: staged.path,
      entryFile: "remote.html",
    );
    final mounted = server.mountOf(chatId: "c1", artifactId: "remote");
    expect(mounted?.dir, staged.path);
    expect(mounted?.entryFile, "remote.html");

    final url = server.urlFor(
      chatId: "c1",
      artifactId: "remote",
      entryFile: "remote.html",
    );
    expect((await get(Uri.parse(url))).$2, contains("remote"));
    expect(
      revisions.versionOf(
        ArtifactRevisions.key(chatId: "c1", artifactId: "remote"),
      ),
      1,
    );
  });

  test("mounting under another project replaces the old mount", () async {
    final server = await start();
    addTearDown(server.stop);
    final one = Directory(p.join(tmp.path, "one"))..createSync();
    final two = Directory(p.join(tmp.path, "two"))..createSync();
    server.mount(
      project: "p1",
      chatId: "c1",
      artifactId: "a1",
      dir: one.path,
      entryFile: "index.html",
    );
    server.mount(
      project: "p2",
      chatId: "c1",
      artifactId: "a1",
      dir: two.path,
      entryFile: "index.html",
    );

    final mounted = server.mountOf(chatId: "c1", artifactId: "a1");
    expect(mounted?.project, "p2");
    expect(mounted?.dir, two.path);
  });

  test("an encoded dot segment cannot leave the artifact root", () async {
    final server = await start();
    addTearDown(server.stop);
    final url = Uri.parse(
      "${server.baseUrl}/default/c1/a1/..%2F..%2Fsecret.txt",
    );
    final (status, body, _) = await get(url);
    expect(status, 404);
    expect(body, isNot(equals("secret")));
    expect(body, startsWith("Not found:"));
  });

  test("a missing artifact is not found", () async {
    final server = await start();
    addTearDown(server.stop);
    final url = Uri.parse(
      server.urlFor(chatId: "c1", artifactId: "nope", entryFile: "index.html"),
    );
    expect((await get(url)).$1, 404);
  });

  test(
    "a listener that stopped answering is bound again on its port",
    () async {
      final server = await start();
      addTearDown(server.stop);
      final url = Uri.parse(
        server.urlFor(chatId: "c1", artifactId: "a1", entryFile: "index.html"),
      );
      // What iOS leaves after suspending the app: nothing accepts on the port.
      await server.dropListener();
      await expectLater(get(url), throwsA(isA<SocketException>()));

      await server.ensureListening();
      expect(server.baseUrl, "http://127.0.0.1:${url.port}");
      expect((await get(url)).$1, 200);
    },
  );

  test("a stopped server is not bound again", () async {
    final server = await start();
    final url = Uri.parse(
      server.urlFor(chatId: "c1", artifactId: "a1", entryFile: "index.html"),
    );
    await server.stop();
    await server.ensureListening();
    await expectLater(get(url), throwsA(isA<SocketException>()));
  });
}
