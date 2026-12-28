import "package:entoli_core/model/app_data.dart" show DataNamespaces;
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
  ProjectRef get ref => (device: origin.deviceId, project: null);

  /// This same address at [origin].
  ScopeAddress withOrigin(SettingsOrigin origin);
}

final class AppAddress extends ScopeAddress {
  const AppAddress([super.origin = SettingsOrigin.here]);

  @override
  AppAddress withOrigin(SettingsOrigin origin) => AppAddress(origin);
}

final class ProjectAddress extends ScopeAddress {
  const ProjectAddress(
    this.project, {
    SettingsOrigin origin = SettingsOrigin.here,
  }) : super(origin);

  /// Null is the default project.
  final String? project;

  @override
  ProjectRef get ref => (device: origin.deviceId, project: project);

  @override
  ProjectAddress withOrigin(SettingsOrigin origin) =>
      ProjectAddress(project, origin: origin);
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
  final String? project;
  final void Function() onChange;

  @override
  ProjectRef get ref => (device: origin.deviceId, project: project);

  @override
  ChatAddress withOrigin(SettingsOrigin origin) => ChatAddress(
    document,
    project: project,
    origin: origin,
    onChange: onChange,
  );
}

/// A level reads only its own document; what it inherits is its [parent]'s
/// answer. Every level of one chain is on the same device, [origin].
sealed class SettingsScope {
  SettingScope get level;

  SettingsOrigin get origin;

  SettingsScope get root;

  SettingsScope? get parent;

  SettingsDocument get document;

  T? own<T extends Object>(Setting<T> setting) => document.read(setting);

  /// The level this one follows for [setting] while it holds nothing, null
  /// at the top for it, where nothing held means the built-in default.
  SettingsScope? above(Setting setting) => parent;

  T? inherited<T extends Object>(Setting<T> setting) {
    final level = above(setting);
    if (level != null) return level.resolve(setting);
    return setting is DefaultedSetting<T> ? setting.fallback : null;
  }

  T? resolve<T extends Object>(Setting<T> setting) =>
      own(setting) ?? inherited(setting);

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
  /// stops following that level.
  bool offersReset(Setting setting) {
    final held = own(setting);
    if (held == null) return false;
    if (above(setting) != null) return true;
    return setting is! DefaultedSetting || held != setting.fallback;
  }

  Future<void> write<T extends Object>(Setting<T> setting, T? value) =>
      writeAll({setting: value});

  /// Sets each of [values] here in one write, so a pair is never half
  /// written. Throws where the device refused one, with its reason.
  Future<void> writeAll(Map<Setting, Object?> values);
}

/// Throws [reason] where a paired device refused a write: what the page says.
void _orThrow(String? reason) {
  if (reason != null) throw StateError(reason);
}

/// The app's `settings.json`, the top of every chain.
final class AppScope extends SettingsScope {
  AppScope(this._repo, this.origin);

  final SettingsRepo _repo;

  @override
  final SettingsOrigin origin;

  @override
  SettingScope get level => SettingScope.app;

  @override
  SettingsScope get root => this;

  @override
  SettingsScope? get parent => null;

  @override
  SettingsDocument get document =>
      _repo.data.document(origin, DataNamespaces.settings);

  @override
  Future<void> writeAll(Map<Setting, Object?> values) async =>
      _orThrow(await _repo.putAll(values, SettingAddress.app(origin)));
}

/// A project's `project.json`, over the app's. What only projects and chats
/// hold — the sandbox, the rules — a project other than the default inherits
/// from the default project's, the tier every other project builds on.
final class ProjectScope extends SettingsScope {
  ProjectScope(
    this._repo,
    this.origin,
    this.project,
    this._parent, {
    this.base,
  });

  final String? project;

  /// The default project's, for a project that is not it.
  final ProjectScope? base;

  final SettingsRepo _repo;

  @override
  final SettingsOrigin origin;

  final AppScope _parent;

  /// A key only projects hold follows the default project's, which is the
  /// top for it.
  @override
  SettingsScope? above(Setting setting) =>
      setting.scopes.contains(SettingScope.app) ? parent : base;

  @override
  SettingScope get level => SettingScope.project;

  @override
  SettingsScope get root => _parent;

  @override
  AppScope get parent => _parent;

  @override
  SettingsDocument get document => _repo.data.document(
    origin,
    DataNamespaces.projectSettings,
    project: project,
  );

  @override
  Future<void> writeAll(Map<Setting, Object?> values) async => _orThrow(
    await _repo.putAll(
      values,
      SettingAddress.project(origin, project: project),
    ),
  );
}

/// A chat's `meta.json` as it is being edited: written here as the page
/// changes it, and saved whole by the page's Save.
final class ChatScope extends SettingsScope {
  ChatScope(this._document, this._parent, {required this.onChange});

  final SettingsDocument _document;
  final ProjectScope _parent;

  final void Function() onChange;

  @override
  SettingScope get level => SettingScope.chat;

  @override
  SettingsOrigin get origin => _parent.origin;

  @override
  SettingsScope get root => _parent.root;

  @override
  ProjectScope get parent => _parent;

  @override
  SettingsDocument get document => _document;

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
  String? chat,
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
    documentChangedProvider(
      SettingAddress(origin, scope, project: project, chat: chat),
    ),
  );
}

/// [at] at the device whose settings the page being built is about: an
/// address naming this device inside a paired device's settings page means
/// that device's (`pairedSettingsOriginProvider`).
ScopeAddress atOrigin(SettingReader reader, ScopeAddress at) {
  final device = reader.watch(pairedSettingsOriginProvider);
  return at.origin.isHere && !device.isHere ? at.withOrigin(device) : at;
}

SettingsScope scopeAt(SettingReader reader, ScopeAddress address) =>
    _scopeAt(reader, atOrigin(reader, address));

SettingsScope _scopeAt(SettingReader reader, ScopeAddress address) =>
    switch (address) {
      AppAddress() => _appScope(reader, address.origin),
      final ProjectAddress at => projectScopeAt(reader, at),
      final ChatAddress at => ChatScope(
        at.document,
        projectScopeAt(reader, ProjectAddress(at.project, origin: at.origin)),
        onChange: at.onChange,
      ),
    };

AppScope _appScope(SettingReader reader, SettingsOrigin origin) {
  _watch(reader, origin, SettingScope.app);
  return AppScope(reader.read(settingsRepoProvider), origin);
}

/// [at]'s scope, the app's above it on whichever device it is.
ProjectScope projectScopeAt(SettingReader reader, ProjectAddress address) {
  final at = atOrigin(reader, address) as ProjectAddress;
  final app = _appScope(reader, at.origin);
  final repo = reader.read(settingsRepoProvider);
  ProjectScope of(String? project, {ProjectScope? base}) {
    _watch(reader, at.origin, SettingScope.project, project: project);
    return ProjectScope(repo, at.origin, project, app, base: base);
  }

  final project = at.project;
  return project == null ? of(null) : of(project, base: of(null));
}
