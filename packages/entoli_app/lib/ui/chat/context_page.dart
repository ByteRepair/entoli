import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;

import "package:entoli_core/model/formatting.dart" show formatSize, tokenCount;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart" show nameOf;
import "package:entoli_core/view/edition.dart" show Edition;
import "package:entoli_core/view/translation.dart";
import "../../core/l10n/translation.dart";
import "../../app/devices/chat.dart";
import "../../providers.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/empty_pane.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "../widgets/section_header.dart" show mutedParagraph;
import "../widgets/segmented_meter.dart";

/// Open what fills [chatId]'s context, its participants' faces looked up in
/// [project].
Future<void> openContext(
  BuildContext context, {
  required String chatId,
  String? project,
}) => openDrawer(context, (_) => ContextPage(chatId: chatId, project: project));

/// What fills each participant's context window, out of the model's whole,
/// with the auto-compact threshold marked on it.
class ContextPage extends ConsumerWidget {
  const ContextPage({super.key, required this.chatId, this.project});

  final String chatId;

  /// Where a participant's face is looked up.
  final String? project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contexts =
        ref.watch(chatViewProvider(chatId).select((s) => s.chat))?.contexts ??
        const <String, ContextUsage>{};
    final settings = ref.watch(appSettingsProvider);
    final window =
        ref.watch(contextWindowProvider(chatId)).value ?? settings.totalContext;
    final threshold = settings.autoCompact ? settings.autoCompactPercent : null;
    final authors = contexts.keys.toList()..sort();
    return Scaffold(
      appBar: PageBar(title: context.tr.models.context),
      body: contexts.isEmpty
          ? EmptyPane(
              icon: Icons.data_usage,
              title: context.tr.chat.nothingMeasuredYet,
              detail: context.tr.chat.theContextIsMeasuredOn,
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final author in authors) ...[
                  _ParticipantCard(
                    author: author,
                    project: project,
                    usage: contexts[author]!,
                    window: window,
                    threshold: threshold,
                  ),
                  const SizedBox(height: 12),
                ],
                const SizedBox(height: 4),
                mutedParagraph(
                  context,
                  context.tr.chat.theTotalIsTheProviders,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
    );
  }
}

/// [usage] as one bar over [window], each part's share of the provider's
/// count end to end, and a mark where auto-compact steps in.
SegmentedMeter _meter(
  ContextUsage usage,
  int window,
  Translations tr, {
  int? threshold,
}) {
  MeterSegment segment(Phrase label, int tokens, Color color) =>
      MeterSegment(label.said(tr), tokenCount(tokens), tokens / window, color);
  return SegmentedMeter(
    mark: threshold == null
        ? null
        : MeterMark(
            threshold / 100,
            tr.chat.autoCompactPercent(percent: threshold),
          ),
    unit: tr.chat.tokens,
    segments: [
      segment(
        Phrase((tr) => tr.chat.systemPrompt),
        usage.share(usage.system),
        Colors.grey.shade500,
      ),
      segment(
        Phrase((tr) => tr.chat.toolDefinitions),
        usage.share(usage.tools),
        Colors.orange.shade400,
      ),
      segment(
        Phrase((tr) => tr.chat.profile),
        usage.share(usage.profile),
        Colors.green.shade500,
      ),
      segment(
        Phrase((tr) => tr.transcript.instructions),
        usage.share(usage.instructions),
        Colors.purple.shade300,
      ),
      segment(
        Phrase((tr) => tr.shell.chat),
        usage.share(usage.chat),
        Colors.blue.shade500,
      ),
    ],
  );
}

class _ParticipantCard extends StatelessWidget {
  const _ParticipantCard({
    required this.author,
    required this.project,
    required this.usage,
    required this.window,
    required this.threshold,
  });

  /// The reply's author stamp, sigil on.
  final String author;
  final String? project;
  final ContextUsage usage;
  final int window;
  final int? threshold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final used = usage.total;
    final percent = (used * 100 / window).round();
    final name = nameOf(author);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (name != null) ...[
                  AgentPicture(
                    name: name,
                    project: project,
                    animate: true,
                    reactToTap: true,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(author, style: theme.textTheme.titleMedium),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text("$percent%", style: theme.textTheme.titleLarge),
                    Text(
                      "${tokenCount(used)} / ${tokenCount(window)}",
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            _meter(usage, window, context.tr, threshold: threshold),
            if (usage.instructionNotices.isNotEmpty) ...[
              const SizedBox(height: 12),
              _InstructionNotices(
                notices: usage.instructionNotices,
                failed:
                    usage.instructions == 0 &&
                    usage.instructionNotices.every(
                      (notice) =>
                          notice.outcome != InstructionOutcome.truncated,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The instruction files the last request could not carry whole, drawn inside
/// the participant's card. An error colour is used only when no instruction
/// content reached the model at all; otherwise it is the warning ochre.
class _InstructionNotices extends StatelessWidget {
  const _InstructionNotices({required this.notices, required this.failed});

  final List<InstructionNotice> notices;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tr = context.tr;
    final color = failed
        ? theme.colorScheme.error
        : Edition.of(context).warning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < notices.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                failed ? Icons.error_outline : Icons.warning_amber_rounded,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _noticeText(tr, notices[i]),
                      style: theme.textTheme.bodySmall?.copyWith(color: color),
                    ),
                    Text(
                      notices[i].path,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

String _noticeText(Translations tr, InstructionNotice notice) {
  final name = p.basename(notice.path);
  return switch (notice.outcome) {
    InstructionOutcome.truncated => switch (notice.continueAtLine) {
      final line? => tr.chat.instructionTruncatedAtLine(
        name: name,
        included: notice.includedChars,
        total: notice.totalChars,
        line: line,
      ),
      null => tr.chat.instructionTruncated(
        name: name,
        included: notice.includedChars,
        total: notice.totalChars,
      ),
    },
    InstructionOutcome.skippedTooLarge => tr.chat.instructionSkippedTooLarge(
      name: name,
      size: formatSize(notice.totalChars),
    ),
    InstructionOutcome.skippedOverBudget =>
      tr.chat.instructionSkippedOverBudget(name: name),
  };
}
