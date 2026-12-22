import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show notify;

import "../../app/read_aloud.dart";
import "../../app/voice/voice_slots.dart" show VoicePick;
export "../../app/read_aloud.dart";

/// Read [said] out under [id], or stop if it is what is already being read.
/// Here rather than on the notifier since the `Scaffold` is the page's, and
/// both buttons that read something out want the same sentence over it.
Future<void> readAloud(
  BuildContext context,
  WidgetRef ref,
  String id,
  String said, {
  VoicePick? sample,
}) async {
  final failed = await ref
      .read(readAloudProvider.notifier)
      .toggle(id, said, sample: sample);
  if (failed == null || !context.mounted) return;
  notify(context, failed);
}
