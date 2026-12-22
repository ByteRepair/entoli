import "dart:async";
import "dart:io";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:flutter/foundation.dart" show Uint8List, visibleForTesting;
import "package:record_linux/record_linux.dart" show RecordLinux;
import "package:record/record.dart" show RecordConfig;

/// `record`'s Linux recorder with a `pw-record` fallback beside its
/// `parecord`: only `startStream` — the one call the app makes — is taken
/// over, the rest stays the stock implementation's. The why is "Hearing and
/// speaking" in AGENTS.md.
class LinuxRecorder extends RecordLinux {
  /// A field only so the test can point `PATH` at its own fake `pw-record`.
  @visibleForTesting
  Map<String, String> environment = Platform.environment;

  Process? _process;

  /// Where the named capture binary sits on `PATH`, as an absolute path so the
  /// spawn does not depend on the search `Process.start` does over the
  /// machine's real `PATH`, not always the one the app was given.
  @visibleForTesting
  static String? locate(String bin, Map<String, String> environment) {
    for (final dir in (environment["PATH"] ?? "").split(":")) {
      if (dir.isEmpty) continue;
      final path = "$dir/$bin";
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  /// `pw-record`'s answer to what the stock implementation asks `parecord`.
  /// It names its format without the endianness (`s16` rather than `s16le`),
  /// its latency with a unit, and its properties as one comma-separated `-P`.
  static List<String> pwRecordArgs(RecordConfig config) {
    final properties = [
      if (config.autoGain) "auto_gain_control=1",
      if (config.echoCancel) "echo_cancellation=1",
      if (config.noiseSuppress) "noise_suppression=1",
    ];
    return [
      "--raw",
      "--format=s16",
      "--rate=${config.sampleRate}",
      "--channels=${config.numChannels}",
      "--latency=100ms",
      if (config.device != null) "--target=${config.device!.id}",
      if (properties.isNotEmpty) ...["-P", properties.join(",")],
      "-",
    ];
  }

  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    final parecord = locate("parecord", environment);
    if (parecord != null) return super.startStream(recorderId, config);
    final pwRecord = locate("pw-record", environment);
    if (pwRecord == null) {
      throw LiveFailure(Phrase((tr) => tr.model.voiceCaptureNeeds));
    }
    await stop(recorderId);
    _process = await Process.start(pwRecord, pwRecordArgs(config));
    // An undrained stderr fills its pipe and blocks pw-record mid-capture.
    unawaited(_process!.stderr.drain<void>());
    return _process!.stdout.map(
      (data) => data is Uint8List ? data : Uint8List.fromList(data),
    );
  }

  @override
  Future<String?> stop(String recorderId) async {
    // This class's own pw-record, where one is running; the stock stop answers
    // for its parecord process.
    _process?.kill();
    _process = null;
    return super.stop(recorderId);
  }
}
