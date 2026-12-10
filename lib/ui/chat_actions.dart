/// What can be done to one chat from outside it: its sidebar row's menu and
/// the app's Chat menu, which acts on the open one. Each works out for itself
/// whether [ChatState] is the chat on screen — whose controller holds a copy of
/// what is written here — and whether it is a mirror, whose controller is its
/// home device's.
library;

import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../core/l10n/phrases.dart";
import "../providers.dart";
import "app_command.dart";
import "../app/chat_edits.dart";
import "package:entoli_core/model/availability.dart";
import "package:entoli_core/view/translation.dart";
import "chat/share_chat_dialog.dart";
import "selection.dart";

/// The commands that act on one chat, in the order a menu offers them.
const chatCommands = [
  AppAction.pinChat,
  AppAction.renameChat,
  AppAction.moveChat,
  AppAction.shareChat,
  AppAction.deleteChat,
];

/// Run one of [chatCommands] on [chat].
Future<void> runOnChat(
  BuildContext context,
  WidgetRef ref,
  ChatState chat,
  AppAction command,
) => switch (command) {
  AppAction.pinChat =>
    ref.read(chatEditsProvider).setPinned(chat, !chat.pinned),
  AppAction.renameChat => renameChat(context, ref, chat),
  AppAction.moveChat => moveChat(context, ref, chat),
  AppAction.shareChat => shareChat(context, ref, chat),
  AppAction.deleteChat => deleteChat(context, ref, chat),
  _ => throw ArgumentError.value(command, "command", "not a chat command"),
};

/// Whether [command] may run on [chat], saying why not where it may not.
bool _mayRun(
  BuildContext context,
  WidgetRef ref,
  ChatState chat,
  AppAction command,
) {
  if (!ref.read(isMirroredChatProvider(chat.id))) return true;
  if (onMirror(command) case Unavailable(:final reason)) {
    say(context, context.tr(reason));
    return false;
  }
  return true;
}

Future<void> shareChat(
  BuildContext context,
  WidgetRef ref,
  ChatState chat,
) async {
  if (!_mayRun(context, ref, chat, AppAction.shareChat)) return;
  await showShareChat(context, chat, origin: shareOrigin(context));
}

/// Where an iPad's share sheet points from: [context]'s box.
Rect? shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
}

Future<void> renameChat(
  BuildContext context,
  WidgetRef ref,
  ChatState chat,
) async {
  final title = await promptForText(
    context,
    title: context.tr(ChatPhrase.renameChat),
    initial: chat.title,
    hint: context.tr(ChatPhrase.chatTitle),
    confirmLabel: context.tr(CommonPhrase.rename),
  );
  if (title == null) return;
  await ref.read(chatEditsProvider).retitle(chat, title);
}

/// File a chat elsewhere and follow it: it has just left the list being
/// shown, and a chat that vanished on being moved reads as a deletion.
Future<void> moveChat(
  BuildContext context,
  WidgetRef ref,
  ChatState chat,
) async {
  if (!_mayRun(context, ref, chat, AppAction.moveChat)) return;
  final projects = await ref.read(chatRepositoryProvider).listProjects();
  if (!context.mounted) return;
  final picked = await pickProject(
    context,
    projects: everyProject(projects),
    current: chat.project,
  );
  if (picked == null || picked.project == chat.project) return;
  await ref.read(chatEditsProvider).move(chat, picked.project);
  ref
      .read(selectedProjectProvider.notifier)
      .select(localProject(picked.project));
}

Future<void> deleteChat(
  BuildContext context,
  WidgetRef ref,
  ChatState chat,
) async {
  final confirmed = await confirm(
    context,
    title: context.tr(ChatPhrase.deleteChatQuestion),
    message: context.tr(ChatPhrase.deleteTitleThisCannotBe, {
      "title": chat.title.titled(context.tr),
    }),
    confirmLabel: context.tr(CommonPhrase.delete),
    destructive: true,
  );
  if (!confirmed) return;
  await ref.read(chatEditsProvider).delete(chat.id);
}
