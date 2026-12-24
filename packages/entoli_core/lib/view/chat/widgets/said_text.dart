import "package:flutter/material.dart";

import "../../../transcript/message.dart";
import "../../translation.dart";
import "message_text.dart";
import "shell_run.dart";

/// Draws one thing a message said: prose as markdown (or raw while arriving),
/// an error in the error colour, a notice verbatim, a `!` command in mono.
class SaidText extends StatelessWidget {
  const SaidText(this.said, {super.key, required this.waiting, this.onTapLink});

  final Said said;

  /// The turn is still writing the message this belongs to.
  final bool waiting;

  final ValueChanged<String>? onTapLink;

  @override
  Widget build(BuildContext context) => switch (said) {
    ProseSaid(:final markdown, :final caret) =>
      waiting
          ? LiveMessageText(markdown, caret: caret)
          : MarkdownMessageText(markdown, onTapLink: onTapLink),
    final ErrorSaid error => ErrorMessageText(error.text(context.tr)),
    CommandSaid(:final command) => ShellCommandText(command: command),
    NoticeSaid(:final text) => Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium,
    ),
  };
}
