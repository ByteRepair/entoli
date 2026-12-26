import "package:file/file.dart";
import "package:path/path.dart" as p;

import "documents.dart";
import "models.dart";
import "offline_project.dart";
import "project.dart";
import "migrations.dart";

/// The name the instruction files go by, at the data dir's root and at each
/// project's workspace root.
const instructionFileName = "AGENTS.md";

/// The first sentence `renderInstructions` writes over the files it loaded, and
/// the marker the read label's drawer cuts the tool output at.
const instructionBlockHeader = "Workspace instructions are shown below";

/// Composes the paths of the Entoli data directory, and holds the filesystem
/// they lead into.
class AppConfig {
  /// Over [dataDir] as it is: creates nothing and migrates nothing, which is
  /// [load]'s to do.
  AppConfig.forDirectory(this.fs, this.dataDir) : documents = Documents(fs);

  /// What every path here leads into: the disk, or memory where there is none.
  final FileSystem fs;

  final String dataDir;

  /// The handful of documents that have to be readable synchronously.
  final Documents documents;

  static Future<AppConfig> load(
    FileSystem fs,
    String dataDir, {
    DeleteTree? deleteTree,
  }) async {
    final config = AppConfig.forDirectory(fs, dataDir);
    await runMigrations(
      fs,
      config.dataDir,
      fresh: await config.ensureDirs(),
      deleteTree: deleteTree,
    );
    return config;
  }

  String get projectsDir => p.join(dataDir, "projects");

  /// This device's sync identity, its paired devices, and their secrets where
  /// there is no keyring to hold them; a backup skips it whole.
  String get syncDir => p.join(dataDir, "sync");

  /// Every project-scoped path goes through here, so a name that would reach
  /// outside `projects/` is refused rather than joined.
  String projectDir({String? project}) {
    if (project == null) return p.join(projectsDir, defaultProjectDir);
    if (!isProjectDirName(project)) {
      throw ArgumentError.value(project, "project", "not a project name");
    }
    if (!isOfflineProject(project)) return p.join(projectsDir, project);
    final offline = OfflineProject.parse(project);
    if (offline == null ||
        !isProjectDirName(offline.deviceId) ||
        !isProjectDirName(offline.directory)) {
      throw ArgumentError.value(project, "project", "not a project name");
    }
    return p.join(offlineDir, offline.path);
  }

  /// Other devices' chats: see [OfflineProject], in [syncDir] so out of every
  /// backup.
  String get offlineDir => p.join(syncDir, "offline");

  String offlineDeviceDir(String deviceId) => p.join(offlineDir, deviceId);

  Future<List<OfflineProject>> offlineProjects() async => [
    for (final deviceId in await _dirsIn(offlineDir))
      for (final project in await _dirsIn(
        p.join(offlineDeviceDir(deviceId), "projects"),
      ))
        OfflineProject(deviceId, project),
  ];

  Future<List<String>> _dirsIn(String path) async {
    final dir = fs.directory(path);
    if (!dir.existsSync()) return const [];
    return [
      await for (final entity in dir.list())
        if (entity is Directory) p.basename(entity.path),
    ];
  }

  /// The projects that exist, by name, sorted; a directory that could not have
  /// been created as a project is not one.
  Future<List<String>> projectNames() async {
    final names = await _dirsIn(projectsDir);
    return names.where(isProjectName).toList()..sort();
  }

  String chatsDir({String? project}) =>
      p.join(projectDir(project: project), "chats");

  /// Where a project's auto-memory lives, beside `chats/` and `workspace/`; the
  /// default project's store answers for every project that has not turned its
  /// own on.
  String memoryDir({String? project}) =>
      p.join(projectDir(project: project), "memory");

  /// The workspace every chat in the project shares, beside the one each has
  /// of its own.
  String projectWorkspaceDir({String? project}) =>
      p.join(projectDir(project: project), "workspace");

  String chatDir(String chatId, {String? project}) =>
      p.join(chatsDir(project: project), chatId);

  String stateFile(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "state.json");

  /// The conversation, as the log of `ChatRecord`s it is appended to; not a
  /// document, see `chat_log.dart`.
  String convFile(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "conv.jsonl");

  String metaFile(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "meta.json");

  /// Its dynamic cards' states: see `CardStates`.
  String cardStatesFile(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "sm.json");

  /// What the chat's conversations had not heard yet; see `ChatInboxes`.
  String unheardFile(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "inbox.json");

  String resourcesDir(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "resources");

  /// The composer's unsent draft files, kept apart from `resources/`: sharing
  /// and file sync treat everything there as a sent attachment.
  String draftDir(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "draft");

  /// Where artifacts live: one subdir per `artifactId`, each holding an
  /// `index.html` and whatever supporting files the model sent. A sibling of
  /// `resources/` and `workspace/` rather than under either, like `subagents/`:
  /// each dir has one purpose and one access pattern.
  String artifactsDir(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "artifacts");

  String artifactDir(String chatId, String artifactId, {String? project}) =>
      p.join(artifactsDir(chatId, project: project), artifactId);

  /// Where a `create_skill` tool's packaged `.skill` is staged for the user to
  /// install, one dir per install, deleted with the chat.
  String skillStagingDir(String chatId, String installId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "skill-installs", installId);

  /// Where a chat's commands run, under the workspace they share rather than
  /// beside the conversation.
  String workspaceDir(String chatId, {String? project}) =>
      p.join(projectWorkspaceDir(project: project), "chats", chatId);

  /// A `task` call's own transcript, in the same format as [convFile] and named
  /// by the call that spawned it.
  String subAgentsDir(String chatId, {String? project}) =>
      p.join(chatDir(chatId, project: project), "subagents");

  String subAgentFile(String chatId, String callId, {String? project}) =>
      p.join(subAgentsDir(chatId, project: project), "$callId.jsonl");

  /// The default project's own skills and agents, beside its `chats/` and
  /// `workspace/`. See "Skills and agents" in
  /// `packages/entoli_core/lib/model/AGENTS.md`.
  String promptsDir(CompletionKind kind, {String? project}) =>
      p.join(projectDir(project: project), kind.folder);

  /// Where the bundled skills are extracted to at startup, beside the user's
  /// [promptsDir] rather than in it.
  String bundledSkillsDir({String? project}) =>
      p.join(projectDir(project: project), "skills-bundled");

  /// Create a chat's directories; reading a path no longer creates it.
  Future<void> ensureChatDirs(String chatId, {String? project}) => _ensure([
    chatDir(chatId, project: project),
    resourcesDir(chatId, project: project),
    artifactsDir(chatId, project: project),
    workspaceDir(chatId, project: project),
  ]);

  /// A project is its directories: the shared workspace and its own skills and
  /// agents dirs, made when the project is.
  Future<void> ensureProjectDirs({String? project}) => _ensure([
    chatsDir(project: project),
    projectWorkspaceDir(project: project),
    for (final kind in CompletionKind.values)
      promptsDir(kind, project: project),
  ]);

  /// True where this call created the data directory, which is what says a
  /// migration has nothing here to move.
  ///
  /// The default project's prompt directories are created empty rather than on
  /// demand: an absent one is a worse hint than an empty one about where a
  /// custom command goes.
  Future<bool> ensureDirs() async {
    final fresh = !fs.directory(dataDir).existsSync();
    await _ensure([dataDir, projectsDir, syncDir]);
    await ensureProjectDirs();
    return fresh;
  }

  Future<void> _ensure(List<String> dirs) async {
    for (final dir in dirs) {
      await fs.directory(dir).create(recursive: true);
    }
  }

  /// The user's global instructions, at the data dir's root, outside the
  /// workspaces so a turn's file tools cannot reach it.
  String get globalInstructionsFile => p.join(dataDir, instructionFileName);

  /// The project's instructions, at its workspace root, shared by its chats.
  String projectInstructionsFile({String? project}) =>
      p.join(projectWorkspaceDir(project: project), instructionFileName);

  /// The instruction files the user linked from elsewhere on this machine, and
  /// which projects switched each off; one of [machineLocalFiles].
  String get linkedInstructionsFile =>
      p.join(dataDir, "instruction_files.json");

  /// Which of this device's integrations the user switched on; one of
  /// [machineLocalFiles].
  String get integrationsFile => p.join(dataDir, "integrations.json");

  /// Which older protocol version each MCP server speaks; one of
  /// [machineLocalFiles].
  String get mcpVersionsFile => p.join(dataDir, "mcp_versions.json");

  /// What this machine has already imported from other agent tools; one of
  /// [machineLocalFiles], naming sessions that are this machine's alone.
  String get importsFile => p.join(dataDir, "imports.json");

  /// Top-level files that mean something on this machine alone: a backup
  /// leaves them out and a restore leaves them in place.
  List<String> get machineLocalFiles => [
    linkedInstructionsFile,
    integrationsFile,
    mcpVersionsFile,
    importsFile,
    "$importsFile.corrupt",
  ];

  String get settingsFile => p.join(dataDir, "settings.json");

  /// What has no chat to live under yet, such as the new-chat screen's draft;
  /// the same keys a chat's own `state.json` holds.
  String get appStateFile => p.join(dataDir, "state.json");

  /// Files the app's [appStateFile] draft holds, beside it.
  String get appStateResourcesDir => p.join(dataDir, "new_chat_draft");

  /// The Bot Avatars the user imported, one JSON list of definitions; app-wide,
  /// since an agent of any project may wear one.
  String get botAvatarsFile => p.join(dataDir, "bot_avatars.json");

  /// models.dev, trimmed: see `ModelCatalog`; a cache, fetched again when it is a
  /// day old.
  String get modelsFile => p.join(dataDir, "models.json");

  /// The user's triggers, one JSON list; writes go through a rename because
  /// Kotlin reads it behind the app's back.
  String get remindersFile => p.join(dataDir, "reminders.json");

  /// Project-scoped overrides, in the project's own directory — the default
  /// project's included.
  String projectSettingsFile({String? project}) =>
      p.join(projectDir(project: project), "project.json");
}
