import "ios_file_handoff.dart";
import "shared_backup.dart";

/// iOS: the Runner's share sheet, which has Save to Files. See "A backup's way
/// out" in AGENTS.md for why it is not `IosFileHandoff.export`.
class IosBackup extends HandedOffBackup {
  const IosBackup();

  @override
  Future<bool> send(String path) async {
    final args = {"path": path};
    return await IosFileHandoff.channel.invokeMethod<bool>("export", args) ??
        false;
  }
}
