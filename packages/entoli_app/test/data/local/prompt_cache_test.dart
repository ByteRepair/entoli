import "dart:io";

import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_app/data/local/local_instance.dart";
import "package:entoli_app/data/local/prompt_cache.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "../../harness.dart";

/// The prompt cache against a real directory and a recording instance; what is
/// worth pinning is the eviction order.
void main() {
  late FakeLocalRuntime runtime;
  late PromptCache cache;
  late LocalInstance model;

  // Three prompts, each one message longer: the shared body, a turn, and the
  // next.
  const body = [LlmMessage(role: LlmRole.system, text: "s")];
  const turn = [...body, LlmMessage(role: LlmRole.user, text: "a")];
  const next = [...turn, LlmMessage(role: LlmRole.user, text: "b")];
  const other = [...body, LlmMessage(role: LlmRole.user, text: "z")];

  setUp(() {
    runtime = FakeLocalRuntime(restores: true);
    cache = PromptCache(tempDir().path);
    model = runtime.create(
      FakeLocalModelStore(installed: {"m"}).downloadedOfSync("m")!,
      const LocalLoad(memory: FixedContextPlan(8192), keepsPrompts: true),
      onChange: () {},
    );
  });

  PromptEntry entry(List<LlmMessage> messages, {int count = 10}) =>
      cache.lookup(model, testLocalOptions(keptPrompts: count), messages, [])!;

  File fileOf(List<LlmMessage> messages) =>
      File(cache.fileOf(model, promptPrefixKeys(messages, []).first));

  /// A file on disk dated [daysAgo], so eviction order does not depend on
  /// clock resolution.
  File saved(List<LlmMessage> messages, {int daysAgo = 0}) {
    final file = fileOf(messages)..writeAsBytesSync(List.filled(16, 0));
    file.setLastModifiedSync(DateTime.now().subtract(Duration(days: daysAgo)));
    return file;
  }

  test("nothing is looked for with the cache off", () {
    expect(cache.lookup(model, testLocalOptions(), turn, []), isNull);
  });

  test("a restore is a use, so the file's date moves", () async {
    final file = saved(body, daysAgo: 30);
    final before = file.lastModifiedSync();

    expect(await entry(turn).warm(), isTrue);

    // Written once by prefill and read by every chat after: by write order it
    // is the oldest, by use the newest.
    expect(runtime.restored, [file.path]);
    expect(file.lastModifiedSync().isAfter(before), isTrue);
  });

  test("a restore the instance refuses leaves the date alone", () async {
    runtime = FakeLocalRuntime();
    model = runtime.create(model.model, model.load, onChange: () {});
    final file = saved(body, daysAgo: 30);
    final before = file.lastModifiedSync();

    expect(await entry(turn).warm(), isFalse);

    expect(file.lastModifiedSync(), before);
  });

  test("nothing on disk is a miss, and asks the instance nothing", () async {
    expect(await entry(turn).warm(), isFalse);
    expect(runtime.restored, isEmpty);
  });

  test("what the instance already holds is not restored again", () async {
    saved(body);

    // A turn saves the whole prompt; the next turn of the same chat continues
    // the live state.
    await entry(turn).keep();
    expect(await entry(next).warm(), isTrue);

    expect(runtime.restored, isEmpty);
  });

  test("a stopped generation on a runtime that starts over after one is "
      "restored from disk next time", () async {
    runtime = FakeLocalRuntime(restores: true, keepsUnfinished: false);
    model = runtime.create(model.model, model.load, onChange: () {});
    final file = saved(turn);

    // The turn finished and was kept; the next was stopped part-way.
    await entry(turn).keep();
    entry(next).unfinished();
    expect(await entry(next).warm(), isTrue);

    expect(runtime.restored, [file.path]);
  });

  test("a stopped generation on a runtime that keeps what it read is still "
      "served live", () async {
    saved(turn);

    await entry(turn).keep();
    entry(next).unfinished();
    expect(await entry(next).warm(), isTrue);

    expect(runtime.restored, isEmpty);
  });

  test("an unchanged prompt is not saved twice", () async {
    await entry(turn).keep();
    await entry(turn).keep();

    expect(runtime.saved, [fileOf(turn).path]);
  });

  test("the body is kept under its own key", () async {
    await entry(turn).keepBody();

    expect(runtime.saved, [fileOf(body).path]);
  });

  test("saving evicts down to the count, oldest use first", () async {
    final old = saved(turn, daysAgo: 30);
    final recent = saved(other, daysAgo: 1);

    // The save writes no file, so the count is over the two files already
    // there.
    await entry(next, count: 1).keep();

    // Eviction is deliberately un-awaited by `keep` — it must not gate a turn
    // behind a directory listing — so it is polled for, not slept on.
    await waitFor(() => !old.existsSync(), what: "the old file's eviction");

    expect(recent.existsSync(), isTrue);
  });

  test("what a runtime kept beside an evicted file goes with it", () async {
    final old = saved(turn, daysAgo: 30);
    final recent = saved(other, daysAgo: 1);
    final oldRecord = File("${old.path}.json")..writeAsStringSync("{}");
    final recentRecord = File("${recent.path}.json")..writeAsStringSync("{}");

    await entry(next, count: 1).keep();

    await waitFor(
      () => !oldRecord.existsSync(),
      what: "the old record's eviction",
    );
    expect(old.existsSync(), isFalse);
    expect(recentRecord.existsSync(), isTrue);
  });
}
