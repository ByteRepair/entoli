import "package:flutter/foundation.dart";
import "package:flutter/material.dart";

import "../../model/l10n/phrases.dart";
import "../../model/log.dart";
import "../translation.dart";
import "notice.dart";

/// A page's work in progress, as the two logical pixels under whatever started
/// it. A bar rather than a spinner over the page: the work here is a file being
/// read or written and there is nothing to do in the meantime.
///
/// A `ValueListenable` where the page keeps one as a notifier, so that a
/// toggle does not rebuild what is above the bar; [BusyBar.showing] where it
/// already watches a flag.
class BusyBar extends StatelessWidget {
  const BusyBar(ValueListenable<bool> this.busy, {super.key}) : running = false;

  /// Over a flag the caller already watches.
  const BusyBar.showing(this.running, {super.key}) : busy = null;

  final ValueListenable<bool>? busy;
  final bool running;

  static Widget _bar(bool running) => SizedBox(
    height: 2,
    child: running ? const LinearProgressIndicator(minHeight: 2) : null,
  );

  @override
  Widget build(BuildContext context) => switch (busy) {
    final busy? => ValueListenableBuilder(
      valueListenable: busy,
      builder: (context, running, _) => _bar(running),
    ),
    null => _bar(running),
  };
}

/// Run [work] with [busy] raised, one at a time, saying what went wrong rather
/// than throwing. The callers end at a plugin or a filesystem, where a refusal
/// is the ordinary case rather than a bug, and where the page is still on
/// screen to be told.
Future<void> whileBusy(
  BuildContext context,
  ValueNotifier<bool> busy,
  Future<void> Function() work,
) async {
  if (busy.value) return;
  busy.value = true;
  try {
    await work();
  } catch (e) {
    logFailure("ui", "a page's action failed", e);
    if (context.mounted) {
      say(context, context.tr(ViewPhrase.thatDidNotWorkError, {"error": e}));
    }
  } finally {
    if (context.mounted) busy.value = false;
  }
}

/// [work] with nothing to show it running: what [whileBusy] says on a
/// failure, for a tap whose page has no bar to raise.
Future<void> guarded(BuildContext context, Future<void> Function() work) async {
  try {
    await work();
  } catch (e) {
    logFailure("ui", "an action failed", e);
    if (context.mounted) {
      say(context, context.tr(ViewPhrase.thatDidNotWorkError, {"error": e}));
    }
  }
}
