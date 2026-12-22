import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/transcript/activities/catalog.dart"
    show toolActivityFor;
import "package:entoli_core/transcript/activity.dart" show TranscriptGlyph;
import "package:entoli_core/view/chat/activity/glyphs.dart";
import "package:entoli_core/view/translation.dart";

import "../../../app/approvals.dart" show approvalPurpose;
import "../../../core/l10n/translation.dart";
import "prompt_pager.dart";

/// The agent's pending call, above the composer so the command itself is what
/// is consented to; Allow in Chat and in Project also write a rule to
/// `meta.json` or `project.json`.
class ApprovalBanner extends StatelessWidget {
  const ApprovalBanner({
    super.key,
    required this.approval,
    required this.pager,
    required this.onAllow,
    required this.onDeny,
    this.onAlwaysAllowChat,
    this.onAlwaysAllowProject,
  });

  final ToolApproval approval;

  /// Where [approval] is among the calls waiting.
  final PromptPager pager;

  /// Null where a this-turn-only answer would mislead: an `add_directory`
  /// grant is asked for because the work there recurs, and a plain Allow
  /// lapsed at the next turn.
  final VoidCallback? onAllow;
  final VoidCallback onDeny;

  /// Writes the derived rule on the chat's `meta.json`. Null where this
  /// banner is drawn for a mirrored chat — the home device writes the rule.
  final VoidCallback? onAlwaysAllowChat;

  /// Writes the derived rule on the project's `project.json`. Null for a
  /// mirrored chat, and where no project is resolved.
  final VoidCallback? onAlwaysAllowProject;

  /// Past this the panel scrolls; a taller banner would bury the conversation.
  static const mostHeight = 132.0;

  static (IconData, String) headingOf(ToolApproval approval, Translations tr) =>
      approval.unsandboxed
      ? (Icons.shield_outlined, tr.chat.runWithoutTheSandbox)
      : approval.network
      ? (Icons.public, tr.chat.runWithNetworkAccess)
      : _asked(toolActivityFor(approval.toolName).approval(tr));

  static (IconData, String) _asked((TranscriptGlyph, String) asked) =>
      (iconOf(asked.$1), asked.$2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detail = approval.argumentsText ?? approval.argumentsJson;
    final purpose = approvalPurpose(approval);
    final (icon, title) = headingOf(approval, context.tr);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PromptIndicator(
            pager: pager,
            label: context.tr.chat.approvalNOfTotal,
            gap: 8,
          ),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 16, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                [?approval.asker, approval.toolName].join(" · "),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontFamily: monoFamily,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (purpose != null) ...[
            const SizedBox(height: 8),
            Text(
              purpose,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (detail != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(10),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: mostHeight),
                child: SingleChildScrollView(
                  // Selectable so a command can be copied out and tried, or
                  // a path pasted into a rule, before answering.
                  child: SelectableText(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: monoFamily,
                      color: scheme.onSurface,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          // The arrows take a line of their own where the answers leave them
          // no room beside.
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            overflowSpacing: 4,
            children: [
              PromptArrows(pager),
              // A Wrap, not a Row: four actions on a narrow window overflow a
              // Row and the buttons past the edge are untappable.
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: onDeny,
                    style: TextButton.styleFrom(foregroundColor: scheme.error),
                    child: Text(context.tr.common.deny),
                  ),
                  if (onAlwaysAllowChat != null)
                    OutlinedButton(
                      onPressed: onAlwaysAllowChat,
                      child: Text(context.tr.chat.alwaysInChat),
                    ),
                  if (onAlwaysAllowProject != null)
                    OutlinedButton(
                      onPressed: onAlwaysAllowProject,
                      child: Text(context.tr.chat.alwaysInProject),
                    ),
                  if (onAllow != null)
                    FilledButton(
                      onPressed: onAllow,
                      child: Text(context.tr.common.allow),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
