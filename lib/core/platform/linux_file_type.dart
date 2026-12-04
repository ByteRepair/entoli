import "dart:convert";
import "dart:io";

import "package:flutter/foundation.dart" show kDebugMode;
import "package:path/path.dart" as p;
import "package:entoli_core/model/chat_share.dart" show chatFileTypes;
import "package:entoli_core/model/log.dart";

/// Runs a program to its end; [Process.run] where the app runs.
typedef RunProgram =
    Future<ProcessResult> Function(String program, List<String> arguments);

/// Makes Entoli what opens an `.entoli_chat` file on a Linux desktop. An
/// AppImage installs nothing, and a tool that integrates one (Gear Lever)
/// copies its desktop entry but not its shared-mime-info package, so the
/// type is unknown and the file reads as the zip it is. At each start this
/// copies the package out of the image ([appDir]) into the user's data
/// directory, a hidden desktop entry that runs [appImage] beside it, and
/// makes that entry the type's default where nothing is yet — a default the
/// user chose stays. Each step runs only where it would change something.
class LinuxFileType {
  LinuxFileType({
    required this.appImage,
    required this.appDir,
    required this.dataHome,
    this.run = Process.run,
  });

  final String appImage;
  final String appDir;

  /// `$XDG_DATA_HOME`, or `~/.local/share`.
  final String dataHome;
  final RunProgram run;

  static const _id = "io.byterepair.entoli";
  static final _mimeType = chatFileTypes.mimeTypes.single;

  /// The one this process registers with, or null where it is not a release
  /// AppImage on Linux, the only build with nothing installed for it.
  static LinuxFileType? forThisProcess() {
    final env = Platform.environment;
    final (appImage, appDir) = (env["APPIMAGE"], env["APPDIR"]);
    final home = env["HOME"];
    if (!Platform.isLinux || kDebugMode) return null;
    if (appImage == null || appDir == null || home == null) return null;
    return LinuxFileType(
      appImage: appImage,
      appDir: appDir,
      dataHome: env["XDG_DATA_HOME"] ?? p.join(home, ".local", "share"),
    );
  }

  Future<void> register() async {
    try {
      final mime = p.join(dataHome, "mime");
      final package = await File(
        p.join(appDir, "usr", "share", "mime", "packages", "$_id.xml"),
      ).readAsString();
      if (await _write(p.join(mime, "packages", "$_id.xml"), package)) {
        await _run("update-mime-database", [mime]);
      }
      final apps = p.join(dataHome, "applications");
      final entry = await File(
        p.join(appDir, "usr", "share", "applications", "$_id.desktop"),
      ).readAsString();
      if (await _write(p.join(apps, "$_id.desktop"), desktopEntry(entry))) {
        await _run("update-desktop-database", [apps]);
      }
      final current = await run("xdg-mime", ["query", "default", _mimeType]);
      if ("${current.stdout}".trim().isEmpty) {
        await _run("xdg-mime", ["default", "$_id.desktop", _mimeType]);
      }
    } catch (e) {
      logFailure("file-type", "making Entoli open .entoli_chat failed", e);
    }
  }

  /// The image's own [entry], running [appImage] and kept out of the app
  /// grid: the one a tool like Gear Lever installed is already there.
  String desktopEntry(String entry) => [
    for (final line in const LineSplitter().convert(entry))
      line.startsWith("Exec=") ? 'Exec="$appImage" %u' : line,
    "NoDisplay=true",
  ].join("\n");

  /// Whether [path] had to be written to hold [text].
  Future<bool> _write(String path, String text) async {
    final file = File(path);
    if (file.existsSync() && await file.readAsString() == text) return false;
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
    return true;
  }

  Future<void> _run(String program, List<String> arguments) async {
    final result = await run(program, arguments);
    if (result.exitCode != 0) {
      logFailure("file-type", "$program exited ${result.exitCode}");
    }
  }
}
