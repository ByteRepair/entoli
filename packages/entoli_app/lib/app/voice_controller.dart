import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "devices/chat.dart";
import "hosted_chat.dart";
import "selection.dart";
import "read_aloud.dart";
import "voice/live_dialogue.dart";
import "voice/turns_dialogue.dart";
import "voice/voice_dialogue.dart";
import "voice/voice_state.dart";

export "voice/voice_state.dart";

/// Voice mode over one chat. **It has no conversation of its own**: what is
/// said and answered is the chat's, so leaving voice mode leaves a chat to
/// read. How the two talk is its [VoiceDialogue]'s, picked in [_dialogueOf];
/// this is the session every dialogue is held in.
class VoiceController extends Notifier<VoiceViewState> implements VoiceStage {
  VoiceController(String? openChatId) : _chatId = openChatId;

  /// The chat being spoken into: the one this session was opened over, or the
  /// one it made on the first word. Null only for a session that has not heard
  /// anything yet.
  String? _chatId;

  /// The settings that chat will be made with, handed over by [start] from the
  /// screen that offered them before there was anything to write them on.
  ChatMeta? _meta;

  /// Only [_speakInto] and [_shutdown] touch it: there is nothing to listen to
  /// until there is a chat, and nothing to listen for once the session is off.
  ProviderSubscription<ChatViewState>? _chatEvents;

  /// The chat being made, while it is being made — see [_startChat].
  Future<String?>? _creating;

  VoiceDialogue? _dialogue;
  StreamSubscription<BackgroundJob>? _stops;

  /// Held rather than read when they are needed: [_shutdown] runs from
  /// `ref.onDispose`, where the ref is already gone.
  late BackgroundWork _work;
  late RunningVoice _running;

  @override
  VoiceViewState build() {
    _work = ref.watch(backgroundWorkProvider);
    _running = ref.read(runningVoiceProvider.notifier);
    // Read rather than watched, and listened to for changes: watching it would
    // rebuild this notifier, and a rebuild resets the state a running session
    // is being held in.
    ref.listen(
      appSettingsProvider.select((s) => s.voicePushToTalk),
      (_, on) => unawaited(_setPushToTalk(on)),
    );
    ref.listen(readAloudProvider, (_, _) => _holdMicrophone());
    _listenToChat();
    ref.onDispose(() => unawaited(_shutdown()));
    return VoiceViewState(
      chatId: _chatId,
      pushToTalk: ref.read(appSettingsProvider).voicePushToTalk,
    );
  }

  /// Read the chat's replies out, where there is a chat and nothing is doing it
  /// yet. [build] opens it and [start] re-opens what [_shutdown] closed.
  void _listenToChat() {
    final id = _chatId;
    if (_chatEvents != null || id == null) return;
    _chatEvents = ref.listen(
      ref.read(heldChatProvider(id)).view,
      (was, now) => _dialogue?.chatChanged(was, now),
    );
  }

  /// Point the session at the chat it has just made. Publishing is the
  /// caller's. See "Taking turns".
  void _speakInto(String id) {
    _chatEvents?.close();
    _chatEvents = null;
    _chatId = id;
    _listenToChat();
  }

  @override
  VoiceStatus get status => state.status;

  @override
  bool get isOn => ref.mounted && state.isOn;

  @override
  ChatViewState? get view => switch (_chatId) {
    final id? when ref.mounted => ref.read(ref.read(heldChatProvider(id)).view),
    _ => null,
  };

  @override
  void show(VoiceStatus status, {String? error}) {
    if (!ref.mounted) return;
    _show(
      status,
      error: status == VoiceStatus.failed
          ? error ?? ref.read(translationProvider).chat.theConversationEnded
          : null,
    );
  }

  /// Every state write goes through here. Written out at each call site, the
  /// two `failed` arms silently omitted the level, which is the sort of
  /// difference nobody sees until the circle stops moving.
  void _show(
    VoiceStatus status, {
    String? error,
    bool? paused,
    bool? pushToTalk,
  }) {
    final was = state.status;
    state = VoiceViewState(
      status: status,
      error: error,
      level: _dialogue?.level,
      paused: paused ?? state.paused,
      pushToTalk: pushToTalk ?? state.pushToTalk,
      chatId: _chatId,
    );
    if (state.status != was) {
      voiceLog(() => "${was.name} -> ${state.status.name}");
    }
    _holdMicrophone();
  }

  /// Whether the microphone should be open right now.
  bool get _wantsMicrophone {
    if (!state.isOn || state.paused) return false;
    if (state.status == VoiceStatus.starting) return false;
    // It would take a message being read out for the user's words.
    if (ref.read(readAloudProvider) != null) return false;
    // Touch to speak: the button is the whole of it, and the turn it belongs to
    // is whichever one the user pressed it during.
    if (state.pushToTalk) return true;
    return _dialogue?.hearsDuring(state.status) ?? false;
  }

  /// Called after every state write, so who may speak is a consequence of the
  /// status rather than something each transition has to remember.
  ///
  /// A close while [VoiceViewState.paused] is the user saying they have
  /// finished talking — mute, or letting the Talk button go — and the sentence
  /// in flight is the point of it. A close because the turn moved on is not.
  void _holdMicrophone() =>
      _dialogue?.setMicrophone(_wantsMicrophone, finish: state.paused);

  /// The one place a session's way of talking is decided: by the style the
  /// user picked. Null where that style's models are not picked, or not
  /// served here.
  VoiceDialogue? _dialogueOf(AppSettings settings) {
    final backend = ref.read(agentBackendProvider);
    Future<VoiceSession> Function()? voice() {
      final (:hearing, :speaking) = voicePicks(settings, backend);
      if (hearing == null || speaking == null) return null;
      return () => ref
          .read(voiceProvider)
          .start(
            hearing: hearing,
            speaking: speaking,
            speaker: settings.voiceSpeaker,
            language: settings.voiceLanguage,
          );
    }

    final LiveSession? live;
    switch (settings.voiceStyle) {
      case VoiceStyle.turns:
        final open = voice();
        return open == null ? null : TurnsDialogue(this, open);
      case VoiceStyle.conversation:
        final talker = voiceTalkerSlot.pick(settings);
        final open = voice();
        live = talker == null || open == null
            ? null
            : backend.converse(talker, open);
      case VoiceStyle.realtime:
        live = liveVoiceModel(settings, backend)?.converse(
          ref.read(liveVoiceProvider),
          voice: settings.voiceLiveVoice,
        );
    }
    return live == null ? null : LiveDialogue(this, live);
  }

  Future<void> start({ChatMeta? meta}) async {
    if (state.isOn) return;
    // One that failed holds its devices until it is tried again.
    if (_dialogue != null) await handOver();
    if (!ref.mounted || state.isOn) return;
    _meta = meta;
    // Re-opens what a previous [stop] closed; a no-op on the way in.
    _listenToChat();
    final settings = ref.read(appSettingsProvider);
    final dialogue = _dialogueOf(settings);
    if (dialogue == null) {
      voiceFailed("no models picked");
      return _show(
        VoiceStatus.failed,
        error: ref.read(translationProvider).chat.pickHowYouTalkAnd,
      );
    }

    // Held before it opens, so whatever ends the session meanwhile closes it
    // at once: its microphone is open long before its service answers.
    _dialogue = dialogue;
    final pushToTalk = settings.voicePushToTalk;
    _show(VoiceStatus.starting, paused: pushToTalk, pushToTalk: pushToTalk);
    // Stopped meanwhile, or another session started after this one.
    if (!await _running.take(this) || _dialogue != dialogue) return;
    try {
      // A dialogue opens shut, and [_holdMicrophone] lets it open on the
      // `listening` below like any other transition.
      await dialogue.open();
      if (_dialogue != dialogue) return;
      // Its own kind: the notification's Stop leaves voice mode and leaves a
      // running turn alone, which has a Stop of its own.
      _stops = _work.stopRequests
          .where((job) => job == BackgroundJob.voice)
          .listen((_) => unawaited(stop()));
      unawaited(_work.listening(true));
      _show(VoiceStatus.listening);
    } catch (e) {
      // Closed while it opened, which is no failure.
      if (_dialogue != dialogue) return;
      voiceFailed("session did not start: $e");
      _dialogue = null;
      unawaited(dialogue.close());
      _running.release(this);
      // A StateError's own text is its message under a prefix.
      _show(VoiceStatus.failed, error: e is StateError ? e.message : "$e");
    }
  }

  /// Give the device up to a session that is starting: the microphone goes,
  /// and so does the turn this one had running — **interrupted rather than
  /// aborted**, since nobody chose to stop it. See "Taking turns".
  ///
  /// The session goes first, and that order is the whole of it. Interrupting
  /// writes `isRunning: false` into the chat, which this session is still
  /// listening to until it is shut — and its end-of-turn arm speaks the last
  /// sentence and puts the status back to `listening`, which **opens the
  /// microphone** on the way out, on the one path where another session is
  /// trying to take it. It also keeps the log write off the device's critical
  /// path: the caller is waiting to open a microphone this has already let go.
  Future<void> handOver() async {
    final id = _chatId;
    // One still loading has no turn of its own to take with it.
    final loading = state.status == VoiceStatus.starting;
    await stop();
    if (id == null || loading || !ref.mounted) return;
    await ref.read(heldChatProvider(id)).hosted.interrupt();
  }

  Future<void> stop() async {
    // Mounted first: reading `state` on a disposed notifier throws, and the
    // notification's Stop can arrive after the page has gone — where
    // `onDispose` has already done the shutting down.
    if (!ref.mounted || state.status == VoiceStatus.off) return;
    await _shutdown();
    // The chat is left where it is, so the screen still shows what was said —
    // the notification's Stop reaches this with the page still up.
    if (ref.mounted) _show(VoiceStatus.off);
  }

  /// Mute, in `VoiceControls`.
  Future<void> togglePaused() => setPaused(!state.paused);

  /// The Talk button, pressed and released. Pressing it stops the reply, since
  /// somebody holding a button down to speak is not waiting for the rest of the
  /// answer.
  Future<void> talk(bool on) async {
    if (!ref.mounted || !state.isOn) return;
    // The reply's silence is not waited for: stopping speech is a platform call
    // of its own, and the whole reason this is on pointer-down is that the
    // first half second is the half nobody hears.
    if (on && state.status == VoiceStatus.speaking) unawaited(hush());
    if (on) unawaited(ref.read(readAloudProvider.notifier).stop());
    await setPaused(!on);
  }

  /// Mute the microphone, or open it again.
  ///
  /// **It mutes the user, not the conversation** — which is what mute means on
  /// a call. The reply being read out goes on being read out, the next turn
  /// still runs, and what was already being said into the microphone is handed
  /// over rather than dropped: someone who speaks and then mutes is saying they
  /// have finished talking, and expects an answer.
  Future<void> setPaused(bool paused) async {
    if (!ref.mounted || !state.isOn || paused == state.paused) return;
    _show(state.status, paused: paused);
  }

  /// The setting changed under a session. Turning it on shuts the microphone
  /// until it is asked for; turning it off opens it, which is what voice mode
  /// without a button is.
  Future<void> _setPushToTalk(bool on) async {
    if (!ref.mounted || !state.isOn) return;
    // Both at once: the setting and the microphone it decides move together,
    // and two writes would rebuild the screen twice for one toggle.
    _show(state.status, paused: on, pushToTalk: on);
  }

  /// Shut the reply up without leaving voice mode: Stop, in the dock.
  Future<void> hush() async {
    if (ref.mounted) await _dialogue?.hush();
  }

  Future<void> _shutdown() async {
    // A session that is off does not read replies out — see "Taking turns".
    _chatEvents?.close();
    _chatEvents = null;
    final dialogue = _dialogue;
    _dialogue = null;
    final held = _stops != null;
    unawaited(_stops?.cancel());
    _stops = null;
    await dialogue?.close();
    _running.release(this);
    // Only where one was taken. This runs on every close, and `listening` is
    // a flag rather than a count — telling the platform to let go of a hold
    // nothing took drops the one another session is relying on.
    if (held) unawaited(_work.listening(false));
  }

  @override
  Future<HostedChat?> chat() async {
    if (_chatId == null && !await _startChat()) return null;
    return ref.mounted ? ref.read(heldChatProvider(_chatId!)).hosted : null;
  }

  /// The first word of a session started with nothing to speak into, and one
  /// at a time — a second utterance arrives while this is still writing. See
  /// "Taking turns".
  Future<bool> _startChat() async {
    final id = await (_creating ??= ref
        .read(selectedChatIdProvider.notifier)
        .create(ref.read(selectedProjectProvider), meta: _meta, select: false));
    _creating = null;
    if (!ref.mounted) return false;
    // Won by the utterance that asked first, which is the one whose chat this
    // is. Nothing to do but speak into it.
    if (_chatId != null) return true;
    if (id == null) {
      _show(
        VoiceStatus.failed,
        error: ref.read(translationProvider).shell.couldNotStartAChat,
      );
      return false;
    }
    // Published before it is selected: what draws the session follows the
    // chat it speaks into.
    _speakInto(id);
    _show(state.status);
    ref.read(selectedChatIdProvider.notifier).select(id);
    return true;
  }
}

/// Whichever session is running, and null where none is. **One at a time is a
/// property of the device** — a `VoiceSession` is the microphone and a worker
/// isolate, and there is one of each — so it is written down here rather than
/// assumed from there being one page. Two are reachable: the assistant gesture
/// pushes a voice page over whatever is on screen, a running session included.
///
/// The controller itself rather than its key, because the key is how a page was
/// opened and two sessions can share one — see "Taking turns".
class RunningVoice extends Notifier<VoiceController?> {
  @override
  VoiceController? build() => null;

  /// Give [voice] the device, quieting whatever it would collide with: the
  /// message being read out, whose speech model would talk over it, and the
  /// session before it. Claimed first, so a session still loading is found by
  /// the next. False where another has taken it meanwhile.
  Future<bool> take(VoiceController voice) async {
    final before = state;
    state = voice;
    await ref.read(readAloudProvider.notifier).stop();
    await before?.handOver();
    return ref.mounted && identical(state, voice);
  }

  /// Only its own claim: a session shutting down after another has taken over
  /// must not take the new one's microphone away with it. And only while there
  /// is somewhere to release it to — a session is shut down from `onDispose`,
  /// which on the way out of the app runs after this has gone itself.
  void release(VoiceController voice) {
    if (ref.mounted && identical(state, voice)) state = null;
  }
}

final runningVoiceProvider = NotifierProvider<RunningVoice, VoiceController?>(
  RunningVoice.new,
);

/// Keyed on the chat, or on null for a session with no chat yet.
///
/// **Auto-disposed, so a session lasts exactly as long as the page watching
/// it.** That is what makes the null key safe to reuse: the next new voice
/// chat builds a controller that has never heard of the last one's chat, with
/// nothing to put back and no window in which the old one could be read.
///
/// The opposite of `chatControllerProvider`, deliberately: a turn outlives the
/// page that started it and must go on being written down, where a microphone
/// held open after its screen has gone is the bug. See "Taking turns".
final voiceControllerProvider = NotifierProvider.autoDispose
    .family<VoiceController, VoiceViewState, String?>(VoiceController.new);
