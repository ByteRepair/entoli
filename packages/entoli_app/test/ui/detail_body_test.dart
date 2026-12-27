import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/view/chat/activity/section_body.dart";
import "package:entoli_core/view/chat/widgets/message_text.dart"
    show MarkdownMessageText;
import "package:entoli_core/view/fonts.dart" show monoFamily;

void main() {
  Future<void> pump(WidgetTester tester, Widget body) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));

  testWidgets("prose is set as the chat's markdown", (tester) async {
    await pump(
      tester,
      const DetailBodyView(DetailProse("The **handover** so far.")),
    );
    expect(find.byType(MarkdownMessageText), findsOneWidget);
    expect(find.textContaining("handover", findRichText: true), findsOneWidget);
  });

  testWidgets("output is set apart in the monospace block", (tester) async {
    await pump(tester, const DetailBodyView(DetailOutput("raw line\n")));
    // The newline output ends on would draw as a blank line under it.
    final text = tester.widget<Text>(find.text("raw line"));
    expect(text.style?.fontFamily, monoFamily);
  });

  testWidgets("plain text is body text, and red when it is an error", (
    tester,
  ) async {
    await pump(
      tester,
      const Column(
        children: [
          DetailBodyView(DetailText("an outcome")),
          DetailBodyView(DetailText("a failure"), isError: true),
        ],
      ),
    );
    final context = tester.element(find.byType(DetailBodyView).first);
    final plain = tester.widget<Text>(find.text("an outcome"));
    final error = tester.widget<Text>(find.text("a failure"));
    expect(plain.style?.fontFamily, isNot(monoFamily));
    expect(error.style?.color, Theme.of(context).colorScheme.error);
  });
}
