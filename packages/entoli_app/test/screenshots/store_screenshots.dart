// The store screenshots: the real app, over a mock data directory and a
// scripted backend, drawn at each store's pixel size and saved as PNGs. Not a
// `_test.dart` file, so `flutter test` skips it; `tool/screenshots.sh` runs it.
import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:ui" as ui;

import "package:entoli_app/ui/app_shell.dart";
import "package:entoli_app/ui/chat/widgets/todo_strip.dart";
import "package:entoli_app/ui/marketplace/marketplace_page.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/app/voice/voice_seat.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/ui/voice/widgets/voiceprint.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/todo.dart" show todoToolName;
import "package:entoli_core/view/bot_avatar/bot_avatar_view.dart";
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/io_client.dart";
import "package:entoli_app/app/marketplace/marketplace.dart"
    show marketplaceBaseUrl;
import "package:path/path.dart" as p;

import "../data/fake_network.dart";
import "../harness.dart";

/// Where the PNGs go, and where the mock data directory is copied for a look
/// in the real app (`ENTOLI_CONFIG=<it>`). Set by the wrapper.
const _out = String.fromEnvironment("SCREENSHOTS_OUT");
const _dataCopy = String.fromEnvironment("SCREENSHOTS_DATA");

class Device {
  const Device(
    this.name,
    this.pixels,
    this.ratio,
    this.platform, {
    this.top,
    this.bottom,
  });

  final String name;
  final Size pixels;
  final double ratio;
  final TargetPlatform platform;

  /// The system bars, in logical pixels, where they differ from the platform's.
  final double? top;
  final double? bottom;

  String get store => switch (platform) {
    TargetPlatform.android => "play",
    TargetPlatform.iOS || TargetPlatform.macOS => "appstore",
    _ => "desktop",
  };

  /// A phone's and a tablet's screenshot has the bars; a desktop's has none.
  EdgeInsets get bars => EdgeInsets.only(
    top: top ?? (platform == TargetPlatform.android ? 24 : 0),
    bottom: bottom ?? (platform == TargetPlatform.android ? 16 : 0),
  );

  bool get handheld =>
      platform == TargetPlatform.android || platform == TargetPlatform.iOS;
}

const devices = [
  Device("phone", Size(1080, 1920), 2.625, TargetPlatform.android),
  Device("tablet-7", Size(1200, 1920), 2, TargetPlatform.android),
  Device("tablet-10", Size(1600, 2560), 2, TargetPlatform.android),
  Device(
    "iphone-6.9",
    Size(1320, 2868),
    3,
    TargetPlatform.iOS,
    top: 62,
    bottom: 34,
  ),
  Device(
    "ipad-13",
    Size(2064, 2752),
    2,
    TargetPlatform.iOS,
    top: 24,
    bottom: 20,
  ),
  Device("mac", Size(2880, 1800), 2, TargetPlatform.macOS),
  Device("desktop", Size(1920, 1080), 1.5, TargetPlatform.linux),
];

/// The flutter_test binding draws every family as boxes until the real fonts
/// are loaded off the asset manifest.
Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString("FontManifest.json")) as List;
  await Future.wait(
    manifest.cast<Map<String, dynamic>>().map((family) {
      final loader = FontLoader(family["family"] as String);
      for (final font in (family["fonts"] as List).cast<Map>()) {
        loader.addFont(rootBundle.load(font["asset"] as String));
      }
      return loader.load();
    }),
  );
}

/// The live marketplace's indexes, fetched before the tests: a request made on
/// a widget test's fake clock never completes, and the binding answers every
/// one made through dart:io with a 400 unless the client is built outside it.
final _site = <String, List<List<int>>>{};

Future<void> _fetchMarketplace() async {
  final previous = HttpOverrides.current;
  HttpOverrides.global = null;
  final client = IOClient(HttpClient());
  HttpOverrides.global = previous;
  try {
    await Future.wait([
      for (final path in const [
        "skills/index.json",
        "skills/collections.json",
        "ext/skills/index.json",
        "agents/index.json",
        "agents/collections.json",
        "ext/agents/index.json",
      ])
        client
            .get(Uri.parse("$marketplaceBaseUrl/$path"))
            .timeout(const Duration(seconds: 15))
            .then((response) {
              if (response.statusCode != 200) return;
              _site[response.request!.url.path] = [response.bodyBytes];
            }),
    ]);
  } finally {
    client.close();
  }
  if (_site.isEmpty) throw StateError("the marketplace could not be reached");
}

/// The sidebar's other chats, so a wide screen shows a lived-in app.
const _pastChats = [
  "Migrate the CI to GitHub Actions",
  "Why is the Rust build slow?",
  "Postgres index for the orders table",
  "Draft the 2.0 release notes",
  "Fix flaky login test",
  "Bash one-liner to rename photos",
];

ToolCall _bash(String id, String command) => ToolCall(
  id: id,
  name: "bash",
  argumentsJson: jsonEncode({"command": command}),
);

ToolResult _ran(String id, String output) =>
    ToolResult(callId: id, returnCode: 0, output: output);

final _work = <AgentEvent>[
  const ResponseStart("r1"),
  const ReasoningEnd(
    text:
        "Start with the diff from yesterday, then time the endpoint against "
        "the local database to see where the time goes.",
    duration: Duration(seconds: 6),
  ),
  ToolCallEvent(_bash("c1", "git log --oneline --since=yesterday")),
  ToolResultEvent(
    _ran(
      "c1",
      "a41f9e2 orders: include line items in list response\n"
          "7c03b18 bump sqlalchemy to 2.0.36",
    ),
  ),
  ToolCallEvent(_bash("c2", "git show a41f9e2 --stat")),
  ToolResultEvent(
    _ran(
      "c2",
      " api/orders.py | 9 ++++++---\n 1 file changed, 6 insertions(+), 3 deletions(-)",
    ),
  ),
  ToolCallEvent(
    _bash("c3", "pytest tests/test_orders.py -k list --durations=3"),
  ),
  ToolResultEvent(
    _ran(
      "c3",
      "3.84s call  tests/test_orders.py::test_list_orders\n"
          "1 passed in 4.12s",
    ),
  ),
  const TextDelta(
    "Found it. Commit `a41f9e2` added line items to the list response, and each "
    "order now loads its items with a query of its own, so a page of 50 orders "
    "makes 51 queries.\n\n"
    "Loading the items in the same query fixes it:\n\n"
    "```python\n"
    "orders = (\n"
    "    session.query(Order)\n"
    "    .options(selectinload(Order.items))\n"
    "    .order_by(Order.created_at.desc())\n"
    "    .limit(50)\n"
    "    .all()\n"
    ")\n"
    "```\n\n"
    "With that change the test runs in **0.21 s** instead of 3.84 s. "
    "Want me to commit it?",
  ),
  const DoneEvent(),
];

final _artifact = <AgentEvent>[
  const ResponseStart("r1"),
  ToolCallEvent(_bash("c1", "head -3 sales.csv && wc -l sales.csv")),
  ToolResultEvent(
    _ran(
      "c1",
      "date,region,product,units,revenue\n"
          "2026-11-01,EU,Pro plan,14,2086.00\n"
          "1284 sales.csv",
    ),
  ),
  ToolCallEvent(
    ToolCall(
      id: "c2",
      name: "write",
      argumentsJson: jsonEncode({"path": "dashboard/index.html"}),
    ),
  ),
  ToolResultEvent(_ran("c2", "Wrote dashboard/index.html")),
  const ArtifactEvent(
    artifactId: "sales-dashboard",
    entryFile: "index.html",
    title: "November sales dashboard",
  ),
  const TextDelta(
    "Here's the dashboard. November closed at **\$184,920**, up 12% on October.\n\n"
    "- **EU** led with 41% of revenue\n"
    "- **Pro plan** was the top product, 2,310 units\n"
    "- The best day was **Black Friday**, at \$14,880\n\n"
    "Open it to filter by region or product.",
  ),
  const DoneEvent(),
];

final _plan = <AgentEvent>[
  const ResponseStart("r1"),
  const ReasoningEnd(
    text:
        "Four steps. The theme tokens first, since everything else reads them.",
    duration: Duration(seconds: 4),
  ),
  ToolCallEvent(
    ToolCall(
      id: "t1",
      name: todoToolName,
      argumentsJson: jsonEncode({
        "todos": [
          {"content": "Add dark tokens to theme.css", "status": "completed"},
          {"content": "Follow prefers-color-scheme", "status": "completed"},
          {"content": "Add the toggle to Settings", "status": "in_progress"},
          {"content": "Check contrast on every page", "status": "pending"},
          {
            "content": "Update the screenshots in the docs",
            "status": "pending",
          },
        ],
      }),
    ),
  ),
  ToolResultEvent(_ran("t1", "Tasks updated.")),
  ToolCallEvent(_bash("c1", "npm run build")),
  ToolResultEvent(_ran("c1", "✓ built in 1.92s")),
  ToolCallEvent(
    ToolCall(
      id: "s1",
      name: "task",
      argumentsJson: jsonEncode({
        "agent": "reviewer",
        "prompt": "Check colour contrast on every page in dark mode",
      }),
    ),
  ),
  const TextDelta(
    "The tokens and the system sync are in. I'm adding the toggle now, and "
    "@reviewer is checking contrast on every page in parallel.",
  ),
];

final _approval = <AgentEvent>[
  const ResponseStart("r1"),
  ToolCallEvent(_bash("c1", "docker system df")),
  ToolResultEvent(
    _ran(
      "c1",
      "TYPE        TOTAL   ACTIVE  SIZE     RECLAIMABLE\n"
          "Images      48      6       31.2GB   27.9GB (89%)\n"
          "Containers  9       3       1.1GB    0.8GB (72%)",
    ),
  ),
  const TextDelta(
    "28 GB of images aren't used by any container. Removing them:",
  ),
  ApprovalRequestEvent(
    ToolApproval(
      id: "a1",
      toolName: "bash",
      argumentsJson: jsonEncode({"command": "docker image prune -a -f"}),
      argumentsText: "docker image prune -a -f",
    ),
  ),
];

sealed class Screen {
  const Screen(this.file);
  final String file;
  bool on(Device device) => true;

  /// Puts the screen on [tester]'s view, over [app]'s seeded data directory.
  Future<void> show(WidgetTester tester, TestApp app);
}

class ChatScreen extends Screen {
  const ChatScreen(
    super.file,
    this.title,
    this.prompt,
    this.events, {
    required this.history,
    required this.until,
    this.held = false,
  });
  final String title;

  /// The exchanges before the one on screen, (user, reply) in order: two of
  /// them make a six-message chat, which gives the chapter rail its marks.
  final List<(String, String)> history;
  final String prompt;
  final List<AgentEvent> events;

  /// What the last of [events] draws, so the shot waits for the turn to land.
  final String until;
  final bool held;

  /// Writes the chat's earlier exchanges, and with [finished] the one on
  /// screen as well, its reply being the turn's text. Returns its id.
  Future<String> seed(TestApp app, {bool finished = false}) async {
    final start = DateTime(2026, 7, 1, 11);
    var n = 0;
    Message said(MessageRole role, String text) => Message(
      id: "h${n++}",
      role: role,
      createdAt: start.add(Duration(minutes: n * 3)),
      parts: [TextPart(text: text)],
    );
    final chat = await app.repo.createChat(title: title);
    await app.writeChat(
      chat.copyWith(
        messages: [
          for (final (user, reply) in [
            ...history,
            if (finished)
              (prompt, events.whereType<TextDelta>().map((e) => e.text).join()),
          ]) ...[
            said(MessageRole.user, user),
            said(MessageRole.assistant, reply),
          ],
        ],
      ),
    );
    return chat.state.id;
  }

  @override
  Future<void> show(WidgetTester tester, TestApp app) async {
    app.backend.scriptedEvents = events;
    if (held) {
      app.backend.hold = Completer<void>();
      addTearDown(() => app.backend.hold?.complete());
    }
    final id = await io(tester, () => seed(app));
    app.container.read(selectedChatIdProvider.notifier).select(id);
    await _pump(tester, app, const AppShell());
    await frames(tester);
    await io(
      tester,
      () =>
          app.container.read(chatControllerProvider(id).notifier).send(prompt),
    );
    // A task call the script never answers is a sub-agent still at work.
    // After the send: it marks the chat busy, and the sidebar's spinner would
    // keep the send's settle from ever coming to rest.
    final answered = {
      for (final e in events.whereType<ToolResultEvent>()) e.result.callId,
    };
    app.subAgentsOf(id).running.value = [
      for (final ToolCallEvent(:call) in events.whereType<ToolCallEvent>())
        if (call.name == taskToolName && !answered.contains(call.id))
          if (jsonDecode(call.argumentsJson!) case {
            "agent": final String agent,
            "prompt": final String prompt,
          })
            RunningSubAgent(
              id: call.id,
              callId: call.id,
              agent: agent,
              prompt: prompt,
            ),
    ];
    await _waitFor(tester, find.textContaining(until, findRichText: true));
    for (final opener in [
      find.text("Expand activities"),
      find.descendant(
        of: find.byType(TodoStrip),
        matching: find.byIcon(Icons.expand_less),
      ),
    ]) {
      if (opener.evaluate().isEmpty) continue;
      await tester.tap(opener.first);
      await frames(tester);
    }
  }
}

class VoiceScreen extends Screen {
  const VoiceScreen(super.file);

  @override
  Future<void> show(WidgetTester tester, TestApp app) async {
    final chat = await io(tester, () => app.repo.createChat(title: "Voice"));
    app.container.read(selectedChatIdProvider.notifier).select(chat.state.id);
    app.container.read(voiceSeatProvider.notifier).open(chat.state.id);
    await _pump(tester, app, const ChatPage());
    await _waitFor(
      tester,
      find.byWidgetPredicate(
        (w) => w is Voiceprint && w.state.status == VoiceStatus.listening,
      ),
    );
  }
}

class MarketplaceScreen extends Screen {
  const MarketplaceScreen(super.file);

  @override
  Future<void> show(WidgetTester tester, TestApp app) async {
    await _pump(tester, app, const MarketplacePage());
    await _waitFor(tester, find.byType(BotAvatarView));
    // The avatars' images decode in real time once they are on screen.
    await frames(tester, 60);
  }
}

final screens = <Screen>[
  ChatScreen(
    "01-agent-at-work",
    "Slow /api/orders after deploy",
    "The /api/orders endpoint got slow after yesterday's deploy. Can you find out why?",
    _work,
    until: "Want me to commit it?",
    history: [
      (
        "Can you get the API running locally against a copy of the staging database?",
        "Done. The API is up on `localhost:8000`, reading a fresh dump of "
            "staging restored into `orders_dev`.\n\n"
            "- 12,408 orders and 31,200 line items\n"
            "- Migrations at `0042_add_refunds`, the same as staging",
      ),
      (
        "Is there a quick way to time an endpoint?",
        "`pytest --durations` times every test, so the slow ones stand out. "
            "For a single request, curl can print how long it took:\n\n"
            "```bash\n"
            "curl -s -o /dev/null -w '%{time_total}\\n' localhost:8000/api/orders\n"
            "```",
      ),
    ],
  ),
  ChatScreen(
    "02-artifact",
    "November sales dashboard",
    "Make me a one-page dashboard of this month's sales from sales.csv",
    _artifact,
    until: "Open it to filter",
    history: [
      (
        "I exported this month's sales from Stripe, it's sales.csv in the workspace",
        "Got it: 1,283 orders from **1 to 30 November**, each with the date, "
            "region, product, units and revenue. No row is missing a value.",
      ),
      (
        "Which region grew the most since October?",
        "**APAC**, up **27%** to \$38,410. EU is still the largest at "
            "\$75,800, up 9%, and North America is flat at \$70,710.",
      ),
    ],
  ),
  ChatScreen(
    "03-plan",
    "Dark mode for settings",
    "Add dark mode to the settings page, and keep it in sync with the system",
    _plan,
    until: "is checking contrast",
    held: true,
    history: [
      (
        "How is the theme set up in this project?",
        "The colours are CSS custom properties in `src/styles/theme.css`, set "
            "on `:root`. Components only read the variables, so a second set "
            "of values covers the whole app.\n\n"
            "There are **38 tokens**, and nothing else hard-codes a colour.",
      ),
      (
        "Are you sure nothing hard-codes a colour?",
        "Almost: the chart legend, the login banner and the PDF export header "
            "did. I moved all three onto tokens, and the build passes.",
      ),
    ],
  ),
  ChatScreen(
    "04-approval",
    "Free up disk space",
    "Clean up the old Docker images, we're out of disk",
    _approval,
    until: "docker image prune -a -f",
    held: true,
    history: [
      (
        "My laptop says the disk is almost full. What's taking the space?",
        "Your home folder holds **212 GB**. The biggest folders are:\n\n"
            "- `~/Movies`: 41 GB\n"
            "- Docker's data: 36 GB\n"
            "- `~/Library/Caches`: 18 GB",
      ),
      (
        "Can you clear the caches first?",
        "Cleared **14.6 GB** from `~/Library/Caches`. I left the browser "
            "caches alone so you stay signed in to your sites.",
      ),
    ],
  ),
  const VoiceScreen("05-voice"),
  const MarketplaceScreen("06-marketplace"),
];

final _boundary = GlobalKey();

Future<void> _pump(WidgetTester tester, TestApp app, Widget home) => app.pump(
  tester,
  RepaintBoundary(key: _boundary, child: home),
  settle: false,
);

/// A shot taken before its screen is ready is a wrong image that passes, so
/// one that never gets there fails instead. Bound by real time, since how long
/// the marketplace's avatars take varies by run, and no settle after, since
/// the voiceprint never rests.
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail("never drew $finder");
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Copies [app]'s data directory for a look in the real app.
Future<void> _keep(TestApp app, Device device) async {
  final copy = Directory(p.join(_dataCopy, device.name));
  if (copy.existsSync()) copy.deleteSync(recursive: true);
  copy.parent.createSync(recursive: true);
  final run = await Process.run("cp", ["-R", app.config.dataDir, copy.path]);
  if (run.exitCode != 0) throw StateError("cp: ${run.stderr}");
}

Future<void> _save(WidgetTester tester, Device device, String file) async {
  final path = p.join(_out, device.store, device.name, "$file.png");
  await tester.runAsync(() async {
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: device.ratio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  // ignore: avoid_print
  print("wrote $path");
}

void main() {
  if (_out.isEmpty) {
    throw StateError("run through tool/screenshots.sh");
  }

  setUpAll(() async {
    await _loadFonts();
    await _fetchMarketplace();
  });

  // rootBundle caches each load's future, and one started on an earlier
  // test's fake clock never completes on this one's: the avatar presets.
  setUp(rootBundle.clear);

  for (final device in devices) {
    for (final screen in screens) {
      if (!screen.on(device)) continue;
      testWidgets(
        "${device.store}/${device.name}/${screen.file}",
        variant: TargetPlatformVariant.only(device.platform),
        timeout: const Timeout(Duration(minutes: 1)),
        (tester) async {
          tester.view
            ..physicalSize = device.pixels
            ..devicePixelRatio = device.ratio
            ..padding = FakeViewPadding(
              top: device.bars.top * device.ratio,
              bottom: device.bars.bottom * device.ratio,
            );
          addTearDown(tester.view.reset);

          final app = TestApp.create(
            voiceModels: voiceModelIds,
            marketplaceClient: FakeNetwork(_site, missingAs404: true),
          );
          addTearDown(app.dispose);

          await io(tester, () async {
            await app.seedSettings(AppSettings(licenceAccepted: true));
            await app.pickVoiceModels();
            for (final title in _pastChats) {
              await app.seedChat(title: title);
            }
            // The other demo chats, finished, so the sidebar and the data
            // copy hold all of them.
            for (final other in screens.whereType<ChatScreen>()) {
              if (other != screen) await other.seed(app, finished: true);
            }
          });

          await screen.show(tester, app);
          await _save(tester, device, screen.file);
          if (_dataCopy.isNotEmpty && screen == screens.last) {
            await tester.runAsync(() => _keep(app, device));
          }
        },
      );
    }
  }
}
