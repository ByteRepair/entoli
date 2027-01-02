import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/cards/plan_card.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart";

void main() {
  group("PlanDocument.tasks", () {
    test("reads the markers the tools write", () {
      final text = "# Plan\n\n## Tasks\n\n- [ ] one\n- [~] two\n- [x] three\n";
      expect(PlanDocument(text).tasks.map((t) => (t.index, t.status, t.text)), [
        (1, PlanTaskStatus.pending, "one"),
        (2, PlanTaskStatus.inProgress, "two"),
        (3, PlanTaskStatus.done, "three"),
      ]);
    });

    test("a bare bullet is a pending task", () {
      expect(
        PlanDocument(
          "- one\n* two\n",
        ).tasks.map((t) => (t.index, t.status, t.text)),
        [
          (1, PlanTaskStatus.pending, "one"),
          (2, PlanTaskStatus.pending, "two"),
        ],
      );
    });

    test("prose and other lists are ignored", () {
      final text = """
# Plan

Some prose, with a list that is not the plan:

1. first
2. second

## Tasks

- [ ] the only task
""";
      expect(PlanDocument(text).tasks.map((t) => t.text), ["the only task"]);
    });

    test("a marker with no text still counts, named for what it is", () {
      expect(PlanDocument("- [ ]\n").tasks.single.text, "(untitled task)");
    });
  });

  group("PlanDocument.add", () {
    test("creates the file when there is none", () {
      expect(
        PlanDocument.empty.add("one").text,
        "# Plan\n\n## Tasks\n\n- [ ] one\n",
      );
      expect(
        PlanDocument.empty.add("one", details: "how").text,
        "# Plan\n\n## Tasks\n\n- [ ] one\n  how\n",
      );
    });

    test("fills a section that has nothing in it yet", () {
      expect(
        PlanDocument("# Plan\n\n## Tasks\n").add("one").text,
        "# Plan\n\n## Tasks\n\n- [ ] one\n",
      );
      expect(
        PlanDocument("## Tasks\n\n## Later\n\n- [ ] b\n").add("a").text,
        "## Tasks\n\n- [ ] a\n\n## Later\n\n- [ ] b\n",
      );
    });

    test("appends to the section it names", () {
      final added = PlanDocument(
        "# Plan\n\n## Setup\n\n- [x] clone\n\n## Tasks\n\n- [ ] a\n",
      ).add("b", section: "Tasks");
      expect(
        added.text,
        "# Plan\n\n## Setup\n\n- [x] clone\n\n## Tasks\n\n- [ ] a\n- [ ] b\n",
      );
    });

    test("creates the section when it does not exist", () {
      final added = PlanDocument(
        "# Plan\n\n## Tasks\n\n- [ ] a\n",
      ).add("b", section: "Later").text;
      expect(added, endsWith("- [ ] b\n"));
      expect(added, contains("## Later\n\n- [ ] b"));
      // Where nothing matches, the task lands at the end.
      expect(added.indexOf("- [ ] b"), greaterThan(added.indexOf("- [ ] a")));
    });

    test("the rest of the file stands", () {
      const before =
          "# Plan\n\nSome notes the model wrote.\n\n## Tasks\n\n- [x] a\n";
      expect(
        PlanDocument(before).add("b").text,
        contains("Some notes the model wrote."),
      );
    });
  });

  group("PlanDocument.mark", () {
    const plan = "- [ ] one\n- [ ] two\n- [ ] three\n";
    final document = PlanDocument(plan);

    test("sets the one line the index names", () {
      expect(
        document.mark(2, PlanTaskStatus.done)?.text,
        "- [ ] one\n- [x] two\n- [ ] three\n",
      );
      expect(
        document.mark(1, PlanTaskStatus.inProgress)?.text,
        "- [~] one\n- [ ] two\n- [ ] three\n",
      );
      expect(document.mark(1, PlanTaskStatus.pending)?.text, plan);
    });

    test("a bare bullet gains a marker and stays a task", () {
      final marked = PlanDocument(
        "- one\n* two\n",
      ).mark(1, PlanTaskStatus.inProgress)!;
      expect(marked.text, "- [~] one\n* two\n");
      final both = marked.mark(2, PlanTaskStatus.done)!;
      expect(both.text, "- [~] one\n* [x] two\n");
      expect(both.tasks.map((t) => t.status), [
        PlanTaskStatus.inProgress,
        PlanTaskStatus.done,
      ]);
    });

    test("a box inside a bare bullet's text is text, not its marker", () {
      final marked = PlanDocument(
        "- fix the [ ] render\n",
      ).mark(1, PlanTaskStatus.done)!;
      expect(marked.text, "- [x] fix the [ ] render\n");
      expect(marked.tasks.single.status, PlanTaskStatus.done);
    });

    test("null where the plan has no such task", () {
      expect(document.mark(4, PlanTaskStatus.done), isNull);
      expect(PlanDocument.empty.mark(1, PlanTaskStatus.done), isNull);
    });

    test("markers on prose lines are not tasks and are left alone", () {
      // A line the task scan does not count is not addressable by index.
      const text = "## Tasks\n\n- [ ] one\n";
      expect(
        PlanDocument(text).mark(1, PlanTaskStatus.done)?.text,
        "## Tasks\n\n- [x] one\n",
      );
    });
  });

  group("PlanDocument.find", () {
    const plan = "- [x] read the code\n- [~] write tests\n- [ ] add parser\n";
    final document = PlanDocument(plan);

    test("finds by number, and by text prefix, case-insensitively", () {
      expect(document.find("2")!.text, "write tests");
      expect(document.find("0"), isNull);
      expect(document.find("4"), isNull);
      expect(document.find("add")!.index, 3);
      expect(document.find("READ")!.index, 1);
    });

    test("ambiguous and missing are both null, for the caller to refuse", () {
      final twinned = PlanDocument(
        "- [ ] write tests\n- [ ] write docs\n- [ ] add parser\n",
      );
      expect(twinned.find("wri"), isNull);
      expect(document.find("nothing"), isNull);
      expect(document.find("  "), isNull);
    });
  });

  group("PlanDocument.candidates", () {
    test("the substring fallback beside find", () {
      final document = PlanDocument(
        "- [ ] re-read the code\n- [ ] add parser\n",
      );
      expect(document.candidates("read").map((t) => t.index), [1]);
      expect(document.candidates("nothing"), isEmpty);
      expect(document.candidates("  "), isEmpty);
    });
  });

  group("PlanDocument.next and progress", () {
    test("the first pending task and the counts, up to nothing left", () {
      final partial = PlanDocument(
        "- [x] one\n- [~] two\n- [ ] three\n- [ ] four\n",
      );
      expect(partial.next!.index, 3);
      expect(partial.progress, (1, 4));

      final taken = PlanDocument("- [x] one\n- [~] two\n");
      expect(taken.next, isNull);
      expect(taken.progress, (1, 2));

      expect(PlanDocument.empty.next, isNull);
      expect(PlanDocument.empty.progress, (0, 0));
    });
  });

  group("the verdict", () {
    test("the verdict wording covers go, changes, and nothing answered", () {
      expect(planVerdict("go"), contains("Approved"));
      expect(planVerdict("go"), contains(planDoneToolName));
      expect(planVerdict("split task 2"), contains("Do not start executing"));
      expect(planVerdict("split task 2"), contains("\"split task 2\""));
      expect(planVerdict(null), contains("End the turn"));
    });
  });

  group("presentPlanArgsFrom", () {
    test("the title is optional", () {
      expect(presentPlanArgsFrom("{}")!.title, isNull);
      expect(presentPlanArgsFrom(null), isNull);
      expect(presentPlanArgsFrom("[]"), isNull);
      expect(presentPlanArgsFrom('{"title": "T"}')!.title, "T");
    });
  });

  group("details", () {
    const plan = """
# Plan

## Setup

- [x] clone
  Clone the repo.

## Work

- [ ] fix the parser
  Read `parse.dart` first.

  - keep the old entry point
  - add a test
- [ ] write docs
""";

    test(
      "the indented lines under a task are its details, and lists in them are not tasks",
      () {
        final tasks = PlanDocument(plan).tasks;
        expect(tasks.map((t) => t.text), [
          "clone",
          "fix the parser",
          "write docs",
        ]);
        expect(tasks[0].details, "Clone the repo.");
        expect(
          tasks[1].details,
          "Read `parse.dart` first.\n\n- keep the old entry point\n- add a test",
        );
        expect(tasks[2].details, isEmpty);
      },
    );

    test("tasks are grouped under their headings, numbered across them", () {
      final sections = PlanDocument(plan).sections;
      expect(sections.map((s) => s.heading), ["Setup", "Work"]);
      expect(sections[1].tasks.map((t) => t.index), [2, 3]);
    });

    test("prose after a task ends its details", () {
      final tasks = PlanDocument("- [ ] one\n  how\nSome prose.\n").tasks;
      expect(tasks.single.details, "how");
    });

    test("mark leaves the details alone", () {
      expect(
        PlanDocument(plan).mark(2, PlanTaskStatus.done)?.text,
        plan.replaceFirst("- [ ] fix the parser", "- [x] fix the parser"),
      );
    });

    test("add indents the details under the task, at the section's end", () {
      final added = PlanDocument(
        plan,
      ).add("release", section: "Setup", details: "Tag it.\n\nThen push.").text;
      expect(
        added,
        contains(
          "  Clone the repo.\n- [ ] release\n  Tag it.\n\n  Then push.\n\n## Work",
        ),
      );
      final release = PlanDocument(added).tasks[1];
      expect(release.text, "release");
      expect(release.details, "Tag it.\n\nThen push.");
    });

    test("planNextResult carries the details", () {
      final next = PlanDocument(plan).next!;
      expect(
        planNextResult(next, PlanDocument(plan).progress),
        startsWith("Task 2 of 3: fix the parser\n\nRead `parse.dart` first."),
      );
    });
  });

  group("PlanApproval", () {
    test(
      "asks one question with the two answers, and the document round-trips",
      () {
        final q = PlanApproval("The work");
        expect(q.question, contains("The work"));
        expect(q.options.map((o) => o.label), ["Go"]);
        expect(q.options.map((o) => o.answer), ["go"]);

        final questions = askQuestionsFrom(
          planApprovalQuestionsJson("The work"),
        );
        expect(questions, hasLength(1));
        expect(questions.single.options.map((o) => o.answer), ["go"]);
        expect(questions.single.question, contains("The work"));
        expect(askQuestionsFrom(planApprovalQuestionsJson(null)), hasLength(1));
      },
    );
  });

  group("planRevision", () {
    Message reply(List<MessagePart> parts) => Message(
      id: "a",
      role: MessageRole.assistant,
      createdAt: DateTime(2026),
      parts: parts,
    );
    ToolCallPart call(String id, String name) => ToolCallPart(
      toolCall: ToolCall(id: id, name: name),
    );
    ToolResultPart result(String id) => ToolResultPart(
      result: ToolResult(callId: id, returnCode: 0, output: ""),
    );

    test(
      "moves on a plan tool's or a file edit's result, not on anything else",
      () {
        expect(planRevision([]), 0);
        expect(
          planRevision([
            reply([
              call("1", planAddToolName),
              result("1"),
              call("2", "bash"),
              result("2"),
              call("3", "edit"),
              // A call still running has changed nothing yet.
              call("4", planDoneToolName),
              const TextPart(text: "done"),
            ]),
            reply([result("3")]),
          ]),
          2,
        );
      },
    );
  });

  group("PlanCard", () {
    test("reads back the plan it snapshotted", () {
      const text = "# Plan\n\n## Tasks\n\n- [ ] one\n  How one goes.\n";
      final read = PlanCard.from(PlanCard(title: "The fix", plan: text).card);

      expect(read?.title, "The fix");
      expect(read?.plan, text);
      expect(PlanDocument(read!.plan).sections.single.tasks.single.text, "one");
    });

    test("is not another kind's card", () {
      expect(
        PlanCard.from(const ToolCard(kind: "entoli.weather", data: {})),
        isNull,
      );
    });
  });
}
