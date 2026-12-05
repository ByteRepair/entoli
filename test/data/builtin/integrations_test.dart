import "dart:convert";
import "dart:io";

import "package:agent_chat/app/prompts/agent_files.dart";
import "package:agent_chat/app/prompts/agent_tools.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/ip_location.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/agent/tools/turn.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../../fakes.dart";
import "../../harness.dart";

AgentDefinition agentWith(String tools) => AgentDefinition.of(
  PromptDocument.parse(
    CompletionKind.agent,
    "someone",
    "---\ntools: $tools\n---\nB",
  ),
);

Future<Set<String>> switchedOn(DeviceIntegrations device) async => {
  for (final state in await device.states())
    if (state.switched) state.integration.kind.id,
};

Set<String> offered(ToolOffer offer) => {
  for (final tool in offeredTools(offer)) tool.name,
};

/// A location tool needs nothing of its turn.
class _NoTurn implements Turn {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  group("the offer", () {
    test("hands an integration's tools to an agent with no list", () {
      expect(
        offered(ToolOffer(integrations: [FakeLocation()])),
        contains(locationGetName),
      );
      expect(offered(const ToolOffer()), isNot(contains(locationGetName)));
    });

    test("an agent's own list grants an integration by its id", () {
      final integrations = [FakeLocation()];
      expect(
        offered(
          ToolOffer(integrations: integrations, agent: agentWith("read")),
        ),
        isNot(contains(locationGetName)),
      );
      expect(
        offered(
          ToolOffer(
            integrations: integrations,
            agent: agentWith("read, location"),
          ),
        ),
        contains(locationGetName),
      );
    });
  });

  test("the tool answers the reading as JSON", () async {
    final tool = LocationGetTool(const ToolOffer(), FakeLocation());
    const call = LlmToolCall(
      id: "c1",
      name: locationGetName,
      argumentsJson: "{}",
    );
    final events = await tool.run(call, _NoTurn()).toList();
    final result = events.whereType<ToolResultEvent>().single.result;
    expect(jsonDecode(result.output), {
      "latitude": 35.17,
      "longitude": 33.36,
      "accuracy_meters": 40,
      "place": "Nicosia, Cyprus",
      "approximate": false,
    });
  });

  group("the device's switches", () {
    test("switching on asks the system, and holds only a grant", () async {
      final config = tempConfig();
      final location = FakeLocation(answers: IntegrationAccess.denied);
      final device = DeviceIntegrations(config, [location]);

      expect(await device.switchOn(location), IntegrationAccess.denied);
      expect(location.asked, 1);
      expect(await switchedOn(device), isEmpty);

      location
        ..now = IntegrationAccess.notAsked
        ..answers = IntegrationAccess.granted;
      expect(await device.switchOn(location), IntegrationAccess.granted);
      expect(await switchedOn(device), {"location"});
      expect(await device.live(), [location]);
    });

    test("a permission taken back reaches no turn", () async {
      final config = tempConfig();
      final location = FakeLocation(now: IntegrationAccess.granted);
      final device = DeviceIntegrations(config, [location]);
      await device.switchOn(location);
      expect(location.asked, 0, reason: "granted already: nothing to ask");

      location.now = IntegrationAccess.denied;
      expect(await switchedOn(device), {"location"});
      expect(await device.live(), isEmpty);
    });

    test("switching off is written", () async {
      final config = tempConfig();
      final location = FakeLocation(now: IntegrationAccess.granted);
      final device = DeviceIntegrations(config, [location]);
      await device.switchOn(location);
      await device.switchOff(location);
      final fresh = DeviceIntegrations(config, [location]);
      expect(await switchedOn(fresh), isEmpty);
    });

    test("reach no anonymous chat", () {
      expect(
        const AnonymousProject().disabled,
        contains(AgentCapability.integrations),
      );
    });

    test("are this machine's alone", () {
      final config = tempConfig();
      expect(config.machineLocalFiles, contains(config.integrationsFile));
    });
  });

  group("the IP address's guess", () {
    const body =
        '{"ip": "203.0.113.7", "city": "Limassol", "region": "Limassol", '
        '"country": "CY", "loc": "34.6841,33.0379"}';

    test("reads ipinfo.io's answer, and says it is approximate", () {
      final location = IpLocation.parse(body);
      expect(location.latitude, 34.6841);
      expect(location.longitude, 33.0379);
      expect(location.place, "Limassol, CY");
      expect(location.approximate, isTrue);
    });

    test("refuses an answer with no location", () {
      expect(
        () => IpLocation.parse('{"ip": "203.0.113.7"}'),
        throwsFormatException,
      );
    });

    test("asks again only once its answer is stale", () async {
      var requests = 0;
      var now = DateTime(2026, 12, 5, 10);
      final location = IpLocation(
        httpClient: MockClient((request) async {
          requests++;
          expect(request.url.host, "ipinfo.io");
          return http.Response(body, 200);
        }),
        clock: () => now,
      );
      await location.current();
      now = now.add(const Duration(minutes: 5));
      await location.current();
      expect(requests, 1);
      now = now.add(const Duration(minutes: 6));
      await location.current();
      expect(requests, 2);
    });

    test("overlapping calls share one request", () async {
      var requests = 0;
      final location = IpLocation(
        httpClient: MockClient((_) async {
          requests++;
          return http.Response(body, 200);
        }),
      );
      await Future.wait([location.current(), location.current()]);
      expect(requests, 1);
    });

    test("a failed request is not kept", () async {
      var fail = true;
      final location = IpLocation(
        httpClient: MockClient(
          (_) async => fail ? http.Response("", 429) : http.Response(body, 200),
        ),
      );
      await expectLater(location.current(), throwsException);
      fail = false;
      expect((await location.current()).place, "Limassol, CY");
    });

    test("needs no permission", () async {
      expect(await IpLocation().access(), IntegrationAccess.granted);
    });
  });

  group("switching an integration on", () {
    test("adds it to the agents with a list that lacks it", () async {
      final config = tempConfig();
      final files = AgentFiles(config);
      await files.write("listed", "---\ntools: read, bash\n---\n\nWork.");
      await files.write("unlisted", "Work.");
      await files.write("chose", "---\ntools: read, location\n---\n\nWork.");
      String source(String name) => File(
        "${config.promptsDir(CompletionKind.agent)}/$name.md",
      ).readAsStringSync();
      final unlisted = source("unlisted"), chose = source("chose");

      expect(await files.addTool("location"), isTrue);
      expect(
        AgentDefinition.of(
          PromptDocument.parse(
            CompletionKind.agent,
            "listed",
            source("listed"),
          ),
        ).tools,
        {"read", "bash", "location"},
      );
      expect(source("listed"), contains("Work."));
      expect(source("unlisted"), unlisted);
      expect(source("chose"), chose);

      expect(await files.addTool("location"), isFalse);
    });
  });

  group("an agent's editor", () {
    test("keeps an integration on when it writes a list", () {
      final picks = AgentToolPicks(AgentDefinition.blank);
      expect(picks.grants(locationKind), isTrue);
      picks.set(grantableAgentTools.first, false);
      expect(picks.written, contains("location"));
    });

    test("switching one off writes it out of the list", () {
      final picks = AgentToolPicks(AgentDefinition.blank)
        ..grant(locationKind, false);
      expect(picks.written, isNot(contains("location")));
      expect(picks.written, isNotEmpty);
    });
  });
}
