import "package:entoli_core/model/offline_project.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/project.dart";

void main() {
  test(
    "projectNameFrom: typed kept, spaces dashed, path-hostile replaced, unusable null",
    () {
      expect(projectNameFrom("Website"), "Website");
      expect(projectNameFrom("  my  side project "), "my-side-project");
      // The name ends up as a directory the model writes paths to.
      expect(projectNameFrom("../etc"), "etc");
      expect(projectNameFrom("a/b"), "a-b");
      expect(projectNameFrom(".hidden"), "hidden");
      expect(projectNameFrom("   "), isNull);
      expect(projectNameFrom("///"), isNull);
      expect(projectNameFrom("..."), isNull);
    },
  );

  test("what a name is sanitized into is a project name", () {
    expect(isProjectName(projectNameFrom("my side project")!), isTrue);
    expect(isProjectName("../etc"), isFalse);
    expect(isProjectName(".hidden"), isFalse);
    expect(isProjectName(""), isFalse);
  });

  // The default project is null above the filesystem and its directory below,
  // so a second entry would be two for one place.
  test(
    "the default project's own directory is not a name a project can have",
    () {
      expect(isProjectName(defaultProjectDir), isFalse);
      expect(projectNameFrom("Default"), isNull);
      expect(projectNameFrom("default"), isNull);
    },
  );

  group("the empty-chat question", () {
    // The description set is the answer, the app default is what nothing set
    // asks, and empty is the screen asking nothing. The default project is
    // gated at the provider, which reads no description for it; the function
    // itself answers for any project that is not a built-in.
    test(
      "the description set, the app default where nothing set, nothing where empty",
      () {
        expect(
          emptyChatQuestionFor(
            AppLanguage.english.translations,
            null,
            description: null,
          ),
          defaultEmptyChatQuestion.english,
        );
        expect(
          emptyChatQuestionFor(
            AppLanguage.english.translations,
            "work",
            description: null,
          ),
          defaultEmptyChatQuestion.english,
        );
        expect(
          emptyChatQuestionFor(
            AppLanguage.english.translations,
            "work",
            description: "What are we building?",
          ),
          "What are we building?",
        );
        expect(
          emptyChatQuestionFor(
            AppLanguage.english.translations,
            null,
            description: "What are we building?",
          ),
          "What are we building?",
        );
        expect(
          emptyChatQuestionFor(
            AppLanguage.english.translations,
            "work",
            description: "",
          ),
          isNull,
        );
        expect(
          emptyChatQuestionFor(
            AppLanguage.english.translations,
            "work",
            description: "  ",
          ),
          isNull,
        );
      },
    );
  });

  group("the built-in projects", () {
    // The built-in projects in menu order: Anonymous first, then My Team.
    final anon = builtinProjects[0];
    final myTeam = builtinProjects[1];
    final anonDir = anon.dir;
    final myTeamDir = myTeam.dir;

    test("are project-shaped directory names that find their spec", () {
      for (final project in builtinProjects) {
        expect(isProjectDirName(project.dir), isTrue, reason: project.dir);
        expect(isBuiltinProject(project.dir), isTrue, reason: project.dir);
        expect(builtinProjectOf(project.dir), same(project));
      }
      expect(isBuiltinProject("work"), isFalse);
    });

    // A second name for one would be a second entry in every list.
    test("are not names the user may create a project with", () {
      expect(isProjectName(anonDir), isFalse);
      expect(projectNameFrom("anonymous"), isNull);
      expect(projectNameFrom("Anonymous"), isNull);
      expect(isProjectName(myTeamDir), isFalse);
      expect(projectNameFrom("my-team"), isNull);
      expect(projectNameFrom("My-Team"), isNull);
    });

    // The sidebar's settings gear reads one answer: the default has no page, a
    // built-in answers from its spec, and a user's project always does.
    test("have a settings page where their spec says they have one", () {
      expect(projectHasSettingsPage(null), isFalse);
      expect(projectHasSettingsPage(defaultProjectDir), isFalse);
      expect(projectHasSettingsPage(anonDir), isFalse);
      expect(projectHasSettingsPage(myTeamDir), isTrue);
      expect(projectHasSettingsPage("work"), isTrue);
    });

    // They are read as labels rather than paths.
    test("are labelled and always resolve to themselves", () {
      expect(projectLabel(anonDir), anon.label.english);
      expect(projectLabel(myTeamDir), myTeam.label.english);
      for (final (kept, label) in [
        ("work", "work"),
        (myTeamDir, myTeam.label.english),
        (defaultProjectDir, projectLabel(null)),
      ]) {
        expect(projectLabel(OfflineProject("desk", kept).name), label);
      }
      expect(projectOrDefault(anonDir, const []), anonDir);
      expect(projectOrDefault(myTeamDir, const []), myTeamDir);
      expect(projectOrDefault("deleted", const []), isNull);
    });

    // Any Omada project with no note of its own falls through to My Team's; an
    // Omada-off one ships none.
    test("an Omada built-in with no note of its own runs under My Team's", () {
      expect(
        const BuiltinProject(
          dir: "work",
          label: Verbatim("work"),
          omada: true,
        ).bundledInstructions,
        myTeam.bundledInstructions,
      );
      expect(
        const BuiltinProject(
          dir: "work",
          label: Verbatim("work"),
        ).bundledInstructions,
        isNull,
      );
    });

    test("are in everyProject once each, after the default", () {
      final all = everyProject(["work"]);
      expect(all, [null, anonDir, myTeamDir, "work"]);
      expect(all.where((p) => p == anonDir), hasLength(1));
      expect(all.where((p) => p == myTeamDir), hasLength(1));
    });
  });
}
