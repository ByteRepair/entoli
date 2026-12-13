import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/conversation_ref.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/turn_sender.dart";
import "package:entoli_core/model/sub_sessions.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/app_settings.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late ChatRepository repo;
  late FakeBackend backend;
  late List<({String chatId, String prompt})> asked;

  /// What the session's room answers each message with; null, stopped.
  late Message? answer;
  late Completer<String> opened;
  late String parentId;

  Message said(String id, MessageRole role, String text) => Message(
    id: id,
    role: role,
    createdAt: DateTime.utc(2026),
    parts: [MessagePart.text(text: text)],
  );

  setUp(() async {
    final config = tempConfig("agent_chat_sessions_");
    backend = FakeBackend();
    repo = ChatRepository(
      FileChatStore(config),
      backend,
      AppSettings.new,
      config,
    );
    asked = [];
    answer = Message(
      id: "r1",
      role: MessageRole.assistant,
      createdAt: DateTime.utc(2026),
    );
    opened = Completer();
    parentId = (await repo.createChat(title: "parent")).state.id;
  });

  ChildSessions sessions() => ChildSessions(
    repo,
    (chatId, say) async {
      asked.add((chatId: chatId, prompt: say.plainText));
      return answer;
    },
    parentId,
    null,
    open: (id) => opened.isCompleted ? null : opened.complete(id),
  );

  /// The report the session's turn posts to the parent, once it lands.
  Future<SessionReport> reported() => repo
      .inboxOf(ConversationRef.chat(parentId))
      .posted
      .first
      .then((r) => r as SessionReport);

  test("a session is a chat of the parent's, its prompt sent there", () async {
    final report = reported();

    final started = await sessions().start(
      title: "write the docs",
      prompt: "document the API",
    );

    expect(started.parent, parentId);
    expect(asked.single, (chatId: started.id, prompt: "document the API"));
    expect(await sessions().list(), [
      isA<ChatState>().having((c) => c.id, "id", started.id),
    ]);
    expect((await report).chatId, started.id);
  });

  test(
    "how its turn ended reaches the parent, and opens it to hear it",
    () async {
      answer = said(
        "r1",
        MessageRole.assistant,
        "Documented all twelve "
            "endpoints.",
      );
      final report = reported();

      final started = await sessions().start(title: "docs", prompt: "go");

      final heard = await report;
      expect(heard.title, "docs");
      expect(heard.reply, "Documented all twelve endpoints.");
      expect(heard.notification, contains("Documented all twelve endpoints."));
      expect(repo.inboxOf(ConversationRef.chat(parentId)).unheard, [heard]);
      expect(await opened.future, parentId);
      expect(started.id, isNot(parentId));
    },
  );

  test("a turn that failed in the session says so", () async {
    answer = Message(
      id: "r1",
      role: MessageRole.assistant,
      createdAt: DateTime.utc(2026),
      parts: const [MessagePart.error(message: "no model")],
    );
    final report = reported();

    await sessions().start(title: "docs", prompt: "go");

    expect((await report).outcome, TurnOutcome.error);
  });

  test("a turn stopped in the session wakes no one", () async {
    answer = null;
    final report = reported();

    await sessions().start(title: "docs", prompt: "go");

    expect((await report).notification, isNull);
  });

  test("a message to one is said in that chat", () async {
    final started = await sessions().start(title: "docs", prompt: "go");
    final second = reported();

    await sessions().message(started.id, "and the changelog");

    await second;
    expect(asked.last, (chatId: started.id, prompt: "and the changelog"));
  });

  test(
    "a fork opens on the parent's conversation up to its question",
    () async {
      await repo.append(
        parentId,
        recordsOf([
          said("u1", MessageRole.user, "build the app"),
          said("a1", MessageRole.assistant, "built it"),
          said("u2", MessageRole.user, "now split the docs off"),
          said("a2", MessageRole.assistant, "starting a session"),
        ]),
      );
      final report = reported();

      final started = await sessions().start(
        title: "docs",
        prompt: "write them",
        fork: true,
      );
      await report;

      final forked = await repo.openChat(started.id);
      expect([for (final m in forked.messages) m.id], ["u1", "a1", "u2"]);
    },
  );
}
