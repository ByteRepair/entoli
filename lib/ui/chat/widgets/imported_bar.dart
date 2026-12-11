import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../app/chat_edits.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show say;
import "../../../core/l10n/translation.dart";
import "../../../app/devices/chat.dart";
import "stand_in_bar.dart";

/// Why an imported chat has no composer, and the two ways to enable it.
class ImportedBar extends ConsumerStatefulWidget {
  const ImportedBar({super.key, required this.chat});

  final ChatState chat;

  @override
  ConsumerState<ImportedBar> createState() => _ImportedBarState();
}

class _ImportedBarState extends ConsumerState<ImportedBar> {
  bool _busy = false;

  Future<void> _enable({required bool keepWorkspace}) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(chatEditsProvider)
          .enable(widget.chat, keepWorkspace: keepWorkspace);
    } catch (e) {
      logFailure("chat", "enabling imported chat ${widget.chat.id} failed", e);
      if (mounted) {
        say(context, context.tr.chat.couldNotEnableThisChat(error: e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Another device's is its own to enable, which a copy does not carry.
    if (!ref.watch(deviceChatProvider(widget.chat.id)).livesHere) {
      return StandInBar(
        icon: Icons.shield_outlined,
        text: context.tr.chat.thisConversationIsImportedAnd,
      );
    }
    return _bar();
  }

  Widget _bar() => StandInBar(
    icon: Icons.shield_outlined,
    text: context.tr.chat.thisConversationIsImportedMake,
    actions: [
      TextButton(
        onPressed: _busy ? null : () => _enable(keepWorkspace: false),
        child: Text(context.tr.chat.enableChat),
      ),
      FilledButton.tonal(
        onPressed: _busy ? null : () => _enable(keepWorkspace: true),
        child: Text(context.tr.chat.enableAndImport),
      ),
    ],
  );
}
