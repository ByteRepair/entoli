import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart" show defaultTargetPlatform;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/app_link.dart";
import "package:entoli_core/transcript/storage.dart" show fileSystemProvider;
import "package:entoli_core/view/widgets/dialogs.dart";

import "../providers.dart";
import "../app/chat_shares.dart";
import "../app/marketplace/preview.dart";
import "bot_avatar/bot_avatar_install.dart";
import "marketplace/marketplace_entry_preview.dart";
import "selection.dart";

/// Wraps the app so an `entoli://` link, or a chat file opened with the
/// app, opens what it names over whatever is
/// on screen. [appLinksProvider] delivers the link that launched the app and
/// every one after on the one stream.
class IncomingLinks extends ConsumerStatefulWidget {
  const IncomingLinks({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IncomingLinks> createState() => _IncomingLinksState();
}

class _IncomingLinksState extends ConsumerState<IncomingLinks> {
  late final StreamSubscription<Uri> _links;

  @override
  void initState() {
    super.initState();
    _links = ref
        .read(appLinksProvider)
        .listen(
          _open,
          onError: (Object e) =>
              logFailure("links", "cannot listen for entoli:// links", e),
        );
  }

  @override
  void dispose() {
    _links.cancel();
    super.dispose();
  }

  Future<void> _open(Uri uri) async {
    final link = AppLink.parse(uri);
    if (link == null) {
      logFailure("links", "not a link Entoli understands", uri.host);
      return;
    }
    if (!mounted) return;
    final navigator = Navigator.of(context);
    switch (link) {
      case NewChatLink(:final prompt):
        navigator.popUntil((r) => r.isFirst);
        openNewChat(context, ref, prompt: prompt);
      case SharedEntryLink(:final kind):
        final (entry, preview) = sharedEntry(link);
        if (link.bytes == null) {
          logFailure("links", "a shared ${kind.name} link arrived cut short");
        }
        unawaited(
          openMarketplaceEntry(
            context,
            kind: kind,
            entry: entry,
            preview: preview,
          ),
        );
      case AvatarLink(:final import):
        unawaited(openBotAvatarInstall(context, import));
      case SharedChatLink(:final zip):
        if (zip == null) {
          logFailure("links", "a shared chat link arrived cut short");
          say(context, "This shared chat's link arrived cut short.");
          return;
        }
        navigator.popUntil((r) => r.isFirst);
        await _importChat(zip, from: "link");
      case ChatFileLink():
        navigator.popUntil((r) => r.isFirst);
        final Uint8List bytes;
        try {
          bytes = await _read(link);
        } catch (e) {
          logFailure("links", "an opened chat file could not be read", e);
          if (mounted) say(context, "Could not open this file: $e");
          return;
        }
        await _importChat(bytes, from: "file");
      case InstallLink(:final kind, :final slug):
        // The provider logs a failed fetch; a missing slug is this one's.
        final entries = await ref
            .read(marketplaceEntriesProvider(kind).future)
            .then((listing) => listing.entries)
            .catchError((Object _) => const <Never>[]);
        final entry = entries.where((e) => e.slug == slug).firstOrNull;
        if (!mounted) return;
        if (entry == null) {
          logFailure("links", "no marketplace ${kind.name}", slug);
          say(context, "Could not find $slug in the marketplace.");
          return;
        }
        unawaited(openMarketplaceEntry(context, kind: kind, entry: entry));
    }
  }

  /// The bytes of [link]'s file. A copy only Entoli has is deleted once
  /// read: Android's of a content URI, and the one iOS puts in the app's
  /// Inbox for a file opened with it.
  Future<Uint8List> _read(ChatFileLink link) async {
    final fs = ref.read(fileSystemProvider);
    final path =
        link.path ??
        await ref.read(fileHandoffProvider).copyOpened(link.content!);
    final file = fs.file(path);
    final bytes = await file.readAsBytes();
    final inbox =
        defaultTargetPlatform == TargetPlatform.iOS &&
        path.contains("/Documents/Inbox/");
    if (link.content != null || inbox) {
      try {
        await file.delete();
      } catch (e) {
        logFailure("links", "an opened chat file's copy stayed", e);
      }
    }
    return bytes;
  }

  /// [zip] as a new chat, opened; [from] says what carried it.
  Future<void> _importChat(Uint8List zip, {required String from}) async {
    final String? id;
    try {
      id = await ref.read(chatSharesProvider).import(zip);
    } catch (e) {
      logFailure("links", "importing a shared chat failed", e);
      if (mounted) say(context, "Could not import this chat: $e");
      return;
    }
    if (id == null && mounted) {
      logFailure("links", "a shared chat $from held no chat");
      say(context, "This $from does not hold a shared chat.");
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
