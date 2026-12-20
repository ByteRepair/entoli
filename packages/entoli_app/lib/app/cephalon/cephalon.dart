import "dart:async";

import "package:entoli_core/agent/desktop/desk.dart";
import "package:entoli_core/agent/desktop/desk_safety.dart";
import "package:entoli_core/model/desktop/desktop_host.dart";
import "package:entoli_core/model/live_voice.dart" show LiveWork;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/permission.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../devices/chat.dart";
import "../selection.dart";
import "../voice/talk_style.dart";
import "../voice/voice_seat.dart";
import "../voice_controller.dart";

/// Why Cephalon did not start, or that it did.
enum CephalonStart { started, unavailable, needsPermission, needsModels }

/// Cephalon: voice mode at the desk. **It is a voice session** in the style
/// [TalkStyle.desk] makes, so the seat owns it, the dock shows it and Done
/// ends it; what this adds is the window as a bar while it runs, and the
/// shortcut that starts and ends it from any app. On while its session is
/// the seat's.
class Cephalon extends Notifier<bool> {
  VoiceController? _session;

  /// While its session opens, the seat changing is its own doing.
  var _opening = false;

  DesktopHost get _host => ref.read(desktopHostProvider);
  CephalonWindow get _window => ref.read(cephalonWindowProvider);

  /// How tall the bar is: the conversation's last lines, the dock and the
  /// composer.
  static const barHeight = 460.0;

  @override
  bool build() {
    ref.listen(voiceSeatProvider, (_, seated) {
      if (state && !_opening && seated?.session != _session) {
        unawaited(_leave());
      }
    });
    final pressed = _window.shortcutPressed.listen((_) => unawaited(toggle()));
    ref.onDispose(pressed.cancel);
    ref.listen(
      appSettingsProvider.select((s) => s.cephalonShortcut),
      (_, chord) => unawaited(_register(chord)),
      fireImmediately: true,
    );
    return false;
  }

  bool get available => _host.available;

  /// The style its session talks in, as the settings have it now.
  TalkStyle get style =>
      TalkStyle.desk(ref.read(appSettingsProvider).cephalonDriver, _desk);

  Future<CephalonStart> toggle() async {
    if (state) {
      stop();
      return CephalonStart.started;
    }
    return start();
  }

  /// Over the chat on screen, or a new one made on the first words.
  Future<CephalonStart> start() async {
    if (!available) return CephalonStart.unavailable;
    final permissions = await _host.permissions();
    if (!permissions.all) {
      for (final permission in permissions.missing) {
        await _host.request(permission);
      }
      return CephalonStart.needsPermission;
    }
    final style = this.style;
    if (!style.ready(ref)) return CephalonStart.needsModels;
    await _window.enterBar(height: barHeight);
    state = true;
    _opening = true;
    try {
      _session = await ref
          .read(voiceSeatProvider.notifier)
          .open(ref.read(selectedChatIdProvider), style: style);
    } finally {
      _opening = false;
    }
    // Ended while it opened.
    if (ref.read(voiceSeatProvider)?.session != _session) await _leave();
    return CephalonStart.started;
  }

  void stop() => ref.read(voiceSeatProvider.notifier).close();

  Future<void> _leave() async {
    _session = null;
    state = false;
    await _window.leaveBar();
  }

  Future<void> _register(String chord) async {
    try {
      await _window.registerShortcut(chord);
    } on DesktopFailure catch (e) {
      logFailure("cephalon", "the shortcut was not registered", e.message);
    }
  }

  /// The desk one session works at, its actions judged by the app's
  /// classifier against what the user said in the chat.
  LiveWork _desk(Ref ref) {
    final settings = ref.read(appSettingsProvider);
    return Desk(
      ref.read(desktopHostProvider),
      safety: ClassifierSafety(
        ref.read(agentBackendProvider).classifier((
          providerId: settings.classifierProviderId,
          modelId: settings.classifierModelId,
        )),
        () => switch (ref.read(voiceSeatProvider)?.state.chatId) {
          final id? => ClassifierRequest.of(
            asked: Asked.fromLog(
              ref.read(chatViewProvider(id)).chat?.messages ?? const [],
              null,
            ),
          ),
          null => null,
        },
      ),
      onHangUp: stop,
    );
  }
}

final cephalonProvider = NotifierProvider<Cephalon, bool>(Cephalon.new);
