import "dart:math" as math;

import "package:flutter/foundation.dart" show listEquals;
import "package:flutter/material.dart";
import "package:flutter/rendering.dart" show RenderAbstractViewport;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:super_sliver_list/super_sliver_list.dart";

import "../../../transcript/host.dart";
import "../../../transcript/transcript.dart";
import "../../../model/models.dart";
import "../../../model/room/room_state.dart";
import "../../translation.dart";
import "../../widgets/edge_drawer.dart";
import "../../widgets/scrolling.dart";
import "../activity/card.dart" show ActivitySource, liveMessageOf;
import "chapter_rail.dart";
import "find_highlight.dart" show RenderFindHighlight;
import "transcript_row.dart";

/// The conversation and whatever answers it, centred and held to
/// [readableWidth] — a phone gets the whole screen, a monitor gets a line it can
/// read back to the start of. The composer goes inside that width rather than
/// under it, or the conversation sits over a field twice its own width.
/// [banner] is a full-width row above it, under the title bar, and stays while
/// the conversation scrolls.
///
/// [side] goes in the margin to the right of the column, [sideWidth] wide, and
/// only where the margin has that much room: it is laid over the margin so the
/// column stays centred. Where it has less, [narrowSide] is laid over the
/// column instead.
///
/// [bottom] takes at most all but [minConversationShare] of the height, the
/// conversation keeping the rest however tall what stands above the composer
/// grows.
class ReadableColumn extends StatelessWidget {
  const ReadableColumn({
    super.key,
    required this.child,
    required this.bottom,
    this.banner,
    this.side,
    this.sideWidth = 0,
    this.narrowSide,
  });

  final Widget child;
  final Widget bottom;
  final Widget? banner;
  final Widget? side;
  final double sideWidth;
  final Widget? narrowSide;

  /// Between the column's edge and [side].
  static const _sideGap = 16.0;

  /// The share of the height the conversation keeps for itself.
  static const minConversationShare = 0.25;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ?banner,
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final column = Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: readableWidth),
                child: Column(
                  children: [
                    Expanded(child: child),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            constraints.maxHeight * (1 - minConversationShare),
                      ),
                      child: bottom,
                    ),
                  ],
                ),
              ),
            );
            final margin = (constraints.maxWidth - readableWidth) / 2;
            final fits = side != null && margin >= sideWidth + _sideGap * 2;
            // The column is in the stack whether or not the rail is beside
            // it: a window resized across the width the rail needs would
            // otherwise build the conversation anew, its scroll back at the
            // top.
            return Stack(
              children: [
                Positioned.fill(child: column),
                if (fits)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: constraints.maxWidth - margin + _sideGap,
                    width: sideWidth,
                    child: side!,
                  )
                else if (narrowSide case final narrow?)
                  Positioned.fill(child: narrow),
              ],
            );
          },
        ),
      ),
    ],
  );
}

/// The conversation as the chapter rail reads it: its prompts, and every row by
/// message id — null where a row is not a message.
class _Outline {
  const _Outline(this.chapters, this.rows);

  _Outline.of(Chat chat)
    : chapters = chaptersOf(chat),
      rows = [
        for (final row in Transcript.of("", chat).rows)
          row is MessageRow ? row.message.id : null,
      ];

  static const empty = _Outline([], []);

  final List<Chapter> chapters;
  final List<String?> rows;

  // Compared so that a streamed delta, which changes neither, redraws nothing.
  @override
  bool operator ==(Object other) =>
      other is _Outline &&
      listEquals(other.chapters, chapters) &&
      listEquals(other.rows, rows);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(chapters), Object.hashAll(rows));
}

/// Measure every row of a conversation up front, a frame's budget at a time, so
/// the scrollbar is sized by real extents rather than estimates; past a few
/// hundred rows one row's error no longer moves the thumb.
class _MeasureAll extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) =>
      context.numberOfItems <= 400;
}

final _measureAll = _MeasureAll();

/// Where a glide is heading: the scroll offset to stop at, and what the aim
/// rests on.
typedef _Goal = ({double at, _Aim on});

/// A glide's clock: its value is the seconds the move has run, so a leg can
/// be given the time its own distance wants and a leg taking over mid-move
/// adds its time to the same run.
class _GlideClock extends Simulation {
  @override
  double x(double time) => time;

  @override
  double dx(double time) => 1;

  @override
  bool isDone(double time) => false;
}

/// What a glide's aim rests on. A find goes for a reply's row first and for
/// the occurrence in it once the row is built, and the glide changes course
/// when the aim comes to rest on something else.
enum _Aim { row, steer, find, end }

/// A find match's picked occurrence as it is drawn: its rect and the viewport
/// it is in, in global coordinates, as they were when read.
class _Occurrence {
  const _Occurrence(this.rect, this.top, this.height);

  final Rect rect;

  /// The top and height of the viewport, in global coordinates.
  final double top;
  final double height;

  /// The scroll offset that reads it: about a third of the way down the
  /// view, so the lines around it show as well.
  double readingOffset(ScrollPosition position) =>
      (position.pixels + rect.top - (top + height / 3)).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );

  /// Whether it already reads where it is: not cut off by an edge, and not
  /// so low that what follows it is off screen.
  bool get readable =>
      rect.top >= top + 8 &&
      rect.bottom <= top + height - 8 &&
      rect.top <= top + height * 0.66;
}

/// A conversation as it is read: its rows in a list that opens at the latest and
/// follows a turn while the reader is there, the chapter rail beside it or, where
/// that has no room, in a drawer at the right edge, and the way back to the end
/// once the reader has left it. Fed by the host's view of the chat
/// (`TranscriptHost.view`).
///
/// A message's row is the host's to draw ([message]), given the key for a steer
/// read into it ([steerKey]) which the rail finds it by.
class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({
    super.key,
    required this.chatId,
    required this.message,
    required this.bottom,
    this.whenEmpty = const SizedBox.shrink(),
    this.banner,
    this.railDrawer,
  });

  final String chatId;
  final Widget Function(MessageRow row, GlobalKey Function(String id) steerKey)
  message;

  /// Under the conversation: whatever answers the turn.
  final Widget bottom;

  /// In place of the list while the chat has nothing said in it.
  final Widget whenEmpty;

  /// Above the conversation, full width; see [ReadableColumn.banner].
  final Widget? banner;

  /// Opens the chapter rail where it is in a drawer.
  final EdgeDrawerController? railDrawer;

  @override
  ConsumerState<ConversationView> createState() => ConversationViewState();
}

class ConversationViewState extends ConsumerState<ConversationView>
    with SingleTickerProviderStateMixin {
  /// How far off the end still counts as reading the latest: inside it a turn
  /// keeps the view pinned, outside it the jump button appears.
  static const _slack = 200.0;

  /// How far down a row may start and still count as being read: a row just
  /// under the top edge is the one at the top of the view.
  static const _topSlack = 24.0;

  late final ScrollController _scroll = ScrollController();
  late final ScrollFollow _follow = ScrollFollow(_scroll);

  /// What the list knows of rows it has not built: an extent for each, the
  /// measured one once it has been laid out. A plain `ListView` guesses from what
  /// is on screen, so its extent shifted on every row scrolled in and a jump to
  /// an unbuilt row landed on a guess.
  final ListController _list = ListController();

  /// The one move the page makes on its own: to a chapter, or to the latest.
  /// One clock, so a second press takes over from the first rather than both
  /// pulling at the view. Its value is the seconds the move has run.
  late final AnimationController _glide = AnimationController.unbounded(
    vsync: this,
  )..addListener(_glideTick);
  double _glideFrom = 0;
  double _glideAt = 0;

  /// The clock value the leg now running began at and how long it takes: a
  /// leg that takes over mid-move is given the time its own distance wants,
  /// so the rest of the way is not snapped through in the frames that are
  /// left of the first leg's.
  double _glideLegStart = 0;
  double _glideLegSpan = 0;

  /// The clock value at the last tick.
  double _glideLast = 0;
  _Goal Function()? _glideGoal;
  _Aim? _glideOn;
  VoidCallback? _glideLanded;

  /// Counts the moves taken over, so a step waiting for the frame to lay out
  /// drops what it was going to do once the reader has gone elsewhere.
  int _moves = 0;

  /// A notifier rather than a field: only the jump button reads it, and a
  /// `setState` mid-drag would rebuild every visible bubble to swap it.
  final ValueNotifier<bool> _atBottom = ValueNotifier(true);

  /// The conversation as the chapter rail reads it, fed from the chat's view
  /// state rather than from this page's build: once as it was loaded, then on
  /// every change to it. See [_feedOutline].
  final ValueNotifier<_Outline> _outline = ValueNotifier(_Outline.empty);
  ProviderSubscription<ChatViewState>? _outlineFeed;

  /// The key on each prompt's row: what the rail reads where it is and
  /// scrolls to. Made as the list builds a prompt's row.
  final Map<String, GlobalKey> _chapterKeys = {};

  List<Chapter> get _chapters => _outline.value.chapters;

  /// The chapter being read — the last prompt at or above the top of the view.
  /// A notifier so scrolling redraws the rail and nothing else.
  final ValueNotifier<int?> _chapter = ValueNotifier(null);

  /// The chat the view has already been dropped to the bottom of.
  String? _opened;

  /// Keep to the end from here, as a message just sent wants to.
  void follow() => _follow.attach();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_readPosition);
    _feedOutline();
  }

  @override
  void didUpdateWidget(ConversationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId != widget.chatId) {
      _chapterKeys.clear();
      _chapter.value = null;
    }
    if (oldWidget.chatId != widget.chatId) _feedOutline();
  }

  ProviderListenable<ChatViewState> get _source =>
      ref.read(transcriptHostProvider).view(widget.chatId);

  /// Feed [_outline] from the chat's view, keep to the end of a turn
  /// being followed, and land at the end the first time the chat is there.
  void _feedOutline() {
    _outlineFeed?.close();
    _outline.value = _Outline.empty;
    _outlineFeed = ref.listenManual(_source, (_, view) {
      final chat = view.drawn;
      if (chat == null) return;
      _follow.jumpIfFollowing();
      if (_opened != widget.chatId) {
        _opened = widget.chatId;
        _settleAtBottom();
      }
      final next = _Outline.of(chat);
      if (next == _outline.value) return;
      _outline.value = next;
      // A chapter added or a thread switched moves which one the view is
      // in, with no scroll to say so.
      _afterLayout((_) {});
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _outlineFeed?.close();
    _outline.dispose();
    _scroll.removeListener(_readPosition);
    _glide.dispose();
    _list.dispose();
    _scroll.dispose();
    _atBottom.dispose();
    _chapter.dispose();
    super.dispose();
  }

  void _readPosition() {
    if (!_scroll.hasClients) return;
    _atBottom.value = _scroll.position.nearBottom(_slack);
    // After the frame, not now: a jump reports here before the list has laid
    // out the rows it moved to, and the rows it reads are the ones it left.
    if (_chapterQueued) return;
    _chapterQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chapterQueued = false;
      if (mounted && _scroll.hasClients) _readChapter();
    });
  }

  bool _chapterQueued = false;

  /// Which chapter the view is in, from the prompts the list has built. One
  /// built below the top means the one before it is the one being read, built
  /// or not; none built at all — a reply taller than the window — leaves the
  /// answer where it was.
  void _readChapter() {
    // At the end the last prompt can be too near the bottom ever to reach the
    // top, and it is the one being read.
    if (_chapters.isNotEmpty && _scroll.position.nearBottom(0)) {
      _chapter.value = _chapters.length - 1;
      return;
    }
    final top = _scroll.offset + _topSlack;
    int? at;
    for (final (i, chapter) in _chapters.indexed) {
      final offset = _revealOffset(chapter.id);
      if (offset == null) continue;
      if (offset <= top) {
        at = i;
      } else {
        at ??= i == 0 ? 0 : i - 1;
        break;
      }
    }
    if (at != null) _chapter.value = at;
  }

  /// The scroll offset that puts [id]'s row at the top of the view, where the
  /// list has built it.
  double? _revealOffset(String id) {
    final box = _chapterKeys[id]?.currentContext?.findRenderObject();
    if (box == null || !box.attached) return null;
    return RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
  }

  /// Bring chapter [i] to the top.
  ///
  /// A scrub along the rail jumps rather than glides: it is one move of many,
  /// and a glide per tick would trail behind the pointer.
  void _goToChapter(int i, {bool scrubbing = false}) {
    if (i >= _chapters.length) return;
    final chapter = _chapters[i];
    // A steer is inside its reply's row, not a row of its own.
    revealMessage(
      chapter.row,
      within: chapter.id == chapter.row ? null : chapter.id,
      immediate: scrubbing,
    );
  }

  /// The message id of the row at the top of the view: the last row whose
  /// start is above the top of the viewport. Null while the list has no
  /// clients.
  String? get topMessageId {
    if (!_scroll.hasClients || !_list.isAttached) return null;
    final rows = _outline.value.rows;
    final top = _scroll.offset + _topSlack;
    var offset = MediaQuery.paddingOf(context).top;
    String? at;
    for (var i = 0; i < rows.length; i++) {
      if (offset > top) break;
      if (rows[i] case final id?) at = id;
      offset += _list.extentForIndex(i).$1;
    }
    return at;
  }

  /// The occurrence [highlight] picked out, while the row holding it is built
  /// and laid out.
  _Occurrence? _occurrenceOf(GlobalKey? highlight) {
    final render = highlight?.currentContext?.findRenderObject();
    if (render is! RenderFindHighlight || !render.attached) return null;
    final rect = render.activeRect;
    if (rect == null) return null;
    if (RenderAbstractViewport.maybeOf(render) case final RenderBox box
        when box.hasSize) {
      return _Occurrence(
        rect,
        box.localToGlobal(Offset.zero).dy,
        box.size.height,
      );
    }
    return null;
  }

  /// Bring [messageId]'s row to the top of the view, and the steer [within]
  /// inside it where one is named. A find's [highlight] is gone to straight:
  /// its occurrence about a third of the way down the view, and the view left
  /// where it is when the occurrence already reads. The view stops following
  /// the end, so a turn streaming behind the reader does not pull it back.
  /// [immediate] jumps rather than glides, for a move already in flight.
  void revealMessage(
    String messageId, {
    String? within,
    bool immediate = false,
    GlobalKey? highlight,
  }) {
    if (!_scroll.hasClients || !_list.isAttached) return;
    final row = _outline.value.rows.indexOf(messageId);
    if (row < 0 || row >= _list.numberOfItems) return;
    _follow.detach();
    // A steer is inside its reply's row, and a find's occurrence is inside a
    // row as well: the row gets either built, and until then the move heads
    // for the steer's bubble or for the row's top.
    _Goal goal() {
      if (_occurrenceOf(highlight) case final hit?) {
        return (at: hit.readingOffset(_scroll.position), on: _Aim.find);
      }
      if (within case final id?) {
        final at = _revealOffset(id);
        if (at != null) return (at: at, on: _Aim.steer);
      }
      return (at: _offsetOf(row), on: _Aim.row);
    }

    void land(ScrollPosition position) {
      final move = _moves;
      final aim = goal();
      // The occurrence was measured on the way and the move stopped on it;
      // only words that moved under it need bringing back.
      if (aim.on == _Aim.find) {
        _afterLayout((_) {
          if (move == _moves) _bringOccurrenceIntoView(highlight);
        });
        return;
      }
      // A built steer, which a glide's arrival always has, is gone to
      // straight: by way of its row, the reply's top showed for a frame.
      if (aim.on == _Aim.steer) {
        _jumpTo(position, aim.at);
        _afterLayout((_) {
          if (move == _moves) _bringOccurrenceIntoView(highlight);
        });
        return;
      }
      _list.jumpToItem(index: row, scrollController: _scroll, alignment: 0);
      // The steer and the occurrence are read off a layout that has not
      // happened yet, so the occurrence waits a frame beyond the jump.
      _afterLayout((position) {
        if (move != _moves) return;
        final after = goal();
        if (after.on == _Aim.steer) _jumpTo(position, after.at);
        _afterLayout((_) {
          if (move == _moves) _bringOccurrenceIntoView(highlight);
        });
      });
    }

    if (immediate) {
      _stopGlide();
      land(_scroll.position);
      return;
    }
    if (highlight == null) {
      _glideTo(goal, landed: () => _afterLayout(land));
      return;
    }
    // The occurrence is measured off the frame that draws the query, so the
    // first aim waits for it. The words may already read where they are, and
    // moving off to the top of the reply first is the one thing not to do.
    _stopGlide();
    final move = _moves;
    _afterLayout((_) {
      if (move != _moves) return;
      if (_occurrenceOf(highlight)?.readable ?? false) return;
      _glideTo(goal, landed: () => _afterLayout(land));
    });
  }

  /// Scrolls [highlight]'s picked occurrence into view without moving the row
  /// it is in — a step within a message already on screen. The reader asked
  /// for the occurrence, so the turn stops pulling the view to its end.
  void revealHighlight(GlobalKey highlight) {
    _follow.detach();
    _stopGlide();
    final move = _moves;
    _afterLayout((_) {
      if (move != _moves) return;
      _bringOccurrenceIntoView(highlight);
    });
  }

  /// Puts the occurrence [highlight] picked out about a third of the way down
  /// the view, where it is off screen or too low to read. A row still
  /// building its bubble has no rect yet, so it waits a frame or two.
  void _bringOccurrenceIntoView(GlobalKey? highlight, {int tries = 3}) {
    if (highlight == null || !_scroll.hasClients) return;
    final move = _moves;
    void retry() {
      if (tries <= 0) return;
      _afterLayout((_) {
        if (move == _moves) {
          _bringOccurrenceIntoView(highlight, tries: tries - 1);
        }
      });
    }

    final hit = _occurrenceOf(highlight);
    if (hit == null) return retry();
    if (hit.readable) return;
    final position = _scroll.position;
    final to = hit.readingOffset(position);
    if ((to - position.pixels).abs() < 1) return;
    // Read afresh on the way: words still arriving move the occurrence.
    _glideTo(() {
      final again = _occurrenceOf(highlight);
      return (at: again?.readingOffset(_scroll.position) ?? to, on: _Aim.find);
    });
  }

  /// Where row [index] starts: the extents above it, measured or estimated.
  /// Read again on every tick of a glide, since the rows it passes are laid
  /// out on the way and the estimate gets better as it goes.
  double _offsetOf(int index) {
    var offset = MediaQuery.paddingOf(context).top;
    for (var i = 0; i < index; i++) {
      offset += _list.extentForIndex(i).$1;
    }
    return offset;
  }

  /// Glide from where the view is to [goal]. Longer trips take a little
  /// longer, never past half a second; the direction is known from the start,
  /// so the view never runs the wrong way first.
  ///
  /// [goal] is read again on every tick: the rows a glide passes are laid out
  /// on the way, so a row's offset improves as it goes, and a find's
  /// occurrence can only be measured once the list has built the row holding
  /// it.
  void _glideTo(_Goal Function() goal, {VoidCallback? landed}) {
    _stopGlide();
    _glideGoal = goal;
    _glideLanded = landed;
    final aim = goal();
    final position = _scroll.position;
    _glideFrom = _glideAt = position.pixels;
    _glideOn = aim.on;
    _glideLegStart = _glideLast = 0;
    _glideLegSpan = _spanFor(aim.at - _glideFrom, position.viewportDimension);
    _glide.animateWith(_GlideClock());
  }

  /// How long a leg over [distance] pixels takes: a little longer for a longer
  /// trip, never past half a second.
  double _spanFor(double distance, double viewport) {
    final screens = distance.abs() / math.max(viewport, 1);
    return (220 + 90 * math.min(screens, 3)) / 1000;
  }

  void _glideTick() {
    final goal = _glideGoal;
    if (goal == null || !_scroll.hasClients) {
      _stopGlide();
      return;
    }
    final position = _scroll.position;
    final now = _glide.value;
    // A row laid out at a height other than the one measured for it moves the
    // view by the difference; carried, or the next tick puts the view back.
    _glideFrom += position.pixels - _glideAt;
    final aim = goal();
    if (aim.on != _glideOn) {
      // A find's row becoming its occurrence, a steer's bubble coming to be:
      // the move goes on from where it is, over a leg of its own, rather
      // than stop at the row's top or snap the rest of the way at once.
      _glideOn = aim.on;
      _glideFrom = position.pixels;
      _glideLegStart = _glideLast;
      _glideLegSpan = _spanFor(aim.at - _glideFrom, position.viewportDimension);
    }
    final to = aim.at.clamp(position.minScrollExtent, position.maxScrollExtent);
    final t = _glideLegSpan <= 0
        ? 1.0
        : ((now - _glideLegStart) / _glideLegSpan).clamp(0.0, 1.0);
    // A leg that takes over mid-move starts at speed: the view is already
    // going that way, and easing in again would read as a stop.
    final curve = _glideLegStart == 0
        ? Curves.easeInOutCubic
        : Curves.easeOutCubic;
    _scroll.jumpTo(_glideFrom + (to - _glideFrom) * curve.transform(t));
    _glideAt = position.pixels;
    _glideLast = now;
    if (t >= 1) {
      final landed = _glideLanded;
      _stopGlide();
      landed?.call();
    }
  }

  /// Jumps to [at], held within the list's extent.
  void _jumpTo(ScrollPosition position, double at) => position.jumpTo(
    at.clamp(position.minScrollExtent, position.maxScrollExtent),
  );

  /// A hand on the list takes over from a glide in progress, and anything
  /// waiting for the frame to lay out drops what it was going to do.
  void _stopGlide() {
    _moves++;
    _glideGoal = null;
    _glideOn = null;
    _glideLanded = null;
    _glide.stop();
  }

  /// Once the list has been laid out, which is the first moment its extent is
  /// worth reading. A frame is asked for, since one callback may wait on the
  /// next and the post-frame phase schedules nothing itself.
  void _afterLayout(void Function(ScrollPosition) act) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      act(_scroll.position);
      _readPosition();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Land at the end, and keep landing until the end stops moving: a builder
  /// lays out only what shows, and the rows it has not built are measured a
  /// frame's budget at a time after it, so the extent any one frame reports is
  /// an estimate. A hand on the list ends the settle, and so does a step the
  /// reader asked for: otherwise the settle kept jumping back to the end over
  /// a find's move and the match never came into view.
  void _settleAtBottom([int tries = 60, double? lastMax]) {
    final move = _moves;
    _afterLayout((position) {
      if (move != _moves) return;
      if (position.isScrollingNotifier.value) return;
      final max = position.maxScrollExtent;
      if (position.pixels < max) position.jumpTo(max);
      if (tries > 0 && max != lastMax) _settleAtBottom(tries - 1, max);
    });
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(_source);
    final chat = view.drawn;
    return ReadableColumn(
      banner: widget.banner,
      bottom: widget.bottom,
      side: _rail,
      sideWidth: ChapterRail.width,
      narrowSide: _railDrawer,
      child: chat == null || chat.messages.isEmpty
          ? widget.whenEmpty
          : _conversation(
              Transcript.of(
                widget.chatId,
                chat,
                compactFailure: view.compactFailure,
                running: view.isRunning,
              ),
            ),
    );
  }

  // Held, so that a streamed delta leaves them as they are.
  late final Widget _rail = _withChapters(
    (chapters) => ChapterRail(
      chapters: chapters,
      current: _chapter,
      onSelect: _goToChapter,
    ),
  );

  late final Widget _railDrawer = _withChapters(
    (chapters) => EdgeDrawer(
      controller: widget.railDrawer,
      child: ChapterRail.inDrawer(
        chapters: chapters,
        current: _chapter,
        onSelect: _goToChapter,
      ),
    ),
  );

  /// What [build] makes of the chapters, once there are any.
  Widget _withChapters(Widget Function(List<Chapter> chapters) build) =>
      ValueListenableBuilder<_Outline>(
        valueListenable: _outline,
        builder: (context, outline, _) => outline.chapters.isEmpty
            ? const SizedBox.shrink()
            : build(outline.chapters),
      );

  GlobalKey _keyOf(String id) => _chapterKeys.putIfAbsent(id, GlobalKey.new);

  Widget _conversation(Transcript transcript) => Stack(
    children: [
      Listener(
        onPointerDown: (_) => _stopGlide(),
        onPointerSignal: (_) => _stopGlide(),
        child: NotificationListener(
          onNotification: _follow.onNotification,
          child: KeyboardDismissOnScrollBack(
            child: SuperListView.builder(
              controller: _scroll,
              listController: _list,
              extentPrecalculationPolicy: _measureAll,
              itemCount: transcript.rows.length,
              itemBuilder: (context, i) => TranscriptRowView(
                transcript.rows[i],
                message: (row) {
                  final message = row.message;
                  return KeyedSubtree(
                    key: message.role == MessageRole.user
                        ? _keyOf(message.id)
                        : null,
                    child: ActivitySource(
                      live: _source.select((v) => liveMessageOf(v, message.id)),
                      child: widget.message(row, _keyOf),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
      // Only once the reader has left the end: up there a turn no longer
      // follows itself, and this is the way back.
      Positioned(
        right: 16,
        bottom: 12,
        child: ValueListenableBuilder<bool>(
          valueListenable: _atBottom,
          builder: (context, atBottom, child) =>
              atBottom ? const SizedBox.shrink() : child!,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: context.tr.view.jumpToLatest,
            onPressed: () => _glideTo(
              () => (at: _scroll.position.maxScrollExtent, on: _Aim.end),
              landed: _settleAtBottom,
            ),
            child: const Icon(Icons.arrow_downward),
          ),
        ),
      ),
    ],
  );
}
