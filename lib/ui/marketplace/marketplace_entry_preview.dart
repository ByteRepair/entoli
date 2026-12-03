import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/marketplace/install.dart";
import "../../app/marketplace/marketplace.dart";
import "../../app/marketplace/preview.dart";
import "../../providers.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "../widgets/install_bar.dart";
import "../widgets/install_destination.dart";
import "../widgets/nothing.dart";
import "marketplace_layout.dart";
import "marketplace_rows.dart";
import "unreachable.dart";

/// Opens [entry]'s preview; [preview] is one a link carried whole, so
/// nothing is fetched.
Future<void> openMarketplaceEntry(
  BuildContext context, {
  required CompletionKind kind,
  required MarketplaceEntry entry,
  EntryPreview? preview,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        MarketplaceEntryPreviewPage(kind: kind, entry: entry, preview: preview),
  ),
);

/// One marketplace entry before it is installed: who made it, what it says
/// of itself, its README, what it holds, and where it goes.
class MarketplaceEntryPreviewPage extends ConsumerStatefulWidget {
  const MarketplaceEntryPreviewPage({
    super.key,
    required this.kind,
    required this.entry,
    this.preview,
  });

  final CompletionKind kind;
  final MarketplaceEntry entry;
  final EntryPreview? preview;

  @override
  ConsumerState<MarketplaceEntryPreviewPage> createState() =>
      _MarketplaceEntryPreviewPageState();
}

class _MarketplaceEntryPreviewPageState
    extends ConsumerState<MarketplaceEntryPreviewPage> {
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
        widget.kind,
        widget.entry,
      );
      if (mounted) setState(() => _preview = preview);
    } catch (e) {
      if (mounted) setState(() => _failure = "$e");
    }
  }

  Future<void> _install(EntryPreview preview) async {
    final install = PromptInstall(ref.read, target: _destination);
    switch (widget.kind) {
      case CompletionKind.skill:
        final package = preview.package!;
        await runInstall(
          context,
          _installing,
          replacing: install.replacingSkill(package),
          install: () => install.skill(package),
        );
      case CompletionKind.agent:
        final name = widget.entry.installName;
        if (PromptInstall.agentRefusal(name) case final refusal?) {
          say(context, refusal);
          return;
        }
        await runInstall(
          context,
          _installing,
          replacing: install.replacingAgent(name),
          install: () => install.agent(
            name,
            preview.promptSource!,
            picture: preview.picture,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return DeskScaffold(
      appBar: PageBar(
        title: widget.entry.name,
        subtitle: "Marketplace · ${widget.kind.label}",
      ),
      body: switch ((_failure, preview)) {
        (final failure?, _) => Unreachable(onRetry: _load, detail: failure),
        (_, null) => const Center(child: CircularProgressIndicator()),
        (_, final preview?) => _Body(
          kind: widget.kind,
          entry: widget.entry,
          preview: preview,
          install: preview.installable(widget.kind)
              ? _InstallRow(
                  kind: widget.kind,
                  installing: _installing,
                  destination: _destination,
                  onDestination: (value) =>
                      setState(() => _destination = value),
                  onInstall: () => _install(preview),
                )
              : null,
        ),
      },
    );
  }
}

/// Where it goes and the button that puts it there, side by side in the
/// masthead, under what the entry says it is: on the paper with the entry,
/// not on the desk under it.
class _InstallRow extends StatelessWidget {
  const _InstallRow({
    required this.kind,
    required this.installing,
    required this.destination,
    required this.onDestination,
    required this.onInstall,
  });

  final CompletionKind kind;
  final ValueNotifier<bool> installing;
  final String? destination;
  final ValueChanged<String?> onDestination;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ValueListenableBuilder(
        valueListenable: installing,
        builder: (context, busy, _) => InstallButton(
          installing: busy,
          label: switch (kind) {
            CompletionKind.skill => "Install skill",
            CompletionKind.agent => "Install agent",
          },
          onPressed: onInstall,
        ),
      ),
      SizedBox(
        width: 220,
        child: InstallDestination(value: destination, onChanged: onDestination),
      ),
    ],
  );
}

/// The entry as a page of the paper: its masthead, with Install, then what
/// is known of it, its README and its files.
class _Body extends StatelessWidget {
  const _Body({
    required this.kind,
    required this.entry,
    required this.preview,
    required this.install,
  });

  final CompletionKind kind;
  final MarketplaceEntry entry;
  final EntryPreview preview;
  final Widget? install;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final files = [
      for (final file in [...?preview.package?.entries])
        if (file.$1 != "SKILL.md") file,
    ];
    final problem =
        preview.packageProblem ??
        (kind == CompletionKind.agent && !preview.installable(kind)
            ? "This agent cannot be installed: there is no prompt in it."
            : null);
    final readme = preview.readme;
    final facts = _facts(context);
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
                icon: kindIcon(kind),
                size: 56,
              ),
            },
            title: entry.name,
            byline: entry.byline,
            badge: entry.external
                ? const MarketplaceBadge(externalBadge)
                : null,
            standfirst: entry.description,
            action:
                install ??
                switch (problem) {
                  final problem? => Text(
                    problem,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  null => null,
                },
          ),
        ),
        if (facts.isNotEmpty) ...[
          const SliverToBoxAdapter(child: MarketplaceHeading("Details")),
          SliverToBoxAdapter(child: FactTable(facts: facts)),
        ],
        const SliverToBoxAdapter(child: MarketplaceHeading("README")),
        SliverToBoxAdapter(
          child: readme != null && readme.trim().isNotEmpty
              ? MarkdownText(readme)
              : const Align(
                  alignment: Alignment.centerLeft,
                  child: Nothing("This entry ships no README."),
                ),
        ),
        if (files.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: PackageFileList(entries: files),
            ),
          ),
      ],
    );
  }

  /// What is known of the entry; an entry a link carried knows little.
  List<Fact> _facts(BuildContext context) {
    final authors = entry.authors;
    return [
      if (authors.isNotEmpty)
        Fact(authors.length == 1 ? "Author" : "Authors", authors.join(", ")),
      if (entry.version case final version?) Fact("Version", version),
      if (entry.tags.isNotEmpty) Fact("Tags", entry.tags.join(", ")),
      if (entry.location case final location?)
        Fact.link(
          "Source",
          "${location.repo}/${location.dir}",
          () => ProviderScope.containerOf(
            context,
            listen: false,
          ).read(linkOpenerProvider).open(context, location.page),
        ),
    ];
  }
}
