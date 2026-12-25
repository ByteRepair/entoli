import "../model/models.dart";
import "../model/shell.dart";
import "llm/llm_client.dart";

/// What decided a call, the tiers that spoke, and the verdict.
typedef Decision = ({
  PermissionSource source,
  List<PermissionTier> tiers,
  PermissionDecision decided,
});

/// A command's outcome as the result of the call that asked for it: the
/// directory the shell was left in rides on it, and what let it run or refused
/// it in [decision].
ToolResult toolRan(
  LlmToolCall call,
  ShellResult result, {
  Decision? decision,
  ToolCard? card,
}) => ToolResult(
  callId: call.id,
  returnCode: result.returnCode,
  output: result.output,
  exceptionInfo: result.exceptionInfo,
  cwd: result.cwd,
  jobId: result.jobId,
  violations: result.violations,
  backgrounded: result.backgrounded,
  decidedBy: decision?.source,
  decidedTier: decision?.tiers ?? const [],
  decided: decision?.decided,
  card: card,
);
