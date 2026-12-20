import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "cephalon_approval.dart";
import "cephalon_conversation.dart";
import "cephalon_desktop.dart";
import "cephalon_ears.dart";
import "cephalon_errors.dart";
import "cephalon_state.dart";
import "drive_style.dart";
import "quietly.dart";

/// One session of Cephalon over one chat, from [start] to [stop]; the
/// `CephalonSeat` makes it and ends it. It runs the driver and says what it
/// is doing; the chat is its [CephalonConversation]'s, the microphone its
/// [CephalonEars]', and the window and the keys its [CephalonDesktop]'s.
///
/// Like voice mode it **has no conversation of its own**: what the user asks,
/// what the driver says and does, and what it hands the agent are the chat's
/// own messages.
class CephalonController {
  CephalonController(
    this._ref, {
    required String? chatId,
    required ChatMeta? meta,
    required this._onChanged,
  }) : _state = CephalonViewState(chatId: chatId) {
    _conversation = CephalonConversation(
      _ref,
      chatId: chatId,
      meta: meta,
      isOn: () => isOn,
      onOpened: _refresh,
      onReport: (report) => _driver?.report(report),
      fail: fail,
    );
  }

  final Ref _ref;
  final void Function(CephalonController session) _onChanged;

  CephalonViewState _state;
  CephalonViewState get state => _state;
  bool get isOn => _ref.mounted && _state.isOn;
  bool get _closed => _closing != null;

  late final CephalonConversation _conversation;

  /// Held rather than read when needed: the app closing ends a session after
  /// the ref has gone.
  late final _desktop = CephalonDesktop(_ref.read(cephalonProvider));

  CephalonDriver? _driver;
  CephalonEars? _ears;
  StreamSubscription<CephalonEvent>? _events;

  late final _approvals = CephalonApprovalGate(
    onAsked: (request) {
      _show(CephalonStatus.approving, request: request);
      unawaited(_desktop.raise());
    },
    onAnswered: () => _move(CephalonStatus.approving, CephalonStatus.acting),
  );

  void _show(CephalonStatus status, {String? error, CephalonRequest? request}) {
    final on = status != CephalonStatus.off && status != CephalonStatus.failed;
    _state = CephalonViewState(
      status: status,
      error: error,
      chatId: _conversation.chatId,
      listening: on && (_ears?.listening ?? false),
      listenError: on
          ? _ears?.error?.said(_ref.read(translationProvider))
          : null,
      request: status == CephalonStatus.approving
          ? request ?? _state.request
          : null,
    );
    _onChanged(this);
  }

  /// The same status, over a chat or a microphone that changed.
  void _refresh() {
    if (isOn) _show(_state.status);
  }

  /// On to [to], where it is at [from].
  void _move(CephalonStatus from, CephalonStatus to) {
    if (isOn && _state.status == from) _show(to);
  }

  /// Once: a session that ended is not started again, another is opened.
  Future<void> start() async {
    _show(CephalonStatus.starting);
    final style = DriveStyle.of(_ref.read(appSettingsProvider).cephalonStyle);
    final driver = _driver = style.driver(_ref, (request) async {
      final allowed =
          request.on != null &&
          await classifierAllows(_ref, request, _conversation.request);
      return isOn && (allowed || await _approvals.ask(request));
    });
    if (driver == null) {
      return fail(Phrase((tr) => tr.chat.cephalonIsNotSetUp));
    }
    _ears = CephalonEars.of(
      driver,
      ref: _ref,
      isOn: () => isOn,
      heard: (words) => unawaited(tell(words)),
      onChanged: _refresh,
    );
    _conversation.follow();
    try {
      await _desktop.take(closed: () => _closed);
      if (_closed) return;
      await driver.open(_conversation.soFar);
      if (_closed) return;
      _events = driver.events.listen(_onEvent);
      // An approval asked while the driver opened keeps its state.
      _move(CephalonStatus.starting, CephalonStatus.watching);
    } catch (e) {
      if (_closed) return;
      logFailure("cephalon", "the session did not start", e);
      fail(cephalonFailure(e));
    }
  }

  void _onEvent(CephalonEvent event) {
    if (!isOn) return;
    switch (event) {
      case CephalonActed(:final command, :final outcome):
        _conversation.acted(command, outcome);
        if (_state.status != CephalonStatus.approving) {
          _show(CephalonStatus.acting);
        }
      case CephalonHeard(:final text):
        _conversation.heard(text);
        _move(CephalonStatus.watching, CephalonStatus.acting);
      case CephalonIdle():
        // A word said over a hand-off's work goes with what comes of it.
        if (_conversation.handedOff) return;
        unawaited(_conversation.land());
        _move(CephalonStatus.acting, CephalonStatus.watching);
      case CephalonSaid(:final text):
        _conversation.answered(text);
      case CephalonFinished(:final summary):
        _finish(summary);
      case CephalonGaveUp(:final steps):
        final tr = _ref.read(translationProvider);
        _finish(tr.chat.cephalonGaveUp(steps: steps));
      case CephalonHandedOff(:final words):
        unawaited(_conversation.handOff(words));
      case CephalonEnded(:final error):
        error == null ? unawaited(stop()) : fail(cephalonFailure(error));
    }
  }

  void _finish(String answer) {
    _conversation.answered(answer);
    unawaited(_conversation.land());
    _show(CephalonStatus.watching);
  }

  /// What the user typed or said in the bar: told to the driver, and kept
  /// in the chat with what the driver answers.
  Future<void> tell(String text) async {
    final words = text.trim();
    if (!isOn || !_state.ready || words.isEmpty) return;
    await _conversation.ask(words);
    _driver?.tell(words);
    _move(CephalonStatus.watching, CephalonStatus.acting);
    await _conversation.open();
  }

  /// The bar's answer to the approval asked.
  void answer(bool allow) => _approvals.answer(allow);

  /// Listen, or Mute.
  Future<void> toggleListening() async {
    if (isOn && _state.ready) await _ears?.toggle();
  }

  /// Leaves the bar, saying [why].
  void fail([Phrase? why]) {
    if (!isOn) return;
    final tr = _ref.read(translationProvider);
    unawaited(_shutdown());
    _show(
      CephalonStatus.failed,
      error: why?.said(tr) ?? tr.chat.cephalonStopped,
    );
  }

  /// Off at once, and done once everything held is let go: the driver, the
  /// keys and buttons, the ghost cursor, the shortcut and the bar.
  Future<void> stop() async {
    final closing = _shutdown();
    if (_state.status != CephalonStatus.off) _show(CephalonStatus.off);
    await closing;
  }

  Future<void>? _closing;
  Future<void> _shutdown() => _closing ??= _close();

  Future<void> _close() async {
    _approvals.cancel();
    final driver = _driver;
    _driver = null;
    unawaited(_events?.cancel());
    // First, so nothing more can raise the bar or be done to the desktop
    // while the rest lets go.
    await _desktop.dropShortcut();
    await quietly("stop the driver", () async {
      await driver?.stop();
      await driver?.close();
    });
    await _ears?.close();
    await _conversation.close();
    await _desktop.release();
  }
}
