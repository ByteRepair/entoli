import "dart:io";

import "package:entoli_app/core/platform/signaling_server.dart";
import "package:entoli_core/model/sync/signaling_routes.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  Future<int> health(int port) async {
    final client = HttpClient();
    try {
      final request = await client.get(
        "127.0.0.1",
        port,
        SignalingRoutes.healthPath,
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  test("a started server answers, and starting again keeps its port", () async {
    final server = SignalingServer(preferredPort: 0);
    addTearDown(server.close);
    final port = await server.start();
    expect(await health(port), 200);
    expect(await server.start(), port);
  });

  test("a close during a start leaves nothing listening", () async {
    final server = SignalingServer(preferredPort: 0);
    final port = await server.start();
    final starting = server.start();
    await server.close();
    await starting;
    await expectLater(health(port), throwsA(isA<SocketException>()));
  });

  test("a listener that stopped answering is bound again", () async {
    final server = SignalingServer(preferredPort: 0);
    addTearDown(server.close);
    final port = await server.start();
    // What iOS leaves after suspending the app: nothing accepts on the port.
    await server.dropListener();
    await expectLater(health(port), throwsA(isA<SocketException>()));

    final again = await server.start();
    expect(server.port, again);
    expect(await health(again), 200);
  });
}
