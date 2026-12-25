import "import_context.dart";
import "import_data.dart";
import "import_targets.dart";
import "import_types.dart";

/// The write-and-count half every source shares: it takes what a source read
/// ([ImportData]) and writes one kind of it through the composed collaborators.
/// The kinds are imported one at a time, so one that fails is reported by name
/// and the rest still land.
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
      issues: data.allIssues,
    );
  }

  Future<KindReport> importChats(
    ImportData data,
    ImportSelection selection,
  ) async {
    final tally = _Tally(data.issuesOf(ImportKind.chats));
    await _makeProjects(data, ImportKind.chats, selection, tally);
    for (final conversation in data.conversations) {
      final outcome = await context.conversations.importOne(
        data.tool,
        conversation,
        selection,
        issues: tally.issues,
      );
      tally.count(outcome);
    }
    return tally.report(ImportKind.chats);
  }

  Future<KindReport> importInstructions(
    ImportData data,
    ImportSelection selection,
  ) async {
    final tally = _Tally(data.issuesOf(ImportKind.instructions));
    await _makeProjects(data, ImportKind.instructions, selection, tally);
    for (final item in data.instructions) {
      if (!selection.includesFolder(item.projectFolder)) {
        tally.skipped++;
        continue;
      }
      tally.count(await context.prompts.importInstructions(item));
    }
    return tally.report(ImportKind.instructions);
  }

  Future<KindReport> importSkills(
    ImportData data,
    ImportSelection selection,
  ) async {
    final tally = _Tally(data.issuesOf(ImportKind.skills));
    await _makeProjects(data, ImportKind.skills, selection, tally);
    for (final skill in data.skills) {
      if (!selection.includesFolder(skill.projectFolder)) {
        tally.skipped++;
        continue;
      }
      tally.count(await context.prompts.importSkill(skill));
    }
    return tally.report(ImportKind.skills);
  }

  Future<KindReport> importAgents(
    ImportData data,
    ImportSelection selection,
  ) async {
    final tally = _Tally(data.issuesOf(ImportKind.agents));
    await _makeProjects(data, ImportKind.agents, selection, tally);
    for (final agent in data.agents) {
      if (!selection.includesFolder(agent.projectFolder)) {
        tally.skipped++;
        continue;
      }
      tally.count(await context.prompts.importAgent(agent));
    }
    return tally.report(ImportKind.agents);
  }

  Future<KindReport> importMcpServers(
    ImportData data,
    ImportSelection selection,
  ) async {
    final tally = _Tally(data.issuesOf(ImportKind.mcpServers));
    await _makeProjects(data, ImportKind.mcpServers, selection, tally);
    for (final server in data.mcpServers) {
      if (!selection.includesFolder(server.projectFolder)) {
        tally.skipped++;
        continue;
      }
      tally.count(await context.targets.addMcpServer(server));
    }
    return tally.report(ImportKind.mcpServers);
  }

  /// Makes the selected projects [kind]'s items land in, before the items do:
  /// a project that holds only instructions is still made.
  Future<void> _makeProjects(
    ImportData data,
    ImportKind kind,
    ImportSelection selection,
    _Tally tally,
  ) async {
    for (final project in data.projectsFor(kind, selection)) {
      final outcome = await context.targets.projectFor(
        project,
        setFolder: selection.setProjectFolders,
      );
      if (outcome.created) {
        tally.projects++;
      } else if (outcome.failed) {
        tally.failed++;
        tally.issues.add("could not make a project for ${project.folder}");
      }
    }
  }
}

/// What one kind's import has written so far.
class _Tally {
  _Tally(Iterable<String> readIssues) : issues = [...readIssues];

  final List<String> issues;
  int imported = 0;
  int projects = 0;
  int skipped = 0;
  int failed = 0;

  void count(ImportOutcome outcome) {
    if (outcome.imported) {
      imported++;
    } else if (outcome.failed) {
      failed++;
      if (outcome.note case final note?) issues.add(note);
    } else {
      skipped++;
    }
  }

  KindReport report(ImportKind kind) => KindReport(
    kind: kind,
    imported: imported,
    projects: projects,
    skipped: skipped,
    failed: failed,
    issues: issues,
  );
}
