import "dart:async";
import "dart:io";

/// Whether anything accepts a connection on [port] of this machine. iOS takes
/// a suspended app's listening socket without the server's stream ever
/// closing (dart-lang/sdk#63168), so asking is the only way a listener can
/// tell it is gone.
///
/// A port nothing listens on refuses at once; a connect that is merely slow
/// (a busy isolate) counts as answering, so a live listener is never torn
/// down for it.
Future<bool> loopbackAnswers(int port) async {
  ConnectionTask<Socket>? task;
  try {
    task = await Socket.startConnect(InternetAddress.loopbackIPv4, port);
    final socket = await task.socket.timeout(const Duration(milliseconds: 500));
    socket.destroy();
    return true;
  } on TimeoutException {
    task?.cancel();
    return true;
  } on SocketException {
    return false;
  }
}
