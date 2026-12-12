import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_pages.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("each category's page is that category's", () {
    for (final category in SettingsCategory.values) {
      expect(settingsPageOf(category).category, category);
    }
  });
}
