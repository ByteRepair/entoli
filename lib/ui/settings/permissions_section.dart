import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/settings/confinement.dart";
import "../../app/settings/permission_rules.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/phrases.dart";
import "../widgets/add_button_row.dart";
import "../widgets/editable_row.dart";
import "../widgets/section_header.dart";
import "scoped.dart";

/// The permission rules one level holds: a row per rule, tool and pattern on
/// it, and the add button under the list. A header is drawn where
/// [description] says whose rules these are.
class PermissionRulesSection extends ConsumerWidget {
  const PermissionRulesSection({super.key, required this.at, this.description});

  final ScopeAddress at;
  final String? description;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final rules = scope.own(SettingKeys.permissions) ?? const [];
    final sandboxed = ref.watch(sandboxSupportedOn(at.ref));
    Future<void> save(List<PermissionRule> next) =>
        guarded(context, () => scope.write(SettingKeys.permissions, next));
    Future<void> edit({PermissionRule? rule, int? index}) async {
      final edited = await showDialog<PermissionRule>(
        context: context,
        builder: (_) => PermissionRuleDialog(rule: rule, sandboxed: sandboxed),
      );
      if (edited == null) return;
      final next = [...rules];
      if (index != null) next.removeAt(index);
      await save(next..add(edited));
    }

    final description = this.description;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (description != null)
          SectionHeader(
            context.tr(SettingsPhrase.permissions),
            description: description,
          ),
        for (final (index, rule) in rules.indexed)
          EditableRow(
            title: ruleTitle(context.tr, rule),
            subtitle: ruleSubtitle(context.tr, rule, sandboxed: sandboxed),
            removeLabel: context.tr(SettingsPhrase.removeRule),
            onTap: () => edit(rule: rule, index: index),
            onRemove: () => save([...rules]..removeAt(index)),
          ),
        AddButtonRow(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: Text(context.tr(SettingsPhrase.addRule)),
            onPressed: () => edit(),
          ),
        ),
      ],
    );
  }
}

/// One rule, asked as three questions. Each option names an outcome, and the
/// line under it says what that means; Default is the rule leaving that
/// question to everything else. Pops with the rule on Save.
class PermissionRuleDialog extends StatefulWidget {
  const PermissionRuleDialog({super.key, this.rule, required this.sandboxed});

  final PermissionRule? rule;

  /// Whether the form offers the sandbox's question; see
  /// [PermissionRuleDraft.sandboxed].
  final bool sandboxed;

  @override
  State<PermissionRuleDialog> createState() => _PermissionRuleDialogState();
}

class _PermissionRuleDialogState extends State<PermissionRuleDialog> {
  late final _draft = PermissionRuleDraft(
    widget.rule,
    sandboxed: widget.sandboxed,
  );
  late final _pattern = TextEditingController(text: _draft.pattern);
  late final _folders = TextEditingController(text: _draft.folders);

  @override
  void dispose() {
    _pattern.dispose();
    _folders.dispose();
    super.dispose();
  }

  void _save() {
    if (_draft.problem == null) Navigator.pop(context, _draft.rule);
  }

  @override
  Widget build(BuildContext context) {
    final tool = ruleTools[_draft.tool] ?? ruleTools.values.first;
    final problem = _draft.problem;
    return AlertDialog(
      title: Text(
        widget.rule == null
            ? context.tr(SettingsPhrase.addRule)
            : context.tr(SettingsPhrase.editRule),
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Question(context.tr(SettingsPhrase.appliesTo)),
              DropdownButtonFormField<String>(
                initialValue: _draft.tool,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.tr(TranscriptPhrase.tool),
                ),
                items: [
                  for (final MapEntry(:key, :value) in ruleTools.entries)
                    DropdownMenuItem(
                      value: key,
                      child: Text(context.tr(value.name)),
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _draft.tool = value ?? ruleTools.keys.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pattern,
                autofocus: widget.rule == null,
                decoration: InputDecoration(
                  labelText: context.tr(tool.field),
                  hintText: context.tr(tool.hint),
                ),
                onChanged: (text) => setState(() => _draft.pattern = text),
                onSubmitted: (_) => _save(),
              ),
              _Question(context.tr(SettingsPhrase.beforeItRuns)),
              _OptionField<PermissionDecision?>(
                value: _draft.decision,
                options: ruleDecisions,
                onChanged: (value) => setState(() => _draft.decision = value),
              ),
              if (_draft.asksScope) ...[
                _Question(context.tr(SettingsPhrase.whatItCanWriteTo)),
                _OptionField<RuleScope>(
                  value: _draft.scope,
                  options: ruleScopes,
                  onChanged: (value) => setState(
                    () => _draft.scope = value ?? RuleScope.workspaces,
                  ),
                ),
                if (_draft.scope == RuleScope.folders) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _folders,
                    decoration: InputDecoration(
                      labelText: context.tr(CatalogPhrase.folders),
                      hintText: "/run/user/1000/libpod, ~/.cache/x",
                      helperText: context.tr(
                        SettingsPhrase.separateFoldersWithCommas,
                      ),
                      errorText: _draft.foldersMissing
                          ? context.tr(SettingsPhrase.addAtLeastOneFolder)
                          : null,
                    ),
                    onChanged: (text) => setState(() => _draft.folders = text),
                    onSubmitted: (_) => _save(),
                  ),
                ],
              ],
              if (problem != null && problem.english.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  context.tr(problem),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr(CommonPhrase.cancel)),
        ),
        FilledButton(
          onPressed: problem == null ? _save : null,
          child: Text(context.tr(CommonPhrase.save)),
        ),
      ],
    );
  }
}

class _Question extends StatelessWidget {
  const _Question(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

/// A dropdown of [options] whose helper line explains the one picked.
class _OptionField<T> extends StatelessWidget {
  const _OptionField({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final Map<T, RuleOption> options;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(
      helperText: context.tr(options[value]!.help),
      helperMaxLines: 4,
    ),
    items: [
      for (final MapEntry(:key, :value) in options.entries)
        DropdownMenuItem<T>(value: key, child: Text(context.tr(value.label))),
    ],
    onChanged: onChanged,
  );
}
