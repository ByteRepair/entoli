import "dart:async";
import "dart:convert";
import "dart:io" as io;
import "dart:typed_data";

import "package:clock/clock.dart";
import "package:file/file.dart";
import "package:file/local.dart";

/// The real disk, counting what is asked of it and not yet answered, so a test
/// waits for the app's reads and writes rather than for a time they usually
/// take.
///
/// `ENTOLI_SLOW_DISK=20` holds every answer back that many milliseconds: a test
/// that guesses how long the disk takes then fails every time, not on a loaded
/// machine alone.
class TrackedDisk extends ForwardingFileSystem {
  TrackedDisk() : super(const LocalFileSystem()) {
    _disks.add(this);
  }

  static final _disks = <TrackedDisk>{};

  /// Thrown by the next write to a path holding this text, once: a test's
  /// disk refusing so a save that could not land is seen to say so.
  static String? refuseWriteTo;

  static Object refuseWriteWith = StateError("the disk is full");

  static Object? _refusedWrite(String path) {
    final match = refuseWriteTo;
    if (match == null || !path.contains(match)) return null;
    refuseWriteTo = null;
    return refuseWriteWith;
  }

  static bool get busy => _disks.any((disk) => disk._pending > 0);

  static final _delay = switch (int.tryParse(
    io.Platform.environment["ENTOLI_SLOW_DISK"] ?? "",
  )) {
    final ms? => Duration(milliseconds: ms),
    null => null,
  };

  /// Completes once everything asked on the real clock is answered and what
  /// read it asked for no more: a turn of the event loop in which nothing was
  /// asked or answered. One that ends with an answer is not enough, since the
  /// engine runs timers due together before what either woke.
  static Future<void> atRest() async {
    int seen;
    do {
      seen = _changes;
      await Future<void>.delayed(Duration.zero);
    } while (seen != _changes || _disks.any((disk) => disk._owed > 0));
  }

  static var _changes = 0;

  var _pending = 0;

  /// Those of [_pending] asked on the real clock: a widget test's clock stops
  /// with its body, so what it asked then is never read.
  var _owed = 0;

  /// The test that made it is over: wait out what it left running, so none of
  /// it lands in the next test or finds its directory gone.
  Future<void> retire() async {
    await atRest();
    _disks.remove(this);
  }

  Future<T> _track<T>(Future<T> answer) async {
    final done = _ask();
    try {
      return await answer;
    } finally {
      await _held();
      done();
    }
  }

  Stream<T> _trackAll<T>(Stream<T> answers) async* {
    final done = _ask();
    try {
      await _held();
      yield* answers;
    } finally {
      done();
    }
  }

  /// Count one more asked; the result counts it answered.
  void Function() _ask() {
    final owed = identical(clock, const Clock()) ? 1 : 0;
    _changes++;
    _pending++;
    _owed += owed;
    return () {
      _changes++;
      _pending--;
      _owed -= owed;
    };
  }

  /// On the real clock: a widget test's own stands still between pumps.
  Future<void> _held() async {
    if (_delay case final delay?) {
      await Zone.root.run(() => Future<void>.delayed(delay));
    }
  }

  @override
  File file(dynamic path) => _TrackedFile(this, delegate.file(path));

  @override
  Directory directory(dynamic path) =>
      _TrackedDirectory(this, delegate.directory(path));

  @override
  Link link(dynamic path) => _TrackedLink(this, delegate.link(path));

  @override
  Future<io.FileStat> stat(String path) => _track(super.stat(path));

  @override
  Future<io.FileSystemEntityType> type(
    String path, {
    bool followLinks = true,
  }) => _track(super.type(path, followLinks: followLinks));
}

abstract class _TrackedEntity<
  T extends FileSystemEntity,
  D extends io.FileSystemEntity
>
    extends ForwardingFileSystemEntity<T, D> {
  _TrackedEntity(this.fileSystem, this.delegate);

  @override
  final TrackedDisk fileSystem;

  @override
  final D delegate;

  @override
  File wrapFile(io.File delegate) => _TrackedFile(fileSystem, delegate);

  @override
  Directory wrapDirectory(io.Directory delegate) =>
      _TrackedDirectory(fileSystem, delegate);

  @override
  Link wrapLink(io.Link delegate) => _TrackedLink(fileSystem, delegate);

  @override
  Future<bool> exists() => fileSystem._track(super.exists());

  @override
  Future<io.FileStat> stat() => fileSystem._track(super.stat());

  @override
  Future<T> rename(String newPath) => fileSystem._track(super.rename(newPath));

  @override
  Future<T> delete({bool recursive = false}) =>
      fileSystem._track(super.delete(recursive: recursive));

  @override
  Future<String> resolveSymbolicLinks() =>
      fileSystem._track(super.resolveSymbolicLinks());
}

class _TrackedFile extends _TrackedEntity<File, io.File> with ForwardingFile {
  _TrackedFile(super.fileSystem, super.delegate);

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      fileSystem._track(
        super.create(recursive: recursive, exclusive: exclusive),
      );

  @override
  Future<File> copy(String newPath) => fileSystem._track(super.copy(newPath));

  @override
  Future<int> length() => fileSystem._track(super.length());

  @override
  Future<DateTime> lastModified() => fileSystem._track(super.lastModified());

  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      fileSystem._trackAll(super.openRead(start, end));

  @override
  Future<Uint8List> readAsBytes() => fileSystem._track(super.readAsBytes());

  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      fileSystem._track(super.readAsString(encoding: encoding));

  @override
  Future<List<String>> readAsLines({Encoding encoding = utf8}) =>
      fileSystem._track(super.readAsLines(encoding: encoding));

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => fileSystem._track(_writeAsBytes(bytes, mode: mode, flush: flush));

  Future<File> _writeAsBytes(
    List<int> bytes, {
    required FileMode mode,
    required bool flush,
  }) async {
    if (TrackedDisk._refusedWrite(path) case final error?) throw error;
    await super.writeAsBytes(bytes, mode: mode, flush: flush);
    return this;
  }

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => fileSystem._track(
    _writeAsString(contents, mode: mode, encoding: encoding, flush: flush),
  );

  Future<File> _writeAsString(
    String contents, {
    required FileMode mode,
    required Encoding encoding,
    required bool flush,
  }) async {
    if (TrackedDisk._refusedWrite(path) case final error?) throw error;
    await super.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
    return this;
  }
}

class _TrackedDirectory extends _TrackedEntity<Directory, io.Directory>
    with ForwardingDirectory<Directory> {
  _TrackedDirectory(super.fileSystem, super.delegate);

  @override
  Future<Directory> create({bool recursive = false}) =>
      fileSystem._track(super.create(recursive: recursive));

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => fileSystem._trackAll(
    super.list(recursive: recursive, followLinks: followLinks),
  );

  @override
  Directory childDirectory(String basename) =>
      fileSystem.directory(fileSystem.path.join(path, basename));

  @override
  File childFile(String basename) =>
      fileSystem.file(fileSystem.path.join(path, basename));

  @override
  Link childLink(String basename) =>
      fileSystem.link(fileSystem.path.join(path, basename));
}

class _TrackedLink extends _TrackedEntity<Link, io.Link> with ForwardingLink {
  _TrackedLink(super.fileSystem, super.delegate);
}
