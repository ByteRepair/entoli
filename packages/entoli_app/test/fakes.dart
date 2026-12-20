import "package:entoli_core/model/l10n/translation.dart";
import "dart:async";
import "dart:convert";
import "dart:io";

import "package:archive/archive.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show
        CliProvider,
        CliRelease,
        CliSession,
        CliSessionSpec,
        ClaudeCliProvider,
        CodexCliProvider;
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_shell/entoli_shell.dart" show CliProcess, HostCliGuest;
import "package:http/http.dart" as http;
import "package:entoli_app/data/local/local_instance.dart";
import "package:entoli_app/data/local/local_prefill.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_app/data/sync/peers.dart" show PeerState;
import "package:entoli_app/data/sync/sync_hub.dart"
    show CopyProgress, RemoteChatEntry, RemoteProject;
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_restart.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/model/clipboard_files.dart";
import "package:entoli_core/model/backup_handoff.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/shell_job.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/assistant_launch.dart";
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/link_launcher.dart";
import "package:entoli_core/model/link_opener.dart";
import "package:entoli_core/model/share_sheet.dart";
import "package:entoli_core/view/code_scanner.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/local_model_store.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/provider_usage.dart";
import "package:entoli_core/model/file_watches.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/model/trigger.dart";
import "package:entoli_core/model/trigger_runner.dart";
import "package:entoli_core/model/turn_sender.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/permission.dart" show PermissionClassifier;
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_core/model/secret_store.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/relay_signaling.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_app/providers.dart"
    show
        CopiesInProgress,
        DeviceProjects,
        MirrorsLoading,
        PairedDevices,
        RemoteChats,
        RemoteProjectNotifier;
import "package:entoli_app/app/app_items.dart";
import "package:entoli_app/app/app_menus.dart";
import "package:entoli_app/app/mirror_controller.dart";
import "package:uuid/uuid.dart";

/// A [LinkLauncher] that records what it was handed and opens nothing.
class FakeLinkLauncher implements LinkLauncher {
  final List<Uri> external = [];
  final List<Uri> inAppBrowser = [];

  @override
  Future<bool> openExternal(Uri url) async {
    external.add(url);
    return true;
  }

  @override
  Future<bool> openInAppBrowser(Uri url, {required String title}) async {
    inAppBrowser.add(url);
    return true;
  }
}

/// A [ShareSheet] that records what it was handed and says it took it.
class FakeShareSheet implements ShareSheet {
  final List<Uri> shared = [];

  @override
  Future<bool> shareLink(Uri link, {Rect? origin}) async {
    shared.add(link);
    return true;
  }
}

/// A [CodeScanner] with no camera: its view is empty and reads nothing.
class FakeCodeScanner implements CodeScanner {
  @override
  Widget view({
    required bool Function(String code) onCode,
    required WidgetBuilder refused,
    required Widget Function(BuildContext context, String reason) failed,
  }) => const SizedBox.shrink();
}

/// A [LinkOpener] that records what it was asked to open, for UI tests that
/// assert on the call rather than on a browser opening.
class FakeLinkOpener implements LinkOpener {
  final List<Uri> opened = [];
  final List<
    ({String chatId, String artifactId, String entryFile, String? title})
  >
  openedArtifacts = [];

  @override
  Future<void> open(BuildContext context, Uri url) async => opened.add(url);

  /// Every sign-in page opened, apart from [opened].
  final List<Uri> signIns = [];

  /// False is a device with no browser to open one in.
  var opensSignIns = true;

  @override
  Future<bool> openSignIn(
    BuildContext context,
    Uri url, {
    required String title,
  }) async {
    signIns.add(url);
    return opensSignIns;
  }

  @override
  Future<void> openArtifact(
    BuildContext context,
    String chatId,
    String artifactId, {
    required String entryFile,
    String? title,
  }) async => openedArtifacts.add((
    chatId: chatId,
    artifactId: artifactId,
    entryFile: entryFile,
    title: title,
  ));
}

/// The models [testProvider] is answered with, labelled the way the real
/// registry labels them: `<provider display name> · <model id>`, and
/// deliberately out of order so tests can assert the UI sorts them.
final testProviderModels = [
  for (final id in ["qwen-2.5", "claude-sonnet-4", "llama-3", "claude-haiku-3"])
    ModelOption(providerId: testProviderId, modelId: id, label: "Test · $id"),
];

/// [models] as the model catalog, as models.dev would list them: each one
/// able to answer turns, and fetched, so no page reads as offline.
void seedCatalog(List<ModelOption> models) =>
    ModelCatalog.notifier.value = ModelCatalog.parse(
      jsonEncode({
        ModelCatalog.fetchedKey: "2026-01-01T00:00:00.000",
        for (final provider in models.map((m) => m.providerId).toSet())
          provider: {
            "models": {
              for (final m in models.where((m) => m.providerId == provider))
                m.modelId: {"tool_call": true},
            },
          },
      }),
    );

/// The provider the model-picker tests configure: one entry with both defaults
/// named, so the injected "Default" entry has something to point at.
const testProviderId = "test";
const testProvider = LlmProviderConfig(
  id: testProviderId,
  name: "Test",
  catalogId: testProviderId,
  api: LlmApi.openai,
  baseUrl: "https://test.example/v1",
  defaultModelId: "glm-5.3-flash",
  defaultLightModelId: "nemotron-3-nano:30b",
);

/// A library whose skills include two names sharing a prefix, so tests can
/// assert the menu filters, and whose entries are deliberately out of order.
PromptLibrary testLibrary() => PromptLibrary([
  _doc(CompletionKind.skill, "review", "review changes"),
  _doc(CompletionKind.skill, "revert", "undo the last turn"),
  _doc(CompletionKind.skill, "init", "guided AGENTS.md setup"),
  _doc(CompletionKind.agent, "explore", "fast codebase search"),
  _doc(CompletionKind.agent, "build", "the default agent"),
]);

PromptDocument _doc(CompletionKind kind, String name, String description) =>
    PromptDocument.parse(
      kind,
      name,
      "---\ndescription: $description\n---\n\nDo $name.\n",
    );

/// A real 1x1 PNG: the chip decodes what it is given, so a stand-in string of
/// bytes would fail the codec rather than render.
final onePixelPng = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
);

/// An attachment with recognisable bytes, so a test can follow the same file
/// from the composer to the backend and back off disk.
Attachment testAttachment(
  String filename, {
  String mimeType = "text/plain",
  List<int> bytes = const [104, 105],
}) => Attachment(
  filename: filename,
  mimeType: mimeType,
  bytes: Uint8List.fromList(bytes),
);

/// The menu bar, keeping what it was last shown: each item's title and
/// whether it was enabled, in any menu. [pick] is the user choosing one.
class FakeAppMenus implements AppMenus {
  Map<String, ({AppItem item, bool enabled})> shown = {};
  void Function(AppItem item)? _picked;

  @override
  bool get available => true;

  @override
  set onPicked(void Function(AppItem item)? picked) => _picked = picked;

  @override
  void show(
    List<AppMenu> menus, {
    required String Function(AppMenu menu) menuTitle,
    required String Function(AppItem item) title,
    required bool Function(AppItem item) enabled,
  }) => shown = {
    for (final menu in menus)
      for (final group in menu.groups)
        for (final item in group)
          title(item): (item: item, enabled: enabled(item)),
  };

  void pick(String title) => _picked!(shown[title]!.item);
}

/// The automatic update's platform half, as a test sees it: whether the
/// settings page draws its row. The harness default is the unavailable one,
/// which is every non-desktop answer.
class FakeAppUpdateHost implements AppUpdateHost {
  FakeAppUpdateHost({this.available = false});

  @override
  final bool available;

  @override
  Future<void> check({required String? version, required bool enabled}) async {}
}

/// The platform's hold on the process, which a test has none of. Records what
/// it was told of each kind, and [stop] is one of the notifications' Stop being
/// pressed.
class FakeBackgroundWork implements BackgroundWork {
  final List<int> told = [];
  final List<bool> listened = [];
  final List<DownloadNotice?> downloads = [];
  final List<String?> prefills = [];
  final List<SyncNotice?> synced = [];
  final List<String?> signIns = [];
  final List<bool> setups = [];
  final List<BackupWork?> backups = [];
  final _stops = StreamController<BackgroundJob>.broadcast();

  @override
  Future<void> running(int turns) async => told.add(turns);

  @override
  Future<void> listening(bool active) async => listened.add(active);

  @override
  Future<void> downloading(DownloadNotice? notice) async =>
      downloads.add(notice);

  @override
  Future<void> prefilling(String? model) async => prefills.add(model);

  @override
  Future<void> syncing(SyncNotice? notice) async => synced.add(notice);

  @override
  Future<void> signingIn(String? plan) async => signIns.add(plan);

  @override
  Future<void> settingUp(bool active) async => setups.add(active);

  @override
  Future<void> backingUp(BackupWork? work) async => backups.add(work);

  @override
  Stream<BackgroundJob> get stopRequests => _stops.stream;

  void stop([BackgroundJob job = BackgroundJob.turns]) => _stops.add(job);
}

/// What a turn would serve with under the default settings, but for [device]
/// and how many prompts are kept — none unless a test says, so the prompt
/// cache stays out of every test that is not about it. A load is reused only
/// under the same options, so [testWarmup] is built from this too.
LocalOptions testLocalOptions({
  String? device,
  int keptPrompts = 0,
  int maxRunning = 1,
}) => LocalOptions.fromSettings(
  AppSettings(
    localModelDevice: device,
    localModelKvCachePrompts: keptPrompts,
    maxLocalModels: maxRunning,
  ),
);

/// The prefill's [Warmup], with the settings a test cares about and defaults
/// for the rest. One spelling: the record has five option fields, and a rename
/// of any of them should not be a hunt through the suite.
Warmup Function() testWarmup({
  int kvCachePrompts = 0,
  List<LlmMessage> messages = const [
    LlmMessage(role: LlmRole.system, text: "system prompt body"),
    LlmMessage(role: LlmRole.user, text: "Hello"),
  ],
  List<LlmTool> tools = const [],
}) =>
    () => (
      options: testLocalOptions(keptPrompts: kvCachePrompts),
      messages: messages,
      tools: tools,
    );

/// A user message as the app would have logged one, for the tests that hand a
/// turn to an agent or a backend. `sendPrompt` and `BuiltinAgent.run` take the
/// message rather than its text, since what the model is shown of a turn is the
/// message plus what is recorded on it — see "The projection".
Message userMessage(
  String text, {
  DateTime? at,
  List<String> references = const [],
  List<MessagePart> files = const [],
}) => Message(
  id: "u1",
  role: MessageRole.user,
  createdAt: at ?? DateTime(2026),
  parts: [
    ...files,
    MessagePart.text(text: text),
  ],
  references: references,
);

/// Stands in for the platform's folder and file choosers.
class FakeFilePicker implements FilePicker {
  /// What the next folder pick returns. Null is a cancelled dialog.
  String? scripted;

  @override
  Future<String?> folder({required String confirmLabel}) async => scripted;

  /// What the next file pick returns, by path; the first of them for a single
  /// file. Empty is a cancelled dialog.
  List<String> scriptedFiles = const [];

  @override
  Future<PickedFile?> file({String? confirmLabel, FileTypes? types}) async =>
      scriptedFiles.map(FakePickedFile.new).firstOrNull;

  /// What the next files pick returns after [scriptedFiles], held in memory
  /// for a widget test, where a read of the disk would not land.
  List<Attachment> scriptedAttachments = const [];

  /// The filter each files pick was asked with, in order.
  final List<FileTypes?> asked = [];

  @override
  Future<List<PickedFile>> files({
    String? confirmLabel,
    FileTypes? types,
  }) async {
    asked.add(types);
    return [
      for (final path in scriptedFiles) FakePickedFile(path),
      for (final attachment in scriptedAttachments) _HeldFile(attachment),
    ];
  }

  /// How many times the photo library was opened.
  var imagesAsked = 0;

  @override
  Future<List<PickedFile>> images() async {
    imagesAsked++;
    return [for (final a in scriptedAttachments) _HeldFile(a)];
  }

  @override
  bool canTakePhoto = false;

  /// What the next photo returns, held in memory. Null is a cancelled camera.
  Attachment? scriptedPhoto;

  @override
  Future<PickedFile?> photo() async =>
      scriptedPhoto == null ? null : _HeldFile(scriptedPhoto!);
}

class _HeldFile implements PickedFile {
  const _HeldFile(this._attachment);

  final Attachment _attachment;

  @override
  String get path => _attachment.filename;

  @override
  String get name => _attachment.filename;

  @override
  String? get mimeType => _attachment.mimeType;

  @override
  Future<Uint8List> readAsBytes() async => _attachment.bytes;
}

/// A picked file on the real disk, which is where a test's files are.
class FakePickedFile implements PickedFile {
  const FakePickedFile(this.path);

  @override
  final String path;

  @override
  String get name => p.basename(path);

  @override
  String? get mimeType => null;

  @override
  Future<Uint8List> readAsBytes() => File(path).readAsBytes();
}

/// Stands in for the runner's clipboard channel.
class FakeClipboardFiles implements ClipboardFiles {
  /// What a paste finds. Empty is a clipboard holding text.
  List<Attachment> files = const [];

  @override
  Future<bool> hasFiles() async => files.isNotEmpty;

  @override
  Future<List<Attachment>> read() async => files;
}

/// The app building itself again, which a test has no `AppRoot` to do. The work
/// handed to it still runs — that is a restore, and a fake that swallowed it
/// would leave every test asserting on a data directory nothing had touched.
class FakeAppRestart implements AppRestart {
  /// Those whose work has run.
  var restarts = 0;

  /// Heard as a restart begins, before its work runs.
  void Function()? onRestart;

  @override
  Future<void> restart({Future<void> Function()? whileStopped}) async {
    onRestart?.call();
    await whileStopped?.call();
    restarts++;
  }
}

/// The save dialog and the chooser a backup leaves and arrives through, neither
/// of which a test can answer. What was saved is kept so a test can read the
/// document back, which is the only witness there is that Export did anything.
class FakeBackupHandoff implements BackupHandoff {
  /// Each one written into [dir], where the save dialog would have put it.
  final List<({String name, String path})> saved = [];

  /// Where the next pick answers. Null is a cancelled chooser.
  String? scripted;

  /// Where saves land, made on the first; removed by [dispose].
  Directory? dir;

  @override
  Future<bool> save(
    String name,
    Future<void> Function(String path) write, {
    required FileTypes types,
  }) async {
    final into = dir ??= await Directory.systemTemp.createTemp("backups_");
    final path = p.join(into.path, "${saved.length}-$name");
    await write(path);
    saved.add((name: name, path: path));
    return true;
  }

  @override
  Future<String?> pick() async => scripted;

  Future<void> dispose() async => dir?.delete(recursive: true);
}

/// The system's assistant gesture, as the app sees it. [pending] is a launch
/// Kotlin noticed before Dart was listening — the gesture that started the app
/// — and [launch] is one arriving while it is already up.
class FakeAssistantLaunch implements AssistantLaunch {
  FakeAssistantLaunch({this.hasGesture = true});

  /// A launch waiting to be claimed. Taken once, the way the real one is.
  bool pending = false;

  final _arrived = StreamController<void>.broadcast();

  @override
  Stream<void> get launched => _arrived.stream;

  /// False is where no gesture exists — an iOS — and the settings section
  /// hides; true, every existing test's default, is an Android.
  @override
  final bool hasGesture;

  @override
  Future<bool> take() async {
    final had = pending;
    pending = false;
    return had;
  }

  void launch() {
    pending = true;
    _arrived.add(null);
  }
}

/// The alarm port a trigger is set against, with the answers a test wants
/// to control. [fire] and [tap] are the two things Android does on its own:
/// an alarm going off, and a notification being tapped.
class FakeReminderAlarms implements ReminderAlarms {
  FakeReminderAlarms({this.available = true, this.schedulesOverride});

  @override
  final bool available;

  /// Set where a test wants the "fires with the app closed" answer rather
  /// than the default one [available] gives, which is Android's.
  final bool? schedulesOverride;

  @override
  bool get schedules => schedulesOverride ?? available;

  var exact = true;
  var notifications = true;

  /// Whether the platform would hold the process for a turn started now.
  var canHold = true;

  /// How many times the hold an alarm took has been released.
  var released = 0;

  final scheduled = <int, DateTime>{};
  final cancelled = <int>[];
  final posted =
      <({String title, String body, String? chatId, String channel})>[];

  List<String> pendingFired = [];
  String? pendingOpen;

  final _nudges = StreamController<void>.broadcast();
  final _opens = StreamController<String>.broadcast();

  /// An alarm firing: held like the real one is, then nudged.
  void fire(String id) {
    pendingFired = [...pendingFired, id];
    _nudges.add(null);
  }

  /// A completion notification tapped.
  void tap(String chatId) {
    pendingOpen = chatId;
    _opens.add(chatId);
  }

  @override
  Future<bool> exactAllowed() async => exact;

  @override
  Future<void> requestExact() async {
    exact = true;
  }

  @override
  Future<bool> notificationsAllowed() async => notifications;

  @override
  Future<void> requestNotifications() async {
    notifications = true;
  }

  @override
  Future<void> schedule(
    int requestCode,
    DateTime at, {
    String? calendar,
    String? label,
    String? chatId,
  }) async {
    scheduled[requestCode] = at;
  }

  @override
  Future<void> cancel(int requestCode) async {
    cancelled.add(requestCode);
    scheduled.remove(requestCode);
  }

  /// Codes the fake says it still holds beyond what a diff wanted — the
  /// launchd jobs a previous launch left behind. Empty unless a test writes
  /// it, which is every platform's honest answer but macOS's to fill.
  List<int> staleHeld = [];

  @override
  Future<List<int>> staleCodes(Set<int> wanted) async => [
    for (final code in staleHeld)
      if (!wanted.contains(code)) code,
  ];

  @override
  Future<bool> canHoldTurn() async => canHold;

  @override
  Future<void> doneFiring() async {
    released++;
  }

  @override
  Future<void> notify({
    required String title,
    required String body,
    String? chatId,
    String channel = ReminderAlarms.defaultChannel,
  }) async {
    posted.add((title: title, body: body, chatId: chatId, channel: channel));
  }

  @override
  Future<List<String>> takeFired() async {
    final taken = pendingFired;
    pendingFired = [];
    return taken;
  }

  @override
  Stream<void> get fired => _nudges.stream;

  @override
  Future<String?> takeOpenChat() async {
    final taken = pendingOpen;
    pendingOpen = null;
    return taken;
  }

  @override
  Stream<String> get openChat => _opens.stream;
}

/// What a workspace file can do outside the app, which no test can drive: no
/// viewer opens, no share sheet appears. The capability flags are the point —
/// the explorer draws a different toolbar on a desktop and on Android, and the
/// named constructors are those two.
class FakeFileHandoff implements FileHandoff {
  FakeFileHandoff({bool canReveal = false, this.canShare = false})
    : fileManager = canReveal ? Phrase((tr) => tr.model.fileManager) : null;

  /// A desktop: a file manager and a viewer, nothing else.
  factory FakeFileHandoff.desktop() => FakeFileHandoff(canReveal: true);

  /// Android: the share sheet both ways.
  factory FakeFileHandoff.android() => FakeFileHandoff(canShare: true);

  @override
  final Phrase? fileManager;
  @override
  final bool canShare;

  final List<String> opened = [];
  final List<String> revealed = [];
  final List<List<String>> exported = [];

  /// What another app has shared and nothing has claimed. Emptied by
  /// [takeShare], the way the real one is.
  List<IncomingFile> pendingShare = const [];

  final _arrived = StreamController<void>.broadcast();

  @override
  Stream<void> get shareArrived => _arrived.stream;

  /// A share arriving while the app is already up.
  void share(List<IncomingFile> files) {
    pendingShare = files;
    _arrived.add(null);
  }

  @override
  Future<void> open(String path) async => opened.add(path);

  @override
  Future<void> reveal(String dir) async => revealed.add(dir);

  @override
  Future<void> export(List<String> paths) async => exported.add(paths);

  @override
  Future<Uint8List> readOpened(OpenedFile file) => switch (file) {
    OpenedPath(:final path) => File(path).readAsBytes(),
    OpenedContent() => throw UnsupportedError("no content URIs in a test"),
  };

  @override
  Future<List<IncomingFile>> takeShare() async {
    final files = pendingShare;
    pendingShare = const [];
    return files;
  }
}

/// A file arriving from outside, with recognisable bytes so a test can follow
/// the same one from a share into a workspace.
IncomingFile incomingFile(String path, [String text = "hi"]) =>
    _IncomingBytes(path, Uint8List.fromList(text.codeUnits));

class _IncomingBytes extends IncomingFile {
  const _IncomingBytes(super.path, this.bytes);

  final Uint8List bytes;

  @override
  Future<void> writeTo(File target) => target.writeAsBytes(bytes);
}

/// A chat's background jobs as a test sets them.
class FakeShellJobs implements ChatShellJobs {
  FakeShellJobs(this.inbox);

  /// The chat's, where a job's end goes as the backend would post it.
  final ChatInbox inbox;

  @override
  final ValueNotifier<List<ShellJob>> jobs = ValueNotifier(const []);

  /// What each job's log reads, by id.
  final Map<int, String> logs = {};

  /// The jobs [stop] was asked to stop.
  final List<int> stopped = [];

  /// Where a test ends a job: what it ran and how it went, to the inbox.
  JobReport end({
    required String callId,
    required String command,
    required JobEnd end,
  }) {
    final report = JobReport(callId: callId, command: command, end: end);
    inbox.post(report);
    return report;
  }

  @override
  Future<void> stop(int id) async => stopped.add(id);

  @override
  Stream<String> log(ShellJob job) => Stream.value(logs[job.id] ?? "");
}

/// A chat's sub-agents at work, as a test sets them.
class FakeSubAgents implements ChatSubAgents {
  @override
  final ValueNotifier<List<RunningSubAgent>> running = ValueNotifier(const []);

  /// The sub-agents [stop] was asked to stop.
  final List<String> stopped = [];

  @override
  Future<void> stop(String id) async => stopped.add(id);

  @override
  Future<void> interrupting(Future<void> Function() stop) => stop();

  @override
  Future<void> carryOnBackground(List<Message> conversation) async {}

  @override
  final ValueNotifier<List<ToolApproval>> approvals = ValueNotifier(const []);

  @override
  Future<bool> respondApproval(
    String id,
    ApprovalResponse response, {
    ToolApproval? approval,
  }) async => false;
}

class FakeBackend implements AgentBackend {
  var _created = 0;

  @override
  int get subAgentsAtOnce => 8;

  /// Which chats have a turn running. Driven by hand — a scripted turn is over
  /// the moment its events are yielded — so a test of the foreground service
  /// sets it and watches what follows.
  @override
  final ValueNotifier<Set<String>> runningTurns = ValueNotifier(const {});

  /// The memory notes a test wants the page to see: a real holder, so a test
  /// adds one the way the backend would.
  final MemoryNotes memoryNoteHolder = MemoryNotes();

  @override
  Stream<MemoryNote> get memoryNotes => memoryNoteHolder.notes;

  /// A real feed, so a test writes a sub-agent's records the way the backend
  /// would.
  @override
  final SubAgentFeed subAgents = SubAgentFeed();

  /// Each chat's background jobs, set by a test the way the backend would.
  final Map<String, FakeShellJobs> jobs = {};

  @override
  FakeShellJobs jobsOf(String chatId) =>
      jobs.putIfAbsent(chatId, () => FakeShellJobs(inboxes.forChat(chatId)));

  /// The real thing: what a report is and how it is heard is the inbox's own.
  final ChatInboxes inboxes = ChatInboxes();

  @override
  ChatInbox inboxOf(ConversationRef conversation) => inboxes.of(conversation);

  @override
  Future<void> restoreInboxes(String chatId) async {}

  @override
  Future<Chat> createChat({String? title}) async {
    final now = DateTime.now();
    return Chat(
      state: ChatState(
        id: "fake-${++_created}",
        title: title ?? "New chat",
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  final List<({String prompt, String? model, String? provider})> questions = [];

  /// What `ask` answers. Null is a model that could not answer.
  String? scriptedAnswer;

  @override
  Future<String?> ask(
    String prompt, {
    required String? model,
    required String? provider,
  }) async {
    questions.add((prompt: prompt, model: model, provider: provider));
    return scriptedAnswer;
  }

  /// The message itself rather than fields taken off it: what the model is
  /// shown of a turn is the whole message, so a test that wants the text, the
  /// date or what a `/skill` meant asks the message for it.
  final List<
    ({
      Message prompt,
      String participant,
      bool mayDecline,
      List<Message> history,
      List<ConversationCompaction> compactions,
      TurnSettings settings,
    })
  >
  prompts = [];

  /// What the next turn streams back. Defaults to an immediate, empty reply.
  List<AgentEvent> scriptedEvents = const [DoneEvent()];

  /// What each of the next turns streams back, one entry per call: a retry
  /// round takes a different reply from the send that started it, and this is
  /// how a test scripts the whole sequence. [scriptedEvents] is still read
  /// first, so a test setting either gets what it set.
  List<List<AgentEvent>> scriptedRounds = const [];

  /// [scriptedRounds] per participant, read before them: turns run in
  /// parallel reach the backend in either order.
  Map<String, List<List<AgentEvent>>> scriptedFor = {};

  List<AgentEvent> _next(String participant) {
    final own = scriptedFor[participant];
    if (own != null && own.isNotEmpty) return own.removeAt(0);
    return scriptedRounds.isEmpty ? scriptedEvents : scriptedRounds.removeAt(0);
  }

  /// When set, the turn stays open after the scripted events, the way a real
  /// one does while the backend is still working.
  Completer<void>? hold;

  @override
  Stream<AgentEvent> sendPrompt(
    ConversationRef conversation,
    Message prompt, {
    required String participant,
    bool mayDecline = false,
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    TurnSettings settings = const TurnSettings(),
    SteerInbox? steers,
  }) async* {
    prompts.add((
      prompt: prompt,
      participant: participant,
      mayDecline: mayDecline,
      history: history,
      compactions: compactions,
      settings: settings,
    ));
    this.steers = steers;
    yield* Stream.fromIterable(_next(participant));
    yield* _held();
  }

  /// The same for `resumeTurn`, minus the prompt it does not have.
  final List<
    ({String participant, List<Message> history, TurnSettings settings})
  >
  resumes = [];

  @override
  Stream<AgentEvent> resumeTurn(
    ConversationRef conversation, {
    required String participant,
    List<Message> history = const [],
    List<ConversationCompaction> compactions = const [],
    TurnSettings settings = const TurnSettings(),
    SteerInbox? steers,
  }) async* {
    resumes.add((
      participant: participant,
      history: history,
      settings: settings,
    ));
    this.steers = steers;
    yield* Stream.fromIterable(_next(participant));
    yield* _held();
  }

  /// The inbox of the turn opened last: what the user has said to it.
  SteerInbox? steers;

  final StreamController<AgentEvent> _pushed =
      StreamController<AgentEvent>.broadcast();

  /// Read what was said to the running turn, the way the agent does between
  /// steps. Reaches a turn held open by [hold].
  void deliverSteers() {
    for (final said in steers?.take() ?? const <Message>[]) {
      _pushed.add(SteerEvent(said));
    }
  }

  /// Have a turn held open by [hold] go on with [event].
  void push(AgentEvent event) => _pushed.add(event);

  /// Fail a turn held open by [hold], which ends it once the hold is let go.
  void failHeld(String message) => _pushed.add(ErrorEvent(message));

  /// While [hold] is set, the turn stays open and streams what is pushed.
  Stream<AgentEvent> _held() {
    final held = hold;
    if (held == null) return const Stream.empty();
    final out = StreamController<AgentEvent>();
    final sub = _pushed.stream.listen(out.add);
    held.future.whenComplete(() async {
      await sub.cancel();
      await out.close();
    });
    return out.stream;
  }

  /// The chats whose sessions were dropped, in order.
  final List<String> resets = [];

  @override
  Future<void> resetSession(ConversationRef conversation) async =>
      resets.add(conversation.chatId);

  /// What `compact` answers. Null is a summarizer that said nothing; set a
  /// record for a scripted summary, whose `upToMessageId` is the history's
  /// last message.
  String? scriptedSummary;

  /// Why a compaction with no [scriptedSummary] came back empty.
  static const compactFailure = "The summarizer gave back an empty summary.";

  final List<({String? instructions, int historyLength})> compactionCalls = [];

  /// When set, `compact` answers only once it completes: a summarizer still
  /// reading.
  Completer<void>? compactHold;

  @override
  Future<CompactOutcome> compact(
    ConversationRef conversation, {
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    required TurnSettings settings,
    required String? instructions,
    required String viewer,
  }) async {
    compactionCalls.add((
      instructions: instructions,
      historyLength: history.length,
    ));
    await compactHold?.future;
    if (scriptedSummary == null) return const NotCompacted(compactFailure);
    return Compacted(
      ConversationCompaction(
        upToMessageId: history.lastOrNull?.id ?? "",
        summary: scriptedSummary!,
      ),
    );
  }

  @override
  int? usageFor(String chatId) => usageHolder[chatId];

  /// What `usageFor` answers, keyed by chat id, in context tokens.
  final Map<String, int> usageHolder = {};

  @override
  int? contextWindowOf(ModelChoice choice) => windowHolder[choice.modelId];

  /// What `contextWindowOf` answers, keyed by model id.
  final Map<String?, int> windowHolder = {};

  @override
  Future<List<ProviderUsage>> providerUsage(String providerId) async =>
      providerUsageHolder[providerId] ?? const [];

  /// What `providerUsage` answers, keyed by provider id.
  final Map<String, List<ProviderUsage>> providerUsageHolder = {};

  @override
  Future<void> shutdown() async {}

  final List<String> aborted = [];

  @override
  Future<void> abort(ConversationRef conversation) =>
      abortChat(conversation.chatId);

  @override
  Future<void> abortChat(String chatId) async {
    aborted.add(chatId);
    runningTurns.value = runningTurns.value.difference({chatId});
  }

  final List<({String approvalId, ApprovalResponse response})> approvals = [];

  @override
  Future<void> respondApproval(
    String chatId,
    String approvalId,
    ApprovalResponse response,
  ) async {
    approvals.add((approvalId: approvalId, response: response));
  }

  final List<({String requestId, List<String?> answers})> answered = [];

  @override
  Future<void> respondQuestions(
    String chatId,
    String requestId,
    List<String?> answers,
  ) async {
    answered.add((requestId: requestId, answers: answers));
  }

  final List<String> disposed = [];

  /// The shells [closeChatShell] ended, as the chat and the project it left.
  final List<(String, String?)> closedShells = [];

  @override
  Future<void> disposeChat(String chatId) async => disposed.add(chatId);

  @override
  void closeChatShell(String chatId, {required String? project}) =>
      closedShells.add((chatId, project));

  /// Two providers, two models each, deliberately not in alphabetical order so
  /// tests can assert the UI sorts them.
  List<ModelOption> modelList = const [
    ModelOption(
      providerId: "ollama-cloud",
      modelId: "llama-3",
      label: "Llama 3",
    ),
    ModelOption(
      providerId: "ollama-cloud",
      modelId: "qwen-2.5",
      label: "Qwen 2.5",
    ),
    ModelOption(
      providerId: "anthropic",
      modelId: "claude-sonnet-4",
      label: "Claude Sonnet 4",
    ),
    ModelOption(
      providerId: "anthropic",
      modelId: "claude-haiku-3",
      label: "Claude Haiku 3",
    ),
  ];

  @override
  Future<List<ModelOption>> models() async => modelList;

  /// What [resolveModel] resolves against, and what this platform can run.
  List<LlmProvider> Function() providers = () => const [];
  bool cutsUtterances = true;

  /// Every model asked for to run, rather than to look at.
  final resolved = <ModelRef>[];

  @override
  PermissionClassifier? classifier(ModelChoice model) => null;

  @override
  T? resolveModel<T extends Model>(ModelRef ref) {
    resolved.add(ref);
    if (speechToSpeech case final T model) return model;
    if (composed case final session?) {
      if (FakeTalker(ref, session) case final T model) return model;
    }
    return resolveIn<T>(
      providers(),
      ref,
      (_) => ModelHost.resolving(cutsUtterances: cutsUtterances),
    );
  }

  /// The speech-to-speech model every pick of one comes to.
  SpeechToSpeechModel? speechToSpeech;

  /// What every chat model's live conversation comes to.
  LiveSession? composed;
}

/// A `ChatStore` that keeps everything in memory, for the tests whose subject
/// is *what* gets written rather than where it lands. `FileChatStore` over a
/// temp directory is still what the store's own tests use — the layout on a
/// disk is the thing under test there — but a test asking which records a turn
/// produced does not need a filesystem, and polling one for them is how those
/// tests turn flaky.
class FakeChatStore implements ChatStore {
  final Map<String, ChatState> _states = {};
  final Map<String, List<ChatRecord>> _logs = {};
  final Map<String, ChatMeta> _metas = {};
  final Map<String, Map<String, Uint8List>> _resources = {};

  /// artifactId → relativePath → bytes, per chat.
  final Map<String, Map<String, Map<String, Uint8List>>> _artifacts = {};

  /// installId → package bytes, per chat.
  final Map<String, Map<String, Uint8List>> _skillInstalls = {};
  final Set<String> _projects = {};

  /// The chat's log, as it has been appended to. What the log tests assert on.
  List<ChatRecord> records(String chatId) =>
      List.unmodifiable(_logs[chatId] ?? const []);

  @override
  Future<void> append(String chatId, List<ChatRecord> records) async =>
      _logs.putIfAbsent(chatId, () => []).addAll(records);

  @override
  Future<void> saveState(ChatState state) async => _states[state.id] = state;

  @override
  Future<String> importChat(String dataDir, String chatId, {String? project}) =>
      throw UnimplementedError();

  @override
  Future<ChatState?> updateState(
    String chatId,
    ChatState? Function(ChatState? saved) change,
  ) async {
    final changed = change(_states[chatId]);
    if (changed != null) _states[chatId] = changed;
    return changed;
  }

  @override
  Future<Chat> load(String id) async {
    final state = _states[id];
    if (state == null) throw StateError("no chat $id");
    return chatFrom(state, records(id));
  }

  @override
  Future<ChatState?> loadState(String id) async => _states[id];

  @override
  Future<List<ChatRecord>> readRecords(String chatId) async => records(chatId);

  final Map<String, List<ChatRecord>> _subAgents = {};

  /// A finished sub-agent's transcript, as [readSubAgentRecords] answers it.
  void stageSubAgent(String chatId, String callId, List<ChatRecord> records) =>
      _subAgents["$chatId/$callId"] = records;

  @override
  Future<void> appendSubAgentRecords(
    String chatId,
    String agentId,
    List<ChatRecord> records,
  ) async => _subAgents["$chatId/$agentId"] = [
    ...?_subAgents["$chatId/$agentId"],
    ...records,
  ];

  @override
  Future<List<ChatRecord>> readSubAgentRecords(
    String chatId,
    String callId,
  ) async => _subAgents["$chatId/$callId"] ?? const [];

  @override
  Future<List<ChatState>> list() async =>
      _states.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  @override
  Future<List<String>> listProjects() async => _projects.toList()..sort();

  @override
  Future<String?> projectOf(String chatId) async => _states[chatId]?.project;

  @override
  Future<void> createProject(String name) async => _projects.add(name);

  @override
  Future<void> deleteProject(String name) async {
    _projects.remove(name);
    for (final id
        in _states.entries
            .where((e) => e.value.project == name)
            .map((e) => e.key)
            .toList()) {
      await delete(id);
    }
  }

  @override
  Future<void> moveChat(String chatId, String? project) async {
    final state = _states[chatId];
    if (state != null) _states[chatId] = state.copyWith(project: project);
  }

  @override
  Future<void> delete(String id) async {
    _states.remove(id);
    _logs.remove(id);
    _metas.remove(id);
    _resources.remove(id);
    _artifacts.remove(id);
  }

  @override
  Future<String> saveResource(
    String chatId,
    String filename,
    Uint8List bytes,
  ) async {
    final resource = resourceName(filename);
    _resources.putIfAbsent(chatId, () => {})[resource] = bytes;
    return resource;
  }

  @override
  Future<Uint8List?> readResource(String chatId, String resource) async =>
      _resources[chatId]?[resource];

  @override
  Future<void> deleteResource(String chatId, String resource) async =>
      _resources[chatId]?.remove(resource);

  @override
  Future<void> lockResources(String chatId) async {}

  @override
  Future<String> createArtifact(
    String chatId,
    String sourceDir,
    String entryFile, {
    String? project,
  }) async {
    final artifactId = const Uuid().v4();
    _artifacts.putIfAbsent(chatId, () => {})[artifactId] = {
      entryFile: Uint8List.fromList(utf8.encode("<p>")),
    };
    return artifactId;
  }

  @override
  Future<void> updateArtifact(
    String chatId,
    String artifactId,
    String sourceDir,
    String entryFile, {
    String? project,
  }) async {
    // Record that an update happened; the fake doesn't actually copy.
    _artifacts.putIfAbsent(chatId, () => {}).putIfAbsent(artifactId, () => {});
  }

  final Map<String, String> _plans = {};

  /// A chat's `PLAN.md`, as [readPlan] answers it.
  void stagePlan(String chatId, String plan) => _plans[chatId] = plan;

  @override
  Future<String?> readPlan(String chatId) async => _plans[chatId];

  @override
  Future<Uint8List?> readArtifactZip(
    String chatId,
    String artifactId, {
    String? project,
  }) async {
    final files = _artifacts[chatId]?[artifactId];
    if (files == null || files.isEmpty) return null;
    final archive = Archive();
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      archive.add(ArchiveFile.bytes(name, bytes));
    }
    return ZipEncoder().encodeBytes(archive, autoClose: true);
  }

  /// Puts files into a staged artifact, the way the backend's publish does —
  /// what a sync test wants on the far side of the wire is the content the
  /// artifact holds, and `createArtifact` copies a source directory a test
  /// building a wire case has no reason to make.
  void stageArtifact(
    String chatId,
    String artifactId,
    Map<String, List<int>> files,
  ) => _artifacts.putIfAbsent(chatId, () => {})[artifactId] = {
    for (final MapEntry(key: name, value: bytes) in files.entries)
      name: Uint8List.fromList(bytes),
  };

  @override
  Future<String> artifactPath(
    String chatId,
    String artifactId, {
    String? project,
  }) async => "/tmp/test/$chatId/artifacts/$artifactId";

  @override
  Future<Uint8List?> readSkillInstall(String chatId, String installId) async =>
      _skillInstalls[chatId]?[installId];

  /// Stages a skill package under the fake, the way the backend would.
  void stageSkillInstall(String chatId, String installId, Uint8List bytes) =>
      _skillInstalls.putIfAbsent(chatId, () => {})[installId] = bytes;

  @override
  Future<ChatMeta> loadMeta(String chatId) async =>
      _metas[chatId] ?? ChatMeta();

  /// Thrown by the next [saveMeta] instead of writing: a disk that refused.
  Object? failSaveMeta;

  @override
  Future<void> saveMeta(String chatId, ChatMeta meta) async {
    if (failSaveMeta case final error?) {
      failSaveMeta = null;
      throw error;
    }
    _metas[chatId] = meta;
  }

  final Map<String, CardStates> cardStates = {};

  @override
  Future<CardStates> loadCardStates(String chatId) async =>
      cardStates[chatId] ?? CardStates.none;

  @override
  Future<void> saveCardStates(String chatId, CardStates states) async =>
      cardStates[chatId] = states;

  final unheard = <String, Map<String, List<Object?>>>{};

  @override
  Future<Map<String, List<Object?>>> loadUnheard(String chatId) async =>
      unheard[chatId] ?? const {};

  @override
  Future<void> saveUnheard(
    String chatId,
    Map<String, List<Object?>> kept,
  ) async => unheard[chatId] = kept;
}

/// Listening and speaking, with neither. [hear] is the user saying something
/// and [spoken] is what the reply came out as, which is the pair every voice
/// test is written against.
class FakeVoice extends Voice {
  FakeVoice({this.hasEngineInstalls = true, this.hasModelCatalog = true});

  /// False is a desktop: no engine installs to offer, so no missing-engine
  /// block. True is Android, the one platform the block is drawn for.
  @override
  final bool hasEngineInstalls;

  /// False is an iPhone: the engines are the whole of what can listen and
  /// speak, so the settings page draws neither list.
  @override
  final bool hasModelCatalog;

  /// The native picks the usable set is seeded with. Android's, unless a
  /// test makes this fake an iPhone's.
  @override
  ({String recognition, String speech}) nativePicks = (
    recognition: nativeRecognition.id,
    speech: nativeSpeech.id,
  );

  /// Set to make [start] throw, which is a model that will not load or a
  /// microphone the user said no to.
  String? refusal;

  /// Holds [start] open, as a model loading does, once [asked] says it began.
  Completer<void>? loading;
  final asked = Completer<void>();

  FakeVoiceSession? session;

  /// What the last [start] was asked to listen with. Null is a session that
  /// only speaks, which is what reading one message out asks for.
  RecognitionModel? listeningWith;

  /// What the last [start] was asked to hear and speak in.
  String? startedIn;

  /// What the settings page is offered as languages. Empty is every platform
  /// but Android, and an Android one whose synthesiser would not say.
  List<VoiceLanguage> languages = const [];

  @override
  Future<List<VoiceLanguage>> systemLanguages() async => languages;

  /// What the last [start] was asked to speak with.
  Speaking? speakingWith;

  @override
  Future<VoiceSession> start({
    Hearing? hearing,
    Speaking? speaking,
    int speaker = 0,
    String? language,
  }) async {
    if (refusal != null) throw StateError(refusal!);
    listeningWith = hearing is HearOnDevice ? hearing.model : null;
    speakingWith = speaking;
    startedIn = language;
    if (!asked.isCompleted) asked.complete();
    await loading?.future;
    return session = FakeVoiceSession();
  }
}

/// A live conversation with nobody at the other end: [say] is what the voice
/// reports, and [reports] what it was told, each with the hand-off it
/// answered.
class FakeLiveSession implements LiveSession {
  FakeLiveSession({this.canBeSpokenOver = true});

  @override
  final bool canBeSpokenOver;

  /// Set to make [open] throw.
  String? refusal;

  /// What it was opened under. Null until it is.
  String? instructions;

  /// What it was opened on, its lent tools and sight with the instructions.
  LiveBrief? brief;

  @override
  var watches = false;

  /// What it was told, [call] being the id of the one that answered.
  final reports = <({String result, String? call})>[];
  var microphone = false;

  /// Whether the device was let go rather than muted.
  var released = false;
  var hushed = 0;
  var closed = false;

  /// Holds [open], as a service slow to answer does.
  Completer<void>? connecting;

  final _events = StreamController<LiveEvent>();

  void say(LiveEvent event) => _events.add(event);

  @override
  Stream<LiveEvent> get events => _events.stream;

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  Future<void> open(LiveBrief brief) async {
    if (refusal != null) throw StateError(refusal!);
    this.brief = brief;
    instructions = brief.instructions;
    await connecting?.future;
    if (closed) throw LiveFailure.over;
  }

  @override
  void setMicrophone(bool on, {bool finish = false}) => microphone = on;

  @override
  void report(String result, {ToolCalled? to}) =>
      reports.add((result: result, call: to?.id));

  @override
  void hush() => hushed++;

  @override
  Future<void> close() async => closed = true;
}

/// A call's device half, with no device: [messages] is fed by [receive], and
/// [sent] is what went out on the channel.
class FakeLiveCall implements LiveCall {
  final sent = <String>[];
  final _messages = StreamController<String>();
  String? answer;
  var microphone = false;

  /// Whether the device was let go rather than muted.
  var released = false;
  var closed = false;

  void receive(Map<String, dynamic> event) => _messages.add(jsonEncode(event));

  @override
  Future<String> offer(String channel) async => "offer over $channel";

  @override
  Future<void> accept(String answer) async => this.answer = answer;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) => sent.add(message);

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  void setMicrophone(bool on) {
    microphone = on;
    if (on) released = false;
  }

  @override
  void releaseMicrophone() {
    microphone = false;
    released = true;
  }

  @override
  Future<void> close() async {
    closed = true;
    unawaited(_messages.close());
  }
}

/// The microphone and the speaker, with neither: [hear] is the microphone,
/// and [played] what was handed to the speaker.
class FakeLiveAudio implements LiveAudio {
  final played = <Uint8List>[];
  final _heard = StreamController<Uint8List>();
  final _speaking = StreamController<bool>();
  var microphone = false;

  /// Whether the device was let go rather than muted.
  var released = false;
  var hushed = 0;
  var closed = false;

  void hear(List<int> samples) => _heard.add(Uint8List.fromList(samples));

  void loseMicrophone(String why) =>
      _heard.addError(LiveFailure(Verbatim(why)));

  @override
  final cancelsEcho = true;

  /// Whether it was opened to play anything. Null until it is opened.
  bool? speaker;

  @override
  Future<void> open({bool speaker = true}) async => this.speaker = speaker;

  @override
  Stream<Uint8List> get heard => _heard.stream;

  @override
  Stream<bool> get speaking => _speaking.stream;

  @override
  void play(Uint8List samples) {
    if (played.isEmpty) _speaking.add(true);
    played.add(samples);
  }

  @override
  void hush() => hushed++;

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  void setMicrophone(bool on) {
    microphone = on;
    if (on) released = false;
  }

  @override
  void releaseMicrophone() {
    microphone = false;
    released = true;
  }

  @override
  Future<void> close() async => closed = true;
}

/// A speech-to-speech model holding [session].
class FakeSpeechToSpeech implements SpeechToSpeechModel {
  FakeSpeechToSpeech(this.session);

  final FakeLiveSession session;

  /// The voice it was last asked for.
  String? voice;

  @override
  final ref = (providerId: "fake", modelId: "live");
  @override
  final info = const ModelInfo(id: "live", converses: true);
  @override
  final voices = const <String>[];
  @override
  final sampler = null;

  @override
  LiveSession converse(LiveDevices devices, {String? voice}) {
    this.voice = voice;
    return session;
  }
}

class FakeTalker implements ChatModel {
  FakeTalker(this.ref, this._session);

  @override
  final ModelRef ref;
  @override
  ModelInfo get info => ModelInfo(id: ref.modelId);
  final LiveSession _session;

  @override
  LiveSession converse(Future<VoiceSession> Function() voice) => _session;
}

class FakeLiveDevices implements LiveDevices {
  final calls = <FakeLiveCall>[];

  @override
  LiveAudio audio() => FakeLiveAudio();

  @override
  LiveDial get dial => throw UnimplementedError();

  @override
  LiveCall call() {
    final call = FakeLiveCall();
    calls.add(call);
    return call;
  }
}

class FakeVoiceSession implements VoiceSession {
  final List<String> spoken = [];
  final _events = StreamController<VoiceEvent>.broadcast();

  var hushed = 0;
  var disposed = false;

  /// Holds [dispose], as a device slow to let go does.
  Completer<void>? disposing;

  /// Whether the microphone is open. A session opens shut and the controller
  /// asks for it, which is what taking turns is.
  var listening = false;

  /// How many times it was shut on the utterance in progress rather than over
  /// it, which is what muting asks for.
  var finished = 0;

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stopSpeaking() async => hushed++;

  @override
  Future<void> setListening(bool on, {bool finish = false}) async {
    // The contract a real session keeps: asking for what it is already doing
    // costs nothing. Without it a fake counts calls the platform never sees.
    if (on == listening) return;
    listening = on;
    if (!on && finish) finished++;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await disposing?.future;
    await _events.close();
  }

  void hear(String text) => _events.add(VoiceHeard(text));
  void hearing(String text) => _events.add(VoiceHearing(text));
  void hearOut() => _events.add(const VoiceHeardOut());
  void fallSilent() => _events.add(const VoiceFellSilent());
  void fail(Phrase message) => _events.add(VoiceFailed(message));
}

/// A Linux or two, without one on disk.
class FakeRootfsStore extends RootfsStore {
  FakeRootfsStore({Set<String> installed = const {}})
    : _installed = {...installed};

  final Set<String> _installed;

  final List<String> deleted = [];

  /// Holds a download open, so a test can see a row and a notification
  /// mid-flight. Without it an install lands at once.
  Completer<void>? installing;

  /// Fails the next install with this, then clears itself.
  Object? failNext;

  @override
  Future<Set<String>> installed() async => {..._installed};

  @override
  Future<String?> directoryOf(Rootfs rootfs) async =>
      directoryOfSync(rootfs.id);

  @override
  String? directoryOfSync(String id) =>
      _installed.contains(id) ? "/rootfs/$id" : null;

  @override
  Stream<DownloadProgress> install(
    Rootfs rootfs, {
    required String imageKey,
  }) async* {
    final image = rootfs.imageFor(imageKey)!;
    yield DownloadProgress(received: 0, total: image.bytes);
    if (failNext case final error?) {
      failNext = null;
      throw error;
    }
    if (installing != null) await installing!.future;
    yield DownloadProgress(received: image.bytes, total: image.bytes);
    _installed.add(rootfs.id);
  }

  @override
  Future<void> delete(Rootfs rootfs) async {
    deleted.add(rootfs.id);
    _installed.remove(rootfs.id);
  }
}

/// [model] as the store would describe it once downloaded: a 4B's cache cost
/// and a 256K window, at [file].
DownloadedModel downloadedAs(LocalModel model, {String? file}) =>
    DownloadedModel(
      id: model.id,
      name: model.name.isEmpty ? model.id : model.name,
      file: file ?? "/models/${model.id}/model.gguf",
      bytes: model.bytes ?? 0,
      quantisation: "Q4_0",
      contextLength: 262144,
      kvBytesPerToken: 131072,
      parameters: model.parameters,
      licence: model.licence,
      url: model.source,
    );

/// Models that are simply there, or simply are not, like the two catalogs
/// beside it — downloading is tested against the real store and a real socket.
/// An id the catalog does not have is described by the id alone.
class FakeLocalModelStore extends LocalModelStore {
  FakeLocalModelStore({
    Set<String> installed = const {},
    List<DownloadedModel> models = const [],
  }) : _installed = {
         for (final id in installed)
           id: downloadedAs(
             <LocalModel>[...ggufCatalog, ...mlxCatalog].firstWhere(
               (m) => m.id == id,
               orElse: () => GgufModel(id: id, name: id, url: ""),
             ),
           ),
         for (final model in models) model.id: model,
       };

  final Map<String, DownloadedModel> _installed;

  final List<String> deleted = [];

  /// Holds a download open, so a test can see a row and a notification
  /// mid-flight. Without it an install lands at once.
  Completer<void>? installing;

  /// Fails the next install with this, then clears itself.
  Object? failNext;

  @override
  Future<Set<String>> installed() async => {..._installed.keys};

  @override
  List<DownloadedModel> downloadedSync() => [..._installed.values];

  @override
  Stream<DownloadProgress> install(LocalModel model) async* {
    yield DownloadProgress(received: 0, total: model.bytes ?? 0);
    if (installing != null) await installing!.future;
    yield DownloadProgress(received: model.bytes ?? 0, total: model.bytes ?? 0);
    _installed[model.id] = downloadedAs(model);
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    _installed.remove(id);
  }
}

/// The on-device runtime with nothing behind it: [Residency], the client, the
/// prompt cache and the prefill are the real ones over it, so a test of any of
/// them exercises the shared code rather than a copy. [served] is one entry
/// per serve, as it was asked for — including the ones answered from what was
/// already loaded, since "it did not load a second copy" is worth asserting —
/// and [ready] is whether a load gets there, so the failed row can be drawn
/// without a model that will not load.
class FakeLocalRuntime extends LocalRuntime {
  FakeLocalRuntime({
    this.devicesFound = const [],
    this.ready = true,
    this.failure = "It would not fit.",
    this.maxThreads,
    this.chunks = const [],
    this.restores = false,
    this.keepsUnfinished = true,
    this.usage,
  });

  /// What every loaded model reports it takes up, or null for a runtime that
  /// cannot say.
  final LocalUsage? usage;

  final List<LocalDevice> devicesFound;
  final bool ready;
  final String failure;

  /// What every generation yields, in order.
  final List<LlmChunk> chunks;

  /// Whether a restore finds the file it is asked for.
  final bool restores;

  /// Whether a generation that did not finish leaves its prompt held — no
  /// for a runtime that starts over after one, as MLX does.
  final bool keepsUnfinished;

  /// What the cores slider tops out at, and whether it is drawn at all. Null by
  /// default, which takes the slider off the page.
  @override
  final int? maxThreads;

  final List<({String modelId, LocalOptions options})> served = [];

  /// The messages of every generation, in order.
  final List<List<LlmMessage>> generated = [];

  final List<String> saved = [];
  final List<String> restored = [];

  /// Instances stopped, by a cap, a reload or an unload.
  var stops = 0;

  /// Loads and stops as they happened, `load <id>` and `stop <id>`, which is
  /// the order [Residency] promises.
  final List<String> events = [];

  /// Held open where a test wants a generation caught after its first chunk —
  /// a prompt still being read, which is where a warm-up's Stop lands.
  Completer<void>? hold;

  /// Held open where a test wants a model that has not finished loading: an
  /// instance publishes its row and then waits on this, which is where the
  /// settings page draws one and where a warm-up sits until it has a model.
  Completer<void>? loading;

  @override
  Set<LocalControl> get controls => LocalControl.values.toSet();

  @override
  Future<List<LocalDevice>> devices() async => devicesFound;

  @override
  MemoryPlan plan(DownloadedModel model, LocalOptions options) =>
      FixedContextPlan(options.contextLength ?? 4096);

  @override
  Future<LocalLoad> resolve(DownloadedModel model, LocalOptions options) async {
    served.add((modelId: model.id, options: options));
    return LocalLoad(
      memory: plan(model, options),
      device: options.device,
      threads: options.threads,
      keepsPrompts: options.keepsPrompts,
    );
  }

  @override
  LocalInstance create(
    DownloadedModel model,
    LocalLoad load, {
    required void Function() onChange,
  }) => FakeLocalInstance(this, model, load, onChange);
}

class FakeLocalInstance extends LocalInstance {
  FakeLocalInstance(
    this._runtime,
    super.model,
    super.load,
    void Function() onChange,
  ) : super(onChange: onChange);

  final FakeLocalRuntime _runtime;

  @override
  String get stateFormat => "fake";

  @override
  bool get keepsUnfinished => _runtime.keepsUnfinished;

  @override
  void start() {
    _runtime.events.add("load ${model.id}");
    unawaited(_load());
  }

  Future<void> _load() async {
    final loading = _runtime.loading;
    if (loading != null) await loading.future;
    if (_runtime.ready) {
      markReady();
    } else {
      markFailed(_runtime.failure);
    }
  }

  @override
  Stream<LlmChunk> generate(
    List<LlmMessage> messages, {
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    _runtime.generated.add(messages);
    for (final (i, chunk) in _runtime.chunks.indexed) {
      yield chunk;
      final hold = _runtime.hold;
      if (i == 0 && hold != null) await hold.future;
    }
  }

  @override
  Future<LocalUsage?> usage() async => _runtime.usage;

  @override
  Future<bool> saveState(String path) async {
    _runtime.saved.add(path);
    return true;
  }

  @override
  Future<bool> restoreState(String path) async {
    _runtime.restored.add(path);
    return _runtime.restores;
  }

  @override
  Future<void> unload() async {
    _runtime.stops++;
    _runtime.events.add("stop ${model.id}");
  }
}

/// Models that are simply there, or simply are not. Downloading is tested
/// against the real store and a real socket — see `voice_model_store_test.dart`
/// — so this only has to answer what is installed.
class FakeVoiceModelStore extends VoiceModelStore {
  FakeVoiceModelStore({Set<String> installed = const {}})
    : _installed = {...installed};

  final Set<String> _installed;

  final List<String> deleted = [];

  // A copy, the way a real store answers: the same set handed back twice is one
  // a provider cannot tell has changed.
  @override
  Future<Set<String>> installed() async => {..._installed};

  @override
  Future<String?> directoryOf(VoiceModel model) async =>
      _installed.contains(model.id) ? "/models/${model.id}" : null;

  /// As [FakeRootfsStore.installing].
  Completer<void>? installing;

  /// What the next download fails with, or null for one that works.
  String? failWith;

  /// How many times the first progress event is reported, for a test about what
  /// a run of events that say the same thing costs.
  int repeats = 1;

  @override
  Stream<DownloadProgress> install(VoiceModel model) async* {
    for (var i = 0; i < repeats; i++) {
      yield DownloadProgress(received: 0, total: model.bytes);
    }
    if (failWith != null) throw StateError(failWith!);
    if (installing != null) await installing!.future;
    yield DownloadProgress(received: model.bytes, total: model.bytes);
    _installed.add(model.id);
  }

  @override
  Future<void> delete(VoiceModel model) async {
    deleted.add(model.id);
    _installed.remove(model.id);
  }
}

/// The Remotes half of the sidebar with no hub under it. Every test that is
/// not about sync gets an empty list; a sync one seeds the rows it wants.
class FakePairedDevices extends PairedDevices {
  FakePairedDevices(this.peers);

  final Map<String, PeerState> peers;

  @override
  Map<String, PeerState> build() => peers;

  /// What the hub says next.
  void set(Map<String, PeerState> next) => state = next;
}

class FakeDeviceProjects extends DeviceProjects {
  FakeDeviceProjects(this.projects);

  final Map<String, List<String>> projects;

  @override
  Map<String, List<String>> build() => projects;
}

/// A paired device's project as it answered, or not yet where it is absent.
class FakeRemoteProject extends RemoteProjectNotifier {
  FakeRemoteProject(super.project, this.answers);

  final Map<ProjectRef, RemoteProject> answers;

  @override
  RemoteProject? build() => answers[project];
}

class FakeRemoteChats extends RemoteChats {
  FakeRemoteChats(this.entries);

  final List<RemoteChatEntry> entries;

  @override
  List<RemoteChatEntry> build() => entries;

  /// What the hub says next: a device gone away or come back.
  void set(List<RemoteChatEntry> next) => state = next;
}

class FakeCopiesInProgress extends CopiesInProgress {
  @override
  Map<String, CopyProgress> build() => const {};

  /// What the hub says next.
  void set(Map<String, CopyProgress> next) => state = next;
}

class FakeMirrorsLoading extends MirrorsLoading {
  @override
  Map<String, int> build() => const {};
}

/// A [SecretStore] with nothing behind it. `encrypted` is false, which is
/// what the Sync page warns about — the weakest of the three ports.
class FakeSecretStore implements SecretStore {
  final _items = <String, Uint8List>{};

  @override
  Future<Uint8List?> read(String key) async => _items[key];

  @override
  Future<void> write(String key, Uint8List value) async => _items[key] = value;

  @override
  Future<void> delete(String key) async => _items.remove(key);

  @override
  bool get encrypted => false;
}

/// A cloud account's notes in memory. A phone's is made over the account's,
/// and says the system sleeps it.
class FakeCloudBoard implements CloudBoard {
  FakeCloudBoard() : notes = {}, _listeners = [], wakesApp = false;

  FakeCloudBoard.onPhone(FakeCloudBoard account)
    : notes = account.notes,
      _listeners = account._listeners,
      wakesApp = true;

  final Map<String, String> notes;
  final List<Future<void> Function()> _listeners;

  @override
  final bool wakesApp;

  int posts = 0;
  final _cleared = Completer<void>();

  /// Completes once this device has taken a note down.
  Future<void> get cleared => _cleared.future;

  @override
  Future<Map<String, String>> read() async => {...notes};

  @override
  Future<void> post(String name, String text) async {
    posts++;
    notes[name] = text;
    for (final listener in [..._listeners]) {
      unawaited(listener());
    }
  }

  @override
  Future<void> takeDown(List<String> names) async {
    names.forEach(notes.remove);
    if (!_cleared.isCompleted) _cleared.complete();
  }

  @override
  Future<void> listen(Future<void> Function() onChanged) async =>
      _listeners.add(onChanged);
}

/// A [DeviceRegistry] in memory: paired devices with no `devices.json` under
/// them, for the tests about what the Sync page draws.
class FakeDeviceRegistry implements DeviceRegistry {
  FakeDeviceRegistry([List<PairedDevice> devices = const []]) {
    for (final device in devices) {
      _devices[device.id] = device;
    }
  }

  final _devices = <String, PairedDevice>{};
  final _secrets = <String, String>{};

  @override
  Future<List<PairedDevice>> list() async => _devices.values.toList();

  @override
  Future<PairedDevice?> byId(String id) async => _devices[id];

  @override
  Future<void> add(PairedDevice device) async {
    _devices[device.id] = device;
    _unpaired.remove(device.id);
  }

  @override
  Future<void> remove(String id) async {
    _devices.remove(id);
    _unpaired.add(id);
  }

  final _unpaired = <String>{};

  @override
  Future<Set<String>> unpaired() async => _unpaired;

  @override
  Future<void> markSeen(String id, {List<String>? addresses}) async {
    final device = _devices[id];
    if (device == null) return;
    device.lastSeenAt = DateTime.now();
    if (addresses != null && addresses.isNotEmpty) device.addresses = addresses;
  }

  @override
  Future<void> rename(String id, String name) async {
    final device = _devices[id];
    if (device == null) return;
    _devices[id] = device.withName(name);
  }

  @override
  Future<String?> pairingSecret(String id) async => _secrets[id];

  @override
  Future<void> setPairingSecret(String id, String secret) async =>
      _secrets[id] = secret;
}

/// A relay room with nobody else in it. What the hub does with a relay URL is
/// dial it, so a test that only wants the window open needs somewhere for the
/// dial to land — a real one is a DNS lookup and a socket, in a test that is
/// about neither.
class FakeRelaySignaling implements RelaySignaling {
  final _incoming = StreamController<Map<String, dynamic>>.broadcast();

  /// Every room joined, as `(relayUrl, room, role)`.
  final dialled = <(String, String, String)>[];

  /// Everything the hub said into the room.
  final sent = <Map<String, Object?>>[];

  /// A [RelayDial] over this one, recording what it was asked for.
  Future<RelaySignaling> dial({
    required String relayUrl,
    required String room,
    required String role,
  }) async {
    dialled.add((relayUrl, room, role));
    return this;
  }

  /// A message from the other side of the room.
  void arrive(Map<String, dynamic> message) => _incoming.add(message);

  @override
  Stream<Map<String, dynamic>> get messages => _incoming.stream;

  @override
  Future<void> send(Map<String, Object?> json) async => sent.add(json);

  @override
  Future<Map<String, dynamic>> waitFor(
    String field, {
    Duration timeout = const Duration(seconds: 45),
  }) => messages.firstWhere((m) => m.containsKey(field)).timeout(timeout);

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) await _incoming.close();
  }
}

/// A device as the registry holds one, for seeding the paired list.
PairedDevice testPairedDevice(String id, {String name = "Desktop"}) =>
    PairedDevice(
      id: id,
      name: name,
      publicKey: "cHVibGlj",
      addedAt: DateTime.utc(2026),
    );

/// A mirrored chat's view, already resolved. What the real controller derives
/// from a live mirror — and the offline status line it puts there — is pinned
/// in `sync_hub_pair_test.dart` over two real hubs; here the page is the
/// subject and there is no wire.
class FakeMirrorChat extends MirrorChatController {
  FakeMirrorChat(super.chatId, this.views);

  final Map<String, ChatViewState> views;

  @override
  ChatViewState build() => views[chatId] ?? ChatViewState();
}

/// Two [ByteChannel]s wired to each other, for the tests about everything
/// above a transport: the handshake, the framing, and the hub on top. One
/// message in is one message out, in order — which is all a real data channel
/// promises, and all any of that code may assume.
(LoopbackChannel, LoopbackChannel) loopbackPair() {
  final a = LoopbackChannel();
  final b = LoopbackChannel();
  a.other = b;
  b.other = a;
  return (a, b);
}

/// Peer connections over loopback, between hubs in one test: an offer's SDP
/// is the name its answerer finds the other end of the channel by.
class FakePeerLinks {
  final _offered = <String, ByteChannel>{};

  Future<PeerLink> create({
    required List<Map<String, Object>> iceServers,
  }) async => _FakePeerLink(_offered);
}

class _FakePeerLink implements PeerLink {
  _FakePeerLink(this._offered);

  final Map<String, ByteChannel> _offered;
  ByteChannel? _channel;

  @override
  Future<String> offer() async {
    final (ours, theirs) = loopbackPair();
    _channel = ours;
    final sdp = "offer ${_offered.length}";
    _offered[sdp] = theirs;
    return sdp;
  }

  @override
  Future<String> answer(String remoteSdp) async {
    _channel = _offered[remoteSdp];
    return "answer";
  }

  @override
  Future<void> acceptAnswer(String remoteSdp) async {}

  @override
  Future<ByteChannel> open({
    Duration timeout = const Duration(seconds: 30),
  }) async => _channel!;

  @override
  Future<void> close() async => _channel?.close();
}

class LoopbackChannel implements ByteChannel {
  LoopbackChannel? other;

  /// Every frame's size as it goes out, for the tests about what has to be
  /// paged. A real data channel refuses one past its maximum; this one does
  /// not, so a test has to look.
  void Function(int bytes)? _sizes;

  void watchSends(void Function(int bytes) sizes) => _sizes = sizes;
  // Single-subscription like the real one, so a test exercises the buffering
  // rather than a broadcast stream's dropping.
  final _incoming = StreamController<Uint8List>();
  var _closed = false;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> send(Uint8List bytes) async {
    _sizes?.call(bytes.length);
    if (_closed) throw StateError("loopback closed");
    final peer = other!;
    if (peer._closed) throw StateError("peer closed");
    peer._incoming.add(bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _incoming.close();
    // Both ends, the way a real transport does: closing one side of a data
    // channel is something the other side is told about. Closing only this
    // one left the peer waiting out its timeouts for a channel already gone.
    await other?.close();
  }
}

/// A [TurnSender] that records what it was asked and returns a canned
/// result. The runner's unit tests care about the orchestration — chat
/// creation, stamping, the sidebar — not the turn itself, which is
/// [ChatController]'s job and tested through it.
class FakeTurnSender implements TurnSender {
  final List<({String chatId, String prompt})> calls = [];
  TurnOutcome outcome = TurnOutcome.done;
  String snippet = "";

  @override
  Future<({TurnOutcome outcome, String snippet})> send(
    String chatId,
    String prompt,
  ) async {
    calls.add((chatId: chatId, prompt: prompt));
    return (outcome: outcome, snippet: snippet);
  }
}

/// The file system's push, driven by hand: the roots a kind asked to watch,
/// and the events [push] delivers to every watcher. The one
/// [FileWatches] fake — the file-kind tests and the manager-through-file
/// tests drive the same one, so a shape change is one edit.
class FakeFileWatches implements FileWatches {
  final _events = StreamController<FileWatchEvent>.broadcast();
  final roots = <String>[];

  @override
  Stream<FileWatchEvent> watch(String root) {
    roots.add(root);
    return _events.stream;
  }

  /// One change under one of the watched roots.
  void push(String path, FileEvent kind) =>
      _events.add(FileWatchEvent(path: path, kind: kind));
}

/// A [TriggerRuns] that records what it was asked and hangs on demand —
/// the manager tests' stand-in, beside [FakeTurnSender]. Stamps
/// [Trigger.lastFiredAt] like the real runner does (before the run), since
/// "one stamp owner" is the design: the manager's replacement carries this
/// rather than writing its own.
class StubRuns implements TriggerRuns {
  final firedIds = <String>[];
  final reasons = <String>[];

  /// The stamp the manager's replacement carries, written through the list
  /// the way the real runner's `onTriggerFired` is. A clock the tests pin.
  DateTime Function()? nowOf;

  /// Where the stamp lands. Wired by the test to its list's `replace`.
  Future<void> Function(Trigger)? stampThrough;

  /// Set when a test wants a run to hang, the way a real turn does.
  Completer<void>? gate;

  @override
  Future<TriggerRunResult> run(
    Trigger trigger,
    String reason,
    List<String> projects,
  ) async {
    firedIds.add(trigger.id);
    reasons.add(reason);
    final stamped = nowOf == null
        ? trigger
        : trigger.copyWith(lastFiredAt: nowOf!());
    await stampThrough?.call(stamped);
    if (gate != null) await gate!.future;
    return (
      chatId: "chat-${trigger.id}",
      outcome: TurnOutcome.done,
      snippet: "done",
      targetGone: false,
    );
  }
}

/// A CLI program that runs nothing. Whether Entoli has its own copy and
/// whether it is signed in are fields; an install lands when [installing]
/// completes, at once where it is null; a sign-in is a [FakeCliProcess] in
/// [processes] that the test drives, printing its page and ending it with
/// [finishSignIn].
class FakeCli extends CliProvider {
  FakeCli._(
    super.config,
    this.planName,
    this.workFolder,
    this.processes, {
    required this.isInstalled,
    required this.isSignedIn,
  }) : super(
         guest: FakeHostGuest(
           launch:
               (
                 executable,
                 arguments, {
                 required workingDirectory,
                 required environment,
               }) async {
                 final process = FakeCliProcess(arguments);
                 processes.add(process);
                 return process;
               },
         ),
       );

  factory FakeCli.claude({bool installed = true, bool signedIn = true}) =>
      FakeCli._(
        ClaudeCliProvider.preset,
        "Claude",
        "claude-cli",
        [],
        isInstalled: installed,
        isSignedIn: signedIn,
      );

  factory FakeCli.codex({bool installed = true, bool signedIn = true}) =>
      FakeCli._(
        CodexCliProvider.preset,
        "ChatGPT",
        "codex-cli",
        [],
        isInstalled: installed,
        isSignedIn: signedIn,
      );

  @override
  final String planName;

  @override
  final String workFolder;

  /// Every sign-in started, oldest first.
  final List<FakeCliProcess> processes;

  bool isInstalled;
  bool isSignedIn;

  /// False is a phone's Linux, whose programs have no browser.
  @override
  bool opensSignInPage = true;

  @override
  bool signInNeedsCode = false;
  Completer<void>? installing;
  var installs = 0;

  @override
  bool get installed => isInstalled;

  @override
  Stream<DownloadProgress> install({http.Client? client}) async* {
    installs++;
    yield const DownloadProgress(received: 0, total: 0);
    await installing?.future;
    isInstalled = true;
  }

  @override
  Future<bool> signedIn() async => isSignedIn;

  /// The latest sign-in ends having signed in.
  void finishSignIn() {
    isSignedIn = true;
    processes.last.exit(0);
  }

  @override
  String executable() => "fake";

  @override
  Future<String> workDirectory() async => Directory.systemTemp.path;

  @override
  String get defaultCommand => "fake";

  @override
  List<String> get statusArguments => const ["status"];

  @override
  List<String> get signInArguments => const ["login"];

  @override
  List<String> get signOutArguments => const ["logout"];

  /// How many times an entry on it let its folders go.
  var forgets = 0;

  /// Every sign-out, oldest first.
  var signOuts = 0;

  @override
  Future<void> signOut() async {
    signOuts++;
    isSignedIn = false;
  }

  @override
  Future<void> forget() async => forgets++;

  @override
  Map<String, String> homeEnvironment(String home) => const {};

  /// One program however many entries are on it, so a test drives the one it
  /// made; the entry is the caller's to keep.
  @override
  CliProvider withConfig(LlmProviderConfig config) => this;

  @override
  List<ModelInfo> get knownModels => const [];

  @override
  Future<CliRelease?> latestRelease(http.Client client) async => null;

  @override
  Future<CliSession> start(CliSessionSpec spec) => throw UnimplementedError();
}

/// This machine, with a terminal that leaves the command as it is: a test
/// sees the program's own words whether or not it was asked for one, and
/// what it reads and writes on one is a [TerminalCliProcess]'s.
class FakeHostGuest extends HostCliGuest {
  const FakeHostGuest({super.launch});

  @override
  bool get hasTerminal => true;

  @override
  Future<CliProcess> spawn(
    List<String> argv, {
    required String cwd,
    required Map<String, String> environment,
    required List<String> shared,
    required bool terminal,
  }) => super.spawn(
    argv,
    cwd: cwd,
    environment: environment,
    shared: shared,
    terminal: false,
  );
}

/// A CLI's process as a test drives it: [say] prints a line, [complain]
/// writes to its error output, [exit] ends it, and what it was sent is
/// [sent].
class FakeCliProcess implements CliProcess {
  FakeCliProcess(this.arguments);

  final List<String> arguments;
  final sent = <String>[];
  final _out = StreamController<String>();
  final _err = StreamController<String>();
  final _exit = Completer<int>();

  void say(String line) => _out.add(line);
  void complain(String chunk) => _err.add(chunk);

  void exit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Stream<String> get lines => _out.stream;

  @override
  Stream<String> get errors => _err.stream;

  @override
  void write(String text) => sent.add(text);

  @override
  void writeLine(String line) => sent.add(line);

  @override
  Future<void> closeInput() async => exit(0);

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void kill({bool force = false}) => exit(force ? -9 : -15);
}

/// A location integration with no system behind it. [access] is what the
/// system says now and [answers] is what its prompt answers, so a test can
/// grant, refuse, or take the permission back between two reads.
class FakeLocation extends LocationIntegration {
  FakeLocation({
    this.now = ConnectorAccess.notAsked,
    this.answers = ConnectorAccess.granted,
    this.reading = const DeviceLocation(
      latitude: 35.17,
      longitude: 33.36,
      accuracyMeters: 40,
      place: "Nicosia, Cyprus",
      approximate: false,
    ),
  });

  ConnectorAccess now;
  ConnectorAccess answers;
  DeviceLocation reading;
  int asked = 0;
  int settingsOpened = 0;

  @override
  Future<ConnectorAccess> access() async => now;

  @override
  Future<ConnectorAccess> requestAccess() async {
    asked++;
    return now = answers;
  }

  @override
  Future<void> openSystemSettings() async => settingsOpened++;

  @override
  Future<DeviceLocation> read() async => reading;
}

/// A tool lent to a live session: [runs] is what it was called with, and it
/// answers [result].
class FakeLentTool implements LiveTool {
  FakeLentTool({this.result = "done"});

  final String result;
  final runs = <Map<dynamic, dynamic>>[];

  @override
  String get name => "desktop";

  @override
  String get description => "Acts.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "commands": {"type": "string"},
    },
  };

  @override
  Future<String> run(Map<dynamic, dynamic> arguments) async {
    runs.add(arguments);
    return result;
  }
}

/// A screen that shows a new picture, numbered, each time it is looked at.
class FakeSight implements LiveSight {
  var looks = 0;

  @override
  Duration get cadence => const Duration(seconds: 1);

  @override
  Future<LivePicture?> look() async =>
      LivePicture(Uint8List.fromList([++looks]), caption: "picture $looks");
}
