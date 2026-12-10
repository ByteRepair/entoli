import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show confirm;
import "package:entoli_core/view/widgets/busy.dart" show BusyBar;
import "package:entoli_core/view/widgets/notice.dart" show say;
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/providers/provider.dart" show LlmProvider;
import "package:entoli_core/view/translation.dart";

import "../../app/custom_model.dart" show customModelDraft, pickerProviders;
import "../../core/l10n/phrases.dart";
import "custom_model_page.dart";
import "../../app/model_picker.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../app/model_role.dart";
import "../../providers.dart";
import "catalog.dart" show InfoTag;
import "provider_mark.dart";
import "search_field.dart";
import "toggle_chip.dart";
export "../../app/model_picker.dart" show CatalogEntry, catalogEntries;
export "../../app/model_role.dart";

/// Where a picker field goes when tapped: every model the role can use, to
/// search and compare, above the entries that store less than a model — the
/// null entry and each provider's Default. Pops with the [ModelChoice] picked.
class ModelCatalogPage extends ConsumerStatefulWidget {
  const ModelCatalogPage({
    super.key,
    required this.choice,
    required this.nullEntry,
    required this.defaultOf,
    required this.role,
  });

  final ModelChoice choice;

  /// What the entry storing nothing reads as, inherited model included.
  final String nullEntry;
  final String? Function(LlmProviderConfig) defaultOf;
  final ModelRole role;

  @override
  ConsumerState<ModelCatalogPage> createState() => _ModelCatalogPageState();
}

class _ModelCatalogPageState extends ConsumerState<ModelCatalogPage> {
  final _search = TextEditingController();
  var _reasoning = false;
  var _seesImages = false;
  String? _provider;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Rebuilt only when what it is built from changes, not on every keystroke.
  // Records compare their fields with ==, which is identity for the lists.
  Object? _entriesKey;
  var _entries = const <CatalogEntry>[];

  List<CatalogEntry> _entriesOf(
    ModelCatalog catalog,
    List<LlmProvider> providers,
    List<ModelOption> listed,
    bool cutsUtterances,
  ) {
    final key = (catalog, providers, listed, cutsUtterances);
    if (key != _entriesKey) {
      _entriesKey = key;
      _entries = catalogEntries(
        catalog,
        providers,
        listed,
        role: widget.role,
        host: ModelHost.resolving(cutsUtterances: cutsUtterances),
      );
    }
    return _entries;
  }

  bool _matches(CatalogEntry e, List<String> words) {
    return words.every(e.searched.contains) &&
        (!_reasoning || e.info.reasoning) &&
        (!_seesImages || e.info.readsImages) &&
        (_provider == null || e.providerId == _provider);
  }

  bool _picked(String? providerId, String? modelId) =>
      widget.choice.providerId == providerId &&
      widget.choice.modelId == modelId;

  void _pick(String? providerId, String? modelId) => Navigator.of(
    context,
  ).pop<ModelChoice>((providerId: providerId, modelId: modelId));

  /// Adds a model, or edits [initial] on [provider].
  Future<void> _openModelPage({String? provider, ModelInfo? initial}) async {
    final draft = customModelDraft(
      WidgetReader(ref),
      widget.role,
      providerId: provider,
      model: initial?.id,
    );
    if (draft == null) return;
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => CustomModelPage(draft)));
    // Found straight away, since it is what was just described.
    if (saved == true && mounted) {
      setState(() => _search.text = draft.id.trim());
    }
  }

  Future<void> _addModel() => _openModelPage(provider: _provider);

  Future<void> _refreshCatalog() async {
    final ok = await ref.read(modelCatalogRefresherProvider).refresh();
    if (!ok && mounted) {
      say(context, context.tr(ModelsPhrase.couldNotReachModelsDev));
    }
  }

  Future<void> _deleteModel(CatalogEntry entry) async {
    final settings = ref.read(appSettingsProvider.notifier);
    final ok = await confirm(
      context,
      title: context.tr(SettingsPhrase.deleteName, {
        "name": entry.info.displayName,
      }),
      message: context.tr(ModelsPhrase.itIsNoLongerOffered, {
        "provider": entry.providerName,
      }),
      confirmLabel: context.tr(CommonPhrase.delete),
      destructive: true,
    );
    if (ok) await settings.removeCustomModel(entry.providerId, entry.info.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Drawn again as the providers change.
    ref.watch(appSettingsProvider.select((s) => s.llmProviders));
    final cutsUtterances = ref.watch(voiceProvider).hasModelCatalog;
    final providers = pickerProviders(WidgetReader(ref), widget.role);
    final listed =
        ref.watch(sortedModelsProvider).value ?? const <ModelOption>[];
    final serving = ref.watch(modelProvidersProvider);
    final refreshing = ref.read(modelCatalogRefresherProvider).refreshing;
    return ValueListenableBuilder(
      valueListenable: ModelCatalog.notifier,
      builder: (context, catalog, _) {
        final all = _entriesOf(catalog, serving, listed, cutsUtterances);
        final words = _search.text.toLowerCase().split(RegExp(r"\s+"))
          ..removeWhere((w) => w.isEmpty);
        final shown = all.where((e) => _matches(e, words)).toList();
        final searching = _search.text.isNotEmpty;
        final favourites = ref.watch(
          appSettingsProvider.select((s) => s.favouriteModels),
        );
        final view = pickerView(
          entries: all,
          providers: providers,
          favourites: favourites,
          choice: widget.choice,
          role: widget.role,
          nullLabel: widget.nullEntry,
          defaultOf: widget.defaultOf,
          tr: context.tr,
          searching: searching,
        );
        final names = view.providers;
        final starred = view.starred;
        return Scaffold(
          appBar: PageBar(
            title: widget.role.title(context.tr),
            actions: [
              PageIconAction(
                icon: Icons.refresh,
                label: context.tr(ModelsPhrase.refreshModels),
                onPressed: _refreshCatalog,
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(114),
              child: Column(
                children: [
                  _Readable(
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(
                        children: [
                          SearchField(
                            controller: _search,
                            autofocus: true,
                            hint: context.tr(ModelsPhrase.searchNModels, {
                              "n": all.length,
                            }),
                            padding: EdgeInsets.zero,
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 40,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                _Filter(
                                  context.tr(ModelsPhrase.reasoning),
                                  Icons.psychology_alt_outlined,
                                  _reasoning,
                                  (v) => setState(() => _reasoning = v),
                                ),
                                if (widget.role.chat)
                                  _Filter(
                                    context.tr(ModelsPhrase.seesImages),
                                    Icons.image_search,
                                    _seesImages,
                                    (v) => setState(() => _seesImages = v),
                                  ),
                                if (names.length > 1)
                                  for (final MapEntry(key: id, value: name)
                                      in names.entries)
                                    _Filter(
                                      name,
                                      Icons.cloud_outlined,
                                      _provider == id,
                                      (v) => setState(
                                        () => _provider = v ? id : null,
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  BusyBar(refreshing),
                ],
              ),
            ),
          ),
          floatingActionButton: providers.isEmpty
              ? null
              : FloatingActionButton.extended(
                  onPressed: _addModel,
                  icon: const Icon(Icons.add),
                  label: Text(context.tr(ModelsPhrase.addModel)),
                ),
          body: _Readable(
            CustomScrollView(
              slivers: [
                if (catalog.fetched == null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Card.filled(
                        color: theme.colorScheme.secondaryContainer,
                        child: ListTile(
                          leading: const Icon(Icons.cloud_off_outlined),
                          title: Text(
                            context.tr(ModelsPhrase.onlyTheDefaultModelsFor),
                          ),
                          subtitle: Text(
                            context.tr(ModelsPhrase.theFullCatalogComesFrom),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!searching) ...[
                  _header(theme, context.tr(ModelsPhrase.quickPicks)),
                  SliverList.list(
                    children: [
                      for (final q in view.quick)
                        _QuickPick(
                          icon: q.providerId == null
                              ? Icons.block
                              : Icons.auto_awesome,
                          title: q.title,
                          subtitle: q.subtitle,
                          selected: q.selected,
                          onTap: () => _pick(q.providerId, null),
                        ),
                    ],
                  ),
                ],
                if (!searching && starred.isNotEmpty) ...[
                  _header(theme, context.tr(ModelsPhrase.favourites)),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverList.list(
                      children: [for (final e in starred) _card(e, favourites)],
                    ),
                  ),
                ],
                _header(
                  theme,
                  context.tr.count(
                    shown.length,
                    ModelsPhrase.nModel,
                    ModelsPhrase.nModels,
                  ),
                ),
                if (shown.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _Empty(
                      title: view.noneTitle,
                      note: view.emptyNote,
                      onAdd: providers.isEmpty ? null : _addModel,
                    ),
                  )
                else
                  SliverPadding(
                    // Room under the last card for the button floating over it.
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
                    sliver: SliverList.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) => _card(shown[i], favourites),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _card(CatalogEntry e, List<ModelRef> favourites) => _ModelCard(
    entry: e,
    selected: _picked(e.providerId, e.info.id),
    favourite: favourites.contains(e.ref),
    onTap: () => _pick(e.providerId, e.info.id),
    onStar: () => ref.read(appSettingsProvider.notifier).toggleFavourite(e.ref),
    manage: e.custom
        ? (
            edit: () => _openModelPage(provider: e.providerId, initial: e.info),
            delete: () => _deleteModel(e),
          )
        : null,
  );

  Widget _header(ThemeData theme, String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    ),
  );
}

/// A list of cards is read down, not across: on a wide window it keeps a
/// column's width in the middle rather than stretching each card edge to edge.
class _Readable extends StatelessWidget {
  const _Readable(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: child,
    ),
  );
}

class _Filter extends StatelessWidget {
  const _Filter(this.label, this.icon, this.selected, this.onSelected);

  final String label;
  final IconData icon;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ToggleChip(
      leading: Icon(icon, size: 18),
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
    ),
  );
}

class _QuickPick extends StatelessWidget {
  const _QuickPick({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    leading: Icon(icon),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: selected
        ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary)
        : null,
    selected: selected,
    onTap: onTap,
  );
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({
    required this.entry,
    required this.selected,
    required this.favourite,
    required this.onTap,
    required this.onStar,
    this.manage,
  });

  final CatalogEntry entry;
  final bool selected;
  final bool favourite;
  final VoidCallback onTap;
  final VoidCallback onStar;

  /// Where it was added by hand: the user's to change, and nobody else's.
  final ({VoidCallback edit, VoidCallback delete})? manage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = entry.info;
    final price = modelPrice(info.inputCost, info.outputCost, context.tr);
    // The theme's corners with an outline of our own: the app's card shape
    // replaces the outlined card's, border and all.
    final base = theme.cardTheme.shape is OutlinedBorder
        ? theme.cardTheme.shape! as OutlinedBorder
        : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.5)
          : scheme.surface,
      shape: base.copyWith(
        side: selected
            ? BorderSide(color: scheme.primary, width: 1.5)
            : BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ProviderMark(entry.providerName),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.displayName,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          "${entry.providerName} · ${info.id}",
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFamily: monoFamily,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (selected) Icon(Icons.check_circle, color: scheme.primary),
                  IconButton(
                    tooltip: favourite
                        ? context.tr(ModelsPhrase.removeFromFavourites)
                        : context.tr(ModelsPhrase.addToFavourites),
                    isSelected: favourite,
                    icon: const Icon(Icons.star_border),
                    selectedIcon: Icon(Icons.star, color: scheme.primary),
                    onPressed: onStar,
                  ),
                  if (manage case final manage?)
                    PopupMenuButton<VoidCallback>(
                      tooltip: context.tr(ModelsPhrase.modelOptions),
                      onSelected: (action) => action(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: manage.edit,
                          child: Text(context.tr(CommonPhrase.edit)),
                        ),
                        PopupMenuItem(
                          value: manage.delete,
                          child: Text(context.tr(CommonPhrase.delete)),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (info.context != null)
                    InfoTag(
                      Icons.data_usage,
                      context.tr(ModelsPhrase.nContext, {
                        "n": tokenCount(info.context!),
                      }),
                    ),
                  if (price != null) InfoTag(Icons.payments_outlined, price),
                  if (info.toolCall)
                    InfoTag(
                      Icons.build_outlined,
                      context.tr(SettingsPhrase.tools),
                    ),
                  if (info.reasoning)
                    InfoTag(
                      Icons.psychology_alt_outlined,
                      context.tr(ModelsPhrase.reasoning),
                    ),
                  if (info.readsImages)
                    InfoTag(
                      Icons.image_search,
                      context.tr(ModelsPhrase.seesImages),
                    ),
                  if (info.makesImages)
                    InfoTag(
                      Icons.brush_outlined,
                      context.tr(ModelsPhrase.makesImages),
                    ),
                  if (info.transcribes)
                    InfoTag(
                      Icons.hearing,
                      context.tr(ModelsPhrase.transcribes),
                    ),
                  if (info.speaks)
                    InfoTag(
                      Icons.record_voice_over_outlined,
                      context.tr(ModelsPhrase.speaks),
                    ),
                  if (entry.custom)
                    InfoTag(
                      Icons.edit_outlined,
                      context.tr(ModelsPhrase.addedByYou),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.note, required this.onAdd});

  final String title;
  final String note;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.travel_explore,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            note,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (onAdd != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: Text(context.tr(ModelsPhrase.addModel)),
            ),
          ],
        ],
      ),
    );
  }
}
