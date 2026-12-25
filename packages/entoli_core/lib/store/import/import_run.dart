import "../../model/import/import_context.dart";
import "../../model/import/import_targets.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "../../model/import/import_words.dart";

/// What one source read: the items it found and the lines about what it could
/// not read. The source fills it; [ImportRun] turns it into a [ToolScan] and
/// writes it as an [ImportReport].
class ImportData {
  ImportData({required this.tool, required this.root, List<String>? issues})
    : issues = issues ?? [];

  final ImportTool tool;

  /// Where the tool keeps its data; null where it is not installed.
  final String? root;
  final List<String> issues;
  final List<ImportedConversation> conversations = [];
  final List<ImportedInstructions> instructions = [];
  final List<ImportedSkill> skills = [];
  final List<ImportedAgent> agents = [];
  final List<ImportedMcpServer> mcpServers = [];

  /// Every project folder the items name.
  Iterable<String> get projectFolders sync* {
    for (final conversation in conversations) {
      if (conversation.projectFolder case final folder?) yield folder;
    }
    for (final item in instructions) {
      if (item.projectFolder case final folder?) yield folder;
    }
    for (final item in skills) {
      if (item.projectFolder case final folder?) yield folder;
    }
    for (final item in agents) {
      if (item.projectFolder case final folder?) yield folder;
    }
    for (final item in mcpServers) {
      if (item.projectFolder case final folder?) yield folder;
    }
  }

  /// The distinct project folders the conversations and project-scoped items
  /// name, as projects to merge into or make.
  List<ImportedProject> get projects =>
      projectsFor(const ImportSelection(tools: {}));

  /// The projects [selection] actually needs: only the folders whose selected
  /// kind of item is being taken, and only those picked in the review.
  List<ImportedProject> projectsFor(ImportSelection selection) {
    final folders = <String>{
      if (selection.chats)
        for (final conversation in conversations) ?conversation.projectFolder,
      if (selection.instructions)
        for (final item in instructions) ?item.projectFolder,
      if (selection.skillsAgents) ...[
        for (final item in skills) ?item.projectFolder,
        for (final item in agents) ?item.projectFolder,
      ],
      if (selection.mcp)
        for (final item in mcpServers) ?item.projectFolder,
    };
    return [
      for (final folder in folders.toList()..sort())
        if (selection.includesFolder(folder)) ImportedProject.of(folder),
    ];
  }
}

/// The write-and-count half every source shares: it reads [ImportData], makes
/// the selected projects, hands every item to the composed collaborators and
/// counts what each said.
class ImportRun {
  const ImportRun(this.context);

  final ImportContext context;

  ToolScan scanOf(ImportData data) {
    bool already(ImportedConversation c) {
      if (context.ledger.has(data.tool, c.sourceId)) return true;
      final tool = c.originTool;
      final session = c.originSession;
      return tool != null &&
          session != null &&
          context.ledger.has(tool, session);
    }

    return ToolScan(
      tool: data.tool,
      root: data.root,
      conversations: data.conversations.length,
      projects: data.projects,
      instructions: data.instructions.length,
      skills: data.skills.length,
      agents: data.agents.length,
      mcpServers: data.mcpServers.length,
      alreadyImported: data.conversations.where(already).length,
      issues: data.issues,
    );
  }

  Future<ImportReport> import(
    ImportData data,
    ImportSelection selection,
  ) async {
    final issues = [...data.issues];
    var chats = 0;
    var projects = 0;
    var instructions = 0;
    var skills = 0;
    var agents = 0;
    var mcpServers = 0;
    var skipped = 0;
    var failed = 0;

    void count(ImportOutcome outcome, void Function() imported) {
      if (outcome.imported) {
        imported();
      } else if (outcome.failed) {
        failed++;
        if (outcome.note case final note?) issues.add(note);
      } else {
        skipped++;
      }
    }

    bool picked(String? projectFolder) =>
        selection.includesFolder(projectFolder);

    // Projects first, so one that holds only instructions is still made.
    for (final project in data.projectsFor(selection)) {
      final outcome = await context.targets.projectFor(
        project,
        setFolder: selection.setProjectFolders,
      );
      if (outcome.created) {
        projects++;
      } else if (outcome.failed) {
        failed++;
        issues.add("could not make a project for ${project.folder}");
      }
    }

    if (selection.chats) {
      for (final conversation in data.conversations) {
        final outcome = await context.conversations.importOne(
          data.tool,
          conversation,
          selection,
          issues: issues,
        );
        count(outcome, () => chats++);
      }
    }

    if (selection.instructions) {
      for (final item in data.instructions) {
        if (!picked(item.projectFolder)) {
          skipped++;
          continue;
        }
        final outcome = await context.prompts.importInstructions(item);
        count(outcome, () => instructions++);
      }
    }

    if (selection.skillsAgents) {
      for (final skill in data.skills) {
        if (!picked(skill.projectFolder)) {
          skipped++;
          continue;
        }
        final outcome = await context.prompts.importSkill(skill);
        count(outcome, () => skills++);
      }
      for (final agent in data.agents) {
        if (!picked(agent.projectFolder)) {
          skipped++;
          continue;
        }
        final outcome = await context.prompts.importAgent(agent);
        count(outcome, () => agents++);
      }
    }

    if (selection.mcp) {
      for (final server in data.mcpServers) {
        if (!picked(server.projectFolder)) {
          skipped++;
          continue;
        }
        final outcome = await context.targets.addMcpServer(server);
        count(outcome, () => mcpServers++);
      }
    }

    return ImportReport([
      ToolReport(
        tool: data.tool,
        chats: chats,
        projects: projects,
        instructions: instructions,
        skills: skills,
        agents: agents,
        mcpServers: mcpServers,
        skipped: skipped,
        failed: failed,
        issues: issues,
      ),
    ]);
  }
}

/// A conversation's title where the tool gave none: its first user line,
/// trimmed of markdown and cut to 80 characters.
String importTitleOf(List<ImportedMessage> messages) {
  for (final message in messages) {
    if (!message.fromUser) continue;
    final line = titleOfText(message.text);
    if (line.isNotEmpty) return line;
  }
  return "Imported chat";
}

/// A timestamp from a tool's log: an ISO string, or seconds or milliseconds
/// since the epoch.
DateTime? importInstant(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final n = raw.toInt();
    if (n <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      n > 100000000000 ? n : n * 1000,
    ).toLocal();
  }
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final n = int.tryParse(trimmed);
    if (n != null) return importInstant(n);
    return DateTime.tryParse(trimmed)?.toLocal();
  }
  return null;
}

/// [record]'s own timestamp field, where it has one.
DateTime? importTimestampOf(Object? record, {String key = "timestamp"}) =>
    record is Map ? importInstant(record[key]) : importInstant(record);

/// The words in a content value: a string, or a list of text blocks. [blocks]
/// is which block `type`s count as text; the default is any block that holds
/// one.
String importTextOf(Object? raw, {Set<String>? blocks}) {
  if (raw is String) return raw;
  if (raw is List) {
    return [
      for (final block in raw)
        if (block is String)
          block
        else if (block is Map &&
            block["text"] is String &&
            (blocks == null || blocks.contains(block["type"])))
          block["text"] as String,
    ].join("\n");
  }
  if (raw is Map && raw["text"] is String) return raw["text"] as String;
  return "";
}
