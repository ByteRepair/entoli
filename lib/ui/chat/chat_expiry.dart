import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/chat_controller.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../selection.dart";

/// A temporary chat whose window has passed is offered a choice between
/// keeping it — its TTL turned off — and deleting it, asked over [context].
/// The chat page asks once per open.
Future<void> checkChatExpiry(
  BuildContext context,
  String chatId,
  ChatState state,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (!state.isExpired()) return;
  if (!context.mounted) return;
  // Not dismissed: the chat is kept or deleted, one or the other.
  final keep = !await confirm(
    context,
    title: context.tr(ChatPhrase.temporaryChatExpired),
    message: context.tr(ChatPhrase.thisTemporaryChatHasPassed),
    confirmLabel: context.tr(CommonPhrase.delete),
    cancelLabel: context.tr(ChatPhrase.keep),
    destructive: true,
    dismissible: false,
  );
  if (!context.mounted) return;
  final repo = container.read(chatRepositoryProvider);
  if (keep) {
    final written = await repo.keepExpiredChat(chatId, state);
    container.read(chatControllerProvider(chatId).notifier).applyState(written);
  } else {
    container.read(selectedChatIdProvider.notifier).select(null);
    await repo.deleteChat(chatId);
  }
  container.invalidate(chatListProvider);
}
