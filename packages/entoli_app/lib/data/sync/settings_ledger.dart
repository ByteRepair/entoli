import "dart:convert";

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "package:entoli_core/model/documents.dart";
import "package:entoli_core/model/file_errors.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/settings/settings_merge.dart";

/// What one pair has settled about its settings, kept per peer: who wins a
/// conflict, and what the two last agreed.
class SettingsPairState {
  SettingsPairState({this.precedence, this.base});

  SyncPrecedence? precedence;
  MergeBase? base;

  bool get syncs => precedence?.syncs ?? false;

  Map<String, Object?> toJson() => {
    "precedence": ?precedence?.toJson(),
    "base": ?base?.toJson(),
  };

  static SettingsPairState fromJson(Object? json) => json is Map
      ? SettingsPairState(
          precedence: SyncPrecedence.fromJson(json["precedence"]),
          base: MergeBase.fromJson(json["base"]),
        )
      : SettingsPairState();
}

abstract interface class SettingsLedger {
  Future<SettingsPairState> read(String peerId);
  Future<void> write(String peerId, SettingsPairState state);
  Future<void> forget(String peerId);
}

/// One JSON file per peer under [directory]: `sync/settings/<id>.json`,
/// beside the registry and out of every backup with it.
class FileSettingsLedger implements SettingsLedger {
  FileSettingsLedger(this._fs, this.directory) : _writer = RenameWriter(_fs);

  final FileSystem _fs;
  final RenameWriter _writer;
  final String directory;

  String _path(String peerId) => p.join(directory, "$peerId.json");

  @override
  Future<SettingsPairState> read(String peerId) async {
    try {
      final text = await _fs.file(_path(peerId)).readAsString();
      return SettingsPairState.fromJson(jsonDecode(text));
    } on FileSystemException catch (e) {
      if (!e.isNotFound) rethrow;
      return SettingsPairState();
    } on FormatException catch (e) {
      // The message alone: the exception's text is the file's contents.
      logFailure(
        "sync",
        "settings state for $peerId would not parse",
        e.message,
      );
      return SettingsPairState();
    }
  }

  var _made = false;

  @override
  Future<void> write(String peerId, SettingsPairState state) async {
    if (!_made) {
      await _fs.directory(directory).create(recursive: true);
      _made = true;
    }
    await _writer.write(_path(peerId), jsonEncode(state.toJson()));
  }

  @override
  Future<void> forget(String peerId) async {
    final file = _fs.file(_path(peerId));
    if (file.existsSync()) await file.delete();
  }
}
