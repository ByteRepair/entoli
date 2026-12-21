import "../ask.dart";
import "../l10n/translation.dart";
import "../models.dart";
import "../shell_job.dart";
import "../sub_agents.dart";

/// Per-chat state container exposed to the UI.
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
    this.mirrored = false,
  });
  final Chat? chat;
  final bool isRunning;

  /// What the turn is waiting to be allowed, keyed by the reply that asked
  /// for it — each turn's banner answers its own turn, and a room with two
  /// running shows both.
  final Map<String, List<ToolApproval>> approvals;

  /// What the agent is waiting to be told. Turn-scoped like [approvals]: the
  /// call and the answers are what the conversation keeps.
  final Map<String, List<AskRequest>> questions;

  /// The chat's sub-agents at work, by id: the backend's list, like
  /// [runningJobs], since one in the background outlives its turn. Only the
  /// running strip and the live transcript read it; the call and its result
  /// are what the log keeps.
  final Map<String, RunningSubAgent> runningSubAgents;

  /// Set while the backend is retrying a failed attempt. Transient: it belongs
  /// to the running turn, not to the conversation, so it is never persisted.
  final String? retry;

  /// What the turn is doing, for the row the spinner is on. Transient like
  /// [retry], and null once the reply has started — from there the caret is
  /// what says the turn is alive.
  final String? status;

  /// A notice for the [ResumeBar] when the turn ended resumable — "Step limit
  /// reached" for a step limit, null otherwise. Turn-scoped: not persisted, so
  /// a reload shows the default "Unfinished turn" text.
  final Phrase? unfinishedNotice;

  /// Why the last automatic compaction landed no marker, for the chat to say
  /// in red where the divider would have been. An automatic one has no turn
  /// to carry an error part, and one that fails without a word is the worst
  /// way it can fail. Not persisted: the next settle tries again, and says
  /// so again if it fails again; the next turn and a landed marker clear it.
  final String? compactFailure;

  /// The tail of what a running command has printed, keyed by the reply it
  /// belongs to — a message landing after that reply must not take it over.
  /// Transient like [retry]: the call/result pair is what the conversation
  /// keeps, so the block is gone the moment the pair completes.
  final Map<String, String> shellOutput;

  /// What the user said to a running turn that it has not read yet, oldest
  /// first. Not on the log until it is read, when it lands in the reply.
  final List<Message> steering;

  /// What the user said that waits for a turn after the running ones, in the
  /// order it will be said. On the log already, but drawn beside [steering]
  /// rather than in the conversation until its turn opens.
  final List<Message> queued;

  /// The background jobs running, by the call that started each. Not
  /// turn-scoped: a job runs on past its turn. Empty on a mirror, whose jobs
  /// are the other device's.
  final Map<String, ShellJob> runningJobs;

  /// A chat that runs on another device: its jobs and their logs are there.
  final bool mirrored;

  /// Where the job [callId] started is: running here, or how the log says it
  /// ended, or neither. The one place the two meet.
  JobState jobOf(String callId) {
    final running = runningJobs[callId];
    if (running != null) return JobRunning(running);
    final end = chat?.jobEndOf(callId);
    if (end != null) return JobEnded(end);
    return mirrored ? const JobUnheard() : const JobLost();
  }

  /// The conversation as the page draws it: without what is [queued], which
  /// is drawn above the composer until its turn opens.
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

  /// Who may speak now — see [RoomPhase], whose facts "The room's phase is
  /// one answer" in `packages/entoli_core/lib/model/room/AGENTS.md` owns.
  RoomPhase get roomPhase => questions.values.any((q) => q.isNotEmpty)
      ? RoomPhase.waitingOnYou
      : isRunning
      ? RoomPhase.agentSpeaking
      : RoomPhase.open;

  /// Without what the turn writing [replyId] was holding: its banners, its
  /// questions and its command's live output leave with it, a sibling's kept.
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
    String? compactFailure,
    bool clearCompactFailure = false,
    Map<String, String>? shellOutput,
    List<Message>? steering,
    List<Message>? queued,
    Map<String, ShellJob>? runningJobs,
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
    mirrored: mirrored,
  );
}

/// Who may speak in the room — see [ChatViewState.roomPhase].
enum RoomPhase {
  /// Nothing is running; the composer is the user's.
  open,

  /// A turn is running and has not asked anything: a participant is
  /// speaking, the composer shows Stop.
  agentSpeaking,

  /// A turn is waiting on the user — the composer's place is taken by the
  /// question panel.
  waitingOnYou,
}
