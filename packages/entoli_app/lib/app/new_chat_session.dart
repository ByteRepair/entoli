import "dart:async";

import "package:collection/collection.dart";
import "package:flutter/foundation.dart"
    show ChangeNotifier, Listenable, ValueNotifier;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart" show syncPeersProvider;
import "composer.dart";
import "devices/device.dart";
import "devices/project.dart";
import "new_chat_draft.dart";
import "project_groups.dart";
import "selection.dart";
import "session_composer.dart";

class NewChatSession {
  NewChatSession(this._ref) {
    text = _ref.read(composerTextProvider)();
    composer = sessionComposer(_ref, text);
    place = ValueNotifier(_ref.read(selectedProjectProvider));
    // The pick rather than the selection: `placeSelectedProjectProvider` may
    // replace the project within the notification, and only the value the
    // selection settles on is the sidebar's.
    _ref.listen(
      projectPicksProvider,
      (_, _) => _follow(_ref.read(selectedProjectProvider)),
    );
    _ref.listen(shownProjectProvider, (_, _) => _settle());
    _ref.listen(syncPeersProvider, (_, _) => _settle());
    _settle();
    _draftNotifier = _ref.read(newChatDraftProvider.notifier);
    place.addListener(_publishDraft);
    meta.addListener(_publishDraft);
    _publishDraft();
    _ref.listen(newChatPromptProvider, (_, prompt) {
      if (prompt == null) return;
      text.edit(prompt, prompt.length);
      // Cleared after the listener: a provider is not written while one
      // notifies.
      Future(() => _ref.read(newChatPromptProvider.notifier).set(null));
    }, fireImmediately: true);
    unawaited(_restoreDraft());
  }

  final Ref _ref;

  late final ComposerText text;
  late final ComposerModel composer;

  late final _draftStore = _ref.read(newChatDraftStoreProvider);
  Draft? _savedDraft;
  bool _draftLoaded = false;
  bool _sent = false;
  bool _disposed = false;

  Draft _currentDraft() =>
      (text: text.message, attachments: composer.attachments);

  Future<void> _restoreDraft() async {
    try {
      final saved = await _draftStore.load();
      _draftLoaded = true;
      if (_disposed || _sent || saved == null || composer.worthSending) return;
      _savedDraft = saved;
      composer.restore(saved);
    } catch (e) {
      _draftLoaded = true;
      logFailure("draft", "could not read the new-chat draft", e);
    }
  }

  Future<void> _saveDraft() async {
    final draft = _currentDraft();
    final empty = draft.text.isEmpty && draft.attachments.isEmpty;
    // A session left before its draft was read must not clear what it has not
    // read yet.
    if (!_draftLoaded && empty) return;
    if (_draftLoaded && sameDraft(draft, _savedDraft)) return;
    try {
      await _draftStore.save(draft);
      _savedDraft = draft;
    } catch (e) {
      logFailure("draft", "could not save the new-chat draft", e);
    }
  }

  Future<void> _clearDraft() async {
    const empty = (text: "", attachments: <Attachment>[]);
    try {
      await _draftStore.save(empty);
      _savedDraft = empty;
    } catch (e) {
      logFailure("draft", "could not clear the new-chat draft", e);
    }
  }

  /// Where this screen's chat is made: the sidebar's project, or another
  /// device's copy of it picked here. Session state because combined view
  /// snaps the selection to the group's home.
  late final ValueNotifier<ProjectRef> place;

  /// What the screen rebuilds on: a chat being made, and where it will be
  /// made.
  late final Listenable changes = Listenable.merge([starting, place]);

  /// Picks an online copy of the shown project. A copy the listing has since
  /// dropped, or a device that went away while the menu was open, is refused.
  void pick(ProjectRef at) {
    if (!_offered(_ref.read(shownProjectProvider), at)) return;
    place.value = at;
  }

  /// Follows the sidebar to [at], keeping the place on a copy a chat can be
  /// made on where that one cannot.
  void _follow(ProjectRef at) {
    place.value = at;
    if (!_online(at)) _settle();
  }

  /// Keeps [place] on a copy the listing offers whose device is online: a
  /// group's home may be a device that is away, and a device going away leaves
  /// its copy listed only for the chats kept here.
  void _settle() {
    final group = _ref.read(shownProjectProvider);
    final places = group.places;
    final at = place.value;
    if (_offered(group, at)) return;
    place.value =
        places.firstWhereOrNull(_online) ??
        (places.contains(at) ? at : group.home);
  }

  bool _offered(ProjectGroup group, ProjectRef at) =>
      group.holds(at) && _online(at);

  bool _online(ProjectRef at) =>
      _ref.read(_ref.read(deviceProvider(at.device)).online);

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
    _sent = true;
    starting.value = true;
    final made = await _ref
        .read(projectProvider(place.value))
        .startChat(said, attachments: attachments, meta: meta.value);
    starting.value = false;
    if (!made) {
      text.edit(said, said.length);
      say(_ref.read(translationProvider).shell.couldNotStartAChat);
      unawaited(_saveDraft());
      return;
    }
    unawaited(_clearDraft());
  }

  /// A paired device's project has its voice on that device.
  ComposerSlot slot(
    SettingReader reader,
    ProjectRef at, {
    required void Function(String message) say,
    required void Function() startVoice,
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
        onVoice: project.startsHere ? startVoice : null,
      ),
    );
  }

  late final NewChatDraftNotifier _draftNotifier;

  /// What [newChatDraftProvider] keeps of this session to know whose draft it
  /// holds: the session itself is not kept alive by an app-lifetime provider.
  final _token = Object();

  /// Tells [newChatDraftProvider] where the chat goes and what it is made
  /// under, after the providers that made or moved them are done: one provider
  /// may not write another while it is building or notifying.
  void _publishDraft() => Future.microtask(() {
    if (_ref.mounted) {
      _draftNotifier.set(_token, (place: place.value, meta: meta.value));
    }
  });

  void dispose() {
    _disposed = true;
    unawaited(_saveDraft());
    place.removeListener(_publishDraft);
    meta.removeListener(_publishDraft);
    // After the life-cycle callback: a provider may not be written inside one.
    Future.microtask(() => _draftNotifier.clear(_token));
    composer.dispose();
    place.dispose();
    meta.dispose();
    starting.dispose();
    if (text case final ChangeNotifier field) field.dispose();
  }
}

/// Where the new-chat screen would make its chat, and the settings it would
/// make it with, for what reads them without keeping the session alive: the
/// menus, which leave Voice Mode off where that chat would run on another
/// device, and voice mode, which makes its chat there. Null while that screen
/// is not up.
typedef NewChatDraft = ({ProjectRef place, ChatMeta meta});

class NewChatDraftNotifier extends Notifier<NewChatDraft?> {
  @override
  NewChatDraft? build() => null;

  Object? _owner;

  void set(Object owner, NewChatDraft draft) {
    if (!ref.mounted) return;
    _owner = owner;
    state = draft;
  }

  /// Only the owner's draft is cleared: a screen coming up may set its own
  /// before the one it replaces has let go.
  void clear(Object owner) {
    if (!ref.mounted || _owner != owner) return;
    _owner = null;
    state = null;
  }
}

final newChatDraftProvider =
    NotifierProvider<NewChatDraftNotifier, NewChatDraft?>(
      NewChatDraftNotifier.new,
    );

final newChatSessionProvider = Provider.autoDispose<NewChatSession>((ref) {
  final session = NewChatSession(ref);
  ref.onDispose(session.dispose);
  return session;
});
