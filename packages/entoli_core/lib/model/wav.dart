import "dart:math" as math;
import "dart:typed_data";

/// A 16-bit mono WAV of [samples], written here rather than through sherpa's
/// helper so that the main isolate, where playback happens, needs nothing of
/// sherpa at all.
Uint8List wavOf(Float32List samples, int sampleRate) {
  final data = _withHeader(samples.length * 2, sampleRate);
  for (var i = 0; i < samples.length; i++) {
    // Clamped rather than wrapped: models overshoot, and a sample past full
    // scale that wraps is a click.
    final value = (samples[i] * 32767).round().clamp(-32768, 32767);
    data.setInt16(_headerBytes + i * 2, value, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// A mono WAV of [pcm], which is what a provider answering in raw PCM sends.
Uint8List wavOfPcm16(Uint8List pcm, int sampleRate) {
  // A whole number of samples: an odd byte would shift every one after it.
  final bytes = pcm.length & ~1;
  final data = _withHeader(bytes, sampleRate);
  return data.buffer.asUint8List()
    ..setRange(_headerBytes, _headerBytes + bytes, pcm);
}

/// [pcm] with its ends eased to silence: one cut where the signal is not at
/// rest is a click.
Uint8List easedPcm16(Uint8List pcm, int sampleRate) {
  final eased = Uint8List.fromList(pcm);
  final data = ByteData.sublistView(eased);
  final samples = pcm.length ~/ 2;
  final ramp = (sampleRate * _easeSeconds).round().clamp(0, samples ~/ 2);
  for (var i = 0; i < ramp; i++) {
    for (final at in [i, samples - 1 - i]) {
      final value = data.getInt16(at * 2, Endian.little) * i / ramp;
      data.setInt16(at * 2, value.round(), Endian.little);
    }
  }
  return eased;
}

const _easeSeconds = 0.005;

/// The samples of [audio]: a WAV's data chunk, and [audio] itself where it is
/// raw. Anything else in the file played as samples is a burst of noise: Google
/// signs its speech in a chunk after them (C2PA).
Uint8List samplesOf(Uint8List audio) {
  if (audio.length < _headerBytes ||
      String.fromCharCodes(audio, 0, 4) != "RIFF") {
    return audio;
  }
  final data = ByteData.sublistView(audio);
  var at = 12;
  while (at + 8 <= audio.length) {
    final size = data.getUint32(at + 4, Endian.little);
    if (String.fromCharCodes(audio, at, at + 4) == "data") {
      // Sized past the end where it was streamed before its length was known.
      return Uint8List.sublistView(
        audio,
        at + 8,
        math.min(at + 8 + size, audio.length),
      );
    }
    at += 8 + size + (size & 1);
  }
  return Uint8List.sublistView(audio, _headerBytes);
}

/// How loud 16-bit [audio] is through its length, 0 to 1 against its loudest
/// stretch: the root mean square of each [window] samples, square-rooted again
/// so the quieter syllables still show.
Float32List loudnessOf(Uint8List audio, {int window = 512}) {
  final data = ByteData.sublistView(samplesOf(audio));
  final samples = data.lengthInBytes ~/ 2;
  final loudness = Float32List((samples / window).ceil());
  var loudest = 0.0;
  for (var w = 0; w < loudness.length; w++) {
    final end = math.min(samples, (w + 1) * window);
    var sum = 0.0;
    for (var i = w * window; i < end; i++) {
      final sample = data.getInt16(i * 2, Endian.little) / 32768;
      sum += sample * sample;
    }
    loudness[w] = math.sqrt(sum / (end - w * window));
    loudest = math.max(loudest, loudness[w]);
  }
  if (loudest == 0) return loudness;
  for (var w = 0; w < loudness.length; w++) {
    loudness[w] = math.sqrt(loudness[w] / loudest);
  }
  return loudness;
}

const _headerBytes = 44;

ByteData _withHeader(int dataBytes, int sampleRate) {
  final data = ByteData(_headerBytes + dataBytes);
  var at = 0;
  void ascii(String s) {
    for (final c in s.codeUnits) {
      data.setUint8(at++, c);
    }
  }

  void u32(int v) {
    data.setUint32(at, v, Endian.little);
    at += 4;
  }

  void u16(int v) {
    data.setUint16(at, v, Endian.little);
    at += 2;
  }

  ascii("RIFF");
  u32(36 + dataBytes);
  ascii("WAVE");
  ascii("fmt ");
  u32(16); // PCM header length
  u16(1); // PCM, uncompressed
  u16(1); // mono
  u32(sampleRate);
  u32(sampleRate * 2); // bytes per second
  u16(2); // bytes per frame
  u16(16); // bits per sample
  ascii("data");
  u32(dataBytes);
  return data;
}
