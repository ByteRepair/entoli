import "dart:math";

import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/view/translation.dart";

import "package:entoli_core/model/model_registry.dart";

import "../../app/model_trait.dart";
import "../../app/settings/provider_filter.dart";
import "../../core/l10n/translation.dart";
import "../../data/builtin/llm/providers/presets.dart";
import "../../providers.dart";
import "../widgets/catalog.dart" show InfoTag, InfoTone;
import "package:entoli_core/view/widgets/busy.dart" show guarded;
import "package:entoli_core/view/widgets/empty_pane.dart";

import "../widgets/chip_row.dart";
import "../widgets/model_trait_look.dart";
import "../widgets/provider_mark.dart";
import "../widgets/toggle_chip.dart";

/// Ask which provider to add, on a page of its own: every offer as a card,
/// narrowed by the tags and companies picked above them. A free tier paid
/// for in privacy is accepted here, in a dialog, before the key is asked
/// for. A card picked is handed to [connect] over the page, a null preset
/// being Custom, and the page stays until it says the provider was added:
/// backing out of the sign-in is back to the choice, not past it. One already
/// configured is offered again, for a second account.
Future<void> showProviderPicker(
  BuildContext context, {
  required Connect connect,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => ProviderPickerPage(connect: connect),
  ),
);

/// Sign [preset] in, over [context]; whether it was added.
typedef Connect =
    Future<bool> Function(BuildContext context, LlmProvider? preset);

class ProviderPickerPage extends ConsumerStatefulWidget {
  const ProviderPickerPage({super.key, required this.connect});

  final Connect connect;

  @override
  ConsumerState<ProviderPickerPage> createState() => _ProviderPickerPageState();
}

class _ProviderPickerPageState extends ConsumerState<ProviderPickerPage> {
  final _offers = providerOffers();
  late final _makers = makersOf(_offers);
  var _filter = const ProviderFilter();

  /// What each offer's models do, for the catalog it was last read from.
  ModelCatalog? _read;
  var _traits = const <LlmProvider, Set<ModelTrait>>{};

  Map<LlmProvider, Set<ModelTrait>> _traitsBy(ModelCatalog catalog) {
    if (!identical(catalog, _read)) {
      _read = catalog;
      _traits = {
        for (final offer in _offers) offer: ModelTrait.of(offer, catalog),
      };
    }
    return _traits;
  }

  var _choosing = false;

  /// One sign-in at a time: a second tap while one is open is dropped.
  Future<void> _choose(LlmProvider? offer) async {
    if (_choosing) return;
    _choosing = true;
    try {
      await guarded(context, () => _connect(offer));
    } finally {
      _choosing = false;
    }
  }

  Future<void> _connect(LlmProvider? offer) async {
    final terms = offer?.terms;
    final warning = terms?.freeTier;
    if (warning != null &&
        !await _acceptFreeTier(context, ref, offer!, terms!, warning)) {
      return;
    }
    if (!mounted || !await widget.connect(context, offer)) return;
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    // A page route has no barrier to take Escape, as the dialog it was did.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        // Drawn again when models.dev lands: it is what says which models
        // reason and see.
        child: ValueListenableBuilder(
          valueListenable: ModelCatalog.notifier,
          builder: (context, catalog, _) => _page(context, _traitsBy(catalog)),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, Map<LlmProvider, Set<ModelTrait>> traits) {
    final shown = [
      for (final offer in _offers)
        if (_filter.admits(offer, traits[offer]!)) offer,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr.models.addProvider)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _FilterRow(
            items: ProviderTag.values,
            leading: (tag) => Icon(tag.icon, size: 18),
            label: (tag) => tag.label.said(context.tr),
            selected: _filter.tags.contains,
            onToggle: (tag) => setState(() => _filter = _filter.toggleTag(tag)),
          ),
          const SizedBox(height: 8),
          _FilterRow(
            items: ModelTrait.values,
            leading: (trait) => Icon(trait.icon, size: 18),
            label: (trait) => trait.label.said(context.tr),
            selected: _filter.traits.contains,
            onToggle: (trait) =>
                setState(() => _filter = _filter.toggleTrait(trait)),
          ),
          const SizedBox(height: 8),
          _FilterRow(
            items: _makers,
            leading: (maker) => ProviderMark(maker, radius: 10),
            label: (maker) => maker,
            selected: _filter.makers.contains,
            onToggle: (maker) =>
                setState(() => _filter = _filter.toggleMaker(maker)),
          ),
          const SizedBox(height: 16),
          if (shown.isEmpty)
            EmptyPane(
              icon: Icons.filter_alt_off_outlined,
              title: context.tr.models.noProviderIsAllOf,
              detail: context.tr.models.untickAFilterToSee,
            ),
          _CardGrid(
            children: [
              for (final offer in shown)
                ProviderCard(
                  offer,
                  traits: traits[offer]!,
                  onTap: () => _choose(offer),
                ),
              // An endpoint typed in has no tags, so any filter leaves it out.
              if (_filter.isEmpty)
                _OfferCard(
                  leading: const CircleAvatar(child: Icon(Icons.link)),
                  title: context.tr.models.customEndpoint,
                  onTap: () => _choose(null),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A row of things to filter by, each ticked on and off.
class _FilterRow<T extends Object> extends StatelessWidget {
  const _FilterRow({
    required this.items,
    required this.leading,
    required this.label,
    required this.selected,
    required this.onToggle,
  });

  final List<T> items;
  final Widget Function(T) leading;
  final String Function(T) label;
  final bool Function(T) selected;
  final void Function(T) onToggle;

  @override
  Widget build(BuildContext context) => ChipRow(
    settled: true,
    entries: [
      for (final item in items)
        ChipRowEntry(
          key: ValueKey(item),
          child: ToggleChip(
            leading: leading(item),
            label: Text(label(item)),
            selected: selected(item),
            onSelected: (_) => onToggle(item),
          ),
        ),
    ],
  );
}

/// The cards, every one the same size, as many abreast as fit, the grid
/// centred and its rows filled from the start. One that cannot fit even one
/// at full width narrows it.
class _CardGrid extends StatelessWidget {
  const _CardGrid({required this.children});

  static const _width = 320.0;
  static const _height = 160.0;
  static const _gap = 12.0;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = min(constraints.maxWidth, _width);
      // No more columns than cards, so a few stay centred.
      final columns = ((constraints.maxWidth + _gap) / (width + _gap))
          .floor()
          .clamp(1, max(1, children.length));
      return Center(
        child: SizedBox(
          width: columns * width + (columns - 1) * _gap,
          child: Wrap(
            spacing: _gap,
            runSpacing: _gap,
            children: [
              for (final child in children)
                CardBox(width: width, height: _height, child: child),
            ],
          ),
        ),
      );
    },
  );
}

/// One cell of the grid: its card, at the grid's one size.
class CardBox extends StatelessWidget {
  const CardBox({
    super.key,
    required this.width,
    required this.height,
    required this.child,
  });

  final double width;
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: width, height: height, child: child);
}

/// One offer on the page: its company's mark, its name, and the tags and
/// traits it is filtered by.
class ProviderCard extends StatelessWidget {
  const ProviderCard(
    this.offer, {
    super.key,
    this.traits = const {},
    required this.onTap,
  });

  final LlmProvider offer;

  /// What its models do between them.
  final Set<ModelTrait> traits;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _OfferCard(
    leading: ProviderMark(offer.maker),
    title: offer.displayName,
    tags: [
      for (final tag in ProviderTag.values)
        if (offer.tags.contains(tag))
          InfoTag(tag.icon, tag.label.said(context.tr), tone: tag.tone),
      ?_caveat(context, offer.terms?.prompts),
      if (offer case final CliProvider cli)
        InfoTag(Icons.account_circle_outlined, cli.account(context.tr)),
      for (final trait in ModelTrait.values)
        if (traits.contains(trait))
          InfoTag(trait.icon, trait.label.said(context.tr)),
    ],
    onTap: onTap,
  );

  /// What the tags leave unsaid about the prompts.
  static InfoTag? _caveat(BuildContext context, PromptUse? use) =>
      switch (use) {
        PromptUse.trainedWhenFree => InfoTag(
          Icons.visibility_outlined,
          context.tr.models.freeTierTrainsOnPrompts,
          tone: InfoTone.warn,
        ),
        PromptUse.unstated => InfoTag(
          Icons.help_outline,
          context.tr.models.freeTierTermsUnclear,
          tone: InfoTone.warn,
        ),
        PromptUse.dependsOnRoute => InfoTag(
          Icons.alt_route,
          context.tr.models.trainingDependsOnTheModel,
        ),
        PromptUse.local ||
        PromptUse.notTrained ||
        PromptUse.notTrainedUnlessOptedIn ||
        null => null,
      };
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.leading,
    required this.title,
    required this.onTap,
    this.tags = const [],
  });

  final Widget leading;
  final String title;
  final List<Widget> tags;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (tags.isNotEmpty) ...[
                const SizedBox(height: 12),
                // The card is the grid's one size; tags past its bottom
                // scroll rather than spill.
                Expanded(
                  child: SingleChildScrollView(
                    child: Wrap(spacing: 6, runSpacing: 4, children: tags),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// How a tag is drawn, on a filter chip and on a card.
extension on ProviderTag {
  IconData get icon => switch (this) {
    ProviderTag.private => Icons.lock_outline,
    ProviderTag.optInCollection => Icons.toggle_off_outlined,
    ProviderTag.optOutCollection => Icons.toggle_on_outlined,
    ProviderTag.paid => Icons.payments_outlined,
    ProviderTag.free => Icons.redeem_outlined,
  };

  InfoTone get tone =>
      this == ProviderTag.private ? InfoTone.good : InfoTone.plain;
}

Future<bool> _acceptFreeTier(
  BuildContext context,
  WidgetRef ref,
  LlmProvider preset,
  PresetTerms terms,
  Phrase warning,
) async {
  final colors = Theme.of(context).colorScheme;
  final policy = terms.policy;
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.privacy_tip_outlined, color: colors.error),
      title: Text(
        context.tr.models.providerSFreeTierIs(provider: preset.displayName),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(warning.said(context.tr)),
          if (policy != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(context.tr.models.readTheirTerms),
              onPressed: () =>
                  ref.read(linkOpenerProvider).open(context, Uri.parse(policy)),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.tr.common.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: colors.error),
          child: Text(context.tr.models.iUnderstandAddIt),
        ),
      ],
    ),
  );
  return answer ?? false;
}
