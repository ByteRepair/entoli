import "package:entoli_core/model/skill_listing.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("each listing words its own line", () {
    const description = "Writes briefs. Use it for a launch.";
    expect(
      {
        for (final listing in SkillListing.values)
          listing.key: listing.line("brief", description),
      },
      {
        "full": "- brief: Writes briefs. Use it for a launch.",
        "short": "- brief: Writes briefs.",
        "name-only": "- brief",
        "hidden": null,
      },
    );
  });

  test("an abbreviation does not end the first sentence", () {
    expect(
      SkillListing.short.line("x", "Edits files, e.g. notes. Then saves."),
      "- x: Edits files, e.g. notes.",
    );
    expect(
      SkillListing.short.line("x", "No stop at all"),
      "- x: No stop at all",
    );
  });

  test("a bundled skill is listed in full unless it says otherwise", () {
    expect(SkillListing.bundled(null), SkillListing.full);
    expect(SkillListing.bundled("name-only"), SkillListing.nameOnly);
  });
}
