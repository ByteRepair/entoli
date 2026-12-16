import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/voice.dart" show Speaking;
import "package:entoli_core/view/widgets/dialogs.dart" show notify;

import "../../app/read_aloud.dart";
export "../../app/read_aloud.dart";

/// Read [said] out under [id], or stop if it is what is already being read,
/// and say in a snack bar what went wrong. Here rather than on the notifier
/// for the reason [ReadAloud.toggle] returns a string: the `Scaffold` is the
/// page's, and both of the buttons that read something out want the same
/// sentence over it.
Future<void> readAloud(
  BuildContext context,
  WidgetRef ref,
  String id,
  String said, {
  Speaking? through,
}) async {
  final failed = await ref
      .read(readAloudProvider.notifier)
      .toggle(id, said, through: through);
  if (failed == null || !context.mounted) return;
  notify(context, failed);
}
