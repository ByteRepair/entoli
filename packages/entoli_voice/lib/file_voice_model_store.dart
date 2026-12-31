import "dart:async";
import "dart:io";
import "dart:isolate";

import "package:archive/archive.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/log.dart";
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
  Iterable<String> get recordRoots => [
    for (final folder in voiceFolders) p.join(root, folder),
  ];

  @override
  String get logTag => "voice";

  @override
  String idOf(VoiceModel model) => model.id;

  @override
  Map<String, Object?> encode(VoiceModel model) => model.toJson();

  /// The catalog's entry while it lists the id, so its fixes, new files,
  /// translated text and a pack's declared languages reach installs; the record
  /// only once it is dropped.
  @override
  VoiceModel decode(Object? json, String directory) {
    final record = (json! as Map).cast<String, Object?>();
    final id = record["id"] as String?;
    return (id == null ? null : catalogOrLegacyVoiceModel(id)) ??
        VoiceModel.fromJson(record);
  }

  bool _settled = false;

  /// Settled before the scan: once a lid is installed with no pack beside it,
  /// the list should not carry it.
  @override
  Set<String> rescan() {
    _settleLid();
    return super.rescan();
  }

  /// Packs installed before tinylid was the model's one file each kept a copy
  /// beside their `.tzf`: keep one in `stt/tinyasr/` and drop the rest. And a
  /// shared lid with no whole pack beside it — a first pack cancelled after it
  /// landed — goes.
  void _settleLid() {
    if (_settled) return;
    final stt = Directory(p.join(root, "stt"));
    if (!stt.existsSync()) return;
    try {
      bool whole(String dir, String file) =>
          File(p.join(dir, ModelRecords.marker)).existsSync() &&
          File(p.join(dir, file)).existsSync();
      final packs = [
        for (final dir in stt.listSync().whereType<Directory>())
          if (p.basename(dir.path).startsWith("tinyasr-")) dir,
      ];
      final model = Directory(p.join(stt.path, tinyAsrModelId));
      final shared = whole(model.path, TinyAsrModel.lidFile);
      if (packs.isEmpty) {
        if (shared) model.deleteSync(recursive: true);
        _settled = true;
        return;
      }
      // Only an installed pack's copy is whole; a killed download's is not.
      final copies = [
        for (final dir in packs)
          if (whole(dir.path, TinyAsrModel.lidFile))
            File(p.join(dir.path, TinyAsrModel.lidFile)),
      ];
      if (copies.isEmpty) {
        _settled = true;
        return;
      }
      if (!shared) {
        if (model.existsSync()) model.deleteSync(recursive: true);
        model.createSync(recursive: true);
        copies.first.renameSync(p.join(model.path, TinyAsrModel.lidFile));
        // The record is the scan's to write: a marker is all it needs.
        File(p.join(model.path, ModelRecords.marker)).writeAsStringSync("");
      }
      for (final copy in copies.skip(shared ? 0 : 1)) {
        copy.deleteSync();
      }
      _settled = true;
    } catch (e) {
      logFailure("voice", "could not settle TinyASR's tinylid", e);
    }
  }

  @override
  VoiceModel? describeUnrecorded(String id, String directory) =>
      catalogOrLegacyVoiceModel(id);

  @override
  bool holdsAll(VoiceModel model, String directory) => model.requires.every(
    (name) => fileSystem.file(p.join(directory, name)).existsSync(),
  );

  String directoryFor(VoiceModel model) => p.join(root, model.folder, model.id);

  /// Checked on disk too: the OS may clear the cache under the list.
  @override
  Future<String?> directoryOf(VoiceModel model) async {
    final dir = directoryFor(model);
    final whole =
        downloadedOfSync(model.id) != null &&
        fileSystem.file(p.join(dir, ModelRecords.marker)).existsSync() &&
        holdsAll(model, dir);
    return whole ? dir : null;
  }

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
