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
    place = ValueNotifier(_ref.read(selectedProjectProvider));
    _ref.listen(selectedProjectProvider, (_, at) {
      place.value = at;
      _settle();
    });
    _ref.listen(shownProjectProvider, (_, _) => _settle());
    _ref.listen(syncPeersProvider, (_, _) {
      if (place.value.device != null) _settle();
    });
    _settle();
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

  /// Picks an online copy of the shown project. A copy the listing has since
  /// dropped, or a device that went away while the menu was open, is refused.
  void pick(ProjectRef at) {
    if (!_ref.read(shownProjectProvider).holds(at) || !_online(at)) return;
    place.value = at;
  }

  /// Keeps [place] on a copy the listing offers whose device is online: a
  /// group's home may be a device that is away, and a device going away leaves
  /// its copy listed only for the chats kept here.
  void _settle() {
    final group = _ref.read(shownProjectProvider);
    final at = place.value;
    if (group.holds(at) && _online(at)) return;
    ProjectRef? next;
    for (final copy in group.places) {
      if (_online(copy)) {
        next = copy;
        break;
      }
    }
    place.value = next ?? (group.holds(at) ? at : group.home);
  }

  bool _online(ProjectRef at) =>
      _ref.read(_ref.read(projectProvider(at)).device.online);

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
