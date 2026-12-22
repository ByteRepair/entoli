import "package:path/path.dart" as p;

/// [path] from the repository's root; `flutter test` runs from the package's
/// root, two levels down.
String repoPath(String path) => p.normalize(p.join("..", "..", path));
