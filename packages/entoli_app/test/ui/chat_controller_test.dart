import "dart:io";
import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/end_turn.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/transcript/transcript.dart" show MessageActions;
import "package:entoli_core/model/reply_suggestions.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/model/system_notification.dart"
    show isSystemNotification;
import "package:entoli_core/model/todo.dart" show ChatTodos, todoToolName;
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/project_settings.dart"
    show OmadaOrdering, ProjectSettings;
import "package:entoli_core/model/prompt_library.dart"
    show PromptDocument, PromptLibrary;
import "package:entoli_app/providers.dart"
    show appSettingsProvider, projectSettingsProvider, promptLibraryProvider;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_app/app/chat/chat_providers.dart";
import "package:entoli_app/app/hosted_chat.dart";
import "package:entoli_app/app/hosted_chat_turn_sender.dart";
import "package:entoli_core/model/turn_sender.dart" show TurnOutcome;
import "package:entoli_core/transcript/transcript.dart"
    show Transcript, CompactingRow, CompactionRow, MessageRow, ModeRow;

import "../fakes.dart";
import "../harness.dart";
import "../tracked_disk.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// send() returns once the prompt is dispatched; the turn ends later, on the
  /// stream's DoneEvent. Retry rounds wait out real backoff, so a caller
  /// expecting rounds names a limit that covers the waits.
  Future<void> waitIdle(
    String id, {
    Duration limit = const Duration(seconds: 2),
    TestApp? target,
  }) => waitFor(
    // Between one member's turn and the next nothing runs, and the disk
    // owes the next one its opening.
    () async {
      await TrackedDisk.atRest();
      return !(target ?? app).container
          .read(chatDataViewProvider(id))
          .isRunning;
    },
    what: "the turn",
    limit: limit,
  );

  /// Nothing waits for the controller to have read the chat back: `send` waits
  /// on that itself, which is what lets the app drive a controller it built in
  /// the same breath.
  Future<(String, HostedChat)> startTurn(
    String text, {
    List<Attachment> attachments = const [],
    String? project,
  }) async {
    final chat = await app.repo.createChat(project: project);
    final id = chat.state.id;
    final controller = app.container.read(hostedChatOf(id));
    await controller.send(text, attachments: attachments);
    return (id, controller);
  }

  Future<(String, HostedChat)> chatWithOneTurn(
    String text, {
    List<Attachment> attachments = const [],
    String? project,
  }) async {
    final (id, controller) = await startTurn(
      text,
      attachments: attachments,
      project: project,
    );
    await waitIdle(id);
    return (id, controller);
  }

  ChatViewState viewOf(String id) =>
      app.container.read(chatDataViewProvider(id));

  Chat chatOf(String id) => viewOf(id).chat!;

  Future<(String, HostedChat)> openChat() async {
    final chat = await app.repo.createChat();
    return (chat.state.id, app.container.read(hostedChatOf(chat.state.id)));
  }

  Future<Chat> restartedChat(String id) => app.repo.openChat(id);

  /// A turn that reports what `present_plan` does on Go.
  Future<void> activate(String id, HostedChat controller) async {
    app.backend.scriptedEvents = [
      const PlanEvent(PlanChange.activated, title: "Ship it"),
      const DoneEvent(),
    ];
    await controller.send("present it");
    await waitIdle(id);
    app.backend.scriptedEvents = const [DoneEvent()];
  }

  List<Message> messagesOf(String id) => chatOf(id).messages;

  String titleOf(String id) => chatOf(id).state.title;

  String textOf(Message m) =>
      m.parts.whereType<TextPart>().map((p) => p.text).join();

  test("send appends the user message and an assistant reply", () async {
    final (id, _) = await chatWithOneTurn("hello");

    final messages = messagesOf(id);
    expect(messages, hasLength(2));
    expect(messages.first.role, MessageRole.user);
    expect(textOf(messages.first), "hello");
    expect(app.backend.prompts.single.prompt.plainText, "hello");
    // Under the date it was logged with, not the clock: what the model is
    // shown of a user turn carries the moment it was sent. See `userTurnText`.
    expect(
      app.backend.prompts.single.prompt.createdAt,
      messages.first.createdAt,
    );
  });

  group("suggested replies", () {
    const suggested = '{"replies": ["Add a test", "Why?"]}';

    /// A chat of five finished exchanges, the suggestions under the last
    /// answer on disk.
    Future<(String, HostedChat)> chatOfFive() async {
      app.seedSettings(
        AppSettings(
          llmProviders: [bareProvider("anthropic")],
          suggestProviderId: "anthropic",
          suggestModelId: "claude-haiku-3",
        ),
      );
      app.backend.scriptedEvents = const [TextDelta("Done."), DoneEvent()];
      app.backend.scriptedAnswer = suggested;
      final (id, controller) = await chatWithOneTurn("one");
      for (final said in ["two", "three", "four", "five"]) {
        await controller.send(said);
        await waitIdle(id);
      }
      await waitFor(() async {
        final chat = await app.repo.openChat(id);
        return SuggestedReplies.of(chat, chat.messages.last.id) != null;
      }, what: "the suggestions reaching the log");
      return (id, controller);
    }

    Future<void> pick(
      HostedChat controller,
      String id,
      Message answer,
      String reply,
    ) {
      final chat = chatOf(id);
      return MessageActions(
        message: answer,
        driver: controller,
        running: false,
        busy: false,
        last: false,
        suggested: SuggestedReplies.of(chat, answer.id),
        conversation: chat.messages,
      ).replyWith(reply);
    }

    test("the fifth answer gets them, kept on the log", () async {
      final (id, _) = await chatOfFive();

      expect(app.backend.questions, hasLength(1));
      final answer = messagesOf(id).last;
      expect(SuggestedReplies.of(chatOf(id), answer.id)?.replies, [
        "Add a test",
        "Why?",
      ]);
      final reloaded = await app.repo.openChat(id);
      expect(SuggestedReplies.of(reloaded, answer.id)?.replies, [
        "Add a test",
        "Why?",
      ]);
    });

    test("one picked under the last answer is said on the end", () async {
      final (id, controller) = await chatOfFive();
      final answer = messagesOf(id).last;

      await pick(controller, id, answer, "Why?");
      await waitIdle(id);

      final messages = messagesOf(id);
      expect(messages, hasLength(12));
      expect(textOf(messages[10]), "Why?");
      expect(chatOf(id).branches, isEmpty);
    });

    test("one picked under an earlier answer starts a new thread", () async {
      final (id, controller) = await chatOfFive();
      final answer = messagesOf(id).last;
      await pick(controller, id, answer, "Why?");
      await waitIdle(id);

      await pick(controller, id, answer, "Add a test");
      await waitIdle(id);

      final messages = messagesOf(id);
      expect(textOf(messages[10]), "Add a test");
      expect(chatOf(id).branches[messages[10].id], hasLength(2));
    });
  });

  group("a new chat", () {
    /// The name is applied on screen before it is written, so a test reading it
    /// off disk has to wait for it separately.
    Future<void> waitForNameOnDisk(String id) => waitFor(
      () async => (await app.repo.openChat(id)).state.title != "New chat",
      what: "the title reaching disk",
    );

    test(
      "keeps the name it was made with when no title model is set",
      () async {
        app.backend.scriptedAnswer = "A better name";
        final (id, _) = await chatWithOneTurn("hello");

        expect(app.backend.questions, isEmpty);
        expect((await app.repo.openChat(id)).state.title, "New chat");
      },
    );

    test("is named by the title model from its first message", () async {
      app.seedSettings(_withTitleModel);
      app.backend.scriptedAnswer = "Sorting a list of records";
      final (id, _) = await chatWithOneTurn("how do I sort a list?");
      await waitFor(() => titleOf(id) != "New chat", what: "the title");
      await waitForNameOnDisk(id);

      expect(
        app.backend.questions.single.prompt,
        contains("how do I sort a list?"),
      );
      expect(
        (await app.repo.openChat(id)).state.title,
        "Sorting a list of records",
      );
    });

    test("is named once, not again on every message", () async {
      app.seedSettings(_withTitleModel);
      app.backend.scriptedAnswer = "The first thing asked";
      final (id, controller) = await chatWithOneTurn("first");
      // Naming runs beside the turn rather than in it, so wait for it here.
      await waitForNameOnDisk(id);
      await controller.send("second");
      await waitIdle(id);

      expect(app.backend.questions, hasLength(1));
    });

    // A model call on the one turn the user routed away from a model.
    test("a chat opened with a command asks no model to name it", () async {
      app.seedSettings(_withTitleModel);
      app.backend.scriptedAnswer = "Listing the files";
      final (id, _) = await chatWithOneTurn("!ls");

      expect(app.backend.questions, isEmpty);
      expect(titleOf(id), "New chat");
    });

    test("a title model that answers nothing leaves the name alone", () async {
      app.seedSettings(_withTitleModel);
      app.backend.scriptedAnswer = null;
      final (id, _) = await chatWithOneTurn("hello");
      await waitFor(
        () => app.backend.questions.isNotEmpty,
        what: "the title call",
      );

      expect(titleOf(id), "New chat");
      expect((await app.repo.openChat(id)).state.title, "New chat");
    });

    // Naming happens on the same turn that first anchors a temporary chat.
    test("naming a temporary chat keeps its countdown", () async {
      app.seedSettings(_withTitleModel..tempChatTtl = TempChatTtl.hours24);
      app.backend.scriptedAnswer = "Saying hello";
      final (id, _) = await chatWithOneTurn("hello");
      await waitForNameOnDisk(id);

      expect((await app.repo.openChat(id)).state.tempTtlExpiresAt, isNotNull);
      expect(chatOf(id).state.tempTtlExpiresAt, isNotNull);
    });
  });

  test("thinking is kept out of the reply", () async {
    app.backend.scriptedEvents = const [
      ReasoningDelta("let me"),
      ReasoningDelta(" work it out"),
      ReasoningEnd(text: "let me work it out", duration: Duration(seconds: 3)),
      TextDelta("391"),
      DoneEvent(),
    ];
    final (id, _) = await chatWithOneTurn("17*23?");

    final reply = messagesOf(id).last;
    expect(textOf(reply), "391");
    final thinking = reply.parts.whereType<ReasoningPart>().single;
    expect(thinking.text, "let me work it out");
    expect(thinking.durationMs, 3000);
    final stored = await app.repo.openChat(id);
    expect(
      stored.messages.last.parts.whereType<ReasoningPart>().single.durationMs,
      3000,
    );
  });

  test("the turn's newest context is on the reply, and on the log", () async {
    app.backend.scriptedEvents = const [
      ContextEvent(ContextUsage(system: 1, tools: 2, profile: 0, chat: 3)),
      ContextEvent(
        ContextUsage(system: 1, tools: 2, profile: 0, chat: 9, reported: 20),
      ),
      TextDelta("hi"),
      DoneEvent(),
    ];
    final (id, _) = await chatWithOneTurn("hello");

    expect(messagesOf(id).last.context?.chat, 9);
    final stored = await app.repo.openChat(id);
    expect(stored.messages.last.context?.reported, 20);
  });

  test("a block the backend only reports whole still lands", () async {
    // A provider that streams no reasoning deltas: the closing event carries
    // the lot.
    app.backend.scriptedEvents = const [
      ReasoningEnd(text: "thought about it", duration: Duration(seconds: 1)),
      TextDelta("done"),
      DoneEvent(),
    ];
    final (id, _) = await chatWithOneTurn("hello");

    expect(
      messagesOf(id).last.parts.whereType<ReasoningPart>().single.text,
      "thought about it",
    );
  });

  test("thinking either side of a tool call stays in two blocks", () async {
    app.backend.scriptedEvents = const [
      ReasoningDelta("first"),
      ReasoningEnd(text: "first", duration: Duration(seconds: 1)),
      ToolCallEvent(ToolCall(id: "c1", name: "bash")),
      ToolResultEvent(ToolResult(callId: "c1", returnCode: 0, output: "ok")),
      ReasoningDelta("second"),
      ReasoningEnd(text: "second", duration: Duration(seconds: 2)),
      TextDelta("all done"),
      DoneEvent(),
    ];
    final (id, _) = await chatWithOneTurn("hello");

    final parts = messagesOf(id).last.parts;
    expect(parts.whereType<ReasoningPart>().map((p) => p.text), [
      "first",
      "second",
    ]);
    expect(parts.map((p) => p.runtimeType.toString()), [
      "ReasoningPart",
      "ToolCallPart",
      "ToolResultPart",
      "ReasoningPart",
      "TextPart",
    ]);
  });

  // A provider that interleaves parts closes the block after the tool it
  // started.
  test(
    "a block interrupted by a tool call is closed, not written twice",
    () async {
      app.backend.scriptedEvents = const [
        ReasoningDelta("I should check"),
        ToolCallEvent(ToolCall(id: "c1", name: "bash")),
        ToolResultEvent(ToolResult(callId: "c1", returnCode: 0, output: "ok")),
        ReasoningEnd(text: "I should check", duration: Duration(seconds: 4)),
        TextDelta("checked"),
        DoneEvent(),
      ];
      final (id, _) = await chatWithOneTurn("hello");

      final parts = messagesOf(id).last.parts;
      final thinking = parts.whereType<ReasoningPart>().single;
      expect(thinking.text, "I should check");
      expect(thinking.durationMs, 4000);
      expect(parts.first, isA<ReasoningPart>());
    },
  );

  test(
    "a command the user ran is the whole of its turn, and is persisted",
    () async {
      app.backend.scriptedEvents = const [
        ShellRunEvent(
          ShellRunPart(command: "echo hello", returnCode: 0, output: "hello\n"),
        ),
        DoneEvent(),
      ];
      final (id, _) = await chatWithOneTurn("!echo hello");

      final reply = messagesOf(id).last;
      expect(reply.parts.single, isA<ShellRunPart>());
      final stored = (await app.repo.openChat(id)).messages.last;
      expect(stored.parts, reply.parts);
    },
  );

  test("a backend error becomes an error part on the reply", () async {
    app.backend.scriptedEvents = const [
      ErrorEvent("APIError (HTTP 429): usage limit"),
      DoneEvent(),
    ];
    final (id, _) = await chatWithOneTurn("hello");

    final reply = messagesOf(id).last;
    expect(reply.role, MessageRole.assistant);
    expect(
      reply.parts.whereType<ErrorPart>().single.message,
      contains("usage limit"),
    );
    expect(app.container.read(chatDataViewProvider(id)).isRunning, isFalse);
    // Every message is answered by the main agent, and its phase is open once
    // the turn is over.
    expect(
      app.container.read(chatDataViewProvider(id)).roomPhase,
      RoomPhase.open,
    );
    final stored = await app.repo.openChat(id);
    expect(stored.messages.last.parts.whereType<ErrorPart>(), hasLength(1));
  });

  test("an error's stack trace is kept in the log", () async {
    app.backend.scriptedEvents = const [
      ErrorEvent("RangeError", trace: "#0 main (file.dart:1)"),
      DoneEvent(),
    ];
    final (id, _) = await chatWithOneTurn("hello");

    final stored = await app.repo.openChat(id);
    expect(
      stored.messages.last.parts.whereType<ErrorPart>().single.trace,
      "#0 main (file.dart:1)",
    );
  });

  test("the reply starting is what takes the status away", () async {
    app.backend.scriptedEvents = const [
      StatusEvent("Thinking"),
      StatusEvent(null),
      TextDelta("here you go"),
    ];
    app.backend.hold = Completer<void>();
    final (id, _) = await startTurn("hello");
    // Poll the positive first: a wait for status to be null would pass before
    // any event is processed.
    await waitFor(
      () => textOf(messagesOf(id).last).isNotEmpty,
      what: "the reply to start",
    );

    // From here the caret says the turn is alive, and a label beside it would
    // be the second thing saying so.
    expect(app.container.read(chatDataViewProvider(id)).status, isNull);
    app.backend.hold!.complete();
  });

  test("the call's result is what takes the output away", () async {
    app.backend.scriptedEvents = const [
      ToolCallEvent(ToolCall(id: "c1", name: "bash", argumentsText: "ls")),
      ShellOutputEvent(callId: "c1", text: "files\n"),
      ToolResultEvent(
        ToolResult(callId: "c1", returnCode: 0, output: "files\n"),
      ),
    ];
    final (id, _) = await chatWithOneTurn("run it");

    final view = app.container.read(chatDataViewProvider(id));
    expect(view.shellOutput, isEmpty);
    final stored = await app.repo.openChat(id);
    expect(stored.messages.last.parts.whereType<ToolCallPart>(), hasLength(1));
    expect(
      stored.messages.last.parts
          .whereType<ToolResultPart>()
          .single
          .result
          .output,
      "files\n",
    );
  });

  // Turn-scoped view state: held while the turn runs, gone when the turn ends,
  // and never written.
  final transients =
      <(String, List<AgentEvent>, String? Function(ChatViewState), String)>[
        (
          "retry notice",
          const [
            RetryEvent(attempt: 1, message: "rate limited"),
            RetryEvent(attempt: 2, message: "usage limit"),
          ],
          (v) => v.retry,
          "Attempt 2 failed: usage limit",
        ),
        (
          "status",
          const [
            StatusEvent("Thinking"),
            StatusEvent("Reading the prompt · 43%"),
          ],
          (v) => v.status,
          "Reading the prompt · 43%",
        ),
        (
          "command output",
          const [
            ShellOutputEvent(callId: "c1", text: "line one\n"),
            ShellOutputEvent(callId: "c1", text: "line one\nline two\n"),
          ],
          (v) => v.shellOutput[v.chat?.messages.last.id],
          "line one\nline two\n",
        ),
      ];
  for (final (name, events, read, latest) in transients) {
    test("the $name is held while the turn runs, and only then", () async {
      app.backend.scriptedEvents = events;
      app.backend.hold = Completer<void>();
      final (id, _) = await startTurn("hello");
      await waitFor(() => read(viewOf(id)) == latest, what: "the $name");
      expect(viewOf(id).isRunning, isTrue);

      app.backend.hold!.complete();
      await waitIdle(id);
      expect(read(viewOf(id)), isNull);
      expect((await app.repo.openChat(id)).messages.last.parts, isEmpty);
    });
  }

  test(
    "regenerate from either side reruns the prompt as another thread",
    () async {
      final (id, controller) = await chatWithOneTurn("hello");
      final sentAt = messagesOf(id).first.createdAt;

      await controller.regenerate(messagesOf(id).first.id);
      await waitIdle(id);
      await controller.regenerate(messagesOf(id).last.id);
      await waitIdle(id);

      expect(messagesOf(id), hasLength(2));
      expect(messagesOf(id).last.role, MessageRole.assistant);
      expect(app.backend.prompts.map((p) => p.prompt.plainText), [
        "hello",
        "hello",
        "hello",
      ]);
      // The same date too: a regenerate re-runs the logged message, so the
      // model is shown the same string.
      expect(app.backend.prompts.map((p) => p.prompt.createdAt), [
        sentAt,
        sentAt,
        sentAt,
      ]);
    },
  );

  test(
    "a resend seeds a fresh session with what was said, not thought",
    () async {
      app.backend.scriptedEvents = const [
        ReasoningEnd(text: "my private notes", duration: Duration(seconds: 1)),
        TextDelta("first answer"),
        DoneEvent(),
      ];
      final (id, controller) = await chatWithOneTurn("first");
      await controller.send("second");
      await waitIdle(id);

      await controller.regenerate(messagesOf(id)[2].id);
      await waitIdle(id);

      expect(app.backend.resets, [id]);
      final seeded = app.backend.prompts.last.history.map((m) => m.plainText);
      expect(seeded, containsAll(["first", "first answer"]));
      expect(seeded, isNot(contains("second")));
      expect(seeded.join("\n"), isNot(contains("my private notes")));
    },
  );

  // A session lives in memory, so a chat opened after a restart has none.
  test("every prompt carries what came before it", () async {
    final (id, controller) = await chatWithOneTurn("first");
    await controller.send("second");
    await waitIdle(id);

    expect(app.backend.prompts, hasLength(2));
    expect(app.backend.prompts.first.history, isEmpty);
    expect(
      app.backend.prompts.last.history.map((m) => m.plainText),
      contains("first"),
    );
  });

  test(
    "an attachment is saved, recorded on the message and sent with it",
    () async {
      final (id, _) = await chatWithOneTurn(
        "look",
        attachments: [testAttachment("shot.png", mimeType: "image/png")],
      );

      final file = (await app.repo.openChat(
        id,
      )).messages.first.parts.whereType<FilePart>().single;
      expect(file.filename, "shot.png");
      expect(file.mimeType, "image/png");
      expect(Directory(app.config.resourcesDir(id)).listSync(), hasLength(1));
      expect(
        app.backend.prompts.single.prompt.files.single.filename,
        "shot.png",
      );
      expect(await app.repo.readResource(id, file.resource), [104, 105]);
    },
  );

  test("regenerating sends the attachments again, from disk", () async {
    final (id, controller) = await chatWithOneTurn(
      "look",
      attachments: [testAttachment("shot.png", mimeType: "image/png")],
    );

    await controller.regenerate(messagesOf(id).first.id);
    await waitIdle(id);

    expect(app.backend.prompts.map((p) => p.prompt.files.single.filename), [
      "shot.png",
      "shot.png",
    ]);
    expect(messagesOf(id).first.parts.whereType<FilePart>(), hasLength(1));
    // The same file, not a second copy of it.
    expect(Directory(app.config.resourcesDir(id)).listSync(), hasLength(1));
  });

  test("editing the text keeps what the message carried", () async {
    final (id, controller) = await chatWithOneTurn(
      "look",
      attachments: [testAttachment("notes.txt")],
    );

    await controller.editAndResend(messagesOf(id).first.id, "read this");
    await waitIdle(id);

    final message = (await app.repo.openChat(id)).messages.first;
    expect(textOf(message), "read this");
    expect(message.parts.whereType<FilePart>().single.filename, "notes.txt");
    expect(app.backend.prompts.last.prompt.files.single.filename, "notes.txt");
  });

  group("threads", () {
    /// A chat whose one prompt has two replies: the first, and a regenerate
    /// beside it. Hands back the ids of both, oldest first.
    Future<(String, HostedChat, String, String)> twoReplies() async {
      app.backend.scriptedEvents = const [
        TextDelta("first answer"),
        DoneEvent(),
      ];
      final (id, controller) = await chatWithOneTurn("hello");
      final first = messagesOf(id).last.id;

      app.backend.scriptedEvents = const [
        TextDelta("second answer"),
        DoneEvent(),
      ];
      await controller.regenerate(first);
      await waitIdle(id);
      return (id, controller, first, messagesOf(id).last.id);
    }

    test(
      "regenerate puts the reply beside the old one, and keeps the prompt",
      () async {
        final (id, _, first, second) = await twoReplies();

        final chat = chatOf(id);
        expect(chat.messages, hasLength(2));
        expect(textOf(chat.messages.last), "second answer");
        expect(chat.threadsAt(second), [first, second]);
        expect(chat.threadIndex(second), 1);
        // The prompt is the branch point rather than something written again.
        expect(chat.threadsAt(chat.messages.first.id), [
          chat.messages.first.id,
        ]);
      },
    );

    test("an edit puts the new prompt beside the old one", () async {
      final (id, controller) = await chatWithOneTurn("helo");
      final first = messagesOf(id).first.id;

      await controller.editAndResend(first, "hello");
      await waitIdle(id);

      final chat = chatOf(id);
      expect(chat.messages, hasLength(2));
      expect(textOf(chat.messages.first), "hello");
      expect(chat.threadsAt(chat.messages.first.id), [
        first,
        chat.messages.first.id,
      ]);
      expect(app.backend.prompts.map((p) => p.prompt.plainText), [
        "helo",
        "hello",
      ]);
      expect(
        (await app.repo.openChat(id)).messages.map(textOf),
        chat.messages.map(textOf),
      );
    });

    test(
      "stepping back reads the thread that was replaced, and on comes back",
      () async {
        final (id, controller, first, second) = await twoReplies();

        await controller.stepThread(second, -1);

        final chat = chatOf(id);
        expect(textOf(chat.messages.last), "first answer");
        expect(chat.threadIndex(first), 0);
        // Which thread was being read survives a reload, since it is a record.
        expect(
          textOf((await app.repo.openChat(id)).messages.last),
          "first answer",
        );

        await controller.stepThread(first, 1);
        expect(textOf(messagesOf(id).last), "second answer");
      },
    );

    test("moving between threads gives the model the one being read", () async {
      final (id, controller, _, second) = await twoReplies();
      app.backend.resets.clear();

      await controller.stepThread(second, -1);
      expect(app.backend.resets, [id]);

      await controller.send("and then?");
      await waitIdle(id);
      expect(
        app.backend.prompts.last.history.map((m) => m.plainText),
        contains("first answer"),
      );
    });

    test("deleting a thread leaves the one beside it", () async {
      final (id, controller, _, second) = await twoReplies();

      await controller.deleteThread(second);

      final chat = chatOf(id);
      expect(textOf(chat.messages.last), "first answer");
      expect(chat.branches, isEmpty);
      expect((await app.repo.openChat(id)).messages, hasLength(2));
    });

    test("deleting the last thread cuts the conversation off there", () async {
      final (id, controller) = await chatWithOneTurn("hello");

      await controller.deleteThread(messagesOf(id).last.id);

      expect(messagesOf(id), hasLength(1));
      expect((await app.repo.openChat(id)).messages, hasLength(1));
    });

    /// A turn the user stopped before the model said anything, and the id of
    /// the empty reply it left. The `expect` is the fixture's own precondition:
    /// without it a test asserting the reply was kept would pass for the wrong
    /// reason.
    Future<(String, HostedChat, String)> chatWithNothingSaid() async {
      app.backend.scriptedEvents = const [DoneEvent(aborted: true)];
      final (id, controller) = await chatWithOneTurn("hello");
      final empty = messagesOf(id).last;
      expect(empty.parts, isEmpty);
      app.backend.scriptedEvents = const [TextDelta("an answer"), DoneEvent()];
      return (id, controller, empty.id);
    }

    test(
      "a turn that said nothing is replaced rather than kept beside",
      () async {
        final (id, controller, empty) = await chatWithNothingSaid();

        await controller.regenerate(empty);
        await waitIdle(id);

        expect(chatOf(id).messages.map(textOf), ["hello", "an answer"]);
        // No counter to press: the thread it replaced offered a blank page.
        expect(chatOf(id).branches, isEmpty);
        expect((await app.repo.openChat(id)).branches, isEmpty);
      },
    );

    // The replacement joins the siblings and takes one of them away in the same
    // record, so the threads either side of the emptied one are untouched.
    test("replacing an empty thread leaves the ones beside it alone", () async {
      final (id, controller, first, second) = await twoReplies();
      app.backend.scriptedEvents = const [DoneEvent(aborted: true)];
      await controller.regenerate(second);
      await waitIdle(id);
      final empty = messagesOf(id).last.id;
      expect(messagesOf(id).last.parts, isEmpty);

      app.backend.scriptedEvents = const [
        TextDelta("third answer"),
        DoneEvent(),
      ];
      await controller.regenerate(empty);
      await waitIdle(id);

      final third = messagesOf(id).last.id;
      expect(textOf(messagesOf(id).last), "third answer");
      expect(chatOf(id).threadsAt(third), [first, second, third]);
      expect((await app.repo.openChat(id)).branches, chatOf(id).branches);
    });

    test("a turn that said nothing but was written under is kept", () async {
      final (id, controller, empty) = await chatWithNothingSaid();
      await controller.send("are you there?");
      await waitIdle(id);

      await controller.regenerate(empty);
      await waitIdle(id);

      // The reply stayed empty, but a conversation happened under it and that
      // is not something to delete for the sake of a counter.
      final chat = chatOf(id);
      expect(chat.threadsAt(chat.messages.last.id), [
        empty,
        chat.messages.last.id,
      ]);
    });

    test(
      "regenerating an older thread joins them rather than nesting",
      () async {
        final (id, controller, first, second) = await twoReplies();
        await controller.stepThread(second, -1);

        app.backend.scriptedEvents = const [
          TextDelta("third answer"),
          DoneEvent(),
        ];
        await controller.regenerate(first);
        await waitIdle(id);

        final chat = chatOf(id);
        final third = chat.messages.last.id;
        expect(textOf(chat.messages.last), "third answer");
        expect(chat.threadsAt(third), [first, second, third]);
        expect(chat.threadIndex(third), 2);
      },
    );

    test("carrying on from an older thread adds to that one", () async {
      final (id, controller, _, second) = await twoReplies();
      await controller.stepThread(second, -1);

      app.backend.scriptedEvents = const [TextDelta("and then"), DoneEvent()];
      await controller.send("go on");
      await waitIdle(id);

      final messages = messagesOf(id).map(textOf);
      expect(messages, ["hello", "first answer", "go on", "and then"]);
      expect((await app.repo.openChat(id)).messages.map(textOf), messages);
    });
  });

  group("the log", () {
    late FakeChatStore store;

    // Over a fake store rather than a temp directory: what these check is which
    // records a turn wrote.
    setUp(() {
      store = FakeChatStore();
      app.dispose();
      app = TestApp.create(store: store);
    });

    List<ChatRecord> records(String id) => store.records(id);

    /// The chat as a reload would find it, rather than as the controller holds
    /// it.
    List<Message> reloaded(String id) => replay(store.records(id));

    // The one that pins the live path to the replay path: anything that appends
    // to a message without logging it breaks here.
    test("what is on screen is what a reload reads back", () async {
      app.backend.scriptedEvents = [
        const ReasoningDelta("weighing it up"),
        ReasoningEnd(
          text: "weighing it up",
          duration: const Duration(seconds: 2),
        ),
        const TextDelta("running it"),
        ToolCallEvent(
          ToolCall(id: "t1", name: "bash", argumentsJson: '{"command":"ls"}'),
        ),
        ToolResultEvent(
          ToolResult(callId: "t1", returnCode: 0, output: "a\nb"),
        ),
        const TextDelta("two files"),
        const DoneEvent(),
      ];

      final (id, _) = await chatWithOneTurn("what is here");

      expect(reloaded(id), messagesOf(id));
    });

    // What lets the turn be handed back to a provider a response at a time —
    // the reasoning block and the call it preceded have to stay together.
    test("parts are stamped with the response they came out of", () async {
      app.backend.scriptedEvents = [
        const ResponseStart("r1"),
        const ReasoningDelta("have a look"),
        const ReasoningEnd(duration: Duration(seconds: 1), signature: "sig-1"),
        ToolCallEvent(
          ToolCall(id: "t1", name: "bash", argumentsJson: '{"command":"ls"}'),
        ),
        ToolResultEvent(ToolResult(callId: "t1", returnCode: 0, output: "a")),
        const ResponseStart("r2"),
        const TextDelta("one file"),
        const DoneEvent(),
      ];

      final (id, _) = await chatWithOneTurn("what is here");

      final parts = reloaded(id).last.parts;
      final thinking = parts.whereType<ReasoningPart>().single;
      expect(thinking.responseId, "r1");
      expect(thinking.signature, "sig-1");
      expect(parts.whereType<ToolCallPart>().single.responseId, "r1");
      expect(parts.whereType<TextPart>().single.responseId, "r2");
    });

    test("text from two responses is kept as two parts", () async {
      app.backend.scriptedEvents = const [
        ResponseStart("r1"),
        TextDelta("running it"),
        ResponseStart("r2"),
        TextDelta("done"),
        DoneEvent(),
      ];

      final (id, _) = await chatWithOneTurn("go");

      expect(
        reloaded(
          id,
        ).last.parts.whereType<TextPart>().map((p) => (p.text, p.responseId)),
        [("running it", "r1"), ("done", "r2")],
      );
    });

    test("a turn killed mid-flight keeps what had already happened", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = [
        const TextDelta("looking"),
        ToolCallEvent(
          ToolCall(id: "t1", name: "bash", argumentsJson: '{"command":"ls"}'),
        ),
        ToolResultEvent(
          ToolResult(callId: "t1", returnCode: 0, output: "a\nb"),
        ),
      ];

      final (id, _) = await startTurn("what is here");
      await waitFor(
        () => reloaded(id).last.parts.whereType<ToolResultPart>().isNotEmpty,
        what: "the tool result reaching the log",
      );

      // Nothing has ended the turn, which is exactly the state a kill leaves.
      final stored = reloaded(id);
      expect(stored, hasLength(2));
      expect(
        stored.last.parts.whereType<ToolResultPart>().single.result.output,
        "a\nb",
      );
      expect(records(id).whereType<TurnEndRecord>(), isEmpty);

      app.backend.hold!.complete();
      await waitIdle(id);
    });

    test("a finished or failed turn is closed with why it ended", () async {
      for (final (events, reason) in [
        (const <AgentEvent>[DoneEvent()], TurnEnd.done),
        (const <AgentEvent>[ErrorEvent("nope"), DoneEvent()], TurnEnd.error),
      ]) {
        app.backend.scriptedEvents = events;
        final (id, _) = await chatWithOneTurn("hello");
        expect(
          records(id).last,
          isA<TurnEndRecord>().having((r) => r.reason, "reason", reason),
        );
      }
    });

    const context = ContextUsage(
      system: 1,
      tools: 1,
      profile: 0,
      instructions: 0,
      chat: 1,
    );

    test("each model call records who answered and what it took, and the "
        "reply sums them", () async {
      app.backend.scriptedEvents = const [
        ContextEvent(context, provider: "p1", model: "m1", outputTokens: 30),
        // A provider that said nothing of one call leaves the sum as it was.
        ContextEvent(context, provider: "p1", model: "m1"),
        ContextEvent(context, provider: "p1", model: "m1", outputTokens: 12),
        DoneEvent(),
      ];
      final (id, _) = await chatWithOneTurn("hello");

      final usage = records(id).whereType<UsageRecord>().toList();
      expect([for (final u in usage) u.outputTokens], [30, null, 12]);
      expect(records(id).last, isA<TurnEndRecord>());
      final live = messagesOf(id).last;
      final read = replay(records(id)).last;
      for (final reply in [live, read]) {
        expect(
          (reply.provider, reply.model, reply.outputTokens),
          ("p1", "m1", 42),
        );
      }
    });

    test("an interrupted turn keeps what its calls took, with nothing "
        "closing it", () async {
      app.backend.scriptedEvents = const [
        ContextEvent(context, provider: "p1", model: "m1", outputTokens: 30),
      ];
      final hold = app.backend.hold = Completer<void>();
      // Released however the test ends, so a failure fails rather than hangs.
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      final (id, controller) = await startTurn("hello");

      // Stopped once the call's end has reached the reply, as a real one
      // has long before anything stops it: the state says when, not a wait.
      final counted = Completer<void>();
      final watching = app.container.listen(chatDataViewProvider(id), (
        _,
        next,
      ) {
        final last = next.chat?.messages.lastOrNull;
        if (last?.outputTokens == 30 && !counted.isCompleted) {
          counted.complete();
        }
      }, fireImmediately: true);
      addTearDown(watching.close);
      await counted.future;
      await controller.interrupt();

      expect(records(id).whereType<TurnEndRecord>(), isEmpty);
      expect(replay(records(id)).last.outputTokens, 30);
    });

    test(
      "a turn the user stops is closed as aborted, not as an error",
      () async {
        app.backend.hold = Completer<void>();
        final (id, controller) = await startTurn("hello");
        await controller.abort();

        expect(
          records(id).last,
          isA<TurnEndRecord>().having(
            (r) => r.reason,
            "reason",
            TurnEnd.aborted,
          ),
        );
        app.backend.hold!.complete();
      },
    );

    test(
      "a branch is written as a record, and the log is only added to",
      () async {
        final (id, controller) = await chatWithOneTurn("hello");
        final before = [...records(id)];
        final userId = messagesOf(id).first.id;

        await controller.editAndResend(userId, "goodbye");
        await waitIdle(id);

        final after = records(id);
        expect(after.take(before.length), before);
        expect(after.length, greaterThan(before.length));
        // The thread it replaces is still readable, so nothing was forgotten.
        expect(after.whereType<RewindRecord>(), isEmpty);
        expect(
          after.whereType<MessageRecord>().map((r) => r.siblingOf).nonNulls,
          [userId],
        );
        expect(reloaded(id), messagesOf(id));
      },
    );

    test("what a branch puts on screen is what a reload reads back", () async {
      final (id, controller) = await chatWithOneTurn("hello");
      await controller.regenerate(messagesOf(id).last.id);
      await waitIdle(id);

      final chat = chatOf(id);
      final reload = chatFrom(chat.state, records(id));
      expect(reload.messages, chat.messages);
      expect(reload.branches, chat.branches);
    });

    group("carrying on an interrupted turn", () {
      final at = DateTime.utc(2026, 1, 1);

      /// A chat put in the store as a killed process would have left it: a
      /// prompt, a reply holding a command nothing answered, and no record
      /// closing the turn.
      Future<(String, HostedChat)> killedChat({
        List<MessagePart> reply = const [
          MessagePart.toolCall(
            toolCall: ToolCall(
              id: "c1",
              name: "bash",
              argumentsJson: '{"command":"ls"}',
            ),
          ),
        ],
      }) async {
        const id = "killed";
        await writeChatTo(
          store,
          Chat(
            state: ChatState(id: id, title: "t", createdAt: at, updatedAt: at),
            messages: [
              Message(
                id: "m1",
                role: MessageRole.user,
                createdAt: at,
                parts: const [MessagePart.text(text: "count the files")],
              ),
              Message(
                id: "m2",
                role: MessageRole.assistant,
                createdAt: at,
                parts: reply,
              ),
            ],
          ),
          finished: false,
        );
        final controller = app.container.read(hostedChatOf(id));
        await waitFor(
          () => app.container.read(chatDataViewProvider(id)).chat != null,
          what: "the chat loading",
        );
        return (id, controller);
      }

      test(
        "a reply nothing closed is offered, and carrying it on closes it",
        () async {
          final (id, controller) = await killedChat();
          expect(chatOf(id).unfinished, isTrue);

          await controller.resume();
          await waitIdle(id);

          expect(app.backend.prompts, isEmpty);
          expect(app.backend.resumes.single.history.map((m) => m.id), [
            "m1",
            "m2",
          ]);
          expect(
            records(id).last,
            isA<TurnEndRecord>().having(
              (r) => r.reason,
              "reason",
              TurnEnd.done,
            ),
          );
          expect(chatOf(id).unfinished, isFalse);
        },
      );

      // A reply may open with `!` (a markdown image); it is still the reply
      // Continue carries on, not a command's.
      test(
        "a reply whose text starts with a bang is carried on all the same",
        () async {
          final (id, controller) = await killedChat(
            reply: const [MessagePart.text(text: "![plot](plot.png)")],
          );
          await controller.resume();
          await waitIdle(id);

          expect(app.backend.resumes.single.history.map((m) => m.id), [
            "m1",
            "m2",
          ]);
          expect(
            records(id).last,
            isA<TurnEndRecord>().having(
              (r) => r.reason,
              "reason",
              TurnEnd.done,
            ),
          );
        },
      );

      // The whole point of resuming rather than regenerating: the command that
      // did run stays where it is, and the answer lands under it.
      test("what it produces goes on the end of the same reply", () async {
        app.backend.scriptedEvents = const [
          ResponseStart("r9"),
          TextDelta("two files"),
          DoneEvent(),
        ];
        final (id, controller) = await killedChat();
        final opened = records(id).whereType<MessageRecord>().length;

        await controller.resume();
        await waitIdle(id);

        expect(records(id).whereType<MessageRecord>(), hasLength(opened));
        final messages = reloaded(id);
        expect(messages, hasLength(2));
        expect(messages.last.parts.first, isA<ToolCallPart>());
        expect(
          messages.last.parts.whereType<TextPart>().single.text,
          "two files",
        );
        expect(messages, messagesOf(id));
      });

      // The reply already holds the ErrorPart the first attempt left in it, so
      // a turn whose outcome was read back off the parts would close as an
      // error again and go on being offered for ever.
      test("carrying on a turn that gave up closes it as done", () async {
        final (id, controller) = await killedChat();
        app.backend.scriptedEvents = const [ErrorEvent("nope"), DoneEvent()];
        await controller.resume();
        await waitIdle(id);

        expect(
          records(id).last,
          isA<TurnEndRecord>().having((r) => r.reason, "reason", TurnEnd.error),
        );

        app.backend.scriptedEvents = const [
          TextDelta("two files"),
          DoneEvent(),
        ];
        await controller.resume();
        await waitIdle(id);

        expect(
          records(id).last,
          isA<TurnEndRecord>().having((r) => r.reason, "reason", TurnEnd.done),
        );
      });
    });
  });

  // A restore or a relaunch, which is nobody pressing stop: what was running
  // comes back offered rather than recorded as ended.
  group("the app going away", () {
    /// A turn left open the way a real one is while the model is still working;
    /// not the harness's `heldTurn`, which drives a `ChatPage`.
    Future<String> runningTurn() async {
      app.backend
        ..scriptedEvents = [const TextDelta("Half an ans")]
        ..hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      final (id, _) = await startTurn("hello");
      await waitFor(
        () => textOf(messagesOf(id).last).isNotEmpty,
        what: "the reply to start",
      );
      // By hand: a scripted turn does not drive this — see
      // `packages/entoli_app/test/AGENTS.md`.
      app.backend.runningTurns.value = {id};
      return id;
    }

    test("interrupts the turns that are running", () async {
      final id = await runningTurn();

      await interruptLiveTurns(app.container);

      expect(app.container.read(chatDataViewProvider(id)).isRunning, isFalse);
      final stored = await app.store.load(id);
      expect(
        (await app.store.readRecords(id)).whereType<TurnEndRecord>(),
        isEmpty,
      );
      expect(stored.unfinished, isTrue);
      expect(stored.messages.last.plainText, "Half an ans");
    });

    // Reading the notifier for one would build a controller for a conversation
    // nobody is looking at; a reminder's turn closes its own log.
    test("builds no controller for a turn nothing is driving", () async {
      final chat = await app.repo.createChat();
      app.backend.runningTurns.value = {chat.state.id};

      await interruptLiveTurns(app.container);

      expect(
        app.container.exists(localChatHostProvider(chat.state.id)),
        isFalse,
      );
    });
  });

  group("automatic retry rounds", () {
    // No round waits out a real backoff: one that is let go at once, or held
    // until the test lets it, is the same round without the bet on a clock.
    setUp(() => app.retry.wait = (_, _) async {});

    /// A turn that fails retryably on every round: the send and every resume
    /// the controller makes get the same script, the last entry repeating.
    Future<(String, HostedChat)> failingTurn({
      int turnRetries = 0,
      bool retryable = true,
      String message = "connection lost",
    }) async {
      await app.seedSettings(AppSettings(turnRetries: turnRetries));
      app.backend.scriptedEvents = [
        ErrorEvent(message, retryable: retryable),
        DoneEvent(),
      ];
      final (id, controller) = await startTurn("hello");
      await waitIdle(id);
      return (id, controller);
    }

    test(
      "carries a retryable failure on, showing the row between rounds",
      () async {
        final backoff = Completer<void>();
        app.retry.wait = (_, _) => backoff.future;
        app.backend.scriptedRounds = [
          [ErrorEvent("connection lost", retryable: true), DoneEvent()],
          [TextDelta("now it worked"), DoneEvent()],
        ];
        final (id, controller) = await startTurn("hello");
        await waitFor(() => viewOf(id).retry != null, what: "the retry row");
        expect(viewOf(id).retry, contains("Retrying (1/5)"));
        expect(viewOf(id).isRunning, isTrue);
        expect(app.backend.resumes, isEmpty);

        backoff.complete();
        expect(await controller.turnDone, TurnEnd.done);
        expect(app.backend.resumes, hasLength(1));
        expect(textOf(messagesOf(id).last), "now it worked");
        expect(viewOf(id).isRunning, isFalse);
      },
    );

    test("gives up after the setting's count and ends in error", () async {
      final (id, controller) = await failingTurn(turnRetries: 2);

      expect(app.backend.resumes, hasLength(2));
      expect(
        messagesOf(id).last.parts.whereType<ErrorPart>().single.message,
        contains("connection lost"),
      );
      expect(controller.turnDone, isNull, reason: "already completed");
      expect(chatOf(id).unfinished, isTrue);
      final stored = await app.repo.openChat(id);
      expect(stored.messages.last.parts.whereType<ErrorPart>(), hasLength(1));
    });

    test(
      "neither off nor a failure nothing can carry on from retries",
      () async {
        for (final (retries, retryable) in [(0, true), (5, false)]) {
          app.backend.resumes.clear();
          final (id, _) = await failingTurn(
            turnRetries: retries,
            retryable: retryable,
          );
          expect(app.backend.resumes, isEmpty);
          expect(
            messagesOf(id).last.parts.whereType<ErrorPart>().single.message,
            contains("connection lost"),
          );
        }
      },
    );

    test("a chat deleted during the backoff is left with no turn", () async {
      final backoff = Completer<void>();
      app.retry.wait = (_, _) => backoff.future;
      app.backend.scriptedRounds = [
        [ErrorEvent("connection lost", retryable: true), DoneEvent()],
        [DoneEvent()],
      ];
      final (id, controller) = await startTurn("hello");
      await waitFor(() => viewOf(id).retry != null, what: "the retry row");
      final done = controller.turnDone;

      await app.repo.deleteChat(id);
      backoff.complete();
      await done;

      expect(viewOf(id).isRunning, isFalse);
      expect(app.backend.resumes, isEmpty);
    });

    test("stop during the backoff ends the turn without a resume", () async {
      final backoff = Completer<void>();
      app.retry.wait = (_, _) => backoff.future;
      await app.seedSettings(AppSettings(turnRetries: 3));
      app.backend.scriptedRounds = [
        [ErrorEvent("connection lost", retryable: true), DoneEvent()],
        [DoneEvent()],
      ];
      final (id, controller) = await startTurn("hello");
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).retry != null,
        what: "the retry row",
      );

      // The backoff is never let go: the stop alone has to end the turn, not
      // wait out whatever is left of it.
      await controller.interrupt();

      expect(app.backend.resumes, isEmpty);
      final view = app.container.read(chatDataViewProvider(id));
      expect(view.isRunning, isFalse);
      expect(view.retry, isNull);

      // A wait that runs out after the stop does not carry the turn on.
      backoff.complete();
      await TrackedDisk.atRest();
      expect(app.backend.resumes, isEmpty);
    });

    test("abort during the backoff ends the turn there and then", () async {
      app.retry.wait = (_, _) => Completer<void>().future;
      await app.seedSettings(AppSettings(turnRetries: 3));
      app.backend.scriptedRounds = [
        [ErrorEvent("connection lost", retryable: true), DoneEvent()],
        [DoneEvent()],
      ];
      final (id, controller) = await startTurn("hello");
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).retry != null,
        what: "the retry row",
      );

      final done = controller.turnDone!;
      await controller.abort();

      expect(await done, TurnEnd.aborted);
      expect(app.backend.resumes, isEmpty);
      expect(app.container.read(chatDataViewProvider(id)).isRunning, isFalse);
      // What a reload reads: stopped, not a failure to carry on.
      final ends = (await app.store.readRecords(id)).whereType<TurnEndRecord>();
      expect(ends.last.reason, TurnEnd.aborted);
    });

    test("notifies a failure only while the app is hidden", () async {
      await failingTurn(retryable: false, message: "provider down");
      expect(app.reminderAlarms.posted, isEmpty);

      app.appHidden = true;
      final (id, _) = await failingTurn(
        retryable: false,
        message: "provider down",
      );

      final posted = app.reminderAlarms.posted.single;
      expect(posted.chatId, id);
      expect(posted.channel, "turns");
      expect(posted.title, "New chat");
      expect(posted.body, contains("provider down"));
    });

    test(
      "does not notify a headless chat — the scheduler owns those",
      () async {
        app.appHidden = true;
        app.backend.scriptedEvents = const [
          ErrorEvent("provider down", retryable: false),
          DoneEvent(),
        ];
        final chat = await app.repo.createChat(meta: ChatMeta(headless: true));
        final controller = app.container.read(hostedChatOf(chat.state.id));
        await controller.send("hello");
        await waitIdle(chat.state.id);

        expect(app.reminderAlarms.posted, isEmpty);
      },
    );
  });

  group("moving the chat to another project", () {
    // The agent is the project's alone, so the project's own library — read
    // from its real sources by the reload — is what decides whether a mention
    // of it resolves.
    Future<TestApp> appWithProjectAgent() async {
      final app = TestApp.create();
      File(
          p.join(
            app.config.promptsDir(CompletionKind.agent, project: "work"),
            "checker.md",
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync("---\ndescription: Checks.\n---\nCheck it.");
      await app.container.read(promptLibraryProvider("work").notifier).reload();
      return app;
    }

    /// The predicate asks for the chat as well as the project — a building
    /// controller has neither, and null equals null.
    Future<void> moveAndReload(
      TestApp app,
      String chatId,
      String? project,
    ) async {
      await app.repo.moveChat(chatId, project);
      app.container.invalidate(localChatHostProvider(chatId));
      await waitFor(() async {
        final chat = app.container.read(chatDataViewProvider(chatId)).chat;
        return chat != null && chat.state.project == project;
      }, what: "the reloaded chat");
    }

    test(
      "the reloaded controller composes the next message against the new project",
      () async {
        final app = await appWithProjectAgent();
        addTearDown(app.dispose);
        final chat = await app.repo.createChat(project: "work");
        final controller = app.container.read(hostedChatOf(chat.state.id));
        await controller.send("@checker verify src.c");
        await waitIdle(chat.state.id, target: app);
        expect(
          app.backend.prompts.single.prompt.references,
          contains("@checker"),
        );

        await moveAndReload(app, chat.state.id, null);
        expect(
          app.container
              .read(chatDataViewProvider(chat.state.id))
              .chat!
              .state
              .project,
          isNull,
        );
        final reloaded = app.container.read(hostedChatOf(chat.state.id));
        await reloaded.send("@checker verify src.c");
        await waitIdle(chat.state.id, target: app);

        expect(app.backend.prompts.last.prompt.references, isEmpty);
      },
    );

    test("a chat rebuilt under its page answers the next message", () async {
      final (id, _) = await chatWithOneTurn("hello");
      final page = app.container.listen(chatDataViewProvider(id), (_, _) {});
      addTearDown(page.close);

      // What a move does to an open chat: a new room under the same page.
      app.container.invalidate(localChatHostProvider(id));
      final rebuilt = app.container.read(hostedChatOf(id));
      await rebuilt.send("and again");
      await waitIdle(id);

      expect(
        [for (final p in app.backend.prompts) p.prompt.plainText],
        ["hello", "and again"],
      );
    });

    test(
      "a chat whose controller was never built does not build one",
      () async {
        final chat = await app.repo.createChat(project: "work");
        await app.repo.moveChat(chat.state.id, null);

        expect(
          app.container.exists(localChatHostProvider(chat.state.id)),
          isFalse,
        );
      },
    );
  });

  group("the room", () {
    test(
      "a turn waiting on answers is waitingOnYou, and still running",
      () async {
        app.backend.scriptedEvents = const [
          QuestionRequestEvent(
            AskRequest(
              id: "q1",
              questions: [
                AskQuestion(
                  question: "Which one?",
                  options: [AskOption(label: "This one")],
                ),
              ],
            ),
          ),
        ];
        app.backend.hold = Completer<void>();
        addTearDown(() => app.backend.hold?.complete());
        final (id, _) = await startTurn("hello");
        await waitFor(
          () =>
              app.container.read(chatDataViewProvider(id)).roomPhase ==
              RoomPhase.waitingOnYou,
          what: "the question",
        );

        // The phase answers who may speak, not whether a turn is alive: the
        // spinner and the refusal to edit ride on isRunning, which is still set.
        final view = app.container.read(chatDataViewProvider(id));
        expect(view.roomPhase, RoomPhase.waitingOnYou);
        expect(view.isRunning, isTrue);
        app.backend.hold!.complete();
        await waitIdle(id);
        expect(
          app.container.read(chatDataViewProvider(id)).roomPhase,
          RoomPhase.open,
        );
        // Let the teardown see a finished hold rather than completing twice.
        app.backend.hold = null;
      },
    );

    test(
      "a mention list schedules the members' turns in mention order",
      () async {
        await _inTeam(app);
        // Pinned sequential, the settle rule's test: under relay the second
        // prompt goes out while the first still runs.
        await app.container
            .read(projectSettingsProvider("team").notifier)
            .setOmadaOrdering(OmadaOrdering.sequential);
        app.backend.scriptedRounds = [
          for (var i = 0; i < 4; i++) ...[
            const [TextDelta("done"), DoneEvent()],
          ],
        ];
        final (id, _) = await startTurn(
          "hello @explore and @build, look at the tests",
          project: "team",
        );
        await waitIdle(id, limit: const Duration(seconds: 5));

        final prompts = app.backend.prompts;
        // Both members run, in the order the message named them: the mention
        // list is the schedule.
        expect(prompts[0].participant, "explore");
        expect(prompts[1].participant, "build");
        // The second member answers the same prompt — the message was
        // addressed to them both, and it is one message on the log.
        expect(prompts[1].prompt.id, prompts[0].prompt.id);
        expect(
          messagesOf(id).where((m) => m.id == prompts[0].prompt.id),
          hasLength(1),
        );
      },
    );

    test("a direct chat is Athena's, whatever the prompt names", () async {
      // Omada off: the reply is the main agent's, using the named agent's
      // instructions.
      final (id, _) = await chatWithOneTurn("hello @explore, find the tests");

      expect(messagesOf(id).first.references, contains("@explore"));
      expect(messagesOf(id).last.author, "@athena");
      expect(app.backend.prompts.single.prompt.addressees, ["@athena"]);
    });

    test(
      "a command is not addressed to anyone it names, resent or not",
      () async {
        final (id, controller) = await chatWithOneTurn("!grep @explore src/");
        expect(messagesOf(id).last.author, "@athena");

        await controller.regenerate(messagesOf(id).last.id);
        await waitIdle(id);

        expect(messagesOf(id).last.author, "@athena");
      },
    );

    test(
      "an edit, and a regenerate of it, carry the prompt's author",
      () async {
        await _inTeam(app);
        final (id, controller) = await chatWithOneTurn("helo", project: "team");

        await controller.editAndResend(
          messagesOf(id).first.id,
          "hello @explore",
        );
        await waitIdle(id);
        expect(messagesOf(id).last.author, "@explore");

        await controller.regenerate(messagesOf(id).first.id);
        await waitIdle(id);
        expect(messagesOf(id).last.author, "@explore");
      },
    );

    test("regenerating a reply whose agent was deleted is answered as the "
        "prompt routes now: by Athena", () async {
      await _inTeam(app);
      final (id, controller) = await chatWithOneTurn(
        "hello @build",
        project: "team",
      );
      expect(messagesOf(id).last.author, "@build");

      // The library read from its real sources has no `build`: deleted.
      await app.container.read(promptLibraryProvider("team").notifier).reload();
      await controller.regenerate(messagesOf(id).last.id);
      await waitIdle(id);

      expect(app.backend.prompts.last.participant, "athena");
      expect(messagesOf(id).last.author, "@athena");
    });

    test("a reply naming another member hands the next turn to them", () async {
      await _inTeam(app);
      app.backend.scriptedRounds = [
        const [TextDelta("let me get @explore to confirm"), DoneEvent()],
        const [TextDelta("found them"), DoneEvent()],
      ];
      final (id, controller) = await startTurn(
        "hello @build, look at the tests",
        project: "team",
      );

      await waitFor(() => app.backend.prompts.length >= 2, what: "the handoff");
      await waitIdle(id);

      final messages = messagesOf(id);
      // The handoff's prompt is the mentioning reply itself, said again as
      // what the next member is answering.
      expect(app.backend.prompts[1].prompt.id, messages[1].id);
      expect(app.backend.prompts[1].participant, "explore");
      // The round's second reply is authored by the member it was addressed
      // to — the record's `author` is what the label reads.
      expect(messages.last.author, "@explore");
    });

    test("a say nobody else was asked may not be declined; a named say and a "
        "handoff may", () async {
      await _inTeam(app);
      app.backend.scriptedRounds = [
        const [TextDelta("over to @explore"), DoneEvent()],
        const [TextDelta("found them"), DoneEvent()],
        const [TextDelta("sure"), DoneEvent()],
      ];
      final (id, controller) = await startTurn(
        "hello @build, look at the tests",
        project: "team",
      );
      await waitFor(() => app.backend.prompts.length >= 2, what: "the handoff");
      await waitIdle(id);
      await controller.send("thanks, all done");
      await waitIdle(id);

      final sent = app.backend.prompts;
      expect(
        [for (final p in sent) (p.participant, p.mayDecline)],
        [("build", true), ("explore", true), ("athena", false)],
      );
    });

    test("a reply naming its own author hands off to nobody", () async {
      await _inTeam(app);
      app.backend.scriptedRounds = [
        const [TextDelta("hello @explore and @build"), DoneEvent()],
        const [TextDelta("hi"), DoneEvent()],
        const [TextDelta("never asked"), DoneEvent()],
      ];
      final (id, _) = await startTurn(
        "@explore greet the room",
        project: "team",
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      expect(
        [for (final p in app.backend.prompts) p.participant],
        ["explore", "build"],
      );
      expect(messagesOf(id)[1].addressees, ["@build"]);
    });

    test(
      "a reply's routing is stamped on its close and survives a reload",
      () async {
        await _inTeam(app);
        app.backend.scriptedRounds = [
          const [TextDelta("over to @explore"), DoneEvent()],
          const [TextDelta("done"), DoneEvent()],
        ];
        final (id, _) = await startTurn("@build look", project: "team");
        await waitIdle(id, limit: const Duration(seconds: 5));

        expect(messagesOf(id)[1].addressees, ["@explore"]);
        expect(messagesOf(id)[2].addressees, isEmpty);
        final reloaded = await app.repo.openChat(id);
        expect(reloaded.messages[1].addressees, ["@explore"]);
      },
    );

    test("a member named by several replies runs once", () async {
      app.dispose();
      app = TestApp.create(
        library: PromptLibrary([
          for (final name in ["explore", "build", "general"])
            PromptDocument.parse(
              CompletionKind.agent,
              name,
              "---\ndescription: $name\n---\n\nDo $name.\n",
            ),
        ]),
      );
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.parallel);
      app.backend.scriptedRounds = [
        const [TextDelta("ask @general"), DoneEvent()],
        const [TextDelta("ask @general too"), DoneEvent()],
        const [TextDelta("answered both"), DoneEvent()],
        const [TextDelta("never asked"), DoneEvent()],
      ];
      final (id, _) = await startTurn(
        "@explore and @build, look",
        project: "team",
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      final members = [for (final p in app.backend.prompts) p.participant];
      expect(members.where((m) => m == "general"), hasLength(1));
      // The one turn answers the newest reply, the older one in its history.
      final messages = messagesOf(id);
      final fromExplore = messages.firstWhere((m) => m.author == "@explore");
      final fromBuild = messages.firstWhere((m) => m.author == "@build");
      final general = app.backend.prompts.last;
      expect(general.prompt.id, fromBuild.id);
      expect(general.history.map((m) => m.id), contains(fromExplore.id));
    });

    test("the chain stops at the cap and the user resets it", () async {
      await _inTeam(app);
      // A cap of its own: the app default is ten, and three rounds is the
      // shape this test pins.
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaMaxGenerations(3);
      // Each reply hands to the other member: its own handle is not an
      // address.
      app.backend.scriptedRounds = [
        for (var i = 0; i < 10; i++) ...[
          const [TextDelta("see @explore and @build"), DoneEvent()],
        ],
      ];
      final (id, controller) = await startTurn(
        "hello @explore",
        project: "team",
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      // Three agent turns — the addressee and two handoffs — and the round
      // stops: the fifth scripted round is never asked for.
      expect(app.backend.prompts, hasLength(3));
      // The user speaking resets the round, so a new mention starts fresh.
      await controller.send("again @explore");
      await waitIdle(id, limit: const Duration(seconds: 5));
      expect(app.backend.prompts.length, greaterThan(4));
    });

    test(
      "each flip of the room's mode opens a section, and nothing else does",
      () async {
        await _inTeam(app);
        final team = app.container.read(
          projectSettingsProvider("team").notifier,
        );
        final (id, controller) = await startTurn(
          "hello @explore",
          project: "team",
        );
        await waitIdle(id, limit: const Duration(seconds: 5));
        await controller.send("plain follow-up");
        await waitIdle(id, limit: const Duration(seconds: 5));
        List<bool> sections(Chat chat) => [
          for (final s in Transcript.of("", chat).rows.whereType<ModeRow>())
            s.omada,
        ];
        // A repeat stamp of the same mode is not a flip.
        expect(sections(await app.repo.openChat(id)), [true]);

        await team.setOmada(false);
        await controller.send("plain message");
        await waitIdle(id, limit: const Duration(seconds: 5));
        await team.setOmada(true);
        await controller.send("another message");
        await waitIdle(id, limit: const Duration(seconds: 5));

        // Only the openers carry the mode, and the off one bounds the section.
        expect(messagesOf(id).map((m) => m.omadaOn).nonNulls, [
          true,
          true,
          false,
          true,
        ]);
        expect(sections(await app.repo.openChat(id)), [true, false, true]);
      },
    );

    test(
      "a silent reply is on the log, not the page, and hands to no one",
      () async {
        await _inTeam(app);
        app.backend.scriptedRounds = [_silent];
        final (id, _) = await startTurn(
          "hello @explore, want this?",
          project: "team",
        );
        await waitIdle(id, limit: const Duration(seconds: 5));

        final reply = messagesOf(id).last;
        expect(endedSilently(reply), isTrue);
        expect(reply.addressees, isEmpty);
        expect(app.backend.prompts, hasLength(1));
        // The reason is kept for the record.
        final reloaded = await app.repo.openChat(id);
        expect(
          reloaded.messages.last.parts
              .whereType<ToolCallPart>()
              .single
              .toolCall
              .argumentsJson,
          contains("Not for me."),
        );
        expect(
          Transcript.of(id, chatOf(id)).rows.whereType<MessageRow>(),
          hasLength(1),
        );
      },
    );

    test("a silent reply does not cancel what the user scheduled", () async {
      await _inTeam(app);
      app.backend.scriptedFor = {
        "explore": [_silent],
        "build": [
          const [TextDelta("on it"), DoneEvent()],
        ],
      };
      final (id, _) = await startTurn(
        "@explore and @build, have a look",
        project: "team",
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      // The two reach the backend in either order.
      expect([
        for (final p in app.backend.prompts) p.participant,
      ], unorderedEquals(["explore", "build"]));
      final replies = {for (final m in messagesOf(id)) m.author: m};
      expect(endedSilently(replies["@explore"]!), isTrue);
      expect(textOf(replies["@build"]!), "on it");
    });

    for (final ordering in [
      OmadaOrdering.parallel,
      OmadaOrdering.relay,
      null,
    ]) {
      test(
        "${ordering?.name ?? "the default"} ordering fans a mention list out at once",
        () async {
          await _inTeam(app);
          if (ordering != null) {
            await app.container
                .read(projectSettingsProvider("team").notifier)
                .setOmadaOrdering(ordering);
          }
          // Both turns hold until this completes: a fan-out is two turns in
          // flight, not one after another.
          app.backend.hold = Completer<void>();
          addTearDown(() => app.backend.hold?.complete());
          final (id, _) = await startTurn(
            "@explore and @build, have a look",
            project: "team",
          );

          await waitFor(
            () => app.backend.prompts.length >= 2,
            what: "the fan-out",
            limit: const Duration(seconds: 5),
          );
          expect(app.backend.hold?.isCompleted, isFalse);
          // Each turn loads its settings before reaching the backend, so the
          // two arrive in either order; the replies open in the order named.
          expect([
            for (final p in app.backend.prompts) p.participant,
          ], unorderedEquals(["explore", "build"]));
          expect(
            [
              for (final m in messagesOf(id))
                if (m.role == MessageRole.assistant) m.author,
            ],
            ["@explore", "@build"],
          );

          app.backend.hold?.complete();
          app.backend.hold = null;
          await waitIdle(id, limit: const Duration(seconds: 5));
        },
      );
    }

    test("a handoff under parallel ordering waits for the siblings", () async {
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.parallel);
      app.backend.scriptedFor = {
        "explore": [
          const [TextDelta("over to @build"), DoneEvent()],
        ],
        "build": [
          const [TextDelta("done here"), DoneEvent()],
          // The settle-first wave: build's handoff runs only once both
          // siblings of the first wave are finished.
          const [TextDelta("build speaking"), DoneEvent()],
        ],
      };
      final (id, _) = await startTurn(
        "@explore and @build, split this up",
        project: "team",
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      // The first wave was two turns; the handoff from explore's reply is
      // the third prompt, dispatched at the settle the wave caused.
      expect(app.backend.prompts, hasLength(3));
      expect(app.backend.prompts[2].participant, "build");
    });

    test("relay hands off while a sibling still holds the floor", () async {
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.relay);
      // Under crossfire this handoff would wait for explore's settle; under
      // relay it runs beside it.
      app.backend.hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      app.backend.scriptedRounds = [
        const [TextDelta("over to @build"), DoneEvent()],
      ];
      final (id, _) = await startTurn(
        "hello @explore, look at the tests",
        project: "team",
      );
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the handoff",
        limit: const Duration(seconds: 5),
      );

      // Two prompts while the hold is still up: the handoff ran while the
      // first turn's stream is held open beside it.
      expect(app.backend.hold?.isCompleted, isFalse);
      expect(app.backend.prompts[1].participant, "build");
      // The handoff's prompt is explore's mentioning reply, said again as
      // what the next member is answering.
      expect(app.backend.prompts[1].prompt.id, messagesOf(id)[1].id);

      app.backend.hold?.complete();
      app.backend.hold = null;
      app.backend.scriptedRounds = [
        const [TextDelta("on it"), DoneEvent()],
      ];
      await waitIdle(id, limit: const Duration(seconds: 5));
      expect(app.backend.prompts, hasLength(2));
    });

    test("relay answers a say for an idle member at once", () async {
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.relay);
      app.backend.hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      app.backend.scriptedRounds = [
        const [TextDelta("on it")],
      ];
      final (id, controller) = await startTurn(
        "hello @explore, take your time",
        project: "team",
      );
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      // Said for a member with no turn in flight: relay starts it at once,
      // mid-sibling-turn.
      await controller.send("and @build after this");
      final chat = app.container.read(chatDataViewProvider(id)).chat!;
      final said = chat.messages
          .where((m) => textOf(m) == "and @build after this")
          .single;
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the say for the idle member",
        limit: const Duration(seconds: 5),
      );
      expect(app.backend.hold?.isCompleted, isFalse);
      expect(app.backend.prompts[1].participant, "build");
      // The turn ran on the message the log already holds, not a second
      // composition of the same words.
      expect(app.backend.prompts[1].prompt.id, said.id);

      app.backend.hold?.complete();
      app.backend.hold = null;
      app.backend.scriptedRounds = [
        const [TextDelta("done"), DoneEvent()],
        const [TextDelta("done too"), DoneEvent()],
      ];
      await waitIdle(id, limit: const Duration(seconds: 5));
      expect(
        messagesOf(id).where((m) => textOf(m) == "and @build after this"),
        hasLength(1),
      );
    });

    test("relay respects the cap with two waves in flight", () async {
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.relay);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaMaxGenerations(2);
      // Explore hands to build, build's turn completes and hands again —
      // the second handoff is generation 2, past the cap, and is dropped at
      // dispatch while the queued user prompt behind it is kept.
      app.backend.scriptedRounds = [
        const [TextDelta("over to @build"), DoneEvent()],
        const [TextDelta("see @explore"), DoneEvent()],
      ];
      final (id, _) = await startTurn("hello @explore", project: "team");
      await waitIdle(id, limit: const Duration(seconds: 5));

      // The addressee and one handoff; explore's second mention would be
      // generation 2 and the cap stopped it.
      expect(app.backend.prompts, hasLength(2));
      expect(app.backend.prompts[1].participant, "build");
    });

    test("a relay round ended in error clears the lanes", () async {
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.relay);
      // Explore's turn fails; whatever the round had scheduled after it — the
      // say queued for explore's own lane — is a round the user stopped by
      // that failure.
      app.backend.hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      app.backend.scriptedRounds = [
        [ErrorEvent("provider down", retryable: false)],
      ];
      final (id, controller) = await startTurn(
        "hello @explore",
        project: "team",
      );
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      await controller.send("again @explore, one more thing");

      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitIdle(id, limit: const Duration(seconds: 5));

      expect(app.backend.prompts, hasLength(1));
      // And a fresh mention runs again: the round is over, not stuck.
      app.backend.scriptedRounds = [
        const [TextDelta("on it"), DoneEvent()],
      ];
      await controller.send("hello @build, you are next");
      await waitIdle(id, limit: const Duration(seconds: 5));
      expect(app.backend.prompts.last.participant, "build");
    });

    test(
      "a retried turn resumes its own reply while a sibling streams",
      () async {
        await _inTeam(app);
        await app.container
            .read(projectSettingsProvider("team").notifier)
            .setOmadaOrdering(OmadaOrdering.relay);
        await app.container
            .read(appSettingsProvider.notifier)
            .setTurnRetries(1);
        final held = Completer<void>();
        app.retry.wait = (_, _) => held.future;
        // Build's say opens a turn beside it — its reply is the last
        // assistant message by the time the recovery lands — and the round
        // must still have appended to explore's reply, not build's.
        app.backend.scriptedRounds = [
          [ErrorEvent("connection lost", retryable: true), DoneEvent()],
          [TextDelta("on it"), DoneEvent()],
          [TextDelta("recovered"), DoneEvent()],
        ];
        final (id, controller) = await startTurn(
          "hello @explore",
          project: "team",
        );
        await waitFor(
          () => app.container.read(chatDataViewProvider(id)).retry != null,
          what: "the retry row",
        );

        // Build's turn opens while explore's round waits out its backoff,
        // which is held until it has.
        await controller.send("and @build now");
        await waitFor(
          () => app.backend.prompts.length >= 2,
          what: "build's turn",
        );
        held.complete();
        await waitFor(
          () => app.backend.resumes.isNotEmpty,
          what: "the retry round",
        );
        await waitIdle(id, limit: const Duration(seconds: 5));

        // The recovery is on explore's reply — the one the round owns — and
        // build's reply is untouched by it.
        final messages = messagesOf(id);
        expect(textOf(messages[1]), "recovered");
        expect(textOf(messages[3]), "on it");
        expect(app.backend.resumes, hasLength(1));
        expect(app.backend.resumes.single.participant, "explore");
      },
    );

    test(
      "a say for a member already speaking queues for their next turn",
      () async {
        await _inTeam(app);
        // The member's turn holds the floor: its scripted round carries no
        // DoneEvent and the hold keeps the stream open, so the room is busy
        // the whole time.
        app.backend.hold = Completer<void>();
        app.backend.scriptedRounds = [
          const [TextDelta("working on it")],
          const [TextDelta("again, done"), DoneEvent()],
        ];
        addTearDown(() => app.backend.hold?.complete());
        final (id, controller) = await startTurn(
          "hello @explore, take your time",
          project: "team",
        );
        await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

        // Said to the member who is already speaking, held for after.
        await controller.send("again @explore, one more thing", queue: true);
        final chat = app.container.read(chatDataViewProvider(id)).chat!;
        final said = chat.messages
            .where((m) => textOf(m) == "again @explore, one more thing")
            .single;

        // The send returns once the room has decided, and a turn it opened
        // would have its reply on the chat by then: there is none, so the say
        // is queued rather than a parallel turn.
        expect(
          chat.messages.where((m) => m.role == MessageRole.assistant),
          hasLength(1),
          reason:
              "a say for a busy member must queue, not spawn a parallel turn",
        );
        expect(app.backend.prompts, hasLength(1));

        // The settle runs it: the same member's turn, on the message the log
        // already holds.
        app.backend.hold?.complete();
        app.backend.hold = null;
        await waitIdle(id, limit: const Duration(seconds: 5));

        expect(app.backend.prompts, hasLength(2));
        expect(app.backend.prompts[1].participant, "explore");
        expect(app.backend.prompts[1].prompt.id, said.id);
        expect(
          messagesOf(
            id,
          ).where((m) => textOf(m) == "again @explore, one more thing"),
          hasLength(1),
        );
      },
    );

    test("a say in a direct chat queues for the room's settle too", () async {
      // Omada off: the say addresses nobody.
      app.backend.hold = Completer<void>();
      app.backend.scriptedRounds = [
        const [TextDelta("thinking")],
        const [TextDelta("later, done"), DoneEvent()],
      ];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      await controller.send("one more thing", queue: true);

      // The send returns once the room has decided, and a turn it opened
      // would have its reply on the chat by then: there is none.
      expect(
        app.container
            .read(chatDataViewProvider(id))
            .chat!
            .messages
            .where((m) => m.role == MessageRole.assistant),
        hasLength(1),
        reason: "a say to a busy room must queue, not spawn a turn",
      );
      expect(app.backend.prompts, hasLength(1));

      // The settle runs it: the main agent's turn, on the message the log
      // already holds.
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the queued say",
        limit: const Duration(seconds: 5),
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      final chat = app.container.read(chatDataViewProvider(id)).chat!;
      final said = chat.messages
          .where((m) => textOf(m) == "one more thing")
          .single;
      expect(app.backend.prompts, hasLength(2));
      expect(app.backend.prompts[1].participant, "athena");
      expect(app.backend.prompts[1].prompt.id, said.id);
      expect(
        messagesOf(id).where((m) => textOf(m) == "one more thing"),
        hasLength(1),
      );
    });

    test(
      "a queued say leaves the task list up, and it outlives the turn",
      () async {
        app.backend
          ..scriptedRounds = [
            [
              ToolCallEvent(
                ToolCall(
                  id: "c-todo",
                  name: todoToolName,
                  argumentsJson: jsonEncode({
                    "todos": [
                      {"content": "Read the parser", "status": "completed"},
                      {"content": "Run the tests", "status": "in_progress"},
                    ],
                  }),
                ),
              ),
              ToolResultEvent(
                ToolResult(
                  callId: "c-todo",
                  returnCode: 0,
                  output: "1 of 2 tasks done.",
                ),
              ),
              const TextDelta("running them now"),
            ],
            const [TextDelta("and done"), DoneEvent()],
          ]
          ..hold = Completer<void>();
        addTearDown(() => app.backend.hold?.complete());
        final (id, controller) = await startTurn("take your time");
        await waitFor(
          () => viewOf(id).chat!.todos != null,
          what: "the task list",
        );

        // On the log at once, with no reply behind it yet.
        await controller.send("one more thing", queue: true);
        expect(viewOf(id).isRunning, isTrue);
        expect(viewOf(id).chat!.todos, isNotNull);

        app.backend.hold?.complete();
        app.backend.hold = null;
        await waitFor(
          () => app.backend.prompts.length >= 2,
          what: "the queued say",
          limit: const Duration(seconds: 5),
        );
        await waitIdle(id, limit: const Duration(seconds: 5));

        expect(viewOf(id).chat!.todos!.items.last.content, "Run the tests");
      },
    );

    /// A chat whose first reply wrote one task of [status] and was followed by
    /// three exchanges, so the reminder gap has passed.
    Future<(String, List<Message>)> seededTodo(String status) async {
      final made = await app.repo.createChat();
      Message ask(String id, String text) => Message(
        id: id,
        role: MessageRole.user,
        createdAt: DateTime(2026),
        addressees: const ["@athena"],
        parts: [MessagePart.text(text: text)],
      );
      Message reply(String id, List<MessagePart> parts) => Message(
        id: id,
        role: MessageRole.assistant,
        createdAt: DateTime(2026),
        author: "@athena",
        parts: parts,
      );
      final seeded = [
        ask("p0", "do the work"),
        reply("r0", [
          MessagePart.toolCall(
            toolCall: ToolCall(
              id: "c-todo",
              name: todoToolName,
              argumentsJson: jsonEncode({
                "todos": [
                  {"content": "Run the tests", "status": status},
                ],
              }),
            ),
          ),
          MessagePart.toolResult(
            result: ToolResult(
              callId: "c-todo",
              returnCode: 0,
              output: "0 of 1 tasks done.",
            ),
          ),
        ]),
        for (var i = 1; i <= 3; i++) ...[
          ask("p$i", "follow-up $i"),
          reply("r$i", [MessagePart.text(text: "reply $i")]),
        ],
      ];
      await app.writeChat(made.copyWith(messages: seeded));
      return (made.state.id, seeded);
    }

    test(
      "a task list left open is reminded on the log ahead of the next prompt",
      () async {
        final (id, seeded) = await seededTodo("in_progress");
        app.backend.scriptedEvents = const [TextDelta("ok"), DoneEvent()];
        final controller = app.container.read(hostedChatOf(id));
        await controller.send("what is left?");
        await waitIdle(id);

        final messages = messagesOf(id);
        expect(messages, hasLength(seeded.length + 3));
        final notice = messages[seeded.length];
        // The app's own note, not a prompt the user sent.
        expect(notice.role, MessageRole.system);
        expect(isSystemNotification(textOf(notice)), isTrue);
        expect(textOf(notice), contains("Run the tests"));
        expect(textOf(messages[seeded.length + 1]), "what is left?");
        expect(messages.last.role, MessageRole.assistant);

        // The turn's own history already holds the reminder, ahead of the
        // prompt it was opening.
        expect(app.backend.prompts.single.history.last.id, notice.id);
      },
    );

    test("a finished task list is not reminded of", () async {
      final (id, seeded) = await seededTodo("completed");
      app.backend.scriptedEvents = const [TextDelta("ok"), DoneEvent()];
      final controller = app.container.read(hostedChatOf(id));
      await controller.send("what is left?");
      await waitIdle(id);

      final messages = messagesOf(id);
      expect(messages, hasLength(seeded.length + 2));
      expect(messages.any((m) => isSystemNotification(textOf(m))), isFalse);
    });

    test("a say over a running turn steers it, landing in its reply", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("looking")];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      await controller.send("use the other file");

      // Waiting for the turn's next step: not on the log, and no turn of
      // its own.
      var view = app.container.read(chatDataViewProvider(id));
      expect(view.steering.map(textOf), ["use the other file"]);
      expect(
        view.chat!.messages.where((m) => textOf(m) == "use the other file"),
        isEmpty,
      );

      app.backend.deliverSteers();
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).steering.isEmpty,
        what: "the steer read",
      );
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitIdle(id, limit: const Duration(seconds: 5));

      expect(app.backend.prompts, hasLength(1));
      view = app.container.read(chatDataViewProvider(id));
      final reply = view.chat!.messages.last;
      expect(reply.role, MessageRole.assistant);
      expect(reply.parts.whereType<SteerPart>().map((p) => textOf(p.message)), [
        "use the other file",
      ]);
      final logged = messagesOf(id).last;
      expect(logged.parts.whereType<SteerPart>(), hasLength(1));
    });

    test("a steer the turn never read is said after it", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedRounds = [
        const [TextDelta("thinking")],
        const [TextDelta("later, done"), DoneEvent()],
      ];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      await controller.send("one more thing");
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the unread steer",
        limit: const Duration(seconds: 5),
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      final said = messagesOf(id).where((m) => textOf(m) == "one more thing");
      expect(said, hasLength(1));
      expect(said.single.role, MessageRole.user);
      expect(app.backend.prompts[1].prompt.id, said.single.id);
      expect(app.container.read(chatDataViewProvider(id)).steering, isEmpty);
    });

    test("a waiting steer can be sent after the turn, or taken back", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedRounds = [
        const [TextDelta("thinking")],
        const [TextDelta("later, done"), DoneEvent()],
      ];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      // What the composer asks before offering the choice: a command waits.
      expect(controller.steers("keep this for later"), isTrue);
      expect(controller.steers("!ls"), isFalse);
      expect(controller.steers("/compact"), isFalse);

      await controller.send("keep this for later");
      final picture = Attachment(
        filename: "shot.png",
        mimeType: "image/png",
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      await controller.send("never mind", attachments: [picture]);
      final steering = app.container.read(chatDataViewProvider(id)).steering;
      await controller.queueSteer(steering.first.id);
      // Back as the composer held it, the file read back off the chat.
      final back = await controller.withdrawSay(steering.last.id);
      expect(back?.text, "never mind");
      expect(back?.attachments.single.filename, "shot.png");
      expect(back?.attachments.single.bytes, [1, 2, 3]);
      // Gone from the chat: nothing names it, and a resend saves its own.
      expect(
        await app.store.readResource(id, steering.last.files.single.resource),
        isNull,
      );

      // Neither is the turn's to read any more; the queued one is on the log.
      expect(app.container.read(chatDataViewProvider(id)).steering, isEmpty);
      expect(app.backend.steers!.take(), isEmpty);
      expect(
        app.container.read(chatDataViewProvider(id)).chat!.messages.map(textOf),
        contains("keep this for later"),
      );

      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the queued say",
        limit: const Duration(seconds: 5),
      );
      await waitIdle(id, limit: const Duration(seconds: 5));
      expect(app.backend.prompts, hasLength(2));
      expect(messagesOf(id).map(textOf), isNot(contains("never mind")));
    });

    test("a queued say waits above the composer until its turn", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedRounds = [
        const [TextDelta("thinking")],
        const [TextDelta("later, done"), DoneEvent()],
      ];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      await controller.send("then review it", queue: true);

      // On the log, but drawn above the composer, so the running reply is
      // still the conversation's last row.
      var view = app.container.read(chatDataViewProvider(id));
      expect(view.queued.map(textOf), ["then review it"]);
      expect(view.chat!.messages.last.id, view.queued.single.id);
      expect(view.drawn!.messages.last.role, MessageRole.assistant);

      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the queued say",
        limit: const Duration(seconds: 5),
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      view = app.container.read(chatDataViewProvider(id));
      expect(view.queued, isEmpty);
      expect(view.drawn!.messages.map(textOf), contains("then review it"));
    });

    test("a queued say can be said into the running turn instead", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("looking")];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      await controller.send("do it now", queue: true);
      final queued = app.container.read(chatDataViewProvider(id)).queued.single;

      expect(await controller.steerQueued(queued.id), isTrue);

      final view = app.container.read(chatDataViewProvider(id));
      expect(view.queued, isEmpty);
      expect(view.steering.map(textOf), ["do it now"]);
      // The queued one stays on the log, never said and never drawn.
      final logged = messagesOf(id).singleWhere((m) => m.id == queued.id);
      expect(logged.retraction, Retraction.beforeItsTurn);
      expect(drawnAsRow(logged), isFalse);

      app.backend.deliverSteers();
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).steering.isEmpty,
        what: "the steer read",
      );
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitIdle(id, limit: const Duration(seconds: 5));

      expect(app.backend.prompts, hasLength(1));
      final reply = messagesOf(
        id,
      ).lastWhere((m) => m.role == MessageRole.assistant);
      expect(reply.parts.whereType<SteerPart>().map((p) => textOf(p.message)), [
        "do it now",
      ]);
    });

    test("a steer is asked to be read now; a queued say is not", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("looking")];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      await controller.send("read me now");
      await controller.send("wait for later", queue: true);
      final view = app.container.read(chatDataViewProvider(id));
      final steered = view.steering.single;
      final queued = view.queued.single;

      expect(controller.steerNow(steered.id), isTrue);
      expect(controller.steerNow(queued.id), isFalse);
      expect(controller.steerNow("no such say"), isFalse);
      // A request, not a read: the turn is the one that takes the say.
      expect(app.backend.steers!.preempts.value, 1);
      expect(
        app.container.read(chatDataViewProvider(id)).steering.map(textOf),
        ["read me now"],
      );
    });

    test("a queued say can be taken back, or removed", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("thinking")];
      addTearDown(() => app.backend.hold?.complete());
      final (id, controller) = await startTurn("hello, take your time");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      final picture = Attachment(
        filename: "shot.png",
        mimeType: "image/png",
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      await controller.send(
        "look at this",
        attachments: [picture],
        queue: true,
      );
      await controller.send("never mind", queue: true);
      final queued = app.container.read(chatDataViewProvider(id)).queued;

      final back = await controller.withdrawSay(queued.first.id);
      await controller.removeSay(queued.last.id);

      expect(back?.text, "look at this");
      expect(back?.attachments.single.bytes, [1, 2, 3]);
      expect(
        await app.store.readResource(id, queued.first.files.single.resource),
        isNull,
      );
      expect(app.container.read(chatDataViewProvider(id)).queued, isEmpty);
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitIdle(id, limit: const Duration(seconds: 5));
      expect(app.backend.prompts, hasLength(1));
      final view = app.container.read(chatDataViewProvider(id));
      expect(
        view.drawn!.messages.where(drawnAsRow).map(textOf),
        isNot(anyOf(contains("look at this"), contains("never mind"))),
      );
    });

    test("a handoff survives a settle the schedule holds something", () async {
      // A schedule non-empty at the settle must not stop the reply's handoff
      // from being parked for the wave's settle.
      await _inTeam(app);
      await app.container
          .read(projectSettingsProvider("team").notifier)
          .setOmadaOrdering(OmadaOrdering.sequential);
      app.backend.hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
      app.backend.scriptedRounds = [
        const [TextDelta("over to @build")],
        const [TextDelta("got it, done"), DoneEvent()],
        const [TextDelta("looking, done"), DoneEvent()],
        const [TextDelta("on it, done"), DoneEvent()],
      ];
      final (id, controller) = await startTurn(
        "hello @explore, take your time",
        project: "team",
      );
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

      // Sequential order dispatches only the first of them at the settle, so
      // the schedule is not empty when the settle runs.
      await controller.send("and @build after this");
      await controller.send("and also take a look");
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitFor(
        () => app.backend.prompts.length >= 4,
        what: "the parked handoff",
        limit: const Duration(seconds: 5),
      );
      await waitIdle(id, limit: const Duration(seconds: 5));

      final messages = messagesOf(id);
      expect(app.backend.prompts[1].participant, "build");
      expect(app.backend.prompts[1].prompt.id, messages[2].id);
      expect(app.backend.prompts[2].participant, "athena");
      expect(app.backend.prompts[2].prompt.id, messages[3].id);
      expect(app.backend.prompts[3].participant, "build");
      expect(app.backend.prompts[3].prompt.id, messages[1].id);
    });

    test("a message naming no known member is answered by Athena", () async {
      await _inTeam(app);
      for (final text in ["plain hello", "hello @nobody-knows-me"]) {
        final (id, _) = await chatWithOneTurn(text, project: "team");
        final sent = app.backend.prompts.last;
        expect(sent.participant, "athena");
        expect(sent.prompt.addressees, ["@athena"]);
        expect(messagesOf(id).last.author, "@athena");
      }
    });

    test(
      "the say the room routed to one member records who it addressed",
      () async {
        await _inTeam(app);
        final (id, _) = await chatWithOneTurn(
          "hello @explore",
          project: "team",
        );

        // The routing record rides the say: the room's own answer to who a say
        // was for, worded for every other participant by the projection — the
        // record on screen reads the same as the copy the backend worded.
        final say = messagesOf(id).first;
        expect(say.references, contains("@explore"));
        expect(say.addressees, ["@explore"]);
        expect(app.backend.prompts.single.prompt.addressees, ["@explore"]);
        // And the author stamp rides the reply, as the sync's covered ids
        // expect.
        expect(messagesOf(id).last.author, "@explore");
      },
    );

    test("a queued say records who it is for, at say time", () async {
      await _inTeam(app);
      app.backend.hold = Completer<void>();
      app.backend.scriptedRounds = [
        const [TextDelta("hello from explore")],
        const [TextDelta("on it"), DoneEvent()],
      ];
      final (id, controller) = await startTurn(
        "hello @explore",
        project: "team",
      );
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      await controller.send("now look at the tests, @build");
      app.backend.hold?.complete();
      app.backend.hold = null;
      await waitIdle(id, limit: const Duration(seconds: 5));

      // The stamp rode the say when it landed, and every later reader — the
      // build turn the room dispatched among its replies — words it from the
      // log's record.
      final buildSay = messagesOf(id)[2];
      expect(buildSay.addressees, ["@build"]);
      expect(app.backend.prompts.last.prompt.addressees, ["@build"]);
      expect(app.backend.prompts.last.participant, "build");
    });

    /// A trigger fire through the real driver, into a chat that already had a
    /// turn.
    Future<String> fire(String? project, String text) async {
      final (id, _) = await chatWithOneTurn(
        "kick things off",
        project: project,
      );
      final driver = app.container.read(
        Provider<HostedChatTurnSender>((ref) => HostedChatTurnSender(ref)),
      );
      await driver.send(id, text);
      await waitIdle(id, limit: const Duration(seconds: 5));
      return id;
    }

    test(
      "a trigger fire naming a member is a say the room routes to them",
      () async {
        await _inTeam(app);
        const text = "@explore\n\ncheck the builds\n\n(schedule: 9:00)";
        final id = await fire("team", text);

        expect(app.backend.prompts.last.participant, "explore");
        expect(app.backend.prompts.last.prompt.plainText, text);
        expect(messagesOf(id).last.author, "@explore");
      },
    );

    test("a trigger fire naming no member reaches Athena", () async {
      await _inTeam(app);
      final id = await fire("team", "check the builds\n\n(schedule: 9:00)");

      expect(app.backend.prompts.last.participant, "athena");
      expect(messagesOf(id).last.author, "@athena");
    });

    // Omada off: no promotion, no stamp — the mention rides inline.
    test(
      "a direct chat takes a member's fire as instruction material",
      () async {
        final id = await fire(null, "@explore\n\ncheck the builds");

        expect(app.backend.prompts.last.participant, "athena");
        expect(messagesOf(id).last.author, "@athena");
        expect(app.backend.prompts.last.prompt.plainText, contains("@explore"));
      },
    );
  });
  group("a banner answer through the controller", () {
    // The controller invalidates the project tiers after an answer, so the
    // settings pages reflect what the prompt granted without a restart; the
    // answer also reaches the turn's settings, which the backend drives the
    // agent with.
    test("always in project lands the rule where the settings read", () async {
      const approval = ToolApproval(
        id: "call-1",
        toolName: "bash",
        argumentsText: "git status",
        argumentsJson: '{"command": "git status"}',
      );
      app.backend.scriptedEvents = [ApprovalRequestEvent(approval)];
      app.backend.hold = Completer<void>();
      final (id, controller) = await startTurn("run git status");
      // The banner event is yielded as the stream parks on the hold; wait for
      // the banner itself rather than a beat of the loop.
      await waitFor(
        () => app.container
            .read(chatDataViewProvider(id))
            .approvals
            .values
            .expand((a) => a)
            .isNotEmpty,
        what: "the approval banner",
      );
      final banner = app.container
          .read(chatDataViewProvider(id))
          .approvals
          .values
          .expand((a) => a)
          .first;
      expect(banner.toolName, "bash");

      await controller.respondApproval(
        banner.id,
        ApprovalResponse.alwaysAllowProject,
        approval: banner,
      );
      if (app.backend.hold?.isCompleted == false) {
        app.backend.hold?.complete();
      }
      await waitIdle(id);

      // The tier the answer named, read from disk the way a restart would.
      final settings = app.storedProjectSettings(null);
      expect(
        settings.permissions.map((r) => r.pattern),
        contains("git status *"),
      );
      // The provider was invalidated: the container's read is the fresh one.
      expect(
        app.container
            .read(projectSettingsProvider(null))
            .permissions
            .map((r) => r.pattern),
        contains("git status *"),
      );
    });

    test("the three tiers compose into the turn's settings", () async {
      final (id, controller) = await startTurn("go");
      await waitIdle(id);

      await controller.respondApproval("none", ApprovalResponse.deny);
      // Seed the tiers after the turn so the next send resolves fresh.
      await app.repo.saveMeta(
        id,
        ChatMeta(
          permissions: [
            const PermissionRule(
              tool: "bash",
              pattern: "chat rule *",
              decision: PermissionDecision.allow,
            ),
          ],
        ),
      );
      final project = ProjectSettings()
        ..permissions = [
          const PermissionRule(
            tool: "bash",
            pattern: "project rule *",
            decision: PermissionDecision.deny,
          ),
        ];
      await app.seedProjectSettings(project);

      final controller2 = app.container.read(hostedChatOf(id));
      await controller2.send("again");
      await waitIdle(id);

      final resolved = (await app.backend.prompts.last.settings.policy())
          .permissions
          .map((r) => r.pattern)
          .toList();
      expect(resolved, containsAll(["chat rule *", "project rule *"]));
      // Order is the evaluation order: chat first.
      expect(
        resolved.indexOf("chat rule *"),
        lessThan(resolved.indexOf("project rule *")),
      );
    });
  });

  group("goal", () {
    ChatGoal? goalOn(String id) =>
        app.container.read(chatDataViewProvider(id)).chat?.goal;
    Future<ChatGoal?> goalAfterRestart(String id) async =>
        (await restartedChat(id)).goal;

    test("setting one logs it after the /goal, then hands the work to a "
        "model", () async {
      final (id, controller) = await openChat();
      await controller.send("/goal the tests pass");
      await waitIdle(id);

      const goal = ChatGoal(objective: "the tests pass");
      expect(goalOn(id), goal);
      expect(await goalAfterRestart(id), goal);
      // The message goes on the log as typed — the projection words it —
      // and the goal record after it, the row the conversation draws.
      final sent = app.backend.prompts.single;
      expect(sent.prompt.plainText, "/goal the tests pass");
      final chat = await app.repo.openChat(id);
      expect(chat.goals.single.afterMessageId, sent.prompt.id);
      expect(chat.goals.single.change, GoalChange.set);
      // The turn reads the goal live, off the room.
      expect(sent.settings.goal!(), goal);
      // A turn a model answered: one cut off is offered to carry on.
      expect(
        endsUnfinished([sent.prompt, messagesOf(id).last], const []),
        isTrue,
      );
    });

    test("pause and clear land mid-turn as records, and no message", () async {
      final (id, controller) = await openChat();
      app.backend.hold = Completer<void>();
      await controller.send("/goal ship it");
      // The turn has reached the backend, holding the reader it stops on.
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      final logged = messagesOf(id).length;

      await controller.send("/goal pause");
      expect(goalOn(id)?.status, GoalStatus.paused);
      // What the running turn reads at its next stop.
      expect(app.backend.prompts.single.settings.goal!()?.isActive, isFalse);
      await controller.send("/goal clear");
      expect(goalOn(id), isNull);
      expect(messagesOf(id), hasLength(logged));

      app.backend.hold!.complete();
      await waitIdle(id);
      expect(app.backend.prompts, hasLength(1));
      final chat = await app.repo.openChat(id);
      expect(chat.goals.map((g) => g.change), [
        GoalChange.set,
        GoalChange.paused,
        GoalChange.cleared,
      ]);
      expect(chat.goal, isNull);
    });

    test("a verdict the turn reports is logged after its reply", () async {
      final (id, controller) = await openChat();
      app.backend.scriptedEvents = [
        const GoalEvent(GoalChange.met, "ship it", reason: "It shipped."),
        const DoneEvent(),
      ];
      await controller.send("/goal ship it");
      await waitIdle(id);

      const met = ChatGoal(
        objective: "ship it",
        status: GoalStatus.met,
        reason: "It shipped.",
      );
      expect(goalOn(id), met);
      expect(await goalAfterRestart(id), met);
      expect(
        (await app.repo.openChat(id)).goals.last.afterMessageId,
        messagesOf(id).last.id,
      );
    });

    test(
      "setting one while a turn runs is queued, and set when its turn opens",
      () async {
        final (id, controller) = await openChat();
        final hold = app.backend.hold = Completer<void>();
        await controller.send("hold the room");
        await waitFor(
          () => app.container.read(chatDataViewProvider(id)).isRunning,
          what: "the turn",
        );
        await controller.send("/goal ship it");
        expect(goalOn(id), isNull);
        expect(
          [
            for (final m in app.container.read(chatDataViewProvider(id)).queued)
              m.plainText,
          ],
          ["/goal ship it"],
        );

        app.backend.hold = null;
        hold.complete();
        await waitFor(
          () => app.backend.prompts.length == 2,
          what: "the queued goal",
        );
        await waitIdle(id);
        expect(app.backend.prompts.last.prompt.plainText, "/goal ship it");
        expect(goalOn(id), const ChatGoal(objective: "ship it"));
      },
    );

    test("a clear sent behind a queued goal waits for it, and wins", () async {
      final (id, controller) = await openChat();
      // No Done until pushed: the default one ends the turn under the hold.
      app.backend.scriptedRounds = [const []];
      final hold = app.backend.hold = Completer<void>();
      await controller.send("hold the room");
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).isRunning,
        what: "the turn",
      );
      await controller.send("/goal ship it");
      await controller.send("/goal clear");
      expect(goalOn(id), isNull);

      app.backend.hold = null;
      app.backend.push(const DoneEvent());
      hold.complete();
      await waitFor(
        () => app.backend.prompts.length >= 2,
        what: "the queued goal",
      );
      await waitIdle(id);
      expect(goalOn(id), isNull);
      expect((await app.repo.openChat(id)).goals.map((g) => g.change), [
        GoalChange.set,
        GoalChange.cleared,
      ]);
    });

    test("resume runs the paused goal again and carries on", () async {
      final (id, controller) = await openChat();
      await controller.send("/goal ship it");
      await waitIdle(id);
      await controller.send("/goal pause");
      await controller.send("/goal resume");
      await waitIdle(id);

      expect(goalOn(id), const ChatGoal(objective: "ship it"));
      expect(app.backend.prompts.last.prompt.plainText, "/goal resume");
      expect(
        (await app.repo.openChat(id)).goals.last.change,
        GoalChange.resumed,
      );
    });

    test("alone, it says where the goal stands, as a row", () async {
      final (id, controller) = await openChat();
      await controller.send("/goal ship it");
      await waitIdle(id);
      await controller.send("/goal");

      final answered = (await restartedChat(id)).goals.last;
      expect(answered.change, GoalChange.answered);
      expect(answered.objective, "Goal active: ship it");
      // A row, not a change: the goal stands as it did.
      expect(await goalAfterRestart(id), const ChatGoal(objective: "ship it"));
      expect(app.backend.prompts, hasLength(1));
    });

    test("a command with nothing to change leaves a row saying so, where a "
        "status line was drawn only beside a running turn's spinner", () async {
      final (id, controller) = await openChat();

      await controller.send("/goal clear");

      final chat = await restartedChat(id);
      expect(chat.goals.single.change, GoalChange.answered);
      expect(chat.goals.single.objective, "No goal was set");
      expect(chat.goal, isNull);
      // A chat with nothing said in it has no message for a record to stand
      // after, so the answer is said as one — and is a row on screen for it.
      expect(chat.messages.single.plainText, "/goal clear");
    });

    test("pausing one already paused answers, and leaves it paused", () async {
      final (id, controller) = await openChat();
      await controller.send("/goal ship it");
      await waitIdle(id);
      await controller.send("/goal pause");
      await controller.send("/goal pause");

      final chat = await restartedChat(id);
      expect(chat.goals.map((g) => g.change), [
        GoalChange.set,
        GoalChange.paused,
        GoalChange.answered,
      ]);
      expect(
        chat.goal,
        const ChatGoal(
          objective: "ship it",
          status: GoalStatus.paused,
          reason: "Paused by you.",
        ),
      );
    });

    test("an answer survives a restart, and still moves no goal", () async {
      final (id, controller) = await openChat();
      await controller.send("/goal ship it");
      await waitIdle(id);
      await controller.send("/goal");

      expect((await restartedChat(id)).goals.map((g) => g.change), [
        GoalChange.set,
        GoalChange.answered,
      ]);
      expect(await goalAfterRestart(id), const ChatGoal(objective: "ship it"));
    });

    test("setting one clears the plan that stood before it", () async {
      final (id, controller) = await openChat();
      await activate(id, controller);

      await controller.send("/goal ship it");
      await waitIdle(id);

      expect(chatOf(id).planState?.live, isNull);
      expect(goalOn(id), const ChatGoal(objective: "ship it"));
      final chat = await restartedChat(id);
      final cleared = chat.planMarks.last;
      expect(cleared.change, PlanChange.cleared);
      expect(cleared.reason, "Replaced by a goal.");
      // The clear lands where the goal's own record does: after the prompt
      // that set it.
      final prompt = app.backend.prompts.last.prompt;
      expect(cleared.afterMessageId, prompt.id);
      expect(chat.goals.last.afterMessageId, prompt.id);
      expect(chat.goal, const ChatGoal(objective: "ship it"));
      expect(chat.planState?.status, PlanStatus.cleared);
    });
  });

  group("plan", () {
    PlanState? planOn(String id) => chatOf(id).planState;

    test(
      "a turn that reports Go activates the plan, after its reply",
      () async {
        final (id, controller) = await openChat();
        await activate(id, controller);

        const plan = PlanState(title: "Ship it");
        expect(planOn(id), plan);
        final chat = await restartedChat(id);
        expect(chat.planState, plan);
        expect(chat.planMarks.single.afterMessageId, messagesOf(id).last.id);
      },
    );

    test("pause and clear land mid-turn as records, and no message", () async {
      final (id, controller) = await openChat();
      await activate(id, controller);

      app.backend.hold = Completer<void>();
      await controller.send("carry on");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      final whileRunning = messagesOf(id).length;

      await controller.send("/plan pause");
      expect(planOn(id)?.status, PlanStatus.paused);
      // The running turn reads the plan live at its next stop.
      expect(
        app.backend.prompts.last.settings.plan!()?.status,
        PlanStatus.paused,
      );
      await controller.send("/plan clear");
      expect(planOn(id)?.status, PlanStatus.cleared);
      expect(messagesOf(id), hasLength(whileRunning));

      app.backend.hold!.complete();
      await waitIdle(id);
      final chat = await restartedChat(id);
      expect(chat.planMarks.map((m) => m.change), [
        PlanChange.activated,
        PlanChange.paused,
        PlanChange.cleared,
      ]);
      expect(chat.planState?.status, PlanStatus.cleared);
    });

    test("resume runs the paused plan again and carries on", () async {
      final (id, controller) = await openChat();
      await activate(id, controller);
      await controller.send("/plan pause");
      await controller.send("/plan resume");
      await waitIdle(id);

      expect(planOn(id), const PlanState(title: "Ship it"));
      expect(app.backend.prompts.last.prompt.plainText, "/plan resume");
      expect(
        (await restartedChat(id)).planMarks.last.change,
        PlanChange.resumed,
      );
    });

    test(
      "resuming one that is not paused answers, and starts no turn",
      () async {
        final (id, controller) = await openChat();
        await activate(id, controller);
        final prompts = app.backend.prompts.length;

        await controller.send("/plan resume");

        final active = chatOf(id).planMarks.last;
        expect(active.change, PlanChange.answered);
        expect(active.reason, "Plan active: Ship it");
        expect(planOn(id), const PlanState(title: "Ship it"));
        expect(app.backend.prompts, hasLength(prompts));

        // A finished plan is not brought back to life either.
        app.backend.scriptedEvents = [
          const PlanEvent(PlanChange.done, reason: "All tasks done."),
          const DoneEvent(),
        ];
        await controller.send("finish it");
        await waitIdle(id);
        await controller.send("/plan resume");

        final done = (await restartedChat(id)).planMarks.last;
        expect(done.change, PlanChange.answered);
        expect(done.reason, "Plan done: Ship it");
        expect(planOn(id)?.status, PlanStatus.done);
        expect(app.backend.prompts, hasLength(prompts + 1));
      },
    );

    test("alone, it says where the plan stands, as a row", () async {
      final (id, controller) = await openChat();
      await activate(id, controller);
      final prompts = app.backend.prompts.length;

      await controller.send("/plan");

      final answered = (await restartedChat(id)).planMarks.last;
      expect(answered.change, PlanChange.answered);
      expect(answered.reason, "Plan active: Ship it");
      expect(planOn(id), const PlanState(title: "Ship it"));
      expect(app.backend.prompts, hasLength(prompts));
    });

    test("a command with nothing to change leaves a row saying so", () async {
      final (id, controller) = await openChat();

      await controller.send("/plan clear");

      final chat = await restartedChat(id);
      expect(chat.planMarks.single.change, PlanChange.answered);
      expect(chat.planMarks.single.reason, "No plan is underway");
      expect(chat.planState, isNull);
      // A chat with nothing said in it has no message for a record to stand
      // after, so the answer is said as one.
      expect(chat.messages.single.plainText, "/plan clear");
    });

    test("pausing one already paused answers, and leaves it paused", () async {
      final (id, controller) = await openChat();
      await activate(id, controller);
      await controller.send("/plan pause");
      await controller.send("/plan pause");

      final chat = await restartedChat(id);
      expect(chat.planMarks.map((m) => m.change), [
        PlanChange.activated,
        PlanChange.paused,
        PlanChange.answered,
      ]);
      expect(
        chat.planState,
        const PlanState(
          title: "Ship it",
          status: PlanStatus.paused,
          reason: "Paused by you.",
        ),
      );
    });

    test("Go on a plan clears the goal that stood before it", () async {
      final (id, controller) = await openChat();
      await controller.send("/goal ship it");
      await waitIdle(id);

      await activate(id, controller);

      expect(planOn(id), const PlanState(title: "Ship it"));
      expect(chatOf(id).goal, isNull);
      final chat = await restartedChat(id);
      final cleared = chat.goals.last;
      expect(cleared.change, GoalChange.cleared);
      expect(cleared.reason, "Replaced by a plan.");
      expect(cleared.objective, "ship it");
      expect(cleared.afterMessageId, messagesOf(id).last.id);
      expect(chat.planMarks.single.afterMessageId, messagesOf(id).last.id);
      expect(chat.planState, const PlanState(title: "Ship it"));
    });
  });

  group("compact", () {
    /// A chat with the bundled-shaped wired skill in its library, so `/compact`
    /// resolves.
    Future<(String, HostedChat)> chatWithCompactSkill() async {
      await app.seedProviders([
        bareProvider("fake", models: ["big", "small"]),
      ]);
      await writeSkill(app, "compact", metadata: {"invocation": "callback"});
      await app.container.read(promptLibraryProvider(null).notifier).reload();
      final chat = await app.repo.createChat();
      final controller = app.container.read(hostedChatOf(chat.state.id));
      await controller.send("hello");
      await waitIdle(chat.state.id);
      return (chat.state.id, controller);
    }

    /// A chat whose settled turn asked for an automatic compaction the
    /// summarizer failed: scriptedSummary null, nothing answered.
    Future<(String, HostedChat)> failedAutoCompact() async {
      final (id, controller) = await chatWithCompactSkill();
      // Past 90% of the 400k default ceiling.
      app.backend.usageHolder[id] = 370000;
      await controller.send("grow");
      await waitFor(
        () =>
            app.container.read(chatDataViewProvider(id)).compactFailure != null,
        what: "the failure",
      );
      return (id, controller);
    }

    test("dispatches to the callback, not to a model", () async {
      final (id, controller) = await chatWithCompactSkill();
      app.backend.scriptedSummary = "The user said hello.";
      await controller.send("/compact keep the greeting");
      await waitIdle(id);

      // The prompt never reached the backend's turn stream: no model was
      // asked, and the compact callback was asked instead, with the argument.
      expect(app.backend.prompts, hasLength(1));
      expect(app.backend.prompts.single.prompt.plainText, "hello");
      expect(
        app.backend.compactionCalls.single.instructions,
        "keep the greeting",
      );
      final chat = await app.repo.openChat(id);
      expect(chat.compactions.single.summary, "The user said hello.");
      expect(chat.compactions.single.upToMessageId, messagesOf(id).last.id);
      // The marker rebuilds the session: one reset with it applied.
      expect(app.backend.resets, hasLength(1));
      // A callback turn is not a thing said: the title namer is not asked,
      // and the turn closed done, so there is no ResumeBar to answer.
      expect(app.backend.questions, isEmpty);
      expect(chat.unfinished, isFalse);
      // The marker is a divider after the boundary message it covers.
      final entries = Transcript.of("", chat).rows;
      expect(
        entries.last,
        isA<CompactionRow>().having(
          (c) => c.summary,
          "summary",
          "The user said hello.",
        ),
      );
    });

    test("a failed summarizer leaves the conversation untouched, and the "
        "turn says it failed", () async {
      final (id, controller) = await chatWithCompactSkill();
      // scriptedSummary null: nothing answered.
      await controller.send("/compact");
      await waitIdle(id);

      expect(app.backend.compactionCalls, hasLength(1));
      final chat = await app.repo.openChat(id);
      expect(chat, chatOf(id));
      expect(chat.compactions, isEmpty);
      // Not a `done` with nothing after it, which is a compact that reads as
      // never having run: the reply carries the failure, on disk as well.
      expect(
        chat.messages.last.parts.whereType<ErrorPart>().single.message,
        "The conversation could not be compacted. "
        "${FakeBackend.compactFailure}",
      );
    });

    test("is queued while a turn runs, and runs when it ends", () async {
      final (id, controller) = await chatWithCompactSkill();
      app.backend.scriptedSummary = "The user said hello.";
      app.backend.hold = Completer<void>();
      await controller.send("hold the room");
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).isRunning,
        what: "the turn",
      );
      await controller.send("/compact");

      expect(app.backend.compactionCalls, isEmpty);
      final view = app.container.read(chatDataViewProvider(id));
      expect(view.compactFailure, isNull);
      expect([for (final m in view.queued) m.plainText], ["/compact"]);

      app.backend.hold!.complete();
      await waitFor(
        () => app.backend.compactionCalls.isNotEmpty,
        what: "the queued compaction",
      );
      await waitIdle(id);
      expect(app.backend.compactionCalls, hasLength(1));
      expect((await app.repo.openChat(id)).compactions, hasLength(1));
    });

    test("an unknown wired name degrades to an ordinary message", () async {
      await writeSkill(app, "notbuilt", metadata: {"invocation": "callback"});
      await app.container.read(promptLibraryProvider(null).notifier).reload();
      final (id, _) = await chatWithOneTurn("/notbuilt do things");

      // No callback under that name: the text went to the model as it was.
      expect(
        app.backend.prompts.single.prompt.plainText,
        "/notbuilt do things",
      );
      expect(app.backend.compactionCalls, isEmpty);
      expect(messagesOf(id).last.parts.whereType<ToolResultPart>(), isEmpty);
    });

    test(
      "a turn that pushed the context past the share compacts on its own",
      () async {
        final (id, controller) = await chatWithCompactSkill();
        // Well under any share of Total Context, the window a model the
        // catalog does not know runs in.
        app.backend.usageHolder[id] = 60000;
        await controller.send("grow a little");
        await waitIdle(id);
        expect(app.backend.compactionCalls, isEmpty);

        // Past it now: the next settled turn compacts, with no instructions.
        await app.container
            .read(appSettingsProvider.notifier)
            .setAutoCompactPercent(60);
        app.backend.usageHolder[id] = 250000;
        app.backend.scriptedSummary = "Everything so far.";
        await controller.send("grow a lot");
        await waitIdle(id);
        // The compaction runs unawaited after the room settles, so idle is
        // not yet the marker on the log: wait for that.
        await waitFor(
          () async => (await app.repo.openChat(id)).compactions.isNotEmpty,
          what: "the compaction",
        );
        expect(app.backend.compactionCalls, hasLength(1));
        final chat = await app.repo.openChat(id);
        expect(chat.compactions.single.summary, "Everything so far.");
      },
    );

    test("does not run twice without a turn between, or when off", () async {
      final (id, controller) = await chatWithCompactSkill();
      // Off: nothing compacts however deep the context.
      await app.container
          .read(appSettingsProvider.notifier)
          .setAutoCompact(false);
      app.backend.usageHolder[id] = 999999;
      app.backend.scriptedSummary = "Everything so far.";
      await controller.send("one");
      await waitIdle(id);
      expect(app.backend.compactionCalls, isEmpty);

      await app.container
          .read(appSettingsProvider.notifier)
          .setAutoCompact(true);
      await controller.send("two");
      await waitIdle(id);
      // Unawaited after the turn settles, like the title.
      await waitFor(
        () async => (await app.repo.openChat(id)).compactions.isNotEmpty,
        what: "the compaction",
      );
      expect(app.backend.compactionCalls, hasLength(1));
      // The marker fronts the projection, so the next request weighs the
      // summary and the fresh exchange, under the share again.
      app.backend.usageHolder[id] = 30000;
      await controller.send("three");
      await waitIdle(id);
      expect(app.backend.compactionCalls, hasLength(1));
    });

    test("the share is of the chat's model's window where it is the "
        "smaller", () async {
      final (id, controller) = await chatWithCompactSkill();
      await app.repo.saveMeta(id, ChatMeta(model: "small", provider: "fake"));
      app.backend.windowHolder["small"] = 100000;
      // Past 90% of the model's own window, a fifth of Total Context.
      app.backend.usageHolder[id] = 95000;
      app.backend.scriptedSummary = "Everything so far.";
      await controller.send("grow");
      await waitFor(
        () async => (await app.repo.openChat(id)).compactions.isNotEmpty,
        what: "the compaction",
      );
      expect(app.backend.compactionCalls, hasLength(1));
    });

    test("a switch to a smaller window compacts before the next turn is "
        "sent", () async {
      final (id, controller) = await chatWithCompactSkill();
      // The chat page watching it: a controller nobody listens to is paused,
      // and so is what it listens to.
      final page = app.container.listen(chatDataViewProvider(id), (_, _) {});
      addTearDown(page.close);
      await app.repo.saveMeta(id, ChatMeta(model: "big", provider: "fake"));
      app.backend.windowHolder["big"] = 256000;
      app.backend.windowHolder["small"] = 100000;
      // Under 90% of the big window, over 90% of the small one.
      app.backend.usageHolder[id] = 150000;
      await controller.send("grow");
      await waitIdle(id);
      expect(app.backend.compactionCalls, isEmpty);

      app.backend.scriptedSummary = "Everything so far.";
      app.backend.compactHold = Completer<void>();
      await app.repo.saveMeta(id, ChatMeta(model: "small", provider: "fake"));
      await waitFor(
        () => app.backend.compactionCalls.isNotEmpty,
        what: "the compaction",
      );
      final before = app.backend.prompts.length;
      await controller.send("go on");
      // Said, and seen waiting behind the compaction, which says so.
      final held = app.container.read(chatDataViewProvider(id));
      expect(held.queued.single.plainText, "go on");
      expect(held.compacting, isTrue);
      final transcript = Transcript.of(id, held.drawn!, view: held);
      expect(transcript.rows.last, isA<CompactingRow>());
      expect(app.backend.prompts, hasLength(before));
      // Nothing rewrites the thread meanwhile, as while a turn runs: a
      // regenerate would wait behind the say and then be refused.
      final reply = transcript.rows.whereType<MessageRow>().last;
      final actions = MessageActions.of(reply, held, controller);
      expect(actions.canRegenerate, isFalse);
      expect(actions.canEdit, isFalse);
      // What the next request weighs once the summary fronts it.
      app.backend.usageHolder[id] = 30000;
      app.backend.compactHold!.complete();
      await waitFor(
        () => app.backend.prompts.length > before,
        what: "the held turn",
      );
      await waitIdle(id);

      expect(app.backend.compactionCalls, hasLength(1));
      final after = app.container.read(chatDataViewProvider(id));
      expect(after.compacting, isFalse);
      expect(after.status, isNull);
      // The turn waited for the summary rather than sending the whole session
      // to the smaller model.
      expect(app.backend.prompts.last.compactions, hasLength(1));
    });

    test("a /compact said during a compaction keeps its place before a say "
        "after it", () async {
      final (id, controller) = await chatWithCompactSkill();
      final page = app.container.listen(chatDataViewProvider(id), (_, _) {});
      addTearDown(page.close);
      await app.repo.saveMeta(id, ChatMeta(model: "big", provider: "fake"));
      app.backend.windowHolder["big"] = 256000;
      app.backend.windowHolder["small"] = 100000;
      app.backend.usageHolder[id] = 150000;
      await controller.send("grow");
      await waitIdle(id);

      app.backend.scriptedSummary = "Everything so far.";
      app.backend.compactHold = Completer<void>();
      await app.repo.saveMeta(id, ChatMeta(model: "small", provider: "fake"));
      await waitFor(
        () => app.backend.compactionCalls.isNotEmpty,
        what: "the compaction",
      );
      final before = app.backend.prompts.length;
      await controller.send("/compact");
      await controller.send("go on");
      final held = app.container.read(chatDataViewProvider(id));
      expect([for (final m in held.queued) m.plainText], ["/compact", "go on"]);

      app.backend.usageHolder[id] = 30000;
      app.backend.compactHold!.complete();
      await waitFor(
        () => app.backend.prompts.length > before,
        what: "the say after it",
      );
      await waitIdle(id);

      expect(app.backend.compactionCalls, hasLength(2));
      final view = app.container.read(chatDataViewProvider(id));
      expect(view.compactFailure, isNull);
      // The say went after the queued compaction, over both summaries.
      expect(app.backend.prompts.last.prompt.plainText, "go on");
      expect(app.backend.prompts.last.compactions, hasLength(2));
    });

    test("a trigger fire queued behind a say during a compaction hears its "
        "own reply", () async {
      final (id, controller) = await chatWithCompactSkill();
      final page = app.container.listen(chatDataViewProvider(id), (_, _) {});
      addTearDown(page.close);
      await app.repo.saveMeta(id, ChatMeta(model: "big", provider: "fake"));
      app.backend.windowHolder["big"] = 256000;
      app.backend.windowHolder["small"] = 100000;
      app.backend.usageHolder[id] = 150000;
      await controller.send("grow");
      await waitIdle(id);

      app.backend.scriptedSummary = "Everything so far.";
      app.backend.compactHold = Completer<void>();
      await app.repo.saveMeta(id, ChatMeta(model: "small", provider: "fake"));
      await waitFor(
        () => app.backend.compactionCalls.isNotEmpty,
        what: "the compaction",
      );
      await controller.send("mine");
      final fired = app.container
          .read(Provider((ref) => HostedChatTurnSender(ref)))
          .send(id, "theirs");
      await waitFor(
        () => app.container.read(chatDataViewProvider(id)).queued.length == 2,
        what: "both queued",
      );

      app.backend.scriptedRounds = [
        [TextDelta("for mine"), DoneEvent()],
        [TextDelta("for theirs"), DoneEvent()],
      ];
      app.backend.usageHolder[id] = 30000;
      app.backend.compactHold!.complete();
      final outcome = await fired;
      expect(outcome.outcome, TurnOutcome.done);
      expect(outcome.snippet, "for theirs");
      await waitIdle(id);
    });

    test("a window bigger than Total Context is held to it", () async {
      final (id, controller) = await chatWithCompactSkill();
      await app.repo.saveMeta(id, ChatMeta(model: "big", provider: "fake"));
      app.backend.windowHolder["big"] = 1000000;
      // Past 90% of the 400k ceiling, a third of the model's own: a share of
      // a million is a context no model reads well.
      app.backend.usageHolder[id] = 370000;
      app.backend.scriptedSummary = "Everything so far.";
      await controller.send("grow");
      await waitFor(
        () async => (await app.repo.openChat(id)).compactions.isNotEmpty,
        what: "the compaction",
      );
      expect(app.backend.compactionCalls, hasLength(1));
    });

    test(
      "an automatic compaction that lands nothing says why, in the chat",
      () async {
        final (id, controller) = await failedAutoCompact();
        expect(
          app.container
              .read(chatDataViewProvider(id))
              .compactFailure
              ?.reason
              .english,
          FakeBackend.compactFailure,
        );
        expect((await app.repo.openChat(id)).compactions, isEmpty);

        // The next turn is the next try; it clears the old one as it opens.
        app.backend.usageHolder[id] = 1000;
        await controller.send("go on");
        await waitIdle(id);
        expect(
          app.container.read(chatDataViewProvider(id)).compactFailure,
          isNull,
        );
      },
    );

    test("a failed automatic compaction is tried again, from Retry", () async {
      final (id, controller) = await failedAutoCompact();
      expect(app.backend.compactionCalls, hasLength(1));

      // Retry asks for compaction wherever the threshold stands now: it was
      // the failure that asked, not a fresh reading of the context.
      app.backend.usageHolder[id] = 1000;
      app.backend.scriptedSummary = "The user said hello.";
      await controller.retryCompaction();
      await waitFor(
        () async => (await app.repo.openChat(id)).compactions.isNotEmpty,
        what: "the compaction",
      );
      expect(app.backend.compactionCalls, hasLength(2));
      expect(
        app.container.read(chatDataViewProvider(id)).compactFailure,
        isNull,
      );
    });
  });
}

/// A getter, not a constant: settings are mutable and each test writes its own
/// copy.
AppSettings get _withTitleModel => AppSettings(
  llmProviders: [bareProvider("anthropic")],
  titleProviderId: "anthropic",
  titleModelId: "claude-haiku-3",
);

/// A project with Omada on, its library the test one — the harness seeds the
/// test library for every project, so the chat's project is all a test needs.
Future<void> _inTeam(TestApp app) async {
  await app.repo.createProject("team");
  await app.container
      .read(projectSettingsProvider("team").notifier)
      .setOmada(true);
}

const _silent = <AgentEvent>[
  ToolCallEvent(
    ToolCall(
      id: "end",
      name: endTurnToolName,
      argumentsJson: '{"reason":"Not for me."}',
    ),
  ),
  ToolResultEvent(
    ToolResult(callId: "end", returnCode: 0, output: "Turn ended."),
  ),
  DoneEvent(),
];
