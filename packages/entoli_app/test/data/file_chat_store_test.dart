import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:archive/archive.dart";
import "package:file/file.dart" as files;
import "package:file/local.dart";
import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_app/core/platform/host.dart" show deleteTree;
import "package:entoli_shell/file_modes.dart";
import "package:entoli_core/model/read_only_dirs.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";

import "../harness.dart";

void main() {
  late AppConfig config;
  late FileChatStore store;

  setUp(() {
    config = tempConfig();
    store = FileChatStore(config, AppData(config));
  });

  List<String> logLines(String id) =>
      const LineSplitter().convert(File(config.convFile(id)).readAsStringSync())
        ..removeWhere((line) => line.isEmpty);

  Message userMessage(String id, String text) => Message(
    id: id,
    role: MessageRole.user,
    createdAt: DateTime.utc(2026, 1, 1),
    parts: [MessagePart.text(text: text)],
  );

  test("save writes state.json and a log of records", () async {
    await writeChatTo(
      store,
      Chat(state: makeState("c1"), messages: [userMessage("m1", "hello")]),
    );

    expect(File(config.stateFile("c1")).existsSync(), isTrue);
    expect(File(config.convFile("c1")).existsSync(), isTrue);
    expect(Directory(config.resourcesDir("c1")).existsSync(), isTrue);
    expect(Directory(config.workspaceDir("c1")).existsSync(), isTrue);

    final stateJson =
        jsonDecode(File(config.stateFile("c1")).readAsStringSync())
            as Map<String, dynamic>;
    expect(stateJson["id"], "c1");
    expect(stateJson["title"], "Test chat c1");

    // One line per record: the message, then the part it holds.
    final lines = logLines(
      "c1",
    ).map((line) => jsonDecode(line) as Map<String, dynamic>).toList();
    expect(lines, hasLength(2));
    expect(lines[0]["runtimeType"], "message");
    expect(lines[0]["role"], "user");
    expect(lines[1]["runtimeType"], "part");
    expect(lines[1]["index"], 0);

    final loaded = await store.load("c1");
    expect(loaded.state.id, "c1");
    expect(loaded.state.title, "Test chat c1");
    expect(loaded.messages.single.role, MessageRole.user);
    expect((loaded.messages.single.parts.first as TextPart).text, "hello");
  });

  test("changes made to a chat at once all land", () async {
    await store.saveState(makeState("c1"));

    await Future.wait([
      store.updateState("c1", (saved) => saved?.copyWith(title: "Renamed")),
      store.updateState("c1", (saved) => saved?.copyWith(pinned: true)),
      store.moveChat("c1", "work"),
      store.updateState("c1", (saved) => saved?.copyWith(imported: true)),
    ]);

    final state = (await store.loadState("c1"))!;
    expect(state.title, "Renamed");
    expect(state.pinned, isTrue);
    expect(state.imported, isTrue);
    expect(state.project, "work");
    expect(Directory(config.chatDir("c1")).existsSync(), isFalse);
  });

  test("a change behind a chat's delete does not bring it back", () async {
    await store.saveState(makeState("c1"));

    await Future.wait([
      store.delete("c1"),
      store.updateState("c1", (saved) => saved?.copyWith(title: "Renamed")),
    ]);

    expect(await store.list(), isEmpty);
    expect(Directory(config.chatDir("c1")).existsSync(), isFalse);
  });

  test("append adds to the log without rewriting what is there", () async {
    await writeChatTo(
      store,
      Chat(state: makeState("c1"), messages: [userMessage("m1", "hello")]),
    );
    final before = logLines("c1");

    await store.append("c1", [
      ChatRecord.message(
        id: "m2",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      const ChatRecord.part(
        messageId: "m2",
        index: 0,
        part: MessagePart.text(text: "hi"),
      ),
    ]);

    expect(logLines("c1").take(before.length), before);
    expect(logLines("c1"), hasLength(before.length + 2));

    final loaded = await store.load("c1");
    expect(loaded.messages, hasLength(2));
    expect((loaded.messages[1].parts.single as TextPart).text, "hi");
  });

  test(
    "a line left half-written by a kill is dropped, and the rest stands",
    () async {
      await writeChatTo(
        store,
        Chat(state: makeState("c1"), messages: [userMessage("m1", "hello")]),
      );
      File(config.convFile("c1")).writeAsStringSync(
        '{"runtimeType":"message","id":"m2","role":"assis',
        mode: FileMode.append,
      );

      final loaded = await store.load("c1");
      expect(loaded.messages, hasLength(1));
      expect((loaded.messages.single.parts.single as TextPart).text, "hello");
    },
  );

  test("list returns summaries sorted by updatedAt desc", () async {
    final older = ChatState(
      id: "older",
      title: "Older",
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    final newer = ChatState(
      id: "newer",
      title: "Newer",
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 6, 1),
    );
    await store.saveState(older);
    await store.saveState(newer);

    final summaries = await store.list();
    expect(summaries.length, 2);
    expect(summaries.first.id, "newer");
    expect(summaries.last.id, "older");
  });

  test("list reads every chat, and orders equal dates by id", () async {
    final ids = [for (var i = 40; i > 0; i--) "c$i"];
    for (final id in ids) {
      await store.saveState(makeState(id, project: id == "c7" ? "work" : null));
    }

    expect((await store.list()).map((c) => c.id), ids.toList()..sort());
  });

  test(
    "list reads a project with no chats directory as empty, in memory too",
    () async {
      final memoryConfig = AppConfig.forDirectory(MemoryFileSystem(), "/data");
      final memory = FileChatStore(memoryConfig, AppData(memoryConfig));
      expect(await memory.list(), isEmpty);
    },
  );

  test("list reads only the dirs that carry a state.json", () async {
    expect(await store.list(), isEmpty);

    Directory(p.join(config.chatsDir(), "junk")).createSync();
    await store.saveState(makeState("real"));

    final summaries = await store.list();
    expect(summaries.length, 1);
    expect(summaries.first.id, "real");
  });

  test(
    "delete removes the chat directory and the workspace it ran in",
    () async {
      await store.saveState(makeState("c3"));
      expect(Directory(config.chatDir("c3")).existsSync(), isTrue);

      await store.delete("c3");
      expect(Directory(config.chatDir("c3")).existsSync(), isFalse);
      expect(Directory(config.workspaceDir("c3")).existsSync(), isFalse);
    },
  );

  test("saveResource sanitizes unsafe filename characters", () async {
    await store.saveState(makeState("c5"));

    final resource = await store.saveResource(
      "c5",
      "../bad name.txt",
      Uint8List(0),
    );
    expect(resource, contains("bad_name.txt"));
    expect(resource, isNot(contains("..")));
  });

  test("saveResource gives each attachment its own name", () async {
    await store.saveState(makeState("c5b"));

    final first = await store.saveResource(
      "c5b",
      "shot.png",
      Uint8List.fromList([1]),
    );
    final second = await store.saveResource(
      "c5b",
      "shot.png",
      Uint8List.fromList([2]),
    );

    expect(first, isNot(second));
    expect(await store.readResource("c5b", first), [1]);
    expect(await store.readResource("c5b", second), [2]);
  });

  group("resources", () {
    test(
      "are read-only between the store's own writes, and go with the chat",
      () async {
        final locked = FileChatStore(
          config,
          AppData(config),
          deleteTree: deleteTree,
          readOnlyDirs: ReadOnlyDirs(setTreeWritable),
        );
        await writeChatTo(
          locked,
          Chat(state: makeState("r1"), messages: const []),
        );
        final first = await locked.saveResource(
          "r1",
          "a.pdf",
          Uint8List.fromList([1]),
        );
        final second = await locked.saveResource(
          "r1",
          "b.png",
          Uint8List.fromList([2]),
        );
        final dir = config.resourcesDir("r1");

        expect(
          () => File(p.join(dir, first)).writeAsBytesSync([9]),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          () => File(p.join(dir, "planted")).writeAsStringSync("x"),
          throwsA(isA<FileSystemException>()),
        );
        await locked.deleteResource("r1", second);
        expect(await locked.readResource("r1", second), isNull);
        expect(await locked.readResource("r1", first), [1]);

        await locked.delete("r1");
        expect(Directory(config.chatDir("r1")).existsSync(), isFalse);
      },
      skip: Platform.isWindows ? "modes are POSIX" : null,
    );
  });

  group("projects", () {
    test("a chat in one is written under it, not at the top level", () async {
      await store.saveState(makeState("p1", project: "work"));

      expect(
        File(config.stateFile("p1", project: "work")).existsSync(),
        isTrue,
      );
      expect(
        Directory(config.workspaceDir("p1", project: "work")).existsSync(),
        isTrue,
      );
      expect(File(config.stateFile("p1")).existsSync(), isFalse);
    });

    test("creating one lays down its chats and its shared workspace", () async {
      await store.createProject("work");

      expect(Directory(config.chatsDir(project: "work")).existsSync(), isTrue);
      expect(
        Directory(config.projectWorkspaceDir(project: "work")).existsSync(),
        isTrue,
      );
      expect(await store.listProjects(), ["work"]);
    });

    test(
      "list returns every project's chats, each saying which it is in",
      () async {
        await store.saveState(makeState("here"));
        await store.saveState(makeState("there", project: "work"));

        final all = await store.list();
        expect(all.map((c) => c.id), containsAll(["here", "there"]));
        expect(all.firstWhere((c) => c.id == "here").project, isNull);
        expect(all.firstWhere((c) => c.id == "there").project, "work");
      },
    );

    // A chat is addressed by its id alone, so a store that has not listed must
    // still find one outside the default project.
    test(
      "a chat in one is found by id by a store that has never listed",
      () async {
        await store.saveState(makeState("p2", project: "work"));

        final fresh = FileChatStore(config, AppData(config));
        expect((await fresh.load("p2")).state.project, "work");
        expect(await fresh.projectOf("p2"), "work");
      },
    );

    test("deleting one takes its chats and its workspace with it", () async {
      await store.saveState(makeState("p3", project: "work"));

      await store.deleteProject("work");

      expect(
        Directory(config.projectDir(project: "work")).existsSync(),
        isFalse,
      );
      expect(await store.list(), isEmpty);
      expect(await store.listProjects(), isEmpty);
    });

    test("one made again under the name starts with no settings", () async {
      await store.createProject("work");
      final settings = settingsIn(config);
      await settings.putAll({
        SettingKeys.omada: true,
      }, SettingAddress.project(SettingsOrigin.here, project: "work"));
      expect(
        settings.projectAt(SettingsOrigin.here, project: "work").omada,
        isTrue,
      );

      await store.deleteProject("work");
      await store.createProject("work");

      expect(
        settings.projectAt(SettingsOrigin.here, project: "work").omada,
        isFalse,
      );
    });

    test("a change to a chat does not outlive its project", () async {
      await store.saveState(makeState("p3", project: "work"));

      await Future.wait([
        store.updateState("p3", (saved) => saved?.copyWith(title: "Renamed")),
        store.deleteProject("work"),
        store.updateState("p3", (saved) => saved?.copyWith(pinned: true)),
      ]);

      expect(
        Directory(config.projectDir(project: "work")).existsSync(),
        isFalse,
      );
      expect(await store.list(), isEmpty);
    });

    test("deleting one leaves a chat of the same id elsewhere", () async {
      await store.saveState(makeState("p3", project: "work"));
      final other = FileChatStore(config, AppData(config));
      await config.ensureChatDirs("p3", project: "home");
      File(config.stateFile("p3", project: "home")).writeAsStringSync(
        jsonEncode(makeState("p3", project: "home").toJson()),
      );

      await other.deleteProject("work");

      expect((await other.loadState("p3"))?.project, "home");
    });

    test("deleting one gets past its read-only skills", () async {
      await store.createProject("work");
      final skill = Directory(
        p.join(config.projectDir(project: "work"), "skills", "s"),
      )..createSync(recursive: true);
      File(p.join(skill.path, "SKILL.md")).writeAsStringSync("x");
      await setTreeWritable([p.dirname(skill.path)], writable: false);

      await FileChatStore(
        config,
        AppData(config),
        deleteTree: deleteTree,
      ).deleteProject("work");

      expect(
        Directory(config.projectDir(project: "work")).existsSync(),
        isFalse,
      );
    });

    test("moving a chat takes its files and its own workspace", () async {
      await writeChatTo(
        store,
        Chat(
          state: makeState("p4"),
          messages: [
            Message(
              id: "m1",
              role: MessageRole.user,
              createdAt: DateTime.utc(2026, 1, 1),
              parts: [const MessagePart.text(text: "hi")],
            ),
          ],
        ),
      );
      final resource = await store.saveResource(
        "p4",
        "note.txt",
        Uint8List.fromList([7]),
      );

      await store.moveChat("p4", "work");

      expect(Directory(config.chatDir("p4")).existsSync(), isFalse);
      expect(
        Directory(config.workspaceDir("p4", project: "work")).existsSync(),
        isTrue,
      );
      final moved = await store.load("p4");
      expect(moved.state.project, "work");
      expect(moved.messages, hasLength(1));
      expect(await store.readResource("p4", resource), [7]);
    });

    test("what was in the chat's workspace moves with it", () async {
      await store.saveState(makeState("p7"));
      File("${config.workspaceDir("p7")}/note.txt").writeAsStringSync("mine");

      await store.moveChat("p7", "work");

      expect(
        File(
          "${config.workspaceDir("p7", project: "work")}/note.txt",
        ).readAsStringSync(),
        "mine",
      );
      expect(Directory(config.workspaceDir("p7")).existsSync(), isFalse);
    });

    test("a chat being moved is listed all the while", () async {
      await store.saveState(makeState("p8"));
      final move = store.moveChat("p8", "work");
      final listed = await store.list();
      await move;
      expect(listed.where((c) => c.id == "p8"), hasLength(1));
    });

    test(
      "a chat moved between being seen and read is listed where it went",
      () async {
        final fs = _BeforeRead(config.stateFile("p9"));
        final moved = AppConfig.forDirectory(fs, config.dataDir);
        final moving = FileChatStore(moved, AppData(moved));
        await moving.saveState(makeState("p9"));
        fs.before = () => moving.moveChat("p9", "work");

        expect((await moving.list()).single.project, "work");
      },
    );

    test(
      "a project deleted while it is listed takes its chats along",
      () async {
        final fs = _BeforeRead(config.chatsDir(project: "work"));
        final deleted = AppConfig.forDirectory(fs, config.dataDir);
        final deleting = FileChatStore(deleted, AppData(deleted));
        await deleting.saveState(makeState("p10", project: "work"));
        await deleting.saveState(makeState("p11"));
        fs.before = () => deleting.deleteProject("work");

        expect((await deleting.list()).map((c) => c.id), ["p11"]);
      },
    );

    // The UI can hold a copy from before the move; saving it must not write the
    // chat back where it was.
    test("saving a stale copy does not put the chat back", () async {
      await store.saveState(makeState("p6"));
      await store.moveChat("p6", "work");

      await store.saveState(makeState("p6"));

      expect(Directory(config.chatDir("p6")).existsSync(), isFalse);
      expect((await store.load("p6")).state.project, "work");
    });

    // Deleting a project deletes a directory, so a name that climbs out of
    // `projects/` is refused by `AppConfig.projectDir`, which every project
    // path goes through.
    test("a name that is not one directory under projects/ is refused", () {
      expect(() => store.createProject("../elsewhere"), throwsArgumentError);
      expect(() => store.deleteProject(".."), throwsArgumentError);
      expect(() => store.moveChat("p8", "a/b"), throwsArgumentError);
    });

    test("a stray directory under projects/ is not offered as one", () async {
      Directory(p.join(config.projectsDir, ".git")).createSync(recursive: true);
      await store.createProject("work");

      expect(await store.listProjects(), ["work"]);
      expect(await store.list(), isEmpty);
    });

    // The directory a chat is in is what it is in, whatever the file says.
    test("a chat moved by hand is listed under where it ended up", () async {
      await store.saveState(makeState("p7"));
      await config.ensureProjectDirs(project: "work");
      Directory(
        config.chatDir("p7"),
      ).renameSync(config.chatDir("p7", project: "work"));

      final fresh = FileChatStore(config, AppData(config));
      expect((await fresh.list()).single.project, "work");
    });
  });

  test("round-trips tool call and tool result parts", () async {
    final state = makeState("c6");
    final messages = [
      Message(
        id: "m1",
        role: MessageRole.assistant,
        createdAt: DateTime.utc(2026, 1, 1),
        parts: [
          MessagePart.toolCall(
            toolCall: const ToolCall(
              id: "tc1",
              name: "bash",
              argumentsText: "ls -la",
            ),
          ),
        ],
      ),
      Message(
        id: "m2",
        role: MessageRole.tool,
        createdAt: DateTime.utc(2026, 1, 1, 0, 0, 1),
        parts: [
          MessagePart.toolResult(
            result: const ToolResult(
              callId: "tc1",
              returnCode: 0,
              output: "total 0",
            ),
          ),
        ],
      ),
    ];
    await writeChatTo(store, Chat(state: state, messages: messages));
    final loaded = await store.load("c6");
    expect(loaded.messages[0].parts.first, isA<ToolCallPart>());
    expect(
      (loaded.messages[0].parts.first as ToolCallPart).toolCall.name,
      "bash",
    );
    expect(loaded.messages[1].parts.first, isA<ToolResultPart>());
    expect(
      (loaded.messages[1].parts.first as ToolResultPart).result.output,
      "total 0",
    );
  });

  group("artifacts", () {
    test("createArtifact copies a workspace dir and returns an id", () async {
      await store.saveState(makeState("a1"));
      final ws = config.workspaceDir("a1");
      final src = p.join(ws, "report");
      await Directory(src).create(recursive: true);
      await File(p.join(src, "index.html")).writeAsString("<h1>hi</h1>");
      await Directory(p.join(src, "css")).create();
      await File(
        p.join(src, "css", "style.css"),
      ).writeAsString("body{color:red}");

      final id = await store.createArtifact("a1", src, "index.html");
      expect(id, isNotEmpty);
      final dir = Directory(config.artifactDir("a1", id));
      expect(dir.existsSync(), isTrue);
      // The published copy is the authored file; the server injects the base
      // stylesheet when serving it.
      final entry = File(p.join(dir.path, "index.html")).readAsStringSync();
      expect(entry, contains("<h1>hi</h1>"));
      expect(entry, isNot(contains("entoli-base-css")));
      expect(
        File(p.join(dir.path, "css", "style.css")).readAsStringSync(),
        "body{color:red}",
      );
      expect(File(p.join(src, "index.html")).readAsStringSync(), "<h1>hi</h1>");
    });

    test("createArtifact leaves a link out, and what it leads to", () async {
      await store.saveState(makeState("a1"));
      final src = p.join(config.workspaceDir("a1"), "report");
      await Directory(src).create(recursive: true);
      await File(p.join(src, "index.html")).writeAsString("<h1>hi</h1>");
      final outside = tempDir().path;
      File(p.join(outside, "id_ed25519")).writeAsStringSync("secret");
      Link(p.join(src, "keys")).createSync(outside);
      Link(p.join(src, "up")).createSync(src);

      final id = await store.createArtifact("a1", src, "index.html");

      final dir = config.artifactDir("a1", id);
      expect(Directory(dir).listSync().map((e) => p.basename(e.path)), [
        "index.html",
      ]);
    });

    test("createArtifact accepts a single file (copies parent dir)", () async {
      await store.saveState(makeState("a1"));
      final ws = config.workspaceDir("a1");
      await Directory(p.join(ws, "page")).create();
      final filePath = p.join(ws, "page", "index.html");
      await File(filePath).writeAsString("<p>page</p>");

      final id = await store.createArtifact("a1", filePath, "index.html");
      final dir = Directory(config.artifactDir("a1", id));
      expect(
        File(p.join(dir.path, "index.html")).readAsStringSync(),
        contains("<p>page</p>"),
      );
    });

    test("updateArtifact replaces the contents", () async {
      await store.saveState(makeState("a1"));
      final ws = config.workspaceDir("a1");
      final src1 = p.join(ws, "v1");
      await Directory(src1).create(recursive: true);
      await File(p.join(src1, "index.html")).writeAsString("v1");
      await File(p.join(src1, "old.txt")).writeAsString("old");

      final id = await store.createArtifact("a1", src1, "index.html");
      final dir = Directory(config.artifactDir("a1", id));
      expect(File(p.join(dir.path, "old.txt")).existsSync(), isTrue);

      final src2 = p.join(ws, "v2");
      await Directory(src2).create(recursive: true);
      await File(p.join(src2, "index.html")).writeAsString("v2");
      await File(p.join(src2, "new.txt")).writeAsString("new");

      await store.updateArtifact("a1", id, src2, "index.html");
      expect(
        File(p.join(dir.path, "index.html")).readAsStringSync(),
        contains("v2"),
      );
      expect(
        File(p.join(dir.path, "index.html")).readAsStringSync(),
        isNot(contains("entoli-base-css")),
      );
      expect(File(p.join(dir.path, "new.txt")).readAsStringSync(), "new");
      expect(File(p.join(dir.path, "old.txt")).existsSync(), isFalse);
    });

    test(
      "createArtifact and updateArtifact bump the artifact revision",
      () async {
        final revisions = ArtifactRevisions();
        final store = FileChatStore(
          config,
          AppData(config),
          revisions: revisions,
        );
        await store.saveState(makeState("a1"));
        final src = p.join(config.workspaceDir("a1"), "report");
        await Directory(src).create(recursive: true);
        await File(p.join(src, "index.html")).writeAsString("<p>v1</p>");

        final id = await store.createArtifact("a1", src, "index.html");
        final key = ArtifactRevisions.key(chatId: "a1", artifactId: id);
        expect(revisions.versionOf(key), 1);

        await store.updateArtifact("a1", id, src, "index.html");
        expect(revisions.versionOf(key), 2);
      },
    );

    test(
      "readArtifactZip carries the files named from the artifact root",
      () async {
        await store.saveState(makeState("a1"));
        final ws = config.workspaceDir("a1");
        final src = p.join(ws, "report");
        await Directory(src).create(recursive: true);
        final png = Uint8List.fromList([1, 2, 3, 4]);
        await Directory(p.join(src, "assets")).create();
        await File(p.join(src, "assets", "logo.png")).writeAsBytes(png);
        await File(p.join(src, "index.html")).writeAsString("<p>");

        final id = await store.createArtifact("a1", src, "index.html");
        final zip = await store.readArtifactZip("a1", id);
        expect(zip, isNotNull);

        final decoded = ZipDecoder().decodeBytes(zip!);
        final names = [for (final member in decoded) member.name]..sort();
        expect(names, ["assets/", "assets/logo.png", "index.html"]);
        final entry = decoded.findFile("index.html")!.readBytes();
        expect(utf8.decode(entry ?? Uint8List(0)), contains("<p>"));
        expect(decoded.findFile("assets/logo.png")!.readBytes(), png);
      },
    );

    test("readArtifactZip answers null where there is no artifact", () async {
      await store.saveState(makeState("a1"));
      expect(await store.readArtifactZip("a1", "nope"), isNull);
    });
  });
}

/// The disk, but the next read of [watched] runs [before] first: the moment
/// between the store seeing it and reading it.
class _BeforeRead extends files.ForwardingFileSystem {
  _BeforeRead(this.watched) : super(const LocalFileSystem());

  final String watched;
  Future<void> Function()? before;

  @override
  files.File file(dynamic path) {
    final found = delegate.file(path);
    return found.path == watched ? _HookedFile(this, found) : found;
  }

  @override
  files.Directory directory(dynamic path) {
    final found = delegate.directory(path);
    return found.path == watched ? _HookedDirectory(this, found) : found;
  }

  /// Taken once, so what [before] reads itself is the disk's.
  Future<void> run() async {
    final hook = before;
    before = null;
    await hook?.call();
  }
}

class _HookedFile extends files.ForwardingFileSystemEntity<files.File, File>
    with files.ForwardingFile, _Rewraps {
  _HookedFile(this.fileSystem, this.delegate);

  @override
  final _BeforeRead fileSystem;

  @override
  final File delegate;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async {
    await fileSystem.run();
    return delegate.readAsString(encoding: encoding);
  }
}

class _HookedDirectory
    extends files.ForwardingFileSystemEntity<files.Directory, Directory>
    with files.ForwardingDirectory<files.Directory>, _Rewraps {
  _HookedDirectory(this.fileSystem, this.delegate);

  @override
  final _BeforeRead fileSystem;

  @override
  final Directory delegate;

  @override
  Stream<files.FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    await fileSystem.run();
    yield* super.list(recursive: recursive, followLinks: followLinks);
  }

  @override
  files.Directory childDirectory(String basename) =>
      fileSystem.directory(p.join(path, basename));

  @override
  files.File childFile(String basename) =>
      fileSystem.file(p.join(path, basename));

  @override
  files.Link childLink(String basename) =>
      fileSystem.link(p.join(path, basename));
}

/// What a hooked entity hands out stays on [_BeforeRead].
mixin _Rewraps {
  _BeforeRead get fileSystem;

  files.File wrapFile(File delegate) => fileSystem.file(delegate.path);

  files.Directory wrapDirectory(Directory delegate) =>
      fileSystem.directory(delegate.path);

  files.Link wrapLink(Link delegate) => fileSystem.link(delegate.path);
}
