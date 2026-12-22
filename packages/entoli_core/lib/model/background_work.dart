/// Asks the platform not to kill the app while there is work it must not lose:
/// Android foreground services, an iOS continued-processing task (see "Running
/// off screen" in ios/AGENTS.md), and on macOS a running turn (see "Closing
/// the window during a turn" in macos/AGENTS.md). Nothing about the work moves;
/// it stays in the isolate it always ran in.
library;

import "l10n/translation.dart";
import "package:flutter/foundation.dart" show listEquals;

/// What the process is held open for; Android insists the microphone one be a
/// service of a different type from the rest.
enum BackgroundJob { turns, voice, download, prefill, sync, signIn }

enum BackupWork { writing, restoring }

/// A download worth telling the user about; its wording comes from the catalog
/// rather than Kotlin.
class DownloadNotice {
  const DownloadNotice({
    required this.label,
    required this.received,
    required this.total,
  });

  final String label;
  final int received;
  final int total;
}

/// The connected sync peers while keep-alive is on: names, since Kotlin does
/// the wording, and compared by value so the hold need not ask the channel.
class SyncNotice {
  const SyncNotice({required this.names});

  final List<String> names;

  @override
  bool operator ==(Object other) =>
      other is SyncNotice && listEquals(other.names, names);

  @override
  int get hashCode => Object.hashAll(names);
}

/// The one caller of [BackgroundWork.downloading].
///
/// Three catalogs fetch into one platform slot and `downloading(null)` stops
/// the service outright, so merging here keeps a small download finishing from
/// dropping the hold in the middle of a long one.
class DownloadHold {
  DownloadHold(this._work, this._tr);

  final BackgroundWork _work;
  final Translations Function() _tr;

  /// By source, so a catalog only ever speaks for itself.
  final _notices = <String, DownloadNotice>{};

  /// What [source] is fetching; returning the call lets a caller wait on it.
  Future<void> report(String source, DownloadNotice? notice) {
    if (notice == null) {
      _notices.remove(source);
    } else {
      _notices[source] = notice;
    }
    return _work.downloading(_merged);
  }

  DownloadNotice? get _merged {
    if (_notices.isEmpty) return null;
    return DownloadNotice(
      // One name where there is one, since "1 download" says less than the
      // thing being downloaded.
      label: _notices.length == 1
          ? _notices.values.single.label
          : _tr().model.nDownloads(n: _notices.length),
      received: _notices.values.fold(0, (sum, n) => sum + n.received),
      total: _notices.values.fold(0, (sum, n) => sum + n.total),
    );
  }
}

abstract interface class BackgroundWork {
  /// How many turns are running; zero releases the hold.
  Future<void> running(int turns);

  Future<void> listening(bool active);

  Future<void> downloading(DownloadNotice? notice);

  /// The on-device model whose system prompt is being prefilled, or null when
  /// none is. Its notification is a visible one, and its wording comes from
  /// here rather than Kotlin, the way a download's does.
  Future<void> prefilling(String? model);

  /// The connected peers to hold for, or null when there are none or keep-alive
  /// is off.
  Future<void> syncing(SyncNotice? notice);

  /// The account a CLI's sign-in is waiting on the user for ("Claude",
  /// "ChatGPT"), or null when none is. Held because the sign-in page is in
  /// another app, and a frozen process leaves its `localhost` callback
  /// unanswered.
  Future<void> signingIn(String? plan);

  /// Whether the startup tools are being installed; iOS holds the app for it as
  /// for a turn.
  Future<void> settingUp(bool active);

  /// The backup being written or restored, or null when none is; it has no
  /// stop, since cut off part-way it is a broken file or data directory.
  Future<void> backingUp(BackupWork? work);

  /// The user pressed stop from outside the app; whoever owns that kind of work
  /// stops it, which is what removes the notification.
  Stream<BackgroundJob> get stopRequests;
}
