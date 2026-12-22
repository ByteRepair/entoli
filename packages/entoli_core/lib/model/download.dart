import "package:crypto/crypto.dart";

/// How far along a download is; [unpacking] is the phase after the bytes land,
/// where a bar sitting at 100% reads as a hang.
class DownloadProgress {
  const DownloadProgress({
    required this.received,
    required this.total,
    this.unpacking = false,
  });

  final int received;
  final int total;
  final bool unpacking;

  /// 0 to 1, or null where there is nothing to divide by.
  double? get fraction =>
      total <= 0 ? null : (received / total).clamp(0.0, 1.0);

  double? get bar => unpacking ? null : fraction;
}

/// A download as the code doing it sees it: the app's `DownloadRun` is the one
/// there is. [cancelled] is checked wherever it would carry on doing work
/// nobody is waiting for.
abstract interface class DownloadTask {
  /// Whether the listener has gone.
  bool get cancelled;

  void report(DownloadProgress progress);

  /// One file streamed to [to], and how many bytes it turned out to be; [done]
  /// is what earlier files added up to and [total] what they will, so several
  /// files report one bar.
  Future<int> fetch({
    required String url,
    required String to,
    int? total,
    int done = 0,
  });

  /// [fetch], answering the file's digest by [algorithm] in hex.
  Future<String> fetchHashed({
    required String url,
    required String to,
    int? total,
    int done = 0,
    Hash algorithm = sha256,
  });
}

/// [run] does the fetching; [discard] undoes a half-done one when the listener
/// leaves or [run] throws.
typedef StartDownload =
    Stream<DownloadProgress> Function({
      required Future<void> Function(DownloadTask task) run,
      required Future<void> Function() discard,
    });
