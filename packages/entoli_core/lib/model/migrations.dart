import "dart:convert";

import "package:file/file.dart";
import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform;
import "package:path/path.dart" as p;

import "documents.dart";
import "local_model.dart" show localProviderId;
import "log.dart";
import "voice_model.dart" show tinyAsrModelId, tinyAsrPackById;

/// Deletes a directory whole, what is read-only or a guest's included.
typedef DeleteTree = Future<void> Function(String path);

/// A change to the data directory that a release makes once. See "Migrations"
/// in AGENTS.md.
class Migration {
  const Migration(this.version, this.apply);

  /// The release this shipped in; what runs is decided by where the entry sits
  /// in [migrations].
  final String version;

  /// A data directory rather than the `AppConfig` over it: an entry describes a
  /// layout that no longer exists.
  final Future<void> Function(
    FileSystem fs,
    String dataDir,
    DeleteTree deleteTree,
  )
  apply;
}

/// The stamp in [dataDir] naming the entry that last ran there, not the app's
/// version: a release that leaves the layout alone leaves it where it was.
String migrationStamp(String dataDir) => p.join(dataDir, "version");

/// The chain, oldest first: each entry moves what the one above it left.
const List<Migration> migrations = [
  Migration("8.0.0", _athena),
  Migration("8.4.0", _todaysShapes),
  Migration("8.9.0", _ownNames),
  Migration("8.10.0", _onePalette),
  Migration("arm64-linux", _arm64Linux),
  Migration("9.10.0", _suggestFromTitle),
  Migration("model-by-model-sync", _modelByModelBases),
  Migration("voice-on-device", _voiceSettings),
  Migration("automatic-models", _automaticModels),
  Migration("memory-without-index", _dropMemoryIndexes),
  Migration("byte-repair-skills", _retireByteRepair),
  Migration("tinyasr-model", _tinyAsrModel),
];

/// 8.0.0: every reply names its author and every say whom it was for, so a
/// reply with no author is Athena's, and a message records the `/skill` and
/// `@agent` it named: the `documents` map becomes `references`, its keys in
/// order.
Future<void> _athena(FileSystem fs, String dataDir, DeleteTree _) async {
  final projects = fs.directory(p.join(dataDir, "projects"));
  if (!projects.existsSync()) return;
  await for (final project in projects.list()) {
    final chats = fs.directory(p.join(project.path, "chats"));
    if (!chats.existsSync()) continue;
    await for (final chat in chats.list()) {
      final log = fs.file(p.join(chat.path, "conv.jsonl"));
      if (log.existsSync()) await _athenaIn(log);
    }
  }
}

Future<void> _athenaIn(File log) async {
  final lines = await log.readAsLines();
  var changed = false;
  for (var i = 0; i < lines.length; i++) {
    final Object? record;
    try {
      record = jsonDecode(lines[i]);
    } on FormatException {
      // The line a kill landed in: the reader stops there, and so does this.
      break;
    }
    if (record is! Map<String, dynamic> || record["runtimeType"] != "message") {
      continue;
    }
    final authored = record["role"] == "assistant" && record["author"] == null;
    if (authored) record["author"] = "@athena";
    final addressed =
        record["role"] == "user" &&
        ((record["addressees"] as List?) ?? const []).isEmpty;
    if (addressed) record["addressees"] = ["@athena"];
    // What the references meant goes; the names stay, in the order written.
    final documents = record.remove("documents");
    if (documents is Map) record["references"] = documents.keys.toList();
    if (!authored && !addressed && documents == null) continue;
    lines[i] = jsonEncode(record);
    changed = true;
  }
  if (changed) {
    await writeThroughRename(
      log.fileSystem,
      log.path,
      utf8.encode("${lines.join("\n")}\n"),
    );
  }
}

/// Moves a whole data directory from where an earlier release kept it to [to],
/// before the chain runs over it: iOS's, from Documents into the App Group (see
/// "The workspaces in the Files app" in ios/AGENTS.md). Not an entry: it moves
/// the directory itself, before there is one to stamp.
///
/// A rename, the two being on one volume, where a copy would be gigabytes of
/// rootfs. False only where the rename failed, so the caller keeps [from].
bool relocateDataDir(
  FileSystem fs, {
  required String from,
  required String to,
}) {
  final old = fs.directory(from);
  if (fs.directory(to).existsSync() || !old.existsSync()) return true;
  try {
    old.renameSync(to);
    return true;
  } on FileSystemException catch (e) {
    logFailure("migrations", "moving the data directory failed", e);
    return false;
  }
}

/// 8.4.0: settings under a name they had before — at the app's level, a
/// project's and a chat's — provider entries from 7.0.0 or older, and
/// triggers in the reminder shape they began as, written in today's shape.
Future<void> _todaysShapes(FileSystem fs, String dataDir, DeleteTree _) async {
  await _rewriteJson<Map<String, dynamic>>(
    fs,
    p.join(dataDir, "settings.json"),
    (json) => _settingShapes(json) | _providerEntries(json),
  );
  await _rewriteJson<List<dynamic>>(
    fs,
    p.join(dataDir, "reminders.json"),
    _triggerShapes,
  );
  final projects = fs.directory(p.join(dataDir, "projects"));
  if (!projects.existsSync()) return;
  await for (final project in projects.list()) {
    await _rewriteJson(
      fs,
      p.join(project.path, "project.json"),
      _settingShapes,
    );
    final chats = fs.directory(p.join(project.path, "chats"));
    if (!chats.existsSync()) continue;
    await for (final chat in chats.list()) {
      await _rewriteJson(fs, p.join(chat.path, "meta.json"), _settingShapes);
    }
  }
}

/// [change] edits the decoded [T] and says whether it did; a file that is not
/// there, or does not decode to a [T], is left as it is.
Future<void> _rewriteJson<T>(
  FileSystem fs,
  String path,
  bool Function(T json) change,
) async {
  final file = fs.file(path);
  if (!file.existsSync()) return;
  final Object? json;
  try {
    json = jsonDecode(await file.readAsString());
  } on FormatException {
    return;
  }
  if (json is! T || !change(json)) return;
  await writeThroughRename(fs, path, utf8.encode(jsonEncode(json)));
}

/// 9.10.0: a provider added before suggested replies left their model unset,
/// which is Off; an install with a title model takes it for them too.
Future<void> _suggestFromTitle(FileSystem fs, String dataDir, DeleteTree _) =>
    _rewriteJson<Map<String, dynamic>>(fs, p.join(dataDir, "settings.json"), (
      json,
    ) {
      final provider = json["titleProviderId"];
      if (provider == null || json.containsKey("suggestProviderId")) {
        return false;
      }
      json["suggestProviderId"] = provider;
      if (json["titleModelId"] case final model?) {
        json["suggestModelId"] = model;
      }
      return true;
    });

/// What a sync pair last agreed was one hash for a provider's hand-added
/// models, which cannot say which models it covered: it goes, and the next
/// sync keeps both devices' models.
Future<void> _modelByModelBases(
  FileSystem fs,
  String dataDir,
  DeleteTree _,
) async {
  final pairs = fs.directory(p.join(dataDir, "sync", "settings"));
  if (!pairs.existsSync()) return;
  await for (final pair in pairs.list()) {
    if (p.extension(pair.path) != ".json") continue;
    await _rewriteJson<Map<String, dynamic>>(fs, pair.path, (json) {
      final base = json["base"];
      if (base is! Map) return false;
      var changed = false;
      for (final fields in base.values.whereType<Map<String, dynamic>>()) {
        changed = fields.remove("customModels") != null || changed;
      }
      return changed;
    });
  }
}

/// A voice model on the device names the on-device provider, where a file
/// naming none used to mean it; holding a button to talk is gone, since voice
/// mode opens muted instead.
Future<void> _voiceSettings(FileSystem fs, String dataDir, DeleteTree _) =>
    _rewriteJson<Map<String, dynamic>>(fs, p.join(dataDir, "settings.json"), (
      json,
    ) {
      var changed = false;
      for (final role in const ["voiceRecognition", "voiceSpeech"]) {
        if (json["${role}ModelId"] == null ||
            json["${role}ProviderId"] != null) {
          continue;
        }
        json["${role}ProviderId"] = "on-device";
        changed = true;
      }
      if (json.remove("voicePushToTalk") case final held?) {
        json["voiceTouchToSpeak"] = held;
        changed = true;
      }
      return changed;
    });

/// Each setting under the key it had before, moved under today's where that is
/// not already set, since today's is the newer word. And a command rule's
/// `writes`, which granted every command in the turn rather than the rule's
/// own, goes.
bool _settingShapes(Map<String, dynamic> json) {
  var changed = false;
  void move(
    String old,
    String key, [
    Object? Function(Object? value)? convert,
  ]) {
    if (!json.containsKey(old)) return;
    final value = json.remove(old);
    final converted = convert == null ? value : convert(value);
    if (converted != null) json.putIfAbsent(key, () => converted);
    changed = true;
  }

  // What the environment was called when a second backend spawned servers.
  move(
    "opencodeEnv",
    "environment",
    (v) => v is Map && v.isNotEmpty ? v : null,
  );
  move(
    "approveCommands",
    "approveMode",
    (v) => switch (v) {
      true => "ask",
      false => "never",
      _ => null,
    },
  );
  // The picker counted prompts and said chats.
  move("localModelKvCacheChats", "localModelKvCachePrompts");
  // A bool before it could inherit: true was a store of the project's own.
  move("useProjectMemory", "memory", (v) => v == true ? "on" : null);
  final rules = json["permissions"];
  if (rules is List) {
    for (final rule in rules) {
      if (rule is Map && rule.remove("writes") != null) changed = true;
    }
  }
  return changed;
}

/// A provider entry written by 7.0.0 or older had no name and a `label`
/// instead, its id its name and its models.dev id both; an `apiKey` left in one
/// is dropped, since keys live in the secret store.
bool _providerEntries(Map<String, dynamic> json) {
  final entries = json["llmProviders"];
  if (entries is! List) return false;
  var changed = false;
  for (final entry in entries) {
    if (entry is! Map<String, dynamic>) continue;
    if (entry.remove("apiKey") != null) changed = true;
    if (entry.containsKey("name")) continue;
    final label = entry.remove("label");
    entry["name"] = label is String ? label : entry["id"];
    entry["catalogId"] ??= entry["id"];
    changed = true;
  }
  return changed;
}

/// A trigger began as a reminder: its schedule in flat `at` and `repeat` keys
/// rather than a `source`, and a `temporary` bool where the TTL now is.
bool _triggerShapes(List<dynamic> triggers) {
  var changed = false;
  for (final trigger in triggers) {
    if (trigger is! Map<String, dynamic>) continue;
    if (trigger["source"] is! Map) {
      final at = trigger.remove("at");
      final repeat = trigger.remove("repeat");
      trigger["source"] = {"kind": "schedule", "at": ?at, "repeat": ?repeat};
      changed = true;
    }
    if (trigger.containsKey("temporary")) {
      final temporary = trigger.remove("temporary");
      if (temporary == false) trigger.putIfAbsent("tempChatTtl", () => "off");
      changed = true;
    }
  }
  return changed;
}

/// iOS's Linux became an arm64 one, which runs nothing installed for the x86
/// one: every CLI provider there goes, and what it answered moves to one that
/// is left.
Future<void> _arm64Linux(FileSystem fs, String dataDir, DeleteTree _) async {
  if (defaultTargetPlatform != TargetPlatform.iOS) return;
  await _rewriteJson<Map<String, dynamic>>(
    fs,
    p.join(dataDir, "settings.json"),
    _withoutCliProviders,
  );
  // The programs and the accounts signed in to them: only moved, since the
  // launch waits on this, and [deleteLeftovers] deletes it.
  final programs = fs.directory(p.join(dataDir, "cli-cache"));
  if (!programs.existsSync()) return;
  try {
    await programs.rename(_x86Programs(dataDir));
  } on FileSystemException catch (e) {
    logFailure("migrations", "moving the CLI programs aside failed", e);
  }
}

String _x86Programs(String dataDir) => p.join(dataDir, "cli-cache-x86");

bool _withoutCliProviders(Map<String, dynamic> json) {
  const clis = {
    "claudeCli",
    "codexCli",
    "copilotCli",
    "antigravityCli",
    "grokCli",
  };
  final gone = <Object?>{};
  final left = <Map<String, dynamic>>[];
  if (json["llmProviders"] case final List<dynamic> entries) {
    for (final entry in entries.whereType<Map<String, dynamic>>()) {
      clis.contains(entry["api"]) ? gone.add(entry["id"]) : left.add(entry);
    }
    json["llmProviders"] = left;
  }
  // Each role, and the key of a provider's that holds its default for it. An
  // entry holds none for images.
  const roles = {
    "default": "defaultModelId",
    "title": "defaultLightModelId",
    "classifier": "defaultLightModelId",
    "memory": "defaultLightModelId",
    "image": null,
  };
  for (final MapEntry(key: role, value: suggested) in roles.entries) {
    final provider = json["${role}ProviderId"];
    if (provider == null || !gone.contains(provider)) continue;
    json
      ..remove("${role}ProviderId")
      ..remove("${role}ModelId");
    final next = left.where((entry) => entry[suggested] != null).firstOrNull;
    // With no model, it is the provider's default.
    if (next != null) json["${role}ProviderId"] = next["id"];
  }
  json["providerSet"] = false;
  return true;
}

/// Deletes what earlier releases left that nothing reads: the tools Byte
/// Repair's setup put in [cacheDir] and, on iOS, the Alpines and the CLI
/// programs the entry above moved aside. Beside the chain rather than in it: a
/// launch does not wait on it. [deleteTree] gets past what a guest made
/// unwritable.
Future<void> deleteLeftovers(
  FileSystem fs, {
  required String dataDir,
  required String cacheDir,
  required DeleteTree deleteTree,
}) async {
  for (final path in [
    p.join(cacheDir, "byte-repair"),
    // Android's Alpine is under one of these ids, and is the one it runs.
    if (defaultTargetPlatform == TargetPlatform.iOS) ...[
      p.join(cacheDir, "rootfs", "alpine"),
      p.join(cacheDir, "rootfs", "alpine64"),
      _x86Programs(dataDir),
    ],
  ]) {
    if (!fs.directory(path).existsSync()) continue;
    try {
      await deleteTree(path);
    } on Exception catch (e) {
      logFailure("migrations", "deleting $path failed", e);
    }
  }
}

/// Bring [dataDir] to the end of [chain]. Called at launch and again after a
/// restore, since a backup unpacks the layout of the build that made it, stamp
/// and all.
///
/// [fresh] is a data directory this launch created, which is stamped and left
/// alone: without that the next release's entry would run over files that were
/// never in the shape it moves from.
///
/// [deleteTree] is a plain delete where none is given, which is enough where
/// nothing is read-only: in memory, or a shared chat's copy. [chain] is a
/// parameter so a test can drive the engine with entries of its own.
Future<void> runMigrations(
  FileSystem fs,
  String dataDir, {
  required bool fresh,
  DeleteTree? deleteTree,
  List<Migration> chain = migrations,
}) async {
  if (chain.isEmpty) return;
  if (fresh) return _stamp(fs, dataDir, chain.last);
  final delete =
      deleteTree ?? (path) => fs.directory(path).delete(recursive: true);
  for (final migration in await _pending(fs, dataDir, chain)) {
    await migration.apply(fs, dataDir, delete);
    // As each one goes rather than at the end: a run cut short by a kill picks
    // up at the entry it died in.
    await _stamp(fs, dataDir, migration);
  }
}

/// Nothing, where the stamp names no entry this build has — the directory was
/// written by a newer build, and moving its files to an older idea of the
/// layout is worse than leaving them where they are.
Future<List<Migration>> _pending(
  FileSystem fs,
  String dataDir,
  List<Migration> chain,
) async {
  final file = fs.file(migrationStamp(dataDir));
  if (!file.existsSync()) return chain;
  final stamped = (await file.readAsString()).trim();
  final at = chain.indexWhere((migration) => migration.version == stamped);
  return at < 0 ? const [] : chain.sublist(at + 1);
}

/// Through a rename: a `writeAsString` killed between its truncate and its
/// write leaves a stamp naming no entry, and that directory is frozen out of
/// every migration to come.
Future<void> _stamp(FileSystem fs, String dataDir, Migration migration) =>
    writeThroughRename(
      fs,
      migrationStamp(dataDir),
      utf8.encode(migration.version),
    );

/// 8.9.0: a paired device's record takes the name the device gives unless it is
/// `renamed`, the user's own. A record from before cannot say which its name
/// was, so each is the user's, bar "localhost", which is what a phone's
/// hostname said and nobody's choice.
Future<void> _ownNames(FileSystem fs, String dataDir, DeleteTree _) =>
    _rewriteJson(fs, p.join(dataDir, "sync", "devices.json"), (
      Map<String, dynamic> json,
    ) {
      var changed = false;
      for (final device in (json["devices"] as List<Object?>? ?? const [])) {
        if (device is! Map<String, dynamic> ||
            device["renamed"] != null ||
            device["name"] == "localhost") {
          continue;
        }
        device["renamed"] = true;
        changed = true;
      }
      return changed;
    });

/// 8.10.0: the palette is Morning Edition's and no longer a setting, so the
/// keys that chose one go from the app's settings.
Future<void> _onePalette(FileSystem fs, String dataDir, DeleteTree _) =>
    _rewriteJson(fs, p.join(dataDir, "settings.json"), (
      Map<String, dynamic> json,
    ) {
      var changed = false;
      for (final key in const [
        "primaryColour",
        "secondaryColour",
        "cornerRadius",
        "systemPalette",
      ]) {
        changed = json.remove(key) != null || changed;
      }
      return changed;
    });

/// A model setting holding nothing was Off once a provider that suggests a
/// model for it was there, and is Automatic now, so one that was Off says so.
/// Not the model for new chats, where nothing only ever meant not set up, nor
/// voice's, which the system's engines stood in for.
Future<void> _automaticModels(FileSystem fs, String dataDir, DeleteTree _) =>
    _rewriteJson<Map<String, dynamic>>(fs, p.join(dataDir, "settings.json"), (
      json,
    ) {
      final providers = [
        if (json["llmProviders"] case final List<dynamic> all)
          ...all.whereType<Map<dynamic, dynamic>>(),
      ];
      bool light(Map<dynamic, dynamic> p) => p["defaultLightModelId"] != null;
      bool draws(Map<dynamic, dynamic> p) =>
          const {
            "api.openai.com",
            "generativelanguage.googleapis.com",
            "openrouter.ai",
          }.contains(Uri.tryParse("${p["baseUrl"]}")?.host) ||
          const {"openai", "google", "openrouter"}.contains(p["catalogId"]);
      var changed = false;
      for (final (key, suggests) in [
        ("titleProviderId", light),
        ("suggestProviderId", light),
        ("classifierProviderId", light),
        ("memoryProviderId", light),
        ("imageProviderId", draws),
      ]) {
        if (json[key] != null || !providers.any(suggests)) continue;
        json[key] = "off";
        changed = true;
      }
      return changed;
    });

/// Memories are searched as they are read, so the index kept beside each
/// project's is nobody's.
Future<void> _dropMemoryIndexes(
  FileSystem fs,
  String dataDir,
  DeleteTree _,
) async {
  final projects = fs.directory(p.join(dataDir, "projects"));
  if (!projects.existsSync()) return;
  await for (final project in projects.list()) {
    final index = fs.file(p.join(project.path, "memory", "index.json"));
    if (index.existsSync()) await index.delete();
  }
}

/// Byte Repair was a built-in project, and is now skills every project has: its
/// directory becomes an ordinary project, without the copies of its bundled
/// skills and its setup marker, and all of it where no chat was ever had in it.
Future<void> _retireByteRepair(
  FileSystem fs,
  String dataDir,
  DeleteTree deleteTree,
) async {
  final project = p.join(dataDir, "projects", "byte-repair");
  if (!fs.directory(project).existsSync()) return;
  try {
    if (await _untouched(fs, project)) return await deleteTree(project);
    final marker = fs.file(p.join(project, ".setup-complete"));
    if (marker.existsSync()) await marker.delete();
    final copies = p.join(project, "skills-bundled");
    if (fs.directory(copies).existsSync()) await deleteTree(copies);
  } on Exception catch (e) {
    logFailure("migrations", "retiring the Byte Repair project failed", e);
  }
}

/// A TinyASR pack was a model of its own; TinyASR is one model now, hearing any
/// of its installed packs' languages. A saved pick naming a pack becomes the
/// model, and the voice language it held still names the language to hear.
Future<void> _tinyAsrModel(FileSystem fs, String dataDir, DeleteTree _) =>
    _rewriteJson<Map<String, dynamic>>(fs, p.join(dataDir, "settings.json"), (
      json,
    ) {
      final pack = json["voiceRecognitionModelId"];
      if (pack is! String || !pack.startsWith("tinyasr-")) return false;
      final provider = json["voiceRecognitionProviderId"];
      if (provider != null && provider != localProviderId) return false;
      json["voiceRecognitionModelId"] = tinyAsrModelId;
      // A one-language pack pinned its language; the one model would otherwise
      // detect among every installed pack's languages.
      final known = tinyAsrPackById(pack);
      final code = known?.pack ?? pack.substring("tinyasr-".length);
      if (json["voiceLanguage"] == null &&
          !(known?.multilingual ?? code.contains("-"))) {
        json["voiceLanguage"] = code;
      }
      return true;
    });

/// Whether [project] holds no file but what the app put there itself.
Future<bool> _untouched(FileSystem fs, String project) async {
  await for (final entry in fs.directory(project).list()) {
    switch (p.basename(entry.path)) {
      case "skills-bundled" || ".setup-complete":
        continue;
    }
    if (entry is! Directory) return false;
    if (!await entry
        .list(recursive: true, followLinks: false)
        .every((e) => e is Directory)) {
      return false;
    }
  }
  return true;
}
