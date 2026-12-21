import "dart:async";

import "package:entoli_core/view/translation.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart" show kLongPressTimeout;
import "package:flutter/material.dart";

import "../../../app/voice_controller.dart";
import "../../../core/l10n/translation.dart";
import "../voice_look.dart";

/// The three things there are to do to a voice session: shut the microphone,
/// stop the reply being read out, and go back to typing.
///
/// One button each, because they are three different promises. One
/// target for all three would mean a different thing at each status, with
/// nothing on screen to say which.
class VoiceControls extends StatelessWidget {
  const VoiceControls({
    super.key,
    required this.state,
    required this.onPaused,
    required this.onStop,
    required this.onDone,
  });

  final VoiceViewState state;

  /// Shut the microphone (true), or open it again (false).
  final ValueChanged<bool> onPaused;

  /// Stop the reply. Dead unless there is one being read out.
  final VoidCallback onStop;

  /// Leave voice mode, which is the chat as it already was.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final speaking = state.status == VoiceStatus.speaking;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 28,
      children: [
        _TalkKey(state: state, onPaused: onPaused),
        _Key(
          icon: Icons.stop_rounded,
          label: tr.common.stop,
          tooltip: tr.chat.stopTheReply,
          // The reply's own colour, so the one button that comes alive
          // mid-turn is lit in what is doing the talking.
          accent: speaking ? voiceColour(state, Theme.of(context)) : null,
          onPressed: speaking ? onStop : null,
        ),
        _Key(
          icon: Icons.keyboard_arrow_down_rounded,
          label: tr.common.done,
          tooltip: tr.chat.backToTyping,
          onPressed: onDone,
        ),
      ],
    );
  }
}

/// Mute, which is also how to talk with the microphone otherwise shut: held,
/// it is open for as long as the finger is down; tapped, it toggles. Both
/// open it on the press, so the first word is never clipped, and only the
/// release tells them apart. See "Touch to speak".
class _TalkKey extends StatefulWidget {
  const _TalkKey({required this.state, required this.onPaused});

  final VoiceViewState state;
  final ValueChanged<bool> onPaused;

  @override
  State<_TalkKey> createState() => _TalkKeyState();
}

class _TalkKeyState extends State<_TalkKey> with TickerProviderStateMixin {
  late final _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..addStatusListener(_glowed);
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  int? _pointer;
  bool _opened = false;
  bool _held = false;
  Timer? _holding;

  /// Whether the glow is drawn, and so whether it follows the level: an idle
  /// button repaints nothing as the microphone hears.
  bool _glowing = false;

  /// A pointer's press is settled on its release, which `onPressed` would
  /// otherwise settle a second time. Cleared once the release's dispatch is
  /// over, so a key or a screen reader still toggles.
  bool _pressing = false;

  bool get _live => widget.state.isOn;

  void _down(PointerDownEvent event) {
    if (!_live || _pointer != null) return;
    _pointer = event.pointer;
    _pressing = true;
    _held = false;
    _opened = widget.state.paused;
    if (!_opened) return;
    widget.onPaused(false);
    // The platform's long press: well past a slow tap, and short of a held
    // "yes", the answer most often given this way.
    _holding = Timer(kLongPressTimeout, () => _held = true);
    setState(() => _glowing = true);
    _glow.forward();
    if (!MediaQuery.disableAnimationsOf(context)) {
      unawaited(_breath.repeat(reverse: true));
    }
  }

  void _up(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _release();
    scheduleMicrotask(() => _pressing = false);
    if (!_live) return;
    // A press on an open microphone is Mute, however long it lasted.
    if (!_opened || _held || event is PointerCancelEvent) widget.onPaused(true);
  }

  void _release() {
    _pointer = null;
    _holding?.cancel();
    _glow.reverse();
    _breath.stop();
  }

  void _glowed(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) {
      setState(() => _glowing = false);
    }
  }

  @override
  void didUpdateWidget(_TalkKey old) {
    super.didUpdateWidget(old);
    // The session went off under the finger.
    if (!_live && _pointer != null) _release();
  }

  @override
  void dispose() {
    _holding?.cancel();
    _glow.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final state = widget.state;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _Glow(
          colour: voiceColour(state, Theme.of(context)),
          glow: _glow,
          breath: _breath,
          level: _glowing ? state.level : null,
        ),
        child: Listener(
          onPointerDown: _down,
          onPointerUp: _up,
          onPointerCancel: _up,
          // A long press is talking, not asking what the button is.
          child: TooltipTheme(
            data: TooltipTheme.of(
              context,
            ).copyWith(triggerMode: TooltipTriggerMode.manual),
            child: _Key(
              icon: state.paused ? Icons.mic_off_outlined : Icons.mic_none,
              label: state.paused ? tr.chat.listen : tr.chat.mute,
              tooltip: state.paused
                  ? tr.chat.openTheMicrophone
                  : tr.chat.shutTheMicrophone,
              held: state.paused,
              onPressed: _live
                  ? () {
                      if (!_pressing) widget.onPaused(!state.paused);
                    }
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// The light around a held microphone button, swelling with the voice it
/// hears. Painted past the button's bounds, under whatever is drawn after it.
class _Glow extends CustomPainter {
  _Glow({
    required this.colour,
    required this.glow,
    required this.breath,
    required this.level,
  }) : super(repaint: Listenable.merge([glow, breath, level]));

  final Color colour;
  final Animation<double> glow;
  final Animation<double> breath;

  /// Null while no glow is drawn.
  final ValueListenable<double>? level;

  /// The button's own radius: `_Key` is 52 across, at the top of its column.
  static const _button = 26.0;

  @override
  void paint(Canvas canvas, Size size) {
    final on = glow.value;
    if (on == 0) return;
    final centre = Offset(size.width / 2, _button);
    final heard = (level?.value ?? 0).clamp(0.0, 1.0);
    final reach = _button + (8 + 14 * heard + 3 * breath.value) * on;
    canvas.drawCircle(
      centre,
      reach,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colour.withValues(alpha: 0.34 * on),
            colour.withValues(alpha: 0),
          ],
          stops: [_button / reach, 1],
        ).createShader(Rect.fromCircle(center: centre, radius: reach)),
    );
    canvas.drawCircle(
      centre,
      _button + 2 + 4 * heard * on,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = colour.withValues(alpha: 0.6 * on),
    );
  }

  @override
  bool shouldRepaint(_Glow old) =>
      old.colour != colour ||
      old.glow != glow ||
      old.breath != breath ||
      old.level != level;
}

class _Key extends StatelessWidget {
  const _Key({
    required this.icon,
    required this.label,
    required this.tooltip,
    this.accent,
    this.held = false,
    this.onPressed,
  });

  final IconData icon;
  final String label;
  final String tooltip;

  /// What to draw this one in while it has something to say. Null is the
  /// ordinary look.
  final Color? accent;

  /// Whether this is the button that is currently engaged: the muted
  /// microphone.
  final bool held;

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dead = onPressed == null;
    final colour = accent ?? scheme.onSurface;
    final button = IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(52),
        shape: const CircleBorder(),
        foregroundColor: held ? scheme.onSecondaryContainer : colour,
        backgroundColor: held
            ? scheme.secondaryContainer
            : scheme.surfaceContainerLow,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.3),
        side: BorderSide(
          color: dead
              ? scheme.outlineVariant.withValues(alpha: 0.5)
              : accent?.withValues(alpha: 0.7) ?? scheme.outlineVariant,
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        const SizedBox(height: 6),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: dead
                ? scheme.onSurface.withValues(alpha: 0.3)
                : scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
