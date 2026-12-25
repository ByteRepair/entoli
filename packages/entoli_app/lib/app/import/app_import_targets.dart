import "dart:convert";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/agent_definition.dart" show AgentDefinition;
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/documents.dart" show writeThroughRename;
import "package:entoli_core/model/import/import_targets.dart";
import "package:entoli_core/model/import/import_types.dart";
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

  @override
  Future<ProjectOutcome> projectFor(
    ImportedProject project, {
    required bool setFolder,
  }) async {
    final config = _config;
    final folder = p.normalize(project.folder);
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
      return const ProjectOutcome.failed();
    }
    if (setFolder) await _setFolder(name, folder);
    _placed[folder] = name;
    return ProjectOutcome(name, created: true);
  }

  /// Gives [name] the source folder as its project folder, where the user
  /// asked for it and the same refusal test a picked folder takes lets it.
  Future<void> _setFolder(String name, String folder) async {
    final refusal = _ref.read(projectEditsProvider).refusal(name, folder);
    if (refusal != null) return;
    if (ProjectSettings.load(_config, project: name).projectFolder == folder) {
      return;
    }
    await _ref
        .read(projectSettingsProvider(name).notifier)
        .setProjectFolder(folder);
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
    try {
      final chat = await repo.createChat(
        title: title.trim().isEmpty ? "Imported chat" : title.trim(),
        project: project,
      );
      await repo.append(chat.state.id, records);
      _ref.invalidate(chatListProvider);
      return ImportOutcome.imported(chat: chat.state.id);
    } catch (e) {
      logFailure("import", "could not write an imported chat", e);
      return ImportOutcome.failed("could not write chat: $e");
    }
  }

  @override
  Future<ImportOutcome> linkInstructions(
    ImportedInstructions instructions,
  ) async {
    final path = instructions.sourcePath;
    final store = _ref.read(linkedInstructionsStoreProvider);
    final linked = await store.load();
    if (linked.files.contains(path)) {
      return const ImportOutcome.skipped("already linked");
    }
    await store.update(
      (current) => current.withFiles([
        ...current.files,
        path,
      ], keep: _config.globalInstructionsFile),
    );
    return const ImportOutcome.imported();
  }

  @override
  Future<ImportOutcome> appendProjectInstructions(
    ImportedInstructions instructions,
  ) async {
    final folder = instructions.projectFolder;
    if (folder == null) return const ImportOutcome.failed("no project folder");
    final outcome = await projectFor(
      ImportedProject(
        folder: folder,
        name: projectNameFrom(p.basename(folder)) ?? "imported",
      ),
      setFolder: false,
    );
    if (outcome.failed) {
      return const ImportOutcome.failed("the project could not be made");
    }
    final config = _config;
    final path = config.projectInstructionsFile(project: outcome.name);
    final marker = "<!-- imported from ${instructions.sourcePath} -->";
    try {
      final file = config.fs.file(path);
      final existing = file.existsSync() ? await file.readAsString() : "";
      if (existing.contains(marker)) {
        return const ImportOutcome.skipped("already imported");
      }
      final body = instructions.text.trim();
      final next = existing.trim().isEmpty
          ? "$marker\n$body\n"
          : "${existing.trimRight()}\n\n$marker\n$body\n";
      final dir = config.fs.directory(p.dirname(path));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      await writeThroughRename(config.fs, path, utf8.encode(next));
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
        enabled: missing.isEmpty,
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
        enabled: missing.isEmpty,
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
    var base = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r"[^a-z0-9]+"), "-")
        .replaceAll(RegExp(r"^-+|-+$"), "");
    if (base.isEmpty || !RegExp(r"^[a-z]").hasMatch(base)) {
      base = "server-$base";
    }
    if (base.length > 24) {
      base = base.substring(0, 24).replaceAll(RegExp(r"-+$"), "");
    }
    return base;
  }

  @override
  Future<void> refresh() async {
    _ref.invalidate(chatListProvider);
    _ref.invalidate(projectListProvider);
    await reloadAllPromptLibraries(_ref.read);
  }
}
