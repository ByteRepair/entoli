import "dart:async";

import "package:entoli_core/model/chat_meta.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart" show appSettingsProvider;
import "../selection.dart";
import "../voice_controller.dart";
import "session_style.dart";
import "talk_style.dart";

/// Voice mode or Cephalon, where it is on: the session, and what it shows.
typedef SeatedVoice = ({VoiceController session, VoiceViewState state});

/// The session in the composer's place, voice mode's or Cephalon's, and **its
/// one owner**: a session is made by [open] and ended here, whichever page
/// draws it. One at a time, the device having one microphone.
///
/// It ends when the user leaves its conversation: a microphone open over a
/// chat nobody is looking at is the bug.
class VoiceSeat extends Notifier<SeatedVoice?> {
  /// The last session, which the app closing ends when the state is gone.
  VoiceController? _session;

  @override
  SeatedVoice? build() {
    ref.listen(selectedChatIdProvider, (_, selected) {
      if (state case final seated? when seated.state.chatId != selected) {
        close();
      }
    });
    ref.onDispose(() {
      final session = _session;
      _session = null;
      unawaited(session?.stop());
    });
    return null;
  }

  /// Voice mode over [chatId], or over the new-chat screen for null, whose
  /// chat is made with [meta]; a [style] of Cephalon's opens that instead. It
  /// takes the place of any other session. Done once the session is on, or has
  /// said why it is not.
  Future<void> open(
    String? chatId, {
    ChatMeta? meta,
    SessionStyle? style,
  }) async {
    style ??= TalkStyle.of(ref.read(appSettingsProvider).voiceStyle);
    if (state case final seated? when seated.state.chatId == chatId) {
      if (seated.session.style == style && seated.state.isOn) return;
      // The same conversation goes on, its turn with it.
      close();
    }
    _end((session) => session.giveWay());
    final session = _session = VoiceController(
      ref,
      style: style,
      chatId: chatId,
      meta: meta,
      onChanged: _changed,
    );
    await session.start();
  }

  /// Back to typing.
  void close() => _end((session) => session.stop());

  void _end(Future<void> Function(VoiceController session) ending) {
    final session = _session;
    if (session == null) return;
    _session = null;
    state = null;
    unawaited(ending(session));
  }

  void _changed(VoiceController session) {
    if (!ref.mounted || session != _session) return;
    // Stopped from outside: the notification, or a dictation.
    if (session.status == VoiceStatus.off) return close();
    state = (session: session, state: session.state);
  }
}

final voiceSeatProvider = NotifierProvider<VoiceSeat, SeatedVoice?>(
  VoiceSeat.new,
);
