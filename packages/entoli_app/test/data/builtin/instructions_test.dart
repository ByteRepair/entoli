import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/memory/instructions.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project_folder.dart";

void main() {
  late Directory tmp;
  late String dataDir;
  late String projectWorkspace;
  late String chatWorkspace;
  late String global;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("instructions_test_");
    dataDir = p.join(tmp.path, "data");
    projectWorkspace = p.join(dataDir, "projects", "default", "workspace");
    chatWorkspace = p.join(projectWorkspace, "chats", "chat-1");
    Directory(chatWorkspace).createSync(recursive: true);
    global = p.join(dataDir, "AGENTS.md");
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void write(String rel, String content) {
    final file = File(p.join(projectWorkspace, rel));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  void writeGlobal(String content) {
    final file = File(global);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  Future<InstructionLoad> loadResult({
    bool imports = false,
    List<String> excludes = const [],
    ProjectFolder? projectFolder,
  }) => loadInstructions(
    const LocalFileSystem(),
    projectWorkspace: projectWorkspace,
    projectFolder: projectFolder,
    global: [global],
    imports: imports,
    excludes: excludes,
  );

  Future<List<InstructionFile>> load({
    bool imports = false,
    List<String> excludes = const [],
    ProjectFolder? projectFolder,
  }) async => (await loadResult(
    imports: imports,
    excludes: excludes,
    projectFolder: projectFolder,
  )).files;

  List<String> pathsOf(List<InstructionFile> files) => [
    for (final f in files) p.relative(f.path, from: dataDir),
  ];

  test("the project folder's AGENTS.md loads last, up front", () async {
    write("AGENTS.md", "project rules");
    final folder = p.join(tmp.path, "repo");
    Directory(folder).createSync();
    File(p.join(folder, "AGENTS.md")).writeAsStringSync("repo rules");

    final result = await loadInstructions(
      const LocalFileSystem(),
      projectWorkspace: projectWorkspace,
      projectFolder: PlainFolder(folder),
    );
    final files = result.files;
    expect([for (final f in files) f.content], ["project rules", "repo rules"]);
    expect(files.last.kind, InstructionKind.directory);
  });

  test("the global file loads first, before the project's", () async {
    writeGlobal("global rules");
    write("AGENTS.md", "project rules");

    final files = await load();

    expect(pathsOf(files), [
      "AGENTS.md",
      "projects/default/workspace/AGENTS.md",
    ]);
    expect(files.first.kind, InstructionKind.global);
    expect(files.last.kind, InstructionKind.project);
  });

  test(
    "linked files load after the global one, in order, before the project's",
    () async {
      writeGlobal("global rules");
      write("AGENTS.md", "project rules");
      final claude = File(p.join(tmp.path, "home", ".claude", "CLAUDE.md"))
        ..createSync(recursive: true)
        ..writeAsStringSync("claude rules");
      final other = File(p.join(tmp.path, "repo", "AGENTS.md"))
        ..createSync(recursive: true)
        ..writeAsStringSync("repo rules");

      final result = await loadInstructions(
        const LocalFileSystem(),
        projectWorkspace: projectWorkspace,
        global: [
          global,
          other.path,
          claude.path,
          global,
          p.join(tmp.path, "gone.md"),
        ],
      );
      final files = result.files;

      expect(
        [for (final f in files) f.content],
        ["global rules", "repo rules", "claude rules", "project rules"],
      );
      expect(
        files.take(3).map((f) => f.kind),
        everyElement(InstructionKind.global),
      );
    },
  );

  test("the user's files are counted apart from the app's note", () {
    const note = InstructionFile(
      path: "",
      kind: InstructionKind.bundled,
      content: "app note",
    );
    const mine = InstructionFile(
      path: "/a/AGENTS.md",
      kind: InstructionKind.global,
      content: "mine",
    );

    expect(userInstructionChars([note]), 0);
    expect(
      userInstructionChars([note, mine]),
      renderInstructions([note, mine]).length -
          renderInstructions([note]).length,
    );
  });

  // Only the workspace root's AGENTS.md loads: the chat's own and any
  // intermediate directory's wait for a read reaching them.
  test("a chat's own AGENTS.md is not loaded up front", () async {
    write("AGENTS.md", "project rules");
    write("chats/chat-1/AGENTS.md", "chat rules");
    write("chats/AGENTS.md", "shared chat rules");

    final files = await load();

    expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    expect(files.single.kind, InstructionKind.project);
  });

  test(
    "nothing above the project workspace is read, the global named aside",
    () async {
      write("AGENTS.md", "project rules");
      File(p.join(tmp.path, "AGENTS.md")).writeAsStringSync("outside rules");
      File(p.join(dataDir, "elsewhere", "AGENTS.md"))
        ..createSync(recursive: true)
        ..writeAsStringSync("a data dir file");

      final files = await load();

      expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    },
  );

  test("an empty file is skipped", () async {
    writeGlobal("   \n  ");
    write("AGENTS.md", "project rules");
    expect(pathsOf(await load()), ["projects/default/workspace/AGENTS.md"]);
  });

  test("a file over the cap is skipped and reported", () async {
    write("AGENTS.md", "x" * (maxInstructionBytes + 1));
    final result = await loadResult();
    expect(result.files, isEmpty);
    expect(result.notices, hasLength(1));
    expect(result.notices.single.outcome, InstructionOutcome.skippedTooLarge);
    expect(result.notices.single.path, contains("AGENTS.md"));
  });

  group("imports", () {
    test("an @path reference pulls the file in after its importer", () async {
      write("AGENTS.md", "see @./notes.md");
      write("notes.md", "the notes");

      final files = await load(imports: true);

      expect(pathsOf(files), [
        "projects/default/workspace/AGENTS.md",
        "projects/default/workspace/notes.md",
      ]);
      expect(files.last.kind, InstructionKind.imported);
      expect(files.last.depth, 1);
    });

    test("imports are off by default", () async {
      write("AGENTS.md", "see @./notes.md");
      write("notes.md", "the notes");

      final files = await load();

      expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    });

    test("a reference in the global file is left as text", () async {
      writeGlobal("see @./global-notes.md");
      write("AGENTS.md", "project rules");

      final files = await load(imports: true);

      expect(pathsOf(files), [
        "AGENTS.md",
        "projects/default/workspace/AGENTS.md",
      ]);
    });

    test("a reference outside the workspaces is refused", () async {
      write("AGENTS.md", "see @/etc/passwd");
      final files = await load(imports: true);
      expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    });

    test("a missing import is left as text, not an error", () async {
      write("AGENTS.md", "see @./nope.md");
      final files = await load(imports: true);
      expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    });

    test("a chain deeper than the cap stops expanding", () async {
      write("AGENTS.md", "see @./a.md");
      for (var i = 0; i < maxImportDepth + 2; i++) {
        write(
          "${String.fromCharCode(97 + i)}.md",
          "see @./${String.fromCharCode(98 + i)}.md",
        );
      }
      final files = await load(imports: true);
      // The cap is on depth, not count: a chain of depth 5 loads 6 files.
      expect(files.length, maxImportDepth + 1);
    });

    test("a cycle stops rather than looping", () async {
      write("AGENTS.md", "see @./a.md");
      write("a.md", "see @./b.md");
      write("b.md", "see @./a.md");
      final files = await load(imports: true);
      expect(pathsOf(files), [
        "projects/default/workspace/AGENTS.md",
        "projects/default/workspace/a.md",
        "projects/default/workspace/b.md",
      ]);
    });

    test("code blocks and comments are not read as references", () async {
      write("AGENTS.md", "```\n@./a.md\n```\n<!-- @./b.md -->\nsee @./c.md");
      write("c.md", "c");
      final files = await load(imports: true);
      expect(pathsOf(files), [
        "projects/default/workspace/AGENTS.md",
        "projects/default/workspace/c.md",
      ]);
    });
  });

  group("budget", () {
    test(
      "a large root is truncated, never the small files around it",
      () async {
        writeGlobal("global rules");
        write("AGENTS.md", "workspace rules");
        final folder = p.join(tmp.path, "repo");
        Directory(folder).createSync();
        File(p.join(folder, "AGENTS.md")).writeAsStringSync(
          "${List.filled(9000, "line of repo rules").join("\n")}\n",
        );

        final result = await loadResult(projectFolder: PlainFolder(folder));
        final loaded = result.files;

        expect(pathsOf(loaded), [
          "AGENTS.md",
          "projects/default/workspace/AGENTS.md",
          p.relative(p.join(folder, "AGENTS.md"), from: dataDir),
        ]);
        expect(loaded[0].content, "global rules");
        expect(loaded[1].content, "workspace rules");
        final truncated = loaded.last.content;
        expect(truncated, isNot(isEmpty));
        final smallChars = "global rules".length + "workspace rules".length;
        expect(
          truncated.length,
          lessThanOrEqualTo(instructionBudgetChars - smallChars),
        );
        expect(truncated.endsWith("\n"), isTrue);
        expect(result.notices, hasLength(1));
        final notice = result.notices.single;
        expect(notice.outcome, InstructionOutcome.truncated);
        expect(notice.continueAtLine, isNotNull);
        expect(notice.continueAtLine, greaterThan(1));
        expect(notice.includedChars, truncated.length);
        expect(notice.totalChars, greaterThan(instructionBudgetChars));

        final prompt = renderInstructions(loaded, notices: result.notices);
        expect(prompt, contains("Only the start of this file is shown"));
        expect(prompt, contains("offset=${notice.continueAtLine}"));
        expect(prompt, contains("workspace rules"));
      },
    );

    test("an import is trimmed before the project's root", () async {
      write("AGENTS.md", "${"p" * 100}\nsee @./a.md");
      write("a.md", "${List.filled(25000, "a").join("\n")}\n");

      final result = await loadResult(imports: true);
      final files = result.files;

      expect(pathsOf(files), [
        "projects/default/workspace/AGENTS.md",
        "projects/default/workspace/a.md",
      ]);
      expect(files.first.content, contains("p" * 100));
      expect(result.notices.single.path, endsWith("a.md"));
      expect(result.notices.single.outcome, InstructionOutcome.truncated);
    });

    test("a file that does not fit at all is skipped with a notice", () async {
      write("AGENTS.md", "${"p" * 100}\nsee @./a.md\nsee @./b.md");
      write("a.md", "${List.filled(25000, "a").join("\n")}\n");
      write("b.md", "${List.filled(25000, "b").join("\n")}\n");

      final result = await loadResult(imports: true);

      expect(
        result.notices.map((notice) => notice.outcome),
        contains(InstructionOutcome.skippedOverBudget),
      );
      expect(
        renderInstructions(result.files, notices: result.notices),
        contains("not included"),
      );
    });

    test("the global file is trimmed before the project's", () async {
      writeGlobal("g" * 30000);
      write("AGENTS.md", "p" * 30000);

      final files = await load();

      expect(pathsOf(files), [
        "AGENTS.md",
        "projects/default/workspace/AGENTS.md",
      ]);
      expect(files.last.content, "p" * 30000);
      expect(files.first.content.length, lessThan(30000));
      expect(files.first.content, startsWith("g"));
    });
  });

  group("render", () {
    test("renders the header and each file with its kind", () {
      final text = renderInstructions([
        const InstructionFile(
          path: "/data/AGENTS.md",
          kind: InstructionKind.global,
          content: "global rules",
        ),
        const InstructionFile(
          path: "/ws/AGENTS.md",
          kind: InstructionKind.project,
          content: "project rules",
        ),
        const InstructionFile(
          path: "anonymous",
          kind: InstructionKind.bundled,
          content: "this is an anonymous chat",
        ),
      ]);
      expect(text, contains("Workspace instructions are shown below."));
      expect(
        text,
        contains(
          "Contents of /data/AGENTS.md "
          "(the user's global instructions, for every project):",
        ),
      );
      expect(
        text,
        contains("Contents of /ws/AGENTS.md (project workspace instructions):"),
      );
      expect(
        text,
        contains(
          "From the app, about this kind of chat:\n\n"
          "this is an anonymous chat",
        ),
      );
      expect(text, isNot(contains("Contents of anonymous")));
      expect(text, isNot(contains("IMPORTANT")));
      expect(text, contains("global rules"));
      expect(text, contains("project rules"));
      expect(text, contains("this is an anonymous chat"));

      // Nothing to render: nothing.
      expect(renderInstructions(const []), isEmpty);
    });

    test("a notice's note counts as user instruction text", () {
      const file = InstructionFile(
        path: "/ws/AGENTS.md",
        kind: InstructionKind.project,
        content: "project rules",
      );
      const notice = InstructionNotice(
        path: "/ws/AGENTS.md",
        kind: InstructionKind.project,
        outcome: InstructionOutcome.truncated,
        totalChars: 101,
        includedChars: 13,
        continueAtLine: 2,
      );
      final plain = renderInstructions([file]);
      final withNotice = renderInstructions([file], notices: [notice]);
      expect(withNotice, contains("offset=2"));
      expect(
        userInstructionChars([file], notices: [notice]) -
            userInstructionChars([file]),
        withNotice.length - plain.length,
      );
    });
  });

  group("excludes", () {
    test("** spans directories, * and ? do not", () {
      final path = "/data/projects/work/workspace/vendor/lib/AGENTS.md";
      expect(isExcludedPath(path, ["**/vendor/**"]), isTrue);
      expect(isExcludedPath(path, ["**/vendor"]), isFalse);
      expect(
        isExcludedPath(path, ["/data/projects/*/workspace/AGENTS.md"]),
        isFalse,
      );
      expect(
        isExcludedPath("/data/projects/work/workspace/AGENTS.md", [
          "/data/projects/*/workspace/AGENTS.md",
        ]),
        isTrue,
      );
      expect(isExcludedPath(path, ["/data/projects/*/AGENTS.md"]), isFalse);
      expect(
        isExcludedPath(path, [
          "/data/projects/wor?/workspace/vendor/lib/AGENTS.md",
        ]),
        isTrue,
      );
      expect(isExcludedPath(path, const []), isFalse);
      expect(isExcludedPath(path, ["", "  "]), isFalse);
    });

    test("a pattern without a slash names a file name, anywhere", () {
      expect(isExcludedPath("/a/b/AGENTS.md", ["AGENTS.md"]), isTrue);
      expect(isExcludedPath("/a/b/notes.md", ["AGENTS.md"]), isFalse);
      expect(isExcludedPath("/a/b/AGENTS.md", ["*.md"]), isTrue);
    });

    test("a project file the pattern names is not loaded", () async {
      write("AGENTS.md", "project rules");
      final files = await load(excludes: ["$projectWorkspace/AGENTS.md"]);
      expect(files, isEmpty);
    });

    test("a global file the pattern names is not loaded", () async {
      writeGlobal("global rules");
      write("AGENTS.md", "project rules");
      final files = await load(excludes: [global]);
      expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    });

    test("an import the pattern names is not expanded", () async {
      write("AGENTS.md", "see @./notes.md");
      write("notes.md", "the notes");
      final files = await load(imports: true, excludes: ["**/notes.md"]);
      expect(pathsOf(files), ["projects/default/workspace/AGENTS.md"]);
    });

    test(
      "a nested file the pattern names is not pulled in by a read",
      () async {
        write("chats/chat-1/sub/AGENTS.md", "sub rules");
        final found = await findNestedInstructions(
          const LocalFileSystem(),
          p.join(chatWorkspace, "sub", "notes.txt"),
          alreadyLoaded: LoadedInstructions(),
          excludes: ["**/sub/AGENTS.md"],
        );
        expect(found, isEmpty);
      },
    );
  });

  group("nested", () {
    test("finds the nearest AGENTS.md above a read file", () async {
      write("chats/chat-1/sub/AGENTS.md", "sub rules");
      final found = await findNestedInstructions(
        const LocalFileSystem(),
        p.join(chatWorkspace, "sub", "notes.txt"),
        alreadyLoaded: LoadedInstructions(),
      );
      expect(found.single.path, p.join(chatWorkspace, "sub", "AGENTS.md"));
    });

    test("a nested file above the project root's own loads too", () async {
      write("AGENTS.md", "project rules");
      write("chats/chat-1/sub/AGENTS.md", "sub rules");
      final found = await findNestedInstructions(
        const LocalFileSystem(),
        p.join(chatWorkspace, "sub", "notes.txt"),
        alreadyLoaded: LoadedInstructions([
          InstructionFile(
            path: p.join(projectWorkspace, "AGENTS.md"),
            kind: InstructionKind.project,
            content: "project rules",
          ),
        ]),
      );
      expect(found.single.path, p.join(chatWorkspace, "sub", "AGENTS.md"));
    });

    test("skips files already loaded", () async {
      write("chats/chat-1/sub/AGENTS.md", "sub rules");
      final found = await findNestedInstructions(
        const LocalFileSystem(),
        p.join(chatWorkspace, "sub", "notes.txt"),
        alreadyLoaded: LoadedInstructions([
          InstructionFile(
            path: p.join(chatWorkspace, "sub", "AGENTS.md"),
            kind: InstructionKind.directory,
            content: "other rules",
          ),
        ]),
      );
      expect(found, isEmpty);
    });

    test("skips the same text under another path, as a worktree's copy of "
        "its checkout's", () async {
      final checkout = InstructionFile(
        path: p.join(tmp.path, "repo", "AGENTS.md"),
        kind: InstructionKind.directory,
        content: "repo rules",
      );
      final worktree = p.join(chatWorkspace, "worktree");
      Directory(worktree).createSync();
      File(p.join(worktree, ".git")).writeAsStringSync("gitdir: elsewhere\n");
      final copy = File(p.join(worktree, "AGENTS.md"))
        ..writeAsStringSync("repo rules");
      Future<List<InstructionFile>> found() => findNestedInstructions(
        const LocalFileSystem(),
        p.join(worktree, "notes.txt"),
        alreadyLoaded: LoadedInstructions([checkout]),
      );

      expect(await found(), isEmpty);
      copy.writeAsStringSync("this branch's rules");
      expect((await found()).single.path, copy.path);
    });

    test("stops at the repository the file is in", () async {
      File(p.join(tmp.path, "AGENTS.md")).writeAsStringSync("above rules");
      final repo = p.join(tmp.path, "repo");
      Directory(p.join(repo, ".git")).createSync(recursive: true);
      Directory(p.join(repo, "src")).createSync(recursive: true);
      File(p.join(repo, "AGENTS.md")).writeAsStringSync("repo rules");
      File(p.join(repo, "src", "AGENTS.md")).writeAsStringSync("src rules");
      final found = await findNestedInstructions(
        const LocalFileSystem(),
        p.join(repo, "src", "notes.txt"),
        alreadyLoaded: LoadedInstructions(),
      );
      expect(found.map((f) => f.path), [
        p.join(repo, "src", "AGENTS.md"),
        p.join(repo, "AGENTS.md"),
      ]);
    });

    test("a worktree's .git file is a repository's root too", () async {
      File(p.join(tmp.path, "AGENTS.md")).writeAsStringSync("above rules");
      final repo = p.join(tmp.path, "tree");
      Directory(repo).createSync(recursive: true);
      File(p.join(repo, ".git")).writeAsStringSync("gitdir: elsewhere\n");
      File(p.join(repo, "AGENTS.md")).writeAsStringSync("tree rules");
      final found = await findNestedInstructions(
        const LocalFileSystem(),
        p.join(repo, "notes.txt"),
        alreadyLoaded: LoadedInstructions(),
      );
      expect(found.single.path, p.join(repo, "AGENTS.md"));
    });

    test("walks past the project workspace's root", () async {
      File(p.join(tmp.path, "AGENTS.md")).writeAsStringSync("above rules");
      write("chats/chat-1/sub/AGENTS.md", "sub rules");
      final found = await findNestedInstructions(
        const LocalFileSystem(),
        p.join(chatWorkspace, "sub", "notes.txt"),
        alreadyLoaded: LoadedInstructions(),
      );
      expect(found.map((f) => f.path), [
        p.join(chatWorkspace, "sub", "AGENTS.md"),
        p.join(tmp.path, "AGENTS.md"),
      ]);
    });
  });
}
