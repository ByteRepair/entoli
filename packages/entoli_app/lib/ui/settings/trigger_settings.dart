import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/date_words.dart" show shortDate, timeOfDay;
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/trigger.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart"
    show confirm, promptForText;
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/settings/triggers.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../widgets/prompt_field.dart";
import "../widgets/project_dropdown.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "../widgets/temp_chat_ttl_field.dart";
import "../widgets/opener_row.dart";
import "../widgets/editable_row.dart";
import "../widgets/enabled_rows.dart";
import "settings_category.dart";
import "settings_part_page.dart";

/// The Triggers category: a prompt that a schedule, a countdown or a file
/// change sends to a chat.
class TriggerSettings extends SettingsCategoryPage {
  const TriggerSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.triggers;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("triggers.list", TriggersSection()),
  ];

  /// Where the platform has no clock to fire a trigger, the category is not
  /// listed.
  @override
  bool supported(SettingReader reader) =>
      reader.watch(reminderAlarmsProvider).available;
}

/// The triggers, and a row to add one.
class TriggersSection extends ConsumerWidget {
  const TriggersSection({super.key});

  Future<void> _openEditor(BuildContext context, [Trigger? trigger]) =>
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => TriggerEditorPage(trigger: trigger)),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alarms = ref.watch(reminderAlarmsProvider);
    final triggers = ref.watch(triggersProvider);
    final allowed = ref.watch(triggerPermissionsProvider).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr.catalog.triggers,
          description: alarms.schedules
              ? context.tr.models.triggersOnThisDevice
              : context.tr.models.triggersDescription,
        ),
        if (allowed?.notifications == false)
          OpenerRow(
            icon: Icons.notifications_off_outlined,
            title: context.tr.models.notificationsAreOff,
            subtitle: context.tr.models.allowThemToSeeWhen,
            onTap: () => guarded(context, alarms.requestNotifications),
          ),
        if (allowed?.exact == false)
          OpenerRow(
            icon: Icons.alarm_off_outlined,
            title: context.tr.models.exactTimesAreNotGranted,
            subtitle: context.tr.models.withoutThemAScheduleMay,
            onTap: () => guarded(context, alarms.requestExact),
          ),
        for (final trigger in triggers)
          _TriggerTile(
            trigger: trigger,
            exact: allowed?.exact != false,
            onEdit: () => _openEditor(context, trigger),
          ),
        ListTile(
          leading: const Icon(Icons.add_circle_outline),
          title: Text(context.tr.models.addTrigger),
          onTap: () => _openEditor(context),
        ),
      ],
    );
  }
}

/// One trigger as a row: what and when, with the switch that arms it.
class _TriggerTile extends ConsumerWidget {
  const _TriggerTile({
    required this.trigger,
    required this.exact,
    required this.onEdit,
  });

  final Trigger trigger;
  final bool exact;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = triggerSummary(
      trigger,
      projects: ref.watch(projectListProvider).value ?? const [],
      now: ref.watch(clockProvider).now(),
      exact: exact,
      tr: context.tr,
    );
    return ListTile(
      leading: Icon(switch (trigger.source) {
        ScheduleSource() => Icons.schedule_outlined,
        TimerSource() => Icons.timer_outlined,
        FileSource() => Icons.insert_drive_file_outlined,
      }),
      title: Text(trigger.label),
      subtitle: Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Switch(
        value: trigger.enabled,
        onChanged: (enabled) => guarded(
          context,
          () => ref
              .read(triggersProvider.notifier)
              .setEnabled(trigger.id, enabled),
        ),
      ),
      onTap: onEdit,
    );
  }
}

/// The add and edit page. The prompt is shown as the message it will send
/// rather than as a box to type in: writing it is [PromptEditor]'s.
///
/// A trigger the agent registered opens read-only: the prompt is the
/// conversation's, and the delete and the list's switch are what is left.
class TriggerEditorPage extends ConsumerStatefulWidget {
  const TriggerEditorPage({super.key, this.trigger});

  final Trigger? trigger;

  @override
  ConsumerState<TriggerEditorPage> createState() => _TriggerEditorPageState();
}

class _TriggerEditorPageState extends ConsumerState<TriggerEditorPage> {
  late final _draft = TriggerDraft(
    widget.trigger,
    now: ref.read(clockProvider).now(),
  );
  late final _name = TextEditingController(text: _draft.name);
  final _saving = ValueNotifier(false);

  @override
  void dispose() {
    _name.dispose();
    _saving.dispose();
    super.dispose();
  }

  void _edit(void Function(TriggerDraft draft) change) =>
      setState(() => change(_draft));

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    // Null until it loads, when the trigger's own project stands: resolved
    // against no list, it would read as the default.
    final named = ref.watch(projectListProvider).value;
    final project = named == null
        ? _draft.project
        : projectOrDefault(_draft.project, named);
    final registered = _draft.registered;
    final editable = !registered;
    final refusal = _draft.refusal(tr);
    final theme = Theme.of(context);
    return DiscardGuard(
      edited: () => _draft.edited,
      message: tr.models.throwAwayTheEditsTo,
      child: Scaffold(
        appBar: PageBar(
          title: _draft.isNew ? tr.models.newTrigger : tr.models.editTrigger,
          actions: [
            if (!_draft.isNew)
              PageAction.icon(
                icon: Icons.delete_outline,
                label: tr.models.deleteTrigger,
                onPressed: _delete,
              ),
            // Anything saved from here would rewrite what the agent's
            // conversation armed, from a page whose prompt it may not touch.
            if (editable)
              PageAction.text(
                label: tr.common.save,
                onPressed: refusal == null ? _save : null,
              ),
          ],
        ),
        body: ListView(
          children: [
            BusyBar(_saving),
            if (registered)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  tr.models.thisTriggerWasSetBy,
                  style: const TextStyle(fontStyle: FontStyle.italic),
                ),
              )
            else if (refusal != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  refusal,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _name,
                enabled: editable,
                onChanged: (name) => _draft.name = name,
                decoration: InputDecoration(labelText: tr.common.nameLabel),
              ),
            ),
            LabelledField(
              label: tr.models.when,
              child: SegmentedButton<TriggerKind>(
                segments: [
                  ButtonSegment(
                    value: TriggerKind.schedule,
                    label: Text(tr.models.time),
                  ),
                  ButtonSegment(
                    value: TriggerKind.timer,
                    label: Text(tr.models.countdown),
                  ),
                  ButtonSegment(
                    value: TriggerKind.file,
                    label: Text(tr.view.files),
                  ),
                ],
                selected: {_draft.kind},
                onSelectionChanged: editable
                    ? (picked) => _edit((d) => d.kind = picked.first)
                    : null,
              ),
            ),
            ..._sourceFields(editable),
            _memberField(editable),
            PromptField(
              label: tr.transcript.prompt,
              value: _draft.prompt,
              hint: tr.models.whatShouldTheAgentDo,
              project: _draft.project,
              editable: editable,
              onChanged: (prompt) => _edit((d) => d.prompt = prompt),
            ),
            const Divider(height: 1),
            EnabledRows(
              enabled: editable,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TempChatTtlField(
                    value: _draft.tempChatTtl,
                    onChanged: (ttl) => _edit((d) => d.tempChatTtl = ttl),
                    project: project,
                  ),
                  if (named != null)
                    ProjectDropdown(
                      value: project,
                      onChanged: (project) => _edit((d) => d.project = project),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Who a fire is addressed to. A project's own agents over the inherited
  /// ones; a stored member the library has since lost stays named, with a
  /// line saying what a fire will do about it, since clearing it silently
  /// would rewrite what was armed.
  Widget _memberField(bool editable) {
    final members = ref
        .watch(promptLibraryProvider(_draft.project))
        .entries(CompletionKind.agent)
        .map((e) => e.name)
        .toList();
    final member = _draft.member;
    final vanished = member != null && !members.contains(member);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LabelledField(
          label: context.tr.models.addressTo,
          child: DropdownButtonFormField<String?>(
            initialValue: member,
            isExpanded: true,
            items: [
              DropdownMenuItem(
                value: null,
                child: Text(context.tr.models.theWholeRoom),
              ),
              if (vanished)
                DropdownMenuItem(
                  value: member,
                  child: Text(context.tr.models.memberDeleted(member: member)),
                ),
              for (final name in members)
                DropdownMenuItem(value: name, child: Text("@$name")),
            ],
            onChanged: editable
                ? (picked) => _edit((d) => d.member = picked)
                : null,
          ),
        ),
        if (vanished) Footnote(context.tr.models.thisAgentNoLongerExists),
      ],
    );
  }

  /// The rows the kind picked needs: date and time, countdown minutes, or
  /// paths and their events.
  List<Widget> _sourceFields(bool editable) => switch (_draft.source) {
    ScheduleSource(:final at, :final repeat) => [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: editable ? _pickDate : null,
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(shortDate(at, context.tr)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: editable ? _pickTime : null,
                icon: const Icon(Icons.schedule_outlined, size: 18),
                label: Text(timeOfDay(at, context.tr)),
              ),
            ),
          ],
        ),
      ),
      LabelledField(
        label: context.tr.models.repeat,
        child: DropdownButtonFormField<ScheduleRepeat>(
          initialValue: repeat,
          isExpanded: true,
          items: [
            for (final repeat in ScheduleRepeat.values)
              DropdownMenuItem(
                value: repeat,
                child: Text(repeat.label.said(context.tr)),
              ),
          ],
          onChanged: editable
              ? (picked) => _edit(
                  (d) => d.source = ScheduleSource(
                    at: at,
                    repeat: picked ?? ScheduleRepeat.off,
                  ),
                )
              : null,
        ),
      ),
    ],
    final TimerSource timer => [
      ListTile(
        leading: const Icon(Icons.timer_outlined),
        title: Text(timer.countdown(context.tr)),
        subtitle: Text(context.tr.models.fromBeingSaved),
        onTap: editable ? () => _pickDuration(timer.duration) : null,
      ),
    ],
    final FileSource files => [
      _FileSourceField(
        source: files,
        onChanged: editable
            ? (source) => _edit((d) => d.source = source)
            : null,
      ),
    ],
  };

  Future<void> _pickDuration(Duration current) async {
    final minutes = await promptForText(
      context,
      title: context.tr.models.countdown,
      initial: "${current.inMinutes}",
      confirmLabel: context.tr.common.save,
      hint: context.tr.models.minutes,
    );
    if (!mounted || minutes == null) return;
    final parsed = int.tryParse(minutes.trim());
    if (parsed == null || parsed <= 0) {
      say(context, context.tr.models.setACountdownOfAt);
      return;
    }
    _edit(
      (d) => d.source = TimerSource(
        duration: Duration(minutes: parsed),
        registeredAt: d.now,
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = ref.read(clockProvider).now();
    final source = _draft.source as ScheduleSource;
    final at = source.at;
    // A repeating schedule keeps the day it was first set for, which can be
    // past the year back the picker otherwise offers; it asserts against an
    // initial date outside its range.
    final yearAgo = now.subtract(const Duration(days: 365));
    final last = now.add(const Duration(days: 365 * 5));
    final picked = await showDatePicker(
      context: context,
      initialDate: at,
      firstDate: at.isBefore(yearAgo) ? at : yearAgo,
      lastDate: at.isAfter(last) ? at : last,
    );
    if (picked == null || !mounted) return;
    _edit(
      (d) => d.source = ScheduleSource(
        at: DateTime(picked.year, picked.month, picked.day, at.hour, at.minute),
        repeat: source.repeat,
      ),
    );
  }

  Future<void> _pickTime() async {
    final source = _draft.source as ScheduleSource;
    final at = source.at;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(at),
    );
    if (picked == null || !mounted) return;
    _edit(
      (d) => d.source = ScheduleSource(
        at: DateTime(at.year, at.month, at.day, picked.hour, picked.minute),
        repeat: source.repeat,
      ),
    );
  }

  Future<void> _save() => whileBusy(context, _saving, () async {
    final made = _draft.build(
      at: ref.read(clockProvider).now(),
      projects: ref.read(projectListProvider).value,
    );
    final notifier = ref.read(triggersProvider.notifier);
    await (_draft.isNew ? notifier.add(made) : notifier.replace(made));
    if (mounted) Navigator.of(context).pop();
  });

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: context.tr.models.deleteTrigger,
      message: context.tr.models.deleteThisTrigger,
      confirmLabel: context.tr.common.delete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await whileBusy(context, _saving, () async {
      await ref.read(triggersProvider.notifier).remove(widget.trigger!.id);
      if (mounted) Navigator.of(context).pop();
    });
  }
}

/// The file source's rows: one path at a time and the kinds of change to
/// fire on. The paths are typed the way the file tools read them, in the
/// chat's workspace or `project:`-prefixed, since the watch resolves them
/// exactly there.
class _FileSourceField extends StatefulWidget {
  const _FileSourceField({required this.source, required this.onChanged});

  final FileSource source;

  /// Null where the rows are read-only.
  final void Function(FileSource)? onChanged;

  @override
  State<_FileSourceField> createState() => _FileSourceFieldState();
}

class _FileSourceFieldState extends State<_FileSourceField> {
  final _path = TextEditingController();

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _add(String text) {
    final path = text.trim();
    if (path.isEmpty || widget.source.paths.contains(path)) return;
    _emit(paths: [...widget.source.paths, path]);
    _path.clear();
  }

  void _emit({List<String>? paths, Set<FileEvent>? events}) {
    final source = widget.source;
    widget.onChanged?.call(
      FileSource(
        paths: paths ?? source.paths,
        events: events ?? source.events,
        cooldown: source.cooldown,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final editable = widget.onChanged != null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _path,
                  enabled: editable,
                  decoration: InputDecoration(
                    labelText: context.tr.models.pathToWatch,
                    hintText: context.tr.models.buildLogOrProjectNotes,
                  ),
                  onSubmitted: _add,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: context.tr.models.addPath,
                onPressed: editable ? () => _add(_path.text) : null,
              ),
            ],
          ),
        ),
        for (final path in source.paths)
          EditableRow(
            leading: Icons.insert_drive_file_outlined,
            title: path,
            removeLabel: context.tr.models.removePath,
            onRemove: editable
                ? () => _emit(paths: [...source.paths]..remove(path))
                : null,
          ),
        LabelledField(
          label: context.tr.models.fireOn,
          child: Wrap(
            spacing: 8,
            children: [
              for (final event in FileEvent.values)
                FilterChip(
                  label: Text(event.label.said(context.tr)),
                  selected: source.events.contains(event),
                  onSelected: editable
                      ? (on) => _emit(
                          events: on
                              ? {...source.events, event}
                              : ({...source.events}..remove(event)),
                        )
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
