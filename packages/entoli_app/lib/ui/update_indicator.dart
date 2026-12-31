import "dart:async";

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
/// can turn it off; dismissing it keeps it away for the rest of this update,
/// and a completed one takes itself away after a few seconds.
class UpdateIndicator extends ConsumerStatefulWidget {
  const UpdateIndicator({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateIndicator> createState() => _UpdateIndicatorState();
}

class _UpdateIndicatorState extends ConsumerState<UpdateIndicator> {
  /// How long a completed update stays on screen.
  static const _linger = Duration(seconds: 5);

  NoticeHandle? _notice;
  Timer? _dismissAt;
  bool _dismissed = false;
  bool _syncScheduled = false;

  /// The stage the last status was at, to tell a new download from the one
  /// that is already under way.
  UpdateStage? _stage;

  void _scheduleSync() {
    if (_syncScheduled || !mounted) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      _sync();
    });
    // The calls come from listeners, outside a build, so nothing else has
    // asked for the frame the callback waits on.
    WidgetsBinding.instance.scheduleFrame();
  }

  void _sync() {
    if (!mounted) return;
    final status = ref.read(updateStatusProvider);
    final on = ref.read(appSettingsProvider).updateIndicators;
    // A download that starts after one finished or failed is a new update,
    // and what became of the last one does not carry over to it.
    if (status?.stage == UpdateStage.downloading &&
        _stage != UpdateStage.downloading) {
      _dismissed = false;
    }
    _stage = status?.stage;
    if (!on || status == null || status.stage == UpdateStage.failed) {
      _dismissAt?.cancel();
      _dismissAt = null;
      _notice?.dismiss();
      _notice = null;
      // Between updates, or with the setting off, nothing is remembered as
      // dismissed: the next update, or the setting back on, starts clean.
      _dismissed = false;
      return;
    }
    if (_dismissed) return;
    final tr = context.tr;
    final done = status.stage == UpdateStage.done;
    final message = done
        ? tr.settings.updateCompleted
        : tr.settings.newUpdateFoundUpdating;
    final progress = done ? 1.0 : status.progress;
    final label = updateProgressLabel(status);
    final notice = _notice;
    if (notice != null && notice.isActive) {
      notice.update(message: message, progress: progress, progressLabel: label);
    } else {
      // Null where there is no overlay yet; the next sync tries again.
      _notice = showProgressNotice(
        context,
        message: message,
        progress: progress,
        progressLabel: label,
        onGone: () {
          _dismissAt?.cancel();
          _dismissAt = null;
          _notice = null;
          _dismissed = true;
        },
      );
    }
    // The update is over and nothing more will come: it says so for a few
    // seconds, then goes the way a dismissed one does and does not return.
    if (done && _notice != null) _dismissAt ??= Timer(_linger, _takeAway);
  }

  void _takeAway() {
    _dismissAt = null;
    if (!mounted) return;
    _notice?.dismiss();
    _notice = null;
    _dismissed = true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleSync();
  }

  @override
  void dispose() {
    _dismissAt?.cancel();
    _notice?.dismiss();
    super.dispose();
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
