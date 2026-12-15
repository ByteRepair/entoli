import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "devices/chat.dart";
import "devices/project.dart";
import "hosted_chat.dart";
import "new_chat_meta.dart";
import "selection.dart";
import "read_aloud.dart";
import "voice/cascade_dialogue.dart";
import "voice/live_briefing.dart";
import "voice/live_dialogue.dart";
import "voice/voice_dialogue.dart";
import "voice/voice_state.dart";

export "voice/voice_state.dart";

/// Voice mode: the one session the device can hold, and what the dock draws of
/// it. Which chat it speaks into is its [_Visit]'s, and how it is held its
/// [VoiceDialogue]'s.
///
/// One for the app, since a session is the microphone and a worker isolate and
/// there is one of each. It lasts while its chat is the one in the chat pane,
/// or the new-chat screen for one with no chat yet: see "Where voice mode is".
class VoiceController extends Notifier<VoiceViewState> {
  /// Null where voice mode is not up.
  _Visit? _visit;

  /// The sessions before, letting the device go.
  Future<void> _closing = Future.value();

  /// Whether the platform holds the process open for this, which it does once
  /// the session has opened.
  var _holds = false;

  StreamSubscription<BackgroundJob>? _stops;

  /// Held rather than read when they are needed: [_shutdown] runs from
  /// `ref.onDispose`, where the ref is already gone.
  late BackgroundWork _work;
  late ReadAloud _reader;

  @override
  VoiceViewState build() {
    _work = ref.watch(backgroundWorkProvider);
    _reader = ref.read(readAloudProvider.notifier);
    // Read rather than watched, and listened to for changes: watching it would
    // rebuild this notifier, and a rebuild resets the state a running session
    // is being held in.
    ref.listen(
      appSettingsProvider.select((s) => s.voicePushToTalk),
      (_, on) => unawaited(_setPushToTalk(on)),
    );
    ref.listen(selectedChatIdProvider, (_, _) => _stay());
    ref.listen(newChatHereProvider, (_, _) => _stay());
    ref.onDispose(() => unawaited(_shutdown()));
    return const VoiceViewState();
  }

  /// Ends voice mode where its chat has left the pane, or the new-chat screen
  /// cannot make one here any more. Its turn goes on, as a typed one does. A
  /// chat being made is on its way to being the one in the pane.
  void _stay() {
    final visit = _visit;
    if (visit == null || visit.isMakingChat) return;
    final shown = ref.read(selectedChatIdProvider);
    final there =
        shown == visit.chatId &&
        (shown != null || ref.read(newChatHereProvider));
    if (!there) unawaited(stop());
  }

  bool _isOn(_Visit visit) =>
      ref.mounted && identical(_visit, visit) && state.isOn;

  VoiceStatus get _status => state.status;

  Future<void> _fail(String error) async {
    voiceFailed("the session ended");
    final closed = _shutdown();
    _show(VoiceStatus.failed, error: error);
    await closed;
  }

  /// Every state write goes through here, and the microphone after it: whose
  /// turn it is to speak is a consequence of the state rather than something
  /// each transition has to remember.
  ///
  /// A close while [VoiceViewState.paused] is the user saying they have
  /// finished talking — mute, or letting the Talk button go.
  void _show(
    VoiceStatus status, {
    String? error,
    bool? paused,
    bool? pushToTalk,
  }) {
    final was = state.status;
    final dialogue = _visit?.dialogue;
    final shut = paused ?? state.paused;
    final held = pushToTalk ?? state.pushToTalk;
    final hearing =
        dialogue != null &&
        !shut &&
        // Touch to speak: the button is the whole of it, and the turn it
        // belongs to is whichever one the user pressed it during.
        (held || dialogue.hearsDuring(status));
    state = VoiceViewState(
      status: status,
      error: error,
      level: dialogue?.levelIn(status),
      hearing: hearing,
      paused: shut,
      pushToTalk: held,
      chatId: _visit?.chatId,
    );
    if (status != was) voiceLog(() => "${was.name} -> ${status.name}");
    dialogue?.setMicrophone(hearing, finish: shut);
  }

  /// What the picks give to hold [visit] with, or null.
  VoiceDialogue? _pick(AppSettings settings, _Visit visit) {
    VoiceDialogue live(LiveSession session) => LiveDialogue(
      visit,
      session,
      briefing: LiveBriefing(ref, visit.chatId).write,
      ended: ref.read(translationProvider).chat.theCallEnded,
    );
    Future<VoiceSession> Function() voice(
      TranscriptionModel hearing,
      SynthesisModel speaking, {
      bool calling = false,
    }) =>
        () => ref
            .read(voiceProvider)
            .start(
              hearing: hearing.hearing,
              speaking: speaking.speaking(voice: settings.voiceSpeechVoice),
              speaker: settings.voiceSpeaker,
              language: settings.voiceLanguage,
              calling: calling,
            );
    return switch (VoicePlan.of(
      settings,
      ref.read(agentBackendProvider).resolveModel,
    )) {
      SpeechToSpeechPlan(:final model) => live(
        model.converse(
          ref.read(liveVoiceProvider).call(),
          voice: settings.voiceSpeechToSpeechVoice,
        ),
      ),
      ConversationPlan(:final talking, :final hearing, :final speaking) => live(
        talking.converse(voice(hearing, speaking, calling: true)),
      ),
      TurnsPlan(:final hearing, :final speaking) => CascadeDialogue(
        visit,
        voice(hearing, speaking),
      ),
      null => null,
    };
  }

  /// Open voice mode over [chatId], or with nothing to speak into yet: the
  /// first word then makes the chat. Wherever it was already on, it ends.
  Future<void> start([String? chatId]) async {
    if (state.isOn && _visit?.chatId == chatId) return;
    unawaited(stop());
    final visit = _visit = _Visit(this, ref, chatId);
    final settings = ref.read(appSettingsProvider);
    final pushToTalk = settings.voicePushToTalk;
    final dialogue = visit.dialogue = _pick(settings, visit);
    if (dialogue == null) {
      voiceFailed("no models picked");
      return _show(
        VoiceStatus.failed,
        error: ref.read(translationProvider).chat.pickARecognitionModelAnd,
      );
    }
    _show(VoiceStatus.starting, paused: pushToTalk, pushToTalk: pushToTalk);
    visit.followChat();
    try {
      // Everything else that could be holding the device lets go first.
      await _reader.giveWay();
      await _closing;
      if (!visit.isOn) return;
      await dialogue.open();
      // Stopped meanwhile, which closed it.
      if (!visit.isOn) return;
      // Its own kind: the notification's Stop leaves voice mode and leaves a
      // running turn alone, which has a Stop of its own.
      _stops = _work.stopRequests
          .where((job) => job == BackgroundJob.voice)
          .listen((_) => unawaited(stop()));
      _holds = true;
      unawaited(_work.listening(true));
      _show(VoiceStatus.listening);
    } catch (e) {
      if (visit.isOn) await _fail("$e");
    }
  }

  /// Leave voice mode: Done, the notification's Stop, and its chat leaving the
  /// pane. The dock goes at once, and the device as soon as it lets go.
  Future<void> stop() async {
    if (!ref.mounted || _visit == null) return;
    final closed = _shutdown();
    _visit = null;
    _show(VoiceStatus.off);
    await closed;
  }

  /// Mute, in the `VoiceDock`.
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

  /// Shut the reply up without leaving voice mode — Stop, in the `VoiceDock`.
  Future<void> hush() async {
    if (ref.mounted) await _visit?.dialogue?.hush();
  }

  Future<void> _shutdown() {
    final dialogue = _visit?.end();
    unawaited(_stops?.cancel());
    _stops = null;
    // Only where one was taken: the platform's hold is a flag, not a count.
    if (_holds) unawaited(_work.listening(false));
    _holds = false;
    if (dialogue == null) return _closing;
    _reader.takeBack();
    return _closing = _close(dialogue, after: _closing);
  }

  static Future<void> _close(
    VoiceDialogue dialogue, {
    required Future<void> after,
  }) async {
    try {
      await dialogue.close();
    } catch (e) {
      logFailure("voice", "a session did not close", e);
    }
    await after;
  }
}

/// One time in voice mode, and the chat it speaks into. Each has its own, so
/// that a session still finishing what it was saying cannot reach the chat, or
/// the dock, of the one after it.
final class _Visit implements VoiceStage {
  _Visit(this._voice, this._ref, this._chatId);

  final VoiceController _voice;
  final Ref _ref;

  /// How it is held, until it is over.
  VoiceDialogue? dialogue;

  /// The one this was opened over, or the one it made on the first word.
  String? get chatId => _chatId;
  String? _chatId;

  /// The chat's replies, while this is on.
  ProviderSubscription<ChatViewState>? _replies;

  Future<String?>? _making;
  bool get isMakingChat => _making != null;

  HeldChat? get _held => switch (_chatId) {
    final id? when _ref.mounted => _ref.read(heldChatProvider(id)),
    _ => null,
  };

  @override
  HostedChat? get chat => _held?.hosted;

  @override
  ChatViewState? get view => switch (_held) {
    final held? => _ref.read(held.view),
    null => null,
  };

  @override
  bool get isOn => _voice._isOn(this);

  @override
  VoiceStatus get status => isOn ? _voice._status : VoiceStatus.off;

  @override
  void show(VoiceStatus status, {String? error}) {
    if (isOn) _voice._show(status, error: error);
  }

  @override
  Future<void> fail(String error) async {
    if (isOn) await _voice._fail(error);
  }

  /// Reads the chat's replies from here on, where there is one.
  void followChat() {
    if (_held case final held?) {
      _replies = _ref.listen(held.view, (was, now) {
        if (isOn) dialogue?.follow(was, now);
      });
    }
  }

  /// Nothing more is read or shown. Gives back what is left to close.
  VoiceDialogue? end() {
    _replies?.close();
    _replies = null;
    final held = dialogue;
    dialogue = null;
    return held;
  }

  /// The first word of one started with nothing to speak into, and one at a
  /// time: a second utterance arrives while this is still writing. See "Taking
  /// turns".
  @override
  Future<HostedChat?> openChat() async {
    if (chat case final chat?) return chat;
    if (!_ref.mounted) return null;
    if (await (_making ??= _make()) == null && _ref.mounted) {
      // Not waited for: closing waits for what was said to be kept, which is
      // what waits for this.
      unawaited(fail(_ref.read(translationProvider).shell.couldNotStartAChat));
    }
    return chat;
  }

  Future<String?> _make() async {
    final id = await _ref
        .read(selectedChatIdProvider.notifier)
        .create(
          _ref.read(selectedProjectProvider),
          meta: _ref.read(newChatMetaProvider).value,
        );
    _making = null;
    _chatId = id;
    if (id == null || !_ref.mounted) return id;
    if (isOn) {
      followChat();
      show(status);
    }
    // Whoever is on now: the pane is the new chat's.
    _voice._stay();
    return id;
  }
}

final voiceControllerProvider =
    NotifierProvider<VoiceController, VoiceViewState>(VoiceController.new);

/// Whether voice mode is up on this chat, or on the new-chat screen for null.
final voiceUpProvider = Provider.autoDispose.family<bool, String?>(
  (ref, chatId) => ref.watch(
    voiceControllerProvider.select((v) => v.isUp && v.chatId == chatId),
  ),
);
