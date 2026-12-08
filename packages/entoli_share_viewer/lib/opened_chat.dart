import "dart:typed_data";

import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/link_bytes.dart"
    show appLinkMaxLength, encodeLinkBytes;
import "package:entoli_core/model/models.dart" show Chat;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/store/chat_share.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:file/memory.dart";

/// A shared chat unpacked and loaded, from a link or a file alike: what the
/// page draws.
class OpenedChat {
  OpenedChat._(this.fs, this.config, this.store, this.chat, this.payload);

  /// The chat's own disk, in memory, since a browser has none.
  final MemoryFileSystem fs;
  final AppConfig config;
  final FileChatStore store;
  final Chat chat;

  /// The zip as a link's fragment, for Open in Entoli; null for a file too
  /// big to go as one.
  final String? payload;

  /// The data directory a shared chat is unpacked into.
  static const dataDir = "/entoli";

  /// [zip] unpacked into a disk of its own; null where it is not a whole
  /// shared chat. [payload] is the fragment it came in, where it came in one.
  static Future<OpenedChat?> open(Uint8List zip, {String? payload}) async {
    if (!zipEnds(zip)) return null;
    final fs = MemoryFileSystem(style: FileSystemStyle.posix);
    final AppConfig config;
    final FileChatStore store;
    final Chat chat;
    try {
      final unpacked = await unpackShare(zip, fs.directory(dataDir));
      if (unpacked == null) return null;
      config = unpacked.config;
      store = FileChatStore(config);
      final id = unpacked.chatId;
      final (loaded, states) = await (
        store.load(id),
        store.loadCardStates(id),
      ).wait;
      chat = loaded.copyWith(cardStates: states);
    } catch (_) {
      // A zip whose end is whole and whose members are not: the page says so.
      return null;
    }
    final chatId = chat.state.id;
    // A chat shared without its workspace has none to unpack; an empty one
    // is what the explorer says that of.
    fs.directory(config.workspaceDir(chatId)).createSync(recursive: true);
    payload ??= shareLinkLength(zip.length) <= appLinkMaxLength
        ? encodeLinkBytes(zip)
        : null;
    return OpenedChat._(fs, config, store, chat, payload);
  }
}
