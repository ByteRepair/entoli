import "../ask.dart";
import "../chat_log.dart" show ResumableTurn, TurnEnd, carriesOn;
import "../l10n/translation.dart";
import "../models.dart";
import "room_state.dart";

/// The room as the page reads it, and the one place it changes: whoever holds
/// the room hears each state whole.
final class RoomView {
  RoomView(this._changed, {required this._running});

  final void Function(ChatViewState state) _changed;

  /// Whether a turn is in flight: the turn table's answer, carried by every
  /// state shown.
  final bool Function() _running;
  ChatViewState _state = ChatViewState();
  bool _closed = false;

  ChatViewState get state => _state;
  Chat? get chat => _state.chat;
  bool get isRunning => _running();

  /// The room's holder is gone, and nothing is told from here on.
  bool get isClosed => _closed;
  void close() => _closed = true;

  void show(ChatViewState next) {
    _state = next.copyWith(isRunning: _running());
    if (!_closed) _changed(_state);
  }

  /// Changes the chat as it is now, read after whatever was awaited, so nothing
  /// changed in flight is reverted.
  void updateChat(Chat Function(Chat chat) change) {
    final chat = _state.chat;
    if (chat != null) show(_state.copyWith(chat: change(chat)));
  }

  /// Changes the message [id] by id rather than position: the last message is
  /// a running turn's only while it is the only turn.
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
  /// or null.
  void printing(String replyId, String? tail) {
    final others = {..._state.shellOutput}..remove(replyId);
    show(_state.copyWith(shellOutput: {...others, replyId: ?tail}));
  }

  /// The turn that wrote [replyId] has ended, [reason] how; what is left is
  /// what a reload would make of the log. Pre: the turn has left the table.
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
            // A refusal said while the turn ran is true no longer; a failed
            // compaction stands until it is tried again.
            clearCompactFailure:
                quiet && (_state.compactFailure?.clearsAtSettle ?? false),
            unfinishedNotice: reason == TurnEnd.stepLimit
                ? Phrase((tr) => tr.transcript.stepLimitReached)
                : null,
            clearUnfinishedNotice: reason != TurnEnd.stepLimit,
          ),
    );
  }

  /// What the room is doing, for the row the spinner is on; null clears it.
  void status(String? label) => show(
    label == null
        ? _state.copyWith(clearStatus: true)
        : _state.copyWith(status: label),
  );

  /// Whether a compaction holds the floor: see [ChatViewState.compacting].
  void showCompacting(bool on) => show(_state.copyWith(compacting: on));

  static final _compactingLabel =
      englishWords.transcript.compactingTheConversation;

  /// A compaction is under way, said on the spinner's row of the turn that
  /// runs it, `/compact`'s.
  void compactingStarted() => status(_compactingLabel);

  /// Cleared only while still its own, so a turn that opened meanwhile keeps
  /// what it said.
  void compactingEnded() {
    if (_state.status == _compactingLabel) status(null);
  }

  /// A compaction did not land, with why; null clears what was said.
  void compactionFailed(CompactionFailure? failure) {
    // Nothing changed, nothing to say: clearing a failure that is not standing
    // is one rebuild every delta does not need.
    if (failure == null && _state.compactFailure == null) return;
    show(
      failure == null
          ? _state.copyWith(clearCompactFailure: true)
          : _state.copyWith(compactFailure: failure),
    );
  }
}
