import "dart:async";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/sub_sessions.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/app_data.dart";

import "../fakes.dart";
import "../harness.dart";

/// The chats as the app's controllers hold them: what each was told, answered
/// and stopped.
class _FakeChats implements SessionChats {
  final asked = <({String chatId, String prompt})>[];
  final says = <Message>[];
  final stopped = <String>[];

  /// Completes each ask; held open, a turn still running.
  final answer = Completer<Answer>();

  @override
  Future<Answer> ask(String chatId, Message say) {
    asked.add((chatId: chatId, prompt: say.plainText));
    says.add(say);
    return answer.future;
  }

  @override
  Future<bool> stop(String chatId) async {
    stopped.add(chatId);
    return true;
  }
}

/// What `ChildSessions` does over the store; its room's reporting runs in
/// `sub_agent_test.dart`.
void main() {
  late ChatRepository repo;
  late FileChatStore store;
  late _FakeChats chats;
  late String parentId;

  Message said(String id, MessageRole role, String text) => Message(
    id: id,
    role: role,
    createdAt: DateTime.utc(2026),
    parts: [MessagePart.text(text: text)],
  );

  setUp(() async {
    final config = tempConfig("agent_chat_sessions_");
    final data = AppData(config);
    store = FileChatStore(config);
    repo = ChatRepository(
      store,
      FakeBackend(),
      data,
      libraryFor: (_) => testLibrary(),
    );
    chats = _FakeChats();
    parentId = (await repo.createChat(title: "parent")).state.id;
  });

  ChildSessions sessions() => ChildSessions(repo, chats, parentId, null);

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

  test("a message to one is said in that chat", () async {
    final started = await sessions().start(title: "docs", prompt: "go");

    await sessions().message(started.id, "and the changelog");

    expect(chats.asked.last, (
      chatId: started.id,
      prompt: fromParentAgent("and the changelog"),
    ));
  });

  test("what the parent says there is the parent's, and names no member or "
      "skill", () async {
    final started = await sessions().start(title: "docs", prompt: "go");

    await sessions().message(started.id, "ask @explore, then /review");

    final say = chats.says.last;
    expect(say.sender, MessageSender.parentAgent);
    expect(say.references, isEmpty);
    expect(
      repo.composeUserPrompt("ask @explore, then /review").references,
      isNotEmpty,
      reason: "the same words, the user's, do",
    );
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

  test("a fork copies a card's images into its own resources", () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final resource = await store.saveResource(parentId, "logo.png", bytes);
    final shown = Message(
      id: "a1",
      role: MessageRole.assistant,
      createdAt: DateTime.utc(2026),
      parts: [
        MessagePart.toolCall(
          toolCall: ToolCall(
            id: "c1",
            name: "show_card",
            card: ToolCard(
              kind: "skill",
              data: const {},
              images: {"logo.png": resource},
            ),
          ),
        ),
      ],
    );
    final read = [shown, said("u1", MessageRole.user, "split the docs off")];
    await repo.append(parentId, recordsOf(read));

    final started = await sessions().start(
      title: "docs",
      prompt: "go",
      fork: (conversation: read, compactions: const []),
    );

    final forked = await repo.openChat(started.id);
    final call = forked.messages.first.parts.single as ToolCallPart;
    final copied = call.toolCall.card!.images!["logo.png"]!;
    expect(await repo.readResource(started.id, copied), bytes);
  });
}
