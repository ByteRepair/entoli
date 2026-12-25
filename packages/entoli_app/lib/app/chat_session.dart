import "dart:async";

import "package:flutter/foundation.dart" show ChangeNotifier;
import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/model/server_prompts.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/turn_driver.dart";

import "../providers.dart";
import "composer.dart";
import "devices/chat.dart";
import "mirror_controller.dart" show Undelivered;
import "session_composer.dart";

/// One chat's composer apart from how it is drawn: the words, and what they
/// are sent with. Kept while something reads it.
class ChatSession {
  ChatSession(this._ref, this.chatId) {
    text = _ref.read(composerTextProvider)();
    composer = sessionComposer(_ref, text);
    unawaited(_restoreDraft());
  }

  final Ref _ref;
  final String chatId;

  late final ComposerText text;
  late final ComposerModel composer;

  late final _repo = _ref.read(chatRepositoryProvider);

  /// What `state.json` held when this session opened, so leaving without
  /// changing the composer does not write it again.
  Draft? _savedDraft;
  bool _draftLoaded = false;
  bool _sent = false;
  bool _disposed = false;

  Draft _currentDraft() =>
      (text: text.message, attachments: composer.attachments);

  Future<void> _restoreDraft() async {
    try {
      final saved = await _repo.loadDraft(chatId);
      _draftLoaded = true;
      if (_disposed || _sent || saved == null || composer.worthSending) return;
      _savedDraft = saved;
      composer.restore(saved);
    } catch (e) {
      _draftLoaded = true;
      logFailure("draft", "could not read $chatId's draft", e);
    }
  }

  /// Put what the composer holds into `state.json`, before the session's field
  /// is disposed with it.
  Future<void> _saveDraft() async {
    final draft = _currentDraft();
    final empty = draft.text.isEmpty && draft.attachments.isEmpty;
    // A session left before its draft was read must not clear what it has not
    // read yet.
    if (!_draftLoaded && empty) return;
    if (_draftLoaded && sameDraft(draft, _savedDraft)) return;
    try {
      await _repo.setDraft(chatId, draft);
      _savedDraft = draft;
    } catch (e) {
      logFailure("draft", "could not save $chatId's draft", e);
    }
  }

  /// A message sent empties the composer, and so the draft with it.
  Future<void> _clearDraft() async {
    const empty = (text: "", attachments: <Attachment>[]);
    try {
      await _repo.setDraft(chatId, empty);
      _savedDraft = empty;
    } catch (e) {
      logFailure("draft", "could not clear $chatId's draft", e);
    }
  }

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
    _sent = true;
    unawaited(_clearDraft());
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
    } on UnsentPrompt catch (e) {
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
    final on = _ref.read(deviceChatProvider(chatId));
    if (chat == null || driver == null) return const ComposerViewOnly();
    // A mirror's is its home device's to enable, which its bar says.
    if (chat.state.imported) return const ComposerImported();
    if (view.roomPhase == RoomPhase.waitingOnYou) {
      return const ComposerAnswering();
    }
    final project = chat.state.project;
    final workspace = on.workspace(project: project);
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
        device: on.runsOn,
        // A mirror's voice, and its files, are its home device's.
        onVoice: on.runsHere ? openVoice : null,
        workspace: workspace?.own,
        workspaceHome: workspace?.home,
      ),
    );
  }

  void dispose() {
    _disposed = true;
    unawaited(_saveDraft());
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
