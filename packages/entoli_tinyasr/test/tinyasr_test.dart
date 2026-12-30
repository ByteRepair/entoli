import "dart:io";
import "dart:typed_data";

import "package:entoli_tinyasr/entoli_tinyasr.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  group("events", () {
    test("commits, partials and the end of a turn are read", () {
      final events = TinyAsrEvent.parse(
        '[{"type":"partial","open":[],"tail":[]},'
        '{"type":"commit","words":[{"text":"Hello","start":0.5,"end":0.9},'
        '{"text":",","start":0.9,"end":0.9,"join":true},'
        '{"text":"world","start":1.0,"end":1.4}]},'
        '{"type":"eou","at":3.1,"p":0.93}]',
      );
      expect(events, hasLength(3));
      expect((events.first as TinyAsrPartial).speaking, isFalse);
      final commit = events[1] as TinyAsrCommit;
      expect(TinyAsrWord.joinAll(commit.words), "Hello, world");
      expect((events.last as TinyAsrEndOfTurn).ends, isTrue);
    });

    test("a pause the head thinks goes on does not end the turn", () {
      final [event] = TinyAsrEvent.parse('[{"type":"eou","at":1,"p":0.5}]');
      expect((event as TinyAsrEndOfTurn).ends, isFalse);
    });

    test("an empty push answers nothing", () {
      expect(TinyAsrEvent.parse("[]"), isEmpty);
    });
  });

  test("words are one turn until a pause that ends the sentence", () {
    final turns = TinyAsrTurns();
    expect(
      turns.add(const [
        TinyAsrCommit([TinyAsrWord("Well")]),
        TinyAsrEndOfTurn(0.3),
        TinyAsrCommit([TinyAsrWord("yes"), TinyAsrWord(".", join: true)]),
        TinyAsrEndOfTurn(0.9),
        TinyAsrCommit([TinyAsrWord("And")]),
      ]),
      ["Well yes."],
    );
    expect(turns.add(const [TinyAsrEndOfTurn(0.9)]), ["And"]);
    expect(turns.add(const [TinyAsrEndOfTurn(0.9)]), isEmpty);
    expect(turns.rest(), isNull);
  });

  test("a long silence ends the turn the head left open", () {
    final turns = TinyAsrTurns(silence: 2);
    const well = [
      TinyAsrCommit([TinyAsrWord("Well")]),
      TinyAsrEndOfTurn(0.3),
    ];
    expect(turns.add(well, seconds: 0.5), isEmpty);
    expect(turns.add(const [], seconds: 1), isEmpty);
    // A new word starts the count again.
    expect(
      turns.add(const [
        TinyAsrCommit([TinyAsrWord("then")]),
      ], seconds: 0.5),
      isEmpty,
    );
    expect(turns.add(const [], seconds: 1.4), isEmpty);
    expect(turns.add(const [], seconds: 0.2), ["Well then"]);
    // Silence with nothing gathered is no turn.
    expect(turns.add(const [], seconds: 5), isEmpty);
  });

  test("words still open are speech, not silence", () {
    final turns = TinyAsrTurns(silence: 2);
    expect(
      turns.add(const [
        TinyAsrCommit([TinyAsrWord("Remind")]),
      ], seconds: 1.5),
      isEmpty,
    );
    expect(turns.add(const [TinyAsrPartial(true)], seconds: 1.5), isEmpty);
    expect(turns.add(const [TinyAsrPartial(false)], seconds: 0.4), isEmpty);
    expect(turns.add(const [], seconds: 0.2), ["Remind"]);
  });

  test("the environment's path is taken over the platform's", () async {
    expect(
      await TinyAsrLibrary.bundled.locate(
        environment: const {"ENTOLI_TINYASR_LIB": "/x/libtinyasr.so"},
      ),
      "/x/libtinyasr.so",
    );
  });

  test("nothing where the build put no library", () async {
    expect(
      await TinyAsrLibrary.bundled.locate(
        environment: const {},
        executable: "/nowhere/at/all/entoli",
      ),
      isNull,
    );
  });

  // CI's TinyASR job builds the library and points this at it, with a pack.
  final lib = Platform.environment["ENTOLI_TINYASR_LIB"];
  final pack = Platform.environment["ENTOLI_TINYASR_PACK"];
  final vad = Platform.environment["ENTOLI_TINYASR_VAD"];
  test(
    "the built library loads a pack and hears silence as nothing",
    skip: lib == null || pack == null || vad == null,
    () {
      final models = TinyAsrLibrary.open(lib!).load(pack!, vad!, threads: 2);
      expect(models.languages, isNotEmpty);
      final session = models.session(models.languages.first);
      final events = [
        for (var i = 0; i < 31; i++) ...session.push(Float32List(512)),
        ...session.finish(),
      ];
      expect(events.whereType<TinyAsrCommit>(), isEmpty);
      expect(() => models.session("xx"), throwsA(isA<TinyAsrException>()));
      session.free();
      models.free();
    },
  );
}
