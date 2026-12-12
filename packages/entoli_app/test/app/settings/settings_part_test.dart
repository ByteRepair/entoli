import "package:entoli_app/app/settings/advanced.dart";
import "package:entoli_app/app/settings/settings_part.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/reader.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart"
    show ProviderListenable, ProviderOrFamily;
import "package:flutter_test/flutter_test.dart";

import "../../harness.dart";

final class _Reader implements SettingReader {
  const _Reader(this.container);

  final ProviderContainer container;

  @override
  T watch<T>(ProviderListenable<T> provider) => container.read(provider);

  @override
  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  @override
  void invalidate(ProviderOrFamily provider) => container.invalidate(provider);
}

class _Part with SettingsPart {
  const _Part(this.id, {this.parts = const [], this.canDo = true});

  @override
  final String id;

  @override
  final List<SettingsPart> parts;

  final bool canDo;

  @override
  bool supported(SettingReader reader) => canDo;
}

/// Leaves out the parts it names.
class _Named extends SettingsFilter {
  const _Named(this.ids);

  final Set<String> ids;

  @override
  SettingsVerdict judge(SettingsPart part, SettingReader reader) =>
      ids.contains(part.id)
      ? const SettingsVerdict.hidden()
      : const SettingsVerdict.shown();
}

const _environment = SettingsRow([AdvancedSetting(SettingKeys.environment)]);

void main() {
  late TestApp app;
  late SettingReader reader;

  setUp(() {
    app = TestApp.create(showAdvanced: null);
    reader = _Reader(app.container);
  });
  tearDown(() => app.dispose());

  test("a part the device cannot do is left out", () {
    expect(const _Part("a").verdict(reader).shown, isTrue);
    expect(const _Part("a", canDo: false).verdict(reader).shown, isFalse);
  });

  test(
    "an advanced part at its default goes, saying why, until shown",
    () async {
      final hidden = _environment.verdict(reader);
      expect(hidden.shown, isFalse);
      expect(hidden.notice, isNotNull);

      await app.container
          .read(appSettingsProvider.notifier)
          .put(SettingKeys.showAdvanced, true);
      expect(_environment.verdict(reader).shown, isTrue);
    },
  );

  test("a parent is drawn while one of its parts is", () {
    const empty = _Part("parent", parts: [_environment]);
    const one = _Part("parent", parts: [_environment, _Part("plain")]);
    expect(empty.verdict(reader).shown, isFalse);
    expect(one.verdict(reader).shown, isTrue);
  });

  test("a filter added to the list leaves out what it names", () {
    final container = ProviderContainer(
      parent: app.container,
      overrides: [
        settingsFiltersProvider.overrideWithValue(const [
          SupportedFilter(),
          AdvancedFilter(),
          _Named({"plain"}),
        ]),
      ],
    );
    addTearDown(container.dispose);
    final reader = _Reader(container);
    const parent = _Part("parent", parts: [_Part("plain")]);
    expect(const _Part("plain").verdict(reader).shown, isFalse);
    expect(parent.verdict(reader).shown, isFalse);
    expect(const _Part("other").verdict(reader).shown, isTrue);
  });

  test(
    "an action row is named by its action, so a filter can take it alone",
    () {
      final container = ProviderContainer(
        parent: app.container,
        overrides: [
          settingsFiltersProvider.overrideWithValue(const [
            _Named({"onDevice.addModel"}),
          ]),
        ],
      );
      addTearDown(container.dispose);
      final reader = _Reader(container);
      const add = SettingsRow([AdvancedAction("onDevice.addModel")]);
      const other = SettingsRow([AdvancedAction("other")]);
      expect(add.id, "onDevice.addModel");
      expect(add.verdict(reader).shown, isFalse);
      expect(other.verdict(reader).shown, isTrue);
    },
  );
}
