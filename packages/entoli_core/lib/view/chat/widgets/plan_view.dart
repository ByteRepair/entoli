import "package:flutter/material.dart";

import "../../../model/l10n/translation.dart";
import "../../../model/plan.dart";
import "../../translation.dart";
import "message_text.dart" show MessageText;

/// The plan's tasks under their headings, each opening to its details. The
/// headings show only where the plan has more than one.
class PlanTaskList extends StatelessWidget {
  const PlanTaskList({super.key, required this.sections});

  final List<PlanSection> sections;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final section in sections) ...[
          if (sections.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                section.heading,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          for (final task in section.tasks) _PlanTaskTile(task: task),
        ],
      ],
    );
  }
}

class _PlanTaskTile extends StatelessWidget {
  const _PlanTaskTile({required this.task});

  final PlanTask task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, colour, status) = taskLook(task.status, scheme);
    final title = Text("${task.index}. ${task.text}");
    final leading = Tooltip(
      message: status.said(context.tr),
      child: Icon(icon, color: colour),
    );
    if (task.details.isEmpty) {
      return ListTile(leading: leading, title: title);
    }
    return ExpansionTile(
      leading: leading,
      title: title,
      shape: const Border(),
      collapsedShape: const Border(),
      childrenPadding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectionArea(
          child: MessageText(
            text: task.details,
            isError: false,
            isWaiting: false,
            caret: false,
          ),
        ),
      ],
    );
  }
}

/// How a task's state is drawn, a plan's or a task list's: its icon, colour
/// and the word for it.
(IconData, Color, Phrase) taskLook(PlanTaskStatus status, ColorScheme scheme) =>
    switch (status) {
      PlanTaskStatus.done => (
        Icons.check_circle,
        scheme.primary,
        Phrase((tr) => tr.common.done),
      ),
      PlanTaskStatus.inProgress => (
        Icons.timelapse,
        scheme.tertiary,
        Phrase((tr) => tr.transcript.inProgress),
      ),
      PlanTaskStatus.pending => (
        Icons.radio_button_unchecked,
        scheme.outline,
        Phrase((tr) => tr.transcript.toDo),
      ),
    };
