import "dart:async";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/rendering.dart" show RenderView;
import "package:flutter/scheduler.dart";

import "../../transcript/bot_avatar/actor.dart";
import "../../model/bot_avatar/frame.dart";
import "../../model/bot_avatar/pose.dart";
import "../../model/bot_avatar/spec.dart";
import "../../model/bot_avatar/volume.dart";
import "../widgets/decorative_motion.dart";
export "../../transcript/bot_avatar/actor.dart"
    show stillGaze, thumbnailGaze, thumbnailView;

/// Where the user last pointed, anywhere in the app: one global pointer
/// route shared by every avatar that follows, held only while one does.
/// A mouse is followed wherever it goes until it leaves the window; a touch
/// is a place to glance at, counted by [touches] so each avatar can time
/// its own glance. Pointer activity also wakes an avatar that has settled.
class _PointerWatch {
  _PointerWatch._();

  static final instance = _PointerWatch._();
  final _views = <_BotAvatarViewState>{};

  /// The pointer's global position, or null where there is none to follow.
  Offset? position;

  /// [position] is a touch rather than a mouse.
  bool touch = false;
  int touches = 0;

  void add(_BotAvatarViewState view) {
    if (_views.isEmpty) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_route);
    }
    _views.add(view);
  }

  void remove(_BotAvatarViewState view) {
    if (!_views.remove(view) || _views.isNotEmpty) return;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_route);
    position = null;
    touch = false;
  }

  void _route(PointerEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      if (event is PointerRemovedEvent) {
        if (!touch) position = null;
        return;
      }
      if (event is! PointerHoverEvent &&
          event is! PointerMoveEvent &&
          event is! PointerDownEvent) {
        return;
      }
      position = event.position;
      touch = false;
    } else if (event is PointerDownEvent &&
        event.kind != PointerDeviceKind.trackpad) {
      position = event.position;
      touch = true;
      touches++;
    } else {
      return;
    }
    for (final view in _views) {
      view._touch();
    }
  }
}

/// Whether a live avatar can be seen, which decides how it waits when not.
enum _Sight {
  shown,

  /// Left out of the paint: its undrawn frame is painted, and so woken, when
  /// it is shown.
  unpainted,

  /// Painted, but outside a clip above it or the window: scrolled back, it is
  /// not repainted, so nothing would wake it.
  clipped;

  /// Written over for each ancestor: the walk runs on every tick.
  static final _transform = Matrix4.identity();

  static _Sight of(RenderObject? object) {
    if (object is! RenderBox || !object.attached || !object.hasSize) {
      return unpainted;
    }
    var rect = Offset.zero & object.size;
    RenderObject child = object;
    var parent = child.parent;
    while (parent != null && parent is! RenderView) {
      if (!parent.paintsChild(child)) return unpainted;
      parent.applyPaintTransform(child, _transform..setIdentity());
      rect = MatrixUtils.transformRect(_transform, rect);
      if (parent.describeApproximatePaintClip(child) case final clip?) {
        rect = rect.intersect(clip);
      }
      if (rect.isEmpty) return clipped;
      child = parent;
      parent = child.parent;
    }
    // The root box is the window.
    final inWindow =
        child is! RenderBox || rect.overlaps(Offset.zero & child.size);
    return inWindow ? shown : clipped;
  }
}

/// The clipped avatars, looked at after each frame for one come into view.
/// Coming into view takes a frame (a scroll, a page sliding in, a resize),
/// and a post-frame callback asks for none, so an idle app does no work.
class _ClippedWatch {
  _ClippedWatch._();

  static final instance = _ClippedWatch._();
  final _waiting = <_BotAvatarViewState>{};
  bool _armed = false;

  void add(_BotAvatarViewState view) {
    _waiting.add(view);
    _arm();
  }

  void remove(_BotAvatarViewState view) => _waiting.remove(view);

  void _arm() {
    if (_armed || _waiting.isEmpty) return;
    _armed = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _look());
  }

  void _look() {
    _armed = false;
    for (final view in [..._waiting]) {
      if (_Sight.of(view.context.findRenderObject()) != _Sight.shown) continue;
      remove(view);
      view._shown();
    }
    _arm();
  }
}

/// Holds idle avatars to about [fps] on one shared beat, so two on screen draw in
/// the same frames rather than between each other's.
class _IdlePacer {
  static const fps = 30;
  static const _beat = 1000000 ~/ fps;

  /// How long before a beat the ticker restarts: under a 60 Hz frame, so the
  /// vsync that follows is the one due.
  static const _early = 6000;
  Timer? _timer;

  /// The frame the rest began in: the ticker's clock restarts from zero
  /// after it, so the avatar's clock is owed the time between.
  Duration? _restedAt;

  /// Calls [resume] just before the next beat.
  void rest(VoidCallback resume) {
    cancel();
    _restedAt = SchedulerBinding.instance.currentFrameTimeStamp;
    final now =
        SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds;
    var wait = _beat - now % _beat - _early;
    if (wait <= 0) wait += _beat;
    _timer = Timer(Duration(microseconds: wait), () {
      _timer = null;
      resume();
    });
  }

  /// Between frames: asleep, but not for want of being drawn.
  bool get resting => _timer != null;

  /// Ends the rest unpaid: a sleep for another reason stops the clock.
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _restedAt = null;
  }

  /// The time since the rest began, once, on the first tick after it.
  Duration takeRest() {
    final from = _restedAt;
    _restedAt = null;
    if (from == null) return Duration.zero;
    return SchedulerBinding.instance.currentFrameTimeStamp - from;
  }
}

/// Whether the app is in front of the user, and one lifecycle listener told
/// to every live avatar while any is: unfocused or minimised, an avatar holds
/// its pose.
class _AppFocus {
  _AppFocus._();

  static final instance = _AppFocus._();
  final _views = <_BotAvatarViewState>{};
  AppLifecycleListener? _listener;

  static bool get inFront => switch (SchedulerBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  void add(_BotAvatarViewState view) {
    _views.add(view);
    _listener ??= AppLifecycleListener(
      onStateChange: (_) {
        for (final view in [..._views]) {
          view._focusChanged();
        }
      },
    );
  }

  void remove(_BotAvatarViewState view) {
    if (!_views.remove(view) || _views.isNotEmpty) return;
    _listener?.dispose();
    _listener = null;
  }
}

/// A Bot Avatar drawn with Flutter's canvas: a still, or a live one moving
/// in its [mood] on a ticker. The volume is built once per shape and cached
/// (see [PreparedBotAvatar]); a frame is a handful of projected polygons.
///
/// Live, it looks toward the pointer anywhere in the window and glances at
/// a touch, can be turned by a drag ([turnable]), and where [reactToTap]
/// a tap plays [BotAnimation.tapped] over its mood, timed on its own clock. It paints on a layer of its own, so a frame repaints the
/// avatar and not whatever it sits in. Under the platform's reduce-motion setting it holds a calm
/// pose, as the reference does, and does not spin.
///
/// A live avatar nobody can see does no work. A tick that finds the last
/// frame was never drawn (a row a list keeps built beyond its viewport, an
/// offstage page) stops the ticker, and the next paint, which the undrawn
/// frame leaves pending, starts it again. One painted but clipped out of
/// sight (a scroll view that paints every child, a page still sliding in)
/// stops too, and [_ClippedWatch] looks again after each frame, since nothing
/// repaints it when it comes into view. One whose app is not in front
/// (unfocused, minimised) holds its pose until the app is. An idle avatar
/// moves at about [_IdlePacer.fps]; a reaction or a drag at the display's
/// rate. Anything but a thinking mood settles to a still after [_settleAfter]
/// without pointer or touch activity; pointer movement, a touch, a mood
/// change or the app returning to the front wakes it for another hold, and a
/// new message's avatar starts live.
class BotAvatarView extends StatefulWidget {
  const BotAvatarView({
    super.key,
    required this.spec,
    this.size = 36,
    this.mood = BotMood.idle,
    this.animate = true,
    this.turnable = false,
    this.reactToTap = false,
    this.view = ViewTurn.none,
    this.gaze,
    this.semanticLabel,
  });

  /// A still in the thumbnail pose: what a list of many draws, with no
  /// ticker per entry.
  const BotAvatarView.thumbnail({
    super.key,
    required this.spec,
    this.size = 56,
    this.semanticLabel,
  }) : mood = BotMood.idle,
       animate = false,
       turnable = false,
       reactToTap = false,
       view = thumbnailView,
       gaze = thumbnailGaze;

  final BotAvatarSpec spec;
  final double size;
  final BotMood mood;

  /// Moving on a ticker, looking toward the mouse wherever it is in the
  /// window and glancing at a touch for a moment — not while thinking, its
  /// look being its own then. False is one still frame.
  final bool animate;

  /// A drag turns it; a double tap turns it back.
  final bool turnable;

  /// A tap makes it happy for a while, and now and then spin.
  final bool reactToTap;

  /// A fixed extra turn and look, for stills.
  final ViewTurn view;
  final Gaze? gaze;

  /// Null names it after the definition; empty is decorative.
  final String? semanticLabel;

  @override
  State<BotAvatarView> createState() => _BotAvatarViewState();
}

class _BotAvatarViewState extends State<BotAvatarView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);

  /// The motion, the mood's easing and a tap's reaction: the core's.
  late final _actor = BotActor(widget.spec.definition);

  /// Made by the first [_sync], with the frame it would otherwise replace.
  ValueNotifier<BotAvatarFrame>? _frameOrNull;
  ValueNotifier<BotAvatarFrame> get _frame => _frameOrNull!;

  /// The avatar's clock: the ticker's elapsed time on top of what earlier
  /// spells of it banked before they were stopped.
  Duration _now = Duration.zero;
  Duration _banked = Duration.zero;

  /// The last frame set was painted; a tick that finds it was not stops the
  /// ticker, and the next paint starts it again.
  bool _painted = true;

  final _pacer = _IdlePacer();

  /// The touch this view last saw, and until when it looks at it.
  int _seenTouch = 0;
  Duration _glanceUntil = Duration.zero;
  static const _glance = Duration(milliseconds: 2500);

  bool _watching = false;

  /// The turn a drag has given it.
  ViewTurn _turn = ViewTurn.none;
  Offset? _dragFrom;
  ViewTurn _turnFrom = ViewTurn.none;

  /// The platform's reduce-motion setting, read where it can change rather
  /// than on every tick.
  bool _reduced = false;

  /// How long an idle avatar moves after the last activity before settling.
  static const _settleAfter = Duration(seconds: 5);

  /// The avatar's clock at the last pointer, touch or mood activity.
  Duration _lastActivity = Duration.zero;

  /// It has rested to a still after [_settleAfter] without activity.
  bool _settled = false;

  /// Moving is asked for and motion is not reduced, or a reaction is playing
  /// on a still. Under reduce-motion an avatar is always a still.
  bool get _enabled => !_reduced && (widget.animate || _actor.reactingAt(_now));

  /// Actually moving now rather than settled at rest.
  bool get _moving => _enabled && !_settled;

  /// A drag or a reaction holds the display's rate and the settle hold open.
  bool get _busy => _dragFrom != null || _actor.reactingAt(_now);

  /// Idle enough to settle: thinking is activity, nothing holds it live and
  /// the hold is up.
  bool get _canSettle =>
      widget.mood != BotMood.thinking &&
      !_busy &&
      _now - _lastActivity >= _settleAfter;

  /// Something happened that keeps an idle avatar moving; a settled one
  /// wakes for it.
  void _touch() {
    if (!_enabled) return;
    _lastActivity = _now;
    final wasSettled = _settled;
    _settled = false;
    if (wasSettled) _wake();
  }

  /// A drag or a tap turned it: a still is redrawn turned, a live one keeps
  /// moving.
  void _turned() {
    _touch();
    if (!_moving) _frame.value = _still();
  }

  void _endDrag() {
    _dragFrom = null;
    _touch();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasReduced = _reduced;
    _reduced = !DecorativeMotion.of(context);
    if (wasReduced == _reduced && _frameOrNull != null) return;
    if (wasReduced != _reduced) _touch();
    _sync();
  }

  @override
  void didUpdateWidget(BotAvatarView old) {
    super.didUpdateWidget(old);
    if (!widget.turnable || !widget.animate) _dragFrom = null;
    if (old.spec.definition != widget.spec.definition) {
      _actor.definition = widget.spec.definition;
    } else if (old.mood == widget.mood &&
        old.animate == widget.animate &&
        old.view == widget.view &&
        old.gaze == widget.gaze) {
      // A parent rebuilding over the same avatar — a streamed reply, a tap
      // beside it in a grid — changes nothing it draws.
      return;
    }
    _touch();
    _sync();
  }

  @override
  void dispose() {
    _watch(false);
    _stopWaiting();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _sync() {
    final enabled = _enabled;
    final moving = enabled && !_settled;
    _watch(enabled);
    moving ? _wake() : _sleep();
    // In build: no layout to place the pointer against yet.
    final next = moving ? _render(look: false) : _still();
    final frame = _frameOrNull;
    frame == null ? _frameOrNull = ValueNotifier(next) : frame.value = next;
  }

  /// A tap's reaction: live while it plays — a still woken for it, and put
  /// back by the tick that sees it end.
  void _react() => setState(() {
    _actor.tap(_now);
    _touch();
    _sync();
  });

  /// The pointer and the app's focus, followed while enabled.
  void _watch(bool on) {
    if (on == _watching) return;
    _watching = on;
    if (on) {
      _PointerWatch.instance.add(this);
      _AppFocus.instance.add(this);
      _seenTouch = _PointerWatch.instance.touches;
    } else {
      _PointerWatch.instance.remove(this);
      _AppFocus.instance.remove(this);
    }
  }

  /// Moving again after a sleep, its last frame taken as drawn.
  void _wake() {
    _painted = true;
    _start();
  }

  void _start() {
    if (_ticker.isActive || !_moving || !_AppFocus.inFront) return;
    // Not the pacer's: its rest is paid on the first tick.
    _ClippedWatch.instance.remove(this);
    _ticker.start();
  }

  void _sleep() {
    _stopWaiting();
    if (!_ticker.isActive) return;
    _banked = _now;
    _ticker.stop();
  }

  /// Whatever a sleeping avatar waits on to start again.
  void _stopWaiting() {
    _pacer.cancel();
    _ClippedWatch.instance.remove(this);
  }

  /// Puts an idle avatar to rest as a still, after its hold.
  void _settle() {
    _settled = true;
    _sync();
  }

  void _focusChanged() {
    if (!_AppFocus.inFront) return _sleep();
    if (!_enabled) return;
    final wasSettled = _settled;
    _touch();
    if (!wasSettled) _wake();
  }

  /// Scrolled back into view.
  void _shown() {
    if (_moving) _wake();
  }

  void _onPaint() {
    if (!_moving) return;
    _painted = true;
    if (_ticker.isActive || _pacer.resting) return;
    // Asleep. Not from inside paint: the ticker starts once the frame is out.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _moving) _wake();
    });
  }

  BotAvatarFrame _still() => _actor.still(
    mood: widget.mood,
    view: ViewTurn(
      widget.view.yaw + _turn.yaw,
      widget.view.pitch + _turn.pitch,
    ),
    gaze: widget.gaze,
  );

  void _tick(Duration elapsed) {
    if (!_painted) {
      // Not drawn since the last frame: nothing on screen to move.
      _sleep();
      return;
    }
    _banked += _pacer.takeRest();
    _now = _banked + elapsed;
    if (_Sight.of(context.findRenderObject()) == _Sight.clipped) {
      _sleep();
      return _ClippedWatch.instance.add(this);
    }
    // A reaction on a still has ended: a still again.
    if (!_moving) return setState(_sync);
    if (_canSettle) return _settle();
    _painted = false;
    _frame.value = _render();
    // A reaction or a drag takes every frame the display gives.
    if (_busy) {
      _touch();
      return;
    }
    _sleep();
    _pacer.rest(() {
      if (_moving) _start();
    });
  }

  BotAvatarFrame _render({bool look = true}) => _actor.frame(
    _now,
    mood: widget.mood,
    target: look ? _target() : null,
    hold: _dragFrom != null,
    view: ViewTurn(
      widget.view.yaw + _turn.yaw,
      widget.view.pitch + _turn.pitch,
    ),
    gaze: widget.gaze,
  );

  /// Where the pointer is, as a look from this avatar's eyes, or null where
  /// there is nothing to look at: no mouse in the window, or a touch whose
  /// glance is over.
  (double, double)? _target() {
    final watch = _PointerWatch.instance;
    if (watch.touches != _seenTouch) {
      _seenTouch = watch.touches;
      _glanceUntil = _now + _glance;
    }
    final at = watch.position;
    if (at == null || (watch.touch && _now >= _glanceUntil)) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final local = box.globalToLocal(at);
    final eyes = widget.spec.definition.eyes;
    final s = box.size;
    return pointerGaze(
      (x: local.dx, y: local.dy),
      (left: 0, top: 0, width: s.width, height: s.height),
      origin: (x: eyes.x / 100, y: eyes.y / 100),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final enabled = _enabled;
    Widget child = CustomPaint(
      size: Size.square(widget.size),
      painter: BotAvatarPainter(
        frame: _frame,
        colour: Color(0xff000000 | spec.colour),
        outline: Theme.of(context).colorScheme.outline,
        onPaint: enabled ? _onPaint : null,
      ),
    );
    final label = widget.semanticLabel ?? spec.definition.name;
    child = label.isEmpty
        ? ExcludeSemantics(child: child)
        : Semantics(label: label, image: true, child: child);
    if (enabled) child = RepaintBoundary(child: child);
    if (widget.turnable && widget.animate) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) {
          _dragFrom = d.localPosition;
          _turnFrom = _turn;
          _touch();
        },
        onPanUpdate: (d) {
          final from = _dragFrom;
          if (from == null) return;
          final delta = d.localPosition - from;
          _turn = ViewTurn(
            _turnFrom.yaw + delta.dx * 0.011,
            (_turnFrom.pitch - delta.dy * 0.009).clamp(-0.9, 0.9),
          );
          _turned();
        },
        onPanEnd: (_) => _endDrag(),
        onPanCancel: _endDrag,
        onDoubleTap: () {
          _turn = ViewTurn.none;
          _turned();
        },
        child: child,
      );
    }
    // Under reduce-motion there is no reaction to play: it stays a still.
    if (widget.reactToTap && !_reduced) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _react,
        child: child,
      );
    }
    return child;
  }
}

/// Paints a [BotAvatarFrame] into its box: every cross-section in the body
/// colour, each eye in the ink, back to front. The 0..100 box fills the
/// canvas; a hop may draw a little past it, which is not clipped.
///
/// Where there is an [outline], the body's silhouette is drawn first in it,
/// grown by a hair, and the body over it: a thin edge around the whole
/// shape and none between its slices, so a white avatar on a white page
/// still has a shape. Grown in the canvas's pixels rather than stroked per
/// slice, since a slice's projection would stretch a stroke along with it.
class BotAvatarPainter extends CustomPainter {
  BotAvatarPainter({
    required this.frame,
    required this.colour,
    this.outline,
    this.onPaint,
  }) : _body = Paint()..color = colour,
       _edge = outline == null ? null : (Paint()..color = outline),
       super(repaint: frame);

  final ValueNotifier<BotAvatarFrame> frame;
  final Color colour;
  final Color? outline;
  final Paint _body;
  final Paint? _edge;
  static final _eyes = Paint()
    ..color = const Color(0xff000000 | BotAvatarSpec.ink);
  static final _arc = Paint()
    ..color = const Color(0xff000000 | BotAvatarSpec.ink)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  /// One path every happy eye is drawn into: an arc's bend moves every
  /// frame, so there is nothing to keep, and the recording copies it.
  static final _arcPath = ui.Path();

  /// Told each time a frame is drawn: a live view's proof it is on screen.
  final VoidCallback? onPaint;

  /// Each cross-section's path, built the first time it is drawn and held
  /// by its loops: a level's front and back copies share theirs, and so one
  /// path; the loops belong to a cached volume, so this lives as long as that
  /// does.
  static final _paths = Expando<ui.Path>("bot-avatar-slice");

  static ui.Path _pathOf(VolumeSlice slice) => _paths[slice.loops] ??= () {
    final path = ui.Path()
      ..fillType = slice.evenOdd ? PathFillType.evenOdd : PathFillType.nonZero;
    for (final loop in slice.loops) {
      path.addPolygon([for (final (x, y) in loop) Offset(x, y)], true);
    }
    return path;
  }();

  /// One 4×4 the affines are written into: `Canvas.transform` copies it,
  /// so a frame's hundred slices need no matrix of their own.
  static final _scratch = Float64List(16)
    ..[10] = 1
    ..[15] = 1;

  static Float64List _matrix(Affine m) => _scratch
    ..[0] = m.a
    ..[1] = m.b
    ..[4] = m.c
    ..[5] = m.d
    ..[12] = m.e
    ..[13] = m.f;

  /// How far the outline stands out from the body, in logical pixels: a
  /// hair at every size, a little less on the smallest.
  static double _edgeWidth(Size size) =>
      (size.shortestSide * 0.012).clamp(0.5, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    onPaint?.call();
    final f = frame.value;
    if (_edge case final edge?) {
      final grow = _edgeWidth(size);
      canvas.saveLayer(
        // Room for a hop past the box, which is not clipped either.
        (Offset.zero & size).inflate(size.shortestSide * 0.25),
        Paint()
          ..imageFilter = ui.ImageFilter.dilate(radiusX: grow, radiusY: grow),
      );
      _draw(canvas, size, f, edge);
      canvas.restore();
    }
    _draw(canvas, size, f, null);
  }

  /// The frame's shapes, back to front; with a [silhouette], the body alone,
  /// all of it in that paint.
  void _draw(Canvas canvas, Size size, BotAvatarFrame f, Paint? silhouette) {
    canvas
      ..save()
      ..scale(size.width / 100, size.height / 100)
      ..transform(_matrix(f.root));
    for (final shape in f.shapes) {
      if (silhouette != null && shape is! SliceShape) continue;
      canvas
        ..save()
        ..transform(_matrix(shape.matrix));
      switch (shape) {
        case SliceShape(:final slice):
          canvas.drawPath(_pathOf(slice), silhouette ?? _body);
        case EyeShapeMark(
          mark: PillMark(
            :final x,
            :final y,
            :final width,
            :final height,
            :final radius,
          ),
        ):
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, width, height),
              Radius.circular(radius),
            ),
            _eyes,
          );
        case EyeShapeMark(mark: final ArcMark arc):
          canvas.drawPath(
            _arcPath
              ..reset()
              ..moveTo(arc.x0, arc.y)
              ..quadraticBezierTo(arc.cx, arc.cy, arc.x1, arc.y),
            _arc..strokeWidth = arc.strokeWidth,
          );
      }
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(BotAvatarPainter old) =>
      old.frame != frame ||
      old.colour != colour ||
      old.outline != outline ||
      old.onPaint != onPaint;
}
