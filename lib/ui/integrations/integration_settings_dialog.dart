import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/settings/setting.dart"
    show BoolCodec, EnumCodec, IntCodec;
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/integrations.dart";
import "../../core/l10n/phrases.dart";
import "folder_list_control.dart";

/// Opens [integration]'s settings form, answering whether it saved.
Future<bool> editIntegrationSettings(
  BuildContext context,
  Integration integration,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => IntegrationSettingsDialog(integration),
    ) ??
    false;

/// An integration's settings, one control per field it declares: a text box
/// for text and numbers, hidden for a secret, a list for a choice, rows of
/// folders for a folder list. Save puts
/// them to work first, signing in with them, and a refusal keeps the form
/// open, saying why.
class IntegrationSettingsDialog extends ConsumerStatefulWidget {
  const IntegrationSettingsDialog(this.integration, {super.key});

  final Integration integration;

  @override
  ConsumerState<IntegrationSettingsDialog> createState() =>
      _IntegrationSettingsDialogState();
}

class _IntegrationSettingsDialogState
    extends ConsumerState<IntegrationSettingsDialog> {
  late final _draft = IntegrationSettingsDraft(widget.integration);
  late final _text = {
    for (final field in _draft.fields)
      if (_typed(field))
        field: TextEditingController(text: _draft.textOf(field)),
  };

  /// Whether [field] is filled in by typing, rather than by picking.
  static bool _typed(IntegrationField field) =>
      field is! FolderListField &&
      field.setting.codec is! EnumCodec &&
      field.setting.codec is! BoolCodec;

  var _saving = false;
  String? _refused;

  @override
  void dispose() {
    for (final controller in _text.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _refused = null;
    });
    try {
      await ref.read(integrationSwitchesProvider).saveSettings(_draft);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _refused = switch (e) {
            StateError(:final message) => message,
            ToolArgError(:final message) => message,
            _ => "$e",
          };
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final refused = _refused;
    return AlertDialog(
      title: Text(context.tr(widget.integration.kind.label)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final field in _draft.fields) ...[
                _control(field),
                const SizedBox(height: 12),
              ],
              if (refused != null)
                Text(
                  refused,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(context.tr(CommonPhrase.cancel)),
        ),
        FilledButton(
          onPressed: _saving || !_draft.ready ? null : _save,
          child: Text(
            _saving
                ? context.tr(DevicesPhrase.saving)
                : context.tr(CommonPhrase.save),
          ),
        ),
      ],
    );
  }

  Widget _control(IntegrationField field) {
    if (field is FolderListField) {
      return FolderListControl(
        field: field,
        folders: _draft.values.read(field.setting) ?? const [],
        onChanged: (folders) => setState(() => _draft.set(field, folders)),
      );
    }
    final decoration = InputDecoration(
      labelText: context.tr(field.label),
      helperText: context.tr.maybe(field.hint),
      helperMaxLines: 3,
    );
    switch (field.setting.codec) {
      case EnumCodec(:final values):
        return DropdownButtonFormField<Enum>(
          initialValue: _draft.valueOf(field) as Enum?,
          isExpanded: true,
          decoration: decoration,
          items: [
            for (final value in values)
              DropdownMenuItem(
                value: value,
                child: Text(switch (value) {
                  final FieldChoice choice => context.tr(choice.label),
                  _ => value.name,
                }),
              ),
          ],
          onChanged: (value) => setState(() => _draft.set(field, value)),
        );
      case BoolCodec():
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr(field.label)),
          subtitle: field.hint == null ? null : Text(context.tr(field.hint!)),
          value: _draft.valueOf(field) as bool? ?? false,
          onChanged: (on) => setState(() => _draft.set(field, on)),
        );
      default:
        return TextField(
          controller: _text[field],
          obscureText: field.secret,
          keyboardType: field.setting.codec is IntCodec
              ? TextInputType.number
              : null,
          autocorrect: false,
          enableSuggestions: false,
          decoration: decoration,
          onChanged: (text) => setState(() => _draft.setText(field, text)),
        );
    }
  }
}
