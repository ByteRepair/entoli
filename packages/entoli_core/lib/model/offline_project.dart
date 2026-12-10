import "package:path/path.dart" as p;

/// Where the copies kept of a paired device's chats are: a project here for
/// each of that device's, named for both, which no list names and
/// `AppConfig.projectDir` places outside `projects/`.
class OfflineProject {
  const OfflineProject(this.deviceId, this.directory);

  /// Null where [name] is no such project's.
  static OfflineProject? parse(String? name) {
    if (name == null || !isOfflineProject(name)) return null;
    final rest = name.substring(_prefix.length);
    final at = rest.indexOf(_separator);
    return at < 0
        ? null
        : OfflineProject(rest.substring(0, at), rest.substring(at + 1));
  }

  final String deviceId;

  /// The project's directory on its own device.
  final String directory;

  String get name => "$_prefix$deviceId$_separator$directory";

  // Not a character `projectNameFrom` lets a user type.
  static const _separator = "~";
  static const _prefix = "offline$_separator";

  /// Where it is, under the directory every such project is in.
  String get path => p.join(deviceId, "projects", directory);
}

bool isOfflineProject(String name) => name.startsWith(OfflineProject._prefix);
