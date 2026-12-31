import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activities/catalog.dart";
import "package:entoli_core/transcript/find.dart";

import "../fakes.dart";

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

List<FindMatch> _find(Chat chat, String query) => findInChat(
  chat,
  query,
  catalog: const TranscriptActivities(),
  reader: NoSettings(),
  drawn: DrawnMarkdown(),
  tr: _tr,
);

void main() {
  test("a prompt and a reply are both searched, oldest first", () {
    final chat = _chat([
      _text("m1", MessageRole.user, "Where is the widget?"),
      _text("m2", MessageRole.assistant, "The widget is in lib/."),
      _text("m3", MessageRole.user, "Thanks, no widget left."),
    ]);
    final matches = _find(chat, "widget");
    expect(matches.map((m) => (m.messageId, m.within, m.bubble, m.ordinal)), [
      ("m1", null, 0, 0),
      ("m2", null, 0, 0),
      ("m3", null, 0, 0),
    ]);
  });

  test("matching is case-insensitive and literal", () {
    final chat = _chat([
      _text("m1", MessageRole.user, "Widget WIDGET widget"),
      _text("m2", MessageRole.assistant, "wid.get"),
    ]);
    expect(_find(chat, "widget").length, 3);
    expect(_find(chat, "wid.get").length, 1);
    expect(_find(chat, "wid?get"), isEmpty);
  });

  test("occurrences in one message are numbered in order", () {
    final chat = _chat([_text("m1", MessageRole.assistant, "a b a b a")]);
    final matches = _find(chat, "a");
    expect(matches.map((m) => m.ordinal), [0, 1, 2]);
    expect(matches.map((m) => m.bubble), [0, 0, 0]);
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
    expect(_find(chat, "bold heading").length, 1);
    expect(_find(chat, "strong").length, 1);
    expect(_find(chat, "inline").length, 1);
    expect(_find(chat, "the words").length, 1);
    expect(_find(chat, "final thing").length, 1);
    // The marks themselves, a link's target and a fence are not drawn.
    expect(_find(chat, "**"), isEmpty);
    expect(_find(chat, "secret"), isEmpty);
    expect(_find(chat, "```"), isEmpty);
  });

  test("a soft line break is the space it draws as, a hard one a newline", () {
    final soft = _chat([
      _text("m1", MessageRole.assistant, "the widget\nis in lib"),
    ]);
    expect(_find(soft, "widget is").length, 1);

    final hard = _chat([
      _text("m1", MessageRole.assistant, "the widget  \nis in lib"),
    ]);
    expect(_find(hard, "widget is"), isEmpty);
    expect(_find(hard, "is in lib").length, 1);
  });

  test("code keeps its lines as written", () {
    final chat = _chat([
      _text("m1", MessageRole.assistant, "```\nfirst second\nthird\n```"),
    ]);
    expect(_find(chat, "first second").length, 1);
    expect(_find(chat, "second third"), isEmpty);
  });

  test("a formula is not matched", () {
    final chat = _chat([
      _text("m1", MessageRole.assistant, r"Energy is $E = mc^2$ here."),
    ]);
    expect(_find(chat, "mc^2"), isEmpty);
    expect(_find(chat, "energy").length, 1);
    expect(_find(chat, "here").length, 1);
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
    final matches = _find(chat, "widget");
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
    final matches = _find(chat, "widget");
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
    final matches = _find(chat, "widget");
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
    final matches = _find(chat, "widget");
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
    final matches = _find(chat, "widget");
    expect(matches.map((m) => m.messageId), ["m4"]);
  });

  test("a reply's attachment opens the next bubble where it is drawn", () {
    final chat = _chat([
      _said("m1", MessageRole.assistant, [
        const MessagePart.text(text: "before the widget"),
        const MessagePart.file(
          resource: "/tmp/shot.png",
          filename: "shot.png",
          mimeType: "image/png",
        ),
        const MessagePart.text(text: "after the widget"),
      ]),
    ]);
    final matches = _find(chat, "widget");
    expect(matches.map((m) => (m.messageId, m.bubble, m.ordinal)), [
      ("m1", 0, 0),
      ("m1", 1, 0),
    ]);
  });

  test("a prompt's attachment leaves its bubble whole", () {
    final chat = _chat([
      _said("m1", MessageRole.user, [
        const MessagePart.text(text: "before the widget"),
        const MessagePart.file(
          resource: "/tmp/shot.png",
          filename: "shot.png",
          mimeType: "image/png",
        ),
        const MessagePart.text(text: "after the widget"),
      ]),
    ]);
    final matches = _find(chat, "widget");
    expect(matches.map((m) => (m.messageId, m.bubble, m.ordinal)), [
      ("m1", 0, 0),
      ("m1", 0, 1),
    ]);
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
    final matches = _find(chat, "ls -la");
    expect(matches.map((m) => (m.messageId, m.bubble, m.ordinal)), [
      ("m1", 0, 0),
    ]);
    expect(_find(chat, "!ls"), isEmpty);
    expect(_find(chat, "total 0"), isEmpty);
  });

  test("an error is searched as it is drawn, with the app's prefix", () {
    final chat = _chat([
      _said("m1", MessageRole.assistant, [
        const MessagePart.error(message: "the provider refused"),
      ]),
    ]);
    expect(_find(chat, "provider refused").length, 1);
    expect(_find(chat, "Error: the provider").length, 1);
  });

  test("a blank or empty query matches nothing", () {
    final chat = _chat([_text("m1", MessageRole.user, "anything")]);
    expect(_find(chat, ""), isEmpty);
    expect(_find(chat, "   "), isEmpty);
  });
}
