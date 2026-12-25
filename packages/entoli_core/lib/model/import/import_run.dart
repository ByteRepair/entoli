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
        .where((c) => context.conversations.alreadyImported(data.tool, c))
        .length,
    issues: data.allIssues,
  );

  Future<KindReport> importChats(ImportData data, ImportSelection selection) =>
      _importItems(
        data,
        ImportKind.chats,
        selection,
        data.conversations,
        (conversation, issues) => context.conversations.importOne(
          data.tool,
          conversation,
          selection,
          issues: issues,
        ),
      );

  Future<KindReport> importInstructions(
    ImportData data,
    ImportSelection selection,
  ) => _importItems(
    data,
    ImportKind.instructions,
    selection,
    data.instructions,
    (item, _) => context.prompts.importInstructions(item),
  );

  Future<KindReport> importSkills(ImportData data, ImportSelection selection) =>
      _importItems(
        data,
        ImportKind.skills,
        selection,
        data.skills,
        (item, _) => context.prompts.importSkill(item),
      );

  Future<KindReport> importAgents(ImportData data, ImportSelection selection) =>
      _importItems(
        data,
        ImportKind.agents,
        selection,
        data.agents,
        (item, _) => context.prompts.importAgent(item),
      );

  Future<KindReport> importMcpServers(
    ImportData data,
    ImportSelection selection,
  ) => _importItems(
    data,
    ImportKind.mcpServers,
    selection,
    data.mcpServers,
    (item, _) => context.targets.addMcpServer(item),
  );

  /// Writes the items of one kind one at a time: a folder the review left out
  /// is skipped, and an item that throws is one failure that does not stop the
  /// rest. [write] is handed the kind's issue list for notes it adds itself.
  Future<KindReport> _importItems<T extends ProjectScoped>(
    ImportData data,
    ImportKind kind,
    ImportSelection selection,
    List<T> items,
    Future<ImportOutcome> Function(T item, List<String> issues) write,
  ) async {
    final tally = _Tally(data.issuesOf(kind));
    await _makeProjects(data, kind, selection, tally);
    for (final item in items) {
      if (!selection.includesFolder(item.projectFolder)) {
        tally.skipped++;
        continue;
      }
      await tally.write(() => write(item, tally.issues));
    }
    return tally.report(kind);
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
      try {
        final outcome = await context.targets.projectFor(
          project,
          setFolder: selection.setProjectFolders,
        );
        if (outcome.failed) {
          tally.fail("could not make a project for ${project.folder}");
        } else {
          if (outcome.created) tally.projects++;
          if (outcome.note case final note?) tally.issues.add(note);
        }
      } catch (e) {
        tally.fail("could not make a project for ${project.folder}: $e");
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

  /// Writes one item; one that throws is a failure and the caller carries on
  /// with the rest.
  Future<void> write(Future<ImportOutcome> Function() call) async {
    final ImportOutcome outcome;
    try {
      outcome = await call();
    } catch (e) {
      fail("$e");
      return;
    }
    if (outcome.imported) {
      imported++;
    } else if (outcome.failed) {
      failed++;
      if (outcome.note case final note?) issues.add(note);
    } else {
      skipped++;
    }
  }

  void fail(String note) {
    failed++;
    issues.add(note);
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
