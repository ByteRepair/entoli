import "package:path/path.dart" as p;

import "../project.dart" show projectNameFrom;
import "import_tool.dart";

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
class ImportedConversation {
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
class ImportedInstructions {
  const ImportedInstructions({
    required this.sourcePath,
    required this.text,
    this.projectFolder,
  });

  final String sourcePath;
  final String text;

  /// Set for a project's own instructions; null for the user's global file.
  final String? projectFolder;

  bool get projectScoped => projectFolder != null;
}

/// A skill found in a tool, its frontmatter already read.
class ImportedSkill {
  const ImportedSkill({
    required this.name,
    required this.body,
    required this.sourcePath,
    this.description,
    this.metadata = const {},
    this.projectFolder,
  });

  final String name;
  final String? description;

  /// The body of its `SKILL.md`; the frontmatter is already off it.
  final String body;

  /// What the source wrote beyond the Agent Skills spec's keys, kept on
  /// Entoli's skill under `metadata:`.
  final Map<String, Object?> metadata;
  final String sourcePath;

  /// The project folder the skill was kept in; null for the user's own.
  final String? projectFolder;
}

/// An agent definition found in a tool.
class ImportedAgent {
  const ImportedAgent({
    required this.name,
    required this.instructions,
    required this.sourcePath,
    this.description,
    this.projectFolder,
  });

  final String name;
  final String? description;
  final String instructions;
  final String sourcePath;

  /// The project folder the agent was kept in; null for the user's own.
  final String? projectFolder;
}

/// An MCP server found in a tool. Only the *names* of any variables it reads
/// are kept — their values are the user's secrets and are never read.
class ImportedMcpServer {
  const ImportedMcpServer({
    required this.name,
    this.url,
    this.command,
    this.arguments = const [],
    this.directory,
    this.environment = const [],
    this.headers = const [],
    this.projectFolder,
  });

  final String name;
  final String? url;
  final String? command;
  final List<String> arguments;
  final String? directory;
  final List<String> environment;
  final List<String> headers;

  /// The project folder its `.mcp.json` sat in; null for a user-wide one.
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
class ImportScan {
  const ImportScan(this.tools);

  final List<ToolScan> tools;
}

/// What the user chose to import.
class ImportSelection {
  const ImportSelection({
    required this.tools,
    this.projectFolders,
    this.chats = true,
    this.instructions = true,
    this.skillsAgents = true,
    this.mcp = true,
    this.setProjectFolders = false,
  });

  /// The sources to run.
  final Set<ImportTool> tools;

  /// Which source folders to make projects for; null means all of them.
  final Set<String>? projectFolders;
  final bool chats;
  final bool instructions;
  final bool skillsAgents;
  final bool mcp;

  /// Whether an imported project takes the source folder as its project
  /// folder — a write grant, so off unless asked for.
  final bool setProjectFolders;

  bool runs(ImportTool tool) => tools.contains(tool);

  /// Whether [folder] is picked; no folder at all (the user's own file) always
  /// is.
  bool includesFolder(String? folder) =>
      folder == null || (projectFolders?.contains(folder) ?? true);

  /// [allFolders] drops the folder subset, for a fresh scan whose folders may
  /// differ from the last one's.
  ImportSelection copyWith({
    Set<ImportTool>? tools,
    Set<String>? projectFolders,
    bool allFolders = false,
    bool? chats,
    bool? instructions,
    bool? skillsAgents,
    bool? mcp,
    bool? setProjectFolders,
  }) => ImportSelection(
    tools: tools ?? this.tools,
    projectFolders: allFolders ? null : projectFolders ?? this.projectFolders,
    chats: chats ?? this.chats,
    instructions: instructions ?? this.instructions,
    skillsAgents: skillsAgents ?? this.skillsAgents,
    mcp: mcp ?? this.mcp,
    setProjectFolders: setProjectFolders ?? this.setProjectFolders,
  );
}

/// What one source wrote.
class ToolReport {
  const ToolReport({
    required this.tool,
    this.chats = 0,
    this.projects = 0,
    this.instructions = 0,
    this.skills = 0,
    this.agents = 0,
    this.mcpServers = 0,
    this.skipped = 0,
    this.failed = 0,
    this.issues = const [],
  });

  final ImportTool tool;
  final int chats;
  final int projects;
  final int instructions;
  final int skills;
  final int agents;
  final int mcpServers;
  final int skipped;
  final int failed;
  final List<String> issues;

  int get imported =>
      chats + projects + instructions + skills + agents + mcpServers;
}

/// What a run of one or more sources wrote.
class ImportReport {
  const ImportReport(this.tools);

  final List<ToolReport> tools;

  List<String> get issues => [for (final tool in tools) ...tool.issues];
}
