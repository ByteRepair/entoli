import "dart:io";

import "package:file/file.dart" show FileSystem;
import "package:file/local.dart";
import "package:path/path.dart" as p;
import "package:http/http.dart" as http;
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/local_model_store.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/model_records.dart";

import "../download.dart";
import "model_format.dart";

/// A downloaded model in a directory of its own, outside the data directory —
/// see [LocalModelStore] for why that matters, and [ModelRecords] for how a
/// directory is listed. What the files mean is [format]'s.
class FileLocalModelStore extends LocalModelStore
    with ModelRecords<DownloadedModel> {
  FileLocalModelStore(this.root, {required this.format, this.client});

  /// Injected only by the tests, which have no socket to reach.
  final http.Client? client;

  /// `<cacheDir>/llm`, holding one directory per installed model.
  final String root;

  final ModelFormat format;

  @override
  FileSystem get fileSystem => const LocalFileSystem();

  @override
  Iterable<String> get recordRoots => [root];

  @override
  String get logTag => "llm";

  @override
  String idOf(DownloadedModel model) => model.id;

  @override
  Map<String, Object?> encode(DownloadedModel model) => model.toJson();

  @override
  DownloadedModel? decode(Object? json, String directory) =>
      DownloadedModel.fromJson(json, file: format.entry(directory));

  /// From the files' own header.
  @override
  DownloadedModel describeUnrecorded(String id, String directory) =>
      format.describe(id, directory);

  String directoryFor(String id) => p.join(root, id);

  @override
  Future<Set<String>> installed() async => rescan();

  @override
  Future<void> delete(String id) async {
    final dir = Directory(directoryFor(id));
    if (dir.existsSync()) await dir.delete(recursive: true);
    forget(id);
  }

  /// Checks, describes and records every file; fetching and giving up are
  /// [DownloadRun]'s.
  @override
  Stream<DownloadProgress> install(LocalModel model) => DownloadRun(
    client: client,
    discard: () => delete(model.id),
    run: (run) async {
      // Whatever an earlier attempt left: a partial file under a name we are
      // about to write.
      await delete(model.id);
      final directory = directoryFor(model.id);
      Directory(directory).createSync(recursive: true);

      final total = model.bytes;
      var done = 0;
      for (final file in model.files) {
        final to = p.join(directory, file.path);
        Directory(p.dirname(to)).createSync(recursive: true);
        final digest = await run.fetchHashed(
          url: file.url,
          to: to,
          total: total,
          done: done,
        );
        if (run.cancelled) return;
        // Weights are not a program: the publisher's sha256 only says the
        // download finished and arrived from the model it claims to be.
        final expected = file.sha256;
        if (expected != null && digest != expected.toLowerCase()) {
          throw StateError(
            "The download did not match what ${model.name} was checked to "
            "be, so nothing was kept.",
          );
        }
        done += file.bytes ?? await File(to).length();
      }

      final DownloadedModel downloaded;
      try {
        downloaded = format.describe(model.id, directory, model);
      } on FormatException catch (e) {
        throw StateError(
          "${model.name} is not a model this app can run: ${e.message}.",
        );
      }
      await recordInstalled(downloaded, directory);
    },
  ).stream;
}
