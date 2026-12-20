import "dart:async";

import "package:entoli_cephalon/entoli_cephalon.dart" show Cephalon;
import "package:entoli_core/agent/conversation_prompt.dart"
    show conversationSoFar, workReport;
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../devices/chat.dart";
import "../hosted_chat.dart";
import "../session_chat.dart";
import "../voice/dictation.dart";
import "../voice/microphone.dart";
import "cephalon_approval.dart";
import "cephalon_errors.dart";
import "cephalon_shortcut.dart";
import "cephalon_transcript.dart";
import "drive_style.dart";

/// What Cephalon is doing, which the bar's status line says.
enum CephalonStatus {
  /// Not running. The state a controller is built in and returns to.
  off,

  /// Turning the window into the bar and opening the driver.
  starting,

  /// Looking at the desktop, with nothing asked of it.
  watching,

  /// Working on what the user asked.
  acting,

  /// An action waits on the user's answer.
  approving,

  /// It cannot go on; [CephalonViewState.error] says why.
  failed,
}

class CephalonViewState {
  const CephalonViewState({
    this.status = CephalonStatus.off,
    this.error,
    this.chatId,
    this.listening = false,
    this.request,
  });

  final CephalonStatus status;
  final String? error;

  /// The chat it writes into, null before the first words made one.
  final String? chatId;

  /// The microphone is open, so the bar takes no typing.
  final bool listening;

  /// What waits on the user while [status] is approving.
  final CephalonRequest? request;

  bool get isOn =>
      status != CephalonStatus.off && status != CephalonStatus.failed;

  /// The driver is open and the bar can take the user's words or microphone.
  bool get ready => isOn && status != CephalonStatus.starting;
}

/// How tall the bar is, in logical pixels.
const cephalonBarHeight = 220.0;

/// One session of Cephalon over one chat, from [start] to [stop]; the
/// `CephalonSeat` makes it and ends it. Like voice mode it **has no
/// conversation of its own**: what the user asks, what the driver says and
/// does, and what it hands the agent are the chat's own messages.
class CephalonController implements MicrophoneHolder {
  CephalonController(
    this._ref, {
    required String? chatId,
    required this._meta,
    required this._onChanged,
  }) : _state = CephalonViewState(chatId: chatId);

  final Ref _ref;
  final ChatMeta? _meta;
  final void Function(CephalonController session) _onChanged;

  CephalonViewState _state;
  CephalonViewState get state => _state;
  String? get _chatId => _state.chatId;
  bool get isOn => _ref.mounted && _state.isOn;

  /// Held rather than read when needed: the app closing ends a session after
  /// the ref has gone.
  late final Cephalon _cephalon = _ref.read(cephalonProvider);

  CephalonDriver? _driver;
  StreamSubscription<CephalonEvent>? _events;
  ProviderSubscription<ChatViewState>? _following;
  bool _inBar = false;

  /// What hears the user for a driver that does not hear by itself.
  late final Dictation _dictation = Dictation(_ref, _HeardPad(this))
    ..addListener(_dictationChanged);
  bool _dictationMade = false;

  final _transcript = CephalonTranscript();

  /// A hand-off's turn is running, and its end is told to the driver.
  bool _reporting = false;
  bool get _closed => _closing != null;

  late final CephalonApprovalGate _approvals = CephalonApprovalGate(
    onAsked: (request) {
      _show(CephalonStatus.approving, request: request);
      unawaited(_cephalon.window?.focusBar());
    },
    onAnswered: () {
      if (isOn && _state.status == CephalonStatus.approving) {
        _show(CephalonStatus.acting);
      }
    },
  );

  late final CephalonShortcut _shortcut = CephalonShortcut(
    hotkey: _cephalon.hotkey,
    window: _cephalon.window,
  );

  /// The approval being asked, which the bar answers through [answer].
  CephalonApproval get _approve => (request) {
    if (!isOn) return Future.value(false);
    return _approvals.ask(request);
  };

  void _show(
    CephalonStatus status, {
    String? error,
    String? chatId,
    bool? listening,
    CephalonRequest? request,
  }) {
    _state = CephalonViewState(
      status: status,
      error: error,
      chatId: chatId ?? _chatId,
      listening: listening ?? _state.listening,
      request: status == CephalonStatus.approving
          ? request ?? _state.request
          : null,
    );
    _onChanged(this);
  }

  /// Once: a session that ended is not started again, another is opened.
  Future<void> start() async {
    _show(CephalonStatus.starting);
    final style = DriveStyle.of(_ref.read(appSettingsProvider).cephalonStyle);
    final driver = style.driver(_ref, _approve);
    if (driver == null) {
      return fail(Phrase((tr) => tr.chat.cephalonIsNotSetUp));
    }
    _driver = driver;
    if (_chatId case final id?) _follow(id);
    try {
      if (_cephalon.window case final window?) {
        await window.enterBar(height: cephalonBarHeight);
        // Stopped meanwhile: the close has gone by without the bar.
        if (_closed) return await _quietly("leave the bar", window.leaveBar);
        _inBar = true;
      }
      await _shortcut.hold(closed: () => _closed);
      if (_closed) return;
      await driver.open(_instructions());
      if (_closed) return;
      _events = driver.events.listen(_onEvent);
      // An approval asked while the driver opened keeps its state.
      if (_state.status == CephalonStatus.starting) {
        _show(CephalonStatus.watching);
      }
    } catch (e) {
      if (_closed) return;
      logFailure("cephalon", "the session did not start", e);
      fail(cephalonFailure(e));
    }
  }

  /// The conversation so far, which the driver starts from.
  String _instructions() {
    final talk = conversationSoFar(_view?.chat?.messages ?? const <Message>[]);
    return talk.isEmpty ? "" : "The conversation so far:\n$talk";
  }

  ChatViewState? get _view => switch (_session.held) {
    final held? => _ref.read(held.view),
    null => null,
  };

  late final _session = SessionChat(
    _ref,
    meta: _meta,
    current: () => _chatId,
    isOn: () => isOn,
    fail: fail,
    adopt: (id) {
      _follow(id);
      _show(_state.status, chatId: id);
    },
  );

  void _follow(String id) {
    _following?.close();
    _following = _ref.listen<ChatViewState>(
      _ref.read(heldChatProvider(id)).view,
      _chatChanged,
    );
  }

  /// A hand-off's turn ended: the driver is told what came of it.
  void _chatChanged(ChatViewState? was, ChatViewState now) {
    if (!isOn || !_reporting || was == null) return;
    if (was.isRunning && !now.isRunning) {
      _reporting = false;
      _driver?.report(workReport(now.chat?.messages.lastOrNull));
    }
  }

  void _onEvent(CephalonEvent event) {
    if (!isOn) return;
    switch (event) {
      case CephalonActed(:final command, :final outcome):
        _transcript.acted(command, outcome);
        if (_state.status != CephalonStatus.approving) {
          _show(CephalonStatus.acting);
        }
      case CephalonHeard(:final text):
        _transcript.asked(text);
        if (_state.status == CephalonStatus.watching) {
          _show(CephalonStatus.acting);
        }
      case CephalonIdle():
        // A word said over a hand-off's work goes with what comes of it.
        if (_reporting) return;
        unawaited(_land());
        if (_state.status == CephalonStatus.acting) {
          _show(CephalonStatus.watching);
        }
      case CephalonSaid(:final text):
        _transcript.answered(text);
      case CephalonFinished(:final summary):
        _transcript.answered(summary);
        unawaited(_land());
        _show(CephalonStatus.watching);
      case CephalonGaveUp(:final steps):
        final tr = _ref.read(translationProvider);
        _transcript.answered(tr.chat.cephalonGaveUp(steps: steps));
        unawaited(_land());
        _show(CephalonStatus.watching);
      case CephalonHandedOff(:final words):
        unawaited(_handOff(words));
      case CephalonEnded(:final error):
        error == null ? unawaited(stop()) : fail(cephalonFailure(error));
    }
  }

  /// The user's own words go to the agent as an ordinary turn, which steers
  /// the one running where one is. The driver hears how it went at its end.
  Future<void> _handOff(String words) async {
    await _land();
    // Those words are the turn's say now, not an exchange's.
    _transcript.clearAsked();
    final chat = await _chat();
    if (chat == null || !isOn) return;
    _reporting = true;
    try {
      await chat.send(words);
    } catch (e) {
      _reporting = false;
      logFailure("cephalon", "the hand-off was not sent", e);
      _driver?.report("The work could not start: $e");
    }
  }

  /// What the user typed or said in the bar: told to the driver, and kept
  /// in the chat with what the driver answers.
  Future<void> tell(String text) async {
    final words = text.trim();
    if (!isOn || !_state.ready || words.isEmpty) return;
    if (_transcript.hasAnswer) await _land();
    _transcript.asked(words);
    _driver?.tell(words);
    if (_state.status == CephalonStatus.watching) {
      _show(CephalonStatus.acting);
    }
    await _chat();
  }

  /// What is held, as one exchange: the user's words and the driver's
  /// answer, with what it did under it.
  Future<void> _land() async {
    final exchange = _transcript.take();
    if (exchange == null) return;
    await (await _chat())?.exchange(exchange);
  }

  /// The bar's answer to the approval asked.
  void answer(bool allow) => _approvals.answer(allow);

  /// Listen, or Mute: the driver's own microphone where it hears, else the
  /// voice recognition model's, transcribing each utterance.
  Future<void> toggleListening() async {
    final driver = _driver;
    if (!isOn || !_state.ready || driver == null) return;
    if (!driver.hears) {
      _dictationMade = true;
      return _dictation.isOn ? _dictation.stop() : _dictation.start();
    }
    if (_state.listening) return handOver();
    await _ref.read(microphoneProvider).take(this);
    if (!isOn || _driver != driver) return;
    driver.setMicrophone(true);
    _show(_state.status, listening: true);
  }

  void _dictationChanged() {
    if (isOn && _dictation.isOn != _state.listening) {
      _show(_state.status, listening: _dictation.isOn);
    }
  }

  /// Voice mode or dictation took the microphone: Cephalon goes on, muted.
  @override
  Future<void> handOver() async {
    if (!_state.listening) return;
    _driver?.setMicrophone(false);
    if (isOn) _show(_state.status, listening: false);
  }

  /// Leaves the bar, saying [why].
  void fail([Phrase? why]) {
    if (!isOn) return;
    final tr = _ref.read(translationProvider);
    unawaited(_shutdown());
    _show(
      CephalonStatus.failed,
      error: why?.said(tr) ?? tr.chat.cephalonStopped,
      listening: false,
    );
  }

  /// Off at once, and done once everything held is let go: the driver, the
  /// keys and buttons, the ghost cursor, the shortcut and the bar.
  Future<void> stop() async {
    final closing = _shutdown();
    if (_state.status != CephalonStatus.off) {
      _show(CephalonStatus.off, listening: false);
    }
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
    await _shortcut.release();
    await _quietly("stop the driver", () async {
      await driver?.stop();
      await driver?.close();
    });
    if (_dictationMade) {
      await _dictation.cancel();
      _dictation.dispose();
    }
    if (_ref.mounted) await _land();
    _following?.close();
    _following = null;
    final host = _cephalon.host;
    await _quietly("let go of the keys", host.releaseAll);
    await _quietly("hide the ghost cursor", host.ghost.hide);
    if (_inBar) {
      _inBar = false;
      await _quietly("leave the bar", () => _cephalon.window!.leaveBar());
    }
    await _quietly("end the desktop session", host.end);
  }

  /// One step of letting go, which does not keep the next from running.
  static Future<void> _quietly(
    String what,
    Future<void> Function() step,
  ) async {
    try {
      await step();
    } catch (e) {
      logFailure("cephalon", "could not $what", e);
    }
  }

  Future<HostedChat?> _chat() => _session.hosted();
}

/// Where the microphone's words go: each utterance, once said, is the
/// user's words to the driver.
class _HeardPad implements DictationPad {
  _HeardPad(this._session);

  final CephalonController _session;

  @override
  String? get context => null;

  @override
  void hearing(String words) {}

  @override
  void heard(String words) => unawaited(_session.tell(words));

  @override
  void settle() {}
}
