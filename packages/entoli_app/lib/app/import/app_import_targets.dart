import "dart:convert";
import "dart:io" show Platform;

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/agent_definition.dart" show AgentDefinition;
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/import/import_ledger.dart";
import "package:entoli_core/model/import/import_targets.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/import/import_words.dart" show slugOf;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/project.dart" show projectNameFrom;
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/store/prompts/skill_import.dart"
    show SkillPackage, isFolderName;
import "package:entoli_core/store/prompts/skill_validate.dart"
    show skillProblems;
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../project_edits.dart" show projectEditsProvider;
import "../prompts/agent_files.dart";
import "../prompts/skill_files.dart";
import "../settings/mcp_servers.dart";
import "../settings/scope.dart" show AppAddress, ProjectAddress;

/// What the import sources write into: the app's own stores behind the
/// `ImportTargets` port, so a source never touches them itself. Everything
/// here is desktop's, since only a desktop runs the import.
class AppImportTargets implements ImportTargets {
  AppImportTargets(this._ref, this._ledger);

  final Ref _ref;

  /// Remembers which project each source folder landed in, so a project made
  /// without a `projectFolder` is found on the next run instead of made again.
  final ImportLedgerPort _ledger;

  AppConfig get _config => _ref.read(appConfigProvider);

  /// [name]'s project folder, where it has one; null is the default project's.
  String? _projectFolder(String? name) => _ref
      .read(settingsRepoProvider)
      .projectAt(SettingsOrigin.here, project: name)
      .projectFolder;

  /// Folders this run has already placed, by [_key], to the project they
  /// landed in (null for the default project). A project given no
  /// `projectFolder` cannot be found by folder on disk, so every chat in that
  /// folder would otherwise make a project of its own.
  final _placed = <String, String?>{};

  /// The folders [placed] has already been given a `projectFolder`.
  final _foldersSet = <String>{};

  /// Folders whose project could not be made this run: one attempt, not one
  /// per kind that names the folder.
  final _failed = <String>{};

  /// The projects on disk, read once per run and kept current as this run
  /// makes more.
  List<(String?, String?)>? _projects;

  /// [folder]'s identity as a project folder on this filesystem: normalised,
  /// and folded where the volume ignores case.
  static String _key(String folder) {
    final normalized = p.normalize(folder);
    return Platform.isMacOS || Platform.isWindows
        ? normalized.toLowerCase()
        : normalized;
  }

  @override
  Future<ProjectOutcome> projectFor(
    ImportedProject project, {
    required bool setFolder,
  }) async {
    final config = _config;
    final folder = p.normalize(project.folder);
    final key = _key(folder);
    if (_failed.contains(key)) return const ProjectOutcome.failed();
    if (_placed.containsKey(key)) {
      final name = _placed[key];
      final note = setFolder && name != null
          ? await _setFolder(name, folder)
          : null;
      return ProjectOutcome(name, created: false, note: note);
    }
    final existing = await _existingProjects(config);
    for (final (name, existingFolder) in existing) {
      if (existingFolder == null) continue;
      if (_key(existingFolder) == key) {
        _placed[key] = name;
        _foldersSet.add(key);
        // The folder is already this project's; setting it again is a no-op.
        return ProjectOutcome(name, created: false);
      }
    }
    final remembered = _ledger.projectAt(key);
    if (remembered != null) {
      final matches = existing.where((p) => p.$1 == remembered);
      // Only a remembered project with no folder reaches here: one bound to
      // this folder was found above.
      if (matches.isNotEmpty && matches.first.$2 == null) {
        _placed[key] = remembered;
        final note = setFolder ? await _setFolder(remembered, folder) : null;
        return ProjectOutcome(remembered, created: false, note: note);
      }
    }
    final taken = {for (final (name, _) in existing) ?name?.toLowerCase()};
    final name = _freeName(
      projectNameFrom(project.name) ?? "imported",
      max: 64,
      isTaken: (name) => taken.contains(name.toLowerCase()),
    );
    try {
      await _ref.read(chatRepositoryProvider).createProject(name);
    } catch (e) {
      logFailure("import", "could not make the project $name", e);
      _failed.add(key);
      return const ProjectOutcome.failed();
    }
    _projects = [...existing, (name, null)];
    _placed[key] = name;
    try {
      await _ledger.recordProject(key, name);
    } catch (e) {
      // The project exists; only its memory for the next run was missed.
      logFailure("import", "could not remember the project $name", e);
    }
    final note = setFolder ? await _setFolder(name, folder) : null;
    return ProjectOutcome(name, created: true, note: note);
  }

  /// Gives [name] the source folder as its project folder, where the user
  /// asked for it and the same refusal test a picked folder takes lets it —
  /// returning what the user should hear where it was refused.
  Future<String?> _setFolder(String name, String folder) async {
    final key = _key(folder);
    if (_foldersSet.contains(key)) return null;
    final refusal = _ref.read(projectEditsProvider).refusal(name, folder);
    if (refusal != null) {
      return refusal.message.said(_ref.read(translationProvider));
    }
    if (_projectFolder(name) != folder) {
      await _ref
          .read(projectSettingsProvider(name).notifier)
          .setProjectFolder(folder);
    }
    _foldersSet.add(key);
    return null;
  }

  /// Every project that exists — the default project under a null name —
  /// with its `projectFolder` where it has one.
  Future<List<(String?, String?)>> _existingProjects(AppConfig config) async {
    if (_projects case final cached?) return cached;
    final names = await config.projectNames();
    return _projects = [
      (null, _projectFolder(null)),
      for (final name in names) (name, _projectFolder(name)),
    ];
  }

  /// [base] if it is free and fits in [max] characters, else the first of
  /// `base-2`, `base-3`… that does.
  static String _freeName(
    String base, {
    required int max,
    required bool Function(String) isTaken,
  }) {
    if (!isTaken(base)) return base;
    for (var i = 2; ; i++) {
      final suffix = "-$i";
      final head = base.length + suffix.length > max
          ? base.substring(0, max - suffix.length)
          : base;
      final candidate = "$head$suffix";
      if (!isTaken(candidate)) return candidate;
    }
  }

  /// The project [folder] lands in, making one where it is not there yet; null
  /// for the default project and on failure, which [failed] tells apart.
  Future<(String?, bool failed)> _projectForFolder(String? folder) async {
    if (folder == null) return (null, false);
    final outcome = await projectFor(
      ImportedProject.of(folder),
      setFolder: false,
    );
    return (outcome.failed ? null : outcome.name, outcome.failed);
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
      final keep = _config.globalInstructionsFile;
      var linked = false;
      await store.update((current) {
        if (current.files.contains(path)) return current;
        linked = true;
        return current.withFiles([...current.files, path], keep: keep);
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
    final (project, failed) = await _projectForFolder(folder);
    if (failed) {
      return const ImportOutcome.failed("the project could not be made");
    }
    final marker = "<!-- imported from ${instructions.sourcePath} -->";
    try {
      final repo = _ref.read(chatRepositoryProvider);
      final existing = await repo.projectInstructions(project);
      if (existing == null) {
        return const ImportOutcome.failed(
          "the project's instructions could not be read",
        );
      }
      if (existing.contains(marker)) {
        return const ImportOutcome.skipped("already imported");
      }
      final body = instructions.text.trim();
      final next = existing.trim().isEmpty
          ? "$marker\n$body\n"
          : "${existing.trimRight()}\n\n$marker\n$body\n";
      await repo.saveProjectInstructions(project, next);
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
    final (project, failed) = await _projectForFolder(skill.projectFolder);
    if (failed) {
      return const ImportOutcome.failed("the project could not be made");
    }
    final files = SkillFiles(config, project: project);
    if (files.has(skill.name, target: project)) {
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
        target: project,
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
      if (skill.license case final license?) "license: ${jsonEncode(license)}",
      if (skill.compatibility case final compatibility?)
        "compatibility: ${jsonEncode(compatibility)}",
      if (skill.allowedTools case final allowed?)
        "allowed-tools: ${jsonEncode(allowed)}",
      if (skill.metadata.isNotEmpty) ...[
        "metadata:",
        for (final entry in skill.metadata.entries)
          if (_scalar(entry.value) case final value?)
            "  ${jsonEncode(entry.key)}: ${jsonEncode(value)}",
      ],
    ];
    return "---\n${head.join("\n")}\n---\n\n${skill.body.trim()}\n";
  }

  static String? _scalar(Object? value) => switch (value) {
    String() => value,
    num() || bool() => "$value",
    _ => null,
  };

  /// The source tools a Claude-style agent list names, as the ids Entoli
  /// offers; null where none maps, so the agent keeps the defaults.
  static const _agentTools = {
    "Read": "read",
    "Grep": "read",
    "Glob": "read",
    "LS": "read",
    "Write": "write",
    "Edit": "edit",
    "MultiEdit": "edit",
    "NotebookEdit": "edit",
    "Bash": "bash",
    "WebFetch": "webfetch",
    "WebSearch": "websearch",
    "Task": "task",
    "TodoWrite": "todo",
    "TodoRead": "todo",
  };

  static Set<String>? _toolsFor(Set<String>? tools) {
    if (tools == null) return null;
    final mapped = {for (final tool in tools) ?_agentTools[tool]};
    return mapped.isEmpty ? null : mapped;
  }

  @override
  Future<ImportOutcome> addAgent(ImportedAgent agent) async {
    final config = _config;
    if (!isFolderName(agent.name)) {
      return const ImportOutcome.skipped("its name is not a file name");
    }
    final (project, failed) = await _projectForFolder(agent.projectFolder);
    if (failed) {
      return const ImportOutcome.failed("the project could not be made");
    }
    final files = AgentFiles(config, project: project);
    if (files.has(agent.name)) {
      return const ImportOutcome.skipped("already exists");
    }
    final source = AgentDefinition.blank
        .edited(
          name: agent.name,
          description: agent.description ?? "",
          instructions: agent.instructions,
          tools: _toolsFor(agent.tools),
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
    final (project, failed) = await _projectForFolder(server.projectFolder);
    if (failed) {
      return const ImportOutcome.failed("the project could not be made");
    }
    final at = server.projectFolder == null
        ? const AppAddress()
        : ProjectAddress(project);
    final url = server.url;
    final command = server.command;
    if (url == null && command == null) {
      return const ImportOutcome.skipped("neither a URL nor a command");
    }
    if (url != null && !isMcpServerUrl(url)) {
      return const ImportOutcome.skipped("its URL is not one");
    }
    final missing = [...server.environment, ...server.headers];
    final note = missing.isEmpty
        ? null
        : _ref
              .read(translationProvider)
              .devices
              .importMcpNeeds(names: missing.join(", "));
    McpServerConfig build(String name) => url != null
        ? RemoteMcpServer(
            id: McpServerConfig.newId(),
            name: name,
            url: Uri.parse(url.trim()),
            headers: server.headers,
            enabled: !server.needsSecret,
            note: note,
          )
        : LocalMcpServer(
            id: McpServerConfig.newId(),
            name: name,
            command: command!,
            arguments: server.arguments,
            variables: server.environment,
            directory: server.directory,
            enabled: !server.needsSecret,
            note: note,
          );
    // A server inherited from the app's level reaches this project too, so it
    // counts as already there.
    final existingServers = [
      ...lists.own(at),
      for (final row in lists.inherited(at)) row.server,
    ];
    final wanted = _mcpName(server.name);
    final name = _freeName(
      wanted,
      max: 24,
      isTaken: (name) => !lists.nameFree(at, name),
    );
    final config = build(name);
    // The same server from a previous run is already there, under the wanted
    // name or a suffixed one; a different one that slugs to the same name takes
    // the next free one.
    if (existingServers.any((s) => s.sameEndpoint(config))) {
      return const ImportOutcome.skipped("already exists");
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
    _projects = null;
    if (!_ref.mounted) return;
    _ref.invalidate(chatListProvider);
    _ref.invalidate(projectListProvider);
    await reloadAllPromptLibraries(_ref.read);
  }
}
