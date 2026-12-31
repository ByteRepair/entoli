import "dart:async";
import "dart:io";
import "dart:isolate";

import "package:archive/archive.dart";
import "package:file/file.dart" show FileSystem;
import "package:file/local.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/model_records.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/model/workspace.dart";

/// Voice models in a directory of their own — see [VoiceModelStore]. Listed
/// by their records, so one the catalog drops still runs until deleted.
class FileVoiceModelStore extends VoiceModelStore
    with ModelRecords<VoiceModel> {
  FileVoiceModelStore(this.root, {required this.download});

  /// What fetches a model: the app's, which knows how it reaches the network.
  final StartDownload download;

  /// `<cacheDir>/models`. Holds `stt/` and `tts/` under it.
  final String root;

  @override
  FileSystem get fileSystem => const LocalFileSystem();

  @override
  Iterable<String> get recordRoots => [
    for (final folder in voiceFolders) p.join(root, folder),
  ];

  @override
  String get logTag => "voice";

  @override
  String idOf(VoiceModel model) => model.id;

  @override
  Map<String, Object?> encode(VoiceModel model) => model.toJson();

  /// The catalog's entry while it lists the id, so its fixes, new files and
  /// translated text reach installs; the record only once it is dropped.
  @override
  VoiceModel decode(Object? json, String directory) {
    final record = (json! as Map).cast<String, Object?>();
    return voiceModelById(record["id"] as String?) ??
        VoiceModel.fromJson(record);
  }

  @override
  VoiceModel? describeUnrecorded(String id, String directory) =>
      voiceModelById(id) ??
      legacyVoiceModels.where((m) => m.id == id).firstOrNull;

  @override
  bool holdsAll(VoiceModel model, String directory) => model.requires.every(
    (name) => File(p.join(directory, name)).existsSync(),
  );

  String directoryFor(VoiceModel model) => p.join(root, model.folder, model.id);

  /// Checked on disk too: the OS may clear the cache under the list.
  @override
  Future<String?> directoryOf(VoiceModel model) async {
    final dir = directoryFor(model);
    if (downloadedOfSync(model.id) == null ||
        !File(p.join(dir, ModelRecords.marker)).existsSync() ||
        !holdsAll(model, dir)) {
      return null;
    }
    return dir;
  }

  @override
  Future<Set<String>> installed() async => rescan();

  @override
  Future<void> delete(VoiceModel model) async {
    final dir = Directory(directoryFor(model));
    if (dir.existsSync()) await dir.delete(recursive: true);
    forget(model.id);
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
        if (download is! VoiceFile) {
          run.report(
            DownloadProgress(received: received, total: total, unpacking: true),
          );
          await switch (download) {
            VoiceGzip(:final path) => _gunzipOffThread(
              target,
              p.join(dir.path, path),
            ),
            _ => _unpackOffThread(target, dir.path),
          };
          // A cancel during the unpack has closed the client the next fetch
          // would use.
          if (run.cancelled) return;
        }
      }
      if (run.cancelled) return;
      await recordInstalled(model, dir.path);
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
