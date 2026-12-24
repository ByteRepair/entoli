import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/chat/widgets/strip_surface.dart";

import "../harness.dart";

void main() {
  testWidgets("a tap in a strip inks onto the wash, not the page under it", (
    tester,
  ) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    await app.pump(
      tester,
      Scaffold(
        body: StripSurface(
          child: InkWell(onTap: () {}, child: const SizedBox(height: 20)),
        ),
      ),
    );

    final ink = find.byType(InkWell);
    final wash = tester.widget<Material>(
      find.ancestor(of: ink, matching: find.byType(Material)).first,
    );
    expect(
      wash.color,
      Theme.of(tester.element(ink)).colorScheme.surfaceContainerHighest,
    );
  });
}
