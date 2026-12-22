import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:yaml/yaml.dart";

import "workspace_packages.dart";

/// Every package the workspace resolved, by name, as its pubspec.
Map<String, YamlMap> _pubspecs() {
  final config = File(p.join(".dart_tool", "package_config.json"));
  final base = Uri.directory(p.absolute(".dart_tool"));
  final packages =
      (jsonDecode(config.readAsStringSync()) as Map)["packages"] as List;
  return {
    for (final package in packages.cast<Map>())
      if (File(base.resolve("${package["rootUri"]}/pubspec.yaml").toFilePath())
          case final pubspec when pubspec.existsSync())
        package["name"] as String:
            loadYaml(pubspec.readAsStringSync()) as YamlMap,
  };
}

/// What [pubspec] depends on to run: not its dev dependencies, which no
/// build of it carries.
Set<String> _dependencies(YamlMap pubspec) => {
  ...?(pubspec["dependencies"] as YamlMap?)?.keys.cast<String>(),
};

/// A Flutter plugin is a package whose pubspec says it is one.
bool _isPlugin(YamlMap pubspec) => switch (pubspec["flutter"]) {
  final YamlMap flutter => flutter.containsKey("plugin"),
  _ => false,
};

void main() {
  final pubspecs = _pubspecs();

  /// Each plugin reachable from [from] without passing through [skip], as
  /// the path to it: `entoli_app -> url_launcher`.
  List<String> pluginsFrom(String from, {Set<String> skip = const {}}) {
    final via = <String, String>{from: from};
    final queue = [from];
    final found = <String>[];
    while (queue.isNotEmpty) {
      final name = queue.removeAt(0);
      final pubspec = pubspecs[name];
      if (pubspec == null) fail("$name is not in package_config.json");
      if (name != from && _isPlugin(pubspec)) found.add(via[name]!);
      for (final dep in _dependencies(pubspec)) {
        if (skip.contains(dep) || via.containsKey(dep)) continue;
        via[dep] = "${via[name]} -> $dep";
        queue.add(dep);
      }
    }
    return found;
  }

  // The viewer runs the core in a browser, so a plugin in it is one more
  // thing the web has to build; see "The core" in
  // packages/entoli_core/AGENTS.md.
  test("the core reaches no Flutter plugin", () {
    expect(pluginsFrom("entoli_core"), isEmpty);
  });

  // A front end names the core and the adapters it chose, and its plugins
  // arrive through those: take its adapters out of the graph and none is
  // left.
  for (final frontEnd in frontEnds) {
    test("$frontEnd reaches every plugin through an adapter it chose", () {
      final chosen = _dependencies(
        pubspecs[frontEnd]!,
      ).intersection(adapters.keys.toSet());
      expect(pluginsFrom(frontEnd, skip: chosen), isEmpty);
    });
  }

  // The root only starts the app, so the app package is all it depends on.
  test("the root reaches every plugin through the app package", () {
    expect(pluginsFrom("agent_chat", skip: {"entoli_app"}), isEmpty);
  });

  test("each adapter depends on the core and on no front end", () {
    expect(adapters, isNotEmpty);
    expect([
      for (final adapter in adapters.keys)
        if (_dependencies(pubspecs[adapter]!) case final deps)
          if (!deps.contains("entoli_core"))
            "$adapter does not depend on entoli_core"
          else
            for (final frontEnd in [...frontEnds, "agent_chat"])
              if (deps.contains(frontEnd)) "$adapter -> $frontEnd",
    ], isEmpty);
  });
}
