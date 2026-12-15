import "package:entoli_core/model/chat_meta.dart";
import "package:flutter/foundation.dart" show ValueNotifier;
import "package:flutter_riverpod/flutter_riverpod.dart";

/// What the chat the new-chat screen makes will run its first turn under,
/// whichever way its first words come. Dies with the screen: armed app-wide it
/// would land on whatever chat was made next, from anywhere.
final newChatMetaProvider = Provider.autoDispose<ValueNotifier<ChatMeta>>((
  ref,
) {
  final meta = ValueNotifier(ChatMeta());
  ref.onDispose(meta.dispose);
  return meta;
});
