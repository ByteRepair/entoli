import "dart:async";

import "package:entoli_core/model/chat_meta.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../voice/voice_seat.dart";
import "cephalon_controller.dart";
import "cephalon_state.dart";

export "cephalon_controller.dart";
export "cephalon_desktop.dart" show cephalonBarHeight;
export "cephalon_state.dart";

/// Cephalon, where it is on or has just failed: the session, and what it
/// shows.
typedef SeatedCephalon = ({
  CephalonController session,
  CephalonViewState state,
});

/// **The one owner of Cephalon's session**, one per device: it drives the
/// one desktop. Voice mode and Cephalon end each other, each taking the
/// window, the microphone and the user's attention.
///
/// A failed session stays seated, so the page can say why, until the next
/// is opened or [close] lets it go.
class CephalonSeat extends Notifier<SeatedCephalon?> {
  CephalonController? _session;

  @override
  SeatedCephalon? build() {
    ref.listen(voiceSeatProvider, (_, voice) {
      if (voice != null) close();
    });
    ref.onDispose(() {
      final session = _session;
      _session = null;
      unawaited(session?.stop());
    });
    return null;
  }

  /// Cephalon over [chatId], or over the new-chat screen for null, whose
  /// chat is made with [meta] on the first words. Done once the session is
  /// on, or has said why it is not.
  Future<void> open(String? chatId, {ChatMeta? meta}) async {
    if (state?.state.isOn ?? false) return;
    await close();
    ref.read(voiceSeatProvider.notifier).close();
    final session = _session = CephalonController(
      ref,
      chatId: chatId,
      meta: meta,
      onChanged: _changed,
    );
    await session.start();
  }

  Future<void> close() {
    final session = _session;
    _session = null;
    state = null;
    return session?.stop() ?? Future.value();
  }

  void _changed(CephalonController session) {
    if (!ref.mounted || session != _session) return;
    // Stopped from outside: the notification, or the driver ending.
    if (session.state.status == CephalonStatus.off) {
      unawaited(close());
      return;
    }
    state = (session: session, state: session.state);
  }
}

final cephalonSeatProvider = NotifierProvider<CephalonSeat, SeatedCephalon?>(
  CephalonSeat.new,
);
