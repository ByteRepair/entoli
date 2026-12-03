import "dart:async";

import "package:dbus/dbus.dart";
import "package:entoli_core/model/log.dart";

import "desktop_file_handoff.dart";

/// A desktop whose folders are shown by asking the file manager itself, over
/// the session bus (`org.freedesktop.FileManager1`), rather than by what the
/// folder's type opens with; with no file manager on the bus, a desktop's
/// launch. See "Desktop" in this package's `AGENTS.md`.
class LinuxFileHandoff extends DesktopFileHandoff {
  const LinuxFileHandoff();

  /// The bus's own limit: a file manager started by activation may be slow
  /// to answer, and giving up early opens a second window by the fallback.
  static const _timeout = Duration(seconds: 25);

  @override
  Future<void> reveal(String dir) async {
    if (!await _showFolder(dir)) await super.reveal(dir);
  }

  Future<bool> _showFolder(String dir) async {
    final client = DBusClient.session();
    try {
      await client
          .callMethod(
            destination: "org.freedesktop.FileManager1",
            path: DBusObjectPath("/org/freedesktop/FileManager1"),
            interface: "org.freedesktop.FileManager1",
            name: "ShowFolders",
            values: [
              DBusArray.string([Uri.directory(dir).toString()]),
              const DBusString(""),
            ],
            replySignature: DBusSignature(""),
          )
          .timeout(_timeout);
      return true;
    } catch (e) {
      logFailure("files", "no file manager on the bus to show a folder", e);
      return false;
    } finally {
      unawaited(client.close());
    }
  }
}
