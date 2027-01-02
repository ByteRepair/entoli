import "dart:io";

/// Whether anything accepts a connection on [port] of this machine. iOS takes
/// a suspended app's listening socket without the server's stream ever
/// closing (dart-lang/sdk#63168), so asking is the only way a listener can
/// tell it is gone.
Future<bool> loopbackAnswers(int port) async {
  try {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(milliseconds: 500),
    );
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  }
}
