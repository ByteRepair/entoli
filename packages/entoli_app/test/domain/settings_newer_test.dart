import "dart:convert";

import "package:clock/clock.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/sync/data_merge.dart";
import "package:flutter_test/flutter_test.dart";

/// Which of two devices' settings is kept where their documents meet: the
/// later change to each, by the stamp it carries. See [mergeEveryDevice].
void main() {
  T at<T>(int hour, T Function() act) =>
      withClock(Clock.fixed(DateTime.utc(2026, 1, 1, hour)), act);

  final app = SettingsDocument(root: true, tracking: true);

  WireFields fieldsOf(SettingsDocument doc) => everyDeviceFields(doc, app: app);

  bool merge(
    SettingsDocument into,
    SettingsDocument from, {
    bool localWins = true,
    SettingScope scope = SettingScope.project,
  }) => mergeEveryDevice(
    into,
    fieldsOf(from),
    scope: scope,
    app: app,
    localWins: localWins,
  );

  test("each setting is the later change's, a clearing's included", () {
    final ours = at(1, () => ProjectSettings(omada: true, turnMaxSteps: 20));
    final theirs = ours.copy();
    at(2, () => theirs.omada = false);
    at(3, () => ours.turnMaxSteps = 60);

    expect(merge(ours.doc, theirs.doc), isTrue);
    expect(ours.omada, isFalse);
    expect(ours.turnMaxSteps, 60);
    expect(merge(ours.doc, theirs.doc), isFalse, reason: "taken already");
  });

  test("what was never changed gives way only where it yields", () {
    final ours = ProjectSettings.fromJson({"turnMaxSteps": 20});
    final theirs = ProjectSettings.fromJson({"turnMaxSteps": 40});
    expect(merge(ours.doc, theirs.doc), isFalse);
    expect(ours.turnMaxSteps, 20);
    merge(ours.doc, theirs.doc, localWins: false);
    expect(ours.turnMaxSteps, 40);
  });

  test("a model and its provider are kept together", () {
    final ours = at(1, () => ChatMeta(provider: "p1", model: "m1"));
    final theirs = ours.copy();
    at(2, () {
      ours
        ..provider = "p2"
        ..model = "m2";
    });
    // Another of the first provider's, which that leaves as it was.
    at(3, () => theirs.model = "m3");

    merge(ours.doc, theirs.doc, scope: SettingScope.chat);
    expect((ours.provider, ours.model), ("p1", "m3"));
  });

  test("setting what is already set is no change", () {
    final ours = at(1, () => ChatMeta(headless: true));
    final theirs = ours.copy();
    at(2, () => ours.headless = null);
    at(3, () => theirs.headless = true);
    expect(merge(ours.doc, theirs.doc, scope: SettingScope.chat), isFalse);
    expect(ours.headless, isNull);
  });

  test("when each was changed is kept through a save", () {
    final ours = at(2, () => ChatMeta(headless: true));
    final read = ChatMeta.fromJson(
      jsonDecode(jsonEncode(ours.toJson())) as Map<String, dynamic>,
    );
    expect(
      merge(
        read.doc,
        at(1, () => ChatMeta(headless: false)).doc,
        scope: SettingScope.chat,
      ),
      isFalse,
    );
    expect(read.headless, isTrue);
  });

  test("a grant is not shared", () {
    final ours = ChatMeta();
    merge(
      ours.doc,
      ChatMeta(writableDirs: ["/srv"]).doc,
      scope: SettingScope.chat,
      localWins: false,
    );
    expect(ours.isEmpty, isTrue);
  });

  test("an untimed offer fills a document that holds nothing", () {
    final ours = ProjectSettings.fromJson({});
    final theirs = ProjectSettings.fromJson({"turnMaxSteps": 40});
    expect(merge(ours.doc, theirs.doc), isTrue);
    expect(ours.turnMaxSteps, 40);
  });

  test("a key of another level is not merged into the document", () {
    final ours = ChatMeta().doc;
    final theirs = SettingsDocument(
      json: {"appTheme": "dark", "headless": true},
    );
    expect(
      merge(ours, theirs, scope: SettingScope.chat, localWins: false),
      isTrue,
    );
    expect(ours.has(SettingKeys.appTheme.key), isFalse);
    expect(ours.read(SettingKeys.headless), isTrue);
  });
}
