import "dart:math";

import "package:flutter/foundation.dart";

enum TransferDirection { download, upload }

/// How far a kept chat's files have got, between its device and this one.
typedef CopyProgress = ({TransferDirection direction, int percent});

/// The chats kept here whose files are crossing now, each with how far it
/// has got.
class CopyTransfers {
  final progress = ValueNotifier<Map<String, CopyProgress>>(const {});

  final _underWay = <String, _CopyTransfer>{};

  /// [chatId]'s files start to cross, of these [sizes] by their paths.
  void start(
    String chatId,
    TransferDirection direction,
    Map<String, int> sizes,
  ) => _show(chatId, _underWay[chatId] = _CopyTransfer(direction, sizes));

  /// [bytes] of the file at [path] have crossed so far.
  void crossed(String chatId, String path, int bytes) {
    final transfer = _underWay[chatId];
    if (transfer == null) return;
    transfer.crossed(path, bytes);
    _show(chatId, transfer);
  }

  void end(String chatId) {
    if (_underWay.remove(chatId) == null) return;
    progress.value = {...progress.value}..remove(chatId);
  }

  void _show(String chatId, _CopyTransfer transfer) {
    final now = transfer.progress;
    if (progress.value[chatId] == now) return;
    progress.value = {...progress.value, chatId: now};
  }
}

class _CopyTransfer {
  _CopyTransfer(this._direction, this._sizes);

  final TransferDirection _direction;
  final Map<String, int> _sizes;
  final _crossed = <String, int>{};

  late final _total = _sizes.values.fold(0, (sum, size) => sum + size);

  void crossed(String path, int bytes) {
    final size = _sizes[path];
    if (size != null) _crossed[path] = min(bytes, size);
  }

  CopyProgress get progress {
    final done = _crossed.values.fold(0, (sum, bytes) => sum + bytes);
    return (
      direction: _direction,
      percent: _total == 0 ? 0 : done * 100 ~/ _total,
    );
  }
}
