import "package:dbus/dbus.dart";
import "package:entoli_core/model/log.dart";

import "desktop_file_handoff.dart";

/// The file manager as far as showing a folder goes: what a test stands for.
abstract interface class FileManagerBus {
  /// Throws where the bus says no: no file manager, or one that refused.
  Future<void> showFolders(List<Uri> folders);
}

/// The real one, `org.freedesktop.FileManager1` on the session bus, which
/// Nautilus, Dolphin, Nemo and Thunar own.
class _DBusFileManager implements FileManagerBus {
  const _DBusFileManager();

  /// No timeout of its own: once sent, a file manager started by activation
  /// opens the folder however slow it is, and a fallback would open it twice;
  /// one that cannot start is an error the bus answers with.
  @override
  Future<void> showFolders(List<Uri> folders) async {
    final client = DBusClient.session();
    try {
      await client.callMethod(
        destination: "org.freedesktop.FileManager1",
        path: DBusObjectPath("/org/freedesktop/FileManager1"),
        interface: "org.freedesktop.FileManager1",
        name: "ShowFolders",
        values: [
          DBusArray.string([for (final f in folders) f.toString()]),
          const DBusString(""),
        ],
        replySignature: DBusSignature(""),
      );
    } finally {
      // After the call has settled: a close during the connect leaks it.
      await client.close();
    }
  }
}

/// A desktop whose folders are shown by asking the file manager itself
/// rather than by what the folder's type opens with; where the bus says no,
/// a desktop's launch. See "Desktop" in this package's `AGENTS.md`.
class LinuxFileHandoff extends DesktopFileHandoff {
  const LinuxFileHandoff({this._bus = const _DBusFileManager(), super.launch});

  final FileManagerBus _bus;

  @override
  Future<void> reveal(String dir) async {
    try {
      await _bus.showFolders([Uri.directory(dir)]);
    } catch (e) {
      logFailure("files", "the file manager did not show a folder", e);
      await super.reveal(dir);
    }
  }
}
