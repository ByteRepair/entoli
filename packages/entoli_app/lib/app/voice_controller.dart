import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/transcript/turn_driver.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "devices/chat.dart";
import "hosted_chat.dart";
import "selection.dart";
import "read_aloud.dart";
import "voice/microphone.dart";
import "voice/session_failure.dart";
import "voice/session_style.dart";
import "voice/voice_dialogue.dart";
import "voice/voice_state.dart";

export "voice/voice_state.dart";

/// One session of voice mode or Cephalon over one chat, from [start] to
/// [stop]; the `VoiceSeat` makes it and ends it. **It has no conversation of
/// its own**: what is said and answered is the chat's, so leaving it leaves a
/// chat to read. How the two talk is its [VoiceDialogue]'s, which the
/// [SessionStyle] makes; this is the session every dialogue is held in.
class VoiceController implements VoiceStage, MicrophoneHolder {
  VoiceController(
    this._ref, {
    required this.style,
    required String? chatId,
    required this._meta,
    required this._onChanged,
  }) : _state = VoiceViewState(chatId: chatId);

  final Ref _ref;

  /// How it is held: voice mode's, or Cephalon's.
  final SessionStyle style;

  /// Told of every change of [state].
  final void Function(VoiceController session) _onChanged;

  /// The settings a chat made on the first words is made with, from the screen
  /// that offered them before there was anything to write them on.
  final ChatMeta? _meta;

  VoiceViewState _state;
  VoiceViewState get state => _state;

  /// The chat being spoken into: the one this session was opened over, or the
  /// one it made on the first word. Null only for a session that has not heard
  /// anything yet.
  String? get _chatId => _state.chatId;

  /// What it follows while it is on: its chat, and a message read aloud.
  final _following = <ProviderSubscription<Object?>>[];

  /// The chat being made, while it is being made — see [_startChat].
  Future<String?>? _creating;

  VoiceDialogue? _dialogue;

  /// What is being held, null before it starts and once it is over.
  VoiceDialogue? get dialogue => _dialogue;
  StreamSubscription<BackgroundJob>? _stops;

  /// Held rather than read when it is needed: the app closing ends a session
  /// after the ref has gone.
  late final BackgroundWork _work = _ref.read(backgroundWorkProvider);

  /// Read the chat's replies out.
  void _listenToChat(String id) => _following.add(
    _ref.listen<ChatViewState>(
      _ref.read(heldChatProvider(id)).view,
      (was, now) => _dialogue?.chatChanged(was, now),
    ),
  );

  @override
  VoiceStatus get status => _state.status;

  @override
  bool get isOn => _ref.mounted && _state.isOn;

  @override
  ChatViewState? get view => switch (_held) {
    final held? => _ref.read(held.view),
    null => null,
  };

  @override
  TurnDriver? get driver => _held?.hosted;

  /// The chat spoken into, null before there is one.
  HeldChat? get _held => switch (_chatId) {
    final id? when _ref.mounted => _ref.read(heldChatProvider(id)),
    _ => null,
  };

  /// Nothing once the session has ended.
  @override
  void show(VoiceStatus status) {
    if (isOn) _show(status);
  }

  @override
  void deafen(Phrase why) {
    if (!isOn) return;
    final tr = _ref.read(translationProvider);
    _show(_state.status, error: why.said(tr), paused: true);
  }

  /// The devices go at once, the dock still there to say why.
  @override
  void fail([Phrase? why]) {
    if (!isOn) return;
    final tr = _ref.read(translationProvider);
    unawaited(_shutdown());
    _show(
      VoiceStatus.failed,
      error: why?.said(tr) ?? tr.chat.theConversationEnded,
    );
  }

  /// Every state write goes through here. It carries over what the caller did
  /// not name, the level included.
  void _show(
    VoiceStatus status, {
    String? error,
    bool? paused,
    String? chatId,
  }) {
    final was = _state.status;
    _state = VoiceViewState(
      status: status,
      error: error,
      level: _dialogue?.level,
      paused: paused ?? _state.paused,
      chatId: chatId ?? _chatId,
    );
    if (status != was) voiceLog(() => "${was.name} -> ${status.name}");
    _holdMicrophone();
    _onChanged(this);
  }

  /// Whether the microphone should be open right now.
  bool get _wantsMicrophone =>
      _state.isOn &&
      !_state.paused &&
      _state.status != VoiceStatus.starting &&
      // It would take a message being read out for the user's words.
      _ref.read(readAloudProvider) == null &&
      (_dialogue?.hearsDuring(_state.status) ?? false);

  /// Called after every state write, so who may speak is a consequence of the
  /// status rather than something each transition has to remember.
  ///
  /// A close while [VoiceViewState.paused] is the user saying they have
  /// finished talking, and the sentence in flight is the point of it. A close
  /// because the turn moved on is not.
  void _holdMicrophone() =>
      _dialogue?.setMicrophone(_wantsMicrophone, finish: _state.paused);

  /// Once: a session that ended is not started again, another is opened.
  Future<void> start() async {
    final taken = _ref.read(microphoneProvider).take(this);
    final settings = _ref.read(appSettingsProvider);
    _show(VoiceStatus.starting, paused: style.startsMuted(settings));
    final dialogue = style.dialogue(_ref, this);
    if (dialogue == null) {
      voiceFailed("no models picked");
      return fail(style.notReady);
    }

    // Held before it opens, so whatever ends the session meanwhile closes it
    // at once: its microphone is open long before its service answers.
    _dialogue = dialogue;
    _following.add(_ref.listen(readAloudProvider, (_, _) => _holdMicrophone()));
    if (_chatId case final id?) _listenToChat(id);
    // A message being read out would be a second speech model, talking over
    // this one.
    await _ref.read(readAloudProvider.notifier).stop();
    await taken;
    if (_dialogue != dialogue) return;
    try {
      // A dialogue opens shut, and [_holdMicrophone] lets it open on the
      // status below like any other transition.
      await dialogue.open();
      if (_dialogue != dialogue) return;
      // Its own kind: the notification's Stop leaves voice mode and leaves a
      // running turn alone, which has a Stop of its own.
      _stops = _work.stopRequests
          .where((job) => job == BackgroundJob.voice)
          .listen((_) => unawaited(stop()));
      unawaited(_work.listening(true));
      // The chat may be in the middle of a turn, left running by a session
      // before this one.
      _show(unspoken);
    } catch (e) {
      // Closed while it opened, which is no failure.
      if (_dialogue != dialogue) return;
      voiceFailed("session did not start: $e");
      fail(sessionFailure(e));
    }
  }

  /// Off at once, and done once the devices are let go. The chat's turn goes
  /// on: its reply is still worth reading, and the user only asked for the
  /// microphone back.
  Future<void> stop() async {
    final closing = _shutdown();
    if (_state.status != VoiceStatus.off) _show(VoiceStatus.off);
    await closing;
  }

  @override
  Future<void> handOver() => stop();

  /// [stop], for a session starting over another conversation: the turn this
  /// one had running goes too, its approvals and questions having nobody left
  /// to answer them. **Interrupted rather than aborted**, since nobody chose to
  /// stop it. See "How a session talks".
  Future<void> giveWay() {
    final id = _chatId;
    // One still loading has no turn of its own to take with it.
    final spoke = _state.isOn && _state.status != VoiceStatus.starting;
    final stopped = stop();
    if (spoke && id != null) {
      unawaited(_ref.read(heldChatProvider(id)).hosted.interrupt());
    }
    return stopped;
  }

  /// Mute, in `VoiceControls`.
  void togglePaused() => setPaused(!_state.paused);

  /// Mute the microphone, or open it again.
  ///
  /// **It mutes the user, not the conversation** — which is what mute means on
  /// a call. The reply being read out goes on being read out, the next turn
  /// still runs, and what was already being said into the microphone is handed
  /// over rather than dropped: someone who speaks and then mutes is saying they
  /// have finished talking, and expects an answer.
  void setPaused(bool paused) {
    if (isOn && paused != _state.paused) _show(_state.status, paused: paused);
  }

  /// Shut the reply up without leaving voice mode: Stop, in the dock.
  Future<void> hush() async => _dialogue?.hush();

  Future<void>? _closing;

  /// Once, whoever asks, and every one of them waits for it: the next session
  /// opens a microphone this one has to have let go of.
  Future<void> _shutdown() => _closing ??= _close();

  Future<void> _close() async {
    // A session that is off does not read replies out — see "How a session
    // talks".
    for (final followed in _following) {
      followed.close();
    }
    _following.clear();
    final dialogue = _dialogue;
    _dialogue = null;
    final held = _stops != null;
    unawaited(_stops?.cancel());
    _stops = null;
    try {
      await dialogue?.close();
    } catch (e) {
      voiceFailed("the session did not close cleanly: $e");
    }
    // Only where one was taken: `listening` is a flag rather than a count, so
    // letting go of a hold nothing took drops another session's.
    if (held) unawaited(_work.listening(false));
  }

  @override
  Future<HostedChat?> chat() async {
    final id = _chatId ?? await _startChat();
    return id != null && _ref.mounted
        ? _ref.read(heldChatProvider(id)).hosted
        : null;
  }

  /// The first word of a session started with nothing to speak into, and one
  /// at a time — a second utterance arrives while this is still writing. See
  /// "How a session talks".
  Future<String?> _startChat() async {
    final id = await (_creating ??= _ref
        .read(selectedChatIdProvider.notifier)
        .create(
          _ref.read(selectedProjectProvider),
          meta: _meta,
          select: false,
        ));
    // Made by the utterance that asked first, and its chat is this one's too.
    if (_chatId != null || !_ref.mounted) return id;
    if (id == null) {
      _creating = null;
      fail(Phrase((tr) => tr.shell.couldNotStartAChat));
      return null;
    }
    // Over meanwhile: what was heard is still said, into a chat the user has
    // moved on from.
    if (!_state.isOn) return id;
    _listenToChat(id);
    // Published before it is selected: the seat closes over any other chat.
    _show(_state.status, chatId: id);
    _ref.read(selectedChatIdProvider.notifier).select(id);
    return id;
  }
}
