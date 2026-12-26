import "package:file/file.dart";
import "package:path/path.dart" as p;
import "package:sqlite3/sqlite3.dart" as sqlite;

import "../../model/log.dart" show logFailure;

/// The first of [candidates] (a table or column name) that [names] holds,
/// matched without regard to case — SQLite identifiers do not carry case.
String? pickSqlName(Set<String> names, List<String> candidates) {
  final lower = {for (final name in names) name.toLowerCase(): name};
  for (final candidate in candidates) {
    final found = lower[candidate.toLowerCase()];
    if (found != null) return found;
  }
  return null;
}

/// [column] quoted under [alias] for a SELECT, or NULL where the table has
/// no such column.
String sqlColumn(String? column, String alias) =>
    column == null ? "NULL AS $alias" : '"$column" AS $alias';

/// One `path` of [column]'s JSON, under [alias]: NULL where the column is not
/// there, or a row's value is not JSON.
String sqlJson(String? column, String path, String alias) => column == null
    ? "NULL AS $alias"
    : "CASE WHEN json_valid(\"$column\") THEN "
          "json_extract(\"$column\", '$path') END AS $alias";

/// The one place an import source opens a SQLite database, composed into every
/// source that reads one rather than inherited or copied. The user's file is
/// never opened in place and their directory never written: [open] copies the
/// database (and a `-wal` beside it, where present) into [tempDir] and opens
/// that copy, with `query_only` on so nothing is written through it.
class ReadOnlySqlite {
  ReadOnlySqlite(this.fs, this.tempDir);

  final FileSystem fs;
  final String tempDir;

  /// [path] open for reading, or null where it is not there or will not open;
  /// [issues] gets one line saying why. [name] is how that line names the
  /// file, for a source that keeps one file name in more than one folder.
  Future<ReadOnlySqliteHandle?> open(
    String path, {
    List<String>? issues,
    String? name,
  }) async {
    final source = fs.file(path);
    if (!source.existsSync()) return null;
    final label = name ?? p.basename(path);
    String? copy;
    try {
      final dir = fs.directory(tempDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      copy = p.join(
        tempDir,
        "${DateTime.now().microsecondsSinceEpoch}-${p.basename(path)}",
      );
      await source.copy(copy);
      // The -wal holds rows not yet checkpointed, and a hot -journal holds a
      // write that did not finish. The -shm is SQLite's own index of the -wal
      // and is rebuilt from it, so it is not copied — a stale one is worse
      // than none.
      for (final suffix in const ["-wal", "-journal"]) {
        final side = fs.file("$path$suffix");
        if (side.existsSync()) await side.copy("$copy$suffix");
      }
      // Read-write on our own copy, then query_only: SQLite refuses to read a
      // WAL database read-only without a -shm beside it, which is the state
      // every modern Codex and T3Code database is in once closed.
      final db = sqlite.sqlite3.open(copy);
      try {
        db.execute("PRAGMA query_only = ON");
      } catch (e) {
        // The copy is ours in tempDir; the pragma is belt to the read-only
        // queries the import makes.
        logFailure("import", "could not make a database copy read-only", e);
      }
      return ReadOnlySqliteHandle._(db, fs, copy, label, issues);
    } catch (e) {
      if (copy != null) _delete(fs, copy);
      issues?.add("could not open $label: ${_said(e)}");
      return null;
    }
  }

  static void _delete(FileSystem fs, String copy) {
    for (final suffix in const ["", "-wal", "-shm", "-journal"]) {
      try {
        final file = fs.file("$copy$suffix");
        if (file.existsSync()) file.deleteSync();
      } catch (e) {
        // The temp copy is best-effort; the user's own directory was never
        // touched.
        logFailure("import", "could not remove a database copy", e);
      }
    }
  }
}

/// A SQLite exception as one line: its message, without the statement or the
/// stack that follows it.
String _said(Object error) {
  final said = "$error";
  final newline = said.indexOf("\n");
  return (newline < 0 ? said : said.substring(0, newline)).trim();
}

/// One database opened from its copy; closed, the copy goes.
class ReadOnlySqliteHandle {
  ReadOnlySqliteHandle._(
    this._db,
    this._fs,
    this._copy,
    this._name,
    this._issues,
  );

  final sqlite.Database _db;
  final FileSystem _fs;
  final String _copy;

  /// The user's own file name, for an issue line — never the scratch copy's.
  final String _name;
  final List<String>? _issues;
  final _reported = <String>{};

  /// The names of the tables the database holds, or null where it cannot be
  /// read — already one issue line, so the caller stops rather than reporting
  /// a missing table on top.
  Set<String>? tables() =>
      _names("SELECT name FROM sqlite_master WHERE type = 'table'");

  /// The columns of [table], or null where it cannot be read.
  Set<String>? columnsOf(String table) =>
      _names('PRAGMA table_info("${table.replaceAll('"', '""')}")');

  Set<String>? _names(String sql) {
    try {
      return {
        for (final row in _db.select(sql))
          if (row["name"] is String) row["name"] as String,
      };
    } catch (e) {
      _failed(e);
      return null;
    }
  }

  /// [sql]'s rows, or empty where the query fails — an older schema, a table
  /// that is not there. The caller is expected to have checked [tables] or
  /// [columnsOf] where it matters.
  List<Map<String, Object?>> rows(String sql) {
    try {
      return [
        for (final row in _db.select(sql)) Map<String, Object?>.from(row),
      ];
    } catch (e) {
      _failed(e);
      return const [];
    }
  }

  /// Each distinct failure once: a query that fails and the ones after it are
  /// one line, where a different failure says something new.
  void _failed(Object error) {
    final said = _said(error);
    if (_reported.add(said)) _issues?.add("could not read $_name: $said");
  }

  void close() {
    try {
      _db.dispose();
    } catch (_) {
      // Already shut: nothing to do.
    }
    ReadOnlySqlite._delete(_fs, _copy);
  }
}
