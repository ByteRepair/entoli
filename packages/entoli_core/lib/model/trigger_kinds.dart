import "dart:async";

import "package:clock/clock.dart";

import "log.dart";
import "file_watches.dart";
import "reminder_alarms.dart";
import "trigger.dart";

/// What a kind reports to the manager: which trigger fired and the words the
/// fire says, the reason riding in the prompt the runner sends rather than a
/// side channel; how late a fire was is the manager's to say.
class TriggerFire {
  const TriggerFire(this.triggerId, this.reason);

  final String triggerId;
  final String reason;
}

/// What [TriggerKind.watch] answers: the fires, and [started], past the
/// catch-up, so whoever awaits it comes back to a settled watch rather than
/// one parked on port round trips.
class TriggerWatch {
  TriggerWatch(this.stream, {required this.started});

  final Stream<TriggerFire> stream;

  /// Past catch-up: what was already due has been reported.
  final Future<void> started;
}

/// The behaviour of one source kind, registered in [TriggerManager]'s registry
/// so nothing in the manager switches on kind; a kind never runs a turn,
/// touches the list or notifies, the manager claiming a fire, stamping the
/// trigger and handing its reason to the runner.
abstract class TriggerKind {
  /// Whether this trigger is this kind's, read off the source rather than a
  /// stored name.
  bool matches(Trigger trigger);

  /// Whether this kind has anything waiting for this trigger; false lets the
  /// manager skip building a watch it would never read.
  bool armed(Trigger trigger);

  /// What to watch, covering exactly the triggers given, [matches] and [armed]
  /// over one snapshot, under one subscription per reload; controller-backed
  /// rather than a generator so a watcher torn down on a list change stops
  /// now. A clock kind's watch carries its own catch-up of what passed while
  /// nothing was running and its own timer; a file kind's, its watchers, each
  /// debounced.
  TriggerWatch watch(List<Trigger> triggers, Clock clock);

  /// Hand a fire back rather than run it where the platform will not hold the
  /// process for the turn, answered once per fire; false on a desktop with no
  /// alarm or a file source with no clock.
  Future<bool> defer(Trigger trigger);

  /// The deferred fire ran (or was given up on); it may be handed back again
  /// next time.
  void ran(Trigger trigger);

  /// This source's next moment after [after], through its own arithmetic,
  /// which the manager stamps as [Trigger.nextFireAt]; null where the kind is
  /// never on the clock.
  DateTime? nextFire(Trigger trigger, DateTime after);

  /// Why this trigger fired — the line the runner appends to the prompt,
  /// owned by the kind that witnessed it.
  String reasonOf(Trigger trigger);
}

/// What the wall-clock kinds are, without a class each: the in-process timer
/// aimed at the nearest armed `nextFireAt`, catch-up for what passed while
/// nothing was running, the alarm diff that lets Android fire with the process
/// dead, and the defer-to-alarm dance for a fire the platform cannot hold a
/// turn under. A fire nothing can hold is re-armed for the time it was already
/// due, which [ReminderAlarms.schedule] delivers at once; the watch torn down
/// on every list change is exactly when the diff has to run.
class ClockKind extends TriggerKind {
  ClockKind(this.alarms, {required this.matchOf});

  final bool Function(Trigger) matchOf;

  final ReminderAlarms alarms;

  /// How long past its time a fire may arrive without counting as missed; an
  /// inexact alarm can be minutes late under Doze.
  static const late = Duration(minutes: 2);

  /// What is currently registered with the system, by request code; the whole
  /// arm is the record, so a renamed trigger re-arms its words.
  final Map<int, (DateTime, String?, String, String?)> _armed = {};

  /// Triggers handed back to the alarm once already; coming back still unable
  /// to hold means exact alarms are denied, and by then running merely killable
  /// beats not running.
  final Set<String> _deferred = {};

  @override
  bool matches(Trigger trigger) => matchOf(trigger);

  @override
  bool armed(Trigger trigger) => trigger.enabled && trigger.nextFireAt != null;

  @override
  DateTime? nextFire(Trigger trigger, DateTime after) =>
      trigger.source.nextAfter(after);

  @override
  void ran(Trigger trigger) => _deferred.remove(trigger.id);

  @override
  String reasonOf(Trigger trigger) => trigger.source.describe();

  @override
  TriggerWatch watch(List<Trigger> triggers, Clock clock) {
    late StreamController<TriggerFire> controller;
    Timer? timer;

    void fireDue(DateTime now) {
      // Whatever has passed fires; a repeating trigger's stamp lands only
      // once its turn has run, so the watch is rebuilt underneath this
      // timer and this one is cancelled with it.
      for (final trigger in triggers) {
        final at = trigger.nextFireAt;
        if (at != null && !at.isAfter(now)) {
          controller.add(TriggerFire(trigger.id, reasonOf(trigger)));
        }
      }
    }

    void aim() {
      timer?.cancel();
      DateTime? nearest;
      final now = clock.now();
      for (final trigger in triggers) {
        final at = trigger.nextFireAt;
        if (at != null &&
            at.isAfter(now) &&
            (nearest == null || at.isBefore(nearest))) {
          nearest = at;
        }
      }
      if (nearest == null) return;
      final wait = nearest.difference(clock.now());
      timer = Timer(wait.isNegative ? Duration.zero : wait, () {
        fireDue(clock.now());
        aim();
      });
    }

    // Catch-up and the alarm diff run once, before [started] completes; the
    // diff's unchanged codes cost nothing, so the round trips are the ones
    // the list actually changed.
    Future<void> start() async {
      await _diffAlarms(triggers);
      fireDue(clock.now());
      aim();
    }

    final done = Completer<void>();
    controller = StreamController<TriggerFire>(
      onListen: () {
        // A start that throws still settles [TriggerWatch.started].
        unawaited(
          start()
              .catchError(
                (Object e) => logFailure("trigger", "watch did not start", e),
              )
              .whenComplete(done.complete),
        );
      },
      onPause: () => timer?.cancel(),
      onResume: aim,
      onCancel: () {
        timer?.cancel();
        timer = null;
      },
    );
    return TriggerWatch(controller.stream, started: done.future);
  }

  /// Re-register every armed trigger with the system, cancelling whatever the
  /// snapshot no longer asks for; nothing to ask where the platform keeps no
  /// clock.
  Future<void> _diffAlarms(List<Trigger> triggers) async {
    if (!alarms.available || !alarms.schedules) return;
    // One arm per request code: the moment, the repeat's calendar name (null
    // for a one shot and a timer), the label and the chat. The diff is the
    // whole record, so a rename re-arms; a repeating schedule's calendar arm
    // is wall-clock anchored and coalesces what a sleep swallows, where an
    // interval arm can be missed outright and measures awake time.
    final wanted = <int, (DateTime, String?, String, String?)>{
      for (final t in triggers)
        if (t.nextFireAt != null && t.requestCode != null)
          t.requestCode!: (
            t.nextFireAt!,
            switch (t.source) {
              final ScheduleSource s when s.repeat != ScheduleRepeat.off =>
                s.repeat.name,
              _ => null,
            },
            t.label,
            t.chatId,
          ),
    };
    for (final code in _armed.keys) {
      if (!wanted.containsKey(code)) await alarms.cancel(code);
    }
    // _armed is the diff against what is registered, so an unchanged arm is
    // skipped.
    for (final entry in wanted.entries) {
      if (_armed[entry.key] != entry.value) {
        final (at, calendar, label, chatId) = entry.value;
        await alarms.schedule(
          entry.key,
          at,
          calendar: calendar,
          label: label,
          chatId: chatId,
        );
      }
    }
    _armed
      ..clear()
      ..addAll(wanted);
  }

  @override
  Future<bool> defer(Trigger trigger) async {
    if (!alarms.available || trigger.requestCode == null) return false;
    if (_deferred.contains(trigger.id)) return false;
    if (await alarms.canHoldTurn()) return false;
    _deferred.add(trigger.id);
    final at = trigger.nextFireAt;
    if (at != null) {
      await alarms.schedule(
        trigger.requestCode!,
        at,
        label: trigger.label,
        chatId: trigger.chatId,
      );
    }
    return true;
  }
}

/// The file source's kind: watchers over resolved roots, debounced; never on
/// the clock, so a fire missed while the process was not running is not
/// re-delivered. On Android a frozen process holds its inotify events until it
/// thaws; a closed app drops them.
class FileKind extends TriggerKind {
  FileKind({required this.fileWatches, this.resolve});

  /// The platform's watcher, or a test's.
  final FileWatches fileWatches;

  /// Resolves a stored path to a watchable root through the same rules the
  /// file tools read, set by whoever builds the kind since the workspaces are
  /// the builder's to say.
  final Future<String> Function(Trigger trigger, String path)? resolve;

  /// What each trigger fired last, for the cooldown; on the kind rather than
  /// the watch so a rebuild does not reset it, the burst being exactly when a
  /// rebuild lands.
  final Map<String, DateTime> _seen = {};

  @override
  bool matches(Trigger trigger) => trigger.source is FileSource;

  @override
  bool armed(Trigger trigger) {
    final source = trigger.source;
    return trigger.enabled &&
        source is FileSource &&
        source.paths.isNotEmpty &&
        resolve != null;
  }

  @override
  DateTime? nextFire(Trigger trigger, DateTime after) => null;

  @override
  Future<bool> defer(Trigger trigger) async => false;

  @override
  void ran(Trigger trigger) {}

  @override
  String reasonOf(Trigger trigger) =>
      "file ${(trigger.source as FileSource).paths.join(", ")}";

  @override
  TriggerWatch watch(List<Trigger> triggers, Clock clock) {
    late StreamController<TriggerFire> controller;
    final subscriptions = <StreamSubscription<FileWatchEvent>>[];

    Future<void> start() async {
      // One root is one watcher, however many triggers name it: a fan of
      // triggers over the same workspace is one inotify subscription.
      final byRoot = <String, List<(Trigger, FileSource)>>{};
      for (final trigger in triggers) {
        final source = trigger.source as FileSource;
        for (final path in source.paths) {
          final root = await resolve!(trigger, path);
          (byRoot[root] ??= []).add((trigger, source));
        }
      }
      for (final entry in byRoot.entries) {
        final pairs = entry.value;
        final sub = fileWatches.watch(entry.key).listen(
          (event) {
            for (final (trigger, source) in pairs) {
              final fire = _fireFor(event, trigger, source, clock);
              if (fire != null) controller.add(fire);
            }
          },
          // The next registration rebuilds what the list still asks for.
          onError: (Object e) => logFailure("trigger", "file watch failed", e),
        );
        subscriptions.add(sub);
      }
    }

    final done = Completer<void>();
    controller = StreamController<TriggerFire>(
      onListen: () {
        // A start that throws still settles [TriggerWatch.started].
        unawaited(
          start()
              .catchError(
                (Object e) => logFailure("trigger", "watch did not start", e),
              )
              .whenComplete(done.complete),
        );
      },
      onCancel: () async {
        for (final sub in subscriptions) {
          await sub.cancel();
        }
        subscriptions.clear();
      },
    );
    return TriggerWatch(controller.stream, started: done.future);
  }

  /// Whether the event is one this trigger asks for and its cooldown allows,
  /// matched by what fired ([FileEvent]) and where, paths being roots whose
  /// subtrees are in reach.
  TriggerFire? _fireFor(
    FileWatchEvent event,
    Trigger trigger,
    FileSource source,
    Clock clock,
  ) {
    if (!source.events.contains(event.kind)) return null;
    final last = _seen[trigger.id];
    final now = clock.now();
    if (last != null && now.difference(last) < source.cooldown) return null;
    _seen[trigger.id] = now;
    return TriggerFire(trigger.id, "file ${event.path} changed");
  }
}
