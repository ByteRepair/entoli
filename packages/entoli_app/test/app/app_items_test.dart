import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/app/app_items.dart";
import "package:entoli_core/model/availability.dart";

void main() {
  const facts = (
    front: true,
    chatOpen: false,
    livesElsewhere: false,
    pinned: false,
    running: false,
    sidebarShown: true,
    hasWorkspace: true,
    hasMemories: true,
    hasSettings: true,
    cephalon: false,
  );

  test("every action and destination is listed once", () {
    expect(appItems.toSet(), {...AppAction.values, ...Destination.values});
    expect(
      appItems.length,
      AppAction.values.length + Destination.values.length,
    );
  });

  // Where there is a menu bar it holds the keys, and the key handler stands
  // down: a keyed item the menus left out would answer no key at all.
  test("every item with keys is in the menus", () {
    expect([
      for (final item in appItems)
        if (item.key != null && !inAppMenus(item)) item.id,
    ], isEmpty);
  });

  test("a chat's items wait for a chat, and Stop for a turn", () {
    expect(availabilityOf(AppAction.pinChat, facts), isA<Unavailable>());
    expect(availabilityOf(AppAction.shareChat, facts), isA<Unavailable>());
    expect(availabilityOf(AppAction.stopTurn, facts), isA<Unavailable>());
    expect(availabilityOf(AppAction.newChat, facts), isA<Available>());
  });

  test("a paired device's chat is not moved or shared here", () {
    final elsewhere = (
      front: true,
      chatOpen: true,
      livesElsewhere: true,
      pinned: false,
      running: false,
      sidebarShown: true,
      hasWorkspace: true,
      hasMemories: true,
      hasSettings: true,
      cephalon: false,
    );
    expect(availabilityOf(AppAction.shareChat, elsewhere), isA<Unavailable>());
    expect(availabilityOf(AppAction.moveChat, elsewhere), isA<Unavailable>());
    expect(availabilityOf(AppAction.renameChat, elsewhere), isA<Available>());
  });

  test("only an item that is anywhere runs over a page", () {
    final covered = (
      front: false,
      chatOpen: true,
      livesElsewhere: false,
      pinned: false,
      running: true,
      sidebarShown: true,
      hasWorkspace: true,
      hasMemories: true,
      hasSettings: true,
      cephalon: false,
    );
    expect(availabilityOf(Destination.settings, covered), isA<Available>());
    expect(availabilityOf(AppAction.stopTurn, covered), isA<Unavailable>());
  });

  test("nothing runs while Cephalon is on", () {
    final driving = (
      front: true,
      chatOpen: true,
      livesElsewhere: false,
      pinned: false,
      running: true,
      sidebarShown: true,
      hasWorkspace: true,
      hasMemories: true,
      hasSettings: true,
      cephalon: true,
    );
    expect(availabilityOf(Destination.settings, driving), isA<Unavailable>());
    expect(availabilityOf(AppAction.newChat, driving), isA<Unavailable>());
  });

  test("a toggle is titled by which way it goes", () {
    expect(titleOf(Destination.toggleSidebar, facts).english, "Hide Sidebar");
    expect(
      titleOf(AppAction.pinChat, (
        front: true,
        chatOpen: true,
        livesElsewhere: false,
        pinned: true,
        running: false,
        sidebarShown: false,
        hasWorkspace: true,
        hasMemories: true,
        hasSettings: true,
        cephalon: false,
      )).english,
      "Unpin Chat",
    );
  });

  test("an id names its item", () {
    for (final item in appItems) {
      expect(appItemNamed(item.id), item);
    }
  });
}
