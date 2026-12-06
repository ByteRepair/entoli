import "package:entoli_core/agent/integrations/files/external_files_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:flutter/services.dart" show PlatformException;

import "external_files.g.dart";

/// External Files on iOS and Android, over one contract both answer: the
/// folders are iOS bookmarks and Android tree URIs, which only the platform
/// reads, and the platform's errors are worded here for the agent.
class PhoneFiles extends ExternalFilesIntegration {
  PhoneFiles([ExternalFilesApi? api]) : _api = api ?? ExternalFilesApi();

  final ExternalFilesApi _api;

  @override
  Future<PickedFolder?> pickFolder() async {
    final picked = await _api.pick();
    return picked == null
        ? null
        : PickedFolder(name: picked.name.replaceAll("/", "-"), ref: picked.ref);
  }

  @override
  Future<bool> opens(PickedFolder folder) => _api.opens(folder.ref);

  @override
  Future<List<ExternalEntry>> list(ExternalPath folder) => _at(
    folder,
    () async => [
      for (final entry in await _api.list(folder.folder.ref, folder.inside))
        ExternalEntry(
          name: entry.name,
          directory: entry.directory,
          size: entry.size,
          modified: switch (entry.modifiedMs) {
            final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
            null => null,
          },
        ),
    ],
  );

  @override
  Future<void> copyOut(ExternalPath from, String localPath) =>
      _at(from, () => _api.copyOut(from.folder.ref, from.inside, localPath));

  @override
  Future<void> copyIn(String localPath, ExternalPath to) =>
      _at(to, () => _api.copyIn(localPath, to.folder.ref, to.inside));

  /// [call] on [path], its failure said as what went wrong there.
  static Future<T> _at<T>(ExternalPath path, Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      if (e.code == "not-found") throw NothingAt(path);
      throw ToolArgError(switch (e.code) {
        "is-folder" => "$path is a folder.",
        "not-folder" => "$path, or a folder above it, is a file.",
        "unreachable" => "${path.folder.name} can no longer be opened.",
        _ => "$path: ${e.message ?? e.code}",
      });
    }
  }
}
