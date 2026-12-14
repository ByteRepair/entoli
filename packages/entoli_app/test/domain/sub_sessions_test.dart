import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/sub_sessions.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/app_settings.dart";

import "../fakes.dart";
import "../harness.dart";

/// The chats, as the app's controllers would hold them: what each was told,
/// answered by [answer], and which were stopped.
class _FakeChats implements SessionChats {
  final asked = <({String chatId, String prompt})>[];
  final stopped = <String>[];

  /// Completes each ask; held open, a turn still running.
  final answer = Completer<Answer>();

  @override
  Future<Answer> ask(String chatId, Message say) {
    asked.add((chatId: chatId, prompt: say.plainText));
    return answer.future;
  }

  @override
  Future<bool> stop(String chatId) async {
    stopped.add(chatId);
    return true;
  }
}

/// What `ChildSessions` does over the store. How a sub-session's turn is
/// reported is its room's, run for real in `sub_agent_test.dart`.
void main() {
  late ChatRepository repo;
  late _FakeChats chats;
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
    repo = ChatRepository(
      FileChatStore(config),
      FakeBackend(),
      AppSettings.new,
      config,
    );
    chats = _FakeChats();
    opened = Completer();
    parentId = (await repo.createChat(title: "parent")).state.id;
  });

  ChildSessions sessions() => ChildSessions(
    repo,
    chats,
    parentId,
    null,
    open: (id) => opened.isCompleted ? null : opened.complete(id),
  );

  test("a session is a chat of the parent's, its prompt said there", () async {
    final started = await sessions().start(
      title: "write the docs",
      prompt: "document the API",
    );

    expect(started.parent, parentId);
    expect(chats.asked.single, (
      chatId: started.id,
      prompt: fromParentAgent("document the API"),
    ));
    expect(await sessions().has(started.id), isTrue);
    expect(await sessions().has(parentId), isFalse);
  });

  test("the parent is opened once the turn is answered, to hear its "
      "report", () async {
    await sessions().start(title: "docs", prompt: "go");
    expect(opened.isCompleted, isFalse);

    chats.answer.complete(
      Answer(said("r1", MessageRole.assistant, "done"), TurnEnd.done),
    );

    expect(await opened.future, parentId);
  });

  test("a message to one is said in that chat", () async {
    final started = await sessions().start(title: "docs", prompt: "go");

    await sessions().message(started.id, "and the changelog");

    expect(chats.asked.last, (
      chatId: started.id,
      prompt: fromParentAgent("and the changelog"),
    ));
  });

  test("stopping one stops its chat's turn", () async {
    final started = await sessions().start(title: "docs", prompt: "go");

    expect(await sessions().stop(started.id), isTrue);
    expect(chats.stopped, [started.id]);
  });

  test("a fork opens on the conversation its turn read, not a say queued on "
      "the log since", () async {
    final read = [
      said("u1", MessageRole.user, "build the app"),
      said("a1", MessageRole.assistant, "built it"),
      said("u2", MessageRole.user, "now split the docs off"),
    ];
    await repo.append(
      parentId,
      recordsOf([
        ...read,
        said("a2", MessageRole.assistant, "starting a session"),
        said("u3", MessageRole.user, "and the tests"),
      ]),
    );

    final started = await sessions().start(
      title: "docs",
      prompt: "write them",
      fork: (conversation: read, compactions: const []),
    );

    final forked = await repo.openChat(started.id);
    expect([for (final m in forked.messages) m.id], ["u1", "a1", "u2"]);
  });
}
