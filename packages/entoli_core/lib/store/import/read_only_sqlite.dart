import "package:file/file.dart";
import "package:path/path.dart" as p;
import "package:sqlite3/sqlite3.dart" as sqlite;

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

/// The one place an import source opens a SQLite database, composed into every
/// source that reads one rather than inherited or copied. The user's file is
/// never opened in place and their directory never written: [open] copies the
/// database (with a `-wal` and `-shm` beside it, where present) into [tempDir]
/// and opens that copy read-only.
class ReadOnlySqlite {
  ReadOnlySqlite(this.fs, this.tempDir);

  final FileSystem fs;
  final String tempDir;

  /// [path] open for reading, or null where it is not there or will not open;
  /// [issues] gets one line saying why.
  Future<ReadOnlySqliteHandle?> open(
    String path, {
    List<String>? issues,
  }) async {
    final source = fs.file(path);
    if (!source.existsSync()) return null;
    String? copy;
    try {
      final dir = fs.directory(tempDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      copy = p.join(
        tempDir,
        "${DateTime.now().microsecondsSinceEpoch}-${p.basename(path)}",
      );
      await source.copy(copy);
      for (final suffix in const ["-wal", "-shm"]) {
        final side = fs.file("$path$suffix");
        if (side.existsSync()) await side.copy("$copy$suffix");
      }
      final db = sqlite.sqlite3.open(copy, mode: sqlite.OpenMode.readOnly);
      try {
        db.execute("PRAGMA query_only = ON");
      } catch (_) {
        // A read-only connection refuses no read; the pragma is belt to that.
      }
      return ReadOnlySqliteHandle._(db, fs, copy, p.basename(path), issues);
    } catch (e) {
      if (copy != null) _delete(fs, copy);
      issues?.add("could not open ${p.basename(path)}: $e");
      return null;
    }
  }

  static void _delete(FileSystem fs, String copy) {
    for (final suffix in const ["", "-wal", "-shm"]) {
      try {
        final file = fs.file("$copy$suffix");
        if (file.existsSync()) file.deleteSync();
      } catch (_) {
        // The temp copy is best-effort; the user's own directory was never
        // touched.
      }
    }
  }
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

  /// The names of the tables the database holds.
  Set<String> tables() {
    try {
      return {
        for (final row in _db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          if (row["name"] is String) row["name"] as String,
      };
    } catch (e) {
      _failed(e);
      return const {};
    }
  }

  /// The columns of [table], empty where it is not there or cannot be read.
  Set<String> columnsOf(String table) {
    try {
      return {
        for (final row in _db.select("PRAGMA table_info($table)"))
          if (row["name"] is String) row["name"] as String,
      };
    } catch (e) {
      _failed(e);
      return const {};
    }
  }

  /// [sql]'s rows, or empty where the query fails — an older schema, a table
  /// that is not there. The caller is expected to have checked [tables] or
  /// [columnsOf] where it matters.
  List<Map<String, Object?>> rows(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    try {
      return [
        for (final row in _db.select(sql, parameters))
          Map<String, Object?>.from(row),
      ];
    } catch (e) {
      _failed(e);
      return const [];
    }
  }

  void _failed(Object error) => _issues?.add("could not read $_name: $error");

  void close() {
    try {
      _db.dispose();
    } catch (_) {
      // Already shut: nothing to do.
    }
    ReadOnlySqlite._delete(_fs, _copy);
  }
}
