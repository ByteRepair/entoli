import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/cards/skill_card.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/skill_listing.dart";

PromptDocument skill(String name, String source) =>
    PromptDocument.parse(CompletionKind.skill, name, source);

void main() {
  group("parsing", () {
    test("frontmatter and body come apart", () {
      final doc = skill(
        "review",
        "---\ndescription: look it over\n---\n\nReview \$ARGUMENTS.\n",
      );

      expect(doc.description, "look it over");
      expect(doc.body, "Review \$ARGUMENTS.");
      expect(
        doc.option,
        const CompletionOption(name: "review", description: "look it over"),
      );
    });
  });

  group("library", () {
    test("entries come back sorted, whatever order they were found in", () {
      final library = PromptLibrary([
        skill("review", "---\n---\n"),
        skill("commit", "---\n---\n"),
        skill("explain", "---\n---\n"),
      ]);

      expect(library.entries(CompletionKind.skill).map((d) => d.name), [
        "commit",
        "explain",
        "review",
      ]);
    });

    test("a later document of the same name replaces an earlier one", () {
      final library = PromptLibrary([
        skill("review", "---\ndescription: the preset\n---\n"),
        skill("review", "---\ndescription: the user's own\n---\n"),
      ]);

      expect(
        library.entries(CompletionKind.skill).single.description,
        "the user's own",
      );
    });

    test("the kinds do not collide on a shared name", () {
      final library = PromptLibrary([
        skill("review", "---\ndescription: a skill\n---\n"),
        PromptDocument.parse(
          CompletionKind.agent,
          "review",
          "---\ndescription: an agent\n---\n",
        ),
      ]);

      expect(
        library.find(CompletionKind.skill, "review")!.description,
        "a skill",
      );
      expect(
        library.find(CompletionKind.agent, "review")!.description,
        "an agent",
      );
    });
  });

  group("copyWith", () {
    final original = PromptDocument(
      kind: CompletionKind.skill,
      name: "ship",
      frontmatter: const {"description": "ships it"},
      body: "Before.",
      metadata: const {"user-invocable": "false"},
      cards: {"main": const SkillCard("<card/>")},
      listing: SkillListing.nameOnly,
    );

    test("replaces only the fields given", () {
      final copy = original.copyWith(body: "After.");

      expect(copy.body, "After.");
      expect(copy.kind, original.kind);
      expect(copy.name, original.name);
      expect(copy.frontmatter, original.frontmatter);
      expect(copy.metadata, original.metadata);
      expect(copy.cards, original.cards);
      expect(copy.listing, original.listing);
    });

    test("forwards every field when nothing is given", () {
      final copy = original.copyWith();

      expect(copy.kind, CompletionKind.skill);
      expect(copy.name, "ship");
      expect(copy.frontmatter, original.frontmatter);
      expect(copy.body, "Before.");
      expect(copy.metadata, original.metadata);
      expect(copy.cards, original.cards);
      expect(copy.listing, SkillListing.nameOnly);
    });
  });

  group("resolveBlocks", () {
    const known = {"tool"};
    const blocks = "a{{#tool}}b{{/tool}}c{{^tool}}d{{/tool}}e";

    test("keeps a block where it is kept and takes the other branch", () {
      expect(resolveBlocks(blocks, known: known, kept: known), "abce");
      expect(resolveBlocks(blocks, known: known, kept: const {}), "acde");
    });

    test("a name that is not known is text", () {
      const text = "a{{#other}}b{{/other}}c";
      expect(resolveBlocks(text, known: known, kept: const {}), text);
    });

    test("blocks nest, the same name included", () {
      const nested = "A{{#signed}}1{{#signed}}2{{/signed}}3{{/signed}}B";
      expect(
        resolveBlocks(nested, known: const {"signed"}, kept: const {"signed"}),
        "A123B",
      );
      expect(
        resolveBlocks(nested, known: const {"signed"}, kept: const {}),
        "AB",
      );
    });

    test("a block inside a kept one is resolved too", () {
      expect(
        resolveBlocks(
          "A{{#tool}}x{{#signed}}y{{/signed}}z{{/tool}}B",
          known: const {"tool", "signed"},
          kept: known,
        ),
        "AxzB",
      );
    });

    test("an unclosed block is text", () {
      const text = "A{{#tool}}b";
      expect(resolveBlocks(text, known: known, kept: known), text);
      expect(resolveBlocks(text, known: known, kept: const {}), text);
    });

    test("deep nesting resolves without recursing", () {
      const depth = 5000;
      final nested = "${"{{#signed}}" * depth}x${"{{/signed}}" * depth}";
      expect(
        resolveBlocks(nested, known: const {"signed"}, kept: const {"signed"}),
        "x",
      );
      expect(
        resolveBlocks(nested, known: const {"signed"}, kept: const {}),
        "",
      );
    });
  });

  group("withAttribution", () {
    PromptLibrary libraryWithBlock() => PromptLibrary([
      skill("ship", "---\n---\nA{{#signed}}B{{/signed}}C"),
      skill("plain", "---\n---\nPlain."),
      PromptDocument.parse(
        CompletionKind.agent,
        "athena",
        "A{{#signed}}B{{/signed}}C",
      ),
    ]);

    test("keeps the block on credit and drops it off", () {
      final library = libraryWithBlock();
      expect(
        library
            .withAttribution(credit: true)
            .find(CompletionKind.skill, "ship")!
            .body,
        "ABC",
      );
      expect(
        library
            .withAttribution(credit: false)
            .find(CompletionKind.skill, "ship")!
            .body,
        "AC",
      );
    });

    test("leaves agents and unblocked skills as they were", () {
      final library = libraryWithBlock();
      final off = library.withAttribution(credit: false);

      expect(
        off.find(CompletionKind.agent, "athena")!.body,
        "A{{#signed}}B{{/signed}}C",
      );
      expect(
        off.find(CompletionKind.skill, "plain"),
        same(library.find(CompletionKind.skill, "plain")),
      );
    });

    test("a library with no attribution block comes back as it is", () {
      final library = PromptLibrary([skill("plain", "---\n---\nPlain.")]);
      expect(library.withAttribution(credit: true), same(library));
      expect(library.withAttribution(credit: false), same(library));
    });
  });

  group("mentionsIn", () {
    PromptLibrary libraryOf(List<String> names) => PromptLibrary([
      for (final name in names)
        PromptDocument.parse(CompletionKind.agent, name, ""),
    ]);

    test("the members named, in the order they were named", () {
      expect(
        mentionsIn(
          "@second first, then @reviewer",
          libraryOf(["reviewer", "second"]),
        ),
        ["second", "reviewer"],
      );
    });

    test("a name the library does not know is prose, not an address", () {
      expect(
        mentionsIn("ask @stranger to look", libraryOf(["reviewer"])),
        isEmpty,
      );
    });

    test("one name twice is one address", () {
      expect(
        mentionsIn(
          "@reviewer, @reviewer again",
          libraryOf(["reviewer", "second"]),
        ),
        ["reviewer"],
      );
    });
  });
}
