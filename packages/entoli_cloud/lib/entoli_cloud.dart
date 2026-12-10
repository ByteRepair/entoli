/// The user's iCloud as the core's [CloudBoard], over the Pigeon contract in
/// `pigeons/cloud.dart`. See `lib/AGENTS.md`.
library;

import "package:entoli_core/model/sync/cloud_board.dart";

import "src/cloud_contract.g.dart";

/// The board, or null where this build is not signed for one.
Future<CloudBoard?> openCloudBoard() async {
  final native = NativeCloudBoard();
  return await native.isSupported() ? _CloudKitBoard(native) : null;
}

class _CloudKitBoard implements CloudBoard, NativeCloudBoardEvents {
  _CloudKitBoard(this._native);

  final NativeCloudBoard _native;
  Future<void> Function()? _onChanged;

  @override
  Future<void> listen(Future<void> Function() onChanged) async {
    _onChanged = onChanged;
    NativeCloudBoardEvents.setUp(this);
    await _native.listen();
  }

  @override
  Future<void> changed() async => _onChanged?.call();

  @override
  Future<Map<String, String>> read() => _native.read();

  @override
  Future<void> post(String name, String text) => _native.post(name, text);

  @override
  Future<void> takeDown(String name) => _native.takeDown(name);
}
