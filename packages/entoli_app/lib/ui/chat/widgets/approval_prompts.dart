import "dart:math";

import "package:flutter/material.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/shell_job.dart" show firstLine;
import "package:entoli_core/transcript/turn_driver.dart";

import "../../../app/approvals.dart";
import "approval_banner.dart";
import "prompt_pager.dart";

/// The calls waiting to be allowed, one [ApprovalBanner] at a time: stacked,
/// a few of them were taller than the page.
class ApprovalPrompts extends StatefulWidget {
  const ApprovalPrompts({
    super.key,
    required this.approvals,
    required this.driver,
  });

  final List<ToolApproval> approvals;
  final TurnDriver driver;

  @override
  State<ApprovalPrompts> createState() => _ApprovalPromptsState();
}

class _ApprovalPromptsState extends State<ApprovalPrompts> {
  int _at = 0;

  /// Stays on the call being read as others come and go around it. Once that
  /// one is answered, the next takes its place.
  @override
  void didUpdateWidget(ApprovalPrompts old) {
    super.didUpdateWidget(old);
    final shown = old.approvals.elementAtOrNull(_at)?.id;
    final still = widget.approvals.indexWhere((a) => a.id == shown);
    _at = still >= 0 ? still : min(_at, max(0, widget.approvals.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final approval = widget.approvals.elementAtOrNull(_at);
    if (approval == null) return const SizedBox.shrink();
    final offered = approvalAnswers(widget.driver, approval);
    void answer(ApprovalResponse response) =>
        widget.driver.answer(approval, response);
    VoidCallback? on(ApprovalResponse response) =>
        offered.contains(response) ? () => answer(response) : null;
    return ApprovalBanner(
      key: ValueKey(approval.id),
      approval: approval,
      pager: PromptPager(
        pages: [
          for (final waiting in widget.approvals)
            (
              name: firstLine(waiting.argumentsText ?? waiting.toolName),
              answered: false,
            ),
        ],
        at: _at,
        onGoTo: (at) => setState(() => _at = at),
      ),
      onAllow: on(ApprovalResponse.allow),
      onDeny: () => answer(ApprovalResponse.deny),
      onAlwaysAllowChat: on(ApprovalResponse.alwaysAllowChat),
      onAlwaysAllowProject: on(ApprovalResponse.alwaysAllowProject),
    );
  }
}
