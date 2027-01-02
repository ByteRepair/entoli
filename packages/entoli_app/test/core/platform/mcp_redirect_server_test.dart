import "dart:io";

import "package:entoli_app/core/platform/mcp_redirect_server.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  Future<int> get(Uri url) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(url)).close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  test("the browser's redirect completes the callback", () async {
    final redirect = await const LoopbackMcpRedirectCatcher().open();
    addTearDown(redirect.close);
    final back = redirect.uri.replace(query: "code=c&state=s");

    expect(await get(back), 200);
    expect(await redirect.callback, back);
  });

  test(
    "a listener that stopped answering is bound again on its port",
    () async {
      final redirect =
          await const LoopbackMcpRedirectCatcher().open()
              as LoopbackMcpRedirect;
      addTearDown(redirect.close);
      final back = redirect.uri.replace(query: "code=c&state=s");
      // What iOS leaves after suspending the app: nothing accepts on the port.
      await redirect.dropListener();
      await expectLater(get(back), throwsA(isA<SocketException>()));

      final deadline = DateTime.now().add(const Duration(seconds: 5));
      int? status;
      while (status == null && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        try {
          status = await get(back);
        } on SocketException {
          // Not bound again yet.
        }
      }
      expect(status, 200);
      expect(await redirect.callback, back);
    },
  );
}
