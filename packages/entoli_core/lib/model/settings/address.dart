import "origin.dart";
import "setting.dart" show SettingScope;

/// Where a setting is asked for or written: which device's documents, at
/// which level, in which project and chat.
///
/// The chain a value resolves through never leaves [origin]: a chat on a
/// paired device reads that device's chat, project and app documents, never
/// this one's.
final class SettingAddress {
  const SettingAddress(this.origin, this.scope, {this.project, this.chat});

  /// The app's level at [origin].
  const SettingAddress.app(this.origin)
    : scope = SettingScope.app,
      project = null,
      chat = null;

  /// A project's level at [origin]; null [project] is the default project.
  const SettingAddress.project(this.origin, {this.project})
    : scope = SettingScope.project,
      chat = null;

  /// A chat's level at [origin], within [project] (null: the default).
  const SettingAddress.chat(this.origin, String this.chat, {this.project})
    : scope = SettingScope.chat;

  final SettingsOrigin origin;
  final SettingScope scope;

  /// Null is the default project.
  final String? project;

  /// The chat, at the chat level.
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
