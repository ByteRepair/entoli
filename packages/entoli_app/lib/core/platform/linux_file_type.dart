import "dart:io";

import "package:flutter/foundation.dart" show kDebugMode;
import "package:path/path.dart" as p;
import "package:entoli_core/model/brand.dart";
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
/// directory, writes a hidden desktop entry that runs [appImage], and makes
/// that entry the type's default unless one is chosen. Each step runs only
/// where it would change something.
class LinuxFileType {
  LinuxFileType({
    required this.appImage,
    required this.appDir,
    required this.dataHome,
    required this.configHome,
    this.run = Process.run,
  });

  final String appImage;
  final String appDir;

  /// `$XDG_DATA_HOME`, or `~/.local/share`.
  final String dataHome;

  /// `$XDG_CONFIG_HOME`, or `~/.config`, where `mimeapps.list` is.
  final String configHome;
  final RunProgram run;

  /// Not the app id: GNOME matches a window to the entry its id names, and
  /// this one is hidden, so the window would leave the user's launcher.
  static final entryId = "$appId-open.desktop";
  static final _package = "$appId.xml";
  static final _mimeType = chatFileTypes.mimeTypes.single;

  /// The one this process registers with, or null where it is not a release
  /// AppImage on Linux, the only build with nothing installed for it.
  static LinuxFileType? forThisProcess() {
    if (!Platform.isLinux || kDebugMode) return null;
    final env = Platform.environment;
    final (appImage, appDir, home) = (
      env["APPIMAGE"],
      env["APPDIR"],
      env["HOME"],
    );
    if (appImage == null || appDir == null || home == null) return null;
    return LinuxFileType(
      appImage: appImage,
      appDir: appDir,
      dataHome: env["XDG_DATA_HOME"] ?? p.join(home, ".local", "share"),
      configHome: env["XDG_CONFIG_HOME"] ?? p.join(home, ".config"),
    );
  }

  Future<void> register() async {
    try {
      final package = await File(
        p.join(appDir, "usr", "share", "mime", "packages", _package),
      ).readAsString();
      await _install(
        "mime",
        "packages/$_package",
        package,
        "update-mime-database",
      );
      await _install(
        "applications",
        entryId,
        desktopEntry,
        "update-desktop-database",
      );
      if (!await _defaultChosen()) {
        await _run("xdg-mime", ["default", entryId, _mimeType]);
      }
    } catch (e) {
      logFailure("file-type", "making Entoli open .entoli_chat failed", e);
    }
  }

  /// The hidden entry: it opens the type and nothing else, and with
  /// [appImage] gone, `TryExec` drops it.
  String get desktopEntry => [
    "[Desktop Entry]",
    "Type=Application",
    "Name=Entoli",
    "TryExec=${appImage.replaceAll(r"\", r"\\")}",
    "Exec=${_quoted(appImage)} %u",
    "Icon=$appId",
    "MimeType=$_mimeType;",
    "NoDisplay=true",
    "",
  ].join("\n");

  /// [path] as one `Exec` argument, per the Desktop Entry spec: quoted, with
  /// `"`, `` ` ``, `$` and `\` escaped inside, the backslashes then doubled
  /// again for the string itself, and `%` doubled so it is no field code.
  static String _quoted(String path) {
    final inner = path.replaceAllMapped(RegExp(r'["`$\\]'), (m) => "\\${m[0]}");
    return '"$inner"'.replaceAll(r"\", r"\\").replaceAll("%", "%%");
  }

  /// [text] at `<dataHome>/<dir>/<name>`, and [refresh] run over that
  /// directory, where the copy there is missing or differs. A refresh that
  /// fails takes the copy back, so the next start tries again.
  Future<void> _install(
    String dir,
    String name,
    String text,
    String refresh,
  ) async {
    final target = File(p.join(dataHome, dir, name));
    if (target.existsSync() && await target.readAsString() == text) return;
    await target.parent.create(recursive: true);
    await target.writeAsString(text);
    if (!await _run(refresh, [p.join(dataHome, dir)])) await target.delete();
  }

  /// Whether `mimeapps.list` names a default for exactly this type: the
  /// user's, or this one's from before. Not `xdg-mime query`, which answers
  /// with a parent type's default, or any entry that declares the type.
  Future<bool> _defaultChosen() async {
    final list = File(p.join(configHome, "mimeapps.list"));
    if (!list.existsSync()) return false;
    var defaults = false;
    for (final line in await list.readAsLines()) {
      if (line.startsWith("[")) defaults = line == "[Default Applications]";
      if (defaults && line.startsWith("$_mimeType=")) return true;
    }
    return false;
  }

  /// Whether [program] ran and succeeded; said where it did not.
  Future<bool> _run(String program, List<String> arguments) async {
    try {
      final result = await run(program, arguments);
      if (result.exitCode == 0) return true;
      logFailure("file-type", "$program exited ${result.exitCode}");
    } on ProcessException catch (e) {
      logFailure("file-type", "$program did not run", e.message);
    }
    return false;
  }
}
