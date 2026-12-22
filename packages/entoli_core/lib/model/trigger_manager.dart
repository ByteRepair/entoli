import "dart:async";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart" show debugPrintStack, kDebugMode;

import "l10n/translation.dart";
import "log.dart" show logFailure;
import "reminder_alarms.dart";
import "prompt_library.dart";
import "models.dart" show CompletionKind;
import "trigger.dart";
import "trigger_kinds.dart";
import "trigger_runner.dart";
import "turn_sender.dart";

/// The seam the trigger tools reach, one per chat, built with that chat's id
/// so the tools carry none of their own; a worker is withheld the registry
/// outright.
abstract interface class TriggerRegistry {
  /// Stores a trigger with a fresh id and request code armed against now, in
  /// the chat this registry answers for; a [member] the project's library does
  /// not hold is refused.
  Future<Trigger> register({
    required TriggerSource source,
    required String prompt,
    String? name,
    String? member,
  });

  /// This chat's own — what the tools list, and what may be removed.
  Future<List<Trigger>> own();

  Future<void> remove(String id);
}

/// What the manager needs from whoever owns the trigger list: read on use and
/// written whole, so nothing keeps a second copy to drift from disk.
abstract interface class TriggerList {
  List<Trigger> get triggers;

  /// Replace the list, persisting it; whatever changes what a kind watches
  /// comes back through [TriggerManager.reload].
  Future<void> write(List<Trigger> triggers);

  /// Replace the one trigger whose id matches, keeping list order; every
  /// single-trigger change goes through this, so the list owns how it is kept.
  Future<void> replace(Trigger trigger);
}

/// The room's scheduler side over every trigger source: a registry of
/// [TriggerKind]s and the one fire path no kind touches. **Dart is the sole
/// arbiter of what runs**: Kotlin only nudges, and the single-flight set is
/// keyed **before the first await**, asking the platform being a round trip.
class TriggerManager {
  TriggerManager({
    required this.kinds,
    required this.alarmPort,
    required this.runner,
    required this.list,
    required this.projects,
    required this.tr,
    this.clock = const Clock(),
  });

  /// The behaviours, one per source kind; a source this build does not know
  /// matches no kind and never fires, left armed against nothing rather than
  /// dropped.
  final List<TriggerKind> kinds;

  /// Both halves of the alarm port: scheduling the kinds diff through, notify
  /// the manager's own; [ReminderAlarms.doneFiring] rides here because the
  /// hold it releases is the launch's, not one kind's.
  final ReminderAlarms alarmPort;
  final TriggerRuns runner;
  final TriggerList list;

  /// The interface's language as a fire ends.
  final Translations Function() tr;

  /// The projects that exist, asked only when a fire has to name a new chat's
  /// project.
  final Future<List<String>> Function() projects;
  final Clock clock;

  /// What a completion notification titles, [Trigger.title]'s one wording with
  /// no second copy.
  String nameOf(Trigger trigger) => trigger.title(tr());

  StreamSubscription<void>? _nudges;
  final Map<TriggerKind, StreamSubscription<TriggerFire>> _watches = {};

  /// Triggers with a turn running; a second watcher arriving meanwhile finds
  /// its id here and stands down.
  final Set<String> _runningIds = {};

  /// The fires this generation's watches delivered and have not finished, one
  /// future to await so a reload's caller settles what its own watches opened
  /// with; reset on rebuild, since a previous generation's outstanding turn is
  /// the single-flight set's business. Contained on purpose: the provider
  /// calls reload unawaited, so a run that hangs hangs only the drain that
  /// opened it, and nothing the user typed waits on it.
  Future<void> _delivered = Future.value();

  /// Started once; it wires itself up rather than waiting to be watched.
  Future<void> start() async {
    _nudges = alarmPort.fired.listen((_) => onNudged());
    await reload();
  }

  void dispose() {
    _nudges?.cancel();
    for (final sub in _watches.values) {
      unawaited(sub.cancel());
    }
    _watches.clear();
  }

  /// The kind whose source this trigger carries, or null for a source this
  /// build does not know.
  TriggerKind? _kindOf(Trigger trigger) {
    for (final kind in kinds) {
      if (kind.matches(trigger)) return kind;
    }
    return null;
  }

  /// The list changed: rebuild the kinds' watches — each diffing its own
  /// alarms, catching up its own past-due fires and aiming its own timer —
  /// then release the launch's hold, after whatever the watches report, since
  /// a watch parked on a platform round trip would otherwise be released
  /// under. It is a no-op while a fire's turn is running, since a fire stamps
  /// the list mid-turn, which re-enters here, and releasing then would drop
  /// the receiver's hold before the turn's own has registered. See "Waking for
  /// a reminder" in `android/AGENTS.md`.
  Future<void> reload() async {
    final started = <Future<void>>[];
    for (final sub in _watches.values) {
      unawaited(sub.cancel());
    }
    _watches.clear();
    // This generation's drain starts here: what the last one opened and never
    // finished is not waited on again (see _delivered).
    _delivered = Future.value();
    for (final kind in kinds) {
      final ofKind = [
        for (final t in list.triggers)
          if (kind.matches(t) && kind.armed(t)) t,
      ];
      final watch = kind.watch(ofKind, clock);
      started.add(watch.started);
      _watches[kind] = watch.stream.listen(_onFire);
    }
    for (final future in started) {
      await future;
    }
    // The jobs the port still holds that no clock trigger wants — a trigger
    // deleted or disabled while the app was closed left its job behind, and
    // two clock kinds share one alarm port, so each kind's wanted misses the
    // other's codes; this wanted is the union the watches armed.
    if (alarmPort.available && alarmPort.schedules) {
      final wanted = <int>{
        for (final t in list.triggers)
          if (t.requestCode != null && (_kindOf(t)?.armed(t) ?? false))
            t.requestCode!,
      };
      for (final code in await alarmPort.staleCodes(wanted)) {
        await alarmPort.cancel(code);
      }
    }
    // The catch-up fires settled to their claims — the claim is the
    // synchronous head of every fire path, so one pump covers the deliveries;
    // a run hanging beyond that is the single-flight set's business, and
    // awaiting one here would hang every edit behind it.
    await _delivered;
    await Future<void>.delayed(Duration.zero);
    if (_runningIds.isEmpty) await alarmPort.doneFiring();
  }

  /// A watch's stream delivers; the fire's work runs from here, chained so a
  /// settle below has one future everything outstanding hangs off. The chain
  /// never carries an error, since a standing errored link would skip every
  /// fire chained after it for the life of the generation.
  void _onFire(TriggerFire fire) {
    _delivered = _delivered.then((_) async {
      try {
        await _fire(fire);
      } catch (e, st) {
        logFailure("triggers", "fire of ${fire.triggerId} failed", e);
        if (kDebugMode) debugPrintStack(stackTrace: st, maxFrames: 12);
      }
    });
  }

  /// The system nudged: the ids the alarm stashed are the fires it noticed,
  /// and each is held to the same gate the watch answers — enabled and still
  /// to come — an alarm already delivered before the trigger was switched off
  /// being a message about a fire no longer armed. The reason is the kind's,
  /// so the same fire says the same thing whichever watcher won the race.
  Future<void> onNudged() async {
    final ids = await alarmPort.takeFired();
    if (ids.isEmpty) return;
    for (final id in ids) {
      final trigger = list.triggers.where((t) => t.id == id).firstOrNull;
      if (trigger == null || !_due(trigger, clock.now())) continue;
      final reason =
          _kindOf(trigger)?.reasonOf(trigger) ?? "the clock reached its time";
      await _fire(TriggerFire(trigger.id, reason));
    }
    // The receiver held the process for these; releasing now, while one is
    // still running, would stop the service before the turn's own hold has
    // registered.
    if (_runningIds.isEmpty) await alarmPort.doneFiring();
  }

  /// Whether a trigger is still armed against a moment that has arrived — the
  /// one gate between a watcher's say-so and a run, keeping a duplicate nudge
  /// from running a turn twice.
  bool _due(Trigger trigger, DateTime now) =>
      trigger.enabled &&
      trigger.nextFireAt != null &&
      !now.isBefore(trigger.nextFireAt!);

  /// One fire of one trigger, whatever kind said it was due: the only place
  /// that runs a turn and answers for one — the notification, the stamp, and
  /// the disarm of a trigger whose target has gone all land here.
  Future<void> _fire(TriggerFire fire) async {
    final trigger = list.triggers
        .where((t) => t.id == fire.triggerId)
        .firstOrNull;
    if (trigger == null) return;
    // Claimed before the first await, not after: asking the platform is a
    // round trip, and two watchers either side of it would both start a turn.
    if (!_runningIds.add(trigger.id)) return;
    final kind = _kindOf(trigger);
    try {
      // A fire the platform will not hold is handed back to its alarm rather
      // than run.
      if (kind != null && await kind.defer(trigger)) return;
      kind?.ran(trigger);
      final result = await runner.run(trigger, fire.reason, await projects());
      if (result.targetGone) {
        // The chat a trigger pointed at has been deleted: the trigger is
        // disarmed here rather than left armed against a chat that no longer
        // exists, or re-pointed at another. The stamp here is the disarm
        // landing, from the copy this fire decided on, so nothing re-arms what
        // it just switched off.
        await list.replace(
          trigger.copyWith(enabled: false, clearNextFireAt: true),
        );
        return;
      }
      final now = clock.now();
      // How late the fire was is said once, from the one nextFireAt the fire
      // was due at, so no watcher's race decides the wording.
      final late = now.difference(trigger.nextFireAt ?? now) > ClockKind.late;
      final tr = this.tr();
      await alarmPort.notify(
        title: nameOf(trigger),
        body: switch (result.outcome) {
          TurnOutcome.done when result.snippet.isNotEmpty =>
            late
                ? tr.model.ranLateSnippet(snippet: result.snippet)
                : result.snippet,
          TurnOutcome.done =>
            late ? tr.model.ranLateFinished : tr.model.finished,
          TurnOutcome.error =>
            late ? tr.model.ranLateTheTaskFailed : tr.model.theTaskFailed,
          TurnOutcome.stepLimit => tr.model.theTaskRanOutOfSteps,
          TurnOutcome.aborted => tr.model.theTaskWasStopped,
        },
        chatId: result.chatId,
      );
      final next = kind?.nextFire(trigger, now);
      // The stamp is the runner's, going in before the turn ran, so this is
      // a delta on the list's current record, not the fire's stale copy.
      final current =
          list.triggers.where((t) => t.id == trigger.id).firstOrNull ?? trigger;
      final fired = current.copyWith(clearNextFireAt: true);
      await list.replace(
        next == null ? fired : fired.copyWith(nextFireAt: next),
      );
    } finally {
      _runningIds.remove(trigger.id);
    }
  }
}

/// The chat-scoped face the agent's turn is handed: one chat's registry over
/// the whole list, the tools asking and answering in this chat's vocabulary
/// while the list stays one. The project comes with the chat, and a stored
/// member later deleted is not re-checked, degrading at fire time to the
/// room's own prose rule.
class ChatTriggerRegistry implements TriggerRegistry {
  ChatTriggerRegistry(this._owner, this.chatId, this.project);

  final TriggerRegistryOwner _owner;
  final String chatId;
  final String? project;

  @override
  Future<Trigger> register({
    required TriggerSource source,
    required String prompt,
    String? name,
    String? member,
  }) async {
    final library = _owner.libraryFor(project);
    if (member != null && library?.find(CompletionKind.agent, member) == null) {
      throw ArgumentError.value(
        member,
        "member",
        "no agent named $member in this project",
      );
    }
    return _owner.registerFor(
      chatId,
      source: source,
      prompt: prompt,
      name: name,
      member: member,
    );
  }

  @override
  Future<List<Trigger>> own() async => [
    for (final t in await _owner.triggers())
      if (t.byAgent && t.chatId == chatId) t,
  ];

  @override
  Future<void> remove(String id) => _owner.remove(id);
}

/// What a [ChatTriggerRegistry] acts through — the provider's notifier, or a
/// test's stand-in; async throughout, the list being where one turn's
/// registration meets another's fire.
abstract interface class TriggerRegistryOwner {
  Future<List<Trigger>> triggers();
  Future<Trigger> registerFor(
    String chatId, {
    required TriggerSource source,
    required String prompt,
    String? name,
    String? member,
  });

  /// The named project's libraries, which a registration's member is checked
  /// against; null is the default project.
  PromptLibrary? libraryFor(String? project);
  Future<void> remove(String id);
}

/// What the backend holds: a registry per chat, built where the turn asks for
/// one.
typedef TriggerRegistryFactory =
    TriggerRegistry Function(String chatId, String? project);
