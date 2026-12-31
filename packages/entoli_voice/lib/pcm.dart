import "package:flutter/foundation.dart";

/// The microphone's chunks cut to whole 16-bit samples, which one does not
/// have to end on: a byte lost shifts every sample after it by one.
class WholeSamples {
  /// The low byte of a sample the last chunk ended part-way through.
  int? _carry;

  Uint8List of(Uint8List chunk) {
    final carry = _carry;
    if (chunk.isEmpty) return chunk;
    final bytes = carry == null
        ? chunk
        : (Uint8List(chunk.length + 1)
            ..[0] = carry
            ..setRange(1, chunk.length + 1, chunk));
    final whole = bytes.length & ~1;
    _carry = whole < bytes.length ? bytes[whole] : null;
    return Uint8List.sublistView(bytes, 0, whole);
  }

  /// The microphone was shut: what comes next follows on from nothing.
  void reset() => _carry = null;
}

/// The microphone's bytes, as samples between -1 and 1. Its own class, not a
/// line inside the session, because what it gets right is invisible and silent
/// when wrong: what arrives is a *view* into the buffer the platform channel
/// decoded into.
class Pcm16Reader {
  final _whole = WholeSamples();

  Float32List read(Uint8List bytes) {
    // Through a `ByteData` rather than `asInt16List`: the view starts at
    // whatever offset the codec left, which on Android is 5, and an odd offset
    // is one `asInt16List` refuses outright.
    final data = ByteData.sublistView(_whole.of(bytes));
    final samples = Float32List(data.lengthInBytes ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return samples;
  }
}

/// Everything sampled and generated at 16 kHz, which is what every recognition
/// model here was trained on.
const sampleRate = 16000;
