import "dart:async";
import "dart:math" as math;

import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/action_icon.dart";
import "package:flutter/foundation.dart" show listEquals;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../app/read_aloud.dart";
import "../../../app/read_aloud_playback.dart";
import "strip_surface.dart";

/// The bar above the composer while a message is read out: play and pause, the
/// wave that is also the scrub bar, and the speed — which a pause replaces with
/// stop.
///
/// Its width is constant and nothing in it scrolls: the wave is drawn across
/// whatever the row gives it, the part already said picked out in the accent.
class ReadAloudBar extends ConsumerWidget {
  const ReadAloudBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(readAloudPlaybackProvider);
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) => playback.shown
          ? _Reading(playback: playback)
          : const SizedBox.shrink(),
    );
  }
}

class _Reading extends StatefulWidget {
  const _Reading({required this.playback});

  final ReadAloudPlayback playback;

  @override
  State<_Reading> createState() => _ReadingState();
}

class _ReadingState extends State<_Reading> {
  static const _waveHeight = 20.0;

  /// Where a drag has got to, 0 to 1, while the finger is still down: the wave
  /// shows where reading will start from once it is let go, and the engine is
  /// asked once rather than at every move.
  double? _dragged;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final playback = widget.playback;
    return StripSurface(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      child: Row(
        children: [
          ActionIcon(
            icon: playback.paused ? Icons.play_arrow : Icons.pause,
            tooltip: playback.paused
                ? tr.view.resumeReading
                : tr.view.pauseReading,
            onPressed: () => unawaited(playback.togglePause()),
          ),
          const SizedBox(width: 8),
          Expanded(child: _scrub(context)),
          const SizedBox(width: 4),
          if (playback.paused)
            ActionIcon(
              icon: Icons.stop,
              tooltip: tr.view.stopReading,
              onPressed: () => unawaited(playback.stop()),
            )
          else
            _SpeedButton(playback: playback),
        ],
      ),
    );
  }

  Widget _scrub(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playback = widget.playback;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        double at(Offset point) =>
            width <= 0 ? 0 : (point.dx / width).clamp(0.0, 1.0);
        void hold(Offset point) => setState(() => _dragged = at(point));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (detail) =>
              unawaited(playback.seekTo(at(detail.localPosition))),
          onHorizontalDragStart: (detail) => hold(detail.localPosition),
          onHorizontalDragUpdate: (detail) => hold(detail.localPosition),
          onHorizontalDragEnd: (_) => _letGo(),
          onHorizontalDragCancel: () => setState(() => _dragged = null),
          child: SizedBox(
            height: _waveHeight,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: ReadAloudWavePainter(
                  progress: _dragged ?? playback.progress,
                  heard: playback.heard,
                  loudness: playback.loudness,
                  played: scheme.primary,
                  // `outlineVariant` is all but the strip's own wash.
                  pending: scheme.outline,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _letGo() {
    final sought = _dragged;
    setState(() => _dragged = null);
    if (sought != null) unawaited(widget.playback.seekTo(sought));
  }
}

/// The reading speed where the stop button is not: what it is now, opening the
/// three there are.
class _SpeedButton extends StatelessWidget {
  const _SpeedButton({required this.playback});

  final ReadAloudPlayback playback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tr = context.tr;
    return PopupMenuButton<ReadAloudSpeed>(
      tooltip: tr.view.readingSpeed,
      initialValue: playback.speed,
      onSelected: (speed) => unawaited(playback.setSpeed(speed)),
      itemBuilder: (context) => [
        for (final speed in ReadAloudSpeed.values)
          CheckedPopupMenuItem(
            value: speed,
            checked: speed == playback.speed,
            child: Text(speed.label.said(tr)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          playback.speed.label.said(tr),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// The wave the bar is: a row of bars across the width, each as tall as that
/// stretch of the message was loud when it was heard, the one reading is on
/// following the audio as it plays, and a low flat row where nothing has been
/// heard yet. The part already read is in the accent, the rest in the outline.
class ReadAloudWavePainter extends CustomPainter {
  ReadAloudWavePainter({
    required this.progress,
    required this.heard,
    required this.loudness,
    required this.played,
    required this.pending,
  }) : _ink = Paint()..color = played,
       _quiet = Paint()..color = pending;

  /// How far through the message reading has got, 0 to 1.
  final double progress;

  /// [ReadAloudPlayback.heard] and [ReadAloudPlayback.loudness].
  final List<double?> heard;
  final double loudness;

  /// The part already said, and the rest.
  final Color played;
  final Color pending;
  final Paint _ink;
  final Paint _quiet;

  static const _bar = 2.5;
  static const _gap = 3.0;

  /// A bar nothing has been heard for yet, and the least a heard one is, as a
  /// share of the height.
  static const _unheard = 0.2;
  static const _least = 0.12;

  /// Below this the loudest bar is not stretched to the full height, so a
  /// message heard only in its quiet opening does not look shouted.
  static const _quietest = 0.5;

  /// What bar [i] of [count] was heard at: the mean of the stretches under it.
  double? _heardAt(int i, int count) {
    final from = i * heard.length ~/ count;
    final to = math.max(from + 1, (i + 1) * heard.length ~/ count);
    var sum = 0.0;
    var found = 0;
    for (var m = from; m < to && m < heard.length; m++) {
      if (heard[m] case final height?) {
        sum += height;
        found++;
      }
    }
    return found == 0 ? null : sum / found;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final count = math.max(1, ((size.width + _gap) / (_bar + _gap)).floor());
    final step = count == 1 ? 0.0 : (size.width - _bar) / (count - 1);
    final edge = progress * size.width;
    // The bar reading is on: the last whose centre it has passed.
    final now = step == 0 ? 0 : ((edge - _bar / 2) / step).floor();
    final heights = [
      for (var i = 0; i < count; i++)
        i == now && loudness > 0 ? loudness : _heardAt(i, count),
    ];
    final loudest = heights.fold(_quietest, (a, b) => math.max(a, b ?? 0));
    final middle = size.height / 2;
    for (var i = 0; i < count; i++) {
      final x = _bar / 2 + step * i;
      final share = switch (heights[i]) {
        final height? => math.max(_least, height / loudest),
        null => _unheard,
      };
      final tall = _bar + (size.height - _bar) * share;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, middle), width: _bar, height: tall),
          const Radius.circular(_bar / 2),
        ),
        x <= edge ? _ink : _quiet,
      );
    }
  }

  @override
  bool shouldRepaint(ReadAloudWavePainter old) =>
      old.progress != progress ||
      old.loudness != loudness ||
      !listEquals(old.heard, heard) ||
      old.played != played ||
      old.pending != pending;
}
