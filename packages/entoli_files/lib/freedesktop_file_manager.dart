import "dart:async";

import "package:dbus/dbus.dart";
import "package:entoli_core/model/log.dart";

/// The file manager itself, asked over the session bus to show a folder
/// (`org.freedesktop.FileManager1`, which Nautilus, Dolphin, Nemo and Thunar
/// own). Opening the folder by its type instead goes to whatever the
/// environment registered for folders, which inside a container (a toolbox,
/// a sandbox) is nothing, or a browser.
class FreedesktopFileManager {
  const FreedesktopFileManager();

  /// No answer by then is no file manager on the bus.
  static const _timeout = Duration(seconds: 3);

  /// Whether a file manager took [dir]; false sends the caller to its
  /// fallback.
  Future<bool> showFolder(String dir) async {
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
              // No startup id: the file manager raises its own window.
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
