import "dart:async";

import "background_report.dart";
import "chat_repository.dart";
import "conversation_ref.dart";
import "log.dart";
import "models.dart";
import "turn_sender.dart" show TurnOutcome;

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

  /// Say [message] in sub-session [chatId]: read at its turn's next step
  /// where one is running, else the start of one.
  Future<void> message(String chatId, String message);
}

/// Says [say] in chat [chatId] as its room does a sub-agent's ask: steering
/// the turn under way, or opening one. Completes with the reply that answers
/// it, null where the chat was stopped first.
typedef AskChat = Future<Message?> Function(String chatId, Message say);

/// [SubSessions] over the chats on disk, each message said through [_ask],
/// so the turn is the one the user sees if they open the chat while it runs.
class ChildSessions implements SubSessions {
  ChildSessions(
    this._repo,
    this._ask,
    this.parentId,
    this.project, {
    required this.open,
  });

  final ChatRepository _repo;
  final AskChat _ask;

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
    _say(chat.state.id, prompt);
    return chat.state;
  }

  @override
  Future<List<ChatState>> list() async => [
    for (final chat in await _repo.listChats())
      if (chat.parent == parentId) chat,
  ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Future<void> message(String chatId, String message) async =>
      _say(chatId, message);

  /// Say [text] in [chatId], and report how the turn that answers it ended
  /// where this chat's agent hears it.
  void _say(String chatId, String text) => unawaited(
    _ask(chatId, _repo.composeUserPrompt(text, project: project))
        .then((reply) async {
          final state = await _repo.loadState(chatId);
          // Opened first, so the room is listening as the report lands.
          open(parentId);
          _repo
              .inboxOf(ConversationRef.chat(parentId))
              .post(
                SessionReport(
                  chatId: chatId,
                  title: state?.title ?? "",
                  outcome: _outcomeOf(reply),
                  reply: reply?.plainText ?? "",
                ),
              );
        })
        .catchError((Object e) {
          logFailure("sessions", "could not run a turn in $chatId", e);
        }),
  );

  static TurnOutcome _outcomeOf(Message? reply) => switch (reply) {
    null => TurnOutcome.aborted,
    _ when reply.parts.whereType<ErrorPart>().isNotEmpty => TurnOutcome.error,
    _ => TurnOutcome.done,
  };
}
