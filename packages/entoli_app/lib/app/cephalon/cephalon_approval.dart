import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_driver.dart";

/// The one action waiting on the user's answer, if any.
class CephalonApprovalGate {
  CephalonApprovalGate({required this.onAsked, required this.onAnswered});

  final void Function(CephalonRequest request) onAsked;
  final void Function() onAnswered;

  Completer<bool>? _pending;

  /// Asks the user, answering false the one that was waiting.
  Future<bool> ask(CephalonRequest request) {
    _pending?.complete(false);
    final asked = _pending = Completer<bool>();
    onAsked(request);
    return asked.future;
  }

  /// The user's answer to the action waiting, if any.
  void answer(bool allow) {
    final asked = _pending;
    _pending = null;
    asked?.complete(allow);
    onAnswered();
  }

  /// No longer waiting on the user: the action is answered no.
  void cancel() {
    final asked = _pending;
    _pending = null;
    asked?.complete(false);
  }
}
