import "package:entoli_core/model/l10n/translation.dart";
import "dart:io";
import "dart:typed_data";

import "package:url_launcher/url_launcher.dart";
import "package:entoli_core/model/file_handoff.dart";

/// Hands a `file:` URI to whatever this machine opens it with; false is
/// nothing that would. The port a test fakes, the desktop's launch being a
/// window on the user's screen.
typedef LaunchFile = Future<bool> Function(Uri file);

Future<bool> _launchExternally(Uri file) =>
    launchUrl(file, mode: LaunchMode.externalApplication);

/// A desktop, which needs almost none of this port. It has a registry of
/// viewers and a file manager, so opening a file and showing its folder are
/// the same call — and it needs no chooser and no share sheet, because
/// the file manager this opens is already pointed at the workspace.
///
/// `url_launcher` rather than `xdg-open`/`open`/`explorer` by hand: it is
/// already a dependency and already how `PlatformLinkOpener` leaves the app,
/// and per-OS binary names are a kind of knowledge this codebase keeps in
/// plugins.
class DesktopFileHandoff implements FileHandoff {
  const DesktopFileHandoff({this._launch = _launchExternally});

  final LaunchFile _launch;

  @override
  Phrase get fileManager => Phrase((tr) => tr.model.fileManager);

  @override
  bool get canShare => false;

  @override
  Future<void> open(String path) => _hand(path);

  @override
  Future<void> reveal(String dir) => _hand(dir);

  @override
  Future<void> export(List<String> paths) async {}

  @override
  Future<List<IncomingFile>> takeShare() async => const [];

  @override
  Future<Uint8List> readOpened(OpenedFile file) => switch (file) {
    OpenedPath(:final path) => File(path).readAsBytes(),
    OpenedContent() => throw UnsupportedError("only Android opens a URI"),
  };

  @override
  Stream<void> get shareArrived => const Stream.empty();

  /// A refusal throws, so the page's guard says so rather than nothing
  /// happening.
  Future<void> _hand(String path) async {
    if (!await _launch(Uri.file(path))) throw const NothingOpens();
  }
}

/// Said on the page and logged, so no path: a log holds a reason, not the
/// user's files.
class NothingOpens implements Exception {
  const NothingOpens();

  @override
  String toString() => "nothing on this machine opens it";
}
