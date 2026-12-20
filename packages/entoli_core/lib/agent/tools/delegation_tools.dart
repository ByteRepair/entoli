import "dart:async";

import "../../model/agent_backend.dart";
import "../../model/bounded.dart";
import "../../model/delegation.dart" show parentAddress;
import "../../model/l10n/translation.dart";
import "../../model/shell.dart" show ShellResult, bashToolName;
import "../../model/tool_arg.dart";
import "../../model/web_search.dart";
import "../approval_gate.dart";
import "../background_jobs.dart" show ChatJobs;
import "../llm/llm_client.dart";
import "../templates.dart"
    show notStarted, substitute, systemProse, turnStopped;
import "agent_tool.dart";
import "turn.dart";
import "../tool_outcome.dart";

/// A tool whose calls hand work to someone else and wait for the answer:
/// `task` and `send_message`. A message's calls to one run as a batch, at
/// once, capped by [BuiltinOptions.maxConcurrentSubAgents], once the
/// message's other calls are done — a fan-out is one step, not N. Each kind
/// says what its label shows and how one call is answered; the fan-out is
/// here.
abstract class DelegationTool extends AgentTool {
  DelegationTool(super.offer);

  @override
  ToolGroup? get group => null;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.workingOnASubTask);

  @override
  bool get batched => true;

  /// What [call]'s label shows of it, or null where its arguments are not
  /// this tool's.
  String? labelOf(LlmToolCall call);

  /// [call], answered. Only reached with the turn still running.
  Future<ToolResultEvent> answer(LlmToolCall call, Turn turn);

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) => runAll([call], turn);

  /// Results stream as each call is answered; the projection pairs each back
  /// to its call by id, so finishing out of order costs nothing.
  @override
  Stream<AgentEvent> runAll(List<LlmToolCall> calls, Turn turn) async* {
    if (turn.cancelled) {
      // Answered all the same, so the next turn is not rejected for missing
      // results.
      for (final call in calls) {
        yield* toolRejected(call, notStarted);
      }
      return;
    }

    // The calls up front, in the order the model made them. They are one
    // message's worth of calls and the projection reads them back in the
    // order their parts are in — emitted as each was answered, they went into
    // the log in finishing order, which is not an order the model ever chose.
    for (final call in calls) {
      yield toolCalled(call, labelOf(call));
    }

    final answers = StreamController<AgentEvent>();
    final allDone = forEachBounded(
      calls.length,
      turn.options.maxConcurrentSubAgents,
      (at) async {
        final call = calls[at];
        answers.add(
          turn.cancelled
              ? toolFailed(call, turnStopped)
              : await answer(call, turn),
        );
      },
    ).whenComplete(answers.close);
    yield* answers.stream;
    await allDone;
  }

  static String truncated(String text, int max) {
    final t = text.trim().replaceAll("\n", " ");
    return t.length <= max ? t : "${t.substring(0, max - 1)}…";
  }
}

List<String> _idNote(String id) => [
  "Sub-agent id: $id. `$sendMessageToolName` to it to carry it on.",
];

/// Spawns a sub-agent that runs a task to its end and answers with its final
/// text. The sub-agent runs in its own session under the named `@agent`'s
/// prompt, with the same model and workspace as the parent, seeing nothing
/// of this conversation unless it forks it.
class TaskTool extends DelegationTool {
  TaskTool(super.offer);

  @override
  String get name => taskToolName;

  @override
  bool get offered => offer.caps.task;

  @override
  String get fragment => "`$taskToolName` to delegate a task to a sub-agent";

  @override
  String get section => substitute(systemProse("task"), {
    "task_tool": taskToolName,
    "send_message_tool": sendMessageToolName,
    "background": offer.delegatesInBackground
        ? systemProse("task_background").trimRight()
        : "",
  });

  @override
  String get description =>
      "Run a sub-agent on a delegated task. The "
      "sub-agent has its own conversation, runs under the named agent's "
      "prompt, and returns its final output when it finishes, with its id, "
      "which `$sendMessageToolName` carries it on by; one stopped or cut off "
      "fails, with what it had said by then. Use it to fan "
      "out work: each call runs independently, so several `task` calls in one "
      "message run concurrently. {{#$bashToolName}}The sub-agent can call "
      "`$bashToolName`{{#$websearchToolName}} and `$websearchToolName`"
      "{{/$websearchToolName}}{{#$webfetchToolName}} and `$webfetchToolName`"
      "{{/$webfetchToolName}} itself. {{/$bashToolName}}Prefer it for anything "
      "that would crowd the main conversation — a search, an extraction, a "
      "verification.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "agent": {
        "type": "string",
        "description": "The @agent name to run under (e.g. \"general\").",
      },
      "prompt": {
        "type": "string",
        "description":
            "The task for the sub-agent. Write it as a complete "
            "instruction — unless it forks, the sub-agent sees nothing else "
            "of this conversation.",
      },
      "fork": {
        "type": "boolean",
        "description":
            "Start the sub-agent on a copy of this conversation, up to the "
            "user's last message, rather than on the prompt alone. For work "
            "that needs what was said here; it costs the whole conversation "
            "again.",
      },
      if (offer.delegatesInBackground)
        "background": {
          "type": "boolean",
          "description":
              "Answer at once instead of waiting: the sub-agent works on "
              "while you do, and its report reaches you when it finishes.",
        },
    },
    "required": ["agent", "prompt"],
  };

  @override
  String? labelOf(LlmToolCall call) => switch (_argsOf(call)) {
    (:final agent, :final prompt) =>
      "@$agent: ${DelegationTool.truncated(prompt, 200)}",
    null => null,
  };

  @override
  Future<ToolResultEvent> answer(LlmToolCall call, Turn turn) async {
    final args = _argsOf(call);
    if (args == null) {
      return toolFailed(
        call,
        'The $taskToolName tool takes {"agent": "...", "prompt": "..."}.',
      );
    }
    final result = await turn.delegation!.start(
      id: call.id,
      agent: args.agent,
      prompt: args.prompt,
      fork: boolArg(call.argumentsJson, "fork"),
      background: boolArg(call.argumentsJson, "background"),
    );
    return ToolResultEvent(
      toolRan(call, result).copyWith(notes: _idNote(call.id)),
    );
  }

  /// `agent` and `prompt` out of a call's arguments, or null when the JSON is
  /// not what the tool takes.
  static ({String agent, String prompt})? _argsOf(LlmToolCall call) {
    final agent = stringArg(call.argumentsJson, "agent");
    final prompt = stringArg(call.argumentsJson, "prompt");
    if (agent == null || prompt == null) return null;
    return (agent: agent, prompt: prompt);
  }
}

/// Talks to the conversations around this one: a sub-agent or a sub-session
/// it started, or the conversation that started it. A
/// sub-agent at work is steered by what it is sent, read at its next step;
/// an idle one carries on with its earlier work in front of it.
class SendMessageTool extends DelegationTool {
  SendMessageTool(super.offer);

  @override
  String get name => sendMessageToolName;

  @override
  bool get offered => offer.caps.task || offer.parent;

  @override
  String get description => [
    if (offer.caps.task)
      "Send a message to a sub-agent{{#$startSessionToolName}} or "
          "sub-session{{/$startSessionToolName}} this conversation started, "
          "by its id. One that is working reads it at its next step, and its "
          "answer reaches you as a report. An idle sub-agent carries on with "
          "its earlier work in front of it, and its answer is the result"
          "{{#$startSessionToolName}}; an idle sub-session runs a turn on it, "
          "and how that turn ends reaches you as a report"
          "{{/$startSessionToolName}}. A new `$taskToolName` starts from "
          "nothing; this keeps what it already knows.",
    if (offer.parent)
      "Another agent started you. Send to `$parentAddress` to tell it "
          "something while you work, such as a finding it needs now. It "
          "hears it at its next step, which, where it is waiting on you, is "
          "after you finish. Your final reply reaches it anyway; do not send "
          "that.",
  ].join(" ");

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "to": {
        "type": "string",
        "description": [
          if (offer.caps.task)
            "The sub-agent's{{#$startSessionToolName}} or sub-session's"
                "{{/$startSessionToolName}} id.",
          if (offer.parent) '"$parentAddress" for the agent that started you.',
        ].join(" "),
      },
      "message": {"type": "string", "description": "What to tell it."},
      if (offer.caps.task && offer.delegatesInBackground)
        "background": {
          "type": "boolean",
          "description":
              "For an idle sub-agent: answer at once instead of waiting, its "
              "report reaching you when it finishes.",
        },
    },
    "required": ["to", "message"],
  };

  @override
  String? labelOf(LlmToolCall call) => switch (_argsOf(call)) {
    (:final to, :final message) =>
      "$to: ${DelegationTool.truncated(message, 200)}",
    null => null,
  };

  @override
  Future<ToolResultEvent> answer(LlmToolCall call, Turn turn) async {
    final args = _argsOf(call);
    if (args == null) {
      return toolFailed(
        call,
        'The $sendMessageToolName tool takes {"to": "...", "message": "..."}.',
      );
    }
    final (:to, :message) = args;
    final result = await turn.delegation!.message(
      to,
      message,
      callId: call.id,
      background: boolArg(call.argumentsJson, "background"),
    );
    return ToolResultEvent(toolRan(call, result));
  }

  static ({String to, String message})? _argsOf(LlmToolCall call) {
    final to = stringArg(call.argumentsJson, "to");
    final message = stringArg(call.argumentsJson, "message");
    if (to == null || message == null) return null;
    return (to: to, message: message);
  }
}

/// Starts a sub-session: a chat of its own in this project, nested under
/// this one in the sidebar, that the user can open, talk to and stop. For
/// work that should outlive this turn and that the user may want to follow
/// or steer apart from it; a sub-agent is for work whose answer this turn
/// needs.
class StartSessionTool extends AgentTool {
  StartSessionTool(super.offer);

  @override
  ToolGroup? get group => null;

  @override
  String get name => startSessionToolName;

  @override
  bool get offered => offer.caps.task && offer.sessions;

  @override
  String get fragment =>
      "`$startSessionToolName` to start a sub-session the user can open";

  @override
  String get description =>
      "Start a sub-session: a chat of its own, nested under this one, that "
      "the user can open, talk to and stop. It runs its first turn on the "
      "prompt and answers with its id at once; how each turn you start there "
      "ends reaches you as a report, and `$sendMessageToolName` to its id "
      "sends it more. Use it for a separate piece of work that should outlive "
      "this turn; use `$taskToolName` for work whose answer you need now.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "title": {
        "type": "string",
        "description": "What the sidebar calls it: a few words.",
      },
      "prompt": {
        "type": "string",
        "description":
            "Its first message: a complete brief, since unless it forks it "
            "sees nothing else of this conversation.",
      },
      "fork": {
        "type": "boolean",
        "description":
            "Start it on a copy of this conversation, up to the user's last "
            "message, rather than on the prompt alone.",
      },
    },
    "required": ["title", "prompt"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final title = stringArg(call.argumentsJson, "title");
    final prompt = stringArg(call.argumentsJson, "prompt");
    yield toolCalled(call, title);
    if (title == null || prompt == null) {
      yield toolFailed(
        call,
        'The $startSessionToolName tool takes {"title": "...", '
        '"prompt": "..."}.',
      );
      return;
    }
    // A chat of the user's, running turns of its own: asked for as a
    // command is, under the same approve mode and rules.
    final outcome = GateOutcome();
    yield* turn.gate.decide(
      call,
      startSessionToolName,
      () async {
        final chat = await turn.delegation!.startSession(
          title: title,
          prompt: prompt,
          fork: boolArg(call.argumentsJson, "fork"),
        );
        return ShellResult(
          returnCode: 0,
          output:
              "Started sub-session ${chat.id} (\"${chat.title}\"). How its "
              "turn ends reaches you as a report.",
        );
      },
      outcome,
      argumentsText: "$title: $prompt",
    );
    yield ToolResultEvent(outcome.resultOf(call));
  }
}

/// Stops a sub-agent or a sub-session at work, as the user's stop button
/// does: what it did so far stays, and `send_message` carries it on.
class StopTool extends AgentTool {
  StopTool(super.offer);

  @override
  ToolGroup? get group => null;

  @override
  String get name => stopToolName;

  @override
  bool get offered => offer.caps.task || offer.background;

  @override
  String get description => [
    if (offer.caps.task)
      "Stop a sub-agent{{#$startSessionToolName}} or sub-session"
          "{{/$startSessionToolName}} at work, by its id, when its work is no "
          "longer needed. What it did so far is kept, `$sendMessageToolName` "
          "carries it on. Its stop is noted on your next tool result; it does "
          "not wake you.",
    if (offer.background)
      "Stop a background job, by its number: the command and everything it "
          "started.",
  ].join(" ");

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {
        "type": "string",
        "description":
            "The sub-agent's{{#$startSessionToolName}} or sub-session's"
            "{{/$startSessionToolName}} id, or the job's number.",
      },
    },
    "required": ["id"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final id =
        stringArg(call.argumentsJson, "id") ??
        intArg(call.argumentsJson, "id")?.toString();
    yield toolCalled(call, id);
    if (id == null) {
      yield toolFailed(call, 'The $stopToolName tool takes {"id": "..."}.');
      return;
    }
    final stopped = switch (int.tryParse(id)) {
      final job? when turn.backgroundJobs != null => await _stopJob(
        turn.backgroundJobs!,
        job,
      ),
      _ =>
        await turn.delegation?.stop(id) ??
            ShellResult.failed("Nothing at work has the id $id."),
    };
    yield ToolResultEvent(toolRan(call, stopped));
  }

  Future<ShellResult> _stopJob(ChatJobs jobs, int id) async {
    if (!jobs.jobs.value.any((job) => job.id == id)) {
      return ShellResult.failed("No background job $id is running.");
    }
    await jobs.stop(id);
    return ShellResult(returnCode: 0, output: "Stopped job $id.");
  }
}
