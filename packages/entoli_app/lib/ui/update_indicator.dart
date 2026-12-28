import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../app/update_indicator.dart";
import "../core/l10n/translation.dart";
import "../providers.dart";

/// Shows the automatic update in a persistent notice at the top of the app:
/// its progress while it downloads and its completion once in place. Settings
/// can turn it off; dismissing it keeps it away for the rest of this update.
class UpdateIndicator extends ConsumerStatefulWidget {
  const UpdateIndicator({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateIndicator> createState() => _UpdateIndicatorState();
}

class _UpdateIndicatorState extends ConsumerState<UpdateIndicator> {
  NoticeHandle? _notice;
  bool _dismissed = false;
  bool _syncScheduled = false;

  void _scheduleSync() {
    if (_syncScheduled || !mounted) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      _sync();
    });
  }

  void _sync() {
    if (!mounted) return;
    final status = ref.read(updateStatusProvider);
    final on = ref.read(appSettingsProvider).updateIndicators;
    if (!on || status == null || status.stage == UpdateStage.failed) {
      _notice?.dismiss();
      _notice = null;
      if (status == null) _dismissed = false;
      return;
    }
    if (_dismissed) return;
    final tr = context.tr;
    final (message, progress) = switch (status.stage) {
      UpdateStage.downloading => (
        tr.settings.newUpdateFoundUpdating,
        status.progress,
      ),
      UpdateStage.done => (tr.settings.updateCompleted, 1.0),
      UpdateStage.failed => (tr.settings.newUpdateFoundUpdating, null),
    };
    if (_notice case final notice?) {
      notice.update(message: message, progress: progress);
    } else {
      _notice = showProgressNotice(
        context,
        message: message,
        progress: progress,
        onGone: () {
          _notice = null;
          _dismissed = true;
        },
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleSync();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<UpdateStatus?>(updateStatusProvider, (_, _) => _scheduleSync());
    ref.listen<bool>(
      appSettingsProvider.select((settings) => settings.updateIndicators),
      (_, _) => _scheduleSync(),
    );
    return widget.child;
  }
}
