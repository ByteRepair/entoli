import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/models.dart" show ChatTitle;
import "package:entoli_core/model/project.dart";
import "package:entoli_core/transcript/storage.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../widgets/section_header.dart";

/// Offers [files] a workspace over whatever is on screen; done once the page
/// is gone, saved or not.
Future<void> openShareTarget(BuildContext context, List<IncomingFile> files) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ShareTargetPage(files: files)),
    );

/// Where the files another app shared should go: each project's shared
/// workspace, the default included, then each chat's own. Picking one
/// writes the files there and closes the page.
class ShareTargetPage extends ConsumerWidget {
  const ShareTargetPage({super.key, required this.files});

  final List<IncomingFile> files;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final projects = everyProject(
      ref.watch(projectListProvider).value ?? const [],
    );
    final chats = ref.watch(chatListProvider).value ?? const [];
    return Scaffold(
      appBar: PageBar(
        title: context.tr.count(
          files.length,
          ChatPhrase.shareNFileTo,
          ChatPhrase.shareNFilesTo,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SectionHeader(context.tr(ShellPhrase.projects)),
          for (final project in projects)
            _Target(
              icon: Icons.folder_outlined,
              title: projectName(context.tr, project),
              subtitle: context.tr(ChatPhrase.sharedWorkspace),
              onTap: () => _save(
                ref,
                context,
                config.projectWorkspaceDir(project: project),
                projectName(context.tr, project),
              ),
            ),
          if (chats.isNotEmpty) ...[
            const Divider(),
            SectionHeader(context.tr(ShellPhrase.chats)),
            for (final chat in chats)
              _Target(
                icon: Icons.chat_bubble_outline,
                title: chat.title.titled(context.tr),
                subtitle: projectName(context.tr, chat.project),
                onTap: () => _save(
                  ref,
                  context,
                  config.workspaceDir(chat.id, project: chat.project),
                  chat.title.titled(context.tr),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _save(
    WidgetRef ref,
    BuildContext context,
    String dir,
    String title,
  ) async {
    try {
      await ref.read(workspaceProvider).writeIncoming(dir, files);
    } catch (e) {
      // Left open so the failure is on screen, not to be tried again: what
      // landed before it has landed, and a second pick would only move the
      // rest.
      logFailure("share", "could not save the share to $title", e);
      if (context.mounted) {
        say(context, context.tr(ChatPhrase.couldNotSaveError, {"error": e}));
      }
      return;
    }
    if (!context.mounted) return;
    Navigator.of(context).pop();
    notify(
      context,
      files.length == 1
          ? context.tr(ChatPhrase.savedNameToTitle, {
              "name": files.single.path,
              "title": title,
            })
          : context.tr(ChatPhrase.savedNFilesToTitle, {
              "n": files.length,
              "title": title,
            }),
    );
  }
}

class _Target extends StatelessWidget {
  const _Target({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    onTap: onTap,
  );
}
