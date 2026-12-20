import "package:entoli_cephalon/src/linux/keys.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  group("a shortcut as a portal trigger", () {
    test("names the modifiers as xkbcommon does and the key by its keysym", () {
      expect(Keys.trigger("ctrl+alt+space"), "CTRL+ALT+space");
      expect(Keys.trigger("Shift+Cmd+K"), "SHIFT+CTRL+k");
      expect(Keys.trigger("ctrl+alt+enter"), "CTRL+ALT+Return");
      expect(Keys.trigger("alt+f12"), "ALT+F12");
      expect(Keys.trigger("ctrl+pageup"), "CTRL+Page_Up");
      expect(Keys.trigger("ctrl+,"), "CTRL+comma");
      expect(Keys.trigger("ctrl++"), "CTRL+plus");
    });

    test("names a modifier written twice once", () {
      expect(Keys.trigger("ctrl+control+a"), "CTRL+a");
    });

    test("refuses what it cannot name", () {
      expect(() => Keys.trigger("ctrl+hyper+a"), throwsArgumentError);
      expect(() => Keys.trigger("ctrl+launchpad"), throwsArgumentError);
      expect(() => Keys.trigger(""), throwsArgumentError);
    });
  });

  test("presses a combination's modifiers before its key", () {
    expect(Keys.keysyms("ctrl+c"), [0xffe3, 0x63]);
    expect(Keys.keysyms("enter"), [0xff0d]);
  });

  test("presses a modifier alone, a symbol and a key by its name", () {
    expect(Keys.keysyms("ctrl"), [0xffe3]);
    expect(Keys.keysyms("ctrl+shift"), [0xffe3, 0xffe1]);
    expect(Keys.keysyms("?"), [0x3f]);
    expect(Keys.keysyms("ctrl+minus"), [0xffe3, 0x2d]);
    expect(Keys.keysyms("arrowup"), [0xff52]);
  });

  test("types Latin-1 by code point and the rest offset", () {
    expect(Keys.keysymOf("A".codeUnitAt(0)), 0x41);
    expect(Keys.keysymOf(0xe9), 0xe9);
    expect(Keys.keysymOf(0x3b1), 0x010003b1);
    expect(Keys.keysymOf(0x0a), 0xff0d);
  });
}
