import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_app/data/local/apple_fm.dart";

import "channel_mock.dart";

// Plain `test`s, not `testWidgets`: the client is protocol machinery driven by
// real futures, and a suspended generator under the fake clock is a hang.

const sampleSchema = {
  "type": "object",
  "description": "arguments",
  "properties": {
    "path": {"type": "string", "description": "what to read"},
  },
  "required": ["path"],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final channel = ChannelMock(appleChannel);
  final asked = channel.asked;
  final incoming = channel.incoming;
  final until = channel.until;
  final outgoing = channel.outgoing;

  setUp(channel.install);
  tearDown(channel.uninstall);

  for (final (capped, sent) in [(true, 2048), (false, null)]) {
    test("a reply's length is sent only where the user capped it "
        "(capped: $capped)", () async {
      final reply = AppleFmClient(const AppleFmProbe("available"))
          .stream(
            const [LlmMessage(role: LlmRole.user, text: "hello")],
            model: appleModelId,
            outputLimit: LlmOutputLimit(length: 2048, capped: capped),
          )
          .toList();
      await until("generate");

      final generate = outgoing("generate");
      expect(generate["maxTokens"], sent);
      await incoming("done", {"id": generate["id"]});
      await reply;
    });
  }

  test("text streams, and the completion closes the stream", () async {
    final reply = AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "hello"),
    ], model: appleModelId).toList();
    await until("generate");

    final id = outgoing("generate")["id"];
    await incoming("text", {"id": id, "text": "Hello"});
    await incoming("text", {"id": id, "text": " there."});
    await incoming("done", {"id": id});

    final chunks = await reply;
    expect(
      chunks.whereType<LlmTextChunk>().map((c) => c.text).join(),
      "Hello there.",
    );
    final completion = chunks.whereType<LlmCompletion>().single;
    expect(completion.message.text, "Hello there.");
    expect(completion.message.toolCalls, isEmpty);
    expect(completion.stop, LlmStop.answered);
    // A clean close cancels nothing: the generation is over when the client
    // stops reading.
    expect(asked.where((call) => call.method == "cancel"), isEmpty);
  });

  test("the cached part of the prompt is counted once, not twice", () async {
    final reply = AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "hello"),
    ], model: appleModelId).toList();
    await until("generate");

    final id = outgoing("generate")["id"];
    await incoming("text", {"id": id, "text": "Hello."});
    await incoming("done", {
      "id": id,
      "inputTokens": 1000,
      "outputTokens": 5,
      "cachedTokens": 600,
    });

    final usage = (await reply).whereType<LlmCompletion>().single.usage!;
    // inputTokens already holds the cached tokens, and LlmUsage adds them
    // back to get the whole prompt.
    expect((usage.inputTokens, usage.cacheReadTokens), (400, 600));
    expect(usage.contextTokens, 1005);
  });

  test("cached tokens above inputTokens stay within the prompt", () async {
    final reply = AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "hello"),
    ], model: appleModelId).toList();
    await until("generate");

    final id = outgoing("generate")["id"];
    await incoming("done", {
      "id": id,
      "inputTokens": 100,
      "outputTokens": 5,
      "cachedTokens": 600,
    });

    final usage = (await reply).whereType<LlmCompletion>().single.usage!;
    expect((usage.inputTokens, usage.cacheReadTokens), (0, 100));
    expect(usage.contextTokens, 105);
  });

  test("reasoning streams apart from the reply", () async {
    final reply = AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "hello"),
    ], model: appleModelId).toList();
    await until("generate");

    final id = outgoing("generate")["id"];
    await incoming("reasoning", {"id": id, "text": "The user "});
    await incoming("reasoning", {"id": id, "text": "said hello."});
    await incoming("text", {"id": id, "text": "Hello there."});
    await incoming("done", {"id": id});

    final chunks = await reply;
    expect(
      chunks.whereType<LlmReasoningChunk>().map((c) => c.text).join(),
      "The user said hello.",
    );
    final completion = chunks.whereType<LlmCompletion>().single;
    expect(completion.message.text, "Hello there.");
    expect(completion.message.reasoning, "The user said hello.");
  });

  test("a tool call is the handoff: report, end, cancel", () async {
    final reply = AppleFmClient(const AppleFmProbe("available"))
        .stream(
          const [LlmMessage(role: LlmRole.user, text: "list the files here")],
          model: appleModelId,
          tools: const [
            LlmTool(
              name: "bash",
              description: "run a command",
              schema: sampleSchema,
            ),
          ],
        )
        .toList();
    await until("generate");

    final id = outgoing("generate")["id"];
    expect(outgoing("generate")["tools"], isNotEmpty);
    await incoming("toolCall", {
      "id": id,
      "name": "bash",
      "arguments": "{\"path\":\"~\"}",
    });
    // Swift ends its generation on the report and says so with a `done`, as
    // every native half ends one.
    await incoming("done", {"id": id, "finish": "tool_calls"});
    final chunks = await reply;
    final completion = chunks.whereType<LlmCompletion>().single;
    expect(completion.stop, LlmStop.toolUse);
    expect(completion.message.toolCalls.single.name, "bash");
    expect(
      completion.message.toolCalls.single.argumentsJson,
      "{\"path\":\"~\"}",
    );
    // The handoff's stop is Swift's own — the generation is cancelled there
    // the moment it reports — so the client asks for nothing twice.
    expect(asked.where((call) => call.method == "cancel"), isEmpty);
  });

  test(
    "what the request carries is the history worded, the prompt bare",
    () async {
      AppleFmClient(const AppleFmProbe("available")).stream(const [
        LlmMessage(role: LlmRole.system, text: "sys one"),
        LlmMessage(role: LlmRole.system, text: "sys two"),
        LlmMessage(role: LlmRole.user, text: "find the file"),
        LlmMessage(
          role: LlmRole.assistant,
          text: "looking",
          toolCalls: [
            LlmToolCall(
              id: "c0",
              name: "read",
              argumentsJson: "{\"path\":\"a\"}",
            ),
          ],
        ),
        LlmMessage(role: LlmRole.tool, toolCallId: "c0", text: "its size"),
        LlmMessage(role: LlmRole.user, text: "and now?"),
      ], model: appleModelId).toList();
      await until("generate");

      final request = outgoing("generate");
      expect(request["instructions"], "sys one\n\nsys two");
      expect(request["prompt"], "and now?");
      final history = (request["history"] as List)
          .map((entry) => entry as Map<Object?, Object?>)
          .toList();
      expect(history, [
        {"role": "user", "text": "find the file"},
        {
          "role": "assistant",
          "text": "looking\n[Called read with {\"path\":\"a\"}]",
        },
        {"role": "user", "text": "[Result of the read call:]\nits size"},
      ]);
    },
  );

  test("a trailing tool result is the prompt, worded as one", () async {
    AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "find the file"),
      LlmMessage(
        role: LlmRole.assistant,
        text: "",
        toolCalls: [LlmToolCall(id: "c0", name: "read", argumentsJson: "{}")],
      ),
      LlmMessage(role: LlmRole.tool, toolCallId: "c0", text: "its size"),
    ], model: appleModelId).toList();
    await until("generate");

    expect(
      outgoing("generate")["prompt"],
      "[Result of the read call:]\nits size",
    );
  });

  test("a framework failure is worded by its code", () async {
    final reply = AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "hi"),
    ], model: appleModelId).toList();
    // Attached before anything is delivered: an error future that resolves
    // with nobody listening is an unhandled failure, not an expectation.
    final expectation = expectLater(
      reply,
      throwsA(
        isA<LlmException>().having((e) => e.retryable, "retryable", true),
      ),
    );
    await until("generate");
    final id = outgoing("generate")["id"];
    await incoming("error", {
      "id": id,
      "code": "rate-limit",
      "message": "soon",
    });
    await expectation;
  });

  test("an oversized conversation says so and is not retried", () async {
    final reply = AppleFmClient(const AppleFmProbe("available")).stream(const [
      LlmMessage(role: LlmRole.user, text: "hi"),
    ], model: appleModelId).toList();
    final expectation = expectLater(
      reply,
      throwsA(
        isA<LlmException>()
            .having((e) => e.retryable, "retryable", false)
            .having((e) => e.message, "message", contains("Compact")),
      ),
    );
    await until("generate");
    final id = outgoing("generate")["id"];
    await incoming("error", {"id": id, "code": "context", "message": ""});
    await expectation;
  });

  test("the Apple provider offers the system model alone", () async {
    // MLX models are downloads, and the on-device provider's; a build that
    // links MLX adds nothing here.
    final models = await AppleFm(
      const AppleFmProbe("available", mlx: true),
    ).endpoint.describeModels(null);
    expect([for (final m in models) m.id], [appleModelId]);
  });

  test(
    "a model the device has not turned on says where the setting is",
    () async {
      await expectLater(
        AppleFmClient(const AppleFmProbe("not-enabled")).stream(const [
          LlmMessage(role: LlmRole.user, text: "hi"),
        ], model: appleModelId).toList(),
        throwsA(
          isA<LlmException>().having(
            (e) => e.message,
            "message",
            contains("Apple Intelligence"),
          ),
        ),
      );
    },
  );
}
