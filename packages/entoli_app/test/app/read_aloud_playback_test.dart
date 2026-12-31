import "dart:async";

import "package:entoli_app/app/read_aloud_playback.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";

/// A session whose sentences can be held open, so a seek or a pause can land
/// while the rest of the message is still being handed over.
class _GatedSession extends FakeVoiceSession {
  Completer<void>? gate;

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    final held = gate;
    if (held != null) await held.future;
  }
}

/// A session slow to stop, so a resume can land while the engine is still
/// being stopped.
class _SlowStopper extends FakeVoiceSession {
  Completer<void>? stopping;

  @override
  Future<void> stopSpeaking() async {
    final held = stopping;
    if (held != null) await held.future;
    await super.stopSpeaking();
  }
}

void main() {
  late FakeVoiceSession session;
  late ReadAloudPlayback playback;
  late int stops;

  setUp(() {
    session = FakeVoiceSession();
    stops = 0;
    playback = ReadAloudPlayback(stop: () async => stops++);
  });

  tearDown(() async {
    playback.dispose();
    if (!session.disposed) await session.dispose();
  });

  Future<void> read(String text, {bool barred = true}) =>
      playback.start(text: text, session: session, barred: barred);

  /// What has been said since the last call.
  List<String> said() {
    final spoken = [...session.spoken];
    session.spoken.clear();
    return spoken;
  }

  test("a message is read sentence by sentence, and has the bar", () async {
    await read("One two. Three four.");

    expect(playback.shown, isTrue);
    expect(said(), ["One two.", "Three four."]);
    expect(session.hushed, 0);
  });

  test("the settings preview is read the same and shows no bar", () async {
    await read("One two. Three four.", barred: false);

    expect(playback.shown, isFalse);
    expect(said(), ["One two.", "Three four."]);
  });

  test("progress is the batch with the engine placed in the message", () async {
    await read("One two three four");

    session.progress.value = 0.25;
    expect(playback.progress, 0.25);

    session.progress.value = 0.5;
    expect(playback.progress, 0.5);

    // A device reporting past its own batch is still somewhere in the message.
    session.progress.value = 2;
    expect(playback.progress, 1);
  });

  test("a seek says the rest from the sentence holding that point", () async {
    await read("First one. Second two. Third three.");
    said();

    await playback.seekTo(0.4);

    expect(said(), ["Second two.", "Third three."]);
    expect(session.hushed, 1);
    expect(playback.progress, 11 / 35);
  });

  test("a seek inside a word starts at that word", () async {
    await read("Hello world");
    said();

    // Half of eleven characters is the `o` of `world`.
    await playback.seekTo(0.5);

    expect(said(), ["world"]);
  });

  test("a seek past the end reads the last word, not nothing", () async {
    await read("First one. Third three.");
    said();

    await playback.seekTo(1);

    expect(said(), ["three."]);
  });

  test(
    "an engine that can pause is asked to, and keeps its progress",
    () async {
      await read("One two three four");
      session.progress.value = 0.5;
      said();

      await playback.togglePause();
      expect(playback.paused, isTrue);
      expect(session.pauses, 1);
      expect(session.hushed, 0);
      expect(said(), isEmpty);

      await playback.togglePause();
      expect(playback.paused, isFalse);
      expect(session.resumes, 1);
      expect(said(), isEmpty);
    },
  );

  test(
    "an engine with no pause is stopped, and the rest said on resume",
    () async {
      session.canPause = false;
      await read("One two three four");
      session.progress.value = 0.5;
      said();

      await playback.togglePause();
      expect(playback.paused, isTrue);
      expect(session.hushed, 1);
      expect(said(), isEmpty);

      await playback.togglePause();
      expect(playback.paused, isFalse);
      expect(said(), ["three four"]);
      expect(session.hushed, 1, reason: "it was already stopped at the pause");
      expect(playback.progress, 8 / 18, reason: "from the word it was saying");
    },
  );

  test("a seek while paused only moves where it goes on from", () async {
    session.canPause = false;
    await read("First one. Second two.");
    await playback.togglePause();
    said();

    await playback.seekTo(0.9);
    expect(said(), isEmpty);
    expect(playback.progress, greaterThan(0.5));

    await playback.togglePause();
    expect(said(), ["two."]);
  });

  test("a speed the engine takes reaches what is already playing", () async {
    session.rateTakes = true;
    await read("One two three four");
    said();

    await playback.setSpeed(ReadAloudSpeed.slow);

    expect(playback.speed, ReadAloudSpeed.slow);
    expect(session.rate, 0.75);
    expect(session.hushed, 0);
    expect(said(), isEmpty);
  });

  test("a speed the engine's rate cannot reach says the rest again", () async {
    await read("One two three four");
    session.progress.value = 0.5;
    said();

    await playback.setSpeed(ReadAloudSpeed.fast);

    expect(session.rate, 1.5);
    expect(session.hushed, 1);
    expect(said(), ["three four"]);
  });

  test("a speed changed while paused waits for the resume", () async {
    await read("One two three four");
    session.progress.value = 0.5;
    await playback.togglePause();
    said();

    await playback.setSpeed(ReadAloudSpeed.slow);
    expect(said(), isEmpty);

    await playback.togglePause();
    expect(session.rate, 0.75);
    expect(said(), ["three four"]);
  });

  test(
    "a stopped reading stops following the session and forgets it",
    () async {
      await read("One two. Three four.");
      var told = 0;
      playback.addListener(() => told++);

      await playback.stop();
      expect(stops, 1);

      playback.clear();
      expect(playback.shown, isFalse);
      expect(playback.progress, 0);
      expect(playback.paused, isFalse);

      final before = told;
      session.progress.value = 0.5;
      expect(told, before);
    },
  );

  /// A gated session in place of the one `setUp` made, disposed by `tearDown`.
  Future<_GatedSession> gated() async {
    await session.dispose();
    final gated = _GatedSession();
    session = gated;
    return gated;
  }

  test("a seek while the rest is being handed over says it once", () async {
    final slow = await gated();
    final held = slow.gate = Completer<void>();
    final reading = playback.start(
      text: "One. Two. Three.",
      session: slow,
      barred: true,
    );
    await pumpEventQueue();
    expect(slow.spoken, ["One."]);

    slow.gate = null;
    unawaited(playback.seekTo(1));
    await pumpEventQueue();
    expect(slow.spoken, ["One.", "Three."]);

    held.complete();
    await reading;
    await pumpEventQueue();
    expect(slow.spoken, [
      "One.",
      "Three.",
    ], reason: "the replaced hand-over stops where it was");
  });

  test("a pause while the rest is being handed over holds it", () async {
    final slow = await gated();
    slow.canPause = false;
    final held = slow.gate = Completer<void>();
    final reading = playback.start(
      text: "One. Two. Three.",
      session: slow,
      barred: true,
    );
    await pumpEventQueue();
    slow.gate = null;

    await playback.togglePause();
    held.complete();
    await reading;
    await pumpEventQueue();
    expect(slow.spoken, [
      "One.",
    ], reason: "nothing more goes over while paused");

    await playback.togglePause();
    expect(slow.spoken, [
      "One.",
      "One.",
      "Two.",
      "Three.",
    ], reason: "the rest is said from the word it paused on");
  });

  test("a resume from a word shows where it reads from at once", () async {
    session.canPause = false;
    await read("One two three four");
    session.progress.value = 0.5;
    await playback.togglePause();

    final seen = <double>[];
    playback.addListener(() {
      if (!playback.paused) seen.add(playback.progress);
    });
    await playback.togglePause();

    expect(seen.first, 8 / 18);
  });

  test("a new reading stops following the one before it", () async {
    await read("One two three four");
    final second = FakeVoiceSession();
    addTearDown(second.dispose);

    await playback.start(
      text: "Five six seven eight",
      session: second,
      barred: true,
    );
    session.progress.value = 0.5;

    expect(playback.progress, 0, reason: "the first reading is not the bar's");
  });

  test("a seek that is not a number reads from the beginning", () async {
    await read("First one. Second two.");
    said();

    await playback.seekTo(double.nan);

    expect(said(), ["First one.", "Second two."]);
    expect(playback.progress, 0);
  });

  test(
    "a seek a resume overtook says the rest from where it was put",
    () async {
      final slow = _SlowStopper();
      await session.dispose();
      session = slow;
      await playback.start(
        text: "First one. Second two.",
        session: slow,
        barred: true,
      );
      await playback.togglePause();
      slow.spoken.clear();

      slow.stopping = Completer<void>();
      final seeking = playback.seekTo(0.9);
      await pumpEventQueue();
      // Put back on while the engine was being stopped.
      await playback.togglePause();
      slow.stopping!.complete();
      await seeking;

      expect(playback.paused, isFalse);
      expect(slow.spoken, ["two."], reason: "the word the seek landed on");
      expect(slow.resumes, 0, reason: "an engine being stopped is not resumed");
    },
  );
}
