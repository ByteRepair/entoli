import "dart:io";

import "package:entoli_core/model/settings/keys.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  // What reaches another device is said of each, never assumed.
  test("every setting a project or a chat holds says how far it reaches", () {
    final declared = RegExp(r"\bscopes:")
        .allMatches(
          File(
            "packages/entoli_core/lib/model/settings/keys.dart",
          ).readAsStringSync(),
        )
        .length;
    expect(SettingKeys.overrides.toSet(), hasLength(declared));
    expect([
      for (final setting in SettingKeys.overrides)
        if (setting.reach == null) setting.key,
    ], isEmpty);
  });
}
