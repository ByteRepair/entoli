import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";

import "../harness.dart";

void main() {
  late AppConfig config;

  setUp(() {
    config = tempConfig();
    // A project's settings sit in the project, which a fresh config has not
    // made yet.
    Directory(config.projectDir(project: "work")).createSync(recursive: true);
  });

  const at = SettingAddress.project(SettingsOrigin.here, project: "work");

  ProjectSettings load() =>
      settingsIn(config).projectAt(at.origin, project: at.project);
  String? file() =>
      config.documents.read(config.projectSettingsFile(project: "work"));

  test("defaults write nothing and absent keys load as inherit", () async {
    await settingsIn(
      config,
    ).writeAll((ProjectSettings()..environment = {}).doc, at);
    expect(file(), isNot(contains("/src/app")));
    expect(load().projectFolder, isNull);
    final loaded = load();
    expect(loaded.environment, isNull);
    expect(loaded.omada, false);
    expect(loaded.omadaOrdering, isNull);
    expect(loaded.turnMaxSteps, isNull);
    expect(loaded.description, isNull);
  });

  test("a value of the wrong shape is dropped, not the file", () async {
    await config.documents.write(
      config.projectSettingsFile(project: "work"),
      '{"omada": true, "omadaOrdering": "sideways", "environment": {"PORT": 8080}}',
    );
    final loaded = load();
    expect(loaded.omada, true);
    expect(loaded.omadaOrdering, isNull);
    expect(loaded.environment, isNull);
  });

  test("the project folder round-trips and clears to nothing", () async {
    await settingsIn(
      config,
    ).putAll({SettingKeys.projectFolder: "/src/app"}, at);
    expect(load().projectFolder, "/src/app");
    await settingsIn(config).putAll({SettingKeys.projectFolder: null}, at);
    expect(file(), isNot(contains("/src/app")));
    expect(load().projectFolder, isNull);
  });
}
