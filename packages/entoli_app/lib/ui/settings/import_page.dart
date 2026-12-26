import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/view/chat/widgets/message_text.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";

import "../../app/import/import_controller.dart";
import "../../core/l10n/translation.dart";
import "../widgets/checkbox_card.dart";
import "../widgets/section_header.dart";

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
    final tools = widget.tools;
    if (tools == null || tools.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(importControllerProvider.notifier);
      final selection = ref.read(importControllerProvider).selection;
      controller.select(selection.withTools({...tools}, allFolders: true));
      unawaited(controller.scan());
    });
  }

  void _update(ImportSelection Function(ImportSelection) change) {
    final controller = ref.read(importControllerProvider.notifier);
    final selection = ref.read(importControllerProvider).selection;
    controller.select(change(selection));
  }

  Future<void> _scan() => guarded(
    context,
    () => ref.read(importControllerProvider.notifier).scan(),
  );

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
                  Row(
                    children: [
                      FilledButton(
                        onPressed: busy || selection.tools.isEmpty
                            ? null
                            : _scan,
                        child: Text(
                          state.scanning
                              ? tr.devices.importScanning
                              : tr.devices.importScan,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (scan == null && report == null)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => Navigator.of(context).pop(false),
                          child: Text(tr.devices.importSkip),
                        ),
                    ],
                  ),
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
                  else if (scan != null) ...[
                    const SizedBox(height: 8),
                    _Review(
                      scan: scan,
                      selection: selection,
                      busy: busy,
                      onInclude: _update,
                      onRun: _run,
                      onSkip: () => Navigator.of(context).pop(false),
                    ),
                  ],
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
    // A source that is not installed and left no lines to say why has nothing
    // to pick: its card says so.
    final sources = [
      for (final tool in scan)
        if (tool.found || tool.issues.isNotEmpty) tool,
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
            onChoice: (change) => onInclude(
              (s) => s.withChoice(tool.tool, change(s.of(tool.tool))),
            ),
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

/// One source's share of "What to import": the kinds it found, its projects
/// and whether those take the source folder as their project folder.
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
    final theme = Theme.of(context);
    final projects = tool.projects;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ToolHeading(logo: tool.tool.logo, label: tool.tool.label),
          if (tool.issues.isNotEmpty)
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final issue in tool.issues) _issueLine(issue)],
              ),
            ),
          const SizedBox(height: 4),
          if (tool.conversations > 0)
            _toggle(
              title: tr.devices.importChats,
              enabled: !busy,
              value: choice.chats,
              onChanged: (v) => onChoice((c) => c.copyWith(chats: v)),
            ),
          if (tool.instructions > 0)
            _toggle(
              title: tr.devices.importInstructions,
              enabled: !busy,
              value: choice.instructions,
              onChanged: (v) => onChoice((c) => c.copyWith(instructions: v)),
            ),
          if (tool.skills > 0 || tool.agents > 0)
            _toggle(
              title: tr.devices.importSkillsAgents,
              enabled: !busy,
              value: choice.skillsAgents,
              onChanged: (v) => onChoice((c) => c.copyWith(skillsAgents: v)),
            ),
          if (tool.mcpServers > 0)
            _toggle(
              title: tr.devices.importMcpServers,
              enabled: !busy,
              value: choice.mcp,
              onChanged: (v) => onChoice((c) => c.copyWith(mcp: v)),
            ),
          if (projects.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(left: 34, top: 8),
              child: Text(
                tr.devices.importProjectsHeading,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final project in projects)
              _toggle(
                title: project.name,
                enabled: !busy,
                subtitle: project.folder,
                value: choice.includesFolder(project.folder),
                onChanged: (v) => onChoice((c) {
                  final picked = {
                    ...(c.projectFolders ?? projects.map((p) => p.folder)),
                  };
                  v
                      ? picked.add(project.folder)
                      : picked.remove(project.folder);
                  return c.copyWith(projectFolders: picked);
                }),
              ),
            _toggle(
              title: tr.devices.importSetProjectFolders,
              enabled: !busy,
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
  return parts.isEmpty ? tr.devices.importNothingToImport : parts.join(" · ");
}

/// A checkbox under a source's heading, indented to line up with its title.
Widget _toggle({
  required String title,
  String? subtitle,
  required bool value,
  required bool enabled,
  required void Function(bool) onChanged,
}) => Padding(
  padding: const EdgeInsets.only(left: 34),
  child: CheckboxListTile(
    value: value,
    onChanged: enabled ? (v) => onChanged(v ?? false) : null,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    controlAffinity: ListTileControlAffinity.leading,
    dense: true,
    contentPadding: EdgeInsets.zero,
  ),
);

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
                _ToolHeading(logo: tool.tool.logo, label: tool.tool.label),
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
  final tr = context.tr;
  final theme = Theme.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 4),
      Text(
        tr.devices.importFailedHeading,
        style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      for (final kind in tool.failedKinds) ...[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            "• ${_kindLabel(context, kind.kind)}",
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (kind.issues.isNotEmpty)
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final issue in kind.issues) _issueLine(issue, indent: 14),
              ],
            ),
          ),
      ],
    ],
  );
}

/// A line about what an import could not read or write: the chat's error red.
Widget _issueLine(String issue, {double indent = 34}) => Padding(
  padding: EdgeInsets.only(left: indent, top: 2),
  child: ErrorMessageText(issue),
);

/// One error on its own, selectable so the text can be copied out.
Widget _errorLine(String text) => SelectionArea(child: ErrorMessageText(text));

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
  const _ToolHeading({required this.logo, required this.label});

  final ProviderLogo logo;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ProviderLogoMark(logo, size: 24),
      const SizedBox(width: 10),
      Expanded(
        child: Text(label, style: Theme.of(context).textTheme.titleSmall),
      ),
    ],
  );
}
