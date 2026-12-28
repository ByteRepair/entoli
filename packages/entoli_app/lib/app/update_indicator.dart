import "package:entoli_core/model/app_update.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

/// What the automatic update is doing, for the notice that follows it; null
/// before a newer release is found.
class UpdateStatusNotifier extends Notifier<UpdateStatus?> {
  @override
  UpdateStatus? build() => null;

  void report(UpdateStatus status) {
    // The check outlives a session swapped in by a restore.
    if (!ref.mounted) return;
    state = status;
  }
}

final updateStatusProvider =
    NotifierProvider<UpdateStatusNotifier, UpdateStatus?>(
      UpdateStatusNotifier.new,
    );
