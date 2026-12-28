import "package:entoli_core/agent/templates.dart";
import "package:entoli_core/model/project_folder.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  String workspacePrompt({bool commands = true, String? homePath}) =>
      turnPrompt(
        workspace: "/w/chats/c",
        projectWorkspace: "/w",
        canRunCommands: commands,
        projectHome: false,
        homePath: homePath,
        madeUsingEntoli: true,
      );

  test("points temporary files at the chat's .entoli-tmp, not /tmp", () {
    final prompt = workspacePrompt();
    expect(
      prompt,
      contains(
        "Your shell starts in this conversation's own workspace: /w/chats/c",
      ),
    );
    expect(prompt, contains("/w/chats/c/.entoli-tmp"));
    expect(prompt, contains("never in `/tmp`"));
  });

  test("names the workspace with no shell, without the shell's own paths", () {
    final prompt = workspacePrompt(commands: false, homePath: "/home/u");
    expect(
      prompt,
      contains(
        "Your files are in this conversation's own workspace: /w/chats/c",
      ),
    );
    expect(
      prompt,
      contains("Everything you make in this conversation goes here."),
    );
    expect(prompt, contains("It is a folder inside the project workspace"));
    expect(prompt, isNot(contains("Your shell starts")));
    expect(prompt, isNot(contains(".entoli-tmp")));
    expect(prompt, isNot(contains("ENTOLI_CHAT_WORKSPACE")));
    expect(prompt, isNot(contains("A command's home directory")));
  });

  test("the work folders are named as writable, and only where there are "
      "any", () {
    String prompt(List<String> folders) => turnPrompt(
      workspace: "/w/chats/c",
      projectWorkspace: "/w",
      canRunCommands: true,
      projectHome: false,
      workFolders: folders,
      madeUsingEntoli: true,
    );
    final named = prompt(["/home/u/repo", "/srv/data"]);
    expect(named, contains("## Work folders"));
    expect(named, contains("- /home/u/repo\n- /srv/data"));
    expect(prompt(const []), isNot(contains("## Work folders")));
  });

  group("the project folder", () {
    String prompt({ProjectFolder? folder, bool commands = true}) => turnPrompt(
      workspace: "/w/chats/1234567890ab",
      projectWorkspace: "/w",
      canRunCommands: commands,
      projectHome: false,
      projectFolder: folder,
      madeUsingEntoli: true,
    );

    test("a repository is worked on in the chat's own worktree", () {
      final named = prompt(folder: const RepositoryFolder("/src/my app"));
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
      final named = prompt(folder: const PlainFolder("/src/notes"));
      expect(named, contains("in /src/notes"));
      expect(named, contains("in place"));
      expect(named, isNot(contains("worktree")));
    });

    test("is not named where unset or commands are off", () {
      expect(prompt(), isNot(contains("## Project folder")));
      expect(
        prompt(folder: const PlainFolder("/src/app"), commands: false),
        isNot(contains("## Project folder")),
      );
    });
  });

  group("the Entoli credit", () {
    const trailer =
        "Co-authored-by: Entoli <371178797+Entoli@users.noreply.github.com>";

    String prompt({required bool madeUsingEntoli}) => turnPrompt(
      workspace: "/w/chats/c",
      projectWorkspace: "/w",
      canRunCommands: true,
      projectHome: false,
      madeUsingEntoli: madeUsingEntoli,
    );

    test("asks for the trailer with Made using Entoli on", () {
      final on = prompt(madeUsingEntoli: true);
      expect(on, contains("## Credit"));
      expect(on, contains(trailer));
    });

    test("asks for nothing with it off", () {
      final off = prompt(madeUsingEntoli: false);
      expect(off, isNot(contains("## Credit")));
      expect(off, isNot(contains("Co-authored-by")));
    });
  });
}
