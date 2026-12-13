import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/reply_suggestions.dart";

void main() {
  test("a long answer is cut to its end before it is paid for", () {
    final prompt = suggestionsPrompt(said: "hi", reply: "x" * 9000 + "END");

    expect(prompt.length, lessThan(4000));
    expect(prompt, contains("END"));
  });

  group("the answer", () {
    test("is one suggestion a line, list markers and quotes off", () {
      expect(cleanSuggestions('1. "Show me the code"\n- Add a test\n* Why?'), [
        "Show me the code",
        "Add a test",
        "Why?",
      ]);
    });

    test("loses a preamble, blank lines and repeats", () {
      expect(
        cleanSuggestions("Here are some ideas:\n\nAdd a test\nadd a test\n"),
        ["Add a test"],
      );
    });

    test("is at most three, and none that reads as an answer", () {
      expect(cleanSuggestions(["a", "b", "x" * 200, "c", "d"].join("\n")), [
        "a",
        "b",
        "c",
      ]);
    });
  });
}
