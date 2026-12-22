import "package:flutter/material.dart";

import "floating_position.dart";

/// How long an entry's grow or shrink runs, and how long a leaving entry's
/// slot is held for the shrink before it goes — the hold and the tween are
/// the same motion, so the two must not drift apart.
const _motion = Duration(milliseconds: 180);

/// One entry of a [ChipRow]: the key is how the row tells staying from arriving
/// and leaving across builds — it should be the thing's identity, not its
/// position.
class ChipRowEntry {
  const ChipRowEntry({required this.key, required this.child});

  final Key key;
  final Widget child;
}

/// A centred row of chips that animates a change of set per entry rather than
/// swapping the row whole.
class ChipRow extends StatefulWidget {
  const ChipRow({super.key, required this.entries, this.settled = false});

  final List<ChipRowEntry> entries;

  /// Whether the entries the row is first built with are already there —
  /// snapshot at the row's own first build, so kept entries stay settled
  /// whatever a later rebuild says.
  final bool settled;

  @override
  State<ChipRow> createState() => _ChipRowState();
}

/// A class rather than a record for identity: a pending removal is matched
/// against the very instance it was scheduled for, so a revival that builds a
/// fresh instance cannot be removed by it.
class _Shown {
  _Shown(this.key, this.child, {this.settled = false}) : exiting = false;

  final Key key;
  final Widget child;

  /// Whether this entry was on the row the row was first built with —
  /// snapshot there, so a kept entry's tween stays degenerate.
  bool settled;
  bool exiting;
}

class _ChipRowState extends State<ChipRow> {
  late List<_Shown> shown;

  @override
  void initState() {
    super.initState();
    shown = [
      for (final entry in widget.entries)
        _Shown(entry.key, entry.child, settled: widget.settled),
    ];
  }

  @override
  void didUpdateWidget(ChipRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = {for (final entry in widget.entries) entry.key: entry};
    final kept = <_Shown>[];
    for (final entry in shown) {
      // Persists, or comes back mid-exit: a fresh instance either way, so a
      // removal scheduled for the old one passes it by.
      final match = next.remove(entry.key);
      if (match != null) {
        kept.add(_Shown(entry.key, match.child, settled: entry.settled));
      } else {
        if (!entry.exiting) {
          entry.exiting = true;
          _scheduleGone(entry);
        }
        kept.add(entry);
      }
    }
    shown = kept..addAll(next.values.map((e) => _Shown(e.key, e.child)));
  }

  void _scheduleGone(_Shown entry) {
    Future.delayed(_motion, () {
      if (!mounted) {
        return;
      }
      setState(() {
        shown.removeWhere((held) => identical(held, entry));
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: _motion,
      curve: Curves.easeOut,
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final entry in shown)
            FloatingPosition(
              // Under the entry's key: it is how the wrap's children match up
              // across builds.
              key: entry.key,
              child: _EnterExit(
                exiting: entry.exiting,
                settled: entry.settled,
                child: entry.child,
              ),
            ),
        ],
      ),
    );
  }
}

/// The slot's width is the tween, so the row re-flows every frame and the
/// neighbours glide rather than jump; the scale is the tween too, so painted
/// size follows slot size.
class _EnterExit extends StatelessWidget {
  const _EnterExit({
    required this.child,
    this.exiting = false,
    this.settled = false,
  });

  final Widget child;
  final bool exiting;

  /// The `begin` a first build carries: 1.0 rather than 0.0, so the tween is
  /// degenerate and `TweenAnimationBuilder` runs nothing on it. The flag rides
  /// the entry rather than the widget, so it never changes for a living entry.
  final bool settled;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder(
      tween: Tween(begin: settled ? 1.0 : 0.0, end: exiting ? 0.0 : 1.0),
      duration: _motion,
      curve: exiting ? Curves.easeIn : Curves.easeOut,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.scale(
          scale: value,
          alignment: Alignment.center,
          child: Align(
            widthFactor: value,
            alignment: Alignment.center,
            child: child,
          ),
        ),
      ),
      child: child,
    );
  }
}
