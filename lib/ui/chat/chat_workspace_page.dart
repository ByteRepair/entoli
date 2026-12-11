import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/devices/chat.dart";
import "../../app/devices/device.dart" show Access;
import "../../core/l10n/translation.dart";
import "widgets/chat_strip.dart";

Future<void> openChatWorkspace(
  BuildContext context, {
  required String chatId,
  required String? project,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => ChatWorkspacePage(chatId: chatId, project: project),
  ),
);

/// The explorer over a chat's own files, on whichever device they are. It
/// stays on the files it opened, so an edit is never left behind: where the
/// chat goes between this device and its home, those are only read.
class ChatWorkspacePage extends ConsumerStatefulWidget {
  const ChatWorkspacePage({
    super.key,
    required this.chatId,
    required this.project,
  });

  final String chatId;
  final String? project;

  @override
  ConsumerState<ChatWorkspacePage> createState() => _ChatWorkspacePageState();
}

class _ChatWorkspacePageState extends ConsumerState<ChatWorkspacePage> {
  late final String? _openedOn;
  late final _files = _chat.files(project: widget.project);

  DeviceChat get _chat => ref.read(deviceChatProvider(widget.chatId));

  @override
  void initState() {
    super.initState();
    _openedOn = _chat.runsOn;
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(deviceChatProvider(widget.chatId));
    return WorkspacePage(
      workspace: _files.workspace,
      root: _files.root,
      title: context.tr.chat.chatWorkspace,
      readOnly:
          chat.runsOn != _openedOn || ref.watch(chat.access) != Access.full,
      banner: switch (ref.watch(chat.homeName)) {
        null => null,
        final home => ChatStrip(chatId: widget.chatId, deviceName: home),
      },
    );
  }
}
