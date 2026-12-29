import "package:collection/collection.dart";

import "../app_data.dart";
import "../app_settings.dart";
import "../chat_meta.dart";
import "../project_settings.dart";
import "address.dart";
import "keys.dart";
import "origin.dart";
import "setting.dart";

const _deep = DeepCollectionEquality();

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
      for (final key in doc.keys)
        if (SettingKeys.byKey[key]?.away == SettingAway.defaulted) key,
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
    if (from == null) return _fallback(setting);
    for (final level in _chain(setting, from)) {
      final value = _read(setting, level);
      if (value != null) return value;
    }
    return _fallback(setting);
  }

  /// Sets [setting] to [value] at [at]. At this device's origin the
  /// document is written and persisted; at a paired device's the owner is
  /// asked, if the key may be changed from here at all.
  Future<SettingWrite> write<T extends Object>(
    Setting<T> setting,
    T? value,
    SettingAddress at,
  ) async {
    if (!setting.scopes.contains(at.scope)) {
      return SettingWrite.refused("${setting.key} is not a setting here");
    }
    if (at.origin.isHere) {
      await data.write(
        at.origin,
        DataNamespaces.of(at.scope),
        setting,
        value,
        project: at.project,
        chat: at.chat,
      );
      return const SettingWrite.ok();
    }
    final device = at.origin.deviceId!;
    final owner = data.document(at.origin, DataNamespaces.settings);
    if (setting.refusal(at.scope, atOwner: false, app: owner)
        case final refusal?) {
      return SettingWrite.refused(switch (refusal) {
        SettingRefusal.notHere => "${setting.key} is not a setting here",
        SettingRefusal.ownDevice =>
          "${setting.key} is $device's own; it can only be changed there",
        SettingRefusal.unsynced => "${setting.key} stays on $device",
        SettingRefusal.notShared => "$device does not share ${setting.key}",
      });
    }
    if (!data.isConnected(at.origin)) {
      return SettingWrite.refused("$device is not connected");
    }
    final writer = data.remoteWriter;
    if (writer == null) {
      return SettingWrite.refused("$device cannot be written to");
    }
    final refused = await writer.writeRemote(
      at,
      setting.key,
      setting.wireValue(value),
    );
    return refused == null
        ? const SettingWrite.ok()
        : SettingWrite.refused(refused);
  }

  /// Sets each of [values] at [at], as a settings row does: one write and one
  /// save at this device's origin, and a write sent per key to a paired
  /// device's. Answers the first refusal, null where all landed.
  Future<String?> putAll(
    Map<Setting, Object?> values,
    SettingAddress at,
  ) async {
    if (values.isEmpty) return null;
    if (at.origin.isHere) {
      for (final setting in values.keys) {
        if (!setting.scopes.contains(at.scope)) {
          return "${setting.key} is not a setting here";
        }
      }
      await data.writeAll(
        at.origin,
        DataNamespaces.of(at.scope),
        values,
        project: at.project,
        chat: at.chat,
      );
      return null;
    }
    for (final MapEntry(key: setting, value: value) in values.entries) {
      final wire = value == null ? null : setting.codec.encode(value);
      final refused = (await _writeWire(setting, wire, at)).refused;
      if (refused != null) return refused;
    }
    return null;
  }

  /// Writes every key [desired] holds that the document at [at] does not,
  /// and clears what [at] holds and [desired] does not: what a settings page
  /// saves. Answers the first refusal, null where all landed.
  Future<String?> writeAll(SettingsDocument desired, SettingAddress at) async {
    final held = _documentFor(at);
    final keys = {...desired.keys, ...held.raw.keys};
    if (at.origin.isHere) {
      // One write and one save: the page's settings are one document.
      final changes = <Setting, Object?>{};
      for (final key in keys) {
        final setting = SettingKeys.byKey[key];
        if (setting == null || !setting.scopes.contains(at.scope)) continue;
        final next = desired.rawOf(key);
        if (_deep.equals(next, held.rawOf(key))) continue;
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
      await data.writeAll(
        at.origin,
        DataNamespaces.of(at.scope),
        changes,
        project: at.project,
        chat: at.chat,
      );
      return null;
    }
    for (final key in keys) {
      final setting = SettingKeys.byKey[key];
      if (setting == null || !setting.scopes.contains(at.scope)) continue;
      final next = desired.rawOf(key);
      if (_deep.equals(next, held.rawOf(key))) continue;
      // A remote document is its owner's to bring in step: a key that moved
      // there since this draft was read keeps what the owner has, and one the
      // draft never held (or an untimed key the draft gave no time to) is not
      // the draft's to clear.
      final draft = desired.stampOf(key);
      final live = held.stampOf(key);
      if (draft == null || (live != null && draft.at <= live.at)) continue;
      final refused = (await _writeWire(setting, next, at)).refused;
      if (refused != null) return refused;
    }
    return null;
  }

  /// [write] for a value as a document holds it.
  Future<SettingWrite> _writeWire(
    Setting setting,
    Object? wire,
    SettingAddress at,
  ) => write(setting, wire == null ? null : setting.codec.decode(wire), at);

  /// The levels [at]'s chain walks, from the address up to the app's,
  /// inside [at]'s origin: only the levels the declaration puts the key at.
  /// A key only projects and chats hold follows the default project instead
  /// of the app's.
  List<SettingAddress> _chain(Setting setting, SettingAddress at) {
    final holds = setting.scopes.contains;
    switch (at.scope) {
      case SettingScope.app:
        return [if (holds(SettingScope.app)) SettingAddress.app(at.origin)];
      case SettingScope.project:
        return [if (holds(SettingScope.project)) at, ..._above(setting, at)];
      case SettingScope.chat:
        return [
          if (holds(SettingScope.chat)) at,
          if (holds(SettingScope.project))
            SettingAddress.project(at.origin, project: at.project),
          ..._above(setting, at),
        ];
    }
  }

  /// The levels above a project: the app's where the key is there, else the
  /// default project — the tier a key only projects and chats hold builds on.
  static List<SettingAddress> _above(Setting setting, SettingAddress at) {
    final holdsApp = setting.scopes.contains(SettingScope.app);
    return [
      if (holdsApp) SettingAddress.app(at.origin),
      if (!holdsApp &&
          setting.scopes.contains(SettingScope.project) &&
          at.project != null)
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

  /// [at] on this device: what `away: local` answers from. Only an absent
  /// device reaches here, so the origin is always this one.
  SettingAddress _local(SettingAddress at) => SettingAddress(
    SettingsOrigin.here,
    at.scope,
    project: at.project,
    chat: at.chat,
  );

  T? _fallback<T extends Object>(Setting<T> setting) =>
      setting is DefaultedSetting<T> ? setting.fallback : null;
}
