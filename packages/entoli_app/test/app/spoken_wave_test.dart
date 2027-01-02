import "package:entoli_app/app/spoken_wave.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("each stretch is the mean of what was heard in it", () {
    final wave = SpokenWave(marks: 10)
      ..hear(0.05, 0.2)
      ..hear(0.05, 0.6);
    expect(wave.heights.first, closeTo(0.4, 1e-9));
    expect(wave.heights.skip(1), everyElement(isNull));
  });

  test("stretches passed between two reports take the later loudness", () {
    final wave = SpokenWave(marks: 80)
      ..hear(0, 0.5)
      ..hear(0.5, 0.9);
    expect(wave.heights.sublist(1, 41), everyElement(0.9));
  });

  test("a seek leaves what it skipped unheard", () {
    final wave = SpokenWave(marks: 10)
      ..hear(0, 0.5)
      ..jumped()
      ..hear(0.85, 0.9);
    expect(wave.heights.sublist(1, 8), everyElement(isNull));
    expect(wave.heights[8], 0.9);
  });

  test("a stretch heard again is heard anew", () {
    final wave = SpokenWave(marks: 10)..hear(0.35, 0.2);
    wave
      ..jumped()
      ..hear(0.35, 0.8);
    expect(wave.heights[3], 0.8);
    wave.clear();
    expect(wave.heights, everyElement(isNull));
  });
}
