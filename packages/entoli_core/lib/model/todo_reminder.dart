import "models.dart";
import "system_notification.dart";
import "todo.dart";

/// The app's word to the model that its task list still has work open, said
/// when a turn stops on one and, [gap] messages on, ahead of a later prompt.
class TodoReminder {
  const TodoReminder(this.list);

  final TodoList list;

  /// How many messages go by, since the list was last written or reminded of,
  /// before a turn opens with a reminder.
  static const gap = 6;

  /// Opens every reminder, which is how [due] finds the last one on the log.
  static const _lead = "Your task list still has";

  // A model read a bare "carry on" as the user's go-ahead over their own "one
  // at a time", so the user's words are put first.
  static const _carryOn =
      "The user's own words come before this reminder: where they asked you to "
      "wait, stop, or take the tasks one at a time, end your reply and leave "
      "the rest for them. Otherwise carry on with them. If one turned out "
      "unnecessary, drop it from the list; if the work they track is over, "
      "clear it with an empty one";

  /// The reminder [viewer]'s next turn opens with, or null where none is due;
  /// read off the log alone, so a reload answers the same.
  static TodoReminder? due(List<Message> messages, {required String viewer}) {
    for (var at = messages.length - 1; at >= 0; at--) {
      final message = messages[at];
      final recent = messages.length - 1 - at < gap;
      if (TodoList.lastOf(message, viewer: viewer) case final list?) {
        return recent || list.unfinished.isEmpty ? null : TodoReminder(list);
      }
      if (recent && _isReminder(message) && noticeFor(message, viewer)) {
        return null;
      }
    }
    return null;
  }

  static bool _isReminder(Message message) =>
      message.role == MessageRole.system &&
      isNotice(message) &&
      systemNotificationBody(message.plainText).startsWith(_lead);

  /// What a turn that stops with tasks left is told.
  String get atStop => _worded(
    [for (final item in list.unfinished) "- ${item.content}"],
    "$_carryOn; if you are stopping with tasks left, say in your reply which "
    "and why.",
  );

  /// What a later turn opens with: the whole list, the call that wrote it
  /// being far behind.
  String get atOpening => _worded([
    for (final item in list.items)
      "${item.finished ? "[x]" : "[ ]"} ${item.content}",
  ], "$_carryOn.");

  String _worded(List<String> tasks, String advice) => systemNotification([
    "$_lead ${list.unfinished.length} task(s) not completed:",
    ...tasks,
    advice,
  ]);

  /// [atOpening] as the log keeps it, for the participant named [to], in a
  /// system message so nothing takes it for a prompt.
  Message message({required String id, required String to}) => Message(
    id: id,
    role: MessageRole.system,
    createdAt: DateTime.now(),
    addressees: ["${CompletionKind.agent.trigger}$to"],
    parts: [MessagePart.text(text: atOpening)],
  );
}
