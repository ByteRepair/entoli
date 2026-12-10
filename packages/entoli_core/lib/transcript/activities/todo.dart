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
  String? spoken(Translations tr) => null;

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
      title: reader.tr.transcript.taskList,
      glyph: TranscriptGlyph.plan,
      status: DetailStatus(
        reader.tr.transcript.doneOfTotalDone(
          done: list.done,
          total: list.items.length,
        ),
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
  String label(Translations tr) => switch (current) {
    _ when isEmpty => tr.transcript.clearedTheTaskList,
    _ when allDone => tr.transcript.allNTasksDone(n: items.length),
    final current? => tr.transcript.taskNOfTotalTask(
      n: items.indexOf(current) + 1,
      task: current.content,
      total: items.length,
    ),
    null => tr.transcript.taskListDoneOfTotal(done: done, total: items.length),
  };

  /// The row above the composer: the task under way, or how much is left.
  String headline(Translations tr) => allDone
      ? tr.transcript.allTasksDone
      : current?.content ?? tr.transcript.nLeft(n: items.length - done);
}
