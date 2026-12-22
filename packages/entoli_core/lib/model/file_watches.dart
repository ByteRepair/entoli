import "dart:async";

import "trigger.dart" show FileEvent;

/// The platform's directory watcher: watches are per root rather than per path,
/// so a fan of triggers over a workspace shares one subscription.
abstract interface class FileWatches {
  /// Events under [root], recursively, as a stream that never completes; a root
  /// that does not exist is silent, not an error.
  Stream<FileWatchEvent> watch(String root);
}

/// One change the file system pushed, translated to [FileEvent] at the edge so
/// nothing inside matches by string name.
class FileWatchEvent {
  const FileWatchEvent({required this.path, required this.kind});

  final String path;

  /// The change, matching a trigger's own [FileSource.events].
  final FileEvent kind;
}
