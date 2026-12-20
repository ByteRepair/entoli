/// A model that drives the desktop: it sees it, acts on it, and hands the
/// agent what is not desktop work. The counterpart of `LiveSession`; nothing
/// above it knows whether it watches a video feed or asks for pictures.
abstract interface class CephalonDriver {
  /// Starts driving under [instructions]. Throws where it cannot; closing is
  /// the caller's either way.
  Future<void> open(String instructions);

  /// What the user asked for. A hand-off carries the user's last words.
  void tell(String text);

  /// How the agent's work after a hand-off went. Never handed off again as
  /// the user's words.
  void report(String text);

  /// Whether it hears the user itself, over its own call. Where it does not,
  /// what the user says is transcribed above it and handed in by [tell].
  bool get hears;

  /// Opens or shuts the microphone of a driver that [hears]; a no-op
  /// otherwise.
  void setMicrophone(bool on);

  /// Done after the one [CephalonEnded].
  Stream<CephalonEvent> get events;

  /// Stops what it is doing and lets go of everything held, the session
  /// going on.
  Future<void> stop();

  Future<void> close();
}

/// Asked before an action runs, under the approval mode Settings > Cephalon
/// picked. True lets it run.
typedef CephalonApproval = Future<bool> Function(CephalonRequest request);

class CephalonRequest {
  const CephalonRequest(this.command, {required this.realPointer, this.on});

  /// The command as the model wrote it.
  final String command;

  /// It would take the user's own pointer or keyboard focus.
  final bool realPointer;

  /// The control it acts on, for a classifier to judge it by. Null where the
  /// user is to be asked.
  final String? on;
}

sealed class CephalonEvent {
  const CephalonEvent();
}

/// A command ran, or was skipped or failed, as [outcome] says.
final class CephalonActed extends CephalonEvent {
  const CephalonActed(this.command, this.outcome);
  final String command;
  final String outcome;
}

/// The driver heard the user say [text] itself. Only one that
/// [CephalonDriver.hears] says so.
final class CephalonHeard extends CephalonEvent {
  const CephalonHeard(this.text);
  final String text;
}

/// The model has answered and waits for the user, the task finished or not.
final class CephalonIdle extends CephalonEvent {
  const CephalonIdle();
}

/// The model said something to the user.
final class CephalonSaid extends CephalonEvent {
  const CephalonSaid(this.text);
  final String text;
}

/// The model handed the agent [words], the user's own, as work that is not on
/// the desktop. Answered by [CephalonDriver.report].
final class CephalonHandedOff extends CephalonEvent {
  const CephalonHandedOff(this.words);
  final String words;
}

/// The task is done, as the model sums it up.
final class CephalonFinished extends CephalonEvent {
  const CephalonFinished(this.summary);
  final String summary;
}

/// The model took [steps] steps without finishing and was stopped there. The
/// session stays open for the next instruction.
final class CephalonGaveUp extends CephalonEvent {
  const CephalonGaveUp(this.steps);
  final int steps;
}

/// Driving is over, with [error] where it did not end by being closed.
final class CephalonEnded extends CephalonEvent {
  const CephalonEnded([this.error]);

  /// As it was thrown: the app has the words for it.
  final Object? error;
}
