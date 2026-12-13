import "package:collection/collection.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";

/// Replies offered under a chat's last answer. Not in the log: they are not
/// a thing said, and a reload or another device has no use for them.
class SuggestedReplies {
  const SuggestedReplies(this.answerId, this.replies);

  /// The answer they follow. Shown only while it is still the last message.
  final String answerId;
  final List<String> replies;

  /// What [view] should show of these: nothing once a turn runs or anything
  /// was said after the answer.
  List<String> shownIn(ChatViewState view) =>
      !view.isRunning && view.chat?.messages.lastOrNull?.id == answerId
      ? replies
      : const [];

  /// The last exchange in [messages], when it ends in an answer to the user.
  static ({Message said, Message answer})? lastExchange(
    List<Message> messages,
  ) {
    final answer = messages.lastOrNull;
    if (answer == null || answer.role != MessageRole.assistant) return null;
    final said = messages.lastWhereOrNull((m) => m.role == MessageRole.user);
    return said == null ? null : (said: said, answer: answer);
  }
}

class SuggestedRepliesNotifier extends Notifier<SuggestedReplies?> {
  @override
  SuggestedReplies? build() => null;

  void offer(SuggestedReplies? replies) => state = replies;
}

/// Kept alive by the chat's controller, which fills it.
final suggestedRepliesProvider = NotifierProvider.autoDispose
    .family<SuggestedRepliesNotifier, SuggestedReplies?, String>(
      (_) => SuggestedRepliesNotifier(),
    );
