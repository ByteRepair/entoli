import "package:entoli_core/model/chat_meta.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../selection.dart";
import "../voice_controller.dart";

/// Voice mode, where it is on: the session, by the key it was opened under,
/// and the chat it speaks into, null until its first words made one.
typedef VoiceSeatState = ({String? key, String? chatId});

/// Which conversation voice mode has taken the composer's place in. **It is
/// what holds the session**, so one lasts from [open] to [close] whichever
/// page draws its dock — the new-chat screen hands it to the chat its first
/// words make — and ends when the user leaves that conversation: a microphone
/// open over a chat nobody is looking at is the bug.
class VoiceSeat extends Notifier<VoiceSeatState?> {
  ProviderSubscription<VoiceViewState>? _session;

  @override
  VoiceSeatState? build() {
    ref.listen(selectedChatIdProvider, (_, selected) {
      if (state != null && selected != state!.chatId) close();
    });
    ref.onDispose(() => _session?.close());
    return null;
  }

  /// Voice mode over [chatId], or over the new-chat screen for null, whose
  /// chat is made with [meta].
  void open(String? chatId, {ChatMeta? meta}) {
    if (state case (:final key, chatId: _) when key == chatId) return;
    close();
    final session = voiceControllerProvider(chatId);
    state = (key: chatId, chatId: chatId);
    _session = ref.listen(session, (was, now) {
      // Stopped from outside: the notification, or another session's start.
      if (now.status == VoiceStatus.off && (was?.isOn ?? false)) {
        return close();
      }
      if (now.chatId != state?.chatId) {
        state = (key: chatId, chatId: now.chatId);
      }
    });
    ref.read(session.notifier).start(meta: meta);
  }

  /// Back to typing. Closing the subscription is what ends the session, it
  /// being the last thing holding it.
  void close() {
    _session?.close();
    _session = null;
    state = null;
  }
}

final voiceSeatProvider = NotifierProvider<VoiceSeat, VoiceSeatState?>(
  VoiceSeat.new,
);
