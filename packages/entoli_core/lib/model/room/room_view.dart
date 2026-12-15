import "../ask.dart";
import "../chat_log.dart" show ResumableTurn, TurnEnd, carriesOn;
import "../l10n/translation.dart";
import "../models.dart";
import "room_state.dart";

/// The room as the page reads it, and the one place it changes: every piece
/// of the room writes its facts here, and whoever holds the room hears each
/// one whole.
final class RoomView {
  RoomView(this._changed, {required this._running, required this._steering});

  final void Function(ChatViewState state) _changed;

  /// Whether a turn is in flight, and what no turn has read yet: the turn
  /// table's answers, which every state shown carries, so nothing else
  /// says them.
  final bool Function() _running;
  final List<Message> Function() _steering;
  ChatViewState _state = ChatViewState();
  bool _closed = false;

  ChatViewState get state => _state;
  Chat? get chat => _state.chat;
  bool get isRunning => _running();

  /// The room's holder is gone, and nothing is told from here on.
  bool get isClosed => _closed;
  void close() => _closed = true;

  void show(ChatViewState next) {
    _state = next.copyWith(isRunning: _running(), steering: _steering());
    if (!_closed) _changed(_state);
  }

  /// Show the turn table as it is now.
  void refresh() => show(_state);

  /// Change the chat as it is now — read after whatever was awaited, so what
  /// changed in flight is not reverted. Nothing where no chat is loaded.
  void updateChat(Chat Function(Chat chat) change) {
    final chat = _state.chat;
    if (chat != null) show(_state.copyWith(chat: change(chat)));
  }

  /// Change the message [id], by id rather than by position: the last
  /// message is a running turn's only while it is the only turn.
  void updateMessage(String id, Message Function(Message) change) {
    final chat = _state.chat;
    if (chat == null) return;
    final at = chat.messages.indexWhere((m) => m.id == id);
    if (at < 0) return;
    final messages = List<Message>.from(chat.messages);
    messages[at] = change(messages[at]);
    show(_state.copyWith(chat: chat.copyWith(messages: messages)));
  }

  /// The turn writing [replyId] waits to be allowed [approval].
  void asked(String replyId, ToolApproval approval) => show(
    _state.copyWith(
      approvals: {
        ..._state.approvals,
        replyId: [...?_state.approvals[replyId], approval],
      },
    ),
  );

  /// The turn writing [replyId] waits to be told [request].
  void questioned(String replyId, AskRequest request) => show(
    _state.copyWith(
      questions: {
        ..._state.questions,
        replyId: [...?_state.questions[replyId], request],
      },
    ),
  );

  /// The tail of what the command of the turn writing [replyId] has printed,
  /// or null once its result is what the conversation keeps.
  void printing(String replyId, String? tail) {
    final others = {..._state.shellOutput}..remove(replyId);
    show(_state.copyWith(shellOutput: {...others, replyId: ?tail}));
  }

  /// The turn that wrote [replyId] has ended, [reason] how. What is left is
  /// what a reload would now make of the log, so a turn that gave up is offered to be carried on straight
  /// away — and only one a reload would offer, a callback having nothing to
  /// carry on.
  void turnEnded(String replyId, TurnEnd? reason) {
    final quiet = !_running();
    final messages = _state.chat?.messages ?? const <Message>[];
    final at = messages.indexWhere((m) => m.id == replyId);
    final carriesOnFrom = at < 1 || carriesOn(messages[at - 1]);
    show(
      _state
          .withoutTurn(replyId)
          .copyWith(
            chat: _state.chat?.copyWith(
              unfinished: (reason?.resumable ?? true) && carriesOnFrom,
              cutOff: reason == null && carriesOnFrom,
            ),
            clearRetry: quiet,
            clearStatus: quiet,
            unfinishedNotice: reason == TurnEnd.stepLimit
                ? Phrase((tr) => tr.transcript.stepLimitReached)
                : null,
          ),
    );
  }

  /// What the turn is doing, for the row the spinner is on; null clears it.
  void status(String? label) => show(
    label == null
        ? _state.copyWith(clearStatus: true)
        : _state.copyWith(status: label),
  );
}
