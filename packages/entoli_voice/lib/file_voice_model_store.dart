import "dart:async";
import "dart:io";
import "dart:isolate";

import "package:archive/archive.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/model/workspace.dart";

/// Voice models in a directory of their own — see [VoiceModelStore].
class FileVoiceModelStore extends VoiceModelStore {
  FileVoiceModelStore(this.root, {required this.download});

  /// What fetches a model: the app's, which knows how it reaches the network.
  final StartDownload download;

  /// `<cacheDir>/models`. Holds `stt/` and `tts/` under it.
  final String root;

  /// Written last, and the whole of what "installed" means: a download killed
  /// halfway leaves files but no marker.
  static const _marker = ".complete";

  String directoryFor(VoiceModel model) => p.join(root, model.folder, model.id);

  @override
  Future<String?> directoryOf(VoiceModel model) async {
    final dir = directoryFor(model);
    return _isWhole(dir, model) ? dir : null;
  }

  bool _isWhole(String dir, VoiceModel? model) =>
      File(p.join(dir, _marker)).existsSync() &&
      (model?.requires ?? const []).every(
        (name) => File(p.join(dir, name)).existsSync(),
      );

  /// Read off the disk rather than off the catalog: a model the catalog has
  /// since renamed still takes up the space it takes up.
  @override
  Future<Set<String>> installed() async {
    final out = <String>{};
    for (final folder in voiceFolders) {
      final dir = Directory(p.join(root, folder));
      if (!dir.existsSync()) continue;
      await for (final entry in dir.list()) {
        if (entry is! Directory) continue;
        final id = p.basename(entry.path);
        if (_isWhole(entry.path, voiceModelById(id))) out.add(id);
      }
    }
    return out;
  }

  @override
  Future<void> delete(VoiceModel model) async {
    final dir = Directory(directoryFor(model));
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  /// The fetching and the giving up are [download]'s.
  @override
  Stream<DownloadProgress> install(VoiceModel model) => download(
    discard: () => delete(model),
    run: (run) async {
      // Whatever an earlier attempt left, under names we are about to write.
      await delete(model);
      final dir = Directory(directoryFor(model))..createSync(recursive: true);

      var received = 0;
      final total = model.bytes;
      run.report(DownloadProgress(received: 0, total: total));

      for (final download in model.downloads) {
        final target = switch (download) {
          VoiceFile(:final path) => p.join(dir.path, path),
          VoiceArchive() => p.join(dir.path, "_archive.tar.bz2"),
          VoiceGzip(:final path) => p.join(dir.path, "$path.gz"),
        };
        received += await run.fetch(
          url: download.url,
          to: target,
          total: total,
          done: received,
        );
        if (run.cancelled) return;
        final unpack = switch (download) {
          VoiceFile() => null,
          VoiceArchive() => () => _unpackOffThread(target, dir.path),
          VoiceGzip(:final path) => () => _gunzipOffThread(
            target,
            p.join(dir.path, path),
          ),
        };
        if (unpack != null) {
          run.report(
            DownloadProgress(received: received, total: total, unpacking: true),
          );
          await unpack();
          // A cancel during the unpack has closed the client the next fetch
          // would use.
          if (run.cancelled) return;
        }
      }
      if (run.cancelled) return;
      await File(p.join(dir.path, _marker)).writeAsString("");
    },
  );

  /// Off the UI thread: bz2 in Dart runs at about 8 MB/s. Its own method so the
  /// isolate closure captures these two strings and no stream controller, which
  /// an isolate cannot be sent.
  static Future<void> _unpackOffThread(String archive, String into) =>
      Isolate.run(() => _unpack(archive, into));

  /// Streamed, so a pack is never whole in memory twice; the `.gz` goes once
  /// spent.
  static Future<void> _gunzipOffThread(String gz, String to) =>
      Isolate.run(() async {
        await File(
          gz,
        ).openRead().transform(gzip.decoder).pipe(File(to).openWrite());
        File(gz).deleteSync();
      });

  /// bz2 to a tar beside it, then the tar's entries into [into] with each
  /// entry's first path segment dropped: the archives hold one top-level
  /// directory named after the model.
  static void _unpack(String archive, String into) {
    final tarPath = "$archive.tar";
    final input = InputFileStream(archive);
    final output = OutputFileStream(tarPath);
    try {
      BZip2Decoder().decodeStream(input, output);
    } finally {
      input.closeSync();
      output.closeSync();
    }
    // As soon as it is spent: compressed, tar and extracted together is near a
    // gigabyte on a phone.
    File(archive).deleteSync();

    final tar = InputFileStream(tarPath);
    try {
      for (final entry in TarDecoder().decodeStream(tar)) {
        final name = _strip(entry.name);
        if (name == null || !entry.isFile) continue;
        final file = File(p.join(into, name));
        file.parent.createSync(recursive: true);
        final sink = OutputFileStream(file.path);
        try {
          entry.writeContent(sink);
        } finally {
          sink.closeSync();
        }
      }
    } finally {
      tar.closeSync();
      File(tarPath).deleteSync();
    }
  }

  /// The entry's path without its top-level directory, or null where it names
  /// nothing under one. What is left goes through [safeRelativePath]: a tar
  /// entry is someone else's writing.
  static String? _strip(String name) {
    final parts = p.posix
        .split(name)
        .where((s) => s.isNotEmpty && s != ".")
        .toList();
    if (parts.length < 2) return null;
    return safeRelativePath(p.posix.joinAll(parts.skip(1)));
  }
}
