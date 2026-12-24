import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_browser/tab_urls.dart";

void main() {
  test("remembers a page across a reload and forgets a chat on request", () {
    final dir = Directory.systemTemp.createTempSync("agent-tab-urls");
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File("${dir.path}/tabs.json");

    final urls = TabUrls(file)
      ..remember("chat-1", "https://playcanvas.com/editor/project/1")
      ..remember("chat-2", "http://localhost:8080/a")
      ..remember("chat-3", "about:blank")
      ..remember("chat-4", "javascript:alert(1)");
    expect(urls["chat-1"], "https://playcanvas.com/editor/project/1");
    expect(urls["chat-2"], "http://localhost:8080/a");
    expect(urls["chat-3"], isNull);
    expect(urls["chat-4"], isNull);

    final loaded = TabUrls(file)..load();
    expect(loaded["chat-1"], "https://playcanvas.com/editor/project/1");
    expect(loaded["chat-2"], "http://localhost:8080/a");

    loaded.forget("chat-1");
    final again = TabUrls(file)..load();
    expect(again["chat-1"], isNull);
  });

  test("clearing removes the file", () {
    final dir = Directory.systemTemp.createTempSync("agent-tab-urls-clear");
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File("${dir.path}/tabs.json");
    final urls = TabUrls(file)..remember("chat-1", "https://example.com/");
    expect(file.existsSync(), isTrue);
    urls.clear();
    expect(file.existsSync(), isFalse);
    expect(urls["chat-1"], isNull);
  });
}
