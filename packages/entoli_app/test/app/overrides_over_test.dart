import "package:entoli_app/app_root.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

final _a = Provider((ref) => "a");
final _b = Provider((ref) => "b");

void main() {
  test("an app's override replaces the session's for the same provider", () {
    final container = ProviderContainer(
      overrides: overridesOver(
        [_a.overrideWithValue("app")],
        [_a.overrideWithValue("session"), _b.overrideWithValue("session")],
      ),
    );
    addTearDown(container.dispose);
    expect(container.read(_a), "app");
    expect(container.read(_b), "session");
  });
}
