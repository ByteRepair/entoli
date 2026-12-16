import "dart:math" as math;

import "package:entoli_core/view/edition.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";

import "../../../app/voice_controller.dart";
import "../voice_look.dart";

/// What a voice session looks like: a disc of paper holding a row of ink
/// bars. They rise with the microphone while it listens, roll while the reply
/// is spoken, sway while a turn runs, and lie flat while the microphone is
/// shut.
///
/// It reports and nothing more: what there is to do is `VoiceControls`.
class Voiceprint extends StatelessWidget {
  const Voiceprint({super.key, required this.state, this.size = 132});

  final VoiceViewState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.symmetric(
        horizontal: size * 0.186,
        vertical: size * 0.27,
      ),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.surface,
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: Edition.of(context).shadow,
      ),
      child: VoiceBars(
        motion: VoiceprintMotion.of(state),
        level: state.level,
        colour: voiceColour(state, theme),
      ),
    );
  }
}

/// What the bars are doing, which is fewer things than the session is.
enum VoiceprintMotion {
  still(null),

  /// The microphone's level and nothing else: no ticker, so a quiet room
  /// repaints nothing.
  heard(null),
  spoken(Duration(milliseconds: 1400)),
  working(Duration(milliseconds: 2600));

  const VoiceprintMotion(this.period);

  /// One pass of what moves by itself, null where nothing does.
  final Duration? period;

  static VoiceprintMotion of(VoiceViewState state) => switch (state.status) {
    _ when state.hushed => still,
    VoiceStatus.listening => heard,
    VoiceStatus.speaking => spoken,
    VoiceStatus.thinking || VoiceStatus.starting => working,
    VoiceStatus.off || VoiceStatus.failed => still,
  };
}

/// A voice as a row of bars, filling whatever it is put in: the voiceprint's
/// disc, and the box beside the composer's microphone.
class VoiceBars extends StatefulWidget {
  const VoiceBars({
    super.key,
    required this.motion,
    required this.level,
    required this.colour,
  });

  final VoiceprintMotion motion;

  /// How loud the microphone is, 0 to 1. Null is one that is not open.
  final ValueListenable<double>? level;
  final Color colour;

  @override
  State<VoiceBars> createState() => _VoiceBarsState();
}

class _VoiceBarsState extends State<VoiceBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _cycle = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void didUpdateWidget(VoiceBars old) {
    super.didUpdateWidget(old);
    _run();
  }

  /// Only what this motion has moving: left running, a shut microphone is
  /// repainted sixty times a second to draw the same frame.
  void _run() {
    final period = widget.motion.period;
    if (period == null) {
      _cycle.stop();
    } else if (!_cycle.isAnimating || _cycle.duration != period) {
      _cycle.duration = period;
      _cycle.repeat();
    }
  }

  @override
  void dispose() {
    _cycle.dispose();
    super.dispose();
  }

  // The bars move every frame; the page around them does not.
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.infinite,
      painter: VoiceprintPainter(
        motion: widget.motion,
        cycle: _cycle,
        level: widget.level ?? const AlwaysStoppedAnimation<double>(0),
        colour: widget.colour,
      ),
    ),
  );
}

class VoiceprintPainter extends CustomPainter {
  VoiceprintPainter({
    required this.motion,
    required this.cycle,
    required this.level,
    required this.colour,
  }) : super(repaint: motion == VoiceprintMotion.heard ? level : cycle);

  final VoiceprintMotion motion;
  final Animation<double> cycle;
  final ValueListenable<double> level;
  final Color colour;

  static const bars = 15;

  /// How tall bar [i] is, 0 to 1, a flat bar being a dot.
  double height(int i) {
    // Tallest in the middle, as a spoken word is.
    final arch = math.sin(math.pi * (i + 0.5) / bars);
    final turn = 2 * math.pi * cycle.value;
    return switch (motion) {
      VoiceprintMotion.still => 0,
      // A little of every bar's own, so one loud word is not a solid block.
      VoiceprintMotion.heard =>
        level.value * arch * (0.7 + 0.3 * math.sin(i * 2.4).abs()),
      VoiceprintMotion.spoken =>
        arch * (0.35 + 0.65 * math.sin(turn * 2 - i * 0.7).abs()),
      VoiceprintMotion.working =>
        0.3 * math.pow(math.sin(turn - i * math.pi / bars).abs(), 6),
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = colour;
    final width = size.width * 0.045;
    final step = (size.width - width) / (bars - 1);
    for (var i = 0; i < bars; i++) {
      final tall = width + (size.height - width) * height(i).clamp(0.0, 1.0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(width / 2 + step * i, size.height / 2),
            width: width,
            height: tall,
          ),
          Radius.circular(width / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(VoiceprintPainter old) =>
      old.motion != motion || old.colour != colour || old.level != level;
}
