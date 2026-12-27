import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../app/devices/chat.dart";
import "../../../app/devices/device.dart" show Access;
import "view_only_bar.dart";

class ChatStrip extends ConsumerWidget {
  const ChatStrip({super.key, required this.chatId});

  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(deviceChatProvider(chatId));
    final facts = ref.watch(chat.facts);
    final home = facts.homeName;
    if (home == null) return const SizedBox.shrink();
    if (facts.progress case final progress?) {
      return MirrorStrip.syncing(progress);
    }
    if (facts.runsHere) return MirrorStrip.copy(deviceName: home);
    if (facts.access != Access.full) {
      return MirrorStrip.offline(deviceName: home);
    }
    return facts.kept
        ? MirrorStrip.kept(deviceName: home)
        : MirrorStrip.remote(deviceName: home);
  }
}
