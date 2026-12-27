import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:file/local.dart";
import "package:flutter/foundation.dart" show ValueNotifier;
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/tools/browser_tools.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/builtin_project.dart" show AgentCapability;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/sandbox_exit.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/web_search.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";

import "../../fakes.dart";
import "builtin_fakes.dart";

class FakeBrowserTab implements BrowserTab {
  final calls = <String>[];

  @override
  final ValueNotifier<BrowserPage?> page = ValueNotifier(null);

  @override
  bool trustedInput = true;

  @override
  Stream<BrowserFrame> frames() => const Stream.empty();

  @override
  Future<void> forward() async {}

  @override
  Future<void> reload() async {}

  @override
  Future<void> pointer(BrowserPointer event) async {}

  @override
  Future<void> key(BrowserKey event) async {}

  @override
  Future<void> insertText(String text) async {}

  @override
  Future<String?> selectedText() async => null;

  @override
  String? downloadDir;

  @override
  final ValueNotifier<BrowserHold?> hold = ValueNotifier(null);

  @override
  void hide(BrowserHold hold) {
    this.hold.value = hold;
    if (!hold.byAgent) notes.add("The user hid the browser from you.");
  }

  @override
  void unhide() {
    hold.value = null;
    notes.add("The user gave the browser back to you.");
  }

  final notes = <String>[];

  @override
  List<String> takeNotes() {
    final taken = [...notes];
    notes.clear();
    return taken;
  }

  @override
  Future<void> historyBack() async {}

  @override
  Future<String> upload(int ref, List<String> paths) async {
    calls.add("upload $ref ${paths.join(",")}");
    return "uploaded";
  }

  @override
  final ValueNotifier<UploadRequest?> uploadRequest = ValueNotifier(null);
  Completer<String>? _uploading;

  @override
  Future<String> requestUpload(int ref) {
    calls.add("request upload $ref");
    _uploading = Completer();
    uploadRequest.value = UploadRequest(
      target: "[$ref] button",
      url: "https://example.com",
    );
    return _uploading!.future;
  }

  @override
  Future<void> submitUpload(List<String> paths) async {
    uploadRequest.value = null;
    _uploading!.complete("The user chose ${paths.length} file(s)");
  }

  @override
  void cancelUpload({String why = "The user cancelled the upload."}) {
    if (_uploading == null || _uploading!.isCompleted) return;
    uploadRequest.value = null;
    _uploading!.completeError(UploadCancelled(why));
  }

  @override
  final ValueNotifier<CredentialRequest?> credentialRequest = ValueNotifier(
    null,
  );
  Completer<String>? _waiting;

  final typedIn = <String>[];

  @override
  Future<String> requestCredentials(CredentialRequest request) {
    _waiting = Completer();
    credentialRequest.value = request;
    return _waiting!.future;
  }

  @override
  Future<void> submitCredentials(List<String> values) async {
    typedIn.addAll(values);
    credentialRequest.value = null;
    _waiting!.complete("signed in; page after");
  }

  @override
  void declineCredentials() {
    credentialRequest.value = null;
    _waiting!.completeError(const CredentialsDeclined("declined"));
  }

  @override
  void cancelCredentials() {
    credentialRequest.value = null;
    calls.add("cancelled");
  }

  @override
  Future<String> goto(String url) async {
    calls.add("goto $url");
    return "page at $url";
  }

  @override
  Future<String> back() async {
    calls.add("back");
    return "back";
  }

  @override
  Future<String> click({int? ref, double? x, double? y}) async {
    calls.add("click ${ref ?? "($x, $y)"}");
    return "clicked";
  }

  @override
  Future<String> drag(
    ({double x, double y}) from,
    ({double x, double y}) to,
  ) async {
    calls.add("drag");
    return "dragged";
  }

  @override
  Future<String> type(int? ref, String text, {bool submit = false}) async {
    calls.add("type $ref $text $submit");
    return "typed";
  }

  @override
  Future<String> press(String key, {Set<String> modifiers = const {}}) async {
    calls.add("press ${[...modifiers, key].join("+")}");
    return "pressed";
  }

  @override
  Future<String> scroll({
    bool up = false,
    int? ref,
    double? x,
    double? y,
  }) async {
    calls.add(
      [
        up ? "scroll up" : "scroll down",
        if (ref != null) "[$ref]",
        if (x != null && y != null) "($x, $y)",
      ].join(" "),
    );
    return "scrolled";
  }

  @override
  Future<String> pageText({int offset = 0}) async {
    calls.add("text $offset");
    return "all of it";
  }

  @override
  Future<String> evaluate(String script) async {
    calls.add("eval $script");
    return "evaluated";
  }

  @override
  Future<BrowserShot> screenshot({int? ref, bool markClick = false}) async {
    calls.add("shot ${ref ?? "view"}${markClick ? " marked" : ""}");
    return BrowserShot(
      Uint8List.fromList([1, 2, 3]),
      left: 10,
      top: 20,
      click: markClick ? lastClick : null,
    );
  }

  ({double x, double y})? lastClick;

  @override
  Future<void> show() async => calls.add("show");

  @override
  Future<String> describeTarget({int? ref, double? x, double? y}) async =>
      '[$ref] button "Buy now" on https://shop.example/cart';
}

class _StubClassifier implements PermissionClassifier {
  _StubClassifier(this.decision);

  final ClassifierVerdict decision;
  final asked = <(String, String)>[];

  @override
  Future<ClassifierVerdict> classify(
    String toolName,
    String argumentsJson, {
    required String workspace,
    List<String> alsoWritable = const [],
    SandboxExit? exit,
    ClassifierRequest? request,
  }) async {
    asked.add((toolName, argumentsJson));
    return decision;
  }
}

LlmCompletion call(String name, Map<String, Object?> args) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: "",
    toolCalls: [
      LlmToolCall(id: "b-1", name: name, argumentsJson: jsonEncode(args)),
    ],
  ),
);

void main() {
  final finish = saidOnly("done");

  BuiltinAgent agentOver(
    FakeLlmClient client, {
    BrowserTab? tab,
    bool browser = true,
    bool seesImages = true,
    bool oneShot = false,
    bool noAsk = false,
    bool attachments = false,
    ApproveMode browserApprove = ApproveMode.never,
    BrowserUploadPolicy uploads = BrowserUploadPolicy.classifier,
    void Function(String chat)? inWorkspace,
    List<PermissionRule> permissions = const [],
    ApproveMode approveMode = ApproveMode.never,
    PermissionClassifier? classifier,
    FakeWebSearch? webSearch,
    List<ToolApproval>? asked,
    BuiltinSession? session,
    PromptLibrary? library,
  }) {
    final tempDir = Directory.systemTemp.createTempSync("agent-browser-test");
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final chat = p.join(tempDir.path, "chats", "chat-1");
    Directory(chat).createSync(recursive: true);
    inWorkspace?.call(chat);
    final resources = p.join(chat, "resources");
    if (attachments) Directory(resources).createSync(recursive: true);
    return BuiltinAgent(
      fs: const LocalFileSystem(),
      session: session ?? sessionOpening(const BrowserScope()),
      library: library,
      client: client,
      shell: FakeShell((_) => ok(""), canRunCommands: true),
      workspace: chat,
      projectWorkspace: tempDir.path,
      model: "fake-model",
      approveMode: approveMode,
      approve: (approval) async {
        asked?.add(approval);
        return ApprovalResponse.allow;
      },
      answer: (request) => Future.value(request.unanswered),
      caps: AgentCapabilities.forTurn(
        commands: true,
        disabled: {if (noAsk) AgentCapability.ask},
        browser: browser,
        media: false,
      ),
      browser: tab,
      seesImages: seesImages,
      attachmentsDir: attachments ? resources : null,
      browserApprove: browserApprove,
      browserUploads: uploads,
      policy: () async => StandingPermissions(permissions: permissions),
      oneShot: oneShot,
      classifier: classifier,
      webSearch: webSearch ?? FakeWebSearch(),
      saveResource: (filename, bytes) async => "res-$filename",
    );
  }

  List<String> offered(FakeLlmClient client) => [
    for (final tool in client.calls.first.tools) tool.name,
  ];

  group("what is offered", () {
    test(
      "the tools ride a picked browser, the screenshot a model that sees",
      () async {
        final seeing = FakeLlmClient([
          [finish],
        ]);
        await agentOver(
          seeing,
          tab: FakeBrowserTab(),
        ).run(userMessage("hi")).toList();
        expect(
          offered(seeing),
          containsAll([
            browserGotoToolName,
            browserEvalToolName,
            browserScreenshotToolName,
          ]),
        );

        final blind = FakeLlmClient([
          [finish],
        ]);
        await agentOver(
          blind,
          tab: FakeBrowserTab(),
          seesImages: false,
        ).run(userMessage("hi")).toList();
        expect(offered(blind), contains(browserGotoToolName));
        expect(offered(blind), isNot(contains(browserScreenshotToolName)));
      },
    );

    test("no drag or upload where a click is a script's", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
        tab: FakeBrowserTab()..trustedInput = false,
      ).run(userMessage("hi")).toList();
      expect(offered(client), contains(browserClickToolName));
      expect(offered(client), isNot(contains(browserDragToolName)));
      expect(offered(client), isNot(contains(browserUploadToolName)));
    });

    test("nothing without a browser, and nothing for a sub-agent", () async {
      final off = FakeLlmClient([
        [finish],
      ]);
      await agentOver(off, browser: false).run(userMessage("hi")).toList();
      expect(offered(off).where((n) => n.startsWith("browser_")), isEmpty);

      final worker = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        worker,
        tab: FakeBrowserTab(),
        oneShot: true,
      ).run(userMessage("hi")).toList();
      expect(offered(worker).where((n) => n.startsWith("browser_")), isEmpty);
    });
  });

  group("gating", () {
    test("opening a page is a fetch of its URL to the classifier", () async {
      final tab = FakeBrowserTab();
      final classifier = _StubClassifier(ClassifierVerdict.deny);
      final events = await agentOver(
        FakeLlmClient([
          [
            call(browserGotoToolName, {"url": "https://example.com"}),
          ],
          [finish],
        ]),
        tab: tab,
        browserApprove: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("go")).toList();
      expect(tab.calls, isEmpty);
      expect(classifier.asked.single.$1, "webfetch");
      expect(
        events.whereType<ToolResultEvent>().first.result.exceptionInfo,
        contains("Denied"),
      );
    });

    test("a click is asked about by what it clicks, not its number", () async {
      final tab = FakeBrowserTab();
      final asked = <ToolApproval>[];
      await agentOver(
        FakeLlmClient([
          [
            call(browserClickToolName, {"ref": 7}),
          ],
          [finish],
        ]),
        tab: tab,
        browserApprove: ApproveMode.ask,
        asked: asked,
      ).run(userMessage("buy")).toList();
      expect(asked.single.argumentsText, contains('button "Buy now"'));
      expect(tab.calls, ["click 7"]);
    });

    test("the classifier reads the described action", () async {
      final classifier = _StubClassifier(ClassifierVerdict.allow);
      await agentOver(
        FakeLlmClient([
          [
            call(browserTypeToolName, {"ref": 3, "text": "hi", "submit": true}),
          ],
          [finish],
        ]),
        tab: FakeBrowserTab(),
        browserApprove: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("type")).toList();
      final (tool, args) = classifier.asked.single;
      expect(tool, browserTypeToolName);
      expect(jsonDecode(args)["action"], contains("press Enter"));
    });

    test("a script is asked about by what it runs and where", () async {
      final tab = FakeBrowserTab()
        ..page.value = const BrowserPage(
          url: "https://example.com/a",
          opened: 1,
        );
      final classifier = _StubClassifier(ClassifierVerdict.allow);
      await agentOver(
        FakeLlmClient([
          [
            call(browserEvalToolName, {"script": "document.title"}),
          ],
          [finish],
        ]),
        tab: tab,
        browserApprove: ApproveMode.auto,
        classifier: classifier,
      ).run(userMessage("read")).toList();
      final (tool, args) = classifier.asked.single;
      expect(tool, browserEvalToolName);
      final action = jsonDecode(args)["action"] as String;
      expect(action, contains("document.title"));
      expect(action, contains("https://example.com/a"));
      expect(tab.calls, ["eval document.title"]);
    });

    test(
      "by default nothing in the browser asks, whatever the chat's mode",
      () async {
        final tab = FakeBrowserTab();
        final asked = <ToolApproval>[];
        await agentOver(
          FakeLlmClient([
            [
              call(browserGotoToolName, {"url": "https://example.com"}),
            ],
            [
              call(browserClickToolName, {"ref": 7}),
            ],
            [
              call(browserTypeToolName, {"text": "hi"}),
            ],
            [finish],
          ]),
          tab: tab,
          approveMode: ApproveMode.ask,
          asked: asked,
        ).run(userMessage("go")).toList();
        expect(asked, isEmpty);
        expect(tab.calls, [
          "goto https://example.com",
          "click 7",
          "type null hi false",
        ]);
      },
    );

    test("a host the user denied stays denied when nothing asks", () async {
      final tab = FakeBrowserTab();
      final events = await agentOver(
        FakeLlmClient([
          [
            call(browserGotoToolName, {"url": "https://blocked.example/x"}),
          ],
          [finish],
        ]),
        tab: tab,
        permissions: const [
          PermissionRule(
            tool: "webfetch",
            pattern: "blocked.example",
            decision: PermissionDecision.deny,
          ),
        ],
      ).run(userMessage("go")).toList();
      expect(tab.calls, isEmpty);
      expect(
        events.whereType<ToolResultEvent>().first.result.exceptionInfo,
        contains("Denied"),
      );
    });

    test("a key press carries its modifiers", () async {
      final tab = FakeBrowserTab();
      await agentOver(
        FakeLlmClient([
          [
            call(browserPressToolName, {
              "key": "b",
              "modifiers": ["Control"],
            }),
          ],
          [finish],
        ]),
        tab: tab,
      ).run(userMessage("bold")).toList();
      expect(tab.calls, ["press Control+b"]);
    });

    test("reading and scrolling are not gated", () async {
      final tab = FakeBrowserTab();
      final asked = <ToolApproval>[];
      await agentOver(
        FakeLlmClient([
          [
            call(browserScrollToolName, {"direction": "up"}),
          ],
          [
            call(browserPageTextToolName, {"offset": 40}),
          ],
          [finish],
        ]),
        tab: tab,
        browserApprove: ApproveMode.ask,
        asked: asked,
      ).run(userMessage("read")).toList();
      expect(asked, isEmpty);
      expect(tab.calls, ["scroll up", "text 40"]);
    });

    test("a scroll goes to the element or point it names", () async {
      final tab = FakeBrowserTab();
      await agentOver(
        FakeLlmClient([
          [
            call(browserScrollToolName, {"direction": "up", "ref": 89}),
          ],
          [
            call(browserScrollToolName, {"x": 900, "y": 500}),
          ],
          [finish],
        ]),
        tab: tab,
      ).run(userMessage("read")).toList();
      expect(tab.calls, ["scroll up [89]", "scroll down (900.0, 500.0)"]);
    });
  });

  group("private input", () {
    test(
      "while hidden, every browser tool refuses and touches nothing",
      () async {
        final tab = FakeBrowserTab()..hide(const BrowserHold());
        final events = await agentOver(
          FakeLlmClient([
            [
              call(browserGotoToolName, {"url": "https://example.com"}),
            ],
            [call(browserScreenshotToolName, {})],
            [
              call(browserEvalToolName, {"script": "document.title"}),
            ],
            [finish],
          ]),
          tab: tab,
        ).run(userMessage("go")).toList();
        expect(tab.calls, isEmpty);
        final refused = events.whereType<ToolResultEvent>().toList();
        expect(refused, hasLength(3));
        for (final result in refused) {
          expect(result.result.exceptionInfo, contains("hidden the browser"));
        }
      },
    );

    test(
      "a sign-in reaches the page, and nothing the agent sees holds it",
      () async {
        final tab = FakeBrowserTab();
        tab.credentialRequest.addListener(() {
          if (tab.credentialRequest.value != null) {
            unawaited(tab.submitCredentials(["me@example.com", "hunter2"]));
          }
        });
        final client = FakeLlmClient([
          [
            call(browserCredentialsPromptToolName, {
              "reason": "Sign in to Example",
              "fields": [
                {"ref": 3, "label": "Email"},
                {"ref": 4, "label": "Password", "secret": true},
              ],
              "submit": [
                {"ref": 5},
              ],
            }),
          ],
          [finish],
        ]);
        final events = await agentOver(
          client,
          tab: tab,
        ).run(userMessage("sign in")).toList();
        expect(tab.typedIn, ["me@example.com", "hunter2"]);
        final result = events.whereType<ToolResultEvent>().first.result;
        expect(result.returnCode, 0);
        expect(result.output, contains("page after"));
        // Not in a single event the log could record, nor in what the model
        // was sent next.
        for (final event in events) {
          expect(_describe(event), isNot(contains("hunter2")));
        }
        expect(
          client.sent.last.map((m) => m.text).join(),
          isNot(contains("hunter2")),
        );
      },
    );

    test("a declined sign-in is a failure the agent reads", () async {
      final tab = FakeBrowserTab();
      tab.credentialRequest.addListener(() {
        if (tab.credentialRequest.value != null) tab.declineCredentials();
      });
      final events = await agentOver(
        FakeLlmClient([
          [
            call(browserCredentialsPromptToolName, {
              "reason": "Sign in",
              "fields": [
                {"ref": 1, "label": "Email"},
              ],
            }),
          ],
          [finish],
        ]),
        tab: tab,
      ).run(userMessage("sign in")).toList();
      expect(
        events.whereType<ToolResultEvent>().first.result.exceptionInfo,
        "declined",
      );
    });

    test("hiding shows the reason and waits for the browser back", () async {
      final tab = FakeBrowserTab();
      String? shown;
      tab.hold.addListener(() {
        final hold = tab.hold.value;
        if (hold != null) {
          shown = hold.reason;
          // The user signs in, then gives it back.
          scheduleMicrotask(tab.unhide);
        }
      });
      final events = await agentOver(
        FakeLlmClient([
          [
            call(browserCredentialsHideToolName, {
              "reason": "Please sign in to Google to proceed",
            }),
          ],
          [finish],
        ]),
        tab: tab,
      ).run(userMessage("go")).toList();
      expect(shown, "Please sign in to Google to proceed");
      expect(tab.hold.value, isNull);
      expect(
        events.whereType<ToolResultEvent>().first.result.notes.single,
        contains("The user gave the browser back to you."),
      );
    });

    test("what the user did reaches the next browser result, once", () async {
      final tab = FakeBrowserTab()
        ..notes.addAll([
          "The user went back to https://example.com/.",
          "The user quit the browser.",
        ]);
      final events = await agentOver(
        FakeLlmClient([
          [call(browserScrollToolName, {})],
          [call(browserScrollToolName, {})],
          [finish],
        ]),
        tab: tab,
      ).run(userMessage("go")).toList();
      final results = events.whereType<ToolResultEvent>().toList();
      expect(
        results.first.result.notes.single,
        startsWith("Since your last browser call:\n- The user went back"),
      );
      expect(
        results.first.result.notes.single,
        contains("- The user quit the browser."),
      );
      expect(results.first.result.output, "scrolled");
      expect(results.first.result.untrusted, isTrue);
      expect(results.last.result.notes, isEmpty);
    });

    test("a refusal while hidden carries the note that hid it", () async {
      final tab = FakeBrowserTab()..hide(const BrowserHold());
      final events = await agentOver(
        FakeLlmClient([
          [call(browserScrollToolName, {})],
          [finish],
        ]),
        tab: tab,
      ).run(userMessage("go")).toList();
      expect(
        events.whereType<ToolResultEvent>().first.result.notes.single,
        contains("The user hid the browser from you."),
      );
    });

    test("neither is offered where nobody is there to answer", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
        tab: FakeBrowserTab(),
        noAsk: true,
      ).run(userMessage("hi")).toList();
      expect(offered(client), contains(browserGotoToolName));
      expect(
        offered(client),
        isNot(contains(browserCredentialsPromptToolName)),
      );
      expect(offered(client), isNot(contains(browserCredentialsHideToolName)));
    });
  });

  group("uploads", () {
    void report(String chat) =>
        File(p.join(chat, "report.pdf")).writeAsStringSync("%PDF");

    LlmCompletion upload() => call(browserUploadToolName, {
      "ref": 4,
      "paths": ["report.pdf"],
    });

    test(
      "by default the classifier sees the whole path and the page",
      () async {
        final tab = FakeBrowserTab();
        final classifier = _StubClassifier(ClassifierVerdict.deny);
        final events = await agentOver(
          FakeLlmClient([
            [upload()],
            [finish],
          ]),
          tab: tab,
          classifier: classifier,
          inWorkspace: report,
        ).run(userMessage("upload it")).toList();
        expect(tab.calls, isEmpty);
        final (tool, args) = classifier.asked.single;
        expect(tool, browserUploadToolName);
        final action = jsonDecode(args)["action"] as String;
        expect(action, contains(p.join("chats", "chat-1", "report.pdf")));
        expect(action, contains("shop.example/cart"));
        expect(
          events.whereType<ToolResultEvent>().first.result.exceptionInfo,
          contains("Denied"),
        );
      },
    );

    test(
      "it is its own scope: clicks unasked, an upload still asked",
      () async {
        final tab = FakeBrowserTab();
        final classifier = _StubClassifier(ClassifierVerdict.allow);
        await agentOver(
          FakeLlmClient([
            [
              call(browserClickToolName, {"ref": 1}),
            ],
            [upload()],
            [finish],
          ]),
          tab: tab,
          classifier: classifier,
          inWorkspace: report,
        ).run(userMessage("go")).toList();
        expect(
          [for (final (tool, _) in classifier.asked) tool],
          [browserUploadToolName],
        );
        expect(tab.calls.last, startsWith("upload 4 "));
        expect(tab.calls.last, endsWith("report.pdf"));
      },
    );

    test("Don't ask uploads with nobody asked", () async {
      final tab = FakeBrowserTab();
      final classifier = _StubClassifier(ClassifierVerdict.deny);
      await agentOver(
        FakeLlmClient([
          [upload()],
          [finish],
        ]),
        tab: tab,
        classifier: classifier,
        uploads: BrowserUploadPolicy.allow,
        inWorkspace: report,
      ).run(userMessage("upload it")).toList();
      expect(classifier.asked, isEmpty);
      expect(tab.calls.single, startsWith("upload 4 "));
    });

    test("a file that is not there is refused before anything", () async {
      final tab = FakeBrowserTab();
      final events = await agentOver(
        FakeLlmClient([
          [upload()],
          [finish],
        ]),
        tab: tab,
        uploads: BrowserUploadPolicy.allow,
      ).run(userMessage("upload it")).toList();
      expect(tab.calls, isEmpty);
      expect(
        events.whereType<ToolResultEvent>().first.result.exceptionInfo,
        contains("no file at report.pdf"),
      );
    });

    test("where the user chooses, the agent names no file and waits", () async {
      final tab = FakeBrowserTab();
      tab.uploadRequest.addListener(() {
        if (tab.uploadRequest.value != null) {
          unawaited(tab.submitUpload(["/home/me/cv.pdf"]));
        }
      });
      final client = FakeLlmClient([
        [
          call(browserUploadToolName, {"ref": 4}),
        ],
        [finish],
      ]);
      final events = await agentOver(
        client,
        tab: tab,
        uploads: BrowserUploadPolicy.user,
      ).run(userMessage("upload my cv")).toList();
      final schema = client.calls.first.tools
          .firstWhere((t) => t.name == browserUploadToolName)
          .schema;
      expect((schema["properties"] as Map).containsKey("paths"), isFalse);
      expect(tab.calls, ["request upload 4"]);
      expect(
        events.whereType<ToolResultEvent>().first.result.output,
        contains("The user chose 1 file(s)"),
      );
    });

    test("and a cancel is what the agent hears", () async {
      final tab = FakeBrowserTab();
      tab.uploadRequest.addListener(() {
        if (tab.uploadRequest.value != null) {
          tab.cancelUpload(why: "The user sent a message instead.");
        }
      });
      final events = await agentOver(
        FakeLlmClient([
          [
            call(browserUploadToolName, {"ref": 4}),
          ],
          [finish],
        ]),
        tab: tab,
        uploads: BrowserUploadPolicy.user,
      ).run(userMessage("upload my cv")).toList();
      expect(
        events.whereType<ToolResultEvent>().first.result.exceptionInfo,
        contains("sent a message instead"),
      );
    });

    test("where the user chooses, nobody there means no tool", () async {
      final client = FakeLlmClient([
        [finish],
      ]);
      await agentOver(
        client,
        tab: FakeBrowserTab(),
        uploads: BrowserUploadPolicy.user,
        noAsk: true,
      ).run(userMessage("hi")).toList();
      expect(offered(client), isNot(contains(browserUploadToolName)));
    });
  });

  test("a screenshot is an image on the result, with its offset", () async {
    final events = await agentOver(
      FakeLlmClient([
        [
          call(browserScreenshotToolName, {"ref": 4}),
        ],
        [finish],
      ]),
      tab: FakeBrowserTab(),
    ).run(userMessage("look")).toList();
    expect(
      events.whereType<ImageEvent>().single.part.resource,
      "res-screenshot.png",
    );
    expect(
      events.whereType<ToolResultEvent>().first.result.output,
      contains("(10, 20)"),
    );
  });

  test("a screenshot saved to a path goes to disk, not the model", () async {
    late String chat;
    final tab = FakeBrowserTab()..lastClick = (x: 5, y: 6);
    final events = await agentOver(
      FakeLlmClient([
        [
          call(browserScreenshotToolName, {
            "ref": 4,
            "path": "shots/page.png",
            "last_click": true,
          }),
        ],
        [finish],
      ]),
      tab: tab,
      inWorkspace: (dir) => chat = dir,
    ).run(userMessage("look")).toList();
    final saved = File(p.join(chat, "shots", "page.png"));
    expect(saved.existsSync(), isTrue);
    expect(saved.readAsBytesSync(), orderedEquals([1, 2, 3]));
    expect(events.whereType<ImageEvent>(), isEmpty);
    final output = events.whereType<ToolResultEvent>().first.result.output;
    expect(output, startsWith("Screenshot saved to shots/page.png."));
    expect(output, contains("(10, 20)"));
    expect(output, contains("red dot is the last click, at (5, 6)"));
    expect(tab.calls, ["shot 4 marked"]);
  });

  test("a screenshot cannot be saved into the chat's attachments", () async {
    final tab = FakeBrowserTab();
    final events = await agentOver(
      FakeLlmClient([
        [
          call(browserScreenshotToolName, {"path": "resources/x.png"}),
        ],
        [finish],
      ]),
      tab: tab,
      attachments: true,
    ).run(userMessage("look")).toList();
    expect(tab.calls, isEmpty);
    expect(
      events.whereType<ToolResultEvent>().first.result.exceptionInfo,
      contains("read-only"),
    );
  });

  test("a screenshot does not overwrite a file it has not read", () async {
    late String chat;
    final tab = FakeBrowserTab();
    final events = await agentOver(
      FakeLlmClient([
        [
          call(browserScreenshotToolName, {"path": "notes.txt"}),
        ],
        [finish],
      ]),
      tab: tab,
      inWorkspace: (dir) {
        chat = dir;
        File(p.join(dir, "notes.txt")).writeAsStringSync("keep me");
      },
    ).run(userMessage("look")).toList();
    expect(tab.calls, isEmpty);
    expect(File(p.join(chat, "notes.txt")).readAsStringSync(), "keep me");
    expect(
      events.whereType<ToolResultEvent>().first.result.exceptionInfo,
      contains("has not been read yet"),
    );
  });

  test("a denied screenshot path writes nothing and takes no shot", () async {
    final outside = Directory.systemTemp.createTempSync(
      "entoli-screenshot-denied",
    );
    addTearDown(() => outside.deleteSync(recursive: true));
    final target = p.join(outside.path, "denied.png");
    final tab = FakeBrowserTab();
    final events = await agentOver(
      FakeLlmClient([
        [
          call(browserScreenshotToolName, {"path": target}),
        ],
        [finish],
      ]),
      tab: tab,
      permissions: const [
        PermissionRule(
          tool: browserScreenshotToolName,
          pattern: "*",
          decision: PermissionDecision.deny,
        ),
      ],
    ).run(userMessage("look")).toList();
    expect(tab.calls, isEmpty);
    expect(File(target).existsSync(), isFalse);
    expect(
      events.whereType<ToolResultEvent>().first.result.exceptionInfo,
      contains("Denied"),
    );
  });

  test(
    "last_click marks the click and says where, or that there is none",
    () async {
      Future<String> marked(FakeBrowserTab tab) async {
        final events = await agentOver(
          FakeLlmClient([
            [
              call(browserScreenshotToolName, {"last_click": true}),
            ],
            [finish],
          ]),
          tab: tab,
        ).run(userMessage("look")).toList();
        expect(tab.calls, ["shot view marked"]);
        return events.whereType<ToolResultEvent>().first.result.output;
      }

      expect(
        await marked(FakeBrowserTab()..lastClick = (x: 535, y: 446)),
        contains("red dot is the last click, at (535, 446)"),
      );
      expect(await marked(FakeBrowserTab()), contains("No click to mark"));
    },
  );

  group("websearch's fallback", () {
    const refused = WebSearchResult.failed("DuckDuckGo returned HTTP 202.");

    Future<(ToolResult, FakeBrowserTab?)> searched(
      WebSearchResult result, {
      required bool browser,
    }) async {
      final tab = browser ? FakeBrowserTab() : null;
      final events = await agentOver(
        FakeLlmClient([
          [searchCall("flutter engine stamp")],
          [finish],
        ]),
        tab: tab,
        browser: browser,
        webSearch: FakeWebSearch(searchResult: (_) => result),
      ).run(userMessage("search")).toList();
      return (events.whereType<ToolResultEvent>().first.result, tab);
    }

    test("a refused search is run in the browser instead", () async {
      final (result, tab) = await searched(refused, browser: true);

      expect(tab!.calls, [
        "goto https://search.test/?q=flutter+engine+stamp",
        "text 0",
      ]);
      expect(result.returnCode, 0);
      expect(result.notes.single, contains("HTTP 202"));
      expect(result.output, endsWith("all of it"));
      expect(result.untrusted, isTrue);
    });

    test("a search that worked never touches the browser", () async {
      final (result, tab) = await searched(
        const WebSearchResult([SearchHit(title: "A result", url: "")]),
        browser: true,
      );
      expect(result.output, "1. A result");
      expect(result.untrusted, isTrue);
      expect(tab!.calls, isEmpty);
    });

    test("a browser the user has hidden is left alone", () async {
      final tab = FakeBrowserTab()..hide(const BrowserHold(reason: "busy"));
      final events = await agentOver(
        FakeLlmClient([
          [searchCall("q")],
          [finish],
        ]),
        tab: tab,
        webSearch: FakeWebSearch(searchResult: (_) => refused),
      ).run(userMessage("search")).toList();
      expect(
        events.whereType<ToolResultEvent>().first.result.returnCode,
        isNot(0),
      );
      expect(tab.calls, isEmpty);
    });
  });

  group("webfetch's hint", () {
    Future<ToolResult> fetched(
      ShellResult result, {
      required bool browser,
      BuiltinSession? session,
      PromptLibrary? library,
    }) async {
      final events = await agentOver(
        FakeLlmClient([
          [fetchCall("https://example.com")],
          [finish],
        ]),
        tab: browser ? FakeBrowserTab() : null,
        browser: browser,
        webSearch: FakeWebSearch(fetchResult: (_) => result),
        session: session,
        library: library,
      ).run(userMessage("fetch")).toList();
      return events.whereType<ToolResultEvent>().first.result;
    }

    test("a refused fetch points at the browser where there is one", () async {
      const refused = ShellResult.failed("Fetch returned HTTP 403.");
      expect(
        (await fetched(refused, browser: true)).notes.single,
        contains("`${const BrowserScope().skill}` skill"),
      );
      expect((await fetched(refused, browser: false)).notes, isEmpty);
    });

    test("names a skill not loaded yet only where it can be", () async {
      const refused = ShellResult.failed("Fetch returned HTTP 403.");
      final skill = const BrowserScope().skill;
      Future<List<String>> notes(PromptLibrary library) async => (await fetched(
        refused,
        browser: true,
        session: BuiltinSession(),
        library: library,
      )).notes;
      expect(
        (await notes(PromptLibrary([skillDoc(skill)]))).single,
        contains("`$skill` skill"),
      );
      expect(await notes(PromptLibrary([skillDoc("notes")])), isEmpty);
    });

    test("an ordinary page is left alone", () async {
      const page = ShellResult(returnCode: 0, output: "Some article text.");
      final result = await fetched(page, browser: true);
      expect(result.output, "Some article text.");
      expect(result.untrusted, isTrue);
      expect(result.notes, isEmpty);
    });
  });
}

/// An event as far as anything could record it: its call's arguments and its
/// result's text.
String _describe(AgentEvent event) => switch (event) {
  ToolCallEvent(:final call) => "${call.argumentsJson} ${call.argumentsText}",
  ToolResultEvent(:final result) => "${result.output} ${result.exceptionInfo}",
  _ => "$event",
};
