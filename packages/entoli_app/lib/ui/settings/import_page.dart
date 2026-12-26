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
      controller.select(
        selection.copyWith(tools: {...tools}, allFolders: true),
      );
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
                      onProject: (folder, on, all) => _update((s) {
                        final next = {...(s.projectFolders ?? all)};
                        on ? next.add(folder) : next.remove(folder);
                        return s.copyWith(projectFolders: next);
                      }),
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

/// What the scan found, what of it to take, and the button that takes it.
class _Review extends StatelessWidget {
  const _Review({
    required this.scan,
    required this.selection,
    required this.busy,
    required this.onProject,
    required this.onInclude,
    required this.onRun,
    required this.onSkip,
  });

  final ImportScan scan;
  final ImportSelection selection;
  final bool busy;
  final void Function(String folder, bool on, Set<String> all) onProject;
  final void Function(ImportSelection Function(ImportSelection)) onInclude;
  final Future<void> Function() onRun;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final projects = <String, ImportedProject>{};
    for (final tool in scan) {
      for (final project in tool.projects) {
        projects.putIfAbsent(project.folder, () => project);
      }
    }
    final folders = projects.keys.toList()..sort();
    final allFolders = projects.keys.toSet();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final tool in scan)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ToolHeading(
                  logo: tool.tool.logo,
                  label: tool.tool.label,
                  subtitle: _scanLine(context, tool),
                ),
                if (tool.issues.isNotEmpty)
                  SelectionArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final issue in tool.issues) _issueLine(issue),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (folders.isNotEmpty) ...[
          SectionHeader(
            tr.devices.importProjectsHeading,
            padding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
          ),
          for (final folder in folders)
            _toggle(
              context,
              title: projects[folder]!.name,
              subtitle: folder,
              value: selection.includesFolder(folder),
              onChanged: (v) => onProject(folder, v, allFolders),
            ),
        ],
        SectionHeader(
          tr.devices.importIncludeHeading,
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
        ),
        _toggle(
          context,
          title: tr.devices.importChats,
          value: selection.chats,
          onChanged: (v) => onInclude((s) => s.copyWith(chats: v)),
        ),
        _toggle(
          context,
          title: tr.devices.importInstructions,
          value: selection.instructions,
          onChanged: (v) => onInclude((s) => s.copyWith(instructions: v)),
        ),
        _toggle(
          context,
          title: tr.devices.importSkillsAgents,
          value: selection.skillsAgents,
          onChanged: (v) => onInclude((s) => s.copyWith(skillsAgents: v)),
        ),
        _toggle(
          context,
          title: tr.devices.importMcpServers,
          value: selection.mcp,
          onChanged: (v) => onInclude((s) => s.copyWith(mcp: v)),
        ),
        _toggle(
          context,
          title: tr.devices.importSetProjectFolders,
          subtitle: tr.devices.importSetProjectFoldersNote,
          value: selection.setProjectFolders,
          onChanged: (v) => onInclude((s) => s.copyWith(setProjectFolders: v)),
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

  Widget _toggle(
    BuildContext context, {
    required String title,
    String? subtitle,
    required bool value,
    required void Function(bool) onChanged,
  }) => CheckboxListTile(
    value: value,
    onChanged: busy ? null : (v) => onChanged(v ?? false),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    controlAffinity: ListTileControlAffinity.leading,
    dense: true,
    contentPadding: EdgeInsets.zero,
  );

  static String _scanLine(BuildContext context, ToolScan tool) {
    if (!tool.found) {
      return tool.issues.isEmpty
          ? context.tr.devices.importNotInstalled
          : context.tr.devices.importScanFailed;
    }
    final tr = context.tr;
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

/// One source's mark and name, with a line under them where there is one.
class _ToolHeading extends StatelessWidget {
  const _ToolHeading({required this.logo, required this.label, this.subtitle});

  final ProviderLogo logo;
  final String label;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = this.subtitle;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProviderLogoMark(logo, size: 24),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.titleSmall),
              if (subtitle != null)
                Text(subtitle, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}
