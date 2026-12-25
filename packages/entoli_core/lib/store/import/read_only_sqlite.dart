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
/// database (and a `-wal` beside it, where present) into [tempDir] and opens
/// that copy, with `query_only` on so nothing is written through it.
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
      // The -wal holds rows not yet checkpointed. The -shm is SQLite's own
      // index of it and is rebuilt from the -wal, so it is not copied — a
      // stale one is worse than none.
      final wal = fs.file("$path-wal");
      if (wal.existsSync()) await wal.copy("$copy-wal");
      // Read-write on our own copy, then query_only: SQLite refuses to read a
      // WAL database read-only without a -shm beside it, which is the state
      // every modern Codex and T3Code database is in once closed.
      final db = sqlite.sqlite3.open(copy);
      try {
        db.execute("PRAGMA query_only = ON");
      } catch (_) {
        // A read-only connection refuses no read; the pragma is belt to that.
      }
      return ReadOnlySqliteHandle._(db, fs, copy, p.basename(path), issues);
    } catch (e) {
      if (copy != null) _delete(fs, copy);
      issues?.add("could not open ${p.basename(path)}: ${_said(e)}");
      return null;
    }
  }

  static void _delete(FileSystem fs, String copy) {
    for (final suffix in const ["", "-wal", "-shm", "-journal"]) {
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

/// A SQLite exception as one line: its message, without the statement or the
/// stack that follows it.
String sqliteSaid(Object error) => _said(error);

String _said(Object error) => "$error".split("\n").first.trim();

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
  bool _reported = false;

  /// The names of the tables the database holds, or null where it cannot be
  /// read — already one issue line, so the caller stops rather than reporting
  /// a missing table on top.
  Set<String>? tables() {
    try {
      return {
        for (final row in _db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          if (row["name"] is String) row["name"] as String,
      };
    } catch (e) {
      _failed(e);
      return null;
    }
  }

  /// The columns of [table], or null where it cannot be read.
  Set<String>? columnsOf(String table) {
    try {
      return {
        for (final row in _db.select("PRAGMA table_info($table)"))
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

  /// One failure per database, however many queries follow it: the first line
  /// says the file cannot be read and the rest would only repeat it.
  void _failed(Object error) {
    if (_reported) return;
    _reported = true;
    _issues?.add("could not read $_name: ${sqliteSaid(error)}");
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
