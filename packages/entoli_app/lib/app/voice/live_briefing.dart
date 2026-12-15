import "package:collection/collection.dart";
import "package:entoli_core/agent/templates.dart" show systemProse;
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/formatting.dart" show cutHead;
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/turn_text.dart";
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
    final said = chat == null ? const Iterable<String>.empty() : _recent(chat);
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
  static Iterable<String> _recent(Chat chat) {
    final aloud = chat.captions.reversed.groupListsBy((c) => c.after);
    Iterable<String> newestFirst() sync* {
      for (final m in chat.messages.reversed) {
        yield* aloud[m.id]?.map(_caption) ?? const [];
        if (_turn(m) case final turn?) yield turn;
      }
      yield* aloud[null]?.map(_caption) ?? const [];
    }

    return newestFirst().take(_turns).toList().reversed;
  }

  static String _caption(Caption c) {
    final who = switch (c.speaker) {
      LiveSpeaker.user => "User",
      LiveSpeaker.assistant => "You",
    };
    return "$who: ${cutHead(c.text, _turnLimit)}";
  }

  static String? _turn(Message m) {
    // What was handed over, the captions around it say.
    if (m.relayed != null) return null;
    final text = turnText(m);
    if (text == null) return null;
    final who = m.role == MessageRole.user ? "User" : "[Agent]";
    return "$who: ${cutHead(text, _turnLimit)}";
  }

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
