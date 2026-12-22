import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "share_target_page.dart";

/// Wraps the app so a share from another app can be offered a workspace.
/// Android's alone: elsewhere `FileHandoff.takeShare` answers with nothing.
///
/// Both routes in are needed: the read at startup catches the share that
/// launched the app, [FileHandoff.shareArrived] the one that arrives while it
/// is already up, whose `main` may not run again.
class IncomingShares extends ConsumerStatefulWidget {
  const IncomingShares({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IncomingShares> createState() => _IncomingSharesState();
}

class _IncomingSharesState extends ConsumerState<IncomingShares> {
  StreamSubscription<void>? _arrivals;

  /// One page at a time: a second share while the first is being placed would
  /// stack two identical pages.
  var _asking = false;

  @override
  void initState() {
    super.initState();
    _arrivals = ref
        .read(fileHandoffProvider)
        .shareArrived
        .listen((_) => _claim());
    WidgetsBinding.instance.addPostFrameCallback((_) => _claim());
  }

  @override
  void dispose() {
    _arrivals?.cancel();
    super.dispose();
  }

  Future<void> _claim() async {
    if (_asking) return;
    _asking = true;
    try {
      while (mounted) {
        final files = await ref.read(fileHandoffProvider).takeShare();
        if (files.isEmpty || !mounted) return;
        await openShareTarget(context, files);
      }
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
