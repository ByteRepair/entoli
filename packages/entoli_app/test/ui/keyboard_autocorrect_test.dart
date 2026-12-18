import "package:entoli_core/transcript/editor_preferences.dart";
import "package:entoli_core/view/widgets/document_view.dart";
import "package:entoli_core/view/widgets/editor_typing.dart";
import "package:entoli_core/view/widgets/keyboard_autocorrect.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:re_editor/re_editor.dart";

/// What the platform is sent, as [AutocorrectMessenger] passes it on.
class _Platform extends BinaryMessenger {
  final sent = <MethodCall>[];

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    sent.add(const JSONMethodCodec().decodeMethodCall(message));
    return null;
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) async {}
}

void main() {
  final phones = TargetPlatformVariant(const {
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  Future<ProviderContainer> edit(
    WidgetTester tester, {
    EditorTyping typing = const PreferredTyping(),
  }) async {
    final text = CodeLineEditingController.fromText("words");
    addTearDown(text.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: DocumentEditor(
              controller: text,
              name: "notes.txt",
              markdown: false,
              editing: true,
              typing: typing,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(DocumentEditor)),
    );
  }

  /// Whether a keyboard the focused field asked for now would correct.
  bool corrects() {
    final platform = _Platform();
    AutocorrectMessenger(platform).send(
      SystemChannels.textInput.name,
      const JSONMethodCodec().encodeMethodCall(
        const MethodCall("TextInput.setClient", [
          1,
          {"autocorrect": false},
        ]),
      ),
    );
    final [client, keyboard as Map] = platform.sent.single.arguments as List;
    expect(client, 1);
    return keyboard["autocorrect"] as bool;
  }

  testWidgets("a file's keyboard corrects where the user turned it on", (
    tester,
  ) async {
    final container = await edit(tester);
    expect(corrects(), isFalse);

    container.read(editorPreferencesProvider.notifier).toggleAutocorrect();
    await tester.pumpAndSettle();
    expect(corrects(), isTrue);
  }, variant: phones);

  testWidgets("a message's always does", (tester) async {
    await edit(tester, typing: const ComposerTyping());
    expect(corrects(), isTrue);
  }, variant: phones);

  testWidgets("a desktop's never does", (tester) async {
    await edit(tester, typing: const ComposerTyping());
    expect(corrects(), isFalse);
  }, variant: TargetPlatformVariant.desktop());
}
