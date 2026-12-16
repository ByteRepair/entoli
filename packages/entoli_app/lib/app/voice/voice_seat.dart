import "dart:async";

import "package:entoli_core/model/chat_meta.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../selection.dart";
import "../voice_controller.dart";

/// Voice mode, where it is on: the session, by its [opening], and the chat it
/// speaks into, null until its first words made one.
typedef VoiceSeatState = ({VoiceOpening opening, String? chatId});

/// Which conversation voice mode has taken the composer's place in. **It is
/// what holds the session**, so one lasts from [open] to [close] whichever
/// page draws its dock — the new-chat screen hands it to the chat its first
/// words make — and ends when the user leaves that conversation: a microphone
/// open over a chat nobody is looking at is the bug.
class VoiceSeat extends Notifier<VoiceSeatState?> {
  ProviderSubscription<VoiceViewState>? _session;
  VoiceController? _controller;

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
    if (state case final seated? when seated.chatId == chatId) return;
    close();
    final opening = VoiceOpening(chatId);
    final session = voiceControllerProvider(opening);
    state = (opening: opening, chatId: chatId);
    _session = ref.listen(session, (was, now) {
      // Stopped from outside: the notification, or another session's start.
      if (now.status == VoiceStatus.off && (was?.isOn ?? false)) {
        return close();
      }
      if (now.chatId != state?.chatId) {
        state = (opening: opening, chatId: now.chatId);
      }
    });
    final controller = ref.read(session.notifier);
    _controller = controller;
    unawaited(controller.start(meta: meta));
  }

  /// Back to typing. Stopped rather than left to be disposed of, since a dock
  /// on its way out still watches the session.
  void close() {
    _session?.close();
    _session = null;
    unawaited(_controller?.stop());
    _controller = null;
    state = null;
  }
}

final voiceSeatProvider = NotifierProvider<VoiceSeat, VoiceSeatState?>(
  VoiceSeat.new,
);
