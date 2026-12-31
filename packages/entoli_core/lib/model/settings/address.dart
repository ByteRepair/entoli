import "origin.dart";
import "setting.dart" show SettingScope;

/// Where a setting is asked for or written: which device's documents, at
/// which level, in which project and chat.
///
/// The chain a value resolves through never leaves [origin]: a chat on a
/// paired device reads that device's chat, project and app documents, never
/// this one's.
final class SettingAddress {
  const SettingAddress(this.origin, this.scope, {String? project, this.chat})
    : project = project == _defaultDir ? null : project;

  const SettingAddress.app(this.origin)
    : scope = SettingScope.app,
      project = null,
      chat = null;

  const SettingAddress.project(this.origin, {String? project})
    : scope = SettingScope.project,
      project = project == _defaultDir ? null : project,
      chat = null;

  const SettingAddress.chat(this.origin, String this.chat, {String? project})
    : scope = SettingScope.chat,
      project = project == _defaultDir ? null : project;

  /// `defaultProjectDir`, which a peer may send for the default project:
  /// null and it are one document.
  static const _defaultDir = "default";

  final SettingsOrigin origin;
  final SettingScope scope;

  /// Null is the default project.
  final String? project;

  final String? chat;

  @override
  bool operator ==(Object other) =>
      other is SettingAddress &&
      other.origin == origin &&
      other.scope == scope &&
      other.project == project &&
      other.chat == chat;

  @override
  int get hashCode => Object.hash(origin, scope, project, chat);

  @override
  String toString() {
    final place = switch (scope) {
      SettingScope.app => "app",
      SettingScope.project => "project ${project ?? "default"}",
      SettingScope.chat => "chat ${chat ?? "?"} in ${project ?? "default"}",
    };
    return "$place at $origin";
  }
}
