import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:uuid/uuid.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show confirm;
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/empty_pane.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/paper_slip.dart";
import "package:entoli_core/view/widgets/side_panel_bars.dart";
import "package:entoli_core/view/widgets/side_panel_frame.dart";

import "../../app/settings/cli_account.dart" show forgetCliEntry;
import "../../app/settings/provider_edit.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart";
import "../widgets/provider_mark.dart";
import "provider_page.dart";
import "provider_picker.dart";

/// The providers editor, open on [provider].
Future<void> editProviders(BuildContext context, LlmProviderConfig provider) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProvidersEditorPage(
          opening: _editOf(_containerOf(context), provider: provider),
        ),
      ),
    );

/// The providers editor, open on a new entry from [preset], none for one
/// typed in by hand. Whether a provider was added while it was open, this
/// one or another: the picker under it stays until one is.
Future<bool> addProvider(BuildContext context, LlmProvider? preset) async {
  final container = _containerOf(context);
  Set<String> ids() => {
    for (final p in container.read(appSettingsProvider).llmProviders) p.id,
  };
  final before = ids();
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ProvidersEditorPage(opening: _editOf(container, preset: preset)),
    ),
  );
  return !before.containsAll(ids());
}

/// [preset]'s page on its own, with no list beside it: the tour's connect,
/// which has it answer new chats at its own defaults. Whether it was saved.
Future<bool> connectProvider(BuildContext context, LlmProvider preset) async {
  // Read now: the page that asked can go away while this one is open, and
  // the save must outlive it.
  final container = _containerOf(context);
  final notifier = container.read(appSettingsProvider.notifier);
  final edit = _editOf(container, preset: preset);
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => DiscardGuard(
        edited: () => edit.edited,
        message: _discardMessage(edit, context.tr),
        child: ProviderPage.of(
          edit,
          onSave: (draft) async {
            await notifier.upsertProvider(
              draft.config,
              setKey: draft.setKey,
              adopt: true,
            );
            if (context.mounted) Navigator.pop(context);
          },
        ),
      ),
    ),
  );
  final saved = _isSaved(container, edit.id);
  if (!saved) {
    await forgetCliEntry(container.read(cliProgramsProvider), edit.id);
  }
  edit.dispose();
  return saved;
}

/// Removes [provider], asked first: the key and a program's sign-in go with
/// it, and neither comes back with a second Add. Whether it went.
Future<bool> removeProvider(
  BuildContext context,
  LlmProviderConfig provider,
) async {
  // Read now: the asker can be rebuilt away while the dialog is open.
  final container = _containerOf(context);
  final tr = context.tr;
  final sure = await confirm(
    context,
    title: tr("Remove {name}?", {"name": provider.displayName}),
    message: provider.api.isCli
        ? tr(
            "Its sign-in on this device goes with it, and anything set to its "
            "models falls back to the default.",
          )
        : providerOf(provider).needsKey
        ? tr(
            "Its saved key goes with it, and anything set to its models falls "
            "back to the default.",
          )
        : tr("Anything set to its models falls back to the default."),
    confirmLabel: context.tr("Remove"),
    destructive: true,
  );
  if (!sure) return false;
  final providers = container
      .read(appSettingsProvider)
      .llmProviders
      .where((p) => p.id != provider.id)
      .toList();
  await container.read(appSettingsProvider.notifier).setProviders(providers);
  return true;
}

/// Whether [config] can answer, as its row says it.
String providerStatusOf(
  WidgetRef ref,
  LlmProviderConfig config,
  Translation tr,
) {
  final environment = ref.read(appSettingsProvider).environment;
  final processEnv = ref.read(processEnvProvider);
  return providerStatus(
    config,
    storedKey: ref.read(appSecretsProvider).providerKey(config.id),
    env: (name) => environment[name] ?? processEnv(name),
    tr: tr,
  );
}

ProviderContainer _containerOf(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false);

bool _isSaved(ProviderContainer container, String id) =>
    container.read(appSettingsProvider).llmProviders.any((p) => p.id == id);

/// An edit of [provider], or of a new entry on [preset], over the settings
/// and the secrets as they stand. A new entry is given its id now: a
/// program's account is kept in a folder named by it, and can be signed in
/// before Save.
ProviderEdit _editOf(
  ProviderContainer container, {
  LlmProviderConfig? provider,
  LlmProvider? preset,
}) => ProviderEdit(
  provider,
  preset: preset,
  id: provider?.id ?? const Uuid().v4(),
  nameTaken: (name) => container
      .read(appSettingsProvider)
      .providerNameTaken(name, exceptId: provider?.id),
  storedKey: provider == null
      ? null
      : container.read(appSecretsProvider).providerKey(provider.id),
);

String _discardMessage(ProviderEdit edit, Translation tr) => edit.adding
    ? tr("This provider is not saved yet.")
    : tr("Throw away these edits?");

/// Every provider in the sidebar, and the one picked open beside it, the
/// way the workspace explorer has its files. A new entry is a row of its
/// own until it is saved, and dropped if it is left unsaved, its program's
/// sign-in with it.
class ProvidersEditorPage extends ConsumerStatefulWidget {
  const ProvidersEditorPage({super.key, required this.opening});

  /// The entry it opens on, which the page owns from then.
  final ProviderEdit opening;

  @override
  ConsumerState<ProvidersEditorPage> createState() =>
      _ProvidersEditorPageState();
}

class _ProvidersEditorPageState extends ConsumerState<ProvidersEditorPage> {
  /// The entry open; null once the open one is removed.
  late ProviderEdit? _edit = widget.opening;

  // Held up front: dispose drops a new entry's folders, and may not read.
  late final ProviderContainer _container;

  @override
  void initState() {
    super.initState();
    _container = _containerOf(context);
  }

  @override
  void dispose() {
    if (_edit case final edit?) _drop(edit);
    super.dispose();
  }

  /// [edit] let go of: a new entry never saved takes its folders with it,
  /// and any sign-in in them.
  void _drop(ProviderEdit edit) {
    if (edit.adding && !_isSaved(_container, edit.id)) {
      unawaited(forgetCliEntry(_container.read(cliProgramsProvider), edit.id));
    }
    edit.dispose();
  }

  /// [next] open in place of what was.
  void _open(ProviderEdit? next) {
    final old = _edit;
    setState(() => _edit = next);
    // After the frame, once the page drawn over it has let it go.
    if (old != null && old != next) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _drop(old));
    }
  }

  /// Whether the open entry may be left: nothing unsaved, or the user says.
  /// Never mid-save, which would drop what is being saved.
  Future<bool> _mayLeave() async {
    final edit = _edit;
    if (edit == null) return true;
    if (edit.saving) return false;
    return !edit.edited ||
        await confirmDiscard(
          context,
          message: _discardMessage(edit, context.tr),
        );
  }

  ProviderEdit _editFor({LlmProviderConfig? provider, LlmProvider? preset}) =>
      _editOf(_container, provider: provider, preset: preset);

  Future<void> _select(LlmProviderConfig provider) async {
    if (provider.id != _edit?.id && await _mayLeave() && mounted) {
      _open(_editFor(provider: provider));
    }
  }

  Future<void> _add() => showProviderPicker(
    context,
    connect: (_, preset) async {
      if (!await _mayLeave() || !mounted) return false;
      _open(_editFor(preset: preset));
      return true;
    },
  );

  bool get _saving => _edit?.saving ?? false;

  void _discard() {
    if (!_saving) _open(null);
  }

  Future<void> _remove(LlmProviderConfig provider) async {
    if (provider.id == _edit?.id && _saving) return;
    if (await removeProvider(context, provider) &&
        mounted &&
        provider.id == _edit?.id) {
      _open(null);
    }
  }

  Future<void> _save(ProviderDraft draft) async {
    await ref
        .read(appSettingsProvider.notifier)
        .upsertProvider(draft.config, setKey: draft.setKey);
    if (!mounted) return;
    final saved = ref
        .read(appSettingsProvider)
        .llmProviders
        .firstWhere((p) => p.id == draft.config.id);
    _open(_editFor(provider: saved));
  }

  /// Out of the editor, once the open entry may be left.
  Future<void> _leave() async {
    if (await _mayLeave() && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final edit = _edit;
    // Asked on every pop rather than held: the page under the open entry
    // changes it without rebuilding this.
    return PopScope(
      canPop: edit == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      // Narrow, the sidebar would repeat the list the editor was opened
      // from, so the open entry is the page and back returns to that list.
      child: SidePanelFrame(
        narrow: const SidePanelNarrow.none(),
        panel: _ProvidersPanel(
          open: edit,
          onSelect: _select,
          onAdd: _add,
          onRemove: _remove,
          onDiscard: _discard,
        ),
        child: edit == null
            ? EmptyPane(
                icon: Icons.cloud_outlined,
                title: context.tr("No provider open"),
                detail: context.tr(
                  "Pick a provider in the sidebar, or add one.",
                ),
              )
            : Builder(
                builder: (context) => ProviderPage.of(
                  edit,
                  key: ObjectKey(edit),
                  onSave: _save,
                  leading:
                      SidePanelFrame.of(context)?.mode ==
                          SidePanelMode.contentAlone
                      ? PageLeading.back
                      : PageLeading.none,
                ),
              ),
      ),
    );
  }
}

/// The editor's sidebar: its header, Add provider under it, and a row per
/// provider with its menu, a new entry's after them. Clear, so it lies on
/// the desk beneath it.
class _ProvidersPanel extends ConsumerWidget {
  const _ProvidersPanel({
    required this.open,
    required this.onSelect,
    required this.onAdd,
    required this.onRemove,
    required this.onDiscard,
  });

  final ProviderEdit? open;
  final ValueChanged<LlmProviderConfig> onSelect;
  final VoidCallback onAdd;
  final ValueChanged<LlmProviderConfig> onRemove;

  /// The new entry dropped.
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(appSettingsProvider).llmProviders;
    final open = this.open;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          children: [
            SidePanelHeader(title: context.tr("Providers")),
            SidePanelBar(
              iconButtons: false,
              actions: [
                PageMenuItem(
                  label: context.tr("Add provider"),
                  icon: Icons.add,
                  onSelected: onAdd,
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                children: [
                  for (final provider in providers)
                    _ProviderRow(
                      title: provider.displayName,
                      subtitle: providerStatusOf(ref, provider, context.tr),
                      mark: providerOf(provider).maker,
                      open: provider.id == open?.id,
                      onTap: () => onSelect(provider),
                      remove: PageMenuItem(
                        label: context.tr("Remove"),
                        icon: Icons.delete_outline,
                        onSelected: () => onRemove(provider),
                      ),
                    ),
                  if (open != null && open.adding)
                    ListenableBuilder(
                      listenable: open,
                      builder: (context, _) => _ProviderRow(
                        title: open.resolvedName.isEmpty
                            ? context.tr("New provider")
                            : open.resolvedName,
                        subtitle: context.tr("Not saved"),
                        mark: open.preset?.maker ?? open.resolvedName,
                        open: true,
                        remove: PageMenuItem(
                          label: context.tr("Discard"),
                          icon: Icons.delete_outline,
                          onSelected: onDiscard,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One provider in the sidebar: its mark, name and status, a slip of paper
/// while it is the one open, and its menu.
class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    required this.title,
    required this.subtitle,
    required this.mark,
    required this.open,
    this.onTap,
    required this.remove,
  });

  final String title;
  final String subtitle;

  /// What its mark is drawn from: the company behind it.
  final String mark;
  final bool open;
  final VoidCallback? onTap;
  final PageMenuItem remove;

  @override
  Widget build(BuildContext context) => PaperSlip(
    raised: open,
    child: ListTile(
      selected: open,
      leading: ProviderMark(mark, radius: 14),
      title: Text(title, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, overflow: TextOverflow.ellipsis),
      trailing: PageMenuButton(
        label: context.tr("More"),
        items: [remove],
        iconSize: 18,
      ),
      onTap: onTap,
    ),
  );
}
