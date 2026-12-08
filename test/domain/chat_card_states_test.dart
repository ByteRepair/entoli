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

  test("a move that would put sm.json past its limit is refused", () {
    final big = {"s": "x" * CardStates.maxBytes};

    expect(CardStates.none.moved("a", big), isNull);
    expect(CardStates.none.moved("a", {"page": 1}), isNotNull);
  });
}
