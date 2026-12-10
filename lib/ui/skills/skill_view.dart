import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/frontmatter.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/store/prompts/skill_import.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/desk.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/marketplace/install.dart";
import "../../app/marketplace/marketplace.dart";
import "../../app/marketplace/preview.dart";
import "../../app/prompts/own_prompts.dart";
import "../../app/prompts/skill_files.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../marketplace/marketplace_rows.dart" show entryFacts, externalBadge;
import "../marketplace/unreachable.dart";
import "../widgets/install_bar.dart";
import "../widgets/nothing.dart";
import "../widgets/reading_page.dart";
import "card_previews.dart";
import "skill_editor.dart";

// One page for one skill, put together from where the skill comes from (a
// [SkillSource]) and what the page offers to do about it (a [SkillAction]).
// The pairs that make sense are its two constructors: a library skill with
// Edit, and a skill not yet installed with Install.

/// Push [page].
Future<void> openSkillPage(BuildContext context, SkillViewPage page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// What a [SkillSource] read: the skill as its page shows it.
class SkillContent {
  /// A skill the library serves, with nothing to install.
  const SkillContent.ofLibrary(SkillDetail this.detail, {this.badge})
    : package = null,
      refusal = null,
      standfirst = null,
      about = const [],
      readme = null;

  /// [package] as it would be installed, or [refusal] where there is none.
  SkillContent.ofPackage(
    this.package, {
    this.refusal,
    this.badge,
    this.standfirst,
    this.about = const [],
    this.readme,
  }) : detail = package == null
           ? null
           : skillDetailOf(package.name, package.entries);

  /// Its SKILL.md, what does not conform and its other files; null where
  /// there is no package to read them from.
  final SkillDetail? detail;

  /// What Install installs.
  final SkillPackage? package;

  /// Why there is nothing to install.
  final Phrase? refusal;

  /// Where it came from, in a pill: Inherited, External.
  final Phrase? badge;

  /// What it is for, in its source's own words, over its SKILL.md's: a
  /// marketplace listing's.
  final String? standfirst;

  /// What is known of it besides its frontmatter: who made it, its source.
  final List<Fact> about;
  final String? readme;
}

/// Where a skill page's skill comes from.
sealed class SkillSource {
  const SkillSource();

  /// The bar's title until the skill's own name is read.
  String title(Translation tr);

  /// Under [title]: where the page is.
  String? subtitle(Translation tr) => null;

  /// The skill, or null where nothing could be read. May throw where it
  /// comes over a network.
  Future<SkillContent?> load(WidgetRef ref);

  /// What the page says where nothing could be read.
  String unreadable(Translation tr) => tr(skillUnreadable);

  /// What the page says where [load] threw.
  Widget failure(Translation tr, Object error, VoidCallback retry) =>
      Nothing(unreadable(tr));
}

/// A skill the library serves: this project's own, a bundled preset or the
/// default project's.
final class LibrarySkill extends SkillSource {
  const LibrarySkill(this.name, {this.project, this.origin});

  final String name;

  /// The project whose library the skill was read from. Null is the default
  /// project, the way it is everywhere a project is named.
  final String? project;

  /// Where the entry came from, the settings row's own label: Inherited,
  /// Bundled or Not loaded. Null is the project's own, which says nothing.
  final Phrase? origin;

  @override
  String title(Translation tr) => name;

  @override
  Future<SkillContent?> load(WidgetRef ref) async {
    final detail = await skillDetail(
      ref.read(appConfigProvider),
      name,
      project: project,
    );
    return detail == null
        ? null
        : SkillContent.ofLibrary(detail, badge: origin);
  }
}

/// A skill not yet installed.
sealed class InstallableSkill extends SkillSource {
  const InstallableSkill();

  @override
  String title(Translation tr) => tr(TranscriptPhrase.installSkill);
}

/// A `.skill` file the user picked to import.
final class PickedSkill extends InstallableSkill {
  const PickedSkill(this.package);

  final SkillPackage package;

  @override
  String title(Translation tr) => tr(SettingsPhrase.importSkill);

  @override
  Future<SkillContent?> load(WidgetRef ref) async =>
      SkillContent.ofPackage(package);
}

/// A skill a turn in [chatId] drafted and packaged.
final class DraftedSkill extends InstallableSkill {
  const DraftedSkill({required this.chatId, required this.installId});

  final String chatId;
  final String installId;

  @override
  Future<SkillContent?> load(WidgetRef ref) async =>
      switch (await readDraftedSkill(ref.read, chatId, installId)) {
        final package? => SkillContent.ofPackage(package),
        null => null,
      };

  @override
  String unreadable(Translation tr) =>
      tr(LibraryPhrase.theSkillPackageCouldNot);
}

/// A marketplace entry, fetched when the page opens, or carried whole by a
/// link as [preview].
final class MarketplaceSkill extends InstallableSkill {
  const MarketplaceSkill(this.entry, {this.preview});

  final MarketplaceEntry entry;
  final EntryPreview? preview;

  @override
  String title(Translation tr) => entry.name;

  @override
  String subtitle(Translation tr) => tr(LibraryPhrase.marketplaceKind, {
    "kind": tr(CompletionKind.skill.label),
  });

  @override
  Future<SkillContent?> load(WidgetRef ref) async {
    final preview =
        this.preview ??
        await loadEntryPreview(
          ref.read(marketplaceClientProvider),
          CompletionKind.skill,
          entry,
        );
    return SkillContent.ofPackage(
      preview.package,
      refusal: preview.packageProblem,
      badge: entry.external ? externalBadge : null,
      standfirst: entry.description,
      about: entryFacts(entry, ref.read),
      readme: preview.readme,
    );
  }

  @override
  Widget failure(Translation tr, Object error, VoidCallback retry) =>
      Unreachable(onRetry: retry, detail: "$error");
}

/// What a skill page offers to do about its skill, under what it is for.
sealed class SkillAction {
  const SkillAction();

  /// Its control for [content], or nothing where it has nothing to offer.
  /// [reload] reads the skill again.
  Widget? build(SkillContent content, Future<void> Function() reload);
}

/// Edit skill: the workspace explorer over [skill]'s folder.
final class EditSkill extends SkillAction {
  const EditSkill(this.skill);

  final LibrarySkill skill;

  @override
  Widget build(SkillContent content, Future<void> Function() reload) =>
      _EditButton(skill: skill, reload: reload);
}

/// Install, beside where it lands: the project picker unless [choosable] is
/// off, then [destination] it is. [importing] says Import, for a file the
/// user picked; the rest say Install.
final class InstallSkill extends SkillAction {
  const InstallSkill({
    this.destination,
    this.choosable = true,
    this.importing = false,
  });

  /// Null is Global, the default project.
  final String? destination;
  final bool choosable;
  final bool importing;

  @override
  Widget? build(SkillContent content, Future<void> Function() reload) =>
      switch ((content.package, content.refusal)) {
        (final package?, _) => _InstallRow(package: package, action: this),
        (null, final refusal?) => _Refusal(refusal),
        _ => null,
      };
}

/// One skill, laid out as a page of the paper, less the name its bar says:
/// where it came from, what it is for, its [SkillAction], what does not
/// conform to the Agent Skills spec (which is where a skill the loader
/// skipped says why), what is known of it, its README, its SKILL.md
/// rendered and its other files.
class SkillViewPage extends ConsumerStatefulWidget {
  /// A skill the library serves, with Edit skill where [editable].
  SkillViewPage.library(LibrarySkill skill, {super.key, bool editable = false})
    : source = skill,
      action = editable ? EditSkill(skill) : null,
      fix = editable
          ? LibraryPhrase.fixItWithEditSkill
          : LibraryPhrase.fixTheSkillMdAnd;

  /// A skill not yet installed, with Install.
  SkillViewPage.install(
    InstallableSkill skill, {
    super.key,
    String? destination,
    bool choosable = true,
    bool importing = false,
  }) : source = skill,
       action = InstallSkill(
         destination: destination,
         choosable: choosable,
         importing: importing,
       ),
       fix = null;

  final SkillSource source;
  final SkillAction? action;

  /// How a skill that does not conform gets fixed, where the page can say.
  final Phrase? fix;

  @override
  ConsumerState<SkillViewPage> createState() => _SkillViewPageState();
}

class _SkillViewPageState extends ConsumerState<SkillViewPage> {
  SkillContent? _content;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final content = await widget.source.load(ref);
      if (mounted) setState(() => _content = content);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final content = _content;
    return DeskScaffold(
      appBar: PageBar(
        title: content?.detail?.skillMd?.name ?? source.title(context.tr),
        subtitle: source.subtitle(context.tr),
      ),
      // A reload keeps what it read on screen until the new read lands.
      body: switch ((_error, content)) {
        _ when _loading && content == null => const Center(
          child: CircularProgressIndicator(),
        ),
        (final error?, _) => source.failure(context.tr, error, _load),
        (_, null) => Nothing(source.unreadable(context.tr)),
        (_, final content?) => ReadingColumn(
          slivers: [
            for (final part in _parts(context, content))
              SliverToBoxAdapter(child: part),
          ],
        ),
      },
    );
  }

  List<Widget> _parts(BuildContext context, SkillContent content) {
    final theme = Theme.of(context);
    final detail = content.detail;
    final parsed = detail?.skillMd;
    final problems = detail?.problems ?? const [];
    final files = detail?.files ?? const [];
    final previews = detail?.previews ?? const [];
    // One fact a label, its source's over its frontmatter's: a marketplace
    // Author and a metadata `author` are one fact.
    final named = {for (final fact in content.about) fact.label.toLowerCase()};
    final facts = [
      ...content.about,
      for (final fact in _factsOf(parsed, context.tr))
        if (!named.contains(fact.label.toLowerCase())) fact,
    ];
    final description = content.standfirst ?? parsed?.description;
    final action = widget.action?.build(content, _load);
    final readme = content.readme;
    return [
      if (content.badge case final badge?)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: LabelPill(context.tr(badge)),
          ),
        ),
      if (description case final words? when words.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            words,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (action != null)
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: action,
          ),
        ),
      if (problems.isNotEmpty) ...[
        ReadingHeading(context.tr(LibraryPhrase.doesNotConform)),
        Text(
          context.tr(LibraryPhrase.theLoaderSkipsItUntil),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        for (final problem in problems)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text("• $problem", style: theme.textTheme.bodyMedium),
          ),
        if (widget.fix case final fix?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.tr(fix),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
      if (facts.isNotEmpty) ...[
        ReadingHeading(context.tr(LibraryPhrase.details)),
        FactTable(facts: facts),
      ],
      if (previews.isNotEmpty) ...[
        ReadingHeading(context.tr(ModelPhrase.cards), count: previews.length),
        CardPreviews(previews),
      ],
      if (readme != null && readme.trim().isNotEmpty) ...[
        const ReadingHeading("README"),
        MarkdownText(readme),
      ],
      if (parsed != null) ...[
        const ReadingHeading("SKILL.md"),
        MarkdownText(parsed.body),
      ],
      if (files.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: PackageFileList(entries: files, sizeOf: formatSize),
        ),
    ];
  }

  /// The spec's optional fields the frontmatter carries, then its
  /// `metadata:` map, one fact a key.
  static List<Fact> _factsOf(Frontmatter? parsed, Translation tr) {
    if (parsed == null) return const [];
    final scalars = parsed.scalars;
    return [
      if (scalars["license"] case final license?)
        Fact(tr(LibraryPhrase.license), license),
      if (scalars["compatibility"] case final compatibility?)
        Fact(tr(LibraryPhrase.compatibility), compatibility),
      if (scalars["allowed-tools"] case final tools?)
        Fact(tr(LibraryPhrase.allowedTools), tools),
      for (final MapEntry(:key, :value) in parsed.metadata.entries)
        Fact(key, value),
    ];
  }
}

/// [EditSkill]'s button. The library is read again once the explorer is
/// left, and the page with it.
class _EditButton extends ConsumerWidget {
  const _EditButton({required this.skill, required this.reload});

  final LibrarySkill skill;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FilledButton.icon(
    icon: const Icon(Icons.edit_outlined),
    label: Text(context.tr(LibraryPhrase.editSkill)),
    onPressed: () async {
      final changes = ref.read(promptChangesProvider);
      await Navigator.of(
        context,
      ).push(skillEditorRoute(ref, skill.name, project: skill.project));
      await changes.reload(skill.project);
      await reload();
    },
  );
}

/// [InstallSkill]'s button and picker, which own what is being installed
/// and where.
class _InstallRow extends ConsumerStatefulWidget {
  const _InstallRow({required this.package, required this.action});

  final SkillPackage package;
  final InstallSkill action;

  @override
  ConsumerState<_InstallRow> createState() => _InstallRowState();
}

class _InstallRowState extends ConsumerState<_InstallRow> {
  final _installing = ValueNotifier(false);
  late String? _destination = widget.action.destination;

  @override
  void dispose() {
    _installing.dispose();
    super.dispose();
  }

  Future<void> _install() {
    final importing = widget.action.importing;
    final install = PromptInstall(ref.read, target: _destination);
    return runInstall(
      context,
      _installing,
      replacing: install.replacingSkill(widget.package),
      install: () => install.skill(
        widget.package,
        verb: importing ? InstallVerb.import : InstallVerb.install,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => InstallRow(
    installing: _installing,
    label: context.tr(
      widget.action.importing
          ? SettingsPhrase.importSkill
          : TranscriptPhrase.installSkill,
    ),
    onInstall: _install,
    destination: _destination,
    onDestination: widget.action.choosable
        ? (value) => setState(() => _destination = value)
        : null,
  );
}

/// Why there is nothing to install, where Install would be.
class _Refusal extends StatelessWidget {
  const _Refusal(this.said);

  final Phrase said;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      context.tr(said),
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.error,
      ),
    );
  }
}
