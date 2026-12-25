import "dart:ffi" show DynamicLibrary;
import "dart:io" show Platform;

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;
import "package:sqlite3/open.dart" as sqlite;
import "package:entoli_shell/entoli_shell.dart" show LocalShell;
import "package:entoli_core/model/import/conversation_importer.dart";
import "package:entoli_core/model/import/import_context.dart";
import "package:entoli_core/model/import/import_source.dart";
import "package:entoli_core/model/import/prompt_importer.dart";
import "package:entoli_core/store/import/antigravity_import_source.dart";
import "package:entoli_core/store/import/claude_import_source.dart";
import "package:entoli_core/store/import/codex_import_source.dart";
import "package:entoli_core/store/import/import_ledger_store.dart";
import "package:entoli_core/store/import/t3code_import_source.dart";

import "../../core/platform/form_factor.dart" show isDesktop;
import "../../providers.dart";
import "app_import_targets.dart";

/// The ledger at `<dataDir>/imports.json`, one for every run on this machine.
final importLedgerStoreProvider = Provider<ImportLedgerStore>(
  (ref) => ImportLedgerStore(ref.watch(appConfigProvider)),
);

/// The context every source of a run is handed: the machine's filesystem and
/// home, a scratch folder for database copies, the ledger, the write side and
/// the collaborators the sources compose.
final importContextProvider = Provider<ImportContext>((ref) {
  useSystemSqlite();
  final config = ref.watch(appConfigProvider);
  final ledger = ref.watch(importLedgerStoreProvider);
  final targets = AppImportTargets(ref);
  final cache = ref.watch(cacheDirProvider);
  return ImportContext(
    fs: config.fs,
    home: LocalShell.machineHomeDir() ?? "",
    tempDir: p.join(cache, "import"),
    ledger: ledger,
    targets: targets,
    conversations: ConversationImporter(ledger: ledger, targets: targets),
    prompts: PromptImporter(targets),
    // Entoli's own directories are never read, whichever tool root points
    // there.
    excludedRoots: [config.dataDir, cache],
    env: Platform.environment,
  );
});

/// The four sources, in the order their cards are listed: T3Code last, since
/// its threads may be sessions it imported from Claude or Codex. The page
/// takes its cards from this list, so nothing in the UI names a tool.
final importSourcesProvider = Provider<List<ImportSource>>(
  (ref) => [
    ClaudeImportSource(ref.watch(importContextProvider)),
    CodexImportSource(ref.watch(importContextProvider)),
    T3CodeImportSource(ref.watch(importContextProvider)),
    AntigravityImportSource(ref.watch(importContextProvider)),
  ],
);

/// Whether this device can import at all: the sources read the machine's home
/// directory, which a phone does not have.
final importOfferedProvider = Provider<bool>((ref) => isDesktop);

/// sqlite3 loads the system's library itself. On Linux the runtime package
/// ships `libsqlite3.so.0` where only a development install adds the
/// unversioned name the package asks for first, so both are tried. Called
/// before any import reads a database, and by the tests that read one.
void useSystemSqlite() {
  if (!Platform.isLinux) return;
  sqlite.open.overrideFor(sqlite.OperatingSystem.linux, () {
    try {
      return DynamicLibrary.open("libsqlite3.so");
    } on ArgumentError {
      return DynamicLibrary.open("libsqlite3.so.0");
    }
  });
}
