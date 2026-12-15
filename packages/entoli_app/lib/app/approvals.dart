import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart" show addDirectoryName;
import "package:entoli_core/model/tool_arg.dart" show callDescription;
import "package:entoli_core/transcript/turn_driver.dart";

/// Which answers [approval] is offered beside Deny, which always is: Allow for
/// this call, and the Always answers that write a rule. A this-turn-only
/// answer to a directory grant would lapse at the next turn, so where a rule
/// can be written that is the answer; a mirrored chat keeps Allow, its
/// Always answers being absent.
({bool allow, bool always}) approvalAnswers(
  TurnDriver driver,
  ToolApproval approval,
) => (
  allow: !(driver.rulesWritable && approval.toolName == addDirectoryName),
  always: driver.rulesWritable,
);

/// What the agent says [approval]'s call is for: the `description` it gave
/// the call, its own claim, shown beside the call rather than in its place.
String? approvalPurpose(ToolApproval approval) =>
    callDescription(approval.argumentsJson);

extension AnswerApproval on TurnDriver {
  /// Answer [approval]: a standing rule carries the call it is a rule for,
  /// a one-off answer only its id.
  Future<void> answer(ToolApproval approval, ApprovalResponse response) =>
      respondApproval(
        approval.id,
        response,
        approval:
            response == ApprovalResponse.alwaysAllowChat ||
                response == ApprovalResponse.alwaysAllowProject
            ? approval
            : null,
      );
}
