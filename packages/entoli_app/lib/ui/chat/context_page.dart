import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;

import "package:entoli_core/model/formatting.dart" show tokenCount;
import "package:entoli_core/model/agent_definition.dart" show AgentDefinition;
import "package:entoli_core/model/app_settings.dart" show AppSettings;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/prompt_library.dart" show nameOf;
import "package:entoli_core/transcript/activity.dart" show TranscriptGlyph;
import "package:entoli_core/view/chat/activity/glyphs.dart" show iconOf;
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
import "../widgets/settings_warning_banner.dart";

/// Open what fills [chatId]'s context, its participants' faces looked up in
/// [project].
Future<void> openContext(
  BuildContext context, {
  required String chatId,
  String? project,
}) => openDrawer(context, (_) => ContextPage(chatId: chatId, project: project));

/// What fills each participant's context window, with the auto-compact
/// threshold marked.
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
    // The chat's own device holds the window it runs in, so what is shown
    // here is that device's Total Context, not this one's.
    final at = ref.watch(deviceChatProvider(chatId)).runsOn;
    final origin = at == null ? SettingsOrigin.here : SettingsOrigin.device(at);
    final AppSettings settings;
    if (origin.isHere) {
      settings = ref.watch(appSettingsProvider);
    } else {
      ref.watch(documentChangedProvider(SettingAddress.app(origin)));
      settings = ref.watch(settingsRepoProvider).appAt(origin);
    }
    final threshold = settings.autoCompact ? settings.autoCompactPercent : null;
    final authors = contexts.keys.toList()..sort();
    int windowOf(String author) {
      final name = nameOf(author);
      final participant = name != null && AgentDefinition.mayPreferLlm(name)
          ? name
          : null;
      return ref
              .watch(
                contextWindowProvider((
                  chatId: chatId,
                  participant: participant,
                )),
              )
              .value ??
          settings.totalContext;
    }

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
                    window: windowOf(author),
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

/// [usage] as one bar over [window], with a mark where auto-compact steps in.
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
            if (usage.largeInstructions.isNotEmpty) ...[
              const SizedBox(height: 12),
              _LargeInstructions(files: usage.largeInstructions),
            ],
          ],
        ),
      ),
    );
  }
}

/// The instruction files worth trimming, which load whole all the same.
class _LargeInstructions extends StatelessWidget {
  const _LargeInstructions({required this.files});

  final List<InstructionRef> files;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 6,
    children: [
      for (final file in files)
        SettingsWarningBanner(
          icon: iconOf(TranscriptGlyph.warning),
          color: Edition.of(context).warning,
          text: context.tr.chat.instructionFileLarge(
            name: p.basename(file.path),
            chars: tokenCount(file.chars),
          ),
          detail: file.path,
          padding: EdgeInsets.zero,
        ),
    ],
  );
}
