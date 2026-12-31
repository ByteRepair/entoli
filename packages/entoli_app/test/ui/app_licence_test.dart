import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/data/native_licence_data.dart";
import "package:entoli_app/ui/app_licence.dart";
import "package:entoli_core/view/theme.dart" show appTitle;

void main() {
  setUpAll(registerAppLicence);

  // About's row says "and its licence"; this is the licence it means.
  test("Entoli's own licence is on the licence page", () async {
    final ours = (await LicenseRegistry.licenses.toList())
        .where((l) => l.packages.contains(appTitle))
        .toList();
    expect(ours, hasLength(1));
    expect(
      ours.single.paragraphs.first.text,
      contains("GNU AFFERO GENERAL PUBLIC LICENSE"),
    );
  });

  test("the bundled native licences are on the licence page", () async {
    final names = {
      for (final licence in await LicenseRegistry.licenses.toList())
        ...licence.packages,
    };
    expect(names, contains("tinyasr/LICENSE"));
    expect(
      names,
      containsAll(bundledNativeLicences.map((entry) => entry.name)),
    );
  });
}
