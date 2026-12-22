import "package:flutter/foundation.dart" show ChangeNotifier, ValueNotifier;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart" show syncPeersProvider;
import "composer.dart";
import "devices/project.dart";
import "project_groups.dart";
import "selection.dart";
import "session_composer.dart";

class NewChatSession {
  NewChatSession(this._ref) {
    text = _ref.read(composerTextProvider)();
    composer = sessionComposer(_ref, text);
    final selected = _ref.read(selectedProjectProvider);
    final group = _ref.read(shownProjectProvider);
    place = ValueNotifier(group.holds(selected) ? selected : group.home);
    _ref.listen(selectedProjectProvider, (_, at) {
      final group = _ref.read(shownProjectProvider);
      place.value = group.holds(at) ? at : group.home;
    });
    _ref.listen(shownProjectProvider, (_, group) {
      if (!group.holds(place.value)) place.value = group.home;
    });
    // A device that goes away takes its copy with it, or leaves it here only
    // for its kept chats; either way a chat cannot be made there until it is
    // back.
    _ref.listen(syncPeersProvider, (_, _) {
      final group = _ref.read(shownProjectProvider);
      final at = place.value;
      if (group.home.device == null &&
          at.device != null &&
          !_ref.read(_ref.read(projectProvider(at)).device.online)) {
        place.value = group.home;
      }
    });
    _ref.listen(newChatPromptProvider, (_, prompt) {
      if (prompt == null) return;
      text.edit(prompt, prompt.length);
      // Cleared after the listener: a provider is not written while one
      // notifies.
      Future(() => _ref.read(newChatPromptProvider.notifier).set(null));
    }, fireImmediately: true);
  }

  final Ref _ref;

  late final ComposerText text;
  late final ComposerModel composer;

  /// Where this screen's chat is made: the sidebar's project, or another
  /// device's copy of it picked here. Session state because combined view
  /// snaps the selection to the group's home.
  late final ValueNotifier<ProjectRef> place;

  /// What the chat this screen makes will run its first turn under. Dies with
  /// the screen: armed app-wide it would land on whatever chat was made next,
  /// from anywhere.
  final meta = ValueNotifier<ChatMeta>(ChatMeta());

  /// A chat being made on a paired device, until it has answered.
  final starting = ValueNotifier<bool>(false);

  /// One that could not be made puts the message back, since the composer has
  /// already cleared itself, and tells [say].
  Future<void> send(
    String said,
    List<Attachment> attachments, {
    required void Function(String message) say,
  }) async {
    starting.value = true;
    final made = await _ref
        .read(projectProvider(place.value))
        .startChat(said, attachments: attachments, meta: meta.value);
    starting.value = false;
    if (!made) {
      text.edit(said, said.length);
      say(_ref.read(translationProvider).shell.couldNotStartAChat);
    }
  }

  /// A paired device's project has its voice on that device.
  ComposerSlot slot(
    SettingReader reader,
    ProjectRef at, {
    required void Function(String message) say,
    required void Function(ChatMeta meta) startVoice,
  }) {
    if (starting.value) return const ComposerStarting();
    void go(String said, List<Attachment> files) => send(said, files, say: say);
    final project = reader.watch(projectProvider(at));
    if (!reader.watch(project.device.online)) return const ComposerViewOnly();
    return ComposerReady(
      ComposerBinding(
        agentSpeaking: false,
        onSend: go,
        project: at.project,
        device: at.device,
        onVoice: project.startsHere ? () => startVoice(meta.value) : null,
      ),
    );
  }

  void dispose() {
    composer.dispose();
    place.dispose();
    meta.dispose();
    starting.dispose();
    if (text case final ChangeNotifier field) field.dispose();
  }
}

final newChatSessionProvider = Provider.autoDispose<NewChatSession>((ref) {
  final session = NewChatSession(ref);
  ref.onDispose(session.dispose);
  return session;
});
