import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/import/import_source.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/transcript/translation.dart";

import "../../core/l10n/translation.dart";
import "../live_log.dart";
import "import_sources.dart";

/// What an import is doing: what is ticked, what a scan found, whether it is
/// writing, and the last report.
class ImportState {
  const ImportState({
    required this.sources,
    this.selection = const ImportSelection(tools: {}),
    this.scanning = false,
    this.scan,
    this.busy = false,
    this.report,
  });

  final List<ImportSource> sources;
  final ImportSelection selection;
  final bool scanning;
  final ImportScan? scan;
  final bool busy;
  final ImportReport? report;

  ImportState copyWith({
    ImportSelection? selection,
    bool? scanning,
    ImportScan? scan,
    bool clearScan = false,
    bool? busy,
    ImportReport? report,
    bool clearReport = false,
  }) => ImportState(
    sources: sources,
    selection: selection ?? this.selection,
    scanning: scanning ?? this.scanning,
    scan: clearScan ? null : scan ?? this.scan,
    busy: busy ?? this.busy,
    report: clearReport ? null : report ?? this.report,
  );
}

/// Drives a run: the welcome tour's cards and the Settings page read and
/// write the same selection here, scan the ticked sources and run them.
class ImportController extends Notifier<ImportState> {
  @override
  ImportState build() => ImportState(sources: ref.watch(importSourcesProvider));

  /// What the last run printed, kept until the next one starts. The notifier's
  /// own, not a build's: a rebuild keeps it, and a ChangeNotifier holds
  /// nothing a process has to release.
  final log = LiveLog();

  void toggleTool(ImportTool tool, bool on) {
    final selection = state.selection;
    final tools = {...selection.tools};
    on ? tools.add(tool) : tools.remove(tool);
    state = state.copyWith(
      // The review was of other tools: it goes with them, and with any folder
      // subset picked for them.
      selection: selection.copyWith(tools: tools, allFolders: true),
      clearScan: true,
      clearReport: true,
    );
  }

  void select(ImportSelection selection) =>
      state = state.copyWith(selection: selection);

  /// Scans [tools] — the ticked ones by default — and keeps the result, so
  /// the review page can show what each source found.
  Future<ImportScan?> scan([Set<ImportTool>? tools]) async {
    if (state.busy || state.scanning) return null;
    final chosen = tools ?? state.selection.tools;
    if (chosen.isEmpty) return null;
    final tr = ref.read(translationProvider);
    state = state.copyWith(
      scanning: true,
      selection: state.selection.copyWith(allFolders: true),
      clearScan: true,
      clearReport: true,
    );
    log.clear();
    try {
      final ledger = ref.read(importLedgerStoreProvider);
      await ledger.load();
      final scans = await Future.wait([
        for (final source in state.sources)
          if (chosen.contains(source.tool)) source.scan(),
      ]);
      final joined = ImportScan([for (final scan in scans) ...scan.tools]);
      if (ref.mounted) state = state.copyWith(scanning: false, scan: joined);
      return joined;
    } catch (e) {
      log.writeln(tr.devices.failedError(error: e));
      if (ref.mounted) state = state.copyWith(scanning: false);
      return null;
    }
  }

  /// Imports what [selection] asks for, one source after another; each
  /// conversation is recorded in the ledger as it lands, so a run stopped
  /// halfway keeps what it finished.
  Future<ImportReport?> run([ImportSelection? selection]) async {
    if (state.busy) return null;
    final chosen = selection ?? state.selection;
    if (chosen.tools.isEmpty) return null;
    final tr = ref.read(translationProvider);
    state = state.copyWith(busy: true, selection: chosen, clearReport: true);
    log.clear();
    try {
      final ledger = ref.read(importLedgerStoreProvider);
      await ledger.load();
      final reports = <ToolReport>[];
      for (final source in state.sources) {
        if (!chosen.runs(source.tool)) continue;
        log.writeln(source.tool.label);
        final report = await source.import(chosen);
        reports.addAll(report.tools);
        for (final issue in report.issues) {
          log.writeln("  $issue");
        }
      }
      final report = ImportReport(reports);
      if (ref.mounted) state = state.copyWith(busy: false, report: report);
      return report;
    } catch (e) {
      log.writeln(tr.devices.failedError(error: e));
      if (ref.mounted) state = state.copyWith(busy: false);
      return null;
    } finally {
      if (ref.mounted) {
        try {
          await ref.read(importContextProvider).targets.refresh();
        } catch (e) {
          logFailure("import", "could not refresh after an import", e);
        }
      }
    }
  }
}

final importControllerProvider =
    NotifierProvider<ImportController, ImportState>(ImportController.new);
