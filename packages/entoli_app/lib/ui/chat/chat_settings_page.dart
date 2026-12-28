import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/model_roles.dart" show defaultRole;
import "../../app/chat_settings_draft.dart";
import "../../app/settings/scope.dart" show SettingsScope;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/model_options.dart"
    show reasoningEffortLabels;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/view/translation.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../settings/llm_settings.dart" show ApproveModeChoice;
import "../settings/scoped.dart";
import "../settings/terminal_settings.dart" show SandboxSettings;
import "../settings/permissions_section.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "../widgets/destructive_button.dart";
import "../widgets/enabled_rows.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "../widgets/temp_chat_ttl_field.dart";
import "../widgets/tristate_choice.dart";
import "../widgets/copyable_row.dart";
import "../widgets/opener_row.dart";
import "../../app/app_items.dart" show AppAction;
import "../../app/devices/chat.dart";
import "../../app/devices/device.dart" show Access;
import "../chat_actions.dart" show shareChat;
import "chat_workspace_page.dart";
import "context_page.dart";
import "widgets/view_only_bar.dart" show DeviceNotice;

/// Open [chatId]'s settings: its title bar and the app's Chat menu.
Future<void> openChatSettings(BuildContext context, String chatId) =>
    openDrawer(context, (_) => ChatSettingsPage(chatId: chatId));

/// The settings a chat not made yet will run under, [onSave] handed them on
/// Save; backed out of, nothing is.
Future<void> openNewChatSettings(
  BuildContext context, {
  required ChatMeta initial,
  required String? project,
  required void Function(ChatMeta meta) onSave,
}) => openDrawer(
  context,
  (_) =>
      NewChatSettingsPage(initial: initial, project: project, onSave: onSave),
);

/// [chatId]'s settings, saved whole by Save; a mirrored chat's are its home
/// device's, read again when it returns.
class ChatSettingsPage extends ConsumerStatefulWidget {
  const ChatSettingsPage({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatSettingsPage> createState() => _ChatSettingsPageState();
}

class _ChatSettingsPageState extends ConsumerState<ChatSettingsPage> {
  ChatSettingsDraft? _draft;
  Object? _failed;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _draft?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final draft = await ref
          .read(chatSettingsEditorProvider)
          .load(widget.chatId);
      if (!mounted) return draft.dispose();
      _draft?.dispose();
      setState(() {
        _draft = draft..addListener(_redraw);
        _failed = null;
      });
    } catch (e) {
      logFailure("chat", "could not read ${widget.chatId}'s settings", e);
      if (mounted) setState(() => _failed = e);
    }
  }

  void _redraw() => setState(() {});

  Future<void> _save(ChatSettingsDraft draft) async {
    setState(() => _saving = true);
    try {
      await guarded(context, () async {
        await ref.read(chatSettingsEditorProvider).save(draft);
        if (mounted) notify(context, context.tr.chat.chatSettingsSaved);
      });
    } finally {
      // A failed write leaves the page up to try again.
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The pages close once the chat is gone: a refused delete leaves this page
  /// up to say so.
  Future<void> _delete() async {
    final editor = ref.read(chatSettingsEditorProvider);
    await guarded(context, () async {
      await editor.delete(widget.chatId);
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final chatId = widget.chatId;
    final chat = ref.watch(deviceChatProvider(chatId));
    final access = ref.watch(chat.access);
    final frozen = access == Access.readOnly;
    final device = chat.runsHere ? null : ref.watch(chat.homeName);
    ref.listen(chat.access, (was, now) {
      // Unsaved edits are not thrown away for a fresh read.
      if (was == Access.readOnly &&
          now == Access.full &&
          !(_draft?.edited ?? false)) {
        _load();
      }
    });
    // Whichever of mirror and copy it now is, permissions and all.
    ref.listen(
      deviceChatProvider(chatId).select((chat) => chat.runsOn),
      (_, _) => _load(),
    );
    final draft = _draft;
    return DiscardGuard(
      edited: () => _draft?.edited ?? false,
      child: Scaffold(
        appBar: PageBar(
          title: tr.chat.chatSettingsTitle,
          actions: [
            // The profile page's Save: off until there is something to
            // save, so an edit shows it is unsaved, and the page stays.
            PageAction.text(
              label: tr.common.save,
              prominent: true,
              onPressed: draft == null || !draft.edited || _saving || frozen
                  ? null
                  : () => _save(draft),
            ),
          ],
        ),
        body: draft == null
            ? Center(
                child: _failed == null
                    ? const CircularProgressIndicator()
                    : Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          tr.chat.couldNotReadTheSettings(error: _failed!),
                        ),
                      ),
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  if (device != null)
                    DeviceNotice(
                      lives: tr.chat.thisChatLivesOnDevice(device: device),
                      deviceName: device,
                      access: access,
                    ),
                  CopyableRow(
                    title: tr.chat.chatId,
                    value: chatId,
                    said: tr.chat.copiedChatId,
                  ),
                  if (!frozen)
                    OpenerRow(
                      icon: Icons.folder_outlined,
                      title: tr.chat.chatWorkspace,
                      onTap: () => openChatWorkspace(
                        context,
                        chatId: chatId,
                        project: draft.project,
                      ),
                    ),
                  OpenerRow(
                    icon: Icons.info_outline,
                    title: tr.models.context,
                    subtitle: tr.chat.whatFillsTheModelsWindow,
                    onTap: () => openContext(
                      context,
                      chatId: chatId,
                      project: draft.project,
                    ),
                  ),
                  if (chat.allows(AppAction.shareChat).isAvailable)
                    Builder(
                      builder: (tile) => OpenerRow(
                        icon: Icons.ios_share,
                        title: tr.common.share,
                        subtitle: tr.chat.aLinkAnyoneCanRead,
                        onTap: () => catchAndSay(context, () async {
                          final state = await ref
                              .read(chatRepositoryProvider)
                              .loadState(chatId);
                          if (state == null || !tile.mounted) return;
                          await shareChat(tile, ref, state);
                        }),
                      ),
                    ),
                  const Divider(),
                  ChatSettingsFields(draft: draft, mirrored: !chat.runsHere),
                  if (!frozen) ...[
                    const Divider(),
                    DestructiveButton(
                      icon: Icons.delete,
                      label: tr.chat.deleteChat,
                      confirmTitle: tr.chat.deleteChatQuestion,
                      confirmMessage: tr.chat.deleteThisChatAndAll,
                      onConfirmed: _delete,
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

/// The settings a chat not made yet will run its first turn under, handed
/// back by Save.
class NewChatSettingsPage extends StatefulWidget {
  const NewChatSettingsPage({
    super.key,
    required this.initial,
    required this.project,
    required this.onSave,
  });

  final ChatMeta initial;
  final String? project;
  final void Function(ChatMeta meta) onSave;

  @override
  State<NewChatSettingsPage> createState() => _NewChatSettingsPageState();
}

class _NewChatSettingsPageState extends State<NewChatSettingsPage> {
  late final _draft = ChatSettingsDraft.newChat(
    widget.initial,
    project: widget.project,
  )..addListener(() => setState(() {}));

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DiscardGuard(
    edited: () => _draft.edited,
    child: Scaffold(
      appBar: PageBar(
        title: context.tr.chat.chatSettingsTitle,
        actions: [
          // Nothing is written: Save hands the draft back and goes.
          PageAction.text(
            label: context.tr.common.save,
            prominent: true,
            onPressed: _draft.edited
                ? () {
                    widget.onSave(_draft.meta);
                    Navigator.of(context).pop();
                  }
                : null,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [ChatSettingsFields(draft: _draft)],
      ),
    ),
  );
}

/// The fields both a chat's page and a new chat's edit share.
class ChatSettingsFields extends ConsumerWidget {
  const ChatSettingsFields({
    super.key,
    required this.draft,
    this.mirrored = false,
  });

  final ChatSettingsDraft draft;

  /// A mirror's providers and project are its home device's, so the rows
  /// that pick from them are left off.
  final bool mirrored;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final at = draft.at;
    final scope = scopeOf(ref, at);
    final origin = draft.origin;
    // What the device the chat runs on does with it is that device's own:
    // read here, changed there.
    final remote = !origin.isHere;
    final memoryOff = scope.own(SettingKeys.memoryOff) == true;
    final keepsNone =
        builtinProjectOf(draft.project)?.memory == MemoryPolicy.off;
    final autoMemory = remote
        ? ref.watch(settingsRepoProvider).appAt(origin).autoMemory
        : ref.watch(appSettingsProvider.select((s) => s.autoMemory));
    final projectMemory = remote
        ? ref
              .watch(settingsRepoProvider)
              .projectAt(origin, project: draft.project)
              .memory
        : ref.watch(
            projectSettingsProvider(draft.project).select((s) => s.memory),
          );
    // Why the chat cannot keep memories whatever it says, if it cannot.
    final takenBy = keepsNone
        ? tr.shell.thisProjectKeepsNoMemories
        : !autoMemory
        ? tr.shell.keepMemoriesIsOffIn
        : projectMemory == Tristate.off
        ? tr.chat.projectMemoryIsOffIn
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!mirrored) ...[
          SectionHeader(tr.chat.model),
          ScopedModel(
            keys: (provider: SettingKeys.provider, model: SettingKeys.model),
            at: at,
            title: tr.chat.llm,
            inherited: modelRoles
                .slotOf(defaultRole)
                .of(ref.watch(resolvedSettingsAtProvider(origin))),
          ),
          ScopedLevels(
            setting: SettingKeys.reasoningEffort,
            at: at,
            title: tr.transcript.thinking,
            stops: reasoningEffortLabels.said(tr),
          ),
          const Divider(),
        ],
        SectionHeader(tr.chat.agent),
        // The running-commands mode, the sandbox and the standing rules are
        // the device the chat runs on to keep: shown as it has them, changed
        // only there.
        EnabledRows(
          enabled: !remote,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ApproveModeChoice(at: at),
              SandboxSettings(at: at),
              PermissionRulesSection(
                at: at,
                readOnly: remote,
                description: tr.settings.standingRulesConsultedBeforeThe,
              ),
            ],
          ),
        ),
        const Divider(),
        SectionHeader(tr.catalog.memory),
        // On stores nothing, the chat following the project, and off stores
        // the off.
        EnabledRows(
          enabled: takenBy == null,
          child: ResettableSwitch(
            title: tr.shell.projectMemory,
            subtitle: takenBy ?? tr.chat.offTheAgentReadsRecalls,
            value: !memoryOff,
            onChanged: (on) =>
                scope.write(SettingKeys.memoryOff, on ? null : true),
            reset: memoryOff
                ? Reset(
                    title: tr.shell.projectMemory,
                    // A project that keeps none has no "on" to go back to.
                    to: TheLevelAbove(
                      whoseSetting(scope.above(SettingKeys.memoryOff)!),
                      keepsNone ? null : tr.shell.on,
                    ),
                    restore: () => scope.write(SettingKeys.memoryOff, null),
                    undo: () => scope.write(SettingKeys.memoryOff, true),
                  )
                : null,
          ),
        ),
        const Divider(),
        SectionHeader(tr.chat.temporaryChat),
        if (draft.pinned)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: mutedParagraph(context, tr.chat.thisChatIsPinnedAnd),
          ),
        EnabledRows(
          enabled: !draft.pinned,
          child: TempChatTtlField(
            label: tr.chat.deleteAfter,
            value: scope.own(SettingKeys.tempChatTtl),
            project: draft.project,
            at: at,
            onChanged: (ttl) => scope.write(SettingKeys.tempChatTtl, ttl),
          ),
        ),
        if (keepsOffline(draft.project)) ...[
          const Divider(),
          SectionHeader(tr.settings.sync),
          _KeepOfflineChoice(scope: scope),
        ],
      ],
    );
  }
}

/// Whether paired devices keep the chat for when its device is away.
class _KeepOfflineChoice extends StatelessWidget {
  const _KeepOfflineChoice({required this.scope});

  final SettingsScope scope;

  @override
  Widget build(BuildContext context) {
    final value = Tristate.of(scope.own(SettingKeys.keepOffline));
    return TristateChoice(
      label: context.tr.chat.keepChatOffline,
      value: value,
      unset: context.tr.common.defaultLabel,
      note: switch (value) {
        Tristate.off => context.tr.chat.keepOfflineOff,
        Tristate.inherit => context.tr.chat.keepOfflineDefault(
          megabytes: SettingKeys.keepOfflineMaxMegabytes,
        ),
        Tristate.on => context.tr.chat.keepOfflineOn,
      },
      onChanged: (picked) => guarded(
        context,
        () => scope.write(SettingKeys.keepOffline, picked.answer),
      ),
    );
  }
}
