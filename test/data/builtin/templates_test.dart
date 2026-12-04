import "package:entoli_core/agent/templates.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("points temporary files at the chat's .entoli-tmp, not /tmp", () {
    final prompt = turnPrompt(
      workspace: "/w/chats/c",
      projectWorkspace: "/w",
      canRunCommands: true,
      projectHome: false,
    );
    expect(prompt, contains("/w/chats/c/.entoli-tmp"));
    expect(prompt, contains("never in `/tmp`"));
  });

  test("the work folders are named as writable, and only where there are "
      "any", () {
    String prompt(List<String> folders) => turnPrompt(
      workspace: "/w/chats/c",
      projectWorkspace: "/w",
      canRunCommands: true,
      projectHome: false,
      workFolders: folders,
    );
    final named = prompt(["/home/u/repo", "/srv/data"]);
    expect(named, contains("## Work folders"));
    expect(named, contains("- /home/u/repo\n- /srv/data"));
    expect(prompt(const []), isNot(contains("## Work folders")));
  });

  group("the project folder", () {
    String prompt({
      String? folder,
      bool git = false,
      bool commands = true,
      String? guestRoot,
    }) => turnPrompt(
      workspace: "/w/chats/1234567890ab",
      projectWorkspace: "/w",
      canRunCommands: commands,
      projectHome: false,
      guestRoot: guestRoot,
      projectFolder: folder == null ? null : (path: folder, git: git),
    );

    test("a repository is worked on in the chat's own worktree", () {
      final named = prompt(folder: "/src/my app", git: true);
      expect(named, contains("## Project folder"));
      expect(
        named,
        contains(
          "git -C '/src/my app' worktree add '/w/chats/1234567890ab/worktree' "
          "-b entoli/12345678",
        ),
      );
      expect(named, contains("unless the user\nasks"));
    });

    test("a plain folder is worked on in place", () {
      final named = prompt(folder: "/src/notes");
      expect(named, contains("in /src/notes"));
      expect(named, contains("in place"));
      expect(named, isNot(contains("worktree")));
    });

    test("is not named where unset, commands are off, or in a guest", () {
      expect(prompt(), isNot(contains("## Project folder")));
      expect(
        prompt(folder: "/src/app", guestRoot: "~"),
        isNot(contains("## Project folder")),
      );
      expect(
        prompt(folder: "/src/app", commands: false),
        isNot(contains("## Project folder")),
      );
    });
  });
}
