import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/app/chat_find.dart";

void main() {
  test("opening and closing keeps the query", () {
    final find = ChatFind();
    expect(find.open, isFalse);
    find.openFind();
    expect(find.open, isTrue);
    find.setQuery("widget");
    find.close();
    expect(find.open, isFalse);
    expect(find.query, "widget");
    expect(find.current, -1);
    find.openFind();
    expect(find.query, "widget");
  });

  test("opening while open asks for the focus instead of closing", () {
    final find = ChatFind();
    find.openFind();
    final tick = find.focusTick;
    find.openFind();
    expect(find.open, isTrue);
    expect(find.focusTick, tick + 1);
    find.toggle();
    expect(find.open, isFalse);
  });

  test("a new query drops the pick", () {
    final find = ChatFind();
    find.setQuery("a");
    find.setCurrent(2);
    expect(find.current, 2);
    find.setQuery("ab");
    expect(find.current, -1);
  });

  test("stepping wraps both ways and does nothing with no matches", () {
    final find = ChatFind();
    find.next(3);
    expect(find.current, 0);
    find.previous(3);
    expect(find.current, 2);
    find.next(3);
    expect(find.current, 0);
    find.setCurrent(2);
    find.next(3);
    expect(find.current, 0);
    find.next(0);
    expect(find.current, -1);
  });
}
