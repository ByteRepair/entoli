import "package:flutter/material.dart";

import "../../../model/models.dart";
import "../../translation.dart";
import "code_block.dart";
import "code_style.dart";

/// The one strip both a live output block and a finished run bubble sit in.
Widget _blockShell(BuildContext context, {required Widget child}) => Container(
  width: double.infinity,
  margin: const EdgeInsets.only(bottom: 4),
  decoration: codeBlockDecoration(Theme.of(context)),
  clipBehavior: Clip.antiAlias,
  child: child,
);

/// A running command's output so far, with no spinner of its own: the turn
/// already shows one.
class LiveShellOutput extends StatelessWidget {
  const LiveShellOutput({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _blockShell(
      context,
      child: SingleChildScrollView(
        reverse: true,
        padding: const EdgeInsets.all(12),
        // The newline a line ends on would draw as a blank line under it.
        child: Text(code.trimRight(), style: codeBlockStyle(theme)),
      ),
    );
  }
}

/// A `!` message's command, behind a terminal mark. Nothing here renders
/// markdown: a command's characters have to line up.
class ShellCommandText extends StatelessWidget {
  const ShellCommandText({super.key, required this.command});

  final String command;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2, right: 8),
          child: Icon(
            Icons.terminal,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Flexible(child: Text(command, style: codeBlockStyle(theme))),
      ],
    );
  }
}

/// What a command came back with: its output and its exit code. Unhighlighted,
/// since output is not a language.
class ShellRunBubble extends StatelessWidget {
  const ShellRunBubble({super.key, required this.run});

  final ShellRunPart run;

  bool get _failed => run.returnCode != 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The trailing newline every command ends on would draw as a blank line.
    final output = run.output.trimRight();
    final problem = run.exceptionInfo?.trim() ?? "";
    return _blockShell(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (output.isNotEmpty) CodeBlock(code: output, language: null),
          if (problem.isNotEmpty) _problem(theme, problem),
          _exit(context, theme, silent: output.isEmpty && problem.isEmpty),
        ],
      ),
    );
  }

  Widget _problem(ThemeData theme, String problem) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    child: Text(
      problem,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.error,
      ),
    ),
  );

  /// The footer; for a command that printed nothing it is the whole bubble, so
  /// [silent] adds the note rather than a strip that reads as cut off.
  Widget _exit(BuildContext context, ThemeData theme, {required bool silent}) {
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final label = _failed
        ? muted?.copyWith(color: theme.colorScheme.error)
        : muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          Icon(
            _failed ? Icons.error_outline : Icons.check_circle_outline,
            size: 14,
            color: label?.color,
          ),
          const SizedBox(width: 8),
          Text(
            context.tr.view.exitCodeCode(code: run.returnCode),
            style: label,
          ),
          if (silent) ...[
            const Spacer(),
            Text(context.tr.view.noOutput, style: muted),
          ],
        ],
      ),
    );
  }
}
