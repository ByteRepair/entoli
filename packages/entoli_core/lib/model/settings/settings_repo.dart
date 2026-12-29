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

/// The keys a device that is away answers only the schema's default for.
final _awayKeys = {
  for (final setting in SettingKeys.all)
    if (setting.away == SettingAway.defaulted) setting.key,
};

/// A write's answer: [refused] says why it did not land, null when it did.
final class SettingWrite {
  const SettingWrite.ok() : refused = null;

  const SettingWrite.refused(String this.refused);

  final String? refused;

  bool get ok => refused == null;

  @override
  String toString() =>
      refused == null ? "SettingWrite(ok)" : "SettingWrite($refused)";
}

/// The typed face of [AppData]: each value read and written through its
/// declaration in the schema, at the origin its address names.
///
/// A read walks chat → project → default project → app inside one origin,
/// starting at the address's level and ending at the setting's fallback. A
/// paired device's replica answers as its device's own document; when the
/// device is away, the setting's `away` policy decides what an answer is:
/// the last replica kept here, the schema fallback, or this device's value at
/// the same address.
///
/// A write lands here at this device's origin. A write aimed at a paired
/// device is its owner's to apply: `thisDevice` keys and keys it does not
/// sync are refused here, and a shared key is sent through [AppData.remoteWriter].
class SettingsRepo {
  SettingsRepo(this.data);

  final AppData data;

  /// The app's settings at [origin].
  AppSettings appAt(SettingsOrigin origin) =>
      AppSettings.of(_readable(origin, DataNamespaces.settings));

  /// A project's settings at [origin]; null [project] is the default.
  ProjectSettings projectAt(SettingsOrigin origin, {String? project}) =>
      ProjectSettings.of(
        _readable(origin, DataNamespaces.projectSettings, project: project),
      );

  /// A chat's settings at [origin].
  ChatMeta chatAt(
    SettingsOrigin origin, {
    String? project,
    required String chat,
  }) => ChatMeta.of(
    _readable(origin, DataNamespaces.chatMeta, project: project, chat: chat),
  );

  /// [origin]'s [namespace] document at [project]/[chat] as a whole-value
  /// reader sees it: away from its device, a key whose [Setting.away] is
  /// [SettingAway.defaulted] is left out, so it reads as the schema's own
  /// rather than as the last copy kept of it.
  SettingsDocument _readable(
    SettingsOrigin origin,
    DataNamespace namespace, {
    String? project,
    String? chat,
  }) {
    final doc = data.document(origin, namespace, project: project, chat: chat);
    if (data.isConnected(origin)) return doc;
    final away = {
      for (final key in _awayKeys)
        if (doc.has(key) || doc.stampOf(key) != null) key,
    };
    return away.isEmpty ? doc : doc.without(away);
  }

  /// Where a query for [setting] at [at] stands: [at] itself where its device
  /// is reachable or the kept copy answers, null where the declaration's own
  /// fallback does, or this device's address at the same level for
  /// `away: local`.
  SettingAddress? answerAt(Setting setting, SettingAddress at) {
    if (data.isConnected(at.origin)) return at;
    return switch (setting.away) {
      SettingAway.cached => at,
      SettingAway.defaulted => null,
      SettingAway.local => _local(at),
    };
  }

  /// What [at]'s own document alone holds for [setting], the chain not
  /// walked. Null where the declaration does not put the key at that level.
  T? own<T extends Object>(Setting<T> setting, SettingAddress at) {
    if (!setting.scopes.contains(at.scope)) return null;
    final from = answerAt(setting, at);
    return from == null ? null : _read(setting, from);
  }

  /// [setting]'s value at [at], walking the chain inside its origin.
  T? resolve<T extends Object>(Setting<T> setting, SettingAddress at) {
    final from = answerAt(setting, at);
    if (from != null) {
      for (final level in _chain(setting, from)) {
        final value = _read(setting, level);
        if (value != null) return value;
      }
    }
    return fallbackOf(setting);
  }

  /// What [setting] answers where no document holds it: its declaration's
  /// fallback, or null where it has none.
  static T? fallbackOf<T extends Object>(Setting<T> setting) =>
      setting is DefaultedSetting<T> ? setting.fallback : null;

  /// Sets [setting] to [value] at [at]. At this device's origin the
  /// document is written and persisted; at a paired device's the owner is
  /// asked, if the key may be changed from here at all.
  Future<SettingWrite> write<T extends Object>(
    Setting<T> setting,
    T? value,
    SettingAddress at,
  ) async {
    final refused = await putAll({setting: value}, at);
    return refused == null
        ? const SettingWrite.ok()
        : SettingWrite.refused(refused);
  }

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
      for (final setting in values.keys) {
        if (!setting.scopes.contains(at.scope)) return _notHere(setting);
      }
      await _writeHere(at, values);
      return null;
    }
    final held = _documentFor(at);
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
  /// saves. Answers the first refusal, null where all landed.
  Future<String?> writeAll(SettingsDocument desired, SettingAddress at) async {
    final held = _documentFor(at);
    final keys = {...desired.keys, ...held.raw.keys};
    final moved = <Setting, Object?>{};
    for (final key in keys) {
      final setting = SettingKeys.byKey[key];
      if (setting == null || !setting.scopes.contains(at.scope)) continue;
      final next = desired.rawOf(key);
      if (_deep.equals(next, held.rawOf(key))) continue;
      moved[setting] = next;
    }
    if (moved.isEmpty) return null;
    if (at.origin.isHere) {
      // One write and one save: the page's settings are one document.
      final changes = <Setting, Object?>{};
      for (final MapEntry(key: setting, value: next) in moved.entries) {
        if (next == null) {
          changes[setting] = null;
          continue;
        }
        // A value this build cannot read is a later build's: it is not a
        // clearing of the key, and writing null would hide it.
        final value = setting.codec.decode(next);
        if (value != null) changes[setting] = value;
      }
      if (changes.isEmpty) return null;
      await _writeHere(at, changes);
      return null;
    }
    // What the draft holds that the owner does not is the page's change, sent
    // as one write: each key with the stamp the draft was read at, so the
    // owner lands the group whole or refuses it whole.
    final fields = <String, Map<String, Object?>>{};
    final device = at.origin.deviceId;
    for (final MapEntry(key: setting, value: next) in moved.entries) {
      // A key the draft never held is not the draft's to clear.
      if (next == null && !desired.readHas(setting.key)) continue;
      final Stamp? read;
      if (desired.isCopy) {
        // The page read the owner's document: a key it has moved since is
        // refused rather than overwritten.
        read = desired.readStampOf(setting.key);
        if (held.stampOf(setting.key) != read) {
          return "${setting.key} changed on $device since this page was read";
        }
      } else {
        // Nothing was read from there: the write stands as what the owner
        // holds here now, as a single setting's does.
        read = held.stampOf(setting.key);
      }
      final Object? value;
      if (next == null) {
        // A value this build cannot read is a later build's: it is not the
        // draft's to clear, and writing null would hide it.
        if (held.rawOf(setting.key) case final was?) {
          if (setting.codec.decode(was) == null) continue;
        }
        value = null;
      } else {
        final decoded = setting.codec.decode(next);
        // A value this build cannot read is a later build's: it is not a
        // clearing of the key, and writing null would hide it.
        if (decoded == null) continue;
        value = setting.wireValue(decoded);
      }
      if (_remoteRefusal(setting, at) case final refused?) return refused;
      fields[setting.key] = wireFieldOf(value, read);
    }
    return _send(at, fields);
  }

  /// Why [setting] may not be written from here to [at]'s owner, or null
  /// where it may: what the declaration allows, the device being reachable,
  /// and a writer being bound.
  String? _remoteRefusal(Setting setting, SettingAddress at) {
    final device = at.origin.deviceId!;
    if (setting.refusal(at.scope) case final refusal?) {
      return switch (refusal) {
        SettingRefusal.notHere => _notHere(setting),
        SettingRefusal.ownDevice =>
          "${setting.key} is $device's own; it can only be changed there",
        SettingRefusal.unsynced => "${setting.key} stays on $device",
      };
    }
    if (!data.isConnected(at.origin)) return "$device is not connected";
    if (data.remoteWriter == null) return "$device cannot be written to";
    return null;
  }

  /// Sends [fields] to [at]'s owner as one write.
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

  T? _read<T extends Object>(Setting<T> setting, SettingAddress at) =>
      _documentFor(at).read(setting);

  SettingsDocument _documentFor(SettingAddress at) => data.document(
    at.origin,
    DataNamespaces.of(at.scope),
    project: at.project,
    chat: at.chat,
  );

  Future<void> _writeHere(SettingAddress at, Map<Setting, Object?> values) =>
      data.writeAll(
        at.origin,
        DataNamespaces.of(at.scope),
        values,
        project: at.project,
        chat: at.chat,
      );

  /// [at] on this device: what `away: local` answers from. Only an absent
  /// device reaches here, so the origin is always this one.
  SettingAddress _local(SettingAddress at) => SettingAddress(
    SettingsOrigin.here,
    at.scope,
    project: at.project,
    chat: at.chat,
  );

  static String _notHere(Setting setting) =>
      "${setting.key} is not a setting here";
}
