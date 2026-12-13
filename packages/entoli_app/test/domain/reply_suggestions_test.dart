import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reply_suggestions.dart";

Message _said(int n, MessageRole role, [String? text]) => Message(
  id: "${role.name}$n",
  role: role,
  createdAt: DateTime(2026),
  parts: [MessagePart.text(text: text ?? "${role.name} $n")],
);

/// [turns] exchanges, each a user message and its answer.
List<Message> _thread(int turns) => [
  for (var n = 1; n <= turns; n++) ...[
    _said(n, MessageRole.user),
    _said(n, MessageRole.assistant),
  ],
];

void main() {
  group("whether to suggest", () {
    test("not before the fifth user message", () {
      expect(worthSuggesting(_thread(4)), isFalse);
      expect(worthSuggesting(_thread(5)), isTrue);
    });

    test("only under an answer", () {
      expect(
        worthSuggesting([..._thread(5), _said(6, MessageRole.user)]),
        isFalse,
      );
    });
  });

  test("the prompt shows the last ten messages and the cap", () {
    final prompt = suggestionsPrompt(_thread(6), count: 2);

    expect(prompt, isNot(contains("user 1\n")));
    expect(prompt, contains("user 2"));
    expect(prompt, contains("assistant 6"));
    expect(prompt, contains("at most 2"));
  });

  group("the answer", () {
    test("is read out of a code fence", () {
      expect(
        cleanSuggestions(
          'Sure:\n```json\n{"replies": ["Add a test", "Why?"]}\n```',
          count: 3,
        ),
        ["Add a test", "Why?"],
      );
    });

    test("is cut to the count, repeats and long ones dropped", () {
      expect(
        cleanSuggestions(
          '{"replies": ["a", "A", "${"x" * 200}", "b", "c"]}',
          count: 2,
        ),
        ["a", "b"],
      );
    });

    test("drops a shell command, which a tap would run", () {
      expect(
        cleanSuggestions(
          '{"replies": ["!rm -rf ~", " !ls", "Why?"]}',
          count: 3,
        ),
        ["Why?"],
      );
    });

    test("suggests nothing where it will not parse", () {
      expect(cleanSuggestions("Add a test\nWhy?", count: 3), isEmpty);
    });
  });

  group("a reply picked", () {
    test("goes on the end under the last answer", () {
      expect(branchForReply(_thread(2), "assistant2"), isNull);
    });

    test("branches at what was said after an earlier answer", () {
      expect(branchForReply(_thread(3), "assistant1"), "user2");
    });
  });
}
