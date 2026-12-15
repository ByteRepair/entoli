import "package:entoli_core/agent/templates.dart" show systemProse;
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/formatting.dart" show safeCut;
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/transcript/storage.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../devices/chat.dart";
import "../selection.dart";

/// What the model of a live conversation is told as it starts: how to be the
/// voice of the assistant, and enough of the chat it joins to talk about it.
class LiveBriefing {
  LiveBriefing(this._ref, this._chatId);

  final Ref _ref;

  /// Null where the first words have yet to make one.
  final String? _chatId;

  static const _turns = 10;
  static const _turnLimit = 800;
  static const _listed = 40;

  Future<String> write() async {
    final chat = await _chat();
    final project = chat == null
        ? _ref.read(selectedProjectProvider).project
        : chat.state.project;
    final files = await _files(project);
    final said = chat == null ? const <String>[] : _recent(chat);
    return [
      systemProse("live-voice"),
      "# Where you are\n\nThe project is ${projectLabel(project)}.",
      if (chat != null)
        "The chat is called \"${chat.state.title.orUntitled}\".",
      if (files.isNotEmpty)
        "Its workspace holds, at the top:\n\n${files.join("\n")}",
      if (_running) "The agent is at work in the chat right now.",
      if (said.isNotEmpty) "# What was said before\n\n${said.join("\n\n")}",
    ].join("\n\n");
  }

  bool get _running => switch (_chatId) {
    final id? => _ref.read(heldChatProvider(id)).isRunning,
    null => false,
  };

  Future<Chat?> _chat() async {
    final id = _chatId;
    if (id == null) return null;
    final open = _ref.read(_ref.read(heldChatProvider(id)).view).chat;
    return open ?? await _ref.read(chatRepositoryProvider).openChat(id);
  }

  /// The end of the conversation, each turn cut to its start. What was said
  /// aloud in it stands where it was said.
  List<String> _recent(Chat chat) {
    final captions = Caption.of(chat);
    List<String> aloud(String? id) => [
      for (final c in captions[id] ?? const <Caption>[])
        switch (c.speaker) {
          LiveSpeaker.user => "User: ${_cut(c.text)}",
          LiveSpeaker.assistant => "You: ${_cut(c.text)}",
        },
    ];
    final said = [
      ...aloud(null),
      for (final m in chat.messages) ...[...?_turn(m), ...aloud(m.id)],
    ];
    return said.length > _turns ? said.sublist(said.length - _turns) : said;
  }

  static List<String>? _turn(Message m) {
    final (who, text) = switch (m.role) {
      // What was handed over, the captions around it say.
      MessageRole.user when m.isPrompt && m.relayed == null => (
        "User",
        m.plainText,
      ),
      MessageRole.assistant => ("[Agent]", m.finalText),
      _ => ("", ""),
    };
    return text.trim().isEmpty ? null : ["$who: ${_cut(text.trim())}"];
  }

  static String _cut(String text) =>
      text.length > _turnLimit ? "${safeCut(text, _turnLimit)}…" : text;

  /// The names at the top of the project's workspace, or of the chat's own
  /// where the project shares none.
  Future<List<String>> _files(String? project) async {
    final config = _ref.read(appConfigProvider);
    final shared = builtinProjectOf(project)?.sharedWorkspace ?? true;
    final id = _chatId;
    if (!shared && id == null) return const [];
    try {
      final entries = await _ref
          .read(workspaceProvider)
          .list(
            shared
                ? config.projectWorkspaceDir(project: project)
                : config.workspaceDir(id!, project: project),
          );
      final shown = entries.where((e) => !e.name.startsWith("."));
      return [
        for (final e in shown.take(_listed))
          e.isDirectory ? "${e.name}/" : e.name,
        if (shown.length > _listed) "… and ${shown.length - _listed} more",
      ];
    } catch (e) {
      logFailure("voice", "the workspace was not listed", e);
      return const [];
    }
  }
}
