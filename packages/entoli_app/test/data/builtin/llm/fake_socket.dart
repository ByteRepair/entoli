import "dart:async";
import "dart:convert";

import "package:web_socket_channel/web_socket_channel.dart";

/// The service's end of a live socket: [receive] is what it sends, and [sent]
/// what it was sent.
class FakeSocket implements WebSocketChannel {
  final sent = <Map<String, dynamic>>[];
  final _frames = StreamController<Object?>(sync: true);
  var closed = false;

  void receive(Map<String, dynamic> message) =>
      _frames.add(jsonEncode(message));

  /// The service ending the socket.
  Future<void> drop([String? reason]) {
    closeReason = reason;
    return _frames.close();
  }

  @override
  Future<void> ready = Future.value();

  @override
  Stream<Object?> get stream => _frames.stream;

  @override
  late final WebSocketSink sink = _FakeSink(this);

  @override
  String? closeReason;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this._socket);
  final FakeSocket _socket;

  @override
  void add(Object? data) =>
      _socket.sent.add(jsonDecode(data! as String) as Map<String, dynamic>);

  @override
  Future<void> close([int? closeCode, String? closeReason]) {
    _socket.closed = true;
    return _socket.drop(closeReason);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
