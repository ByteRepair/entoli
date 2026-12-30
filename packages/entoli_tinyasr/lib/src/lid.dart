import "dart:ffi";
import "dart:io";
import "dart:typed_data";

import "package:ffi/ffi.dart";

import "exception.dart";

final class _Lid extends Opaque {}

/// tinylid, the spoken-language identifier in TinyASR's library
/// (`include/tinylid.h` upstream): which of a pack's languages is spoken. Not
/// thread-safe here; [free] it before the library goes.
class TinyLid {
  TinyLid._(this._model, this._detectFn, this._freeFn);

  /// [model] (`tinylid.bin`) and Silero's [vad], read from disk; the VAD is
  /// what makes it hear speech rather than what is around it.
  static TinyLid load(
    DynamicLibrary lib,
    String model,
    String vad, {
    required int threads,
  }) {
    final load = lib
        .lookupFunction<
          Pointer<_Lid> Function(Pointer<Uint8>, Size),
          Pointer<_Lid> Function(Pointer<Uint8>, int)
        >("tinylid_load");
    final setVad = lib
        .lookupFunction<
          Int32 Function(Pointer<_Lid>, Pointer<Uint8>, Size),
          int Function(Pointer<_Lid>, Pointer<Uint8>, int)
        >("tinylid_set_vad");
    final setThreads = lib
        .lookupFunction<
          Void Function(Pointer<_Lid>, Uint32),
          void Function(Pointer<_Lid>, int)
        >("tinylid_set_threads");
    final free = lib
        .lookupFunction<
          Void Function(Pointer<_Lid>),
          void Function(Pointer<_Lid>)
        >("tinylid_free");
    final detect = lib
        .lookupFunction<
          Int32 Function(
            Pointer<_Lid>,
            Pointer<Float>,
            Size,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Size,
            Pointer<Float>,
          ),
          int Function(
            Pointer<_Lid>,
            Pointer<Float>,
            int,
            Pointer<Utf8>,
            Pointer<Utf8>,
            int,
            Pointer<Float>,
          )
        >("tinylid_detect");

    final m = _withBytes(File(model).readAsBytesSync(), load);
    if (m == nullptr) throw TinyAsrException("$model is not a tinylid model");
    final vadOk = _withBytes(
      File(vad).readAsBytesSync(),
      (p, n) => setVad(m, p, n),
    );
    if (vadOk != 0) {
      free(m);
      throw TinyAsrException("$vad is not a Silero VAD");
    }
    setThreads(m, threads);
    return TinyLid._(m, detect, free);
  }

  static T _withBytes<T>(Uint8List bytes, T Function(Pointer<Uint8>, int) f) {
    final p = calloc<Uint8>(bytes.length);
    try {
      p.asTypedList(bytes.length).setAll(0, bytes);
      return f(p, bytes.length);
    } finally {
      calloc.free(p);
    }
  }

  final Pointer<_Lid> _model;
  final int Function(
    Pointer<_Lid>,
    Pointer<Float>,
    int,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<Float>,
  )
  _detectFn;
  final void Function(Pointer<_Lid>) _freeFn;

  /// Which of [candidates] 16 kHz mono [audio] is spoken in, and how likely
  /// among them; null where it holds no speech.
  ({String code, double p})? detect(
    Float32List audio,
    List<String> candidates,
  ) => using((arena) {
    final samples = arena<Float>(audio.length);
    samples.asTypedList(audio.length).setAll(0, audio);
    const size = 32;
    final out = arena<Uint8>(size).cast<Utf8>();
    final p = arena<Float>();
    final found = _detectFn(
      _model,
      samples,
      audio.length,
      candidates.join(",").toNativeUtf8(allocator: arena),
      out,
      size,
      p,
    );
    return found == 1 ? (code: out.toDartString(), p: p.value) : null;
  });

  void free() => _freeFn(_model);
}
