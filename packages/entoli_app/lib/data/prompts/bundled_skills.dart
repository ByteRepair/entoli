// The bundled skills, written from embedded code to a real directory: a
// skill's scripts have to be somewhere a command can reach, and an asset key
// is not. The embedded data is the source of truth. Each project that ships
// bundled skills has its own `skills-bundled/` beside its `skills/`.
import "dart:convert";
import "dart:io";

import "package:path/path.dart" as p;
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/read_only_dirs.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/bundled_skill_data.dart";

/// Writes every bundled skill file from [bundledSkillFiles] into the project
/// directories it belongs to, keeping the tree, self-healing: a file that
/// differs from the embedded copy is re-written and one not in the embedded
/// list is deleted, so nothing an LLM left behind survives. The prompt
/// library reads the embedded const rather than this disk write, so a
/// self-heal failure leaves it correct.
///
/// Each project's root is written through its [ReadOnlyDir] in [dirs], whose
/// directories are read-only between writes.
Future<void> installBundledSkills(AppConfig config, ReadOnlyDirs dirs) async {
  final projects = bundledSkillFiles.map((f) => f.project).toSet();
  for (final project in projects) {
    await dirs
        .skills(config.bundledSkillsDir(project: project))
        .write(() => _installFor(config, project));
  }
}

Future<void> _installFor(AppConfig config, String project) async {
  final root = Directory(config.bundledSkillsDir(project: project));

  final known = <String>{};
  for (final file in bundledSkillFiles) {
    if (file.project != project) continue;
    final dest = p.join(
      config.bundledSkillsDir(project: project),
      file.name,
      file.relativePath,
    );
    known.add(dest);
    try {
      final target = File(dest);
      if (target.existsSync()) {
        final onDisk = await target.readAsBytes();
        final diskHash = sha256.convert(onDisk).toString();
        if (diskHash == file.sha256) continue;
      }
      await target.create(recursive: true);
      await target.writeAsBytes(Uint8List.fromList(file.bytes));
    } catch (e) {
      logFailure(
        "skills",
        "could not write ${file.name}/${file.relativePath}",
        e,
      );
    }
  }

  if (root.existsSync()) {
    await _deleteStrays(root, known);
  }
}

Future<void> _deleteStrays(Directory dir, Set<String> known) async {
  final entities = await dir.list().toList();
  for (final entity in entities) {
    if (entity is File) {
      if (!known.contains(entity.path)) {
        try {
          await entity.delete();
        } catch (e) {
          logFailure("skills", "could not delete stray ${entity.path}", e);
        }
      }
    } else if (entity is Directory) {
      await _deleteStrays(entity, known);
      try {
        final remaining = await entity.list().toList();
        if (remaining.isEmpty) await entity.delete();
      } catch (_) {}
    }
  }
}

/// One licence entry per bundled skill that carries its own `LICENSE.txt`,
/// read from the embedded data rather than the asset bundle: the notice has
/// to travel with the skill wherever it is redistributed.
void registerBundledSkillLicences() {
  final groups = <String, String>{};
  for (final file in bundledSkillFiles) {
    if (file.relativePath != "LICENSE.txt") continue;
    groups[file.name] = utf8.decode(file.bytes);
  }
  final names = groups.keys.toList()..sort();
  LicenseRegistry.addLicense(() async* {
    for (final name in names) {
      yield LicenseEntryWithLineBreaks([name], groups[name]!);
    }
  });
}
