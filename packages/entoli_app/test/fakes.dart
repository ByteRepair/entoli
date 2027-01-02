import "package:entoli_core/model/l10n/translation.dart";
import "dart:async";
import "dart:convert";
import "dart:io";

import "package:archive/archive.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/translation.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/misc.dart"
    show ProviderListenable, ProviderOrFamily;
import "package:flutter_test/flutter_test.dart" show Fake, addTearDown;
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
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_app/data/sync/crypto.dart";
import "package:entoli_app/data/sync/peers.dart" show PeerState;
import "package:sodium/sodium.dart";
import "package:entoli_app/data/sync/sync_hub.dart"
    show CopyProgress, RemoteChatEntry, RemoteProject;
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_restart.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/model/clipboard_files.dart";
import "package:entoli_core/model/backup_handoff.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/shell_job.dart";
import "package:entoli_core/model/turn_action.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/chat_repository.dart"
    as repository
    show RemoteChats;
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
import "package:entoli_app/app/chat/chat_source.dart";
import "package:uuid/uuid.dart";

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

class FakeShareSheet implements ShareSheet {
  final List<Uri> shared = [];

  @override
  Future<bool> shareLink(Uri link, {Rect? origin}) async {
    shared.add(link);
    return true;
  }
}

class FakeCodeScanner implements CodeScanner {
  @override
  Widget view({
    required bool Function(String code) onCode,
    required WidgetBuilder refused,
    required Widget Function(BuildContext context, String reason) failed,
  }) => const SizedBox.shrink();
}

class FakeLinkOpener implements LinkOpener {
  final List<Uri> opened = [];
  final List<
    ({String chatId, String artifactId, String entryFile, String? title})
  >
  openedArtifacts = [];

  @override
  Future<void> open(BuildContext context, Uri url) async => opened.add(url);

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
/// registry labels them, and deliberately out of order so tests can assert the
/// UI sorts them.
final testProviderModels = [
  for (final id in ["qwen-2.5", "claude-sonnet-4", "llama-3", "claude-haiku-3"])
    ModelOption(providerId: testProviderId, modelId: id, label: "Test · $id"),
];

/// [models] as the model catalog, as models.dev would list them: each able to
/// answer turns, and fetched, so no page reads as offline.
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
/// named.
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

/// A provider that suggests no model; [models] are added by hand, able to call
/// tools.
LlmProviderConfig bareProvider(String id, {List<String> models = const []}) =>
    LlmProviderConfig(
      id: id,
      api: LlmApi.openai,
      baseUrl: "https://$id.example/v1",
      customModels: [for (final m in models) ModelInfo(id: m, toolCall: true)],
    );

/// A library whose skills include two names sharing a prefix, and whose entries
/// are deliberately out of order.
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
/// bytes would fail the codec.
final onePixelPng = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
);

/// An attachment with recognisable bytes, so a test can follow the same file.
Attachment testAttachment(
  String filename, {
  String mimeType = "text/plain",
  List<int> bytes = const [104, 105],
}) => Attachment(
  filename: filename,
  mimeType: mimeType,
  bytes: Uint8List.fromList(bytes),
);

/// The menu bar, keeping what it was last shown: each item's title and whether
/// it was enabled.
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
/// settings page draws its row, and what a Check Now answers.
class FakeAppUpdateHost implements AppUpdateHost {
  FakeAppUpdateHost({
    this.available = false,
    this.outcome = UpdateOutcome.upToDate,
  });

  @override
  final bool available;

  /// What [checkNow] answers, and how many times it was asked.
  UpdateOutcome outcome;
  int checks = 0;

  @override
  Future<void> check({
    required String? version,
    required bool enabled,
    void Function(UpdateStatus status)? onStatus,
  }) async {}

  @override
  Future<UpdateOutcome> checkNow({
    required String? version,
    void Function(UpdateStatus status)? onStatus,
  }) async {
    checks++;
    return outcome;
  }
}

/// The platform's hold on the process, which a test has none of.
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
/// and how many prompts are kept (none unless a test says).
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
/// for the rest.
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

/// A user message as the app would have logged one, for tests that hand a turn
/// to an agent or a backend — see "The projection".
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

class FakeClipboardFiles implements ClipboardFiles {
  /// What a paste finds. Empty is a clipboard holding text.
  List<Attachment> files = const [];

  @override
  Future<bool> hasFiles() async => files.isNotEmpty;

  @override
  Future<List<Attachment>> read() async => files;
}

/// The app building itself again, which a test has no `AppRoot` to do; the work
/// handed to it still runs.
class FakeAppRestart implements AppRestart {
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
/// of which a test can answer.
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
/// Kotlin noticed before Dart was listening.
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

/// The alarm port a trigger is set against, with the answers a test wants to
/// control.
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

/// What a workspace file can do outside the app, which no test can drive: the
/// capability flags are the point.
class FakeFileHandoff implements FileHandoff {
  FakeFileHandoff({bool canReveal = false, this.canShare = false})
    : fileManager = canReveal ? Phrase((tr) => tr.model.fileManager) : null;

  factory FakeFileHandoff.desktop() => FakeFileHandoff(canReveal: true);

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

class FakeShellJobs implements ChatShellJobs {
  FakeShellJobs(this.inbox);

  /// The chat's, where a job's end goes as the backend would post it.
  final ChatInbox inbox;

  @override
  final ValueNotifier<List<ShellJob>> jobs = ValueNotifier(const []);

  /// What each job's log reads, by id.
  final Map<int, String> logs = {};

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

  /// Calls a test moved to the background through their action.
  final List<String> backgrounded = [];

  @override
  CallControls? actionOf(String callId) {
    final at = jobs.value.indexWhere((job) => job.callId == callId);
    return at < 0 ? null : _JobControls(this, jobs.value[at]);
  }
}

/// A running job as its call's controls: Stop stops it, and one a call waits
/// on can be moved to the background.
class _JobControls implements CallControls {
  _JobControls(this._jobs, this._job);

  final FakeShellJobs _jobs;
  final ShellJob _job;

  @override
  bool get canStop => true;

  @override
  bool get canBackground => _job.blocking;

  @override
  Future<void> stop() => _jobs.stop(_job.id);

  @override
  Future<bool> background() async {
    if (!_job.blocking) return false;
    _jobs.backgrounded.add(_job.callId);
    _jobs.jobs.value = [
      for (final job in _jobs.jobs.value)
        job.id == _job.id ? job.copyWith(blocking: false) : job,
    ];
    return true;
  }
}

class FakeSubAgents implements ChatSubAgents {
  @override
  final ValueNotifier<List<RunningSubAgent>> running = ValueNotifier(const []);

  final List<String> stopped = [];

  @override
  Future<void> stop(String id) async => stopped.add(id);

  @override
  CallControls? actionOf(String callId) => null;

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

  /// Which chats have a turn running. Driven by hand — a scripted turn is
  /// over the moment its events are yielded — so a test of the foreground
  /// service sets it and watches what follows.
  @override
  final ValueNotifier<Set<String>> runningTurns = ValueNotifier(const {});

  /// What each chat waits on or has running, set by a test the way the
  /// backend would: a scripted turn leaves none of it behind.
  @override
  final ValueNotifier<Map<String, ChatActivity>> chatActivities = ValueNotifier(
    const {},
  );

  /// The memory notes a test wants the page to see: a real holder.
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

  /// The message itself rather than fields taken off it, since what the model
  /// is shown of a turn is the whole message.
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

  /// What each of the next turns streams back, one entry per call;
  /// [scriptedEvents] is still read first.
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

  /// Read what was said to the running turn, reaching a turn held open by
  /// [hold].
  void deliverSteers() {
    for (final said in steers?.take() ?? const <Message>[]) {
      _pushed.add(SteerEvent(said));
    }
  }

  /// Have a turn held open by [hold] go on with [event].
  void push(AgentEvent event) => _pushed.add(event);

  /// Fail a turn held open by [hold], which ends it once the hold is let go.
  void failHeld(String message) => _pushed.add(ErrorEvent(message));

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

  /// What `compact` answers. Null is a summarizer that said nothing; set for a
  /// scripted summary.
  String? scriptedSummary;

  /// Why a compaction with no [scriptedSummary] came back empty.
  static const compactFailure = "The summarizer gave back an empty summary.";

  final List<({String? instructions, int historyLength, TurnSettings settings})>
  compactionCalls = [];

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
      settings: settings,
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

  /// How many times the model list was asked for, which is how a test sees
  /// that something invalidated what was listed.
  var modelsAsked = 0;

  @override
  Future<List<ModelOption>> models() async {
    modelsAsked++;
    return modelList;
  }

  /// What [resolveModel] resolves against, and what this platform can run.
  List<LlmProvider> Function() providers = () => const [];
  bool cutsUtterances = true;

  /// Every model asked for to run, rather than to look at.
  final resolved = <ModelRef>[];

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

/// A `ChatStore` that keeps everything in memory, for tests whose subject is
/// what gets written rather than where it lands.
class FakeChatStore implements ChatStore {
  final Map<String, ChatState> _states = {};
  final Map<String, List<ChatRecord>> _logs = {};
  final Map<String, Map<String, Uint8List>> _resources = {};
  final Map<String, Map<String, Uint8List>> _draftResources = {};

  /// artifactId → relativePath → bytes, per chat.
  final Map<String, Map<String, Map<String, Uint8List>>> _artifacts = {};

  /// installId → package bytes, per chat.
  final Map<String, Map<String, Uint8List>> _skillInstalls = {};
  final Set<String> _projects = {};

  /// The chat's log, as it has been appended to.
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
    _resources.remove(id);
    _draftResources.remove(id);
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
  Future<String?> saveDraftResource(
    String chatId,
    String filename,
    Uint8List bytes,
  ) async {
    if (!_states.containsKey(chatId)) return null;
    final resource = resourceName(filename);
    _draftResources.putIfAbsent(chatId, () => {})[resource] = bytes;
    return resource;
  }

  @override
  Future<Uint8List?> readDraftResource(String chatId, String resource) async =>
      _draftResources[chatId]?[resource];

  @override
  Future<void> deleteDraftResource(String chatId, String resource) async =>
      _draftResources[chatId]?.remove(resource);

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

  /// Puts files into a staged artifact, the way the backend's publish does.
  /// A sync test wants the content an artifact holds, and [createArtifact]
  /// copies a source directory it has no reason to make.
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

/// Listening and speaking, with neither: [hear] is the user saying something
/// and [spoken] is what the reply came out as.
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

/// A live conversation with nobody at the other end: [say] reports events and
/// [reports] records what it was told.
class FakeLiveSession implements LiveSession {
  FakeLiveSession({this.canBeSpokenOver = true});

  @override
  final bool canBeSpokenOver;

  /// Set to make [open] throw.
  String? refusal;

  /// What it was opened under. Null until it is.
  String? instructions;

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
  Future<void> open(String instructions) async {
    if (refusal != null) throw StateError(refusal!);
    this.instructions = instructions;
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

/// A call's device half, with no device: [receive] feeds [messages], and [sent]
/// is what went out on the channel.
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
/// [played] what went to the speaker.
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

  /// How far through what it was handed the audio is, 0 to 1, which is what the
  /// read-aloud bar follows.
  @override
  final ValueNotifier<double> progress = ValueNotifier(0);

  /// Whether [pause] holds what is playing. False is an engine with no pause,
  /// which leaves the caller to say the rest again from a word.
  @override
  bool canPause = true;

  /// What the engine answers [setRate] with: false is one whose rate reaches
  /// only what comes next, leaving the caller to say the rest again.
  var rateTakes = false;

  /// What [setRate] was last asked for.
  double? rate;

  var pauses = 0;
  var resumes = 0;

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stopSpeaking() async => hushed++;

  @override
  Future<bool> setRate(double value) async {
    rate = value;
    return rateTakes;
  }

  @override
  Future<void> pause() async => pauses++;

  @override
  Future<void> resume() async => resumes++;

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
    progress.dispose();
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

/// [model] as the store would describe it once downloaded, at [file].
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

/// Models that are simply there, or simply are not; an id the catalog does not
/// have is described by the id alone.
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
/// prompt cache and the prefill are the real ones over it. [served] is one
/// entry per serve, including the ones answered from what was already loaded;
/// [ready] is whether a load gets there.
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
    this.context = 32768,
  });

  /// The window it plans where the settings name none: room for a turn.
  final int context;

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

  /// What the cores slider tops out at; null takes the slider off the page.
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

  /// Held open where a test wants a model that has not finished loading, so an
  /// instance publishes its row and then waits on this.
  Completer<void>? loading;

  @override
  Set<LocalControl> get controls => LocalControl.values.toSet();

  @override
  Future<List<LocalDevice>> devices() async => devicesFound;

  @override
  MemoryPlan plan(DownloadedModel model, LocalOptions options) =>
      FixedContextPlan(options.contextLength ?? context);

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

/// Models that are simply there, or simply are not; downloading is tested
/// against the real store — see `voice_model_store_test.dart`.
class FakeVoiceModelStore extends VoiceModelStore {
  FakeVoiceModelStore({Set<String> installed = const {}})
    : _installed = {...installed};

  final Set<String> _installed;

  final List<String> deleted = [];

  // A copy, the way a real store answers: the same set handed back twice is one
  // a provider cannot tell has changed.
  @override
  Future<Set<String>> installed() async => {..._installed};

  /// Described as the real store describes a download that predates records.
  @override
  List<VoiceModel> downloadedSync() => [
    for (final id in _installed) ?catalogOrLegacyVoiceModel(id),
  ];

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

/// The Remotes half of the sidebar with no hub under it.
class FakePairedDevices extends PairedDevices {
  FakePairedDevices(this.peers);

  final Map<String, PeerState> peers;

  @override
  Map<String, PeerState> build() => peers;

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

/// A chat told to run on [home], with no mirror of it here.
class FakeRunsOn extends Fake implements repository.RemoteChats {
  FakeRunsOn(this.home);

  final String home;

  @override
  ChatState? stateOf(String chatId) => null;

  @override
  String? homeOf(String chatId) => home;
}

class FakeCopiesInProgress extends CopiesInProgress {
  @override
  Map<String, CopyProgress> build() => const {};

  void set(Map<String, CopyProgress> next) => state = next;
}

class FakeMirrorsLoading extends MirrorsLoading {
  @override
  Map<String, int> build() => const {};
}

/// A [SecretStore] with nothing behind it; `encrypted` is false, which the Sync
/// page warns about.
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

/// The libsodium instance the suite shares: the library is loaded once here.
///
/// A value rather than a Future: the first widget test's fake clock would be
/// the Future's zone, and awaiting it from the next test's clock never resumes.
final Sodium testSodium = _initTestSodium();

Sodium _initTestSodium() {
  final sodium = SodiumInit.init();
  if (sodium is Sodium) return sodium;
  throw UnsupportedError("libsodium initialises asynchronously here");
}

/// [identity]'s libsodium state, for a test that drives a hub or a card. It is
/// disposed when the test ends.
Future<SyncCrypto> testCrypto(SyncIdentity identity) async {
  final crypto = await SyncCrypto.load(testSodium, identity);
  addTearDown(crypto.dispose);
  return crypto;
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
/// them.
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

/// A relay room with nobody else in it, so a test that only wants the window
/// open needs somewhere for the dial to land.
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

/// A chat's conversation fixed to one view; here the page is the subject and
/// there is no wire or room.
class FixedChatSource implements ChatSource {
  FixedChatSource(this.state);

  @override
  final ChatViewState state;

  @override
  final Listenable changes = _NeverNotifies();

  @override
  void attach() {}

  @override
  void detach() {}
}

class _NeverNotifies implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Two [ByteChannel]s wired to each other, for tests about everything above a
/// transport; one message in is one message out, in order. That is all a real
/// data channel promises, and all the code above may assume.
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
  /// paged: a real data channel refuses one past its maximum, this one does
  /// not.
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
    // Both ends, the way a real transport does: closing one side is something
    // the other side is told about.
    await other?.close();
  }
}

/// A [TurnSender] that records what it was asked and returns a canned result.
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

/// The file system's push, driven by hand: the roots asked to watch, and the
/// events [push] delivers to every watcher.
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

/// A [TriggerRuns] that records what it was asked and hangs on demand,
/// stamping [Trigger.lastFiredAt] like the real runner does (before the run).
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

/// A CLI program that runs nothing; an install lands when [installing]
/// completes and a sign-in is a [FakeCliProcess] in [processes].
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

/// This machine, with a terminal that leaves the command as it is: a test sees
/// the program's own words whether or not it was asked for one.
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

/// A CLI's process as a test drives it: [say] prints a line, [complain] to
/// error output, [exit] ends it, and what it was sent is [sent].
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

/// A location integration with no system behind it: [access] is what the system
/// says now and [answers] what its prompt answers.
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

/// A [SettingReader] for laying a message out with no container behind it:
/// it knows the language, which is all that is drawn, and nothing else.
class NoSettings implements SettingReader {
  @override
  T watch<T>(ProviderListenable<T> provider) =>
      identical(provider, translationProvider)
      ? AppLanguage.english.translations as T
      : throw UnsupportedError("NoSettings knows only the language");

  @override
  T read<T>(ProviderListenable<T> provider) =>
      throw UnsupportedError("NoSettings knows only the language");

  @override
  void invalidate(ProviderOrFamily provider) =>
      throw UnsupportedError("NoSettings knows only the language");
}

/// A browser that is only its set of open tabs.
class FakeTabsBrowser extends UnavailableAgentBrowser {
  FakeTabsBrowser(this.openTabs);

  @override
  final ValueNotifier<Set<String>> openTabs;
}
