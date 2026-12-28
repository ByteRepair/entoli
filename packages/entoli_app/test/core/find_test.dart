import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/find.dart";

final _tr = Translations();

Message _said(String id, MessageRole role, List<MessagePart> parts) =>
    Message(id: id, role: role, createdAt: DateTime(2026), parts: parts);

Message _text(String id, MessageRole role, String text) =>
    _said(id, role, [MessagePart.text(text: text)]);

Chat _chat(List<Message> messages, {List<ConversationCompaction>? cut}) => Chat(
  state: ChatState(
    id: "c1",
    title: "t",
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  ),
  messages: messages,
  compactions: cut ?? const [],
);

void main() {
  test("a prompt and a reply are both searched, oldest first", () {
    final chat = _chat([
      _text("m1", MessageRole.user, "Where is the widget?"),
      _text("m2", MessageRole.assistant, "The widget is in lib/."),
      _text("m3", MessageRole.user, "Thanks, no widget left."),
    ]);
    final matches = findInChat(chat, "widget", tr: _tr);
    expect(matches.map((m) => (m.messageId, m.ordinal)), [
      ("m1", 0),
      ("m2", 0),
      ("m3", 0),
    ]);
    expect(matches.first.start, 13);
    expect(matches.first.end, 19);
  });

  test("matching is case-insensitive and literal", () {
    final chat = _chat([
      _text("m1", MessageRole.user, "Widget WIDGET widget"),
      _text("m2", MessageRole.assistant, "wid.get"),
    ]);
    expect(findInChat(chat, "widget", tr: _tr).length, 3);
    expect(findInChat(chat, "wid.get", tr: _tr).length, 1);
    expect(findInChat(chat, "wid?get", tr: _tr), isEmpty);
  });

  test("occurrences in one message are numbered in order", () {
    final chat = _chat([_text("m1", MessageRole.assistant, "a b a b a")]);
    final matches = findInChat(chat, "a", tr: _tr);
    expect(matches.map((m) => m.ordinal), [0, 1, 2]);
    expect(matches.map((m) => m.start), [0, 4, 8]);
  });

  test("matches what markdown draws, never its syntax", () {
    final chat = _chat([
      _text(
        "m1",
        MessageRole.assistant,
        "## Bold heading\n\nIt is **strong** and `inline`.\n\n"
            "See [the words](https://example.com/secret) and\n\n"
            "```dart\nfinal thing = 1;\n```\n",
      ),
    ]);
    expect(findInChat(chat, "bold heading", tr: _tr).length, 1);
    expect(findInChat(chat, "strong", tr: _tr).length, 1);
    expect(findInChat(chat, "inline", tr: _tr).length, 1);
    expect(findInChat(chat, "the words", tr: _tr).length, 1);
    expect(findInChat(chat, "final thing", tr: _tr).length, 1);
    // The marks themselves, a link's target and a fence are not drawn.
    expect(findInChat(chat, "**", tr: _tr), isEmpty);
    expect(findInChat(chat, "secret", tr: _tr), isEmpty);
    expect(findInChat(chat, "```", tr: _tr), isEmpty);
  });

  test("a soft line break is the space it draws as, a hard one a newline", () {
    final soft = _chat([
      _text("m1", MessageRole.assistant, "the widget\nis in lib"),
    ]);
    expect(findInChat(soft, "widget is", tr: _tr).length, 1);

    final hard = _chat([
      _text("m1", MessageRole.assistant, "the widget  \nis in lib"),
    ]);
    expect(findInChat(hard, "widget is", tr: _tr), isEmpty);
    expect(findInChat(hard, "is in lib", tr: _tr).length, 1);
  });

  test("code keeps its lines as written", () {
    final chat = _chat([
      _text("m1", MessageRole.assistant, "```\nfirst second\nthird\n```"),
    ]);
    expect(findInChat(chat, "first second", tr: _tr).length, 1);
    expect(findInChat(chat, "second third", tr: _tr), isEmpty);
  });

  test("a formula is not matched", () {
    final chat = _chat([
      _text("m1", MessageRole.assistant, r"Energy is $E = mc^2$ here."),
    ]);
    expect(findInChat(chat, "mc^2", tr: _tr), isEmpty);
    expect(findInChat(chat, "energy", tr: _tr).length, 1);
    expect(findInChat(chat, "here", tr: _tr).length, 1);
  });

  test("a steer is found under its reply, in a bubble of its own", () {
    final chat = _chat([
      _text("m1", MessageRole.user, "start"),
      _said("m2", MessageRole.assistant, [
        const MessagePart.text(text: "working on it widget"),
        MessagePart.steer(
          message: _text("s1", MessageRole.user, "also check the widget"),
        ),
        const MessagePart.text(text: "done widget"),
      ]),
    ]);
    final matches = findInChat(chat, "widget", tr: _tr);
    expect(matches.map((m) => (m.messageId, m.within, m.bubble, m.ordinal)), [
      ("m2", null, 0, 0),
      ("m2", "s1", 1, 0),
      ("m2", null, 2, 0),
    ]);
  });

  test("a steer bubble counts even when it says nothing", () {
    final chat = _chat([
      _said("m1", MessageRole.assistant, [
        const MessagePart.text(text: "working on the widget"),
        MessagePart.steer(message: _text("s1", MessageRole.user, "")),
        const MessagePart.text(text: "done the widget"),
      ]),
    ]);
    final matches = findInChat(chat, "widget", tr: _tr);
    expect(matches.map((m) => (m.bubble, m.within)), [(0, null), (2, null)]);
  });

  test("a compaction cut opens a new bubble where the layout draws it", () {
    final chat = _chat(
      [
        _said("m1", MessageRole.assistant, [
          const MessagePart.text(text: "before the widget"),
          const MessagePart.text(text: "after the widget"),
        ]),
      ],
      cut: const [
        ConversationCompaction(
          upToMessageId: "m1",
          summary: "short",
          coveredParts: 1,
        ),
      ],
    );
    final matches = findInChat(chat, "widget", tr: _tr);
    expect(matches.map((m) => (m.bubble, m.ordinal)), [(0, 0), (1, 0)]);
  });

  test("a tool call between two things said starts a new bubble", () {
    final chat = _chat([
      _said("m1", MessageRole.assistant, [
        const MessagePart.text(text: "first widget and widget"),
        const MessagePart.toolCall(
          toolCall: ToolCall(id: "t1", name: "tool", argumentsText: "{}"),
        ),
        const MessagePart.text(text: "second widget"),
      ]),
    ]);
    final matches = findInChat(chat, "widget", tr: _tr);
    expect(matches.map((m) => (m.bubble, m.ordinal)), [(0, 0), (0, 1), (1, 0)]);
  });

  test("reasoning, tools and a silent end are not searched", () {
    final chat = _chat([
      _text("m1", MessageRole.user, "run it"),
      _said("m2", MessageRole.assistant, [
        const MessagePart.reasoning(text: "thinking about widget"),
        const MessagePart.text(text: ""),
        const MessagePart.toolCall(
          toolCall: ToolCall(id: "t1", name: "widget", argumentsText: "{}"),
        ),
        const MessagePart.toolResult(
          result: ToolResult(
            callId: "t1",
            returnCode: 0,
            output: "widget output",
          ),
        ),
      ]),
      _said("m3", MessageRole.assistant, [
        const MessagePart.toolCall(
          toolCall: ToolCall(id: "t2", name: "end_turn", argumentsText: "{}"),
        ),
      ]),
      _text("m4", MessageRole.assistant, "the widget is done"),
    ]);
    final matches = findInChat(chat, "widget", tr: _tr);
    expect(matches.map((m) => m.messageId), ["m4"]);
  });

  test("a command is searched as it is drawn, without the bang", () {
    final chat = _chat([
      _said("m1", MessageRole.user, [
        const MessagePart.text(text: "!ls -la"),
        const MessagePart.shellRun(
          command: "ls -la",
          returnCode: 0,
          output: "total 0",
        ),
      ]),
    ]);
    final matches = findInChat(chat, "ls -la", tr: _tr);
    expect(matches.length, 1);
    expect(matches.single.start, 0);
    expect(matches.single.end, 6);
    expect(findInChat(chat, "total 0", tr: _tr), isEmpty);
  });

  test("an error is searched as it is drawn, with the app's prefix", () {
    final chat = _chat([
      _said("m1", MessageRole.assistant, [
        const MessagePart.error(message: "the provider refused"),
      ]),
    ]);
    expect(findInChat(chat, "provider refused", tr: _tr).length, 1);
    expect(findInChat(chat, "Error: the provider", tr: _tr).length, 1);
  });

  test("a blank or empty query matches nothing", () {
    final chat = _chat([_text("m1", MessageRole.user, "anything")]);
    expect(findInChat(chat, "", tr: _tr), isEmpty);
    expect(findInChat(chat, "   ", tr: _tr), isEmpty);
  });
}
