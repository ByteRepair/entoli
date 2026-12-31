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

  final lid = Platform.environment["ENTOLI_TINYLID"];
  test(
    "the built library loads tinylid and hears no language in silence",
    skip: lib == null || lid == null || vad == null,
    () {
      final tinylid = TinyAsrLibrary.open(lib!).lid(lid!, vad!, threads: 2);
      expect(tinylid.detect(Float32List(16000 * 3), ["en", "fa"]), isNull);
      tinylid.free();
      expect(
        () => TinyAsrLibrary.open(lib).lid(vad, vad, threads: 1),
        throwsA(isA<TinyAsrException>()),
      );
    },
  );

  group("detection", () {
    // Half a second a frame.
    Float32List frame() => Float32List(8000);

    test("holds the audio until it is sure, then hands it all over", () {
      var asked = 0;
      final detection = TinyAsrDetection((_) {
        asked++;
        return (code: "fa", p: 0.9);
      });
      for (var i = 0; i < 5; i++) {
        expect(detection.add(frame()), isNull);
      }
      expect(asked, 0);
      final chosen = detection.add(frame())!;
      expect(chosen.language, "fa");
      expect(chosen.held, hasLength(6));
      expect(asked, 1);
    });

    test("asks once a second while unsure, and takes it by its patience", () {
      var asked = 0;
      final detection = TinyAsrDetection((_) {
        asked++;
        return (code: "en", p: 0.3);
      });
      ({String language, List<Float32List> held})? chosen;
      var frames = 0;
      while (chosen == null) {
        chosen = detection.add(frame());
        frames++;
      }
      expect(frames, 16);
      expect(asked, 6);
      expect(chosen.held, hasLength(16));
    });

    test("lets silence go, and settles on nothing for it", () {
      final detection = TinyAsrDetection((_) => null);
      for (var i = 0; i < 10; i++) {
        expect(detection.add(frame()), isNull);
      }
      final settled = detection.settle();
      expect(settled.language, isNull);
      expect(settled.held, hasLength(2));
    });

    test("settles on what was heard where the audio ended early", () {
      final detection = TinyAsrDetection((_) => (code: "en", p: 0.2));
      detection.add(frame());
      final settled = detection.settle();
      expect(settled.language, "en");
      expect(settled.held, hasLength(1));
    });
  });
}
