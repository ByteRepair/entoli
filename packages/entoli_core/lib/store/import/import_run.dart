import "package:path/path.dart" as p;

import "../../model/import/import_context.dart";
import "../../model/import/import_targets.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "../../model/project.dart" show projectNameFrom;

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

  /// The distinct project folders the conversations and project-scoped
  /// instructions name, as projects to merge into or make.
  List<ImportedProject> get projects {
    final folders = <String>{
      for (final conversation in conversations) ?conversation.projectFolder,
      for (final instructions in instructions) ?instructions.projectFolder,
    };
    return [
      for (final folder in folders.toList()..sort())
        ImportedProject(
          folder: folder,
          name: projectNameFrom(p.basename(folder)) ?? "imported",
        ),
    ];
  }
}

/// The write-and-count half every source shares: it reads [ImportData], makes
/// the selected projects, hands every item to the composed collaborators and
/// counts what each said.
class ImportRun {
  const ImportRun(this.context);

  final ImportContext context;

  ToolScan scanOf(ImportData data) => ToolScan(
    tool: data.tool,
    root: data.root,
    conversations: data.conversations.length,
    projects: data.projects,
    instructions: data.instructions.length,
    skills: data.skills.length,
    agents: data.agents.length,
    mcpServers: data.mcpServers.length,
    alreadyImported: data.conversations
        .where((c) => context.ledger.has(data.tool, c.sourceId))
        .length,
    issues: data.issues,
  );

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

    // Projects first, so one that holds only instructions is still made.
    if (selection.chats || selection.instructions) {
      for (final project in data.projects) {
        if (!selection.includesFolder(project.folder)) continue;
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
        if (item.projectFolder case final folder?
            when !selection.includesFolder(folder)) {
          skipped++;
          continue;
        }
        final outcome = await context.prompts.importInstructions(item);
        count(outcome, () => instructions++);
      }
    }

    if (selection.skillsAgents) {
      for (final skill in data.skills) {
        final outcome = await context.prompts.importSkill(skill);
        count(outcome, () => skills++);
      }
      for (final agent in data.agents) {
        final outcome = await context.prompts.importAgent(agent);
        count(outcome, () => agents++);
      }
    }

    if (selection.mcp) {
      for (final server in data.mcpServers) {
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
