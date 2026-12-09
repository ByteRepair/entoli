import "package:flutter/services.dart";

import "shared_backup.dart";

/// iOS: the Runner's share sheet, which has Save to Files beside AirDrop and
/// the rest. Not `IosFileHandoff.export`, since iOS takes no file shared in
/// and that port's `canShare` claims both ways. `FilesChannel.swift` answers
/// once the sheet is done with the file, so the copy outlives the sheet.
class IosBackup extends HandedOffBackup {
  const IosBackup();

  static const channel = MethodChannel("agent_chat/files");

  @override
  Future<bool> send(String path) async =>
      await channel.invokeMethod<bool>("export", {"path": path}) ?? false;
}
