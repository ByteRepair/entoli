import "package:flutter/material.dart";

import "../translation.dart";
import "dialogs.dart" show confirm;

Future<bool> confirmDiscard(
  BuildContext context, {
  String? title,
  String? message,
}) => confirm(
  context,
  title: title ?? context.tr.view.discardChanges,
  message: message ?? context.tr.view.throwAwayTheseEdits,
  confirmLabel: context.tr.view.discard,
  destructive: true,
);

/// An editor page's way out that loses what was typed: every pop asks first
/// where [edited] says there is something to lose. The answer is asked for
/// when the pop comes rather than held, since most of what a page edits is in
/// controllers that change without a rebuild.
///
/// Save leaves by `Navigator.pop`, which a `PopScope` does not stop.
class DiscardGuard extends StatelessWidget {
  const DiscardGuard({
    super.key,
    required this.edited,
    required this.child,
    this.title,
    this.message,
  });

  final bool Function() edited;
  final Widget child;
  final String? title;
  final String? message;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      final leave =
          !edited() ||
          await confirmDiscard(context, title: title, message: message);
      if (leave && context.mounted) Navigator.of(context).pop();
    },
    child: child,
  );
}

class DiscardButton extends StatelessWidget {
  const DiscardButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.close),
    tooltip: context.tr.view.discard,
    onPressed: () => Navigator.of(context).maybePop(),
  );
}
