import "dart:io";

import "package:url_launcher/url_launcher.dart";
import "package:entoli_core/model/file_handoff.dart";

import "freedesktop_file_manager.dart";

/// A desktop, which needs almost none of this port. It has a registry of
/// viewers and a file manager, so opening a file and showing its folder are
/// nearly the same call — and it needs no chooser and no share sheet, because
/// the file manager this opens is already pointed at the workspace.
///
/// `url_launcher` rather than `xdg-open`/`open`/`explorer` by hand: it is
/// already a dependency and already how `PlatformLinkOpener` leaves the app,
/// and per-OS binary names are a kind of knowledge this codebase keeps in
/// plugins. Linux asks its file manager to show a folder first: see
/// [FreedesktopFileManager].
class DesktopFileHandoff implements FileHandoff {
  const DesktopFileHandoff();

  @override
  String get fileManager => "File Manager";

  @override
  bool get canShare => false;

  @override
  Future<void> open(String path) => _launch(path);

  @override
  Future<void> reveal(String dir) async {
    if (Platform.isLinux &&
        await const FreedesktopFileManager().showFolder(dir)) {
      return;
    }
    await _launch(dir);
  }

  @override
  Future<void> export(List<String> paths) async {}

  @override
  Future<List<IncomingFile>> takeShare() async => const [];

  @override
  Stream<void> get shareArrived => const Stream.empty();

  /// A refusal throws, so the page's guard says so rather than nothing
  /// happening.
  Future<void> _launch(String path) async {
    final uri = Uri.file(path);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      throw StateError("nothing on this machine opens $uri");
    }
  }
}
