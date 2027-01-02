import "dart:typed_data";

import "package:entoli_core/model/wav.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("loudness follows the audio, against its loudest stretch", () {
    final samples = Float32List(4 * 512);
    samples.fillRange(512, 1024, 0.5); // loud
    samples.fillRange(1024, 1536, 0.125); // quieter
    final loudness = loudnessOf(wavOf(samples, 16000));

    expect(loudness, hasLength(4));
    expect(loudness[0], 0, reason: "silence");
    expect(loudness[1], closeTo(1, 0.01));
    expect(loudness[2], closeTo(0.5, 0.01), reason: "a quarter, rooted");
    expect(loudness[3], 0);
  });

  test("silent audio is quiet throughout", () {
    expect(loudnessOf(wavOf(Float32List(1000), 16000)), everyElement(0));
  });
}
