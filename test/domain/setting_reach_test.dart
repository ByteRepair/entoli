import "dart:io";

import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:flutter_test/flutter_test.dart";

/// How far each setting reaches, whether it leaves the device, and what a
/// query at a device that is away answers from: said in the declaration, so a
/// new key picks a side of each line once.
void main() {
  final source = File(
    "packages/entoli_core/lib/model/settings/keys.dart",
  ).readAsStringSync();

  final declarations = [
    for (final block in RegExp(
      r"^  static const \w+ = (?:Defaulted)?Setting<.*?\n  \);",
      multiLine: true,
      dotAll: true,
    ).allMatches(source))
      (
        key:
            RegExp(
              r'^\s+"([^"]+)"',
              multiLine: true,
            ).firstMatch(block.group(0)!)?.group(1) ??
            "",
        reach: RegExp(
          r"reach: SettingReach\.(\w+)",
        ).firstMatch(block.group(0)!)?.group(1),
        sync: !block.group(0)!.contains("sync: false"),
        away: RegExp(
          r"away: SettingAway\.(\w+)",
        ).firstMatch(block.group(0)!)?.group(1),
        scoped: block.group(0)!.contains("scopes:"),
      ),
  ];

  Set<String> keysWhere(
    bool Function(
      ({String key, String? reach, bool sync, String? away, bool scoped}) d,
    )
    test,
  ) => {
    for (final declaration in declarations)
      if (test(declaration)) declaration.key,
  };

  test("every declaration states how far it reaches and whether it syncs", () {
    expect(declarations, isNotEmpty);
    expect([
      for (final (key: key, :reach, sync: _, away: _, scoped: _)
          in declarations)
        if (reach == null) key,
    ], isEmpty);
  });

  // Settings > Sync, and what only names the machine doing the syncing.
  test("what never leaves this device", () {
    expect(keysWhere((d) => !d.sync), {
      "deviceName",
      "syncRelayUrl",
      "syncAutoConnect",
      "icloudSync",
      "syncKeepAlive",
      "keepChatsOffline",
      "syncMcpServers",
      "turnUrl",
      "turnUsername",
      "turnRetries",
      "environment",
      "providerAliases",
    });
  });

  // Published so another device reads it, changed only where it lives.
  test("what another device reads but may not write", () {
    expect(
      keysWhere((d) => d.sync && d.reach == SettingReach.thisDevice.name),
      {
        "mcpServers",
        "mcpServersOff",
        "approveMode",
        "permissions",
        "writableDirs",
        "projectFolder",
        "sandbox",
        "sandboxTemps",
        "sandboxCaches",
        "sandboxToolchains",
        "sandboxGit",
        "appTheme",
        "language",
        "editor",
        "showAdvanced",
        "showCommandChips",
        "showChapterRailButton",
        "combinedProjectView",
        "assistantProject",
        "assistantView",
        "autoUpdate",
        "updateIndicators",
        "licenceAccepted",
        "providerSet",
        "rootfsId",
        "maxLocalModels",
        "localModelDevice",
        "localModelContext",
        "localModelPrefill",
        "localModelThreads",
        "localModelKvCachePrompts",
        "agentBrowser",
        "agentBrowserVisible",
        "agentBrowserIdle",
        "voiceLanguage",
        "voiceTouchToSpeak",
      },
    );
  });

  test("what is not guessed stale when its device is away", () {
    expect(keysWhere((d) => d.away == SettingAway.defaulted.name), {
      "mcpServers",
      "mcpServersOff",
      "environment",
      "approveMode",
      "permissions",
      "writableDirs",
      "projectFolder",
      "sandbox",
      "sandboxTemps",
      "sandboxCaches",
      "sandboxToolchains",
      "sandboxGit",
      "rootfsId",
      "maxLocalModels",
      "localModelDevice",
      "localModelContext",
      "localModelPrefill",
      "localModelThreads",
      "localModelKvCachePrompts",
    });
  });

  test("every declaration is one the schema knows by key", () {
    expect(
      {for (final setting in SettingKeys.all) setting.key},
      {for (final declaration in declarations) declaration.key},
    );
    expect(
      SettingKeys.all.map((s) => s.key).toSet(),
      hasLength(SettingKeys.all.length),
    );
    expect(SettingKeys.byKey.keys.toSet(), {
      for (final setting in SettingKeys.all) setting.key,
    });
  });
}
