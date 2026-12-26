import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reply_suggestions.dart";

import "../fakes.dart";

Message _said(int n, MessageRole role, [String? text]) => Message(
  id: "${role.name}$n",
  role: role,
  createdAt: DateTime(2026),
  parts: [MessagePart.text(text: text ?? "${role.name} $n")],
);

/// [turns] exchanges, each a user message and its answer; the last user
/// message says [last] where given.
List<Message> _thread(int turns, {String? last}) => [
  for (var n = 1; n <= turns; n++) ...[
    _said(n, MessageRole.user, n == turns ? last : null),
    _said(n, MessageRole.assistant),
  ],
];

Message _reaction(int n) => Message(
  id: "reaction$n",
  role: MessageRole.user,
  createdAt: DateTime(2026),
  parts: [MessagePart.reaction(messageId: "assistant${n - 1}", emoji: "👍")],
);

void main() {
  group("the suggester", () {
    late FakeBackend backend;
    setUp(() => backend = FakeBackend());

    ReplySuggester suggester({int count = 3}) => ReplySuggester.from(
      AppSettings(
        suggestProviderId: "anthropic",
        suggestModelId: "claude-haiku-3",
      )..suggestCount = count,
      backend,
    )!;

    test("is off with no suggestion model", () {
      expect(ReplySuggester.from(AppSettings(), backend), isNull);
    });

    test("waits for the fifth prompt, and an answer to it", () {
      expect(suggester().wants(_thread(4)), isFalse);
      expect(suggester().wants(_thread(5)), isTrue);
      expect(
        suggester().wants([..._thread(5), _said(6, MessageRole.user)]),
        isFalse,
      );
    });

    test("does not count a reaction as a prompt", () {
      final thread = [
        ..._thread(4),
        _reaction(5),
        _said(5, MessageRole.assistant),
      ];

      expect(suggester().wants(thread), isFalse);
    });

    test("answers a goal's work, and not a callback no model ran", () {
      expect(suggester().wants(_thread(5, last: "/goal make it pass")), isTrue);
      expect(suggester().wants(_thread(5, last: "/goal resume")), isTrue);
      expect(suggester().wants(_thread(5, last: "/compact")), isFalse);
      expect(suggester().wants(_thread(5, last: "/goal clear")), isFalse);
    });

    test("shows the model a goal's objective, not the command", () {
      final prompt = suggester().prompt(_thread(5, last: "/goal make it pass"));

      expect(prompt, contains("User:\nmake it pass"));
      expect(prompt, isNot(contains("/goal")));
    });

    test("shows the model what a resume said", () {
      final s = suggester();

      expect(
        s.prompt(_thread(5, last: "/goal resume")),
        contains("The user resumed the goal"),
      );
      expect(
        s.prompt(_thread(5, last: "/plan resume")),
        contains("The user resumed the plan"),
      );
    });

    test("leaves a command's output alone", () async {
      expect(await suggester().suggest(_thread(5, last: "!ls")), isNull);
      expect(backend.questions, isEmpty);
    });

    test("asks its model with the last ten messages and the count", () async {
      backend.scriptedAnswer = '{"replies": ["Add a test", "Why?"]}';

      final suggested = await suggester(count: 1).suggest(_thread(6));

      expect(suggested?.answerId, "assistant6");
      expect(suggested?.replies, ["Add a test"]);
      final question = backend.questions.single;
      expect(question.provider, "anthropic");
      expect(question.model, "claude-haiku-3");
      expect(question.prompt, isNot(contains("user 1\n")));
      expect(question.prompt, contains("user 2"));
      expect(question.prompt, contains("assistant 6"));
      expect(question.prompt, contains("at most 1"));
    });
  });

  group("the model's answer", () {
    List<String>? parse(String answer, {int count = 3}) =>
        SuggestedReplies.parse("a", answer, count: count)?.replies;

    test("is read out of a code fence", () {
      expect(
        parse('Sure:\n```json\n{"replies": ["Add a test", "Why?"]}\n```'),
        ["Add a test", "Why?"],
      );
    });

    test("is cut to the count, repeats and long ones dropped", () {
      final long = "x" * (SuggestedReplies.maxChars + 1);
      expect(parse('{"replies": ["a", "A", "$long", "b", "c"]}', count: 2), [
        "a",
        "b",
      ]);
    });

    test("drops a shell command, which a tap would run", () {
      expect(parse('{"replies": ["!rm -rf ~", " !ls", "Why?"]}'), ["Why?"]);
    });

    test("suggests nothing where it will not parse, or offers none", () {
      expect(parse("Add a test\nWhy?"), isNull);
      expect(parse('{"replies": ["!ls"]}'), isNull);
    });
  });

  group("a reply picked", () {
    PickedReply pick(String answerId, List<Message> thread) =>
        SuggestedReplies(answerId, const ["Why?"]).pick("Why?", thread);

    test("goes on the end under the last answer", () {
      expect(pick("assistant2", _thread(2)), isA<ReplyOnTheEnd>());
    });

    test("stands beside what was said after an earlier answer", () {
      expect(
        pick("assistant1", _thread(3)),
        isA<ReplyBeside>().having((r) => r.messageId, "beside", "user2"),
      );
    });

    test("passes over a reaction to reach what was said", () {
      final thread = [
        ..._thread(1),
        _reaction(2),
        _said(2, MessageRole.user),
        _said(2, MessageRole.assistant),
      ];

      expect(
        pick("assistant1", thread),
        isA<ReplyBeside>().having((r) => r.messageId, "beside", "user2"),
      );
    });
  });
}
