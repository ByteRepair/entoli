import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_prompts.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/agent/projection.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/server_prompts.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:flutter_test/flutter_test.dart";

import "../../../fakes.dart";
import "../../../harness.dart";
import "fake_mcp_server.dart";

final _github = RemoteMcpServer(
  id: "id-1",
  name: "github",
  url: Uri.parse("https://mcp.example/mcp"),
);

class _Transports implements McpTransports {
  _Transports(this.server);

  final FakeMcpServer server;

  @override
  bool get runsLocal => false;

  @override
  McpTransport transportTo(McpServerConfig config) =>
      HttpMcpTransport(_github.url, client: server.client);
}

McpPromptInfo _prompt(List<String> arguments) => McpPromptInfo.fromJson({
  "name": "review",
  "arguments": [
    for (final name in arguments) {"name": name},
  ],
});

void main() {
  group("what follows /server:prompt", () {
    test("binds a word to each argument, the last taking the rest", () {
      expect(
        mcpPromptArguments(_prompt(["repo", "focus"]), "entoli the sync code"),
        {"repo": "entoli", "focus": "the sync code"},
      );
    });

    test("leaves an argument not typed unsent", () {
      expect(mcpPromptArguments(_prompt(["repo", "focus"]), " entoli "), {
        "repo": "entoli",
      });
      expect(mcpPromptArguments(_prompt([]), "anything"), isEmpty);
    });
  });

  group("a /server:prompt sent", () {
    late FakeMcpServer fake;
    late McpServerPrompts prompts;

    setUp(() async {
      final config = tempConfig();
      final settings = SettingsRepo(AppData(config));
      await settings.write(SettingKeys.mcpServers, [
        _github,
      ], SettingAddress.app(SettingsOrigin.here));
      fake = FakeMcpServer()
        ..on(
          "prompts/list",
          (_) => {
            "prompts": [
              {
                "name": "review",
                "arguments": [
                  {"name": "repo"},
                ],
              },
            ],
          },
        )
        ..on(
          "prompts/get",
          (params) => {
            "messages": [
              {
                "role": "user",
                "content": {
                  "type": "text",
                  "text": "Review ${(params["arguments"] as Map)["repo"]}.",
                },
              },
            ],
          },
        );
      prompts = McpServerPrompts(
        McpServers(
          config: config,
          settings: settings,
          transports: _Transports(fake),
          client: const McpClientInfo(name: "Entoli", version: "1"),
          launcher: FakeLinkLauncher(),
        ),
      );
    });

    test(
      "is fetched with its arguments, and kept as the server gave it",
      () async {
        final part = await prompts.sentBy("/github:review entoli");
        expect(
          part,
          const McpPromptPart(
            server: "github",
            prompt: "review",
            text: "Review entoli.",
          ),
        );
        expect(fake.paramsOf("prompts/get").single["arguments"], {
          "repo": "entoli",
        });
      },
    );

    test("naming no server here is the user's own words", () async {
      expect(await prompts.sentBy("/gitlab:review x"), isNull);
      expect(await prompts.sentBy("/usr/bin:thing"), isNull);
      expect(await prompts.sentBy("review /github:review"), isNull);
      expect(fake.requests, isEmpty);
    });

    test("one the server does not offer is said, not sent", () async {
      await expectLater(
        prompts.sentBy("/github:triage"),
        throwsA(isA<UnsentPrompt>()),
      );
    });
  });

  test("the model reads the prompt in place of what the user typed", () async {
    final projected = await projectionOf([
      Message(
        id: "m1",
        role: MessageRole.user,
        createdAt: DateTime(2026),
        parts: const [
          MessagePart.text(text: "/github:review entoli"),
          MessagePart.mcpPrompt(
            server: "github",
            prompt: "review",
            text: "Review entoli.",
          ),
        ],
      ),
    ], load: (_) async => null);
    expect(projected.single.text, contains("Review entoli."));
    expect(projected.single.text, isNot(contains("/github:review")));
  });
}
