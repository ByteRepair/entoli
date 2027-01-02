import "dart:async";
import "dart:convert";
import "dart:io";

import "package:entoli_core/model/sync/lan_signaling.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/signaling_routes.dart";
import "package:flutter/foundation.dart" show visibleForTesting;

import "loopback_probe.dart";

/// The rendezvous two devices on one network meet at before WebRTC can take
/// over. Binds all interfaces on the well-known port; that and a one-time code
/// travel to the other device in the QR, never through any registry. What each
/// route decides (`/entoli/health`, `probe`, `offer`, `answer`) is
/// [SignalingRoutes]; all this adds is the socket.
class SignalingServer implements LanSignaling {
  SignalingServer();

  final _routes = SignalingRoutes();
  HttpServer? _server;
  RawDatagramSocket? _udp;

  @override
  Stream<IncomingOffer> get offers => _routes.offers;

  @override
  void arm(String code) => _routes.arm(code);

  @override
  void disarm() => _routes.disarm();

  @override
  void allowReconnect(String token) => _routes.allowReconnect(token);

  @override
  void refuseReconnect(String token) => _routes.refuseReconnect(token);

  @override
  void postAnswer(String id, String sdp) => _routes.postAnswer(id, sdp);

  /// Kept apart from [_server]: a closed server no longer says its port.
  int? _port;

  @override
  int? get port => _port;

  /// The start under way, which a second caller waits on rather than racing
  /// it to a second listener.
  Future<int>? _starting;

  @override
  Future<int> start() =>
      _starting ??= _start().whenComplete(() => _starting = null);

  /// Binds again where nothing answers on the port: a phone's system closes a
  /// suspended app's listener without telling it (see [loopbackAnswers]).
  Future<int> _start() async {
    if ((_server, _port) case (final server?, final port?)) {
      if (await loopbackAnswers(port)) {
        if (_udp == null) await _listenForDiscovery(port);
        return port;
      }
      logFailure("sync", "lan listener stopped answering on $port");
      _server = _port = null;
      try {
        await server.close(force: true);
      } catch (e) {
        logFailure("sync", "could not close the dead lan listener", e);
      }
    }
    return _bind();
  }

  Future<int> _bind() async {
    // The usual port, so a peer holding an address from before this device
    // restarted can still guess where it went. Ephemeral where that is taken,
    // which means another Entoli is already running here: that one is then
    // the reachable one, and this one can still dial out.
    HttpServer? server;
    try {
      server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        preferredSignalingPort,
      );
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    _port = server.port;
    // A listener closed under the app is gone, so the next start binds again.
    // iOS taking a suspended app's socket never gets here: [_start]'s probe
    // is what notices that.
    server.listen(
      _handle,
      onError: (Object error) => logFailure("sync", "lan listener", error),
      onDone: () {
        if (identical(_server, server)) _server = _port = null;
      },
    );
    await _listenForDiscovery(server.port);
    return server.port;
  }

  /// The one UDP socket, on the usual port: it answers other devices' probes
  /// and is what [discover] broadcasts from, so its replies come back to the
  /// port a firewall rule opens. Only a probe for a token this server holds
  /// gets a reply, so the port is no use for reflecting traffic at anyone.
  Future<void> _listenForDiscovery(int httpPort) async {
    _udp?.close();
    _udp = null;
    try {
      final udp = _udp =
          await RawDatagramSocket.bind(
              InternetAddress.anyIPv4,
              preferredSignalingPort,
            )
            ..broadcastEnabled = true;
      udp.listen(
        onError: (Object error) {
          logFailure("sync", "lan discovery", error);
          if (identical(_udp, udp)) _udp = null;
          udp.close();
        },
        onDone: () {
          if (identical(_udp, udp)) _udp = null;
        },
        (event) {
          final datagram = event == RawSocketEvent.read ? udp.receive() : null;
          if (datagram == null) return;
          try {
            final message =
                jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
            final answer = _routes.answerProbe(message);
            if (answer != null) {
              udp.send(
                utf8.encode(jsonEncode({...answer, "port": httpPort})),
                datagram.address,
                datagram.port,
              );
            } else {
              for (final heard in [..._discoveries]) {
                heard(datagram.address.address, message);
              }
            }
          } catch (_) {
            // Anything else on the LAN may send to this port; traffic, not a
            // failure.
          }
        },
      );
    } catch (error) {
      logFailure(
        "sync",
        "no LAN discovery on udp $preferredSignalingPort",
        error,
      );
    }
  }

  /// The [discover]s waiting on replies, each handed every datagram that is
  /// not a probe.
  final _discoveries = <void Function(String from, Map<String, dynamic>)>{};

  @override
  Future<List<String>> discover(String token) async {
    await start();
    final udp = _udp;
    if (udp == null) return const [];
    final own = await addresses();
    final (:probe, :isAnswer) = SignalingRoutes.probeFor(token);
    final found = <String>{};
    void heard(String from, Map<String, dynamic> reply) {
      if (!own.contains(from) && isAnswer(reply) && reply["port"] is int) {
        found.add("$from:${reply["port"]}");
      }
    }

    _discoveries.add(heard);
    try {
      final payload = utf8.encode(jsonEncode(probe));
      for (final to in lanBroadcasts(own)) {
        try {
          udp.send(payload, InternetAddress(to), preferredSignalingPort);
        } catch (error) {
          logFailure("sync", "could not broadcast to $to", error);
        }
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    } finally {
      _discoveries.remove(heard);
    }
    return found.toList();
  }

  @override
  Future<List<String>> addresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return [
      for (final interface in interfaces)
        for (final address in interface.addresses) address.address,
    ];
  }

  @override
  Future<void> close() async {
    await _server?.close(force: true);
    _server = _port = null;
    _udp?.close();
    _udp = null;
    await _routes.close();
  }

  /// What iOS does to a suspended app: the listener gone, the server not told.
  @visibleForTesting
  Future<void> dropListener() async {
    final (server, port) = (_server, _port);
    await server?.close(force: true);
    // A real close reports done; iOS does not, so undo what that cleared.
    await Future<void>.delayed(Duration.zero);
    _server = server;
    _port = port;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final reply = await _routes.handle(
        SignalingRequest(
          request.method,
          request.uri.path,
          body: SignalingRoutes.carriesBody(request.method, request.uri.path)
              ? await utf8.decodeStream(request)
              : "",
        ),
      );
      response.statusCode = reply.status;
      if (reply.body.isNotEmpty) response.write(reply.body);
    } catch (_) {
      // Throws in its own right once the headers have gone out.
      try {
        response.statusCode = HttpStatus.internalServerError;
      } catch (_) {}
    }
    try {
      await response.close();
    } catch (_) {}
  }
}
