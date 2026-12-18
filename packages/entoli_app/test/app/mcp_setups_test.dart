import "package:entoli_app/app/settings/mcp_servers.dart";
import "package:entoli_app/app/settings/scope.dart";
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_app/providers.dart" show mcpServersProvider;
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/mcp_server_editor.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

final _server = RemoteMcpServer(
  id: "r1",
  name: "github",
  url: Uri.parse("https://mcp.example/mcp"),
  headers: const ["Authorization", "X-Org"],
);

final _setup = McpSetup(
  server: "r1",
  name: "github",
  fields: const ["Authorization", "X-Org"],
  url: _server.url,
);

void main() {
  late TestApp app;
  late McpSetups setups;

  setUp(() async {
    app = TestApp.create();
    await app.container
        .read(mcpServerListsProvider)
        .save(const AppAddress(), _server);
    setups = app.container.read(mcpSetupsProvider);
  });

  tearDown(() => app.dispose());

  test("what the card takes is kept as the server's secrets, and only "
      "under the names it has", () async {
    final signIn = await setups.keep(
      "c1",
      "r1",
      values: {"Authorization": "Bearer x", "Other": "y"},
    );

    // A header still unset: the server is not asked whether it signs in.
    expect(signIn, isFalse);
    expect(
      app.secrets.mcpSecret(_server.secretKeyOf("Authorization")),
      "Bearer x",
    );
    expect(app.secrets.mcpSecretsUnder(_server.secretPrefix).keys, [
      _server.secretKeyOf("Authorization"),
    ]);
    final state = await setups.stateOf("c1", _setup) as McpSetupHere;
    expect(state.unset, ["X-Org"]);
    expect(state.signIn, isFalse);
  });

  test(
    "a card for a server removed since is gone, and keeps nothing",
    () async {
      await app.container
          .read(mcpServerListsProvider)
          .remove(const AppAddress(), _server);

      expect(await setups.stateOf("c1", _setup), isA<McpSetupGone>());
      expect(await setups.keep("c1", "r1", values: {"X-Org": "o"}), isNull);
      expect(app.secrets.mcpSecretsUnder(_server.secretPrefix), isEmpty);
    },
  );

  test("an app server's name is taken for the agent even where the chat's "
      "project hides it", () async {
    final lists = app.container.read(mcpServerListsProvider);
    await lists.save(
      const ProjectAddress(null),
      RemoteMcpServer(
        id: "p1",
        name: "github",
        url: Uri.parse("https://other.example/mcp"),
      ),
    );
    final editor = AgentMcpEditor(
      () => lists,
      app.container.read(mcpServersProvider),
    );

    expect(editor.nameFree("github", McpLevel.app, null), isFalse);
    expect(editor.nameFree("gitlab", McpLevel.app, null), isTrue);
    expect(lists.own(const AppAddress()).map((s) => s.id), ["r1"]);
  });
}
