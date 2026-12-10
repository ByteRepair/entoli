import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";

import "package:entoli_core/model/settings/keys.dart";

import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:entoli_core/view/translation.dart";

import "../../app/settings/scope.dart" show ScopeAddress, scopeAt;
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "resettable_field.dart";

/// How long a new chat in [project] lives, where null inherits: the project's
/// Temporary chat, a built-in project's own, then the app's, named in the
/// Default entry. With [projectAt], it is the project's own field, at that
/// address, inheriting past the project.
class TempChatTtlField extends ConsumerWidget {
  const TempChatTtlField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.project,
    this.label,
    this.projectAt,
  });

  final TempChatTtl? value;
  final ValueChanged<TempChatTtl?> onChanged;
  final String? project;
  final String? label;
  final ScopeAddress? projectAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = projectAt;
    // What `ChatRepository._resolveTempTtl` falls to below this level.
    final inherited = at == null
        ? inheritedTempTtl(
            project,
            own: ref.watch(projectSettingsProvider(project)).tempChatTtl,
            app: ref.watch(appSettingsProvider).tempChatTtl,
          )
        : inheritedTempTtl(
            project,
            app: scopeAt(
              WidgetReader(ref),
              at,
            ).inherited(SettingKeys.tempChatTtl)!,
          );
    final held = value;
    final label = this.label ?? context.tr.chat.temporaryChat;
    return ResettableDropdown<TempChatTtl>(
      label: label,
      value: held,
      inherited: inherited.label.said(context.tr),
      options: tempChatTtlLabels.said(context.tr),
      onChanged: onChanged,
      reset: held == null
          ? null
          : Reset(
              title: label,
              // A project's page follows the app; a chat follows its project.
              to: TheLevelAbove(
                projectAt == null ? Owner.project : Owner.app,
                inherited.label.said(context.tr),
              ),
              restore: () => onChanged(null),
              undo: () => onChanged(held),
            ),
    );
  }
}
