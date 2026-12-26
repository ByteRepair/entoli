import "package:path/path.dart" as p;

import "../project.dart" show projectNameFrom;
import "import_kind.dart";
import "import_tool.dart";

export "import_kind.dart";

/// Something an import reads that may belong to a project folder: a chat, a
/// project's instructions, a project's skill or agent, an MCP server.
abstract interface class ProjectScoped {
  String? get projectFolder;
}

/// One line of a foreign conversation.
class ImportedMessage {
  const ImportedMessage({required this.fromUser, required this.text, this.at});

  final bool fromUser;
  final String text;
  final DateTime? at;
}

/// One conversation read from a tool, before it becomes a chat here. Only the
/// user's and the assistant's words survive: tool calls, results and reasoning
/// are the source tool's and have no place in a chat Entoli resends.
class ImportedConversation implements ProjectScoped {
  const ImportedConversation({
    required this.sourceId,
    required this.title,
    required this.messages,
    this.projectFolder,
    this.createdAt,
    this.originTool,
    this.originSession,
  });

  /// The tool's own id for the session or thread; the ledger is keyed by it.
  final String sourceId;
  final String title;
  @override
  final String? projectFolder;
  final DateTime? createdAt;
  final List<ImportedMessage> messages;

  /// Where the thread came from where the tool says it imported it from
  /// another: the ledger's record of that tool's session is what keeps it
  /// from being imported twice.
  final ImportTool? originTool;
  final String? originSession;
}

/// A source folder that becomes a project here.
class ImportedProject {
  const ImportedProject({required this.folder, required this.name});

  /// [folder] as a project, named by its basename where that is a name a
  /// project may have.
  factory ImportedProject.of(String folder) => ImportedProject(
    folder: folder,
    name: projectNameFrom(p.basename(folder)) ?? "imported",
  );

  final String folder;
  final String name;
}

/// An instructions file found in a tool.
class ImportedInstructions implements ProjectScoped {
  const ImportedInstructions({
    required this.sourcePath,
    required this.text,
    this.projectFolder,
  });

  final String sourcePath;
  final String text;

  /// Set for a project's own instructions; null for the user's global file.
  @override
  final String? projectFolder;

  bool get projectScoped => projectFolder != null;
}

/// A skill found in a tool, its frontmatter already read.
class ImportedSkill implements ProjectScoped {
  const ImportedSkill({
    required this.name,
    required this.body,
    required this.sourcePath,
    this.description,
    this.license,
    this.compatibility,
    this.allowedTools,
    this.metadata = const {},
    this.projectFolder,
  });

  final String name;
  final String? description;

  /// The Agent Skills spec's own optional keys, kept when the source wrote
  /// them.
  final String? license;
  final String? compatibility;
  final String? allowedTools;

  /// The body of its `SKILL.md`; the frontmatter is already off it.
  final String body;

  /// What the source wrote beyond the Agent Skills spec's keys, kept on
  /// Entoli's skill under `metadata:`.
  final Map<String, Object?> metadata;
  final String sourcePath;

  /// The project folder the skill was kept in; null for the user's own.
  @override
  final String? projectFolder;
}

/// An agent definition found in a tool.
class ImportedAgent implements ProjectScoped {
  const ImportedAgent({
    required this.name,
    required this.instructions,
    required this.sourcePath,
    this.description,
    this.tools,
    this.projectFolder,
  });

  final String name;
  final String? description;
  final String instructions;

  /// The tool ids the source restricted it to; null where it had no list.
  final Set<String>? tools;
  final String sourcePath;

  /// The project folder the agent was kept in; null for the user's own.
  @override
  final String? projectFolder;
}

/// An MCP server found in a tool. Only the *names* of any variables it reads
/// are kept — their values are the user's secrets and are never read.
class ImportedMcpServer implements ProjectScoped {
  const ImportedMcpServer({
    required this.name,
    this.url,
    this.command,
    this.arguments = const [],
    this.environment = const [],
    this.headers = const [],
    this.directory,
    this.projectFolder,
  });

  final String name;
  final String? url;
  final String? command;
  final List<String> arguments;
  final List<String> environment;
  final List<String> headers;

  /// The working directory a local server was configured with; null for the
  /// default.
  final String? directory;

  /// The project folder its `.mcp.json` sat in; null for a user-wide one.
  @override
  final String? projectFolder;

  bool get needsSecret => environment.isNotEmpty || headers.isNotEmpty;
}

/// What one source found on this machine, before anything is written. The
/// counts are what an import of everything would take.
class ToolScan {
  const ToolScan({
    required this.tool,
    this.root,
    this.conversations = 0,
    this.projects = const [],
    this.instructions = 0,
    this.skills = 0,
    this.agents = 0,
    this.mcpServers = 0,
    this.alreadyImported = 0,
    this.issues = const [],
  });

  final ImportTool tool;

  /// Where the tool keeps its data here; null where it is not installed.
  final String? root;
  final int conversations;
  final List<ImportedProject> projects;
  final int instructions;
  final int skills;
  final int agents;
  final int mcpServers;
  final int alreadyImported;
  final List<String> issues;

  bool get found => root != null;
}

/// What a run of one or more sources found.
typedef ImportScan = List<ToolScan>;

/// What the user chose to import from one source: its kinds, the project
/// folders to make or merge into, and whether those take the source folder as
/// their project folder.
class ImportChoice {
  const ImportChoice({
    this.projectFolders,
    this.chats = true,
    this.instructions = true,
    this.skillsAgents = true,
    this.mcp = true,
    this.setProjectFolders = false,
  });

  /// Which source folders to make projects for; null means all of them.
  final Set<String>? projectFolders;
  final bool chats;
  final bool instructions;
  final bool skillsAgents;
  final bool mcp;

  /// Whether an imported project takes the source folder as its project
  /// folder — a write grant, so off unless asked for.
  final bool setProjectFolders;

  /// Whether [kind] is ticked for the run. Skills and agents share a tick.
  bool includes(ImportKind kind) => switch (kind) {
    ImportKind.chats => chats,
    ImportKind.instructions => instructions,
    ImportKind.skills || ImportKind.agents => skillsAgents,
    ImportKind.mcpServers => mcp,
  };

  /// Whether [folder] is picked; no folder at all (the user's own file) always
  /// is.
  bool includesFolder(String? folder) =>
      folder == null || (projectFolders?.contains(folder) ?? true);

  /// The same with [folder] picked or left out; [folders] are the source's
  /// project folders, the set an unset subset stands for.
  ImportChoice withFolder(String folder, bool on, Iterable<String> folders) {
    final picked = {...(projectFolders ?? folders)};
    on ? picked.add(folder) : picked.remove(folder);
    return copyWith(projectFolders: picked);
  }

  /// The same with no folder picks: a fresh scan's folders may differ from
  /// the last one's.
  ImportChoice resetFolders() => copyWith(clearFolders: true);

  ImportChoice copyWith({
    Set<String>? projectFolders,
    bool clearFolders = false,
    bool? chats,
    bool? instructions,
    bool? skillsAgents,
    bool? mcp,
    bool? setProjectFolders,
  }) => ImportChoice(
    projectFolders: clearFolders ? null : projectFolders ?? this.projectFolders,
    chats: chats ?? this.chats,
    instructions: instructions ?? this.instructions,
    skillsAgents: skillsAgents ?? this.skillsAgents,
    mcp: mcp ?? this.mcp,
    setProjectFolders: setProjectFolders ?? this.setProjectFolders,
  );
}

/// What the user chose to import: the sources to run, and what of each.
class ImportSelection {
  const ImportSelection({required this.tools, this.choices = const {}});

  /// The sources to run.
  final Set<ImportTool> tools;

  /// What of each source to import; one absent is all of it.
  final Map<ImportTool, ImportChoice> choices;

  bool runs(ImportTool tool) => tools.contains(tool);

  /// What of [tool] to import; all of it where nothing was changed.
  ImportChoice of(ImportTool tool) => choices[tool] ?? const ImportChoice();

  /// The same with [tool]'s choice passed through [change].
  ImportSelection updateChoice(
    ImportTool tool,
    ImportChoice Function(ImportChoice) change,
  ) => ImportSelection(
    tools: tools,
    choices: {...choices, tool: change(of(tool))},
  );

  /// The same with every source's folder picks dropped, for a fresh scan whose
  /// folders may differ from the last one's.
  ImportSelection resetFolders() {
    if (!choices.values.any((choice) => choice.projectFolders != null)) {
      return this;
    }
    return ImportSelection(
      tools: tools,
      choices: {
        for (final MapEntry(:key, :value) in choices.entries)
          key: value.projectFolders == null ? value : value.resetFolders(),
      },
    );
  }

  /// The same with [tools] ticked.
  ImportSelection withTools(Set<ImportTool> tools) =>
      ImportSelection(tools: tools, choices: choices);
}

/// What one kind's import wrote, and the lines about what it could not read
/// or write.
class KindReport {
  const KindReport({
    required this.kind,
    this.imported = 0,
    this.projects = 0,
    this.skipped = 0,
    this.failed = 0,
    this.issues = const [],
    this.notes = const [],
  });

  final ImportKind kind;

  /// The items of this kind that landed.
  final int imported;

  /// Projects this kind's import made. A project is one among the kinds that
  /// share its folder, so it is counted where it was first made.
  final int projects;
  final int skipped;

  /// The items of this kind that could not be written.
  final int failed;

  /// What could not be read or written for this kind.
  final List<String> issues;

  /// What was done to make an item fit, where nothing failed: a long chat's
  /// oldest messages cut off, for one.
  final List<String> notes;

  /// Whether the kind arrived incomplete: an item failed, or a line says
  /// something of it could not be read or written.
  bool get incomplete => failed > 0 || issues.isNotEmpty;
}

/// What one source wrote: a report for each kind it ran.
class ToolReport {
  const ToolReport({required this.tool, this.kinds = const []});

  final ImportTool tool;

  /// What each kind wrote, in the order they ran.
  final List<KindReport> kinds;

  /// The kinds that could not run or arrived incomplete.
  Iterable<KindReport> get failedKinds =>
      kinds.where((report) => report.incomplete);

  /// What was done to make imported items fit, across the kinds.
  Iterable<String> get notes => kinds.expand((report) => report.notes);

  int get skipped => kinds.fold(0, (n, report) => n + report.skipped);
  int get failed => kinds.fold(0, (n, report) => n + report.failed);

  int get imported =>
      kinds.fold(0, (n, report) => n + report.imported + report.projects);
}

/// What a run of one or more sources wrote.
typedef ImportReport = List<ToolReport>;
