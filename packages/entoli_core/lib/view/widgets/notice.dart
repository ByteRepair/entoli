import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:flutter/material.dart";

import "../edition.dart";
import "../rich_clipboard.dart";
import "../translation.dart";

// Why a notice rather than a snack bar, and how it behaves, is "Notices" in
// this directory's AGENTS.md.

/// A button on a notice, such as Undo: pressing it runs [onPressed] and
/// closes the notice.
typedef NoticeAction = ({String label, VoidCallback onPressed});

/// A notice that stays until it is dismissed and whose message and progress
/// may change while it is on screen. Swiping it away or pressing its close
/// button ends it and runs the `onGone` [showProgressNotice] was given.
class NoticeHandle {
  NoticeHandle._(this._content);

  final ValueNotifier<_NoticeContent> _content;
  VoidCallback? _dismiss;
  VoidCallback? _onGone;
  bool _gone = false;

  /// Whether the notice is still on screen: false once the user dismissed it,
  /// the caller did, or another notice replaced it.
  bool get isActive => !_gone;

  /// Change what the notice says, how full its progress bar is and what is
  /// written beside the bar; a null [progress] leaves the bar indeterminate.
  /// [linger] is how long it stays on screen from now, or null for the
  /// persistent notice that waits for the user.
  void update({
    required String message,
    required double? progress,
    String? progressLabel,
    Duration? linger,
  }) {
    if (_gone) return;
    final current = _content.value;
    if (current.message == message &&
        current.progress == progress &&
        current.progressLabel == progressLabel &&
        current.linger == linger) {
      return;
    }
    _content.value = _NoticeContent(
      message: message,
      error: current.error,
      action: current.action,
      progress: progress,
      progressLabel: progressLabel,
      linger: linger,
      persistent: current.persistent,
    );
  }

  /// Remove the notice now, without counting as the user dismissing it.
  void dismiss() {
    if (_gone) return;
    final dismiss = _dismiss;
    _dismiss = null;
    _onGone = null;
    _gone = true;
    dismiss?.call();
  }

  void _dismissedByUser() {
    if (_gone) return;
    _gone = true;
    final onGone = _onGone;
    _onGone = null;
    _dismiss = null;
    onGone?.call();
  }
}

void notify(BuildContext context, String message, {NoticeAction? action}) =>
    _show(context, message, action: action);

/// Report [error] in a notice, which can copy it for an issue.
void say(BuildContext context, Object error) =>
    _show(context, "$error", error: true);

/// A [say] that still lands once [context] is gone, through the root overlay
/// it is under now: for a failure that can arrive after its page has closed,
/// like a mirror refusing a message.
void Function(Object error) sayLater(BuildContext context) {
  final show = _later(context, error: true);
  return (error) => show("$error");
}

/// A [notify] that still lands once [context] is gone, through the root
/// overlay it is under now: for what is said as a widget is taken away.
void Function(String message, {NoticeAction? action}) notifyLater(
  BuildContext context,
) => _later(context, error: false);

/// A notice that stays on screen, with a progress bar, until the user swipes
/// it away or presses its close button. [onGone] is called when that happens,
/// and not when the caller dismisses it through [NoticeHandle.dismiss].
NoticeHandle? showProgressNotice(
  BuildContext context, {
  required String message,
  double? progress,
  String? progressLabel,
  Duration? linger,
  VoidCallback? onGone,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || !overlay.mounted) return null;
  return _showIn(
    overlay,
    _NoticeContent(
      message: message,
      progress: progress,
      progressLabel: progressLabel,
      linger: linger,
      persistent: true,
    ),
    onGone: onGone,
  );
}

/// [_showIn] the root overlay [context] is under now, while it lasts.
void Function(String message, {NoticeAction? action}) _later(
  BuildContext context, {
  required bool error,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  return (message, {action}) {
    if (overlay != null && overlay.mounted) {
      _showIn(
        overlay,
        _NoticeContent(message: message, error: error, action: action),
      );
    }
  };
}

void _show(
  BuildContext context,
  String message, {
  bool error = false,
  NoticeAction? action,
}) => _later(context, error: error)(message, action: action);

NoticeHandle _showIn(
  OverlayState overlay,
  _NoticeContent content, {
  VoidCallback? onGone,
}) {
  // One notice at a time: replacing the last one ends it without counting as
  // the user dismissing it.
  _shown[overlay]?.dismiss();
  final notifier = ValueNotifier(content);
  final handle = NoticeHandle._(notifier);
  late final OverlayEntry entry;
  var removed = false;
  void remove() {
    if (removed) return;
    removed = true;
    if (identical(_shown[overlay], handle)) _shown[overlay] = null;
    entry.remove();
  }

  entry = OverlayEntry(
    builder: (_) => _Notice(
      content: notifier,
      onGone: () {
        remove();
        handle._dismissedByUser();
      },
    ),
  );
  handle
    .._dismiss = remove
    .._onGone = onGone;
  _shown[overlay] = handle;
  overlay.insert(entry);
  return handle;
}

// Per overlay rather than one global: each `MaterialApp` the app builds has
// its own, and removing an entry from a disposed one asserts.
final _shown = Expando<NoticeHandle>("notice");

class _NoticeContent {
  const _NoticeContent({
    required this.message,
    this.error = false,
    this.action,
    this.progress,
    this.progressLabel,
    this.linger,
    this.persistent = false,
  });

  final String message;
  final bool error;
  final NoticeAction? action;
  final double? progress;
  final String? progressLabel;
  final Duration? linger;
  final bool persistent;
}

class _Notice extends StatefulWidget {
  const _Notice({required this.content, required this.onGone});

  final ValueListenable<_NoticeContent> content;
  final VoidCallback onGone;

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..forward();
  late final _curve = CurvedAnimation(
    parent: _motion,
    curve: Curves.easeOutCubic,
  );
  late final _slide = Tween(
    begin: const Offset(0, -0.5),
    end: Offset.zero,
  ).animate(_curve);
  // Cancelled in dispose, which a test's teardown reaches: a timer left
  // pending fails the test that showed the notice.
  Timer? _timer;

  /// A pointer over it holds whatever timer it has.
  bool _hovered = false;

  bool get _leaving => !_motion.isForwardOrCompleted;

  bool get _persistent => widget.content.value.persistent;

  // An error, or a notice with a button, waits long enough to be acted on.
  Duration get _stay =>
      widget.content.value.error || widget.content.value.action != null
      ? const Duration(seconds: 8)
      : const Duration(milliseconds: 3500);

  /// How long what the notice holds stays on screen, or null for a notice
  /// that waits for the user. A persistent one is that, unless the caller
  /// gave what it says now a time to live.
  Duration? get _stayFor => _persistent ? widget.content.value.linger : _stay;

  @override
  void initState() {
    super.initState();
    // What it says changes while it is up, and a new message is a new stay.
    widget.content.addListener(_wait);
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    _timer = null;
    if (_leaving || _hovered) return;
    final stay = _stayFor;
    if (stay != null) _timer = Timer(stay, _leave);
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _timer?.cancel();
    await _motion.reverse();
    if (mounted) widget.onGone();
  }

  @override
  void dispose() {
    widget.content.removeListener(_wait);
    _timer?.cancel();
    _curve.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.content.value;
    final scheme = Theme.of(context).colorScheme;
    final (fill, ink) = content.error
        ? (scheme.errorContainer, scheme.onErrorContainer)
        : (scheme.inverseSurface, scheme.onInverseSurface);
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: FadeTransition(
            opacity: _curve,
            child: SlideTransition(
              position: _slide,
              child: Dismissible(
                key: const ValueKey("notice"),
                direction: DismissDirection.up,
                onDismissed: (_) => widget.onGone(),
                child: MouseRegion(
                  onEnter: (_) {
                    _hovered = true;
                    _timer?.cancel();
                    _timer = null;
                  },
                  onExit: (_) {
                    _hovered = false;
                    _wait();
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Semantics(
                      liveRegion: true,
                      child: Material(
                        color: fill,
                        elevation: 6,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(Corners.card),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _persistent ? null : _leave,
                          child: _body(ink),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(Color ink) => ValueListenableBuilder<_NoticeContent>(
    valueListenable: widget.content,
    builder: (context, content, _) => content.persistent
        ? _progressBody(context, content, ink)
        : _messageRow(context, content, ink),
  );

  /// What the notice says, wherever in it the words sit.
  Widget _words(_NoticeContent content, Color ink) => Text(
    content.message,
    maxLines: 6,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(color: ink),
  );

  /// A notice with nothing to show but its words and, at most, one button
  /// beside them: the pill shrinks to what it says.
  Widget _messageRow(BuildContext context, _NoticeContent content, Color ink) =>
      Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          10,
          content.error || content.action != null ? 4 : 16,
          10,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: _words(content, ink)),
            if (content.action case final action?)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: ink),
                onPressed: () {
                  action.onPressed();
                  _leave();
                },
                child: Text(action.label),
              ),
            if (content.error)
              IconButton(
                tooltip: context.tr.common.copy,
                color: ink,
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () =>
                    writeClipboard(ClipboardContent(plain: content.message)),
              ),
          ],
        ),
      );

  /// The persistent notice: its close button in the card's top right corner
  /// rather than against the end of the words, and the bar under them with
  /// what it has come to on its right.
  Widget _progressBody(
    BuildContext context,
    _NoticeContent content,
    Color ink,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 0, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: _words(content, ink),
              ),
            ),
            IconButton(
              tooltip: context.tr.common.close,
              color: ink,
              icon: const Icon(Icons.close, size: 18),
              onPressed: _leave,
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: LinearProgressIndicator(
                value: content.progress,
                minHeight: 4,
                color: ink,
                backgroundColor: ink.withValues(alpha: 0.25),
              ),
            ),
            if (content.progressLabel case final label?) ...[
              const SizedBox(width: 12),
              Text(
                label,
                style: TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}
