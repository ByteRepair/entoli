import "dart:async";

import "package:entoli_core/model/chat_meta.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../selection.dart";
import "../voice_controller.dart";
import "microphone.dart";

/// Voice mode, where it is on: the session, and what it shows.
typedef SeatedVoice = ({VoiceController session, VoiceViewState state});

/// Voice mode in the composer's place, and **the one owner of its session**:
/// a session is made by [open] and ended here, whichever page draws its dock.
/// One at a time, the device having one microphone, so each opens once every
/// one before it, and a dictation, has let go.
///
/// It ends when the user leaves its conversation: a microphone open over a
/// chat nobody is looking at is the bug.
class VoiceSeat extends Notifier<SeatedVoice?> implements MicrophoneHolder {
  /// The last session, which the app closing ends when the state is gone.
  VoiceController? _session;

  /// Every session that ended, having let go of the devices.
  Future<void> _cleared = Future.value();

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
  /// chat is made with [meta]. It takes the place of a session over another
  /// chat. Done once the session is on, or has said why it is not.
  Future<void> open(String? chatId, {ChatMeta? meta}) async {
    if (state case final seated? when seated.state.chatId == chatId) return;
    _end((session) => session.giveWay());
    final session = _session = VoiceController(
      ref,
      chatId: chatId,
      meta: meta,
      onChanged: _changed,
    );
    final taken = ref.read(microphoneProvider).take(this);
    await session.start(cleared: Future.wait([_cleared, taken]));
  }

  /// Back to typing.
  void close() => _end((session) => session.stop());

  @override
  Future<void> handOver() {
    close();
    return _cleared;
  }

  void _end(Future<void> Function(VoiceController session) ending) {
    final session = _session;
    if (session == null) return;
    _session = null;
    state = null;
    _cleared = Future.wait([_cleared, ending(session)]);
  }

  void _changed(VoiceController session) {
    if (!ref.mounted || session != _session) return;
    // Stopped from outside: the notification.
    if (session.status == VoiceStatus.off) return close();
    state = (session: session, state: session.state);
  }
}

final voiceSeatProvider = NotifierProvider<VoiceSeat, SeatedVoice?>(
  VoiceSeat.new,
);
