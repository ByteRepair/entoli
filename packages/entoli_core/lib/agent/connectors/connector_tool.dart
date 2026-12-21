import "dart:async";
import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/formatting.dart" show safeCut;
import "../../model/models.dart" show ToolResult;
import "../../model/shell.dart" show ShellResult;
import "../../model/tool_arg.dart" show decodeArgs;
import "../approval_gate.dart" show GateOutcome;
import "../llm/llm_client.dart";
import "../tool_outcome.dart" show toolRan;
import "../tools/agent_tool.dart";
import "../tools/turn.dart";
import "connector.dart";

/// A tool of a [Connector]. It is granted by the connector's id rather than
/// its own, so an agent's editor has one switch per connector, and it is on
/// for an agent with no `tools:` list: switching the connector on is the
/// consent, and the user expects it to work.
abstract class ConnectorTool extends AgentTool {
  ConnectorTool(super.offer);

  Connector get connector;

  @override
  String get id => connector.kind.id;

  @override
  ToolGroup get group => connector.group;

  @override
  bool get offered => connector.offeredUnder(offer.caps);

  @override
  bool get handed =>
      offered &&
      connector.kind.grantedBy(
        (id) => offer.agent.offers(id, byDefault: onByDefault),
      );
}

/// A connector's tool whose work is one call: the arguments read into an
/// [R], the work done in the turn it runs in, and its answer handed back as
/// JSON. One that [changes] something goes through the turn's approval gate
/// first, the banner showing [describe]'s words.
///
/// An answer with more to it than its data, such as a card the chat draws
/// beside the call, is a [ToolAnswer].
abstract class ConnectorCallTool<R> extends ConnectorTool {
  ConnectorCallTool(super.offer);

  /// Whether a call changes something, and so is gated.
  bool get changes => false;

  /// What the model is told when the work throws, before the reason.
  String get failure;

  /// The call's arguments, or a [ToolArgError] the model reads.
  R parse(ToolArgs args);

  /// What the transcript and the approval banner say the call does, or null
  /// for the tool's name alone. Asynchronous, so a change to something named
  /// by id can say what it is: the user approves a title, not an id.
  Future<String?> describe(R request) async => null;

  /// What the classifier reads beside the call's arguments, all of it named
  /// untrusted, since other people wrote it: [described] where there is one,
  /// an id saying nothing of what it names.
  Map<String, Object?> judgedBeside(String? described) => {
    if (described != null) "untrusted_description": safeCut(described, 300),
  };

  /// The work, in [turn]. Its answer is sent as JSON, a string as it is.
  Future<Object?> performIn(Turn turn, R request);

  /// [performIn], for work that has the user see something while it runs:
  /// each event it hands [show], a question put to them, goes out before
  /// its answer.
  Future<Object?> performShowing(
    Turn turn,
    R request,
    void Function(AgentEvent event) show,
  ) => performIn(turn, request);

  /// What the model is told of [error]: whose, what failed, and why.
  String _failed(Object error) => "${connector.errorSource}: $failure: $error";

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final R request;
    final String? described;
    try {
      request = parse(ToolArgs(decodeArgs(call.argumentsJson) ?? const {}));
      described = await describe(request);
    } on ToolArgError catch (e) {
      yield* toolRejected(call, e.message);
      return;
    } catch (e) {
      yield* toolRejected(call, _failed(e));
      return;
    }
    yield toolCalled(call, described);
    // What the gate says and what the work shows, in the order they happen.
    final events = StreamController<AgentEvent>();
    ToolAnswer? answer;
    Future<ShellResult> act() async {
      try {
        final given = answer = ToolAnswer.of(
          await performShowing(turn, request, events.add),
        );
        return ShellResult(
          returnCode: given.failed ? 1 : 0,
          output: given.output,
        );
      } on ToolArgError catch (e) {
        return ShellResult.failed(e.message);
      } catch (e) {
        return ShellResult.failed(_failed(e));
      }
    }

    ToolResultEvent resultEvent(ToolResult result) => ToolResultEvent(
      answer?.beside(result, trusted: connector.trusted) ?? result,
    );

    if (!changes) {
      final ran = act().whenComplete(events.close);
      yield* events.stream;
      yield resultEvent(toolRan(call, await ran));
      return;
    }
    final outcome = GateOutcome();
    final deciding = turn.gate
        .decide(
          _judged(call, judgedBeside(described)),
          name,
          act,
          outcome,
          argumentsText: described,
        )
        .listen(events.add, onError: events.addError, onDone: events.close);
    events.onCancel = deciding.cancel;
    yield* events.stream;
    yield resultEvent(outcome.resultOf(call));
  }

  /// [call] as the classifier reads it: [beside] first, then the arguments.
  static LlmToolCall _judged(LlmToolCall call, Map<String, Object?> beside) =>
      beside.isEmpty
      ? call
      : LlmToolCall(
          id: call.id,
          name: call.name,
          argumentsJson: jsonEncode({
            ...beside,
            "arguments": decodeArgs(call.argumentsJson),
          }),
        );
}
