import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/transcript/translation.dart";

import "../../providers.dart";
import "chat.dart";
import "../remote_projects.dart" show remoteLabel;
import "../selection.dart";
import "../settings/confinement.dart";
import "device.dart";

/// A project, the same to everything that shows or changes one whichever
/// device it is on. [projectProvider] is the one place that tells the two
/// apart.
abstract class Project {
  Project(this._ref, this.at);

  final Ref _ref;
  final ProjectRef at;

  /// Null is its device's default project.
  String? get name => at.project;

  Device get device => _ref.read(deviceProvider(at.device));

  /// Whether its files are on this machine, to open and to edit.
  bool get filesHere;

  /// Whether a chat started in it is started here: a paired device's is made
  /// there, so voice mode cannot speak to it from this one.
  bool get startsHere;

  /// The pages it has beside its chats. The default project has no settings
  /// page; a built-in has what its spec says.
  bool get hasWorkspace =>
      filesHere && (builtinProjectOf(name)?.sharedWorkspace ?? true);

  /// Which memories its chats keep: none, its device's default project's, or
  /// its own. A built-in that withholds them says so in its spec.
  late final ProviderListenable<Tristate> memoryMode = settings.select(
    (s) => builtinProjectOf(name)?.memory == MemoryPolicy.off
        ? Tristate.off
        : s.memory,
  );

  /// Whether it keeps memories at all, its own or its device's default
  /// project's.
  late final ProviderListenable<bool> hasMemories = memoryMode.select(
    (memory) => memory != Tristate.off,
  );

  bool get hasSettings => projectHasSettingsPage(name);

  ProviderListenable<String> get label;

  /// Whether Omada runs in it.
  ProviderListenable<bool> get omada;

  /// Whether it is here to show.
  ProviderListenable<bool> get loaded;

  /// Whether it is known to have been deleted.
  ProviderListenable<bool> get gone;

  /// What of its settings can be changed now.
  ProviderListenable<Access> get access;

  NotifierProvider<ProjectSettingsNotifier, ProjectSettings> get settings;

  /// What [settings] inherit from: its own device's.
  ProviderListenable<AppSettings> get appSettings;

  /// Whether its device keeps the memories [settings] ask for.
  ProviderListenable<bool> get keepsMemories;

  /// Its skills and agents.
  ProviderListenable<PromptLibrary> get library;

  Memories get memories;

  /// Whether its device enforces the sandbox, which its settings offer
  /// controls over.
  ProviderListenable<bool> get sandboxed;

  /// What the new-chat screen asks in it, empty for nothing.
  ProviderListenable<String> get question;

  /// How many chats it holds, as the lists stand.
  ProviderListenable<int> get chatCount;

  /// [chatCount] once the list has been read.
  Future<int> countChats();

  /// Starts a chat with [text] and selects it. False where none was made.
  Future<bool> startChat(
    String text, {
    List<Attachment> attachments = const [],
    ChatMeta? meta,
  });

  /// Deletes it and its chats, leaving it for its device's default project
  /// where it was the one shown. False where it was not deleted.
  Future<bool> delete();

  void _leave() {
    if (_ref.read(selectedProjectProvider) == at) {
      _ref.read(selectedProjectProvider.notifier).switchTo((
        device: at.device,
        project: null,
      ));
    }
  }
}

class LocalProject extends Project {
  LocalProject(super.ref, super.at);

  @override
  bool get filesHere => true;

  @override
  bool get startsHere => true;

  @override
  late final label = Provider(
    (ref) => projectName(ref.watch(translationProvider), name),
  );

  @override
  ProviderListenable<bool> get omada => omadaOnProvider(name);

  @override
  late final loaded = constant(true);

  @override
  late final gone = constant(false);

  @override
  late final access = constant(Access.full);

  @override
  NotifierProvider<ProjectSettingsNotifier, ProjectSettings> get settings =>
      projectSettingsProvider(name);

  @override
  ProviderListenable<AppSettings> get appSettings => appSettingsProvider;

  @override
  ProviderListenable<bool> get keepsMemories =>
      appSettingsProvider.select((s) => s.autoMemory);

  @override
  ProviderListenable<PromptLibrary> get library => promptLibraryProvider(name);

  @override
  Memories get memories {
    final config = _ref.read(appConfigProvider);
    // Shared keeps no store of its own: the default project's answers for it,
    // the way its turns resolve it; off keeps its own unused store rather than
    // the shared one.
    final owner = memoryOwner(name, _ref.read(memoryMode));
    return MemoryStore(config.fs, config.memoryDir(project: owner));
  }

  @override
  ProviderListenable<bool> get sandboxed => sandboxSupportedProvider;

  @override
  ProviderListenable<String> get question => emptyChatQuestionProvider(name);

  @override
  ProviderListenable<int> get chatCount =>
      chatListProvider.select((chats) => _countIn(chats.value ?? const []));

  @override
  Future<int> countChats() async =>
      _countIn(await _ref.read(chatListProvider.future));

  int _countIn(List<ChatState> chats) =>
      chats.where((c) => c.project == name).length;

  /// The turn is not awaited: the page arrives on the message rather than
  /// after the reply.
  @override
  Future<bool> startChat(
    String text, {
    List<Attachment> attachments = const [],
    ChatMeta? meta,
  }) async {
    final id = await _ref
        .read(selectedChatIdProvider.notifier)
        .create(at, meta: meta);
    if (id == null) return false;
    unawaited(
      _ref
          .read(heldChatProvider(id))
          .hosted
          .send(text, attachments: attachments),
    );
    return true;
  }

  /// What still names it goes too: left written down, a project made again
  /// under the name would pick it up.
  @override
  Future<bool> delete() async {
    final name = this.name!;
    await _ref.read(chatRepositoryProvider).deleteProject(name);
    _leave();
    if (_ref.read(appSettingsProvider).assistantProject == name) {
      await _ref.read(appSettingsProvider.notifier).setAssistantProject(null);
    }
    await _ref
        .read(linkedInstructionsStoreProvider)
        .update((l) => l.withoutProject(name));
    _ref.invalidate(projectSettingsProvider(name));
    _ref.invalidate(projectListProvider);
    return true;
  }
}

/// A project on a paired device: read from there and written there.
class PeerProject extends Project {
  PeerProject(super.ref, super.at);

  String get deviceId => at.device!;

  @override
  bool get filesHere => false;

  @override
  bool get startsHere => false;

  @override
  late final ProviderListenable<String> label = Provider(
    (ref) => remoteLabel(
      ref.watch(translationProvider),
      ref.watch(syncPeersProvider.select((peers) => peers[deviceId]?.name)) ??
          deviceId,
      name,
    ),
  );

  @override
  ProviderListenable<bool> get omada => remoteChatsProvider.select(
    (chats) => chats.any((chat) => chat.project == at && chat.omada),
  );

  @override
  ProviderListenable<bool> get loaded =>
      remoteProjectProvider(at).select((p) => p != null);

  @override
  ProviderListenable<bool> get gone => deviceProjectsProvider.select(
    (listed) => switch (listed[deviceId]) {
      null => false,
      final named => !everyProject(named).contains(name),
    },
  );

  @override
  late final ProviderListenable<Access> access = Provider((ref) {
    if (ref.watch(device.online)) return Access.full;
    // With any chat of it kept here come the settings the two share.
    final kept = ref.watch(
      remoteChatsProvider.select(
        (chats) => chats.any((chat) => chat.kept && chat.project == at),
      ),
    );
    return kept ? Access.sharedOnly : Access.readOnly;
  });

  @override
  NotifierProvider<ProjectSettingsNotifier, ProjectSettings> get settings =>
      remoteProjectSettingsProvider(at);

  @override
  ProviderListenable<AppSettings> get appSettings =>
      appSettingsAtProvider(SettingsOrigin.device(deviceId));

  /// Its device's switch, as the replica of its app settings last said.
  @override
  late final ProviderListenable<bool> keepsMemories = appSettingsAtProvider(
    SettingsOrigin.device(deviceId),
  ).select((s) => s.autoMemory);

  @override
  ProviderListenable<PromptLibrary> get library => remoteProjectProvider(
    at,
  ).select((p) => p?.library ?? PromptLibrary.empty);

  @override
  Memories get memories => _ref.read(syncHubProvider).memoriesOf(at);

  /// A device that has not said, a build from before it did, keeps its
  /// controls.
  @override
  ProviderListenable<bool> get sandboxed =>
      remoteProjectProvider(at).select((p) => p?.sandboxed ?? true);

  @override
  late final ProviderListenable<String> question = Provider.autoDispose(
    (ref) =>
        emptyChatQuestionFor(
          ref.watch(translationProvider),
          name,
          description: ref.watch(
            remoteProjectSettingsProvider(at).select((s) => s.description),
          ),
        ) ??
        "",
  );

  @override
  ProviderListenable<int> get chatCount => remoteChatsProvider.select(
    (chats) => chats.where((chat) => chat.project == at).length,
  );

  @override
  Future<int> countChats() async => _ref.read(chatCount);

  /// Made there, which runs the turn: this device follows it.
  @override
  Future<bool> startChat(
    String text, {
    List<Attachment> attachments = const [],
    ChatMeta? meta,
  }) async {
    final reply = await _ref
        .read(syncHubProvider)
        .startRemoteChat(at, text, meta: meta, attachments: attachments);
    final id = reply?.chatId;
    if (id == null) return false;
    _ref.read(selectedChatIdProvider.notifier).select(id);
    return true;
  }

  @override
  Future<bool> delete() async {
    final deleted = await _ref
        .read(syncHubProvider)
        .deleteRemoteProject(deviceId, name!);
    if (deleted) _leave();
    return deleted;
  }
}

final projectProvider = Provider.family<Project, ProjectRef>(
  (ref, at) => at.device == null ? LocalProject(ref, at) : PeerProject(ref, at),
);

/// What a menu offers in a project, its own overrides included. Auto-disposed,
/// so a paired device's project is followed only while the menu is up.
final completionsProvider = Provider.autoDispose
    .family<
      List<CompletionOption>,
      ({ProjectRef project, CompletionKind kind})
    >(
      (ref, spec) => ref
          .watch(ref.watch(projectProvider(spec.project)).library)
          .options(spec.kind),
    );
