import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:uuid/uuid.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show confirm;
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/empty_pane.dart";
import "package:entoli_core/view/widgets/nav_drawer.dart" show navBreakpoint;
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
        title: _discardTitle,
        message: _discardMessage(edit),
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
  final saved = container
      .read(appSettingsProvider)
      .llmProviders
      .any((p) => p.id == edit.id);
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
  final gone = provider.api.isCli
      ? "Its sign-in on this device goes with it, and anything"
      : providerOf(provider).needsKey
      ? "Its saved key goes with it, and anything"
      : "Anything";
  final sure = await confirm(
    context,
    title: "Remove ${provider.displayName}?",
    message: "$gone set to its models falls back to the default.",
    confirmLabel: "Remove",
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
String providerStatusOf(WidgetRef ref, LlmProviderConfig config) {
  final environment = ref.read(appSettingsProvider).environment;
  final processEnv = ref.read(processEnvProvider);
  return providerStatus(
    config,
    storedKey: ref.read(appSecretsProvider).providerKey(config.id),
    env: (name) => environment[name] ?? processEnv(name),
  );
}

ProviderContainer _containerOf(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false);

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

const _discardTitle = "Discard changes";

String _discardMessage(ProviderEdit edit) =>
    edit.adding ? "This provider is not saved yet." : "Throw away these edits?";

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

  /// Narrow, whether the open entry is in front of the list.
  var _pageShown = true;

  // Read up front: dispose drops a new entry's folders, and may not read.
  late final List<CliProvider> _programs;

  @override
  void initState() {
    super.initState();
    _programs = ref.read(cliProgramsProvider);
  }

  @override
  void dispose() {
    if (_edit case final edit?) _drop(edit);
    super.dispose();
  }

  /// [edit] let go of: a new entry's folders go, and any sign-in in them.
  void _drop(ProviderEdit edit) {
    if (edit.adding) unawaited(forgetCliEntry(_programs, edit.id));
    edit.dispose();
  }

  /// [next] open in place of what was. [kept] where what was is saved, so a
  /// new entry's sign-in stays.
  void _open(ProviderEdit? next, {bool kept = false}) {
    final old = _edit;
    setState(() {
      _edit = next;
      _pageShown = next != null;
    });
    if (old == null || old == next) return;
    // After the frame, once the page drawn over it has let it go.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (kept) {
        old.dispose();
      } else {
        _drop(old);
      }
    });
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
          title: _discardTitle,
          message: _discardMessage(edit),
        );
  }

  ProviderEdit _editFor({LlmProviderConfig? provider, LlmProvider? preset}) =>
      _editOf(_containerOf(context), provider: provider, preset: preset);

  Future<void> _select(LlmProviderConfig provider) async {
    if (provider.id == _edit?.id) return setState(() => _pageShown = true);
    if (await _mayLeave() && mounted) _open(_editFor(provider: provider));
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
    _open(_editFor(provider: saved), kept: true);
  }

  /// Narrow, back from the open entry to the list, its edits discarded.
  Future<void> _hidePage() async {
    final edit = _edit;
    if (edit == null || !await _mayLeave() || !mounted) return;
    if (!edit.edited) return setState(() => _pageShown = false);
    _open(edit.adding ? null : _editFor(provider: edit.provider));
    setState(() => _pageShown = false);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // Measured as the frame measures: narrow, the open entry is a page in
    // front of the list, and back returns to the list through the frame.
    builder: (context, box) => _layout(box.maxWidth < navBreakpoint),
  );

  Widget _layout(bool narrow) {
    final edit = _edit;
    final pageInFront = narrow && edit != null && _pageShown;
    // Asked on every pop rather than held: the page under the open entry
    // changes it without rebuilding this.
    return PopScope(
      canPop: edit == null && !pageInFront,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || pageInFront) return;
        if (await _mayLeave() && mounted) Navigator.of(context).pop();
      },
      child: SidePanelFrame(
        narrow: SidePanelNarrow.page,
        contentShown: edit != null && _pageShown,
        onHideContent: _hidePage,
        panel: _ProvidersPanel(
          open: edit,
          onSelect: _select,
          onAdd: _add,
          onRemove: _remove,
          onShowOpen: () => setState(() => _pageShown = true),
          onDiscard: _discard,
        ),
        child: edit == null
            ? const EmptyPane(
                icon: Icons.cloud_outlined,
                title: "No provider open",
                detail: "Pick a provider in the sidebar, or add one.",
              )
            : ProviderPage.of(
                edit,
                key: ObjectKey(edit),
                onSave: _save,
                leading: narrow ? PageLeading.back : PageLeading.none,
                onBack: narrow ? _hidePage : null,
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
    required this.onShowOpen,
    required this.onDiscard,
  });

  final ProviderEdit? open;
  final ValueChanged<LlmProviderConfig> onSelect;
  final VoidCallback onAdd;
  final ValueChanged<LlmProviderConfig> onRemove;

  /// The new entry tapped: narrow, its page brought back in front.
  final VoidCallback onShowOpen;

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
            const SidePanelHeader(title: "Providers"),
            SidePanelBar(
              // Its one action fits docked, and an icon alone hides it.
              foldLabels: false,
              actions: [
                PageMenuItem(
                  label: "Add provider",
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
                      subtitle: providerStatusOf(ref, provider),
                      mark: providerOf(provider).maker,
                      open: provider.id == open?.id,
                      onTap: () => onSelect(provider),
                      remove: PageMenuItem(
                        label: "Remove",
                        icon: Icons.delete_outline,
                        onSelected: () => onRemove(provider),
                      ),
                    ),
                  if (open != null && open.adding)
                    ListenableBuilder(
                      listenable: open,
                      builder: (context, _) => _ProviderRow(
                        title: open.resolvedName.isEmpty
                            ? "New provider"
                            : open.resolvedName,
                        subtitle: "Not saved",
                        mark: open.preset?.maker ?? open.resolvedName,
                        open: true,
                        onTap: onShowOpen,
                        remove: PageMenuItem(
                          label: "Discard",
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
    required this.onTap,
    required this.remove,
  });

  final String title;
  final String subtitle;

  /// What its mark is drawn from: the company behind it.
  final String mark;
  final bool open;
  final VoidCallback onTap;
  final PageMenuItem remove;

  @override
  Widget build(BuildContext context) => PaperSlip(
    raised: open,
    child: ListTile(
      selected: open,
      leading: ProviderMark(mark, radius: 14),
      title: Text(title, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, overflow: TextOverflow.ellipsis),
      trailing: PageMenuButton(label: "More", items: [remove], iconSize: 18),
      onTap: onTap,
    ),
  );
}
