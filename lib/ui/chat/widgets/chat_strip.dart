import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../app/devices/chat.dart";
import "../../../app/devices/device.dart" show Access;
import "view_only_bar.dart";

/// The [MirrorStrip] over a paired device's chat: that device, and how the
/// chat stands between it and this one.
class ChatStrip extends ConsumerWidget {
  const ChatStrip({super.key, required this.chatId, required this.deviceName});

  final String chatId;
  final String deviceName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(deviceChatProvider(chatId));
    if (ref.watch(chat.copyProgress) case final progress?) {
      return MirrorStrip.syncing(progress);
    }
    if (chat.runsHere) return MirrorStrip.copy(deviceName: deviceName);
    if (ref.watch(chat.access) != Access.full) {
      return MirrorStrip.offline(deviceName: deviceName);
    }
    return ref.watch(chat.kept)
        ? MirrorStrip.kept(deviceName: deviceName)
        : MirrorStrip.remote(deviceName: deviceName);
  }
}
