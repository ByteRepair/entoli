import "package:entoli_core/model/l10n/translation.dart";
import "dart:async";
import "dart:io";
import "dart:isolate";

import "package:flutter/services.dart";
import "package:path/path.dart" as p;
import "package:path_provider/path_provider.dart";
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/formatting.dart" show numberedName;
import "package:entoli_core/store/zip.dart" show commonFolder, zipNameFor;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/mime.dart";

import "zip.dart";

/// Android, where every route runs through an intent and `FilesChannel.kt` is
/// the other end of `agent_chat/files`. There is no file manager to point at a
/// folder and no chooser of Entoli's own: files leave through the share sheet
/// and come back the same way, from another app sharing to Entoli.
///
/// Everything the channel is handed is a copy under the app's cache rather than
/// the workspace file itself, because a `FileProvider` only mints URIs under
/// the paths it is configured with and one cache directory is the whole of that
/// configuration. See "The hand-offs" in this package's AGENTS.md.
class AndroidFileHandoff implements FileHandoff {
  AndroidFileHandoff() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel("agent_chat/files");

  final _arrived = StreamController<void>.broadcast();

  /// Asked once. `path_provider` sends a platform message per call, and this is
  /// in front of every file the user taps.
  late final Future<String> _cache = getTemporaryDirectory().then(
    (dir) => dir.path,
  );

  @override
  Phrase? get fileManager => null;

  @override
  bool get canShare => true;

  @override
  Stream<void> get shareArrived => _arrived.stream;

  @override
  Future<void> reveal(String dir) async {}

  @override
  Future<void> open(String path) async {
    final staged = await _stage([path]);
    await _invoke<void>("open", {
      "path": staged.single,
      "mime": viewerMime(staged.single),
    });
  }

  @override
  Future<void> export(List<String> paths) async {
    if (paths.isEmpty) return;
    final staged = await _stage(paths);
    await _invoke<void>("share", {
      "paths": staged,
      "mime": staged.length == 1 ? viewerMime(staged.single) : "*/*",
    });
  }

  /// The staged copies, named but not read. `FilesChannel` hands over the
  /// directory it put them in, and each one is moved out of it when a workspace
  /// is picked — so nothing here holds a share's bytes, and reading the queue
  /// still empties it.
  @override
  Future<List<IncomingFile>> takeShare() async {
    final staged = await _invoke<List<Object?>>("takeShare") ?? const [];
    return [
      for (final entry in staged.cast<Map<Object?, Object?>>())
        IncomingStaged(entry["path"]! as String, entry["file"]! as String),
    ];
  }

  @override
  Future<Uint8List> readOpened(OpenedFile file) async => switch (file) {
    OpenedPath(:final path) => await File(path).readAsBytes(),
    OpenedContent(:final uri) => (await _channel.invokeMethod<Uint8List>(
      "readOpened",
      {"uri": uri.toString()},
    ))!,
  };

  /// The copies the share sheet and the viewer are handed. A folder becomes one
  /// zip, since an intent carries files; several files stay several, which is
  /// what `ACTION_SEND_MULTIPLE` is for. A selection may span folders: the
  /// zip names its members from the folder they share, and a file name
  /// already staged is staged again numbered.
  Future<List<String>> _stage(List<String> paths) async {
    final dir = await _emptyStagingDir();
    final folders = await Future.wait(paths.map(FileSystemEntity.isDirectory));
    if (folders.contains(true)) {
      final zip = p.join(dir, zipNameFor(paths));
      // Its own isolate, so a large file compressing does not hold up a frame.
      final base = commonFolder(paths);
      await Isolate.run(() => zipTo(zip, paths, base: base));
      return [zip];
    }
    final taken = <String>{};
    String nameFor(String path) {
      final name = p.basename(path);
      var staged = name;
      for (var n = 2; !taken.add(staged); n++) {
        staged = numberedName(name, n);
      }
      return staged;
    }

    final copies = [
      for (final path in paths) (path, p.join(dir, nameFor(path))),
    ];
    return Future.wait(
      copies.map((pair) async {
        await File(pair.$1).copy(pair.$2);
        return pair.$2;
      }),
    );
  }

  /// Emptied rather than added to: what was staged last time has been read by
  /// whatever it was shared with, and nothing else would ever clear it.
  Future<String> _emptyStagingDir() async {
    final dir = p.join(await _cache, "shared");
    final directory = Directory(dir);
    if (directory.existsSync()) await directory.delete(recursive: true);
    await directory.create(recursive: true);
    return dir;
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method == "shared") _arrived.add(null);
  }

  /// Logged rather than raised, the way `ForegroundService` does it: what the
  /// channel refuses is a share sheet that will not open, and the page says so.
  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      logFailure("files", "handing a file to the system failed", e);
    } on MissingPluginException catch (_) {}
    return null;
  }
}
