import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/model/frontmatter.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/view/widgets/desk.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/prompts/own_prompts.dart";
import "../../app/prompts/skill_files.dart";
import "../../providers.dart";
import "../marketplace/marketplace_layout.dart";
import "../marketplace/marketplace_rows.dart";
import "../widgets/install_bar.dart";
import "../widgets/nothing.dart";
import "skill_editor.dart";

/// A full page showing one skill the library offers, laid out as the
/// marketplace lays out an entry, less the name its bar already says: the
/// description, the problems where its
/// frontmatter does not conform to the Agent Skills spec (which is where a
/// skill the loader skipped says why), its facts, the SKILL.md body rendered
/// and its files. Pushed from a skills settings row; back gesture closes.
class SkillViewPage extends ConsumerStatefulWidget {
  const SkillViewPage({
    super.key,
    required this.name,
    this.project,
    this.origin,
    this.editable = false,
  });

  final String name;

  /// The project whose library the skill was read from. Null is the default
  /// project, the way it is everywhere a project is named.
  final String? project;

  /// Where the entry came from, the settings row's own label: Inherited,
  /// Bundled or Not loaded. Null is the project's own, which says nothing.
  final String? origin;

  /// The project's own and writable: Edit opens its folder in the explorer.
  final bool editable;

  @override
  ConsumerState<SkillViewPage> createState() => _SkillViewPageState();
}

class _SkillViewPageState extends ConsumerState<SkillViewPage> {
  /// What the page shows once loaded, derived in [_load] and not in [build]:
  /// the parse, the problems and the sort are one answer per skill, and the
  /// file list is not built to change while the page is open.
  bool _found = false;
  Frontmatter? _parsed;
  List<String> _problems = const [];
  List<(String, Uint8List)> _otherFiles = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final detail = await skillDetail(
      ref.read(appConfigProvider),
      widget.name,
      project: widget.project,
    );
    if (!mounted) return;
    setState(() {
      _found = detail != null;
      _parsed = detail?.skillMd;
      _problems = detail?.problems ?? const [];
      _otherFiles = detail?.files ?? const [];
      _loading = false;
    });
  }

  /// Read again once the explorer is left, here and in the library.
  Future<void> _edit() async {
    final changes = ref.read(promptChangesProvider);
    await Navigator.of(
      context,
    ).push(skillEditorRoute(ref, widget.name, project: widget.project));
    await changes.reload(widget.project);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final parsed = _parsed;
    return DeskScaffold(
      appBar: PageBar(title: parsed?.name ?? widget.name),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !_found
          ? const Nothing(skillUnreadable)
          : ReadingColumn(
              slivers: [
                for (final part in _parts(context, parsed))
                  SliverToBoxAdapter(child: part),
              ],
            ),
    );
  }

  /// The skill as a page of the paper: where it came from, what it is for
  /// and Edit skill, what does not conform,
  /// the facts its frontmatter gives, its SKILL.md and its other files.
  List<Widget> _parts(BuildContext context, Frontmatter? parsed) {
    final theme = Theme.of(context);
    final facts = _facts;
    return [
      // No name: the bar above says it.
      if (widget.origin case final origin?)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: MarketplaceBadge(origin),
          ),
        ),
      if (parsed?.description case final words? when words.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            words,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (widget.editable)
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              icon: const Icon(Icons.edit_outlined),
              label: const Text("Edit skill"),
              onPressed: _edit,
            ),
          ),
        ),
      if (_problems.isNotEmpty) ...[
        const MarketplaceHeading("Why it is not loaded"),
        Text(
          "It does not conform to the Agent Skills spec:",
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        for (final problem in _problems)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text("• $problem", style: theme.textTheme.bodyMedium),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            widget.editable
                ? "Fix its SKILL.md with Edit skill."
                : "Fix the SKILL.md and import the skill again.",
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
      if (facts.isNotEmpty) ...[
        const MarketplaceHeading("Details"),
        FactTable(facts: facts),
      ],
      if (parsed != null) ...[
        const MarketplaceHeading("SKILL.md"),
        MarkdownText(parsed.body),
      ],
      if (_otherFiles.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: PackageFileList(entries: _otherFiles, sizeOf: formatSize),
        ),
    ];
  }

  /// The spec's optional fields the frontmatter carries, then its
  /// `metadata:` map, one fact a key.
  List<Fact> get _facts {
    final parsed = _parsed;
    if (parsed == null) return const [];
    final scalars = parsed.scalars;
    return [
      if (scalars["license"] case final license?) Fact("License", license),
      if (scalars["compatibility"] case final compatibility?)
        Fact("Compatibility", compatibility),
      if (scalars["allowed-tools"] case final tools?)
        Fact("Allowed tools", tools),
      for (final MapEntry(:key, :value) in parsed.metadata.entries)
        Fact(key, value),
    ];
  }
}
