import "package:collection/collection.dart";

import "../app_data.dart";
import "../app_settings.dart";
import "../chat_meta.dart";
import "../project_settings.dart";
import "../sync/data_merge.dart";
import "address.dart";
import "keys.dart";
import "origin.dart";
import "setting.dart";

const _deep = DeepCollectionEquality();

final _awayKeys = {
  for (final setting in SettingKeys.all)
    if (setting.away == SettingAway.defaulted) setting.key,
};

/// The typed face of [AppData]: each value read and written through its
/// declaration in the schema, at the origin its address names. A write aimed
/// at a paired device is its owner's to apply.
class SettingsRepo {
  SettingsRepo(this.data);

  final AppData data;

  AppSettings appAt(SettingsOrigin origin) =>
      AppSettings.of(_readable(SettingAddress.app(origin)));

  /// A project's settings at [origin]; null [project] is the default.
  ProjectSettings projectAt(SettingsOrigin origin, {String? project}) =>
      ProjectSettings.of(
        _readable(SettingAddress.project(origin, project: project)),
      );

  AppSettings get app => appAt(SettingsOrigin.here);

  ProjectSettings project(String? name) =>
      projectAt(SettingsOrigin.here, project: name);

  ChatMeta chatAt(
    SettingsOrigin origin, {
    String? project,
    required String chat,
  }) => ChatMeta.of(
    _readable(SettingAddress.chat(origin, chat, project: project)),
  );

  /// [at]'s document as a whole-value reader sees it: away from its device, a
  /// key whose [Setting.away] is [SettingAway.defaulted] is left out, so it
  /// reads as the schema's own rather than as the last copy kept of it.
  SettingsDocument _readable(SettingAddress at) {
    final doc = data.document(at);
    if (data.isConnected(at.origin)) return doc;
    final away = {
      for (final key in _awayKeys)
        if (doc.has(key) || doc.stampOf(key) != null) key,
    };
    return away.isEmpty ? doc : doc.without(away);
  }

  /// Where a query for [setting] at [at] stands: [at] itself where its device
  /// is reachable or the kept copy answers, null where the declaration's own
  /// fallback does.
  SettingAddress? answerAt(Setting setting, SettingAddress at) {
    if (data.isConnected(at.origin)) return at;
    return switch (setting.away) {
      SettingAway.cached => at,
      SettingAway.defaulted => null,
    };
  }

  /// What [at]'s own document alone holds for [setting], the chain not
  /// walked. Null where the declaration does not put the key at that level.
  T? own<T extends Object>(Setting<T> setting, SettingAddress at) {
    if (!setting.scopes.contains(at.scope)) return null;
    final from = answerAt(setting, at);
    return from == null ? null : data.document(from).read(setting);
  }

  T? resolve<T extends Object>(Setting<T> setting, SettingAddress at) =>
      _firstHeld(setting, at, _chain);

  /// What [setting] at [at] follows while [at] holds nothing: the levels
  /// above it in its chain, then the declaration's fallback.
  T? inherited<T extends Object>(Setting<T> setting, SettingAddress at) =>
      _firstHeld(setting, at, _above);

  /// The level [at] follows for [setting] while it holds nothing, null at
  /// the top for it, where nothing held means the declaration's fallback.
  SettingAddress? above(Setting setting, SettingAddress at) =>
      _above(setting, at).firstOrNull;

  T? _firstHeld<T extends Object>(
    Setting<T> setting,
    SettingAddress at,
    List<SettingAddress> Function(Setting setting, SettingAddress at) levels,
  ) {
    final from = answerAt(setting, at);
    if (from != null) {
      for (final level in levels(setting, from)) {
        final value = data.document(level).read(setting);
        if (value != null) return value;
      }
    }
    return fallbackOf(setting);
  }

  static T? fallbackOf<T extends Object>(Setting<T> setting) =>
      setting is DefaultedSetting<T> ? setting.fallback : null;

  /// Sets each of [values] at [at], as a settings row does: one write and one
  /// save at this device's origin, and one write to a paired device's, which
  /// its owner applies whole or refuses whole. Answers the refusal, null
  /// where all landed.
  Future<String?> putAll(
    Map<Setting, Object?> values,
    SettingAddress at,
  ) async {
    if (values.isEmpty) return null;
    if (at.origin.isHere) {
      // The device that owns a document may change any key in it: only a
      // setting of another level is refused.
      for (final setting in values.keys) {
        if (!setting.scopes.contains(at.scope)) {
          return "${setting.key} is not a setting here";
        }
      }
      await data.update(at, change: (doc) => doc.setAll(values));
      return null;
    }
    final held = data.document(at);
    final fields = <String, Map<String, Object?>>{};
    for (final MapEntry(key: setting, value: value) in values.entries) {
      if (_remoteRefusal(setting, at) case final refused?) return refused;
      fields[setting.key] = wireFieldOf(
        setting.wireValue(value),
        held.stampOf(setting.key),
      );
    }
    return _send(at, fields);
  }

  /// Writes every key [desired] holds that the document at [at] does not,
  /// and clears what [at] holds and [desired] does not: what a settings page
  /// saves. A draft read from the document writes only the keys it changed,
  /// so a newer value another device wrote since stands. Answers the first
  /// refusal, null where all landed.
  Future<String?> writeAll(SettingsDocument desired, SettingAddress at) async {
    final held = data.document(at);
    final keys = {...desired.keys, ...held.raw.keys};
    final moved = <Setting, Object?>{};
    for (final key in keys) {
      final setting = SettingKeys.byKey[key];
      if (setting == null || !setting.scopes.contains(at.scope)) continue;
      if (!desired.changedSinceRead(key)) continue;
      final next = desired.rawOf(key);
      if (_deep.equals(next, held.rawOf(key))) continue;
      moved[setting] = next;
    }
    if (moved.isEmpty) return null;
    if (!at.origin.isHere) return _writeThere(desired, held, moved, at);
    // One write and one save, since the page's settings are one document.
    final changes = <Setting, Object?>{};
    for (final MapEntry(key: setting, value: next) in moved.entries) {
      final value = _landing(setting, next);
      if (next == null || value != null) changes[setting] = value;
    }
    if (changes.isNotEmpty) {
      await data.update(at, change: (doc) => doc.setAll(changes));
    }
    return null;
  }

  /// The value [setting]'s [raw] lands here as, or null where it does not
  /// land: the key is cleared ([raw] is null), or [raw] is a later build's,
  /// which this build cannot read and writing null would hide.
  static Object? _landing(Setting setting, Object? raw) =>
      raw == null ? null : setting.codec.decode(raw);

  /// [moved] sent to [at]'s owner as one write: each key with the stamp the
  /// draft was read at, so the owner lands the group whole or refuses it
  /// whole.
  Future<String?> _writeThere(
    SettingsDocument desired,
    SettingsDocument held,
    Map<Setting, Object?> moved,
    SettingAddress at,
  ) async {
    final device = at.origin.deviceId;
    final fields = <String, Map<String, Object?>>{};
    for (final MapEntry(key: setting, value: next) in moved.entries) {
      // A key the draft never held is not the draft's to clear.
      if (next == null && !desired.readHas(setting.key)) continue;
      final Stamp? read;
      if (desired.isCopy) {
        // The page read the owner's document: a key it has moved since is
        // refused rather than overwritten, whatever the draft would do to it.
        read = desired.readStampOf(setting.key);
        final now = held.stampOf(setting.key);
        // This device's own last write is not a change to refuse over.
        if (now != read && now?.by != data.deviceId) {
          final named = data.remoteWriter?.named(device!) ?? device;
          return "${setting.key} changed on $named since this page was read";
        }
      } else {
        // Nothing was read from there: the write stands as what the owner
        // holds here now, as a single setting's does.
        read = held.stampOf(setting.key);
      }
      final value = _landing(setting, next);
      // A later build's value is neither the draft's to write nor to clear.
      if (next != null && value == null) continue;
      if (next == null) {
        final was = held.rawOf(setting.key);
        if (was != null && _landing(setting, was) == null) continue;
      }
      if (_remoteRefusal(setting, at) case final refused?) return refused;
      fields[setting.key] = wireFieldOf(
        value == null ? null : setting.wireValue(value),
        read,
      );
    }
    return _send(at, fields);
  }

  String? _remoteRefusal(Setting setting, SettingAddress at) {
    final device = at.origin.deviceId!;
    final writer = data.remoteWriter;
    final named = writer?.named(device) ?? device;
    if (writeRefusal(setting, scope: at.scope, owner: named)
        case final refused?) {
      return refused;
    }
    if (!data.isConnected(at.origin)) return "$named is not connected";
    if (writer == null) return "$device cannot be written to";
    return null;
  }

  Future<String?> _send(SettingAddress at, WireFields fields) async =>
      fields.isEmpty ? null : data.remoteWriter!.writeRemote(at, fields);

  /// The levels [at]'s chain walks, from the address up to the app's,
  /// inside [at]'s origin: only the levels the declaration puts the key at.
  /// A key only projects and chats hold follows the default project instead
  /// of the app's.
  List<SettingAddress> _chain(Setting setting, SettingAddress at) {
    final holds = setting.scopes.contains;
    if (at.scope == SettingScope.app) {
      return [if (holds(SettingScope.app)) at];
    }
    return [
      if (holds(at.scope)) at,
      if (at.scope == SettingScope.chat && holds(SettingScope.project))
        SettingAddress.project(at.origin, project: at.project),
      if (holds(SettingScope.app))
        SettingAddress.app(at.origin)
      else if (holds(SettingScope.project) && at.project != null)
        SettingAddress.project(at.origin),
    ];
  }

  List<SettingAddress> _above(Setting setting, SettingAddress at) {
    final chain = _chain(setting, at);
    return chain.isNotEmpty && chain.first == at ? chain.sublist(1) : chain;
  }
}
