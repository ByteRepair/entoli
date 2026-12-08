import "dart:async";

import "package:entoli_core/model/chat_card_states.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";

void main() {
  test("a move made while the first load is in flight is kept, and two "
      "quick moves both count", () async {
    final store = FakeChatStore();
    final told = <CardStates>[];
    final cards = ChatCardStates(store, (_, states) => told.add(states));

    final loading = cards.of("c1");
    final first = cards.move("c1", "a", {"page": 1});
    final second = cards.move("c1", "b", {"page": 2});
    await (loading, first, second).wait;

    final now = await cards.of("c1");
    expect(now.of("a"), {"page": 1});
    expect(now.of("b"), {"page": 2});
    expect(told, hasLength(2));
  });

  test("a chat forgotten before its save writes nothing", () async {
    final store = FakeChatStore();
    final cards = ChatCardStates(store, (_, _) {});
    await cards.move("c1", "a", {"page": 1});

    cards.forget("c1");
    await cards.save();

    expect(store.cardStates, isEmpty);
  });

  test("an unloaded chat is written, then read back from disk", () async {
    final store = FakeChatStore();
    final cards = ChatCardStates(store, (_, _) {});
    await cards.move("c1", "a", {"page": 1});

    await cards.unload("c1");
    expect(store.cardStates["c1"]?.of("a"), {"page": 1});

    store.cardStates["c1"] = CardStates.none;
    expect((await cards.of("c1")).of("a"), isNull);
  });

  test("a move landing while an unload writes is kept", () async {
    final store = _GatedStore();
    final cards = ChatCardStates(store, (_, _) {});
    await cards.move("c1", "a", {"page": 1});

    final unloading = cards.unload("c1");
    await cards.move("c1", "a", {"page": 2});
    store.gate.complete();
    await unloading;

    expect((await cards.of("c1")).of("a"), {"page": 2});
  });

  test("a move that would put sm.json past its limit is refused", () {
    final big = {"s": "x" * CardStates.maxBytes};

    expect(CardStates.none.moved("a", big), isNull);
    expect(CardStates.none.moved("a", {"page": 1}), isNotNull);
  });
}

/// Holds every write until [gate] completes.
class _GatedStore extends FakeChatStore {
  final gate = Completer<void>();

  @override
  Future<void> saveCardStates(String chatId, CardStates states) async {
    await gate.future;
    await super.saveCardStates(chatId, states);
  }
}
