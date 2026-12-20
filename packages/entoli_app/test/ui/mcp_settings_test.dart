import "dart:convert";
import "dart:io";

import "package:entoli_app/app/prompts/agent_files.dart";
import "package:entoli_app/app/settings/mcp_servers.dart";
import "package:entoli_app/app/settings/scope.dart";
import "package:entoli_app/ui/mcp/mcp_servers_section.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

/// The form's field labelled [label].
Finder field(String label) => find.widgetWithText(TextFormField, label);

/// The switch on [label]'s row.
Finder switchOf(String label) => find.descendant(
  of: find.widgetWithText(ListTile, label),
  matching: find.byType(Switch),
);

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  String agentSource(String name) => File(
    "${app.config.promptsDir(CompletionKind.agent)}/$name.md",
  ).readAsStringSync();

  testWidgets("a server added is kept, its header a secret, and every agent "
      "granted it", (tester) async {
    app = TestApp.create();
    await tester.runAsync(
      () => AgentFiles(
        app.config,
      ).write("listed", "---\ntools: read\n---\n\nWork."),
    );
    await pumpSettings(tester, app, SettingsCategory.mcp);

    await tester.tap(find.text("Add server"));
    await tester.pumpAndSettle();
    await tester.enterText(field("Name"), "github");
    await tester.enterText(field("URL"), "https://mcp.example/mcp");
    await tester.tap(find.text("Add header"));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)).first,
      "X-Api-Key",
    );
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)).last,
      "sk-123",
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text("Save")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Save"));
    await settleUntil(
      tester,
      () => switchOf("github").evaluate().isNotEmpty,
      what: "the server's row",
    );

    final server =
        app.container
                .read(mcpServerListsProvider)
                .own(const AppAddress())
                .single
            as RemoteMcpServer;
    expect(server.url, Uri.parse("https://mcp.example/mcp"));
    expect(server.headers, ["X-Api-Key"]);
    expect(jsonEncode(server.toJson()), isNot(contains("sk-123")));
    expect(app.secrets.mcpSecret(server.secretKeyOf("X-Api-Key")), "sk-123");
    await settleUntil(
      tester,
      () => agentSource("listed").contains("mcp:github"),
      what: "the grant",
    );
  });

  testWidgets("the protocol version picked is kept, and can be found out "
      "again", (tester) async {
    app = TestApp.create();
    final lists = app.container.read(mcpServerListsProvider);
    final server = RemoteMcpServer(
      id: "s1",
      name: "github",
      url: Uri.parse("https://mcp.example/mcp"),
      enabled: false,
    );
    await tester.runAsync(() => lists.save(const AppAddress(), server));
    await pumpSettings(tester, app, SettingsCategory.mcp);
    String? kept() => lists.own(const AppAddress()).single.protocolVersion;

    Future<void> pick(String from, String to) async {
      await tester.tap(find.text("github"));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(from));
      await tester.pumpAndSettle();
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
      await tester.tap(find.text(to).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text("Save"));
      await settleUntil(
        tester,
        () => find.text("Save").evaluate().isEmpty,
        what: "the page saved and closed",
      );
    }

    await pick("Detect automatically", "2025-06-18");
    expect(kept(), "2025-06-18");
    await pick("2025-06-18", "Detect automatically");
    expect(kept(), isNull);
  });

  testWidgets("a name the agent could not say is refused on Save", (
    tester,
  ) async {
    app = TestApp.create();
    await pumpSettings(tester, app, SettingsCategory.mcp);

    await tester.tap(find.text("Add server"));
    await tester.pumpAndSettle();
    await tester.enterText(field("Name"), "My Server");
    await tester.enterText(field("URL"), "https://mcp.example/mcp");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();

    expect(find.textContaining("lowercase letters"), findsOneWidget);
    expect(
      app.container.read(mcpServerListsProvider).own(const AppAddress()),
      isEmpty,
    );
  });

  testWidgets("a project switches one of the app's servers off for itself", (
    tester,
  ) async {
    app = TestApp.create();
    final lists = app.container.read(mcpServerListsProvider);
    final server = RemoteMcpServer(
      id: "s1",
      name: "github",
      url: Uri.parse("https://mcp.example/mcp"),
      enabled: false,
    );
    await tester.runAsync(() => lists.save(const AppAddress(), server));
    const project = ProjectAddress(null);
    await app.pump(tester, const ProjectMcpPage(at: project));
    expect(find.text("From Settings > MCP"), findsOneWidget);
    expect(
      tester.widget<Switch>(switchOf("github")).onChanged,
      isNull,
      reason: "the app's is off, so there is nothing to switch here",
    );

    await tester.runAsync(
      () => lists.setEnabled(const AppAddress(), server, true),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(switchOf("github")).value, isTrue);

    await tester.tap(switchOf("github"));
    await settleUntil(
      tester,
      () => !tester.widget<Switch>(switchOf("github")).value,
      what: "switched off here",
    );
    expect(lists.inherited(project).single.on, isFalse);
    expect(
      lists.inherited(project).single.server.enabled,
      isTrue,
      reason: "the app's own stays on for every other project",
    );
  });

  test("a server renamed stays with the agents that listed it", () async {
    app = TestApp.create();
    await AgentFiles(
      app.config,
    ).write("listed", "---\ntools: read, mcp:gh\n---\n\nWork.");
    await AgentFiles(
      app.config,
    ).write("other", "---\ntools: read\n---\n\nWork.");
    final lists = app.container.read(mcpServerListsProvider);
    final gh = RemoteMcpServer(
      id: "r1",
      name: "gh",
      url: Uri.parse("https://mcp.example/mcp"),
      enabled: false,
    );
    await lists.save(const AppAddress(), gh);
    await lists.save(
      const AppAddress(),
      RemoteMcpServer(id: "r1", name: "github", url: gh.url, enabled: false),
    );
    expect(agentSource("listed"), contains("mcp:github"));
    expect(agentSource("other"), isNot(contains("mcp:github")));
  });
}
