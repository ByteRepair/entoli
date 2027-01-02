import "dart:io";

import "package:entoli_app/core/platform/mcp_redirect_server.dart";
import "package:flutter_test/flutter_test.dart";

import "../../harness.dart" show waitFor;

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
          await const LoopbackMcpRedirectCatcher(watch: true).open()
              as LoopbackMcpRedirect;
      addTearDown(redirect.close);
      final back = redirect.uri.replace(query: "code=c&state=s");
      // What iOS leaves after suspending the app: nothing accepts on the port.
      await redirect.dropListener();

      await waitFor(() async {
        try {
          return await get(back) == 200;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return false;
        }
      }, what: "the redirect listener binding again");
      expect(await redirect.callback, back);
    },
  );
}
