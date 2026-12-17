import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/app/composer.dart"
    show ComposerBinding, ComposerModel;
import "package:entoli_app/providers.dart" show filePickerProvider;
import "package:entoli_core/model/attachment_picker.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/quote.dart";
import "package:entoli_core/model/wired_skill.dart" show isCommand;
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/composer_controller.dart";
import "package:entoli_app/ui/chat/widgets/composer_embed.dart";
import "package:entoli_core/view/widgets/attachment_chip.dart";

import "../data/builtin/builtin_fakes.dart";
import "../fakes.dart";
import "../harness.dart";

void main() {
  late TestApp app;
  late ComposerModel model;
  final controller = ComposerController();
  final sent = <String>[];
  final sentAttachments = <List<Attachment>>[];
  final queued = <String>[];

  setUp(() {
    app = TestApp.create();
    model = ComposerModel(
      controller,
      pick: (kind) =>
          pickAttachments(app.container.read(filePickerProvider), kind),
    );
    controller.clear();
    queued.clear();
    sent.clear();
    sentAttachments.clear();
  });
  tearDown(() {
    model.dispose();
    app.dispose();
  });
  tearDownAll(controller.dispose);

  Future<void> pump(
    WidgetTester tester, {
    Key? key,
    EdgeInsets bars = EdgeInsets.zero,
    String? workspace,
    String? workspaceHome,
    bool agentSpeaking = false,
    bool Function(String text)? steers,
  }) => app.pump(
    tester,
    underSystemBars(
      bars,
      Scaffold(
        body: Composer(
          key: key,
          model: model,
          binding: ComposerBinding(
            agentSpeaking: agentSpeaking,
            onSend: (text, attachments) {
              sent.add(text);
              sentAttachments.add(attachments);
            },
            onQueue: (text, _) => queued.add(text),
            steers: steers ?? (text) => !isCommand(text),
            onAbort: () {},
            workspace: workspace,
            workspaceHome: workspaceHome,
          ),
        ),
      ),
    ),
  );

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await settleIo(tester);
  }

  /// The names the menu is offering, in order — the descriptions beside them
  /// carry no trigger character.
  List<String> menuItems(WidgetTester tester) => popupLabels(
    tester,
  ).nonNulls.where((s) => s.startsWith("/") || s.startsWith("@")).toList();

  // `/` offers skills and only at the start; `@` offers agents anywhere a word
  // starts. Each in name order, narrowed by what follows; nothing matching is
  // no menu.
  testWidgets("the menu offers what the typed trigger matches", (tester) async {
    await pump(tester);
    for (final (text, offered) in [
      ("/", ["/init", "/revert", "/review"]),
      ("/rev", ["/revert", "/review"]),
      ("/zzz", <String>[]),
      ("@", ["@build", "@explore"]),
      ("have @exp", ["@explore"]),
      ("see /rev", <String>[]),
    ]) {
      await type(tester, text);
      if (offered.isEmpty) {
        expect(find.byType(ListView), findsNothing, reason: text);
      } else {
        expect(menuItems(tester), offered, reason: text);
      }
    }
  });

  testWidgets("tapping an entry completes it and closes the menu", (
    tester,
  ) async {
    await pump(tester);
    await type(tester, "/rev");

    await tester.tap(find.text("/revert"));
    await settleIo(tester);

    expect(controller.text, "/revert ");
    expect(find.byType(ListView), findsNothing);
  });

  testWidgets("a completed mention keeps what came before it", (tester) async {
    await pump(tester);
    await type(tester, "ask @exp");

    await tester.tap(find.text("@explore"));
    await settleIo(tester);

    expect(controller.text, "ask @explore ");
  });

  testWidgets("arrows move the highlight and enter takes it", (tester) async {
    await pump(tester);
    await type(tester, "/");

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleIo(tester);

    expect(controller.text, "/revert ");
    expect(sent, isEmpty);
  });

  testWidgets("the highlight wraps past the end of the list", (tester) async {
    await pump(tester);
    await type(tester, "/");

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleIo(tester);

    expect(controller.text, "/review ");
  });

  testWidgets("escape closes the menu and hands enter back to the field", (
    tester,
  ) async {
    await pump(tester);
    await type(tester, "/rev");

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleIo(tester);
    expect(find.byType(ListView), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleIo(tester);
    expect(controller.text, "/rev");
  });

  // The test harness never turns a key event into typed text, so this can only
  // show that enter was left to the field, not the newline it produces there.
  testWidgets("with no menu open, enter belongs to the field", (tester) async {
    await pump(tester);
    await type(tester, "hello");

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleIo(tester);

    expect(controller.text, "hello");
    expect(sent, isEmpty);
  });

  testWidgets("with no menu open, tab indents the message", (tester) async {
    await pump(tester);
    await type(tester, "hello");

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settleIo(tester);

    expect(controller.text, "hello  ");
    expect(sent, isEmpty);
  });

  testWidgets("with the menu open, tab still takes the highlight", (
    tester,
  ) async {
    await pump(tester);
    await type(tester, "/rev");

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settleIo(tester);

    expect(controller.text, "/revert ");
  });

  testWidgets("ctrl+enter still sends", (tester) async {
    await pump(tester);
    await type(tester, "hello");

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleIo(tester);

    expect(sent, ["hello"]);
    expect(controller.text, isEmpty);
  });

  testWidgets("over a running turn, Send steers and the other button waits", (
    tester,
  ) async {
    await pump(tester, agentSpeaking: true);
    expect(find.byTooltip("Send after this turn (Alt+Enter)"), findsNothing);

    await type(tester, "after");
    await tester.tap(find.byTooltip("Send after this turn (Alt+Enter)"));
    await settleIo(tester);
    expect(queued, ["after"]);

    await type(tester, "now");
    await tester.tap(find.byIcon(Icons.send));
    await settleIo(tester);
    expect(sent, ["now"]);

    await type(tester, "also after");
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settleIo(tester);
    expect(queued, ["after", "also after"]);
  });

  testWidgets("no queue button where the room would queue the say anyway", (
    tester,
  ) async {
    await pump(
      tester,
      agentSpeaking: true,
      steers: (text) => !text.contains("@b"),
    );
    await type(tester, "@a and @b");
    expect(find.byTooltip("Send after this turn (Alt+Enter)"), findsNothing);
    expect(find.byTooltip("Send"), findsOneWidget);

    await type(tester, "just @a");
    expect(find.byTooltip("Send after this turn (Alt+Enter)"), findsOneWidget);
  });

  testWidgets("a message put back keeps its files, ahead of what came since", (
    tester,
  ) async {
    await pump(tester);
    await type(tester, "typed since");

    model.restore((
      text: "taken back",
      attachments: [
        Attachment(
          filename: "shot.png",
          mimeType: "image/png",
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
      ],
    ));
    await settleIo(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleIo(tester);

    expect(sent, ["taken back\ntyped since"]);
    expect(sentAttachments.single.single.filename, "shot.png");
  });

  group("quotes", () {
    Future<void> send(WidgetTester tester) async {
      await tester.tap(find.byTooltip("Send"));
      await settleIo(tester);
    }

    Future<void> quote(WidgetTester tester, String text, {String? handle}) {
      controller.append(QuoteEmbed(Quote(text, handle: handle)));
      return settleIo(tester);
    }

    // Quoted with nothing typed between, each is left a line to be answered
    // on later; sent, each is a blockquote a paragraph apart.
    testWidgets("stack a line apart and send as blockquotes", (tester) async {
      await pump(tester);
      await quote(tester, "one");
      await quote(tester, "two");

      expect(find.byType(QuoteCard), findsNWidgets(2));
      expect(controller.text.split("\n"), hasLength(4));
      await send(tester);
      expect(sent, ["> one\n\n> two"]);
    });

    // A line straight after a `>` line is more of the quote to markdown, so
    // the answer typed under the card is sent a blank line apart from it.
    testWidgets("send what is typed under one as a paragraph of its own", (
      tester,
    ) async {
      await pump(tester);
      await quote(tester, "one", handle: "@scout");
      await type(tester, "${controller.text}answer");

      expect(find.text("@scout"), findsOneWidget);
      await send(tester);
      expect(sent, ["> @scout\n>\n> one\n\nanswer"]);
    });

    testWidgets("the card's close button takes its quote out", (tester) async {
      await pump(tester);
      await quote(tester, "one");
      await quote(tester, "two");

      await tester.tap(find.byTooltip("Remove quote").first);
      await settleIo(tester);

      expect(find.byType(QuoteCard), findsOneWidget);
      await send(tester);
      expect(sent, ["> two"]);
    });

    // Reply is asking to write: the field takes the caret, on the line under
    // the card, rather than leaving it wherever it last was.
    testWidgets("a reply puts the caret on the line under its card", (
      tester,
    ) async {
      final key = GlobalKey<ComposerState>();
      await pump(tester, key: key);
      expect(holdsCaret(tester, find.byType(TextField)), isFalse);

      key.currentState!.embed(const QuoteEmbed(Quote("one")));
      await settleIo(tester);

      expect(holdsCaret(tester, find.byType(TextField)), isTrue);
      final lines = controller.text.split("\n");
      expect(lines, hasLength(2));
      expect(controller.selection.baseOffset, controller.text.length);

      // Drawn there too: a card as wide as the line overflowed it, the line
      // under it was never laid out, and the caret sat at the card's edge.
      // It stands after the joiner the line is drawn as, a few pixels in.
      final editable = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final caret = editable.getLocalRectForCaret(
        TextPosition(offset: controller.text.length),
      );
      final card = tester.getRect(find.byType(QuoteCard));
      expect(caret.left, lessThan(4));
      expect(
        editable.localToGlobal(caret.topLeft).dy,
        greaterThan(card.bottom),
      );
    });

    // An empty last line is laid out as tall as the line above it, which
    // under a card is the card's: the line under one is drawn as a line of
    // text, not left empty, so the field is no taller than with text on it.
    testWidgets("the line under a card is a line of text tall", (tester) async {
      await pump(tester);
      await quote(tester, "one");
      final empty = tester.getSize(find.byType(EditableText)).height;

      await type(tester, "${controller.text}a");

      expect(tester.getSize(find.byType(EditableText)).height, empty);
    });

    // What draws that line is not in the text: a copy of the field is what
    // it holds and nothing else.
    testWidgets("copying the field copies nothing drawn for a card's line", (
      tester,
    ) async {
      final key = GlobalKey<ComposerState>();
      await pump(tester, key: key);
      key.currentState!.embed(const QuoteEmbed(Quote("one")));
      await settleIo(tester);
      final copied = clipboard(tester);

      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await settleIo(tester);

      expect(copied, [controller.text]);
      expect(copied.single, isNot(contains("\u2060")));
    });

    // A click can land the caret beside a card, a card being most of the
    // field: what is typed there is still sent apart from the quote.
    testWidgets("what is typed beside a card is sent apart from it", (
      tester,
    ) async {
      await pump(tester);
      await quote(tester, "one");
      final card = controller.text.substring(0, 1);

      await type(tester, "before${card}answer");
      await send(tester);

      expect(sent, ["before\n\n> one\n\nanswer"]);
    });

    testWidgets("a message put back comes back with its cards", (tester) async {
      await pump(tester);
      await type(tester, "typed since");

      model.restore((
        text: "> @scout\n>\n> one\n\nanswer",
        attachments: const [],
      ));
      await settleIo(tester);

      expect(find.byType(QuoteCard), findsOneWidget);
      await send(tester);
      expect(sent, ["> @scout\n>\n> one\n\nanswer\ntyped since"]);
    });
  });

  Future<void> insertVia(WidgetTester tester, String label) async {
    await tester.tap(find.byIcon(Icons.add));
    await settleIo(tester);
    await tester.tap(find.text(label));
    await settleIo(tester);
  }

  testWidgets("the + button's Agents entry opens the agent menu", (
    tester,
  ) async {
    await pump(tester);
    await insertVia(tester, "Agents");

    expect(controller.text, "@");
    expect(menuItems(tester), ["@build", "@explore"]);
  });

  testWidgets(
    "a skill goes to the start of the message, a mention to the caret",
    (tester) async {
      await pump(tester);
      await type(tester, "look here");

      await insertVia(tester, "Agents");
      expect(controller.text, "look here @");

      await insertVia(tester, "Skills");
      expect(controller.text, "/look here @");
    },
  );

  testWidgets("the + button's New Goal makes what is typed the objective", (
    tester,
  ) async {
    await pump(tester);
    await type(tester, "the tests pass");

    await insertVia(tester, "New Goal");
    expect(controller.text, "/goal the tests pass");
    expect(controller.selection.baseOffset, controller.text.length);

    // A message already a goal is left as it is.
    await insertVia(tester, "New Goal");
    expect(controller.text, "/goal the tests pass");
  });

  testWidgets("asking for skills twice does not stack up slashes", (
    tester,
  ) async {
    await pump(tester);
    await insertVia(tester, "Skills");
    await insertVia(tester, "Skills");

    expect(controller.text, "/");
    expect(menuItems(tester), ["/init", "/revert", "/review"]);
  });

  testWidgets("the + button reopens a menu that was dismissed", (tester) async {
    await pump(tester);
    await type(tester, "/");
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleIo(tester);
    expect(find.byType(ListView), findsNothing);

    await insertVia(tester, "Skills");

    expect(menuItems(tester), ["/init", "/revert", "/review"]);
  });

  // A paired device's library is anybody's: a long name and hint are cut
  // rather than run the row past the menu's edge.
  testWidgets("a long entry fits its row", (tester) async {
    app.dispose();
    app = TestApp.create(
      library: PromptLibrary([
        PromptDocument(
          kind: CompletionKind.skill,
          name: "a-very-long-skill-name-that-goes-on-and-on-past-any-menu",
          frontmatter: {"description": "d" * 200},
          metadata: {
            "argument-hint": "<an argument hint just as long as the name>",
          },
          body: "",
        ),
      ]),
    );
    await pump(tester);
    await type(tester, "/");

    expect(tester.takeException(), isNull);
    expect(menuItems(tester), hasLength(1));
  });

  testWidgets("an empty library opens no menu", (tester) async {
    app.dispose();
    app = TestApp.create(library: PromptLibrary.empty);
    await pump(tester);
    await type(tester, "/");

    expect(find.byType(ListView), findsNothing);
  });

  testWidgets(
    "the + button's Image opens the photo library and File the chooser",
    (tester) async {
      await pump(tester);

      await insertVia(tester, "Image");
      await insertVia(tester, "File");

      expect(app.chooser.imagesAsked, 1);
      expect(app.chooser.asked, [null]);
      expect(controller.text, isEmpty);
    },
  );

  testWidgets(
    "what was chosen shows above the field and goes out with the message",
    (tester) async {
      app.chooser.scriptedAttachments = [testAttachment("notes.txt")];
      await pump(tester);
      await insertVia(tester, "File");

      expect(find.text("notes.txt"), findsOneWidget);

      await type(tester, "look");
      await tester.tap(find.byIcon(Icons.send));
      await settleIo(tester);

      expect(sent, ["look"]);
      expect(sentAttachments.single.map((a) => a.filename), ["notes.txt"]);
      expect(find.text("notes.txt"), findsNothing);
    },
  );

  testWidgets("the + menu has no Camera where the port has none", (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byIcon(Icons.add));
    await settleIo(tester);

    expect(find.text("Image"), findsOneWidget);
    expect(find.text("Camera"), findsNothing);
  });

  testWidgets("the + menu's Camera attaches the photo taken", (tester) async {
    final chooser = app.chooser
      ..canTakePhoto = true
      ..scriptedPhoto = testAttachment(
        "photo.png",
        mimeType: "image/png",
        bytes: onePixelPng,
      );
    model.dispose();
    model = ComposerModel(
      controller,
      pick: (kind) => pickAttachments(chooser, kind),
      camera: chooser.canTakePhoto,
    );
    await pump(tester);
    await insertVia(tester, "Camera");

    expect(chooser.asked, isEmpty);
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.byIcon(Icons.send));
    await settleIo(tester);

    expect(sentAttachments.single.map((a) => a.filename), ["photo.png"]);
  });

  testWidgets("an image shows itself rather than its name", (tester) async {
    app.chooser.scriptedAttachments = [
      testAttachment("shot.png", mimeType: "image/png", bytes: onePixelPng),
    ];
    await pump(tester);
    await insertVia(tester, "Image");

    expect(find.byType(Image), findsOneWidget);
    expect(find.text("shot.png"), findsNothing);
  });

  testWidgets("the X on an attachment drops it", (tester) async {
    app.chooser.scriptedAttachments = [
      testAttachment("notes.txt"),
      testAttachment("other.txt"),
    ];
    await pump(tester);
    await insertVia(tester, "File");

    await tester.tap(find.byIcon(Icons.close).first);
    await settleIo(tester);

    expect(find.text("notes.txt"), findsNothing);
    expect(find.text("other.txt"), findsOneWidget);
  });

  Future<void> pasteKeys(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleIo(tester);
  }

  testWidgets("pasting files attaches them and types nothing", (tester) async {
    app.clipboard.files = [testAttachment("notes.txt")];
    await pump(tester);
    await type(tester, "look");

    await pasteKeys(tester);

    expect(find.text("notes.txt"), findsOneWidget);
    expect(controller.text, "look");
  });

  testWidgets("pasting text with no files on the clipboard types it", (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == "Clipboard.getData" ? {"text": "pasted"} : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pump(tester);
    await type(tester, "");

    await pasteKeys(tester);

    expect(controller.text, "pasted");
    expect(find.byType(AttachmentChip), findsNothing);
  });

  const phones = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  Future<void> openMenu(WidgetTester tester) async {
    await tester.longPress(find.byType(EditableText));
    await settleIo(tester);
  }

  testWidgets("the menu's Paste attaches a copied file, beside no text", (
    tester,
  ) async {
    app.clipboard.files = [testAttachment("notes.txt")];
    await pump(tester);
    await type(tester, "look");
    await openMenu(tester);

    await tester.tap(find.text("Paste"));
    await settleIo(tester);

    expect(find.text("notes.txt"), findsOneWidget);
    expect(controller.text, "look");
    expect(find.text("Paste"), findsNothing);
  }, variant: phones);

  testWidgets("the menu's Paste still types text", (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        "Clipboard.getData" => {"text": "pasted"},
        "Clipboard.hasStrings" => {"value": true},
        _ => null,
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pump(tester);
    await type(tester, "look");
    await openMenu(tester);

    await tester.tap(find.text("Paste"));
    await settleIo(tester);

    expect(controller.text, contains("pasted"));
    expect(find.byType(AttachmentChip), findsNothing);
  }, variant: phones);

  testWidgets(
    "an attachment on its own is worth sending, nothing at all is not",
    (tester) async {
      app.chooser.scriptedAttachments = [testAttachment("notes.txt")];
      await pump(tester);

      // The button is dead here, so this taps a live pixel that does nothing.
      // `_submit`'s own guard is what Ctrl+Enter still meets.
      await tester.tap(find.byIcon(Icons.send));
      await settleIo(tester);
      expect(sent, isEmpty);

      await insertVia(tester, "File");
      await tester.tap(find.byIcon(Icons.send));
      await settleIo(tester);

      expect(sent, [""]);
      expect(sentAttachments.single.map((a) => a.filename), ["notes.txt"]);
    },
  );

  group("the send button", () {
    Finder send() => find.widgetWithIcon(IconButton, Icons.send);

    testWidgets("is dead until there is something to send, and after it goes", (
      tester,
    ) async {
      await pump(tester);
      expect(enabled(tester, send()), isFalse);

      await type(tester, "hello");
      expect(enabled(tester, send()), isTrue);

      await tester.tap(send());
      await settleIo(tester);

      expect(enabled(tester, send()), isFalse);

      // Whitespace counts as nothing too: not worth sending before, not after.
      await type(tester, "   ");
      expect(enabled(tester, send()), isFalse);
    });
  });

  testWidgets("a cancelled chooser attaches nothing", (tester) async {
    await pump(tester);
    await insertVia(tester, "Image");

    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets("the buttons stay clear of the navigation bar", (tester) async {
    const bars = EdgeInsets.only(top: 40, bottom: 48);
    await pump(tester, bars: bars);

    final bar = tester.getRect(find.byType(Composer));
    final send = tester.getRect(find.byTooltip("Send"));
    expect(bar.bottom - send.bottom, greaterThanOrEqualTo(bars.bottom));
    expect(send.top - bar.top, lessThan(bars.top));
  });

  group("a message bound for the shell", () {
    InputDecoration decoration(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).decoration!;

    testWidgets("says so from the bang alone, before anything follows it", (
      tester,
    ) async {
      await pump(tester);
      await type(tester, "!");

      expect(decoration(tester).hintText, "Shell command");
      expect(find.byIcon(Icons.terminal), findsOneWidget);
      expect(find.byTooltip("Run"), findsOneWidget);
    });

    testWidgets("goes back to a message when the bang does", (tester) async {
      await pump(tester);
      await type(tester, "!ls");
      await type(tester, "ls");

      expect(decoration(tester).hintText, "Message...");
      expect(find.byIcon(Icons.terminal), findsNothing);
      expect(find.byTooltip("Send"), findsOneWidget);
    });

    // Nothing in the menu dispatches inside a command, so offering one would be
    // offering something that does not happen.
    testWidgets("offers no agent to mention", (tester) async {
      await pump(tester);
      await type(tester, "!git commit -m @rev");

      expect(find.byType(ListView), findsNothing);
    });

    testWidgets("is sent as typed, bang and all", (tester) async {
      await pump(tester);
      await type(tester, "!echo hello");
      await tester.tap(find.byTooltip("Run"));
      await settleIo(tester);

      expect(sent, ["!echo hello"]);
    });
  });

  group("where a shell command will run", () {
    const workspace = _ShellWithCwd.starting;

    _ShellWithCwd withBar(WidgetTester tester) {
      final shell = _ShellWithCwd();
      app.dispose();
      app = TestApp.create(shell: shell);
      return shell;
    }

    testWidgets(
      "shows the shell's own directory while a command is being typed",
      (tester) async {
        withBar(tester);
        await pump(tester, workspace: workspace);

        // Nothing outside a command draws it.
        expect(find.text(workspace), findsNothing);

        await type(tester, "!");
        expect(find.text(workspace), findsOneWidget);
      },
    );

    testWidgets("and follows the shell as a command moves it", (tester) async {
      final shell = withBar(tester);
      await pump(tester, workspace: workspace);
      await type(tester, "!");

      shell.cwd.value = "$workspace/sub";
      await tester.pump();

      expect(find.text("$workspace/sub"), findsOneWidget);
    });

    testWidgets("a tap copies the directory out", (tester) async {
      withBar(tester);
      await pump(tester, workspace: workspace);
      await type(tester, "!");

      final copied = clipboard(tester);
      await tester.tap(find.text(workspace));
      await settleIo(tester);

      expect(copied, [workspace]);
    });

    testWidgets(
      "a chat whose session the shell has not heard from is worded in the guest's vocabulary",
      (tester) async {
        app.dispose();
        app = TestApp.create(shell: _MaskedShell());
        await pump(
          tester,
          workspace: "$workspace/chats/x",
          workspaceHome: workspace,
        );
        await type(tester, "!");

        expect(find.text("/root/chats/x"), findsOneWidget);
      },
    );
  });

  group("the keyboard", () {
    testWidgets("comes up when the field is tapped", (tester) async {
      await pump(tester);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tap(find.byType(TextField));
      await settleIo(tester);

      expect(tester.testTextInput.isVisible, isTrue);
    });

    // The picker and the menu it opens are both tapped rather than typed at,
    // so there is nothing to bring the keyboard up for.
    testWidgets(
      "stays down for a file that was attached, and for a menu opened from +",
      (tester) async {
        app.chooser.scriptedAttachments = [testAttachment("notes.txt")];
        await pump(tester);
        await insertVia(tester, "File");

        expect(find.text("notes.txt"), findsOneWidget);
        expect(tester.testTextInput.isVisible, isFalse);

        await insertVia(tester, "Skills");

        expect(menuItems(tester), ["/init", "/revert", "/review"]);
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );
  });
}

/// A shell that knows where it is standing, for the bar to watch.
class _ShellWithCwd extends FakeShell {
  _ShellWithCwd() : super((_) => ok(""));

  static const starting = "/tmp/project/workspace";

  final cwd = ValueNotifier<String?>(starting);

  @override
  ValueListenable<String?>? sessionCwd(String cwd, {String? home}) => this.cwd;
}

/// The same, masked: a guest the shell has said nothing of yet — what a
/// reopened chat is, until the shell's first report of its own.
class _MaskedShell extends FakeShell {
  _MaskedShell() : super((_) => ok(""));

  @override
  String? get guestRoot => "/root";
}
