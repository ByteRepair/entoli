import "package:entoli_core/view/widgets/paper.dart";
import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter/material.dart";

import "bar_motion.dart";

/// Whose turn it is to speak, and how loud they are: a row of bars on a disc
/// of paper. It reports and nothing more; what there is to do about it is the
/// dock's buttons.
class Voiceprint extends StatefulWidget {
  const Voiceprint({
    super.key,
    required this.size,
    required this.motion,
    required this.colour,
    this.level,
  });

  final double size;
  final BarMotion motion;
  final Color colour;

  /// See `VoiceViewState.level`.
  final ValueListenable<double>? level;

  @override
  State<Voiceprint> createState() => _VoiceprintState();
}

class _VoiceprintState extends State<Voiceprint>
    with SingleTickerProviderStateMixin {
  late final _cycle = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void didUpdateWidget(Voiceprint old) {
    super.didUpdateWidget(old);
    if (widget.motion != old.motion) _run();
  }

  void _run() {
    final period = widget.motion.period;
    period == null ? _cycle.stop() : _cycle.repeat(period: period);
  }

  @override
  void dispose() {
    _cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Paper(
    radius: widget.size / 2,
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: VoiceprintPainter(
          motion: widget.motion,
          colour: widget.colour,
          cycle: _cycle,
          level: widget.level,
        ),
      ),
    ),
  );
}

/// Draws the bars. A frame of them is a repaint alone, with nothing built or
/// laid out for it.
class VoiceprintPainter extends CustomPainter {
  VoiceprintPainter({
    required this.motion,
    required this.colour,
    required this.cycle,
    required this.level,
  }) : super(repaint: Listenable.merge([cycle, level]));

  final BarMotion motion;
  final Color colour;
  final Animation<double> cycle;
  final ValueListenable<double>? level;

  static const bars = 19;

  /// Of the disc's width: the room between two bars, how thick one is, and
  /// the tallest there is.
  static const _pitch = 0.048;
  static const _thickness = 0.024;
  static const _tallest = 0.66;

  double heightOf(int bar) =>
      motion.height(bar / (bars - 1), cycle.value, level?.value);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width * _thickness;
    final centre = size.center(Offset.zero);
    for (var bar = 0; bar < bars; bar++) {
      final x = centre.dx + (bar - (bars - 1) / 2) * size.width * _pitch;
      final half = Offset(0, heightOf(bar) * size.height * _tallest / 2);
      final middle = Offset(x, centre.dy);
      canvas.drawLine(middle - half, middle + half, paint);
    }
  }

  @override
  bool shouldRepaint(VoiceprintPainter old) =>
      motion != old.motion ||
      colour != old.colour ||
      cycle != old.cycle ||
      level != old.level;
}
