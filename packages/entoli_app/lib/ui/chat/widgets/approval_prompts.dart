import "dart:async";
import "dart:math";

import "package:flutter/gestures.dart" show kDoubleTapTimeout;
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

  /// Runs while a call has only just taken an answered one's place: the second
  /// half of a double click on Allow would otherwise allow it unread.
  Timer? _unread;

  @override
  void dispose() {
    _unread?.cancel();
    super.dispose();
  }

  /// Stays on the call being read as others come and go around it. Once that
  /// one is answered, the next takes its place. Found by the whole call: two
  /// sub-agents can ask under one id.
  @override
  void didUpdateWidget(ApprovalPrompts old) {
    super.didUpdateWidget(old);
    final shown = old.approvals.elementAtOrNull(_at);
    if (shown == null) return;
    final still = widget.approvals.indexOf(shown);
    if (still >= 0) {
      _at = still;
      return;
    }
    _at = min(_at, max(0, widget.approvals.length - 1));
    _unread?.cancel();
    _unread = Timer(kDoubleTapTimeout, () {});
  }

  @override
  Widget build(BuildContext context) {
    final approval = widget.approvals.elementAtOrNull(_at);
    if (approval == null) return const SizedBox.shrink();
    final offered = approvalAnswers(widget.driver, approval);
    void answer(ApprovalResponse response) {
      if (_unread?.isActive ?? false) return;
      widget.driver.answer(approval, response);
    }

    VoidCallback? on(ApprovalResponse response) =>
        offered.contains(response) ? () => answer(response) : null;
    return ApprovalBanner(
      key: ValueKey(approval),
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
