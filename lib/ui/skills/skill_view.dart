import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/model/frontmatter.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/prompts/own_prompts.dart";
import "../../app/prompts/skill_files.dart";
import "../../providers.dart";
import "../widgets/install_bar.dart";
import "skill_editor.dart";

/// A full page showing one skill the library offers: its description, the
/// SKILL.md body rendered, its files, and — where its frontmatter does not
/// conform to the Agent Skills spec — the problems, which is where a skill
/// the loader skipped says why. Pushed from a skills settings row; back
/// gesture closes.
class SkillViewPage extends ConsumerStatefulWidget {
  const SkillViewPage({
    super.key,
    required this.name,
    this.project,
    required this.origin,
    this.editable = false,
  });

  final String name;

  /// The project whose library the skill was read from. Null is the default
  /// project, the way it is everywhere a project is named.
  final String? project;

  /// Where the entry came from — the settings row's own label, repeated here.
  final String origin;

  /// The project's own and writable: Edit opens its folder in the explorer.
  final bool editable;

  @override
  ConsumerState<SkillViewPage> createState() => _SkillViewPageState();
}

class _SkillViewPageState extends ConsumerState<SkillViewPage> {
  /// What the page shows once loaded, derived in [_load] and not in [build]:
  /// the parse, the problems and the sort are one answer per skill, and the
  /// file list is not built to change while the page is open.
  List<(String, Uint8List)>? _entries;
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
      _entries = detail == null ? null : const [];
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
    final theme = Theme.of(context);
    if (_loading) {
      return Scaffold(
        appBar: PageBar(title: widget.name),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final entries = _entries;
    if (entries == null) {
      return Scaffold(
        appBar: PageBar(title: widget.name),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              skillUnreadable,
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final parsed = _parsed;
    final name = parsed?.name ?? widget.name;

    return Scaffold(
      appBar: PageBar(
        title: name,
        actions: [
          if (widget.editable)
            PageAction.icon(
              icon: Icons.edit_outlined,
              label: "Edit",
              onPressed: _edit,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            "${widget.origin} · ${widget.name}",
            style: theme.textTheme.bodySmall,
          ),
          if (parsed != null) ...[
            if (parsed.description case final description?) ...[
              const SizedBox(height: 4),
              Text(description, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 8),
            for (final (label, value) in _specFields)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text("$label: $value", style: theme.textTheme.bodySmall),
              ),
          ],
          if (_problems.isNotEmpty) ...[
            const SizedBox(height: 16),
            _ProblemsCard(problems: _problems),
          ],
          if (parsed != null && parsed.metadata.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text("Metadata", style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final entry in parsed.metadata.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  "${entry.key}: ${entry.value}",
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
          const SizedBox(height: 24),
          Text("SKILL.md", style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (parsed != null)
            Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.all(16),
              child: MarkdownText(parsed.body),
            ),
          if (_otherFiles.isNotEmpty) ...[
            const SizedBox(height: 24),
            PackageFileList(entries: _otherFiles, sizeOf: formatSize),
          ],
        ],
      ),
    );
  }

  /// The spec's optional fields the frontmatter carries, as label-value rows
  /// under the description — the description itself sits above as prose, and
  /// the `metadata:` map has its own section, being a map rather than a
  /// scalar.
  List<(String, String)> get _specFields {
    final parsed = _parsed;
    if (parsed == null) return const [];
    final fields = <(String, String)>[];
    final license = parsed.scalars["license"];
    if (license != null) fields.add(("License", license));
    final compatibility = parsed.scalars["compatibility"];
    if (compatibility != null) fields.add(("Compatibility", compatibility));
    final allowedTools = parsed.scalars["allowed-tools"];
    if (allowedTools != null) fields.add(("Allowed tools", allowedTools));
    return fields;
  }
}

/// What does not conform, said plainly with the way out: the skill is not
/// loaded, and the fix is to edit and reinstall it. This card is where a
/// skill the loader skipped explains itself, beside the log line the load
/// wrote.
class _ProblemsCard extends StatelessWidget {
  const _ProblemsCard({required this.problems});

  final List<String> problems;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: theme.colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Not loaded — does not conform to the Agent Skills spec",
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final problem in problems)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                "• $problem",
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            "Fix the SKILL.md and import the skill again.",
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
        ],
      ),
    );
  }
}
