import "dart:typed_data";

import "package:agent_chat/data/sync/resource_transfers.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("a run past its limit is dropped, and what follows ignored", () async {
    final progress = <int>[];
    final incoming =
        IncomingResource("peer", maxBytes: 4, onProgress: progress.add)
          ..add(Uint8List(3), done: false)
          ..add(Uint8List(2), done: false)
          ..add(Uint8List(1), done: true);

    expect(await incoming.whole.future, isNull);
    expect(progress, [3]);
  });

  test("a run up to its limit is kept whole", () async {
    final incoming = IncomingResource("peer", maxBytes: 4)
      ..add(Uint8List.fromList([1, 2, 3]), done: false)
      ..add(Uint8List.fromList([4]), done: true);

    expect(await incoming.whole.future, [1, 2, 3, 4]);
  });
}
