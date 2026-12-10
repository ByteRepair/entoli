import "package:flutter/foundation.dart" show ChangeNotifier;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/attachment_picker.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;

import "../providers.dart";
import "chat_controller.dart";
import "composer.dart";
import "devices/chat.dart";
import "mirror_controller.dart" show Undelivered;

/// One chat's composer apart from how it is drawn: the words, and what they
/// are sent with. Kept while something reads it.
class ChatSession {
  ChatSession(this._ref, this.chatId) {
    text = _ref.read(composerTextProvider)();
    composer = ComposerModel(
      text,
      pick: (kind) => pickAttachments(_ref.read(filePickerProvider), kind),
      camera: _ref.read(filePickerProvider).canTakePhoto,
    );
  }

  final Ref _ref;
  final String chatId;

  /// The composer's words, and the model over them.
  late final ComposerText text;
  late final ComposerModel composer;

  /// [text] sent into [driver]'s turn, or queued after it. Something said
  /// over a browser upload waiting on the user is their answer to it: the
  /// chooser is cancelled, as dismissing its dialog would, and the agent is
  /// told. A message a paired device did not take is told to [say].
  Future<void> send(
    TurnDriver driver,
    String text,
    List<Attachment> attachments, {
    bool queue = false,
    required void Function(String message) say,
  }) async {
    final browser = _ref.read(agentBrowserProvider);
    if (browser.available && browser.configured) {
      browser
          .tab(chatId)
          .cancelUpload(
            why: "The user sent a message instead of choosing a file.",
          );
    }
    try {
      await driver.send(text, attachments: attachments, queue: queue);
    } on Undelivered catch (e) {
      say(e.message);
    }
  }

  /// What stands where the composer goes for [view], driven through
  /// [driver], what it depends on watched through [reader]. Bound to the
  /// turn: Send and Queue, Stop, the steer rule, voice mode, and the
  /// project the menus offer. [say] is told what did not get through,
  /// [openVoice] opens voice mode on this chat, and [sent] runs before each
  /// send, for a page that follows the reply.
  ComposerSlot slot(
    SettingReader reader,
    ChatViewState view,
    TurnDriver? driver, {
    required void Function(String message) say,
    required void Function() openVoice,
    void Function()? sent,
  }) {
    final chat = view.chat;
    final DeviceChat(:runsHere, :runsOn) = _ref.read(
      deviceChatProvider(chatId),
    );
    if (chat == null || driver == null) return const ComposerViewOnly();
    // A mirror's is its home device's to enable, which its bar says.
    if (chat.state.imported) return const ComposerImported();
    if (runsHere && !reader.watch(setupCompleteProvider(chat.state.project))) {
      return const ComposerNeedsSetup();
    }
    if (view.roomPhase == RoomPhase.waitingOnYou) {
      return const ComposerAnswering();
    }
    final project = chat.state.project;
    final config = _ref.read(appConfigProvider);
    Future<void> go(String text, List<Attachment> files, {bool queue = false}) {
      sent?.call();
      return send(driver, text, files, queue: queue, say: say);
    }

    return ComposerReady(
      ComposerBinding(
        agentSpeaking: view.roomPhase == RoomPhase.agentSpeaking,
        onSend: go,
        onQueue: (text, files) => go(text, files, queue: true),
        steers: driver.steers,
        onAbort: driver.abort,
        project: project,
        device: runsOn,
        // A mirror's voice, and its files, are its home device's.
        onVoice: runsHere ? openVoice : null,
        workspace: runsHere
            ? config.workspaceDir(chatId, project: project)
            : null,
        workspaceHome: runsHere
            ? config.projectWorkspaceDir(project: project)
            : null,
      ),
    );
  }

  void dispose() {
    composer.dispose();
    if (text case final ChangeNotifier field) field.dispose();
  }
}

/// The session of [chatId], while anything reads it.
final chatSessionProvider = Provider.autoDispose.family<ChatSession, String>((
  ref,
  chatId,
) {
  final session = ChatSession(ref, chatId);
  ref.onDispose(session.dispose);
  return session;
});
