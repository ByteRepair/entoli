import "package:file/file.dart" show File, FileMode;
import "package:path/path.dart" as p;

import "../model/config.dart";
import "../model/chat_log.dart";
import "../model/models.dart";
import "../model/sub_agent_log.dart";

/// One chat's sub-agent transcripts, under `<chat>/subagents/`, one per
/// sub-agent. Bound to a chat
/// and a project because a sub-agent belongs to the turn that spawned it and
/// there is nothing to look it up by otherwise — unlike `FileChatStore`, which
/// has to find a chat by id alone.
class FileSubAgentLog implements SubAgentLog {
  FileSubAgentLog(this.config, this.chatId, {this.project, this.feed});

  final AppConfig config;
  final String chatId;
  final String? project;

  /// Where a running transcript is held and announced as it is written. Null
  /// where nothing follows one.
  final SubAgentFeed? feed;

  String _path(String id) => config.subAgentFile(chatId, id, project: project);

  @override
  Future<void> append(String id, List<ChatRecord> records) async {
    if (records.isEmpty) return;
    final feed = this.feed;
    if (feed != null && !feed.holds(chatId, id)) {
      feed.open(chatId, id, await _records(id));
    }
    // Unlike a chat's log, nothing has created this directory: a sub-agent's
    // first record is the first thing to name it.
    await config.fs
        .directory(config.subAgentsDir(chatId, project: project))
        .create(recursive: true);
    await config.fs
        .file(_path(id))
        .writeAsString(encodeLog(records), mode: FileMode.append);
    feed?.add(chatId, id, records);
  }

  @override
  Future<List<Message>> read(String id) async => replay(await _records(id));

  @override
  Future<bool> isResumable(String id) async {
    final records = await _records(id);
    return records.isNotEmpty && endsUnfinished(replay(records), records);
  }

  @override
  Future<List<String>> ids() async {
    final dir = config.fs.directory(
      config.subAgentsDir(chatId, project: project),
    );
    if (!dir.existsSync()) return const [];
    final logs = [
      for (final file in dir.listSync().whereType<File>())
        if (p.extension(file.path) == ".jsonl") file,
    ]..sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
    return [for (final file in logs) p.basenameWithoutExtension(file.path)];
  }

  Future<List<ChatRecord>> _records(String id) async {
    final file = config.fs.file(_path(id));
    if (!file.existsSync()) return const [];
    return decodeLog(await file.readAsString());
  }
}
