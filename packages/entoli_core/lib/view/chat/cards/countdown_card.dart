import "dart:async";

import "package:flutter/material.dart";

import "../../../model/cards/countdown.dart";
import "../../../model/l10n/phrases.dart";
import "../../translation.dart";
import "card_frame.dart";
import "card_renderer.dart";

class CountdownRenderer extends CardRenderer<Countdown> {
  const CountdownRenderer() : super(Countdown.kindName, Countdown.from);

  @override
  Widget build(BuildContext context, Countdown data) => CountdownCard(data);
}

/// The time left on a timer, ticking down each second until it rings.
class CountdownCard extends StatefulWidget {
  const CountdownCard(this.countdown, {super.key});

  final Countdown countdown;

  @override
  State<CountdownCard> createState() => _CountdownCardState();
}

class _CountdownCardState extends State<CountdownCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(CountdownCard old) {
    super.didUpdateWidget(old);
    if (old.countdown.endsAt != widget.countdown.endsAt) _start();
  }

  void _start() {
    _tick?.cancel();
    _tick = null;
    if (_left == Duration.zero) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
      if (_left == Duration.zero) _tick?.cancel();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Duration get _left => widget.countdown.leftAt(DateTime.now());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = _left;
    final length = widget.countdown.length.inSeconds;
    final done = left == Duration.zero;
    return CardFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.countdown.label ?? context.tr(ViewPhrase.timer),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            done ? context.tr(CommonPhrase.done) : _clock(left),
            style: theme.textTheme.headlineLarge?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: length == 0 ? 1 : 1 - left.inSeconds / length,
            backgroundColor: theme.colorScheme.outlineVariant,
          ),
        ],
      ),
    );
  }

  /// "1:04:09", "4:09".
  static String _clock(Duration left) {
    String two(int n) => n.toString().padLeft(2, "0");
    final minutes = left.inMinutes % 60;
    final seconds = two(left.inSeconds % 60);
    return left.inHours > 0
        ? "${left.inHours}:${two(minutes)}:$seconds"
        : "$minutes:$seconds";
  }
}
