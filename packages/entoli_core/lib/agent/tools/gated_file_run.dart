import "../../model/agent_backend.dart";
import "../../model/shell.dart";
import "../approval_gate.dart";
import "../llm/llm_client.dart";
import "turn.dart";

/// Run a file tool behind the workspace gate and answer [call] with how it
/// went: the workspaces and what was granted run, the machine is asked.
/// [ruleSubject] is what the rules match: the path, for `read`, `write` and
/// `edit`; for any other tool they match the tool alone.
Stream<AgentEvent> gatedFileRun(
  Turn turn,
  LlmToolCall call,
  String path,
  String tool,
  Future<ShellResult> Function() run, {
  String? ruleSubject,
}) async* {
  final outcome = GateOutcome();
  yield* turn.gate.path(
    call,
    path,
    tool,
    run,
    outcome,
    granted: (await turn.gate.permissions()).writableDirs,
    ruleSubject: ruleSubject,
  );
  yield ToolResultEvent(outcome.resultOf(call));
}
