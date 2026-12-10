import "package:entoli_core/model/l10n/translation.dart";
import "dart:io";

import "package:flutter/services.dart";
import "package:url_launcher/url_launcher.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/file_handoff.dart";

/// iOS, whose file manager is the Files app: the workspaces are there through
/// the Runner's File Provider extension, and `FilesChannel.swift` opens Files
/// at the folder. A file opens the way a desktop's does, and there is no share
/// sheet here yet. See "The workspaces in the Files app" in ios/AGENTS.md.
class IosFileHandoff implements FileHandoff {
  const IosFileHandoff();

  static const channel = MethodChannel("agent_chat/files");

  @override
  Phrase get fileManager => Phrase((tr) => tr.model.filesApp);

  @override
  bool get canShare => false;

  @override
  Future<void> open(String path) async {
    await launchUrl(Uri.file(path), mode: LaunchMode.externalApplication);
  }

  @override
  Future<void> reveal(String dir) async {
    try {
      await channel.invokeMethod<void>("reveal", {"path": dir});
    } on PlatformException catch (e) {
      logFailure("files", "opening Files failed", e);
    }
  }

  @override
  Future<void> export(List<String> paths) async {}

  @override
  Future<List<IncomingFile>> takeShare() async => const [];

  @override
  Future<Uint8List> readOpened(OpenedFile file) async {
    if (file is! OpenedPath) throw UnsupportedError("only Android opens a URI");
    final opened = File(file.path);
    final bytes = await opened.readAsBytes();
    // Opened from another app, it was copied into the Inbox for Entoli alone.
    if (file.path.contains("/Documents/Inbox/")) {
      try {
        await opened.delete();
      } catch (e) {
        logFailure("files", "an opened file's Inbox copy stayed", e);
      }
    }
    return bytes;
  }

  @override
  Stream<void> get shareArrived => const Stream.empty();
}
