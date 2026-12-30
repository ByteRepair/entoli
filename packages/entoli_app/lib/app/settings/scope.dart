import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/transcript/reader.dart";

import "../../providers.dart";

sealed class ScopeAddress {
  const ScopeAddress(this.origin);

  /// The device whose settings these are: this one's, or a paired device's.
  final SettingsOrigin origin;

  /// The project these settings belong to, on whichever device it is; the
  /// app's level is that device's default project's.
  ProjectRef get ref => (device: origin.deviceId, project: project);

  /// The project this level is in, where it is below the app's.
  String? get project => null;
}

final class AppAddress extends ScopeAddress {
  const AppAddress([super.origin = SettingsOrigin.here]);
}

final class ProjectAddress extends ScopeAddress {
  const ProjectAddress(
    this.project, {
    SettingsOrigin origin = SettingsOrigin.here,
  }) : super(origin);

  /// Null is the default project.
  @override
  final String? project;
}

/// A chat's settings as its page holds them until Save: [document] is the
/// draft's `meta.json`, [project]'s level above it, and [onChange] is told of
/// each change written to it.
///
/// [origin] is the device the chat runs on: what its project and the app
/// above it answer from, and where a Save goes.
final class ChatAddress extends ScopeAddress {
  const ChatAddress(
    this.document, {
    this.project,
    SettingsOrigin origin = SettingsOrigin.here,
    required this.onChange,
  }) : super(origin);

  final SettingsDocument document;
  @override
  final String? project;
  final void Function() onChange;
}

/// A level reads only its own document; what it inherits is its [parent]'s
/// answer. Every level of one chain is on the same device, [origin].
sealed class SettingsScope {
  SettingsScope(this.repo, this.origin);

  /// The store this level reads through, which carries the device's `away`
  /// policy and its chain inside one origin.
  final SettingsRepo repo;

  final SettingsOrigin origin;

  SettingScope get level;

  /// The project this level is in, where it is below the app's.
  String? get project => null;

  /// This level at the device whose settings the page being built is about.
  /// A chat's names no chat: its level reads the draft, not a document.
  SettingAddress get address => SettingAddress(origin, level, project: project);

  SettingsScope get root => parent?.root ?? this;

  SettingsScope? get parent;

  /// Whether [setting] may be changed here: a paired device's own value is
  /// drawn, and only that device can change it.
  bool writable(Setting setting) =>
      origin.isHere || setting.reach != SettingReach.thisDevice;

  /// What this level's own document holds for [setting], where the device the
  /// level is on is reachable or the setting's `away` policy says a kept
  /// copy answers.
  T? own<T extends Object>(Setting<T> setting) => repo.own(setting, address);

  /// The level this one follows for [setting] while it holds nothing, null
  /// at the top for it, where nothing held means the built-in default.
  SettingsScope? above(Setting setting) => parent;

  T? inherited<T extends Object>(Setting<T> setting) =>
      above(setting)?.resolve(setting) ?? SettingsRepo.fallbackOf(setting);

  T? resolve<T extends Object>(Setting<T> setting) =>
      repo.resolve(setting, address);

  /// Whether unset is offered for [setting] here: where a level above
  /// carries it, or where the key has no fallback even at the top. A control
  /// then stands where the level above does, with a reset back to it once
  /// this level picks.
  bool offersUnset(Setting setting) =>
      above(setting) != null || setting is! DefaultedSetting;

  T? shown<T extends Object>(Setting<T> setting) =>
      offersUnset(setting) ? own(setting) : resolve(setting);

  /// Whether a reset here would change anything: the level holds a value
  /// and, at the top for [setting], one other than the default. Below the
  /// top a value equal to the level above's is still offered one, since it
  /// stops following that level. A value only its own device changes has
  /// none here, as nothing is offered for it.
  bool offersReset(Setting setting) {
    if (!writable(setting)) return false;
    final held = own(setting);
    if (held == null) return false;
    if (above(setting) != null) return true;
    return setting is! DefaultedSetting || held != setting.fallback;
  }

  Future<void> write<T extends Object>(Setting<T> setting, T? value) =>
      writeAll({setting: value});

  /// Sets each of [values] here in one write, so a pair is never half
  /// written. Throws where the device refused one, with its reason.
  Future<void> writeAll(Map<Setting, Object?> values) async {
    if (await repo.putAll(values, address) case final reason?) {
      throw StateError(reason);
    }
  }
}

/// The app's `settings.json`, the top of every chain.
final class AppScope extends SettingsScope {
  AppScope(super.repo, super.origin);

  @override
  SettingScope get level => SettingScope.app;

  @override
  SettingsScope? get parent => null;
}

/// A project's `project.json`, over the app's. What only projects and chats
/// hold — the sandbox, the rules — a project other than the default inherits
/// from the default project's, the tier every other project builds on.
final class ProjectScope extends SettingsScope {
  ProjectScope(
    super.repo,
    super.origin,
    this.project,
    this.parent, {
    this.base,
  });

  /// Null is the default project.
  @override
  final String? project;

  /// The default project's, for a project that is not it.
  final ProjectScope? base;

  @override
  final AppScope parent;

  /// A key only projects hold follows the default project's, which is the
  /// top for it.
  @override
  SettingsScope? above(Setting setting) =>
      setting.scopes.contains(SettingScope.app) ? parent : base;

  @override
  SettingScope get level => SettingScope.project;
}

/// A chat's `meta.json` as it is being edited: written here as the page
/// changes it, and saved whole by the page's Save.
final class ChatScope extends SettingsScope {
  ChatScope(this._document, this.parent, {required this.onChange})
    : super(parent.repo, parent.origin);

  final SettingsDocument _document;

  final void Function() onChange;

  @override
  String? get project => parent.project;

  @override
  SettingScope get level => SettingScope.chat;

  @override
  final ProjectScope parent;

  /// The draft's own values, which are this page's unsaved edits; what the
  /// device being away means is the declaration's, as at every level.
  @override
  T? own<T extends Object>(Setting<T> setting) =>
      repo.answerAt(setting, address) == null ? null : _document.read(setting);

  @override
  T? resolve<T extends Object>(Setting<T> setting) =>
      switch (repo.answerAt(setting, address)) {
        null => SettingsRepo.fallbackOf(setting),
        _ => _document.read(setting) ?? inherited(setting),
      };

  @override
  Future<void> writeAll(Map<Setting, Object?> values) {
    _document.setAll(values);
    onChange();
    return Future.value();
  }
}

/// Watches what [at]'s document answers from, so a page over a paired
/// device's settings is redrawn when its copy of them changes.
void _watch(
  SettingReader reader,
  SettingsOrigin origin,
  SettingScope scope, {
  String? project,
}) {
  if (origin.isHere) {
    // This device's documents are the notifiers', which watch them.
    switch (scope) {
      case SettingScope.app:
        reader.watch(appSettingsProvider);
      case SettingScope.project:
        reader.watch(projectSettingsProvider(project));
      case SettingScope.chat:
        break;
    }
    return;
  }
  reader.watch(
    documentChangedProvider(SettingAddress(origin, scope, project: project)),
  );
}

/// The device [at] reads from on the page being built: an address naming
/// this device inside a paired device's settings page means that device's
/// (`pairedSettingsOriginProvider`).
SettingsOrigin originAt(SettingReader reader, ScopeAddress at) {
  final device = reader.watch(pairedSettingsOriginProvider);
  return at.origin.isHere ? device : at.origin;
}

SettingsScope scopeAt(SettingReader reader, ScopeAddress at) {
  final origin = originAt(reader, at);
  return switch (at) {
    AppAddress() => _appScope(reader, origin),
    ProjectAddress(:final project) => _projectScope(reader, origin, project),
    ChatAddress(:final document, :final project, :final onChange) => ChatScope(
      document,
      _projectScope(reader, origin, project),
      onChange: onChange,
    ),
  };
}

AppScope _appScope(SettingReader reader, SettingsOrigin origin) {
  _watch(reader, origin, SettingScope.app);
  return AppScope(reader.read(settingsRepoProvider), origin);
}

ProjectScope _projectScope(
  SettingReader reader,
  SettingsOrigin origin,
  String? project,
) {
  final app = _appScope(reader, origin);
  final repo = reader.read(settingsRepoProvider);
  ProjectScope of(String? project, {ProjectScope? base}) {
    _watch(reader, origin, SettingScope.project, project: project);
    return ProjectScope(repo, origin, project, app, base: base);
  }

  return project == null ? of(null) : of(project, base: of(null));
}
