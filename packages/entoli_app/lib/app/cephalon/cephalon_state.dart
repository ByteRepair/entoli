import "package:entoli_core/model/cephalon/cephalon_driver.dart"
    show CephalonRequest;

/// What Cephalon is doing, which the bar's status line says.
enum CephalonStatus {
  /// Not running. The state a controller is built in and returns to.
  off,

  /// Turning the window into the bar and opening the driver.
  starting,

  /// Looking at the desktop, with nothing asked of it.
  watching,

  /// Working on what the user asked.
  acting,

  /// An action waits on the user's answer.
  approving,

  /// It cannot go on; [CephalonViewState.error] says why.
  failed,
}

class CephalonViewState {
  const CephalonViewState({
    this.status = CephalonStatus.off,
    this.error,
    this.chatId,
    this.listening = false,
    this.listenError,
    this.request,
  });

  final CephalonStatus status;
  final String? error;

  /// The chat it writes into, null before the first words made one.
  final String? chatId;

  /// The microphone is open, so the bar takes no typing.
  final bool listening;

  /// Why Listen did not begin, or ended by itself, where it did.
  final String? listenError;

  /// What waits on the user while [status] is approving.
  final CephalonRequest? request;

  bool get isOn =>
      status != CephalonStatus.off && status != CephalonStatus.failed;

  /// The driver is open and the bar can take the user's words or microphone.
  bool get ready => isOn && status != CephalonStatus.starting;
}
