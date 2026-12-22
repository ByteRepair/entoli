import "package:clock/clock.dart";

import "chat_repository.dart";
import "l10n/translation.dart";
import "models.dart" show Chat, CompletionKind;
import "project.dart";
import "reminder_alarms.dart";
import "log.dart";
import "trigger.dart";
import "turn_sender.dart";

/// What one trigger run produced; [targetGone] is whether the fire found its
/// target chat deleted — no turn ran, the manager disarming it and the runner
/// wording the notification.
typedef TriggerRunResult = ({
  String chatId,
  TurnOutcome outcome,
  String snippet,
  bool targetGone,
});

/// The seam between deciding a trigger is due and running its turn, what
/// [TriggerManager] needs and its tests stand in for; [reason] is appended to
/// the prompt rather than sent beside it, so the log says why a turn started.
abstract interface class TriggerRuns {
  Future<TriggerRunResult> run(
    Trigger trigger,
    String reason,
    List<String> projects,
  );
}

/// Creates the chat or finds the target, stamps the trigger fired, and hands
/// the turn to a [TurnSender] wired from the UI layer, so there is one path
/// driving a turn and the controller's `isRunning` stays in step with the
/// backend's `runningTurns`. **The target is the trigger's [Trigger.chatId]**:
/// null means a new headless chat, as a user's schedule or reminder is, and a
/// chat id means the conversation that registered it carries on, its turns
/// running under that chat's own meta.
class TriggerRunner implements TriggerRuns {
  TriggerRunner({
    required this.repo,
    required this.sender,
    required this.alarms,
    required this.onListChanged,
    required this.onTriggerFired,
    required this.tr,
    this.clock = const Clock(),
  });

  final ChatRepository repo;
  final TurnSender sender;

  /// Notifies the one thing no one else words: a fire whose target chat has
  /// gone; completions are the manager's.
  final ReminderAlarms alarms;
  final Clock clock;

  /// The sidebar learns about the new chat when its first state lands.
  final void Function(String chatId) onListChanged;

  /// Stamps [Trigger.lastFiredAt] through whoever owns the list, before the
  /// turn runs.
  final Future<void> Function(Trigger trigger) onTriggerFired;

  /// The interface's language as a fire runs.
  final Translations Function() tr;

  @override
  Future<
    ({String chatId, TurnOutcome outcome, String snippet, bool targetGone})
  >
  run(Trigger trigger, String reason, List<String> projects) async {
    final target = trigger.chatId;
    return target == null
        ? _runNewChat(trigger, reason, projects)
        : _runIntoChat(trigger, reason, target);
  }

  /// The headless half: the prompt the trigger set, the reason a line under
  /// it, in a chat made for the fire.
  Future<
    ({String chatId, TurnOutcome outcome, String snippet, bool targetGone})
  >
  _runNewChat(Trigger trigger, String reason, List<String> projects) async {
    final project = projectOrDefault(trigger.project, projects);
    final chat = await repo.createChat(
      title: trigger.title(tr()),
      project: project,
      meta: trigger.meta,
    );
    await onTriggerFired(trigger.copyWith(lastFiredAt: clock.now()));
    onListChanged(chat.state.id);
    final result = await sender.send(
      chat.state.id,
      prompted(trigger.prompt, reason, member: trigger.member),
    );
    return (
      chatId: chat.state.id,
      outcome: result.outcome,
      snippet: result.snippet,
      targetGone: false,
    );
  }

  /// The chat-side half. The chat is validated before anything is stamped: a
  /// trigger naming a chat that has been deleted is the manager's to disarm,
  /// and this fire answers with a notification, worded here, and runs nothing.
  /// A same-chat fire while the user's own turn runs queues behind it on the
  /// room rather than being swallowed by Send's refusal.
  Future<
    ({String chatId, TurnOutcome outcome, String snippet, bool targetGone})
  >
  _runIntoChat(Trigger trigger, String reason, String chatId) async {
    Chat? chat;
    try {
      chat = await repo.openChat(chatId);
    } on StateError {
      // The store's own "no chat" — the deleted-target case this arm exists
      // for.
      chat = null;
    } catch (e) {
      // Anything else — a disk error, a storage blip — is not "gone": the
      // trigger stays armed for its next slot, with a line saying what
      // happened.
      logFailure(
        "triggers",
        "could not open target chat; the fire is skipped",
        e,
      );
      return (
        chatId: chatId,
        outcome: TurnOutcome.error,
        snippet: "",
        targetGone: false,
      );
    }
    if (chat == null) {
      logFailure("triggers", "target chat is gone; disarming", chatId);
      return _disarm(trigger, chatId, tr().model.theChatThisTriggerRuns);
    }
    if (repo.isMirrored(chatId)) {
      logFailure("triggers", "a paired device's chat; disarming", chatId);
      return _disarm(trigger, chatId, tr().model.thisTriggersChatIsElsewhere);
    }
    await onTriggerFired(trigger.copyWith(lastFiredAt: clock.now()));
    final result = await sender.send(
      chatId,
      prompted(trigger.prompt, reason, member: trigger.member),
    );
    return (
      chatId: chatId,
      outcome: result.outcome,
      snippet: result.snippet,
      targetGone: false,
    );
  }

  Future<TriggerRunResult> _disarm(
    Trigger trigger,
    String chatId,
    String why,
  ) async {
    await alarms.notify(title: trigger.title(tr()), body: why);
    return (
      chatId: chatId,
      outcome: TurnOutcome.error,
      snippet: "",
      targetGone: true,
    );
  }

  /// The one wording of "the fire, and what set it off": the prompt (its
  /// mention first where the trigger names a member), then the kind's reason
  /// in a line below; the tool's schema description names this shape.
  static String prompted(String prompt, String reason, {String? member}) => [
    if (member != null) "${CompletionKind.agent.trigger}$member",
    prompt,
    if (reason.isNotEmpty) "($reason)",
  ].join("\n\n");
}
