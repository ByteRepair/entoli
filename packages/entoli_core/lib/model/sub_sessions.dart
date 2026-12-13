import "dart:async";

import "background_report.dart";
import "chat_repository.dart";
import "log.dart";
import "models.dart";
import "turn_sender.dart";

/// What a turn asks of the chats its agent starts: sub-sessions, each a chat
/// of the user's own that they can open, talk to and stop, drawn inside this
/// one in the sidebar. Unlike a sub-agent it outlives the turn, and what it
/// says goes to the user as much as to the agent: the agent hears each turn
/// it started there as a report, and nothing of the turns the user drives
/// there themselves. The app binds it; a turn with none is offered no
/// `start_session`.
abstract interface class SubSessions {
  /// Start a sub-session titled [title] and send it [prompt], over a copy of
  /// this chat's conversation where it [fork]s. Answers the chat at once;
  /// its turn's end reaches this chat's inbox.
  Future<ChatState> start({
    required String title,
    required String prompt,
    bool fork = false,
  });

  /// This chat's sub-sessions, the newest last.
  Future<List<ChatState>> list();

  /// Send [message] to sub-session [chatId], after the turn it is in.
  Future<void> message(String chatId, String message);
}

/// [SubSessions] over the chats on disk, each turn sent through [_sender] —
/// the path a trigger's turn takes, so the turn is the one the user sees if
/// they open the chat while it runs.
class ChildSessions implements SubSessions {
  ChildSessions(
    this._repo,
    this._sender,
    this.parentId,
    this.project, {
    required this.open,
  });

  final ChatRepository _repo;
  final TurnSender _sender;

  /// Opens a chat's room where none is: a report reaches a room through the
  /// inbox, and one posted while nobody had the parent open must still wake
  /// its agent.
  final void Function(String chatId) open;
  final String parentId;
  final String? project;

  @override
  Future<ChatState> start({
    required String title,
    required String prompt,
    bool fork = false,
  }) async {
    final chat = await _repo.createChat(
      title: title,
      project: project,
      parent: parentId,
    );
    if (fork) await _repo.forkInto(parentId, chat.state.id);
    _send(chat.state.id, prompt);
    return chat.state;
  }

  @override
  Future<List<ChatState>> list() async => [
    for (final chat in await _repo.listChats())
      if (chat.parent == parentId) chat,
  ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Future<void> message(String chatId, String message) async =>
      _send(chatId, message);

  /// Say [text] in [chatId] and report how the turn it starts ended, where
  /// this chat's agent hears it.
  void _send(String chatId, String text) => unawaited(
    _sender
        .send(chatId, text)
        .then((turn) async {
          final state = await _repo.loadState(chatId);
          _repo
              .inboxOf(parentId)
              .post(
                SessionReport(
                  chatId: chatId,
                  title: state?.title ?? "",
                  outcome: turn.outcome,
                  reply: turn.snippet,
                ),
              );
          open(parentId);
        })
        .catchError((Object e) {
          logFailure("sessions", "could not run a turn in $chatId", e);
        }),
  );
}

/// A chat's [SubSessions], for the turn running in [chatId] in [project].
typedef SubSessionsFactory =
    SubSessions Function(String chatId, String? project);
