import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";

import "package:entoli_core/model/settings/keys.dart";

import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:entoli_core/view/translation.dart";

import "../../app/settings/scope.dart"
    show ProjectAddress, ScopeAddress, scopeAt;
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "resettable_field.dart";

/// How long a new chat lives; null inherits the project's Temporary chat, a
/// built-in project's own, then the app's, named in the Default entry. With
/// [at], it is the field at that level: a project's or a chat's, inheriting
/// past it on the device that level is on.
class TempChatTtlField extends ConsumerWidget {
  const TempChatTtlField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.project,
    this.label,
    this.at,
  });

  final TempChatTtl? value;
  final ValueChanged<TempChatTtl?> onChanged;
  final String? project;
  final String? label;

  /// The level this field sits at; null reads this device's own app and
  /// project, as a trigger's editor does.
  final ScopeAddress? at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // What `ChatRepository._resolveTempTtl` falls to below this level.
    final inherited = switch (at) {
      null => inheritedTempTtl(
        project,
        own: ref.watch(projectSettingsProvider(project)).tempChatTtl,
        app: ref.watch(appSettingsProvider).tempChatTtl,
      ),
      final ProjectAddress address => inheritedTempTtl(
        project,
        app: scopeAt(
          WidgetReader(ref),
          address,
        ).root.resolve(SettingKeys.tempChatTtl)!,
      ),
      final address => () {
        final scope = scopeAt(WidgetReader(ref), address);
        return inheritedTempTtl(
          project,
          // At a chat's level the project's own comes between the two.
          own: scope
              .above(SettingKeys.tempChatTtl)
              ?.own(SettingKeys.tempChatTtl),
          app: scope.root.resolve(SettingKeys.tempChatTtl)!,
        );
      }(),
    };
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
                at is ProjectAddress ? Owner.app : Owner.project,
                inherited.label.said(context.tr),
              ),
              restore: () => onChanged(null),
              undo: () => onChanged(held),
            ),
    );
  }
}
