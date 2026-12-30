import "dart:convert";

import "package:crypto/crypto.dart";
import "package:file/file.dart" show FileMode;
import "package:path/path.dart" as p;

import "chat_log.dart";
import "config.dart";
import "data_node.dart";
import "documents.dart" show writeThroughRename;
import "offline_project.dart";
import "settings/address.dart";
import "settings/origin.dart";
import "settings/setting.dart" show SettingScope;

/// A chat's log as the store keeps it: `conv.jsonl`, one `ChatRecord` to a
/// line, appended as a turn happens and never rewritten but for a kept copy
/// made what its home device says it is.
///
/// This device's own logs and the copies kept of a paired device's are the
/// only ones here; a mirror's records are its home device's and held in
/// memory, never filed.
class ChatLogNode extends DataNode<List<ChatRecord>> {
  const ChatLogNode() : super(DataNamespace.chatLog);

  /// The address of [chatId]'s log: this device's, or the copy kept of the
  /// device whose project it is in.
  static SettingAddress address(String chatId, {String? project}) {
    final offline = OfflineProject.parse(project);
    return SettingAddress.chat(
      offline == null
          ? SettingsOrigin.here
          : SettingsOrigin.device(offline.deviceId),
      chatId,
      project: project,
    );
  }

  /// What two devices' logs are told to begin alike by.
  static String hash(Iterable<ChatRecord> records) =>
      sha256.convert(utf8.encode(encodeLog(records))).toString();

  /// Whether [log] begins with the [lines] whose [hash] it is.
  static bool begins(List<ChatRecord> log, int lines, String? hash) =>
      lines == 0 ||
      lines <= log.length && ChatLogNode.hash(log.take(lines)) == hash;

  @override
  DataRetention retention(SettingAddress at) {
    if (at.scope != SettingScope.chat) {
      throw ArgumentError.value(at, "at", "not a chat's log");
    }
    if (at.origin.isHere) return DataRetention.owned;
    final offline = OfflineProject.parse(at.project);
    if (offline != null && offline.deviceId == at.origin.deviceId) {
      return DataRetention.kept;
    }
    throw ArgumentError.value(
      at,
      "at",
      "no log of ${at.origin.deviceId} is kept here",
    );
  }

  @override
  String path(AppConfig config, SettingAddress at) {
    // Refuses an address whose log is not kept here.
    retention(at);
    final chat = at.chat;
    if (chat == null) {
      throw ArgumentError.value(chat, "chat", "a chat's log needs its chat");
    }
    checkDataName(chat, "chat");
    return config.convFile(chat, project: at.project);
  }

  /// What [at]'s log holds, read as it is now; nothing where there is none.
  Future<List<ChatRecord>> read(DataHost host, SettingAddress at) async {
    final file = host.config.fs.file(path(host.config, at));
    return decode(
      host,
      file.existsSync() ? await file.readAsString() : null,
      at,
    );
  }

  /// Add [records] to the end of [at]'s log.
  ///
  /// Nothing here creates the chat's directory: every append follows the write
  /// that made it, and three directory checks per checkpoint are three stats on
  /// the path a turn waits for.
  Future<void> append(
    DataHost host,
    SettingAddress at,
    Iterable<ChatRecord> records,
  ) async {
    final text = encode(records.toList(), at);
    // An append of nothing must not make the file where the chat has none.
    if (text.isEmpty) return;
    await host.config.fs
        .file(path(host.config, at))
        // Straight onto the end of the file, not through [write]: a rename
        // would have to write out everything already there to put one line on
        // it.
        .writeAsString(text, mode: FileMode.append);
  }

  /// Write [at]'s log anew, in place of what it held.
  Future<void> replace(
    DataHost host,
    SettingAddress at,
    Iterable<ChatRecord> records,
  ) => write(host, at, encode(records.toList(), at));

  /// Drop [at]'s log; nothing where there is none.
  Future<void> remove(DataHost host, SettingAddress at) async {
    final file = host.config.fs.file(path(host.config, at));
    if (file.existsSync()) await file.delete();
  }

  @override
  Future<void> write(DataHost host, SettingAddress at, String text) async {
    final config = host.config;
    final path = this.path(config, at);
    await config.fs.directory(p.dirname(path)).create(recursive: true);
    await writeThroughRename(config.fs, path, utf8.encode(text));
  }

  @override
  List<ChatRecord> decode(DataHost host, String? text, SettingAddress at) =>
      text == null ? const [] : decodeLog(text);

  @override
  String encode(List<ChatRecord> value, SettingAddress at) => encodeLog(value);
}
