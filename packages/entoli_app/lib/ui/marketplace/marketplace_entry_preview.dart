import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/marketplace/install.dart";
import "../../app/marketplace/marketplace.dart";
import "../../app/marketplace/preview.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "../widgets/install_bar.dart";
import "../widgets/nothing.dart";
import "marketplace_layout.dart";
import "marketplace_rows.dart";
import "unreachable.dart";
import "../skills/skill_view.dart";
import "../widgets/reading_page.dart";

/// Opens [entry]'s page: a skill's is the skill page every skill has, an
/// agent's its own. [preview] is one a link carried whole, so nothing is
/// fetched.
Future<void> openMarketplaceEntry(
  BuildContext context, {
  required CompletionKind kind,
  required MarketplaceEntry entry,
  EntryPreview? preview,
}) => switch (kind) {
  CompletionKind.skill => openSkillPage(
    context,
    SkillViewPage.install(MarketplaceSkill(entry, preview: preview)),
  ),
  CompletionKind.agent => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MarketplaceAgentPage(entry: entry, preview: preview),
    ),
  ),
};

/// One marketplace agent before it is installed: its face, who made it,
/// what it says of itself, its README, and where it goes.
class MarketplaceAgentPage extends ConsumerStatefulWidget {
  const MarketplaceAgentPage({super.key, required this.entry, this.preview});

  final MarketplaceEntry entry;
  final EntryPreview? preview;

  @override
  ConsumerState<MarketplaceAgentPage> createState() =>
      _MarketplaceAgentPageState();
}

class _MarketplaceAgentPageState extends ConsumerState<MarketplaceAgentPage> {
  late EntryPreview? _preview = widget.preview;
  String? _failure;
  final _installing = ValueNotifier(false);

  /// Null is Global, the default project.
  String? _destination;

  @override
  void initState() {
    super.initState();
    if (_preview == null) _load();
  }

  @override
  void dispose() {
    _installing.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failure = null);
    try {
      final preview = await loadEntryPreview(
        ref.read(marketplaceClientProvider),
        CompletionKind.agent,
        widget.entry,
      );
      if (mounted) setState(() => _preview = preview);
    } catch (e) {
      if (mounted) setState(() => _failure = "$e");
    }
  }

  Future<void> _install(EntryPreview preview) async {
    final install = PromptInstall(ref.read, target: _destination);
    final name = widget.entry.installName;
    if (install.agentRefusal(name) case final refusal?) {
      say(context, refusal);
      return;
    }
    await runInstall(
      context,
      _installing,
      replacing: install.replacingAgent(name),
      install: () =>
          install.agent(name, preview.promptSource!, picture: preview.picture),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return DeskScaffold(
      appBar: PageBar(
        title: widget.entry.name,
        subtitle: context.tr.library.marketplaceKind(
          kind: CompletionKind.agent.label.said(context.tr),
        ),
      ),
      body: switch ((_failure, preview)) {
        (final failure?, _) => Unreachable(onRetry: _load, detail: failure),
        (_, null) => const Center(child: CircularProgressIndicator()),
        (_, final preview?) => _Body(
          entry: widget.entry,
          preview: preview,
          install: preview.installable(CompletionKind.agent)
              // Beside where it lands, as every install of a skill or
              // agent is: on the paper with the entry.
              ? InstallRow(
                  installing: _installing,
                  label: context.tr.library.installAgent,
                  onInstall: () => _install(preview),
                  destination: _destination,
                  onDestination: (value) =>
                      setState(() => _destination = value),
                )
              : null,
        ),
      },
    );
  }
}

/// The agent as a page of the paper: its masthead, with Install, then what
/// is known of it and its README.
class _Body extends ConsumerWidget {
  const _Body({
    required this.entry,
    required this.preview,
    required this.install,
  });

  final MarketplaceEntry entry;
  final EntryPreview preview;
  final Widget? install;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final problem =
        preview.packageProblem ??
        (preview.installable(CompletionKind.agent)
            ? null
            : Phrase((tr) => tr.library.thisAgentCannotBeInstalledThere));
    final readme = preview.readme;
    final facts = entryFacts(entry, ref.read);
    return ReadingColumn(
      slivers: [
        SliverToBoxAdapter(
          child: Masthead(
            face: switch (preview.picture) {
              final picture? => AgentPictureImage(
                face: AgentPhoto(picture),
                size: 56,
              ),
              null => MarketplaceFace(
                slug: entry.slug,
                icon: kindIcon(CompletionKind.agent),
                size: 56,
              ),
            },
            title: entry.name,
            byline: entry.byline(context.tr),
            badge: entry.external
                ? LabelPill(externalBadge.said(context.tr))
                : null,
            standfirst: entry.description,
            action:
                install ??
                switch (problem) {
                  final problem? => Text(
                    problem.said(context.tr),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  null => null,
                },
          ),
        ),
        if (facts.isNotEmpty) ...[
          SliverToBoxAdapter(child: ReadingHeading(context.tr.library.details)),
          SliverToBoxAdapter(child: FactTable(facts: facts)),
        ],
        const SliverToBoxAdapter(child: ReadingHeading("README")),
        SliverToBoxAdapter(
          child: readme != null && readme.trim().isNotEmpty
              ? MarkdownText(readme)
              : Align(
                  alignment: Alignment.centerLeft,
                  child: Nothing(context.tr.library.thisEntryShipsNoReadme),
                ),
        ),
      ],
    );
  }
}
