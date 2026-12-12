import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/sync/chat_merge.dart";
import "package:flutter_test/flutter_test.dart";

/// Two devices' logs of one conversation, joined. A message is named by its
/// id alone, and says it.
void main() {
  List<ChatRecord> say(
    String id, {
    MessageRole role = MessageRole.user,
    String? siblingOf,
  }) => [
    ChatRecord.message(
      id: id,
      role: role,
      createdAt: DateTime.utc(2026),
      siblingOf: siblingOf,
    ),
    ChatRecord.part(
      messageId: id,
      index: 0,
      part: TextPart(text: id),
    ),
  ];

  ChatRecord delete(String id) => ChatRecord.rewind(messageId: id);

  final shared = [...say("u1"), ...say("a1"), ...say("u2"), ...say("a2")];

  List<ChatRecord> merged(List<ChatRecord> ours, List<ChatRecord> theirs) => [
    ...ours,
    ...ChatMerge(ours: ours, theirs: theirs).records,
  ];

  List<String> thread(List<ChatRecord> log) => [
    for (final m in replay(log)) m.id,
  ];

  Map<String?, List<String>> tree(List<ChatRecord> log) => {
    for (final MapEntry(:key, :value) in ChatTree.of(log).children.entries)
      if (value.isNotEmpty) key: value,
  };

  test("what only they said goes on the end, with no branch", () {
    final log = merged(shared, [...shared, ...say("u3"), ...say("a3")]);

    expect(thread(log), ["u1", "a1", "u2", "a2", "u3", "a3"]);
    expect(replayTree(log).branches, isEmpty);
    expect(replay(log).last.plainText, "a3");
  });

  test("a copy with nothing new adds nothing", () {
    final ours = [...shared, ...say("u3")];

    expect(ChatMerge(ours: ours, theirs: shared).records, isEmpty);
  });

  test("what both said is two branches, and ours stays the one read", () {
    final log = merged(
      [...shared, ...say("ours"), ...say("ours2")],
      [...shared, ...say("theirs"), ...say("theirs2")],
    );

    expect(thread(log), ["u1", "a1", "u2", "a2", "ours", "ours2"]);
    expect(tree(log)["a2"], ["ours", "theirs"]);
    expect(tree(log)["theirs"], ["theirs2"]);
  });

  test("a message they deleted is gone, and what followed it with it", () {
    final log = merged(shared, [...shared, delete("u2")]);

    expect(thread(log), ["u1", "a1"]);
  });

  test("a message we deleted is not brought back", () {
    final log = merged([...shared, delete("u2")], shared);

    expect(thread(log), ["u1", "a1"]);
  });

  test("what they said under a message we deleted branches above it", () {
    final log = merged(
      [...shared, delete("u2"), ...say("ours")],
      [...shared, ...say("theirs"), ...say("theirs2")],
    );

    expect(tree(log)["a1"], ["ours", "theirs"]);
    expect(tree(log)["theirs"], ["theirs2"]);
    expect(thread(log), ["u1", "a1", "ours"]);
  });

  test("what we said under a message they deleted stays", () {
    final log = merged(
      [...shared, ...say("ours"), ...say("ours2")],
      [...shared, delete("u2"), ...say("theirs")],
    );

    expect(thread(log), ["u1", "a1", "ours", "ours2"]);
    expect(tree(log)["a1"], unorderedEquals(["ours", "theirs"]));
  });

  test("a conversation whose opening was deleted keeps what was added", () {
    final log = merged([...shared, delete("u1")], [...shared, ...say("u3")]);

    expect(thread(log), ["u3"]);
  });

  test("an edit of theirs stands beside what it edits", () {
    final log = merged(shared, [
      ...shared,
      ...say("edit", siblingOf: "u2"),
      ...say("answer"),
    ]);

    expect(tree(log)["a1"], ["u2", "edit"]);
    expect(tree(log)["edit"], ["answer"]);
    expect(thread(log), ["u1", "a1", "u2", "a2"]);
  });

  test("a reply still being written when they parted is finished", () {
    final reply = say("r", role: MessageRole.assistant);
    final ours = [...shared, ...reply];
    final log = merged(ours, [
      ...ours,
      const ChatRecord.append(messageId: "r", index: 0, text: " and on"),
      const ChatRecord.turnEnd(messageId: "r", reason: TurnEnd.done),
    ]);

    expect(replay(log).last.plainText, "r and on");
    expect(replayTree(log).branches, isEmpty);
  });

  test("a reply both carried on is kept both ways", () {
    ChatRecord on(String text) =>
        ChatRecord.append(messageId: "r", index: 0, text: text);
    final reply = [...shared, ...say("r", role: MessageRole.assistant)];
    final ours = [...reply, on(" ours")];
    final theirs = [...reply, on(" theirs"), ...say("after")];
    final log = merged(ours, theirs);

    expect(replay(log).last.plainText, "r ours");
    final [_, beside] = tree(log)["a2"]!;
    final nodes = ChatTree.of(log).nodes;
    expect(nodes[beside]!.plainText, "r theirs");
    expect(tree(log)[beside], ["after"]);
    // Sent again, as after an answer that was lost.
    expect(merged(log, theirs), log);
  });

  test("merging the same copy again changes nothing", () {
    final theirs = [...shared, delete("u2"), ...say("theirs")];
    final log = merged([...shared, ...say("ours")], theirs);

    expect(merged(log, theirs), log);
  });

  test("a merged log reads the same off the disk", () {
    final log = merged(
      [...shared, ...say("ours")],
      [...shared, delete("u2"), ...say("theirs")],
    );

    expect(thread(decodeLog(encodeLog(log))), thread(log));
  });
}
