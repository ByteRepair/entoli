import "dart:async";

import "answer.dart";
import "chat_repository.dart";
import "log.dart";
import "models.dart";
import "sub_agents.dart" show ForkSource;
import "system_notification.dart";

const _fromParent = "The agent that started this chat says:";

/// What the agent that started a sub-session says in it, marked as the app
/// speaking for that agent: the session's model and its user can tell it
/// from the user's own words, nothing in it runs as a `!` command, and the
/// turn it opens is known as the agent's after a restart.
String fromParentAgent(String text) =>
    systemNotification([_fromParent, text.trim()]);

/// Whether [text] is what [fromParentAgent] made.
bool isFromParentAgent(String text) =>
    isSystemNotification(text) &&
    systemNotificationBody(text).startsWith(_fromParent);

/// What a turn asks of the chats its agent starts: sub-sessions, each a chat
/// of the user's own that they can open, talk to and stop, drawn inside this
/// one in the sidebar. Unlike a sub-agent it outlives the turn, and what it
/// says goes to the user as much as to the agent. Its room reports each turn
/// it ends to this chat (`SessionReport`). The app binds it; a turn with none
/// is offered no `start_session`.
abstract interface class SubSessions {
  /// Start a sub-session titled [title] and send it [prompt], over a copy of
  /// [fork] where there is one. Answers the chat at once; its turn's end
  /// reaches this chat's inbox.
  Future<ChatState> start({
    required String title,
    required String prompt,
    ForkSource? fork,
  });

  /// Whether [chatId] is one of this chat's sub-sessions.
  Future<bool> has(String chatId);

  /// Say [message] in sub-session [chatId]: read at its turn's next step
  /// where one is running, else the start of one.
  Future<void> message(String chatId, String message);

  /// Stop sub-session [chatId]'s turn; false where none was running.
  Future<bool> stop(String chatId);
}

/// The chats sub-sessions run in, as the app holds them.
abstract interface class SessionChats {
  /// Say [say] in chat [chatId] as its room does a sub-agent's ask: steering
  /// the turn under way, or opening one. Completes with its answer.
  Future<Answer> ask(String chatId, Message say);

  /// Stop chat [chatId]'s turn, as its stop button does; false where none
  /// was running.
  Future<bool> stop(String chatId);
}

/// [SubSessions] over the chats on disk, each told things through [_chats],
/// so the turn is the one the user sees if they open the chat while it runs.
class ChildSessions implements SubSessions {
  ChildSessions(
    this._repo,
    this._chats,
    this.parentId,
    this.project, {
    required this.open,
  });

  final ChatRepository _repo;
  final SessionChats _chats;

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
    ForkSource? fork,
  }) async {
    final chat = await _repo.createChat(
      title: title,
      project: project,
      parent: parentId,
    );
    if (fork != null) await _repo.forkInto(parentId, chat.state.id, fork);
    _say(chat.state.id, prompt);
    return chat.state;
  }

  @override
  Future<bool> has(String chatId) async =>
      (await _repo.loadState(chatId))?.parent == parentId;

  @override
  Future<void> message(String chatId, String message) async =>
      _say(chatId, message);

  @override
  Future<bool> stop(String chatId) => _chats.stop(chatId);

  /// Say [text] in [chatId] as this chat's agent. Its room reports how the
  /// turn ends; the parent, where it is still there, is opened once it has,
  /// to hear it.
  void _say(String chatId, String text) => unawaited(
    _chats
        .ask(
          chatId,
          _repo.composeUserPrompt(fromParentAgent(text), project: project),
        )
        .then((_) async {
          if (await _repo.loadState(parentId) != null) open(parentId);
        })
        .catchError((Object e) {
          logFailure("sessions", "could not run a turn in $chatId", e);
        }),
  );
}
