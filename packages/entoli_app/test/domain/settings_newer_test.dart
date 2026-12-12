import "package:clock/clock.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:flutter_test/flutter_test.dart";

/// Which of two devices' settings is kept: see `SettingsDocument.takeNewer`.
void main() {
  T at<T>(int hour, T Function() act) =>
      withClock(Clock.fixed(DateTime.utc(2026, 1, 1, hour)), act);

  test("each setting is the later change's, a clearing's included", () {
    final ours = at(1, () => ProjectSettings(omada: true, turnMaxSteps: 20));
    final theirs = ours.copy();
    at(2, () => theirs.omada = false);
    at(3, () => ours.turnMaxSteps = 60);

    expect(ours.takeNewer(theirs), isTrue);
    expect(ours.omada, isFalse);
    expect(ours.turnMaxSteps, 60);
    expect(ours.takeNewer(theirs), isFalse, reason: "taken already");
  });

  test("what was never changed gives way only where it yields", () {
    final ours = ProjectSettings.fromJson({"turnMaxSteps": 20});
    final theirs = ProjectSettings.fromJson({"turnMaxSteps": 40});
    expect(ours.takeNewer(theirs), isFalse);
    expect(ours.turnMaxSteps, 20);
    ours.takeNewer(theirs, yielding: true);
    expect(ours.turnMaxSteps, 40);
  });

  test("a model and its provider are kept together", () {
    final ours = at(1, () => ChatMeta(provider: "p1", model: "m1"));
    final theirs = ours.copy();
    at(2, () {
      ours
        ..provider = "p2"
        ..model = "m2";
    });
    // Another of the first provider's, which that leaves as it was.
    at(3, () => theirs.model = "m3");

    ours.takeNewer(theirs);
    expect((ours.provider, ours.model), ("p1", "m3"));
  });

  test("setting what is already set is no change", () {
    final ours = at(1, () => ChatMeta(headless: true));
    final theirs = ours.copy();
    at(2, () => ours.headless = null);
    at(3, () => theirs.headless = true);
    expect(ours.takeNewer(theirs), isFalse);
    expect(ours.headless, isNull);
  });

  test("when each was changed is kept through a save", () {
    final ours = at(2, () => ChatMeta(headless: true));
    final read = ChatMeta.parse(ours.encode());
    expect(read.takeNewer(at(1, () => ChatMeta(headless: false))), isFalse);
    expect(read.headless, isTrue);
  });

  test("a grant is not shared", () {
    final ours = ChatMeta();
    ours.takeNewer(ChatMeta(writableDirs: ["/srv"]), yielding: true);
    expect(ours.isEmpty, isTrue);
  });
}
