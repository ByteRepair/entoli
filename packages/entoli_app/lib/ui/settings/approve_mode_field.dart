import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart" show resolvedSettingsProvider;
import "scoped.dart";

/// An [ApproveMode] at [at], whichever gate it is: the agent's commands, or
/// Cephalon's actions. Auto is off with no classifier to judge, and says so.
class ApproveModeField extends ConsumerWidget {
  const ApproveModeField({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    this.options,
    this.description,
    this.aboutAuto,
    this.aboutNoClassifier,
  });

  final Setting<ApproveMode> setting;
  final ScopeAddress at;
  final String title;

  /// What each mode is called, the agent's commands' words where null.
  final Map<ApproveMode, String>? options;

  /// Said under it where auto has nothing to add.
  final String? description;

  /// Said under it on auto, the agent's commands' words where null.
  final String? aboutAuto;

  /// The same, where there is no classifier to judge.
  final String? aboutNoClassifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final noClassifier =
        ref.watch(resolvedSettingsProvider).classifierProviderId == null;
    final auto = scope.resolve(setting) == ApproveMode.auto;
    return ScopedChoice(
      setting: setting,
      at: at,
      title: title,
      options: options ?? approveModeLabels.said(context.tr),
      disabled: {if (noClassifier) ApproveMode.auto},
      description: !auto
          ? description
          : noClassifier
          ? aboutNoClassifier ?? context.tr.settings.noClassifierModelSetAuto
          : aboutAuto ?? context.tr.settings.theClassifierCanAlsoRefuse,
    );
  }
}
