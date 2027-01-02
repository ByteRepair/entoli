import "../ask.dart";
import "../l10n/translation.dart";
import "../models.dart";
import "../shell_job.dart";
import "../sub_agents.dart";
import "../turn_action.dart" show CallControls;

class ChatViewState {
  ChatViewState({
    this.chat,
    this.isRunning = false,
    this.approvals = const {},
    this.questions = const {},
    this.runningSubAgents = const {},
    this.retry,
    this.status,
    this.unfinishedNotice,
    this.compactFailure,
    this.shellOutput = const {},
    this.steering = const [],
    this.queued = const [],
    this.runningJobs = const {},
    this.actions = const {},
    this.mirrored = false,
    this.compacting = false,
  });
  final Chat? chat;
  final bool isRunning;

  /// What each turn is waiting to be allowed, keyed by the reply that asked.
  final Map<String, List<ToolApproval>> approvals;

  /// What the agent is waiting to be told, turn-scoped like [approvals].
  final Map<String, List<AskRequest>> questions;

  /// The chat's sub-agents at work, by id, like [runningJobs]: one in the
  /// background outlives its turn.
  final Map<String, RunningSubAgent> runningSubAgents;

  /// Set while the backend is retrying a failed attempt; transient, never
  /// persisted.
  final String? retry;

  /// What the turn is doing, for the row the spinner is on; transient like
  /// [retry], null once the reply has started.
  final String? status;

  /// A compaction holds the floor (`Floor.holdWhile`): what is said now waits
  /// on the log for it to end, and nothing rewrites the thread. With no turn
  /// running the transcript says it is compacting.
  final bool compacting;

  /// A turn runs or a compaction holds the floor: a turn opened now would
  /// wait.
  bool get busy => isRunning || compacting;

  /// A notice for the [ResumeBar] when the turn ended resumable; turn-scoped,
  /// not persisted.
  final Phrase? unfinishedNotice;

  /// Why the last compaction the chat asked for did not land — an automatic
  /// one with no marker, or a `/compact` refused while a turn runs; not
  /// persisted, and cleared as the refusal stops being true or the next turn
  /// opens or a marker lands.
  final CompactionFailure? compactFailure;

  /// The tail of what a running command has printed, keyed by the reply it
  /// belongs to, since a message landing after that reply must not take it
  /// over; transient like [retry].
  final Map<String, String> shellOutput;

  /// What the user said to a running turn that it has not read yet, oldest
  /// first; not on the log until read.
  final List<Message> steering;

  /// What the user said that waits for a turn after the running ones, in order;
  /// on the log already, drawn beside [steering].
  final List<Message> queued;

  /// The background jobs running, by the call that started each; not
  /// turn-scoped, and empty on a mirror.
  final Map<String, ShellJob> runningJobs;

  /// What the user may do to each call a turn is waiting on right now that
  /// is not simply the turn's own: a command it waits on, a sub-agent it
  /// asked, by call id. What a call's card offers as Stop and Run in
  /// Background; a call with none is the turn's to stop whole.
  final Map<String, CallControls> actions;

  /// A chat that runs on another device: its jobs and their logs are there.
  final bool mirrored;

  /// Where the job [callId] started is: running here, or how the log says it
  /// ended, or neither.
  JobState jobOf(String callId) {
    final running = runningJobs[callId];
    if (running != null) return JobRunning(running);
    final end = chat?.jobEndOf(callId);
    if (end != null) return JobEnded(end);
    return mirrored ? const JobUnheard() : const JobLost();
  }

  /// The conversation as the page draws it: without what is [queued].
  late final Chat? drawn = _drawn();

  Chat? _drawn() {
    final chat = this.chat;
    if (chat == null || queued.isEmpty) return chat;
    final waiting = {for (final say in queued) say.id};
    return chat.copyWith(
      messages: [
        for (final m in chat.messages)
          if (!waiting.contains(m.id)) m,
      ],
    );
  }

  /// Who may speak now — see [RoomPhase] and "The room's phase is one answer"
  /// in `packages/entoli_core/lib/model/room/AGENTS.md`.
  RoomPhase get roomPhase => questions.values.any((q) => q.isNotEmpty)
      ? RoomPhase.waitingOnYou
      : isRunning
      ? RoomPhase.agentSpeaking
      : RoomPhase.open;

  /// Without what the turn writing [replyId] was holding; a sibling's is kept.
  ChatViewState withoutTurn(String replyId) => copyWith(
    approvals: {...approvals}..remove(replyId),
    questions: {...questions}..remove(replyId),
    shellOutput: {...shellOutput}..remove(replyId),
  );

  ChatViewState copyWith({
    Chat? chat,
    bool? isRunning,
    Map<String, List<ToolApproval>>? approvals,
    Map<String, List<AskRequest>>? questions,
    Map<String, RunningSubAgent>? runningSubAgents,
    String? retry,
    bool clearRetry = false,
    String? status,
    bool clearStatus = false,
    Phrase? unfinishedNotice,
    bool clearUnfinishedNotice = false,
    CompactionFailure? compactFailure,
    bool clearCompactFailure = false,
    Map<String, String>? shellOutput,
    List<Message>? steering,
    List<Message>? queued,
    Map<String, ShellJob>? runningJobs,
    Map<String, CallControls>? actions,
    bool? compacting,
  }) => ChatViewState(
    chat: chat ?? this.chat,
    isRunning: isRunning ?? this.isRunning,
    approvals: approvals ?? this.approvals,
    questions: questions ?? this.questions,
    runningSubAgents: runningSubAgents ?? this.runningSubAgents,
    retry: clearRetry ? null : (retry ?? this.retry),
    status: clearStatus ? null : (status ?? this.status),
    unfinishedNotice: clearUnfinishedNotice
        ? null
        : (unfinishedNotice ?? this.unfinishedNotice),
    compactFailure: clearCompactFailure
        ? null
        : (compactFailure ?? this.compactFailure),
    shellOutput: shellOutput ?? this.shellOutput,
    steering: steering ?? this.steering,
    queued: queued ?? this.queued,
    runningJobs: runningJobs ?? this.runningJobs,
    actions: actions ?? this.actions,
    mirrored: mirrored,
    compacting: compacting ?? this.compacting,
  );
}

/// Why a compaction the chat asked for did not land. One class per kind: a
/// refusal is true only while the turn it waited on runs, while a failed one
/// stands until it is tried again or the next turn opens.
sealed class CompactionFailure {
  const CompactionFailure(this.reason);

  /// What the chat says, and what the row under the conversation carries.
  final Phrase reason;

  /// Whether it stops being true once the room goes quiet.
  bool get clearsAtSettle;
}

/// Refused because a turn was running: nothing to retry while it does.
final class CompactionRefused extends CompactionFailure {
  const CompactionRefused(super.reason);

  @override
  bool get clearsAtSettle => true;
}

/// The summarizer failed. The chat can try the compaction again.
final class CompactionFailed extends CompactionFailure {
  const CompactionFailed(super.reason);

  @override
  bool get clearsAtSettle => false;
}

/// Who may speak in the room — see [ChatViewState.roomPhase].
enum RoomPhase {
  /// Nothing is running; the composer is the user's.
  open,

  /// A turn is running and has not asked anything.
  agentSpeaking,

  /// A turn is waiting on the user — the composer's place is taken by the
  /// question panel.
  waitingOnYou,
}
