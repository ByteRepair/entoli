import "package:file/file.dart";
import "package:path/path.dart" as p;

/// Windows' `ERROR_PATH_NOT_FOUND`: a parent directory that is not there,
/// which dart:io also raises as `PathNotFoundException`. Errno 3 elsewhere is
/// `ESRCH`, never a file's.
const _windowsPathNotFound = 3;

extension FileErrors on FileSystemException {
  /// Nothing was at the path; memory raises the plain exception where the disk
  /// raises `PathNotFoundException`.
  bool get isNotFound {
    final code = osError?.errorCode;
    return code == ErrorCodes.ENOENT ||
        (code == _windowsPathNotFound && p.style == p.Style.windows);
  }
}
