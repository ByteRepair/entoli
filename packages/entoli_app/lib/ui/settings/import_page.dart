import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/view/chat/widgets/message_text.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";

import "../../app/import/import_controller.dart";
import "../../core/l10n/translation.dart";
import "../widgets/checkbox_card.dart";
import "../widgets/section_header.dart";

/// Where a source's options sit under its heading, lined up with its name.
const _inset = 34.0;

/// The import from other tools: pick the tools, scan what they hold, review
/// what comes in and run it, then read the report. The cards are the sources
/// the controller is given, so this page names no tool of its own.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key, this.tools});

  /// The tools already ticked, as the welcome tour's cards were; when given,
  /// the page starts scanning them.
  final Set<ImportTool>? tools;

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(importControllerProvider.notifier);
      final state = ref.read(importControllerProvider);
      final tools = widget.tools;
      if (tools != null && tools.isNotEmpty) {
        controller.select(state.selection.withTools({...tools}));
        // The tour's tick already scanned; keep that read.
        if (state.scan == null) unawaited(controller.scan());
      } else {
        unawaited(controller.scan());
      }
    });
  }

  void _update(ImportSelection Function(ImportSelection) change) {
    final controller = ref.read(importControllerProvider.notifier);
    final selection = ref.read(importControllerProvider).selection;
    controller.select(change(selection));
  }

  Future<void> _run() =>
      guarded(context, () => ref.read(importControllerProvider.notifier).run());

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final state = ref.watch(importControllerProvider);
    final controller = ref.read(importControllerProvider.notifier);
    final selection = state.selection;
    final scan = state.scan;
    final report = state.report;
    final busy = state.active;
    final scans = {
      for (final tool in scan ?? const <ToolScan>[]) tool.tool: tool,
    };

    return Scaffold(
      appBar: PageBar(title: tr.devices.importFromOtherTools),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The report stands alone: what was scanned and ticked is
                  // no longer what the page is about.
                  if (report == null) ...[
                    SectionHeader(
                      tr.devices.importFromOtherTools,
                      description: tr.devices.importFromOtherToolsDescription,
                      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
                    ),
                    for (final source in state.sources)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: CheckboxCard(
                          checked: selection.tools.contains(source.tool),
                          onChanged: (on) =>
                              controller.toggleTool(source.tool, on),
                          title: source.tool.label,
                          subtitle: switch (scans[source.tool]) {
                            final found? => _scanLine(context, found),
                            _ => null,
                          },
                          leading: ProviderLogoMark(source.tool.logo, size: 32),
                          enabled: !busy,
                        ),
                      ),
                    const SizedBox(height: 8),
                  ],
                  BusyBar.showing(state.active),
                  if (state.error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _errorLine(error),
                    ),
                  if (report != null)
                    _Report(
                      report: report,
                      onDone: () => Navigator.of(context).pop(true),
                    )
                  else if (scan != null && selection.tools.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _Review(
                      scan: scan,
                      selection: selection,
                      busy: busy,
                      onInclude: _update,
                      onRun: _run,
                      onSkip: () => Navigator.of(context).pop(false),
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => Navigator.of(context).pop(false),
                            child: Text(tr.devices.importSkip),
                          ),
                          if (state.scanning) ...[
                            const SizedBox(width: 8),
                            Text(
                              tr.devices.importScanning,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the scan found, what of each source to take, and the button that takes
/// it.
class _Review extends StatelessWidget {
  const _Review({
    required this.scan,
    required this.selection,
    required this.busy,
    required this.onInclude,
    required this.onRun,
    required this.onSkip,
  });

  final ImportScan scan;
  final ImportSelection selection;
  final bool busy;
  final void Function(ImportSelection Function(ImportSelection)) onInclude;
  final Future<void> Function() onRun;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    // Only the ticked sources, and of those only one with something to pick or
    // a line to say why it has nothing: a source that is not installed says so
    // on its card.
    final sources = [
      for (final tool in scan)
        if (selection.tools.contains(tool.tool) &&
            (tool.found || tool.issues.isNotEmpty))
          tool,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sources.isNotEmpty)
          SectionHeader(
            tr.devices.importIncludeHeading,
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
          ),
        for (final tool in sources)
          _SourceOptions(
            tool: tool,
            choice: selection.of(tool.tool),
            busy: busy,
            onChoice: (change) =>
                onInclude((s) => s.updateChoice(tool.tool, change)),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton(
              onPressed: busy ? null : () => unawaited(onRun()),
              child: Text(tr.devices.importRun),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: busy ? null : onSkip,
              child: Text(tr.devices.importSkip),
            ),
          ],
        ),
      ],
    );
  }
}

/// One source's share of "What to import": the kinds it can bring over, its
/// projects and whether those take the source folder as their project folder.
class _SourceOptions extends StatelessWidget {
  const _SourceOptions({
    required this.tool,
    required this.choice,
    required this.busy,
    required this.onChoice,
  });

  final ToolScan tool;
  final ImportChoice choice;
  final bool busy;
  final void Function(ImportChoice Function(ImportChoice)) onChoice;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final projects = tool.projects;
    final skillsAgents = [
      if (tool.skills > 0) tr.devices.importSkillsCount(n: tool.skills),
      if (tool.agents > 0) tr.devices.importAgentsCount(n: tool.agents),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ToolHeading(tool.tool),
          if (tool.issues.isNotEmpty) _issueBlock(tool.issues),
          const SizedBox(height: 4),
          _option(
            tr.devices.importChatsCount(n: tool.conversations),
            value: choice.chats,
            onChanged: (v) => onChoice((c) => c.copyWith(chats: v)),
          ),
          _option(
            tr.devices.importInstructionsCount(n: tool.instructions),
            value: choice.instructions,
            onChanged: (v) => onChoice((c) => c.copyWith(instructions: v)),
          ),
          _option(
            skillsAgents.isEmpty
                ? tr.devices.importSkillsAgents
                : skillsAgents.join(" · "),
            value: choice.skillsAgents,
            onChanged: (v) => onChoice((c) => c.copyWith(skillsAgents: v)),
          ),
          _option(
            tr.devices.importMcpCount(n: tool.mcpServers),
            value: choice.mcp,
            onChanged: (v) => onChoice((c) => c.copyWith(mcp: v)),
          ),
          if (projects.isNotEmpty) ...[
            _caption(context, tr.devices.importProjectsHeading),
            for (final project in projects)
              _option(
                project.name,
                subtitle: project.folder,
                value: choice.includesFolder(project.folder),
                onChanged: (v) => onChoice(
                  (c) => c.withFolder(
                    project.folder,
                    v,
                    projects.map((p) => p.folder),
                  ),
                ),
              ),
            _option(
              tr.devices.importSetProjectFolders,
              subtitle: tr.devices.importSetProjectFoldersNote,
              value: choice.setProjectFolders,
              onChanged: (v) =>
                  onChoice((c) => c.copyWith(setProjectFolders: v)),
            ),
          ],
        ],
      ),
    );
  }

  /// A checkbox under the source's heading, off while a run is under way.
  Widget _option(
    String title, {
    String? subtitle,
    required bool value,
    required void Function(bool) onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(left: _inset),
    child: CheckboxListTile(
      value: value,
      onChanged: busy ? null : (v) => onChanged(v ?? false),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      contentPadding: EdgeInsets.zero,
    ),
  );
}

/// One line about what the scan found for a source, under its card.
String _scanLine(BuildContext context, ToolScan tool) {
  final tr = context.tr;
  if (!tool.found) {
    return tool.issues.isEmpty
        ? tr.devices.importNotInstalled
        : tr.devices.importScanFailed;
  }
  final parts = <String>[
    if (tool.conversations > 0)
      tr.devices.importChatsCount(n: tool.conversations),
    if (tool.projects.isNotEmpty)
      tr.devices.importProjectsCount(n: tool.projects.length),
    if (tool.instructions > 0)
      tr.devices.importInstructionsCount(n: tool.instructions),
    if (tool.skills > 0) tr.devices.importSkillsCount(n: tool.skills),
    if (tool.agents > 0) tr.devices.importAgentsCount(n: tool.agents),
    if (tool.mcpServers > 0) tr.devices.importMcpCount(n: tool.mcpServers),
    if (tool.alreadyImported > 0)
      tr.devices.importAlreadyCount(n: tool.alreadyImported),
  ];
  if (parts.isEmpty) {
    return tool.issues.isEmpty
        ? tr.devices.importNothingToImport
        : tr.devices.importScanFailed;
  }
  return parts.join(" · ");
}

/// What was written, and what each source could not do.
class _Report extends StatelessWidget {
  const _Report({required this.report, required this.onDone});

  final ImportReport report;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        for (final tool in report)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ToolHeading(tool.tool),
                const SizedBox(height: 4),
                Text(
                  [
                    tr.devices.importReportImported(n: tool.imported),
                    if (tool.skipped > 0)
                      tr.devices.importReportSkipped(n: tool.skipped),
                    if (tool.failed > 0)
                      tr.devices.importReportFailed(n: tool.failed),
                  ].join(" · "),
                  style: theme.textTheme.bodySmall,
                ),
                if (tool.notes.isNotEmpty) _noteBlock(context, tool.notes),
                if (tool.failedKinds.isNotEmpty) _failures(context, tool),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(onPressed: onDone, child: Text(tr.common.done)),
        ),
      ],
    );
  }
}

/// The kinds that could not run or arrived incomplete, and what each could not
/// read or write.
Widget _failures(BuildContext context, ToolReport tool) {
  final theme = Theme.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _caption(context, context.tr.devices.importFailedHeading, top: 4),
      for (final kind in tool.failedKinds) ...[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            "• ${_kindLabel(context, kind.kind)}",
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (kind.issues.isNotEmpty) _issueBlock(kind.issues, indent: 14),
      ],
    ],
  );
}

/// [lines] laid one under another, selectable so they can be copied out.
Widget _lineBlock(
  Iterable<String> lines,
  Widget Function(String) line, {
  double indent = _inset,
}) => SelectionArea(
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final text in lines)
        Padding(
          padding: EdgeInsets.only(left: indent, top: 2),
          child: line(text),
        ),
    ],
  ),
);

/// A source's lines about what it could not read or write, in the error red.
Widget _issueBlock(Iterable<String> issues, {double indent = _inset}) =>
    _lineBlock(issues, ErrorMessageText.new, indent: indent);

/// One error on its own.
Widget _errorLine(String text) => _issueBlock([text], indent: 0);

/// Lines about what was done to make an item fit: not a failure, so in the
/// body ink rather than the error red.
Widget _noteBlock(BuildContext context, Iterable<String> notes) {
  final theme = Theme.of(context);
  final style = theme.textTheme.bodySmall?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
  return _lineBlock(notes, (note) => Text(note, style: style));
}

/// A caption over a source's projects, or over the report's failures.
Widget _caption(BuildContext context, String text, {double top = 8}) => Padding(
  padding: EdgeInsets.only(left: _inset, top: top),
  child: Text(
    text,
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
  ),
);

String _kindLabel(BuildContext context, ImportKind kind) {
  final tr = context.tr;
  return switch (kind) {
    ImportKind.chats => tr.devices.importChats,
    ImportKind.instructions => tr.devices.importInstructions,
    ImportKind.skills => tr.devices.importSkills,
    ImportKind.agents => tr.devices.importAgents,
    ImportKind.mcpServers => tr.devices.importMcpServers,
  };
}

/// One source's mark and name, heading its options or its place in the
/// report.
class _ToolHeading extends StatelessWidget {
  const _ToolHeading(this.tool);

  final ImportTool tool;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ProviderLogoMark(tool.logo, size: 24),
      const SizedBox(width: 10),
      Expanded(
        child: Text(tool.label, style: Theme.of(context).textTheme.titleSmall),
      ),
    ],
  );
}
