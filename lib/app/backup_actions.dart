import "package:entoli_core/model/l10n/phrases.dart";
import "dart:async";
import "dart:io";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/backup_handoff.dart" show backupFileTypes;
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/phrases.dart";
import "../core/platform/platform.dart" as platform;
import "../data/backup.dart";
import "../providers.dart";
import "live_log.dart";

/// Whether a backup is being written or restored, which holds both buttons
/// wherever they are drawn.
final backupBusyProvider = NotifierProvider<BackupBusy, bool>(BackupBusy.new);

/// Everything the app holds, out as one file and back in. The format is
/// `data/backup.dart`'s; this is the two directions, and what is checked
/// before the second goes ahead.
class BackupBusy extends Notifier<bool> {
  @override
  bool build() {
    ref.onDispose(log.dispose);
    return false;
  }

  /// What the last export or restore printed, kept until the next starts.
  final log = LiveLog();

  /// [work], unless one is already running.
  Future<T?> run<T>(Future<T> Function() work) async {
    if (state) return null;
    state = true;
    log.clear();
    try {
      return await work();
    } catch (e) {
      log.writeln(
        ref.read(translationProvider)(DevicesPhrase.failedError, {"error": e}),
      );
      rethrow;
    } finally {
      if (ref.mounted) state = false;
    }
  }

  /// Writes a backup where the user says, and how big it came out; null where
  /// they cancelled.
  Future<int?> export() async {
    final config = ref.read(appConfigProvider);
    final tr = ref.read(translationProvider);
    // The file rather than the notifier, which is the whole app's to build.
    final settings = AppSettings.load(config);
    final providerKeys = settings.backupProviderKeys
        ? ref
              .read(appSecretsProvider)
              .providerKeys(settings.llmProviders.map((p) => p.id))
        : const <String, String>{};
    var size = 0;
    final saved = await ref
        .read(backupHandoffProvider)
        .save(
          backupFilename(DateTime.now()),
          // Held from the write, not the save dialog before it.
          (path) => _held(BackupWork.writing, () async {
            log.writeln(tr(DevicesPhrase.writingTheBackup));
            await ref.read(chatRepositoryProvider).cards.save();
            await writeBackup(
              config,
              path,
              log: log,
              providerKeys: providerKeys,
            );
            if (providerKeys.isNotEmpty) {
              log.writeln(
                tr.count(
                  providerKeys.length,
                  DevicesPhrase.withNProviderKey,
                  DevicesPhrase.withNProviderKeys,
                ),
              );
            }
            size = await File(path).length();
            log.writeln(
              tr(DevicesPhrase.wroteSize, {"size": formatSize(size)}),
            );
          }),
          types: backupFileTypes.named(tr(ModelPhrase.entoliBackup)),
        );
    if (!saved) log.writeln(tr(DevicesPhrase.cancelled));
    return saved ? size : null;
  }

  /// Why a restore cannot start now, if it cannot. A courtesy rather than a
  /// safeguard: the restart stops a running turn either way.
  String? get refusal =>
      ref.read(agentBackendProvider).runningTurns.value.isEmpty
      ? null
      : ref.read(translationProvider)(DevicesPhrase.aTurnIsStillRunning);

  /// The backup the user picks, opened to say what is in it; null where they
  /// picked nothing. Throws [BackupFormatException] for a file that is not one.
  Future<Backup?> pick() async {
    final path = await ref.read(backupHandoffProvider).pick();
    return path == null ? null : openBackup(path);
  }

  /// Replaces everything with [backup] and starts the app again on it. The
  /// restore runs inside the restart, with no session over the files it
  /// replaces: everything that writes to them belongs to the session.
  Future<void> restore(Backup backup) {
    final config = ref.read(appConfigProvider);
    log.writeln(
      ref.read(translationProvider)(
        DevicesPhrase.restoringPathEntoliStartsAgain,
        {"path": backup.path},
      ),
    );
    final restart = ref.read(appRestartProvider);
    // Read now: the restart disposes this provider before it ends.
    final secrets = ref.read(appSecretsProvider);
    // The cards pressed since the last save are of the data being replaced.
    ref.read(chatRepositoryProvider).cards.discard();
    return _held(
      BackupWork.restoring,
      () => restart.restart(
        // The platform's, which gets past proot's mode-0000 stubs an
        // earlier restore left behind, and the read-only skills.
        whileStopped: () async {
          await restoreBackup(config, backup, deleteTree: platform.deleteTree);
          // Into the store, once the files they belong to are back.
          await secrets.setProviderKeys(backup.providerKeys);
        },
      ),
    );
  }

  /// [body], with the app held open off screen while it runs. The port is
  /// read first: a restore's restart disposes this provider before it ends.
  Future<T> _held<T>(BackupWork work, Future<T> Function() body) async {
    final background = ref.read(backgroundWorkProvider);
    unawaited(background.backingUp(work));
    try {
      return await body();
    } finally {
      unawaited(background.backingUp(null));
    }
  }
}

/// What a restore's confirm says about [backup].
String describeBackup(Backup backup, Translation tr, {DateTime? now}) {
  final made = backup.createdAt;
  final size = formatSize(backup.size);
  if (made == null) {
    return tr.count(
      backup.chats,
      DevicesPhrase.aBackupHoldingNChat,
      DevicesPhrase.aBackupHoldingNChats,
      {"size": size},
    );
  }
  return tr.count(
    backup.chats,
    DevicesPhrase.aBackupFromAgeHoldingNChat,
    DevicesPhrase.aBackupFromAgeHoldingNChats,
    {
      "age": formatAge((now ?? DateTime.now()).difference(made), tr),
      "size": size,
    },
  );
}
