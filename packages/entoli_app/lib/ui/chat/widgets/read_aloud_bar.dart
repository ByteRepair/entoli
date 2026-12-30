import "dart:async";
import "dart:math" as math;

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/action_icon.dart";
import "package:entoli_core/view/widgets/decorative_motion.dart";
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

class _ReadingState extends State<_Reading>
    with SingleTickerProviderStateMixin {
  static const _waveHeight = 20.0;

  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  /// Where a drag has got to, 0 to 1, while the finger is still down: the wave
  /// shows where reading will start from once it is let go, and the engine is
  /// asked once rather than at every move.
  double? _dragged;

  /// Whether the wave is allowed to roll on this platform at all.
  var _mayMove = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mayMove = DecorativeMotion.of(context);
    _roll();
  }

  @override
  void didUpdateWidget(_Reading old) {
    super.didUpdateWidget(old);
    _roll();
  }

  /// The wave rolls while words are being said and lies still while they are
  /// not, and where the platform asks for no animation it never rolls at all.
  void _roll() {
    if (!_mayMove || widget.playback.paused) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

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
        double at(Offset point) => (point.dx / width).clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (detail) =>
              unawaited(playback.seekTo(at(detail.localPosition))),
          onHorizontalDragStart: (detail) =>
              setState(() => _dragged = at(detail.localPosition)),
          onHorizontalDragUpdate: (detail) =>
              setState(() => _dragged = at(detail.localPosition)),
          onHorizontalDragEnd: (_) => _letGo(),
          onHorizontalDragCancel: () => setState(() => _dragged = null),
          child: SizedBox(
            width: width,
            height: _waveHeight,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: ReadAloudWavePainter(
                  progress: _dragged ?? playback.progress,
                  phase: _wave,
                  played: scheme.primary,
                  pending: scheme.outlineVariant,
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
            child: Text(label(speed, tr)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          label(playback.speed, tr),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  static String label(ReadAloudSpeed speed, Translations tr) => switch (speed) {
    ReadAloudSpeed.slow => tr.view.speedSlow,
    ReadAloudSpeed.normal => tr.view.speedNormal,
    ReadAloudSpeed.fast => tr.view.speedFast,
  };
}

/// The wave the bar is: a row of bars across the width, the part already read
/// in the accent and the rest in the outline, rolling while words are said.
class ReadAloudWavePainter extends CustomPainter {
  ReadAloudWavePainter({
    required this.progress,
    required this.phase,
    required this.played,
    required this.pending,
  }) : super(repaint: phase);

  /// How far through the message reading has got, 0 to 1.
  final double progress;
  final Animation<double> phase;
  final Color played;
  final Color pending;

  static const _bar = 2.5;
  static const _gap = 3.0;

  /// How tall bar [i] of [count] is, 0 to 1: a fixed arch with its own ripple
  /// on it, so the wave is the same shape every time and only its roll is the
  /// reading's.
  double height(int i, int count) {
    final turn = phase.value * 2 * math.pi;
    final arch = math.sin(math.pi * (i + 0.5) / count);
    final ripple = 0.55 + 0.45 * math.sin(i * 1.7 + turn * 0.8).abs();
    return (arch * ripple).clamp(0.12, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final count = math.max(1, ((size.width + _gap) / (_bar + _gap)).floor());
    final step = count == 1 ? 0.0 : (size.width - _bar) / (count - 1);
    final edge = progress * size.width;
    final ink = Paint()..color = played;
    final quiet = Paint()..color = pending;
    for (var i = 0; i < count; i++) {
      final x = _bar / 2 + step * i;
      final tall = _bar + (size.height - _bar) * height(i, count);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x, size.height / 2),
            width: _bar,
            height: tall,
          ),
          const Radius.circular(_bar / 2),
        ),
        x <= edge ? ink : quiet,
      );
    }
  }

  @override
  bool shouldRepaint(ReadAloudWavePainter old) =>
      old.progress != progress ||
      old.played != played ||
      old.pending != pending ||
      old.phase != phase;
}
