/// Instruction files the user linked from elsewhere on a desktop — a CLAUDE.md,
/// another repo's AGENTS.md — read after the global AGENTS.md in [files]' order;
/// only the files a project switched off are kept.
class LinkedInstructions {
  const LinkedInstructions({this.files = const [], this.off = const {}});

  final List<String> files;

  /// Project name to the paths it switched off, the global AGENTS.md included
  /// under its own path.
  final Map<String, List<String>> off;

  bool isOn(String? project, String path) =>
      project == null || !(off[project]?.contains(path) ?? false);

  List<String> filesFor(String? project, String global) => [
    for (final path in [global, ...files])
      if (isOn(project, path)) path,
  ];

  /// [files] replaced; a path no longer linked loses its switches except
  /// [keep]'s, so linking it again starts it on everywhere.
  LinkedInstructions withFiles(List<String> files, {required String keep}) {
    final linked = {...files, keep};
    return LinkedInstructions(
      files: files,
      off: {
        for (final e in off.entries)
          e.key: e.value.where(linked.contains).toList(),
      }..removeWhere((_, paths) => paths.isEmpty),
    );
  }

  LinkedInstructions withOff(String project, Iterable<String> paths) =>
      LinkedInstructions(
        files: files,
        off: {...off, project: paths.toList()}
          ..removeWhere((_, paths) => paths.isEmpty),
      );

  LinkedInstructions withoutProject(String project) => off.containsKey(project)
      ? LinkedInstructions(files: files, off: {...off}..remove(project))
      : this;

  factory LinkedInstructions.fromJson(Map<String, dynamic> json) =>
      LinkedInstructions(
        files: [
          for (final f in json["files"] as List<dynamic>? ?? const [])
            if (f is String) f,
        ],
        off: {
          for (final MapEntry(:key, :value)
              in (json["off"] as Map<String, dynamic>? ?? const {}).entries)
            if (value is List)
              key: [
                for (final p in value)
                  if (p is String) p,
              ],
        },
      );

  Map<String, dynamic> toJson() => {"files": files, "off": off};
}
