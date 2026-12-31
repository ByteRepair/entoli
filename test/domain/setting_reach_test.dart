import "dart:io";

import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:flutter_test/flutter_test.dart";

/// Whether each setting leaves the device, said in its declaration.
void main() {
  // Settings > Sync, and what only names the machine doing the syncing: a
  // key leaving this list starts crossing to other devices.
  test("what never leaves this device", () {
    expect(
      {
        for (final setting in SettingKeys.all)
          if (!setting.sync) setting.key,
      },
      {
        "deviceName",
        "syncRelayUrl",
        "syncAutoConnect",
        "icloudSync",
        "syncKeepAlive",
        "keepChatsOffline",
        "syncMcpServers",
        "turnUrl",
        "turnUsername",
        "environment",
        "providerAliases",
      },
    );
  });

  // A write's refusal reads `reach` alone, so a key that stays here must be
  // this device's own.
  test("a key that never leaves the device is its own", () {
    for (final setting in SettingKeys.all.where((s) => !s.sync)) {
      expect(setting.reach, SettingReach.thisDevice, reason: setting.key);
    }
  });

  test("every declaration is one the schema knows by key", () {
    final source = File(
      "packages/entoli_core/lib/model/settings/keys.dart",
    ).readAsStringSync();
    final declared = {
      for (final match in RegExp(
        r'^  static const \w+ = '
        r'(?:(?:Defaulted)?Setting<[^\n]*\n\s+|(?:String|Bool)Setting\(\s*)'
        r'"([^"]+)"',
        multiLine: true,
      ).allMatches(source))
        match.group(1)!,
    };
    expect(declared, isNotEmpty);
    expect({for (final setting in SettingKeys.all) setting.key}, declared);
    expect(
      SettingKeys.all.map((s) => s.key).toSet(),
      hasLength(SettingKeys.all.length),
    );
    expect(SettingKeys.byKey.keys.toSet(), {
      for (final setting in SettingKeys.all) setting.key,
    });
  });
}
