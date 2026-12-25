import "dart:convert";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/agent_definition.dart" show AgentDefinition;
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/import/import_targets.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/import/import_words.dart" show slugOf;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/project.dart" show projectNameFrom;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/store/prompts/skill_import.dart"
    show SkillPackage, isFolderName;
import "package:entoli_core/store/prompts/skill_validate.dart"
    show skillProblems;

import "../../providers.dart";
import "../project_edits.dart" show projectEditsProvider;
import "../prompts/agent_files.dart";
import "../prompts/skill_files.dart";
import "../settings/mcp_servers.dart";
import "../settings/scope.dart" show AppAddress;

/// What the import sources write into: the app's own stores behind the
/// `ImportTargets` port, so a source never touches them itself. Everything
/// here is desktop's, since only a desktop runs the import.
class AppImportTargets implements ImportTargets {
  AppImportTargets(this._ref);

  final Ref _ref;

  AppConfig get _config => _ref.read(appConfigProvider);

  /// Folders this run has already placed, by normalised path, to the project
  /// they landed in (null for the default project). A project given no
  /// `projectFolder` cannot be found by folder on disk, so every chat in that
  /// folder would otherwise make a project of its own.
  final _placed = <String, String?>{};

  /// The projects [placed] has already been given a `projectFolder`.
  final _foldersSet = <String>{};

  /// Folders whose project could not be made this run: one attempt, not one
  /// per kind that names the folder.
  final _failed = <String>{};

  @override
  Future<ProjectOutcome> projectFor(
    ImportedProject project, {
    required bool setFolder,
  }) async {
    final config = _config;
    final folder = p.normalize(project.folder);
    if (_failed.contains(folder)) return const ProjectOutcome.failed();
    if (_placed.containsKey(folder)) {
      final name = _placed[folder];
      if (setFolder && name != null) await _setFolder(name, folder);
      return ProjectOutcome(name, created: false);
    }
    final existing = await _existingProjects(config);
    for (final (name, existingFolder) in existing) {
      if (existingFolder == null) continue;
      if (p.equals(p.normalize(existingFolder), folder)) {
        _placed[folder] = name;
        _foldersSet.add(folder);
        return ProjectOutcome(name, created: false);
      }
    }
    final name = _freeName(project.name, {
      for (final (name, _) in existing) ?name,
    });
    try {
      await _ref.read(chatRepositoryProvider).createProject(name);
    } catch (e) {
      logFailure("import", "could not make the project $name", e);
      _failed.add(folder);
      return const ProjectOutcome.failed();
    }
    if (setFolder) await _setFolder(name, folder);
    _placed[folder] = name;
    return ProjectOutcome(name, created: true);
  }

  /// Gives [name] the source folder as its project folder, where the user
  /// asked for it and the same refusal test a picked folder takes lets it.
  Future<void> _setFolder(String name, String folder) async {
    if (_foldersSet.contains(folder)) return;
    final refusal = _ref.read(projectEditsProvider).refusal(name, folder);
    if (refusal != null) return;
    if (ProjectSettings.load(_config, project: name).projectFolder == folder) {
      _foldersSet.add(folder);
      return;
    }
    await _ref
        .read(projectSettingsProvider(name).notifier)
        .setProjectFolder(folder);
    _foldersSet.add(folder);
  }

  /// Every project that exists — the default project under a null name —
  /// with its `projectFolder` where it has one.
  Future<List<(String?, String?)>> _existingProjects(AppConfig config) async {
    final names = await config.projectNames();
    return [
      (null, ProjectSettings.load(config).projectFolder),
      for (final name in names)
        (name, ProjectSettings.load(config, project: name).projectFolder),
    ];
  }

  /// [base] if it is free and a project name, else the first of
  /// `base-2`, `base-3`… that is.
  static String _freeName(String base, Set<String> taken) {
    final start = projectNameFrom(base) ?? "imported";
    if (!taken.contains(start)) return start;
    for (var i = 2; ; i++) {
      final suffix = "-$i";
      final trimmed = start.length + suffix.length > 64
          ? start.substring(0, 64 - suffix.length)
          : start;
      final candidate = "$trimmed$suffix";
      if (!taken.contains(candidate)) return candidate;
    }
  }

  @override
  Future<ImportOutcome> addChat({
    required String? project,
    required String title,
    required List<ChatRecord> records,
  }) async {
    final repo = _ref.read(chatRepositoryProvider);
    String? id;
    try {
      final chat = await repo.createChat(
        title: title.trim().isEmpty ? "Imported chat" : title.trim(),
        project: project,
      );
      id = chat.state.id;
      await repo.append(id, records);
      return ImportOutcome.imported(chat: id);
    } catch (e) {
      logFailure("import", "could not write an imported chat", e);
      // A chat made but not filled is taken back, so a retry does not leave
      // an empty one beside the real conversation.
      if (id != null) {
        try {
          await repo.deleteChat(id);
        } catch (deleteError) {
          logFailure(
            "import",
            "could not remove an empty imported chat",
            deleteError,
          );
        }
      }
      return ImportOutcome.failed("could not write chat: $e");
    }
  }

  @override
  Future<ImportOutcome> linkInstructions(
    ImportedInstructions instructions,
  ) async {
    final path = instructions.sourcePath;
    try {
      final store = _ref.read(linkedInstructionsStoreProvider);
      var linked = false;
      await store.update((current) {
        if (current.files.contains(path)) return current;
        linked = true;
        return current.withFiles([
          ...current.files,
          path,
        ], keep: _config.globalInstructionsFile);
      });
      return linked
          ? const ImportOutcome.imported()
          : const ImportOutcome.skipped("already linked");
    } catch (e) {
      logFailure("import", "could not link an instructions file", e);
      return ImportOutcome.failed("could not link instructions: $e");
    }
  }

  @override
  Future<ImportOutcome> appendProjectInstructions(
    ImportedInstructions instructions,
  ) async {
    final folder = instructions.projectFolder;
    if (folder == null) return const ImportOutcome.failed("no project folder");
    final outcome = await projectFor(
      ImportedProject.of(folder),
      setFolder: false,
    );
    if (outcome.failed) {
      return const ImportOutcome.failed("the project could not be made");
    }
    final marker = "<!-- imported from ${instructions.sourcePath} -->";
    try {
      final repo = _ref.read(chatRepositoryProvider);
      final existing = await repo.projectInstructions(outcome.name) ?? "";
      if (existing.contains(marker)) {
        return const ImportOutcome.skipped("already imported");
      }
      final body = instructions.text.trim();
      final next = existing.trim().isEmpty
          ? "$marker\n$body\n"
          : "${existing.trimRight()}\n\n$marker\n$body\n";
      await repo.saveProjectInstructions(outcome.name, next);
      return const ImportOutcome.imported();
    } catch (e) {
      logFailure("import", "could not append the project's instructions", e);
      return ImportOutcome.failed("could not write instructions: $e");
    }
  }

  @override
  Future<ImportOutcome> addSkill(ImportedSkill skill) async {
    final config = _config;
    if (!isFolderName(skill.name)) {
      return const ImportOutcome.skipped("its name is not a folder name");
    }
    final files = SkillFiles(config);
    if (files.has(skill.name)) {
      return const ImportOutcome.skipped("already exists");
    }
    final md = _skillMd(skill);
    final document = PromptDocument.parse(CompletionKind.skill, skill.name, md);
    final problems = skillProblems(
      name: skill.name,
      description: document.description,
      frontmatter: document.frontmatter,
    );
    if (problems.isNotEmpty) {
      return ImportOutcome.skipped("invalid skill: ${problems.join("; ")}");
    }
    try {
      await files.install(
        SkillPackage(skill.name, [("SKILL.md", utf8.encode(md))]),
      );
      return const ImportOutcome.imported();
    } catch (e) {
      logFailure("import", "could not install the skill ${skill.name}", e);
      return ImportOutcome.failed("could not install skill: $e");
    }
  }

  static String _skillMd(ImportedSkill skill) {
    final head = <String>[
      "name: ${jsonEncode(skill.name)}",
      "description: ${jsonEncode(skill.description ?? skill.name)}",
      if (skill.metadata.isNotEmpty) ...[
        "metadata:",
        for (final entry in skill.metadata.entries)
          if (_scalar(entry.value) case final value?)
            "  ${entry.key}: ${jsonEncode(value)}",
      ],
    ];
    return "---\n${head.join("\n")}\n---\n\n${skill.body.trim()}\n";
  }

  static String? _scalar(Object? value) => switch (value) {
    String() => value,
    num() || bool() => "$value",
    _ => null,
  };

  @override
  Future<ImportOutcome> addAgent(ImportedAgent agent) async {
    final config = _config;
    if (!isFolderName(agent.name)) {
      return const ImportOutcome.skipped("its name is not a file name");
    }
    final files = AgentFiles(config);
    if (files.has(agent.name)) {
      return const ImportOutcome.skipped("already exists");
    }
    final source = AgentDefinition.blank
        .edited(
          name: agent.name,
          description: agent.description ?? "",
          instructions: agent.instructions,
          tools: null,
        )
        .toSource();
    if (source.trim().isEmpty) {
      return const ImportOutcome.skipped("no prompt");
    }
    try {
      await files.write(agent.name, source);
      return const ImportOutcome.imported();
    } catch (e) {
      logFailure("import", "could not write the agent ${agent.name}", e);
      return ImportOutcome.failed("could not write agent: $e");
    }
  }

  @override
  Future<ImportOutcome> addMcpServer(ImportedMcpServer server) async {
    final lists = _ref.read(mcpServerListsProvider);
    const at = AppAddress();
    final taken = {for (final s in lists.own(at)) s.name};
    final name = _mcpName(server.name);
    if (taken.contains(name)) {
      return const ImportOutcome.skipped("already exists");
    }
    final missing = [...server.environment, ...server.headers];
    final note = missing.isEmpty
        ? null
        : "Needs ${missing.join(", ")} set in its settings";
    final McpServerConfig config;
    if (server.url case final url?) {
      if (!isMcpServerUrl(url)) {
        return const ImportOutcome.skipped("its URL is not one");
      }
      config = RemoteMcpServer(
        id: McpServerConfig.newId(),
        name: name,
        url: Uri.parse(url.trim()),
        headers: server.headers,
        enabled: !server.needsSecret,
        note: note,
      );
    } else if (server.command case final command?) {
      config = LocalMcpServer(
        id: McpServerConfig.newId(),
        name: name,
        command: command,
        arguments: server.arguments,
        variables: server.environment,
        directory: server.directory,
        enabled: !server.needsSecret,
        note: note,
      );
    } else {
      return const ImportOutcome.skipped("neither a URL nor a command");
    }
    try {
      await lists.save(at, config);
      return const ImportOutcome.imported();
    } catch (e) {
      logFailure("import", "could not add the MCP server ${server.name}", e);
      return ImportOutcome.failed("could not add MCP server: $e");
    }
  }

  /// [raw] as an MCP server name — lowercase letters, digits and dashes,
  /// starting with a letter, at most 24 characters.
  static String _mcpName(String raw) {
    var base = slugOf(raw);
    if (base.isEmpty || !RegExp(r"^[a-z]").hasMatch(base)) {
      base = "server-$base";
    }
    return slugOf(base, max: 24);
  }

  @override
  Future<void> refresh() async {
    _placed.clear();
    _foldersSet.clear();
    _failed.clear();
    if (!_ref.mounted) return;
    _ref.invalidate(chatListProvider);
    _ref.invalidate(projectListProvider);
    await reloadAllPromptLibraries(_ref.read);
  }
}
