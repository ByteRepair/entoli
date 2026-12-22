import "dart:math";

import "package:flutter/foundation.dart";

enum TransferDirection { download, upload }

typedef CopyProgress = ({TransferDirection direction, int percent});

class CopyTransfers {
  final progress = ValueNotifier<Map<String, CopyProgress>>(const {});

  final _underWay = <String, _CopyTransfer>{};

  void start(
    String chatId,
    TransferDirection direction,
    Map<String, int> sizes,
  ) => _show(chatId, _underWay[chatId] = _CopyTransfer(direction, sizes));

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
  var _done = 0;

  late final _total = _sizes.values.fold(0, (sum, size) => sum + size);

  void crossed(String path, int bytes) {
    final size = _sizes[path];
    if (size == null) return;
    final now = min(bytes, size);
    _done += now - (_crossed[path] ?? 0);
    _crossed[path] = now;
  }

  CopyProgress get progress =>
      (direction: _direction, percent: _total == 0 ? 0 : _done * 100 ~/ _total);
}
