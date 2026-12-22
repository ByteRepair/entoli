import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter_markdown_plus/flutter_markdown_plus.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/view/chat/widgets/reply_style.dart";
import "package:entoli_core/view/fonts.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// The sheet as a reply is drawn with: a bare `ThemeData` has no text sizes.
  Future<MarkdownStyleSheet> sheetOf(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
  }) async {
    await app.pump(tester, const SizedBox(), brightness: brightness);
    return replyStyleSheet(Theme.of(tester.element(find.byType(SizedBox))));
  }

  // `fromTheme` leaves inline code without a background in M3, and mono runs
  // wider at an equal size.
  testWidgets("inline code is a bundled face on a surface, set smaller", (
    tester,
  ) async {
    final sheet = await sheetOf(tester);

    expect(sheet.code?.fontFamily, monoFamily);
    // Translucent, so the selection highlight painted under it shows.
    expect(sheet.code!.backgroundColor!.a, lessThan(1));
    expect(sheet.code!.fontSize, lessThan(sheet.p!.fontSize!));
  });

  group("headings", () {
    // `fromTheme` gives h4 down `bodyLarge`: body size with no weight on it.
    testWidgets("every level is set apart by weight, the smallest included", (
      tester,
    ) async {
      final sheet = await sheetOf(tester);

      final body = sheet.p!.fontWeight ?? FontWeight.normal;
      for (final h in [
        sheet.h1!,
        sheet.h2!,
        sheet.h3!,
        sheet.h4!,
        sheet.h5!,
        sheet.h6!,
      ]) {
        expect(h.fontWeight!.value, greaterThan(body.value));
      }
    });

    // A heading belongs to what follows it, so the air goes above.
    testWidgets("are given room above and none below", (tester) async {
      final sheet = await sheetOf(tester);

      for (final pad in <EdgeInsets>[
        sheet.h1Padding!,
        sheet.h2Padding!,
        sheet.h3Padding!,
        sheet.h4Padding!,
      ]) {
        expect(pad.top, greaterThan(0));
        expect(pad.bottom, 0);
      }
    });
  });

  // A filled box shrinks to its text; a bar alone reads at any width.
  testWidgets("a quote is a bar, not a box, its text quieter", (tester) async {
    final sheet = await sheetOf(tester);
    final scheme = Theme.of(tester.element(find.byType(SizedBox))).colorScheme;
    final quote = sheet.blockquoteDecoration! as BoxDecoration;

    expect(quote.color, isNull);
    expect(quote.borderRadius, isNull);
    final border = quote.border! as Border;
    expect(border.left.width, greaterThan(0));
    expect(border.top, BorderSide.none);
    expect(sheet.blockquote!.color, scheme.onSurfaceVariant);
  });

  // The OFL asks for the licence to travel with the font; the name is asserted
  // so a pair swapped in fonts.dart cannot pass. The asset is read lazily, so
  // an undeclared file would say nothing until a licence page opens.
  testWidgets("the bundled fonts' licences are registered and readable", (
    tester,
  ) async {
    registerBundledFontLicences();

    final all = await LicenseRegistry.licenses.toList();
    for (final (family, name) in const [
      ("RobotoMono", "Roboto Mono"),
      ("PlayfairDisplay", "Playfair Display"),
      ("SourceSerif4", "Source Serif 4"),
      ("Inter", "Inter"),
    ]) {
      final ours = all.where((l) => l.packages.contains(family)).toList();

      expect(ours, hasLength(1), reason: family);
      final text = ours.single.paragraphs.map((p) => p.text).join("\n");
      expect(text, contains(name), reason: family);
      expect(text, contains("SIL OPEN FONT LICENSE"), reason: family);
    }
  });
}
