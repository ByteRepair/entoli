import "../../model/l10n/translation.dart";
import "../../model/todo.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";
import "tool_run.dart";

/// A `todo` call reads as the task it moved to, and opens to the whole list
/// as that call wrote it. Not said aloud: the list is bookkeeping, the reply
/// is what was done.
final class TodoActivity extends ToolActivity {
  const TodoActivity();

  @override
  String get tool => todoToolName;

  @override
  String? spoken(Translation tr) => null;

  static TodoList? _listOf(Run run) =>
      run.failed ? null : TodoList.parse(run.call?.argumentsJson);

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final list = _listOf(run);
    if (list == null) return super.node(reader, run);
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.plan,
      text: list.label(reader.tr),
      busy: run.going && run.result == null,
    );
  }

  @override
  ActivityDetail? detail(SettingReader reader, Run run) {
    final list = _listOf(run);
    if (list == null) return super.detail(reader, run);
    return ActivityDetail(
      title: reader.tr("Task list"),
      glyph: TranscriptGlyph.plan,
      status: DetailStatus(
        reader.tr("{done} of {total} done", {
          "done": list.done,
          "total": list.items.length,
        }),
      ),
      sections: [
        DetailSection(
          body: [
            for (final item in list.items)
              "${switch (item.status) {
                TodoStatus.completed => "✓",
                TodoStatus.inProgress => "→",
                TodoStatus.pending => "○",
              }} ${item.content}",
          ].join("\n"),
        ),
      ],
    );
  }
}

/// How a task list is worded.
extension TodoWords on TodoList {
  /// A `todo` call's label: the task it moved to.
  String label(Translation tr) => switch (current) {
    _ when isEmpty => tr("Cleared the task list"),
    _ when allDone => tr("All {n} tasks done", {"n": items.length}),
    final current? => tr("Task {n} of {total}: {task}", {
      "n": items.indexOf(current) + 1,
      "total": items.length,
      "task": current.content,
    }),
    null => tr("Task list: {done} of {total} done", {
      "done": done,
      "total": items.length,
    }),
  };

  /// The row above the composer: the task under way, or how much is left.
  String headline(Translation tr) => allDone
      ? tr("All tasks done")
      : current?.content ?? tr("{n} left", {"n": items.length - done});
}
