import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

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
import "package:entoli_core/view/workspace/workspace_page.dart";
import "../../app/app_items.dart" show AppAction, onMirror;
import "../chat_actions.dart" show shareChat;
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

/// [chatId]'s settings: what it is and where its files are, the fields, and
/// deleting it; saved whole by Save, which keeps the page up. A mirrored chat's are its home
/// device's, read again when the device comes back and not written while it
/// is away.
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

  /// The pages go first, so nothing is left open on a chat that is gone.
  Future<void> _delete() async {
    final editor = ref.read(chatSettingsEditorProvider);
    Navigator.of(context).popUntil((route) => route.isFirst);
    await guarded(context, () => editor.delete(widget.chatId));
  }

  @override
  Widget build(BuildContext context) {
    final chatId = widget.chatId;
    final device = ref.watch(mirrorHomeProvider(chatId));
    final frozen = device != null && !device.online;
    ref.listen(mirrorHomeProvider(chatId).select((home) => home?.online), (
      was,
      now,
    ) {
      // Unsaved edits are not thrown away for a fresh read.
      if (was == false && now == true && !(_draft?.edited ?? false)) _load();
    });
    final draft = _draft;
    return DiscardGuard(
      edited: () => _draft?.edited ?? false,
      child: Scaffold(
        appBar: PageBar(
          title: context.tr.chat.chatSettingsTitle,
          actions: [
            // The profile page's Save: off until there is something to
            // save, so an edit shows it is unsaved, and the page stays.
            PageAction.text(
              label: context.tr.common.save,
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
                          context.tr.chat.couldNotReadTheSettings(
                            error: _failed!,
                          ),
                        ),
                      ),
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  if (device != null)
                    DeviceNotice(
                      lives: context.tr.chat.thisChatLivesOnDevice(
                        device: device.name,
                      ),
                      deviceName: device.name,
                      online: device.online,
                    ),
                  CopyableRow(
                    title: context.tr.chat.chatId,
                    value: chatId,
                    said: context.tr.chat.copiedChatId,
                  ),
                  if (draft.workspace case final workspace?)
                    OpenerRow(
                      icon: Icons.folder_outlined,
                      title: context.tr.chat.chatWorkspace,
                      onTap: () => openWorkspace(
                        context,
                        root: workspace,
                        title: context.tr.chat.chatWorkspace,
                      ),
                    ),
                  OpenerRow(
                    icon: Icons.info_outline,
                    title: context.tr.models.context,
                    subtitle: context.tr.chat.whatFillsTheModelsWindow,
                    onTap: () => openContext(
                      context,
                      chatId: chatId,
                      project: draft.project,
                    ),
                  ),
                  if (device == null ||
                      onMirror(AppAction.shareChat).isAvailable)
                    Builder(
                      builder: (tile) => OpenerRow(
                        icon: Icons.ios_share,
                        title: context.tr.common.share,
                        subtitle: context.tr.chat.aLinkAnyoneCanRead,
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
                  ChatSettingsFields(
                    draft: draft,
                    mirrored: ref.watch(isMirroredChatProvider(chatId)),
                  ),
                  if (!frozen) ...[
                    const Divider(),
                    DestructiveButton(
                      icon: Icons.delete,
                      label: context.tr.chat.deleteChat,
                      confirmTitle: context.tr.chat.deleteChatQuestion,
                      confirmMessage: context.tr.chat.deleteThisChatAndAll,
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
/// back by Save for the new-chat screen to hold until the chat is made.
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

/// What both a chat's page and a new chat's edit: the model, how long it
/// thinks, how its commands run, its memory and how long it lives.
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
    final at = draft.at;
    final scope = scopeOf(ref, at);
    final memoryOff = scope.own(SettingKeys.memoryOff) == true;
    final keepsNone =
        builtinProjectOf(draft.project)?.memory == MemoryPolicy.off;
    // Why the chat cannot keep memories whatever it says, if it cannot. A
    // mirror's answer is its home device's, which this one cannot read.
    final takenBy = keepsNone
        ? context.tr.shell.thisProjectKeepsNoMemories
        : mirrored
        ? null
        : !ref.watch(appSettingsProvider.select((s) => s.autoMemory))
        ? context.tr.shell.keepMemoriesIsOffIn
        : ref.watch(
                projectSettingsProvider(draft.project).select((s) => s.memory),
              ) ==
              Tristate.off
        ? context.tr.chat.projectMemoryIsOffIn
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!mirrored) ...[
          SectionHeader(context.tr.chat.model),
          ScopedModel(
            keys: (provider: SettingKeys.provider, model: SettingKeys.model),
            at: at,
            title: context.tr.chat.llm,
            nullLabel: defaultOptionLabel.said(context.tr),
            inherited: (
              providerId: scope.root.resolve(SettingKeys.defaultProviderId),
              modelId: scope.root.resolve(SettingKeys.defaultModelId),
            ),
          ),
          ScopedLevels(
            setting: SettingKeys.reasoningEffort,
            at: at,
            title: context.tr.transcript.thinking,
            stops: reasoningEffortLabels.said(context.tr),
          ),
          const Divider(),
        ],
        SectionHeader(context.tr.chat.agent),
        ApproveModeChoice(at: at),
        if (!mirrored) SandboxSettings(at: at),
        const Divider(),
        SectionHeader(context.tr.catalog.memory),
        // On stores nothing, the chat following the project, and off stores
        // the off.
        EnabledRows(
          enabled: takenBy == null,
          child: ResettableSwitch(
            title: context.tr.shell.projectMemory,
            subtitle: takenBy ?? context.tr.chat.offTheAgentReadsRecalls,
            value: !memoryOff,
            onChanged: (on) =>
                scope.write(SettingKeys.memoryOff, on ? null : true),
            reset: memoryOff
                ? Reset(
                    title: context.tr.shell.projectMemory,
                    // A project that keeps none has no "on" to go back to.
                    to: TheLevelAbove(
                      whoseSetting(scope.above(SettingKeys.memoryOff)!),
                      keepsNone ? null : context.tr.shell.on,
                    ),
                    restore: () => scope.write(SettingKeys.memoryOff, null),
                    undo: () => scope.write(SettingKeys.memoryOff, true),
                  )
                : null,
          ),
        ),
        const Divider(),
        SectionHeader(context.tr.chat.temporaryChat),
        if (draft.pinned)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: mutedParagraph(context, context.tr.chat.thisChatIsPinnedAnd),
          ),
        EnabledRows(
          enabled: !draft.pinned,
          child: TempChatTtlField(
            label: context.tr.chat.deleteAfter,
            value: scope.own(SettingKeys.tempChatTtl),
            project: draft.project,
            onChanged: (ttl) => scope.write(SettingKeys.tempChatTtl, ttl),
          ),
        ),
        if (builtinProjectOf(draft.project)?.keepsOffline ?? true) ...[
          const Divider(),
          SectionHeader(context.tr.settings.sync),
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
    final value = switch (scope.own(SettingKeys.keepOffline)) {
      null => Tristate.inherit,
      true => Tristate.on,
      false => Tristate.off,
    };
    return TristateChoice(
      label: context.tr.chat.keepChatOffline,
      value: value,
      unset: context.tr.common.defaultLabel,
      note: switch (value) {
        Tristate.off => context.tr.chat.keepOfflineOff,
        Tristate.inherit => context.tr.chat.keepOfflineDefault,
        Tristate.on => context.tr.chat.keepOfflineOn,
      },
      onChanged: (picked) => guarded(
        context,
        () => scope.write(SettingKeys.keepOffline, switch (picked) {
          Tristate.off => false,
          Tristate.inherit => null,
          Tristate.on => true,
        }),
      ),
    );
  }
}
