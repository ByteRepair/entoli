import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/app/composer.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/quote.dart";
import "package:entoli_app/ui/chat/widgets/composer_controller.dart";
import "package:entoli_app/ui/chat/widgets/composer_embed.dart";
import "package:entoli_app/ui/chat/widgets/composer_words.dart";

void main() {
  late ComposerController controller;
  late ComposerModel logic;
  final sent = <(String, List<Attachment>)>[];
  final queued = <String>[];
  final picked = <AttachmentKind>[];
  var stopped = 0;
  var voiced = 0;

  setUp(() {
    controller = ComposerController();
    logic = ComposerModel(
      controller,
      pick: (kind) async {
        picked.add(kind);
        return [
          Attachment(
            filename: "${kind.name}.bin",
            mimeType: "a/b",
            bytes: Uint8List(0),
          ),
        ];
      },
    );
    logic.bind(
      ComposerBinding(
        agentSpeaking: false,
        onSend: (text, files) => sent.add((text, files)),
        onQueue: (text, _) => queued.add(text),
        steers: (_) => true,
        onAbort: () => stopped++,
        onVoice: () => voiced++,
      ),
    );
    sent.clear();
    queued.clear();
    picked.clear();
    stopped = 0;
    voiced = 0;
  });
  tearDown(() {
    logic.dispose();
    controller.dispose();
  });

  test("the text says which mode it is in", () {
    var shapes = 0;
    logic.addListener(() => shapes++);
    controller.text = "!ls";
    expect(logic.mode, ComposerMode.shell);
    controller.text = "!ls -la";
    expect(
      shapes,
      1,
      reason: "a keystroke that keeps the mode reshapes nothing",
    );
    controller.text = "hello";
    expect(logic.mode, ComposerMode.message);
  });

  group("bound to words alone", () {
    void bind(Intake intake) => logic.bind(
      ComposerBinding(
        agentSpeaking: false,
        onSend: (text, files) => sent.add((text, files)),
        input: WordsInput(intake),
      ),
    );

    test("commands are only words, and files are not taken", () async {
      bind(Intake.open);
      await logic.run(ComposerAction.attachFile);
      controller.text = "!ls";
      expect(logic.mode, ComposerMode.message);
      logic.submit();

      expect(picked, isEmpty);
      final (text, files) = sent.single;
      expect(text, "!ls");
      expect(files, isEmpty);
    });

    test("nothing is sent until it is open", () {
      controller.text = "open the mail";
      for (final intake in [Intake.closed, Intake.listening]) {
        bind(intake);
        logic.submit();
      }
      expect(sent, isEmpty);

      bind(Intake.open);
      logic.submit();
      expect(sent, hasLength(1));
    });
  });

  test("an embed is counted and alone is worth sending", () {
    controller.append(const QuoteEmbed(Quote("one")));
    expect(logic.embeds, 1);
    expect(logic.canSend.value, isTrue);
  });

  test("Queue is on offer only over a running turn that would be steered", () {
    controller.text = "wait";
    expect(logic.queues.value, isFalse);
    logic.bind(
      ComposerBinding(
        agentSpeaking: true,
        onSend: (text, files) => sent.add((text, files)),
        onQueue: (text, _) => queued.add(text),
        steers: (_) => true,
        onAbort: () => stopped++,
      ),
    );
    expect(logic.queues.value, isTrue);
    logic.submit(queue: true);
    expect(queued, ["wait"]);
    expect(sent, isEmpty);
  });

  test("queue falls back to send where Queue is not on offer", () {
    controller.text = "now";
    logic.submit(queue: true);
    expect(sent.single.$1, "now");
    expect(queued, isEmpty);
  });

  test("the send button names the callback typed, not every callback's", () {
    String label() =>
        logic.mode.sendLabel(queues: false, callback: logic.callback).english;

    controller.text = "/compact";
    expect(logic.mode, ComposerMode.callback);
    expect(label(), "Compact");

    controller.text = "/goal the tests pass";
    expect(label(), "Set goal");
    controller.text = "/goal pause";
    expect(label(), "Pause goal");

    controller.text = "hello";
    expect(logic.callback, isNull);
    expect(label(), "Send");
  });

  group("each action", () {
    test("send and queue are a submit", () async {
      controller.text = "now";
      await logic.run(ComposerAction.send);
      expect(sent.single.$1, "now");
      expect(controller.text, isEmpty);
    });

    test("stop and voice reach the turn's callbacks", () async {
      await logic.run(ComposerAction.stop);
      await logic.run(ComposerAction.voice);
      expect((stopped, voiced), (1, 1));
    });

    test("an attach runs the page's picker and attaches", () async {
      await logic.run(ComposerAction.attachImage);
      // No camera here, so nothing to open.
      await logic.run(ComposerAction.takePhoto);
      await logic.run(ComposerAction.attachFile);
      expect(picked, [AttachmentKind.image, AttachmentKind.file]);
      expect(
        [for (final a in logic.attachments) a.filename],
        ["image.bin", "file.bin"],
      );
    });

    test("a skill's trigger goes at the start, once", () async {
      controller.text = "tidy up";
      await logic.run(ComposerAction.insertSkill);
      expect(controller.text, "/tidy up");
      expect(controller.selection.baseOffset, 1);
      await logic.run(ComposerAction.insertSkill);
      expect(controller.text, "/tidy up");
    });

    test("an agent's trigger goes at the caret, a word of its own", () async {
      controller.text = "ask";
      await logic.run(ComposerAction.insertAgent);
      expect(controller.text, "ask @");
      expect(controller.selection.baseOffset, 5);
    });

    test("a new goal heads what is typed", () async {
      controller.text = "  the tests pass";
      await logic.run(ComposerAction.newGoal);
      expect(controller.text, "/goal the tests pass");
      await logic.run(ComposerAction.newGoal);
      expect(controller.text, "/goal the tests pass");
    });
  });
}
