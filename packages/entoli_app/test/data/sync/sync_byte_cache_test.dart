import "dart:typed_data";

import "package:entoli_app/data/sync/sync_byte_cache.dart";
import "package:flutter_test/flutter_test.dart";

/// A mirrored attachment has no disk behind it, so this holds all there is,
/// bounded by bytes.
void main() {
  late SyncByteCache cache;

  setUp(() => cache = SyncByteCache());
  tearDown(() => cache.dispose());

  Uint8List big(int megabytes) => Uint8List(megabytes * 1024 * 1024);

  test("what was put comes back", () {
    cache.put("chat", "a.png", Uint8List.fromList([1, 2, 3]));

    expect(cache.get("chat", "a.png"), [1, 2, 3]);
    expect(cache.get("chat", "b.png"), isNull);
    expect(cache.get("other", "a.png"), isNull);
  });

  test("re-putting one replaces it rather than counting it twice", () {
    cache.put("chat", "a.png", big(40));
    cache.put("chat", "a.png", big(40));
    cache.put("chat", "b.png", big(20));

    expect(cache.get("chat", "a.png"), isNotNull);
    expect(cache.get("chat", "b.png"), isNotNull);
  });

  test("past the bound the least recently read goes first", () {
    cache.put("chat", "a.png", big(30));
    cache.put("chat", "b.png", big(30));
    cache.get("chat", "a.png");
    cache.put("chat", "c.png", big(30));

    expect(cache.get("chat", "b.png"), isNull);
    expect(cache.get("chat", "a.png"), isNotNull);
    expect(cache.get("chat", "c.png"), isNotNull);
  });

  test("dropping a chat takes only its own bytes", () {
    cache.put("one", "a.png", Uint8List.fromList([1]));
    cache.put("two", "a.png", Uint8List.fromList([2]));

    cache.drop("one");

    expect(cache.get("one", "a.png"), isNull);
    expect(cache.get("two", "a.png"), [2]);
  });

  test("a chat drop rejects only that chat's in-flight fetch", () {
    final one = cache.versionOf("one", "a.png");
    final two = cache.versionOf("two", "a.png");
    cache.drop("one");
    cache.putIfCurrent("one", "a.png", Uint8List.fromList([1]), one);
    cache.putIfCurrent("two", "a.png", Uint8List.fromList([2]), two);

    expect(cache.get("one", "a.png"), isNull);
    expect(cache.get("two", "a.png"), [2]);
  });

  test("a resource drop rejects only its own in-flight fetch", () {
    final a = cache.versionOf("chat", "a.png");
    final b = cache.versionOf("chat", "b.png");
    cache.dropResource("chat", "a.png");
    cache.putIfCurrent("chat", "a.png", Uint8List.fromList([1]), a);
    cache.putIfCurrent("chat", "b.png", Uint8List.fromList([2]), b);

    expect(cache.get("chat", "a.png"), isNull);
    expect(cache.get("chat", "b.png"), [2]);
  });
}
