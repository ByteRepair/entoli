import "dart:convert";
import "dart:io";

import "package:entoli_core/model/l10n/translation.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/store/prompts/skill_import.dart"
    show agentFilePath, isFolderName;

import "../../core/l10n/translation.dart";
import "../../core/platform/platform.dart" as platform;
import "../../data/prompts/agent_pictures.dart";

/// A project's own agents on disk: which are there, and every write a page
/// makes to them, each through the directory's read-only lock.
class AgentFiles {
  const AgentFiles(this.config, {this.project});

  final AppConfig config;

  /// Null is the default project.
  final String? project;

  String get _dir => config.promptsDir(CompletionKind.agent, project: project);

  /// The agents in this project's own directory; every other name a library
  /// lists is inherited or bundled.
  Future<Set<String>> own() async {
    final names = <String>{};
    final dir = Directory(_dir);
    if (dir.existsSync()) {
      await for (final entity in dir.list()) {
        if (entity is File && p.extension(entity.path) == ".md") {
          names.add(p.basenameWithoutExtension(entity.path));
        }
      }
    }
    return names;
  }

  bool has(String name) =>
      File(agentFilePath(config, name, project: project)).existsSync();

  /// Writes [name] as [source]. [removes] names the file a rename takes
  /// away, written over first so a failure halfway leaves the agent where it
  /// was. [face] is what the agent looks like now: an agent written over
  /// another does not keep the face of the one it replaced. The create is
  /// load-bearing: `writeAsString` does not make parents.
  Future<void> write(
    String name,
    String source, {
    String? removes,
    AgentFace? face,
  }) {
    final renames = removes != null && removes != name;
    return platform.readOnlyDirs.of(_dir).write(() async {
      final file = File(agentFilePath(config, name, project: project));
      await file.create(recursive: true);
      await file.writeAsString(source);
      if (renames) {
        await File(agentFilePath(config, removes, project: project)).delete();
        await writeAgentFace(config, removes, null, project: project);
      }
      await writeAgentFace(config, name, face, project: project);
    });
  }

  /// Puts [id] on the `tools:` list of each agent here that has a list
  /// without it, and answers whether any file changed. An agent with no list
  /// has every tool at its default already, and one whose list names [id]
  /// is left as the user wrote it. Only the `.md` is written: the face stays.
  Future<bool> addTool(String id) => _grant(id);

  /// Adds [id] to the `tools:` list of each agent that names [beside],
  /// as when the connector [beside] grants is renamed [id].
  Future<bool> addToolBeside(String id, String beside) =>
      _grant(id, beside: beside);

  Future<bool> _grant(String id, {String? beside}) async {
    var changed = false;
    for (final name in await own()) {
      final file = File(agentFilePath(config, name, project: project));
      final agent = AgentDefinition.of(
        PromptDocument.parse(
          CompletionKind.agent,
          name,
          await file.readAsString(),
        ),
      );
      final tools = agent.tools;
      if (tools == null || tools.contains(id)) continue;
      if (beside != null && !tools.contains(beside)) continue;
      final source = agent
          .edited(
            name: agent.name,
            description: agent.description,
            instructions: agent.instructions,
            tools: {...tools, id},
          )
          .toSource();
      await platform.readOnlyDirs
          .of(_dir)
          .write(() => file.writeAsString(source));
      changed = true;
    }
    return changed;
  }

  /// What [name] looks like now, null for none, leaving its `.md` alone.
  Future<void> setFace(String name, AgentFace? face) => platform.readOnlyDirs
      .of(_dir)
      .write(() => writeAgentFace(config, name, face, project: project));

  Future<void> delete(String name) =>
      platform.readOnlyDirs.of(_dir).write(() async {
        await File(agentFilePath(config, name, project: project)).delete();
        await writeAgentFace(config, name, null, project: project);
      });

  /// An imported `.md` read as the agent it would be: under its file's own
  /// name, the way an editor save names one. A body with nothing in it is
  /// refused, being a mention that does nothing.
  static ({String name, String source})? import(
    String fileName,
    List<int> bytes, {
    required void Function(Phrase why) refuse,
  }) {
    final source = utf8.decode(bytes, allowMalformed: true);
    final document = PromptDocument.parse(CompletionKind.agent, "", source);
    if (document.body.isEmpty) {
      refuse(Phrase((tr) => tr.settings.thatFileCannotBeImportedThere));
      return null;
    }
    final name = p.basenameWithoutExtension(fileName);
    if (!isFolderName(name)) {
      refuse(Phrase((tr) => tr.settings.thatFileCannotBeImportedIts));
      return null;
    }
    return (name: name, source: source);
  }
}
