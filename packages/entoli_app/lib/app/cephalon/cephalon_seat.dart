import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/log.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../voice/voice_seat.dart";
import "cephalon_controller.dart";
import "cephalon_errors.dart";

export "cephalon_controller.dart";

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
    close();
    ref.read(voiceSeatProvider.notifier).close();
    final session = _session = CephalonController(
      ref,
      chatId: chatId,
      meta: meta,
      onChanged: _changed,
    );
    await session.start();
  }

  void close() {
    final session = _session;
    _session = null;
    state = null;
    if (session != null) unawaited(session.stop());
  }

  /// Tries [shortcut], the platform's own for null, with the system: a
  /// session running keeps it, otherwise it was only a try. What refused it,
  /// where it was refused.
  Future<Phrase?> tryShortcut(String? shortcut) async {
    final hotkey = ref.read(cephalonProvider).hotkey;
    if (hotkey == null) return null;
    final running = state?.state.isOn ?? false;
    try {
      await hotkey.register(shortcut ?? hotkey.fallback);
      if (!running) await hotkey.unregister();
      return null;
    } catch (e) {
      // A refused try may have let go of the session's own.
      if (running) await _restore(hotkey);
      return cephalonFailure(e);
    }
  }

  Future<void> _restore(CephalonHotkey hotkey) async {
    final saved =
        ref.read(appSettingsProvider).cephalonHotkey ?? hotkey.fallback;
    try {
      await hotkey.register(saved);
    } catch (e) {
      logFailure("cephalon", "the shortcut $saved was not taken back", e);
    }
  }

  void _changed(CephalonController session) {
    if (!ref.mounted || session != _session) return;
    // Stopped from outside: the notification, or the driver ending.
    if (session.state.status == CephalonStatus.off) return close();
    state = (session: session, state: session.state);
  }
}

final cephalonSeatProvider = NotifierProvider<CephalonSeat, SeatedCephalon?>(
  CephalonSeat.new,
);
