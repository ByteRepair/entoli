import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/foundation.dart" show Listenable;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_core/model/shell_job.dart" show firstLine;
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/activities/command.dart"
    show JobActivity;
import "package:entoli_core/transcript/activities/task.dart"
    show SubAgentActivity;
import "package:entoli_core/transcript/activity.dart"
    show Opens, OpensDetail, Run, TranscriptHandOff, liveMessageOf;
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/phrases.dart";
import "../providers.dart";
import "mirror_controller.dart" show chatViewProvider;

/// What a chat has running beside the reply: the browser's tab, a
/// background job, a sub-agent.
enum RunningKind {
  browser,
  job,
  subAgent;

  /// "3 sub-agents running": what a group of this kind is called.
  String groupLabel(Translation tr, int n) => switch (this) {
    browser => tr.count(
      n,
      ChatPhrase.nBrowserRunning,
      ChatPhrase.nBrowsersRunning,
    ),
    job => tr.count(
      n,
      ChatPhrase.nBackgroundTaskRunning,
      ChatPhrase.nBackgroundTasksRunning,
    ),
    subAgent => tr.count(
      n,
      ChatPhrase.nSubAgentRunning,
      ChatPhrase.nSubAgentsRunning,
    ),
  };
}

/// The chat's browser tab, watched live.
final class OpensBrowser implements Opens {
  const OpensBrowser(this.browser, this.tab);

  final AgentBrowser browser;
  final BrowserTab tab;

  /// In a window of its own rather than over the chat: a browser not in the
  /// app's, or a tab whose input is not to be trusted to the card.
  bool get window => !browser.inApp || !tab.trustedInput;

  @override
  Future<void> open(TranscriptHandOff handOff) =>
      handOff.openBrowser(browser, tab);
}

/// One thing a chat has running beside the reply.
class RunningThing {
  const RunningThing({
    required this.kind,
    required this.label,
    required this.tooltip,
    required this.opens,
    this.hidden = false,
    this.group,
    this.mono = false,
  });

  final RunningKind kind;

  /// The browser is hidden from the agent.
  final bool hidden;

  /// What it is gathered under with the rest of its kind, as a singular noun
  /// ("background task"); null for one that stands alone, ahead of the
  /// groups.
  final String? group;
  final String label;
  final String tooltip;
  final bool mono;
  final Opens opens;
}

/// A kind of thing a chat can have running: what [chatId] has of it now,
/// watching through [ref] whatever it reads beyond [view].
typedef RunningSource =
    List<RunningThing> Function(
      SettingReader ref,
      ChatViewState view,
      String chatId,
    );

/// Every kind of thing a chat can have running, in the order shown: the
/// browser's tab, standing alone, ahead of the groups.
const runningSources = <RunningSource>[
  browserRunning,
  jobsRunning,
  subAgentsRunning,
];

/// The chat's browser tab, where it has one to show: not on a mirrored chat,
/// whose browser is the other device's. Not `configured`: that reads the
/// disk, and this is asked on every streamed delta.
BrowserTab? browserTabOf(AgentBrowser browser, bool mirrored, String chatId) =>
    !browser.available || mirrored ? null : browser.tab(chatId);

/// The chat's tab as the running row reads it: the page it is on and whether
/// it is hidden from the agent, null with no page open. Rebuilt as the tab
/// changes, which it says through listenables rather than providers.
final _browserTabProvider = Provider.autoDispose
    .family<({BrowserPage page, BrowserHold? hold, BrowserTab tab})?, String>((
      ref,
      chatId,
    ) {
      final tab = browserTabOf(
        ref.watch(agentBrowserProvider),
        ref.watch(isMirroredChatProvider(chatId)),
        chatId,
      );
      if (tab == null) return null;
      final changes = Listenable.merge([tab.page, tab.hold]);
      changes.addListener(ref.invalidateSelf);
      ref.onDispose(() => changes.removeListener(ref.invalidateSelf));
      final page = tab.page.value;
      if (page == null) return null;
      return (page: page, hold: tab.hold.value, tab: tab);
    });

String _where(BrowserPage page, Translation tr) {
  final host = Uri.tryParse(page.url)?.host ?? "";
  if (host.isNotEmpty) return host;
  return page.title.isNotEmpty ? page.title : tr(ChatPhrase.blankPage);
}

/// The chat's browser tab, while one is open: standing alone, opening a live
/// view of the page.
List<RunningThing> browserRunning(
  SettingReader ref,
  ChatViewState view,
  String chatId,
) {
  final at = ref.watch(_browserTabProvider(chatId));
  if (at == null) return const [];
  final tr = ref.tr;
  final where = _where(at.page, tr);
  return [
    RunningThing(
      kind: RunningKind.browser,
      hidden: at.hold != null,
      label: at.hold == null
          ? tr(ChatPhrase.browserWhere, {"where": where})
          : tr(ChatPhrase.browserWhereHiddenFromThe, {"where": where}),
      tooltip: tr(ChatPhrase.watchTheAgentsBrowser),
      opens: OpensBrowser(ref.read(agentBrowserProvider), at.tab),
    ),
  ];
}

/// The background jobs running, opening the job's detail.
List<RunningThing> jobsRunning(
  SettingReader ref,
  ChatViewState view,
  String chatId,
) => [
  for (final job in view.runningJobs.values)
    RunningThing(
      kind: RunningKind.job,
      group: "background task",
      label: firstLine(job.command),
      mono: true,
      tooltip: ref.tr(TranscriptPhrase.backgroundJobId, {"id": job.id}),
      opens: OpensDetail(
        JobActivity(command: job.command, jobId: job.id),
        Run(chatId: chatId, callId: job.callId),
      ),
    ),
];

/// The sub-agents still running, opening the detail its label in the reply
/// opens and following the turn the same way. The event's prompt is cut for
/// the pill; the call, followed once it is written, has all of it.
List<RunningThing> subAgentsRunning(
  SettingReader ref,
  ChatViewState view,
  String chatId,
) => [
  for (final MapEntry(key: replyId, value: agents)
      in view.runningSubAgents.entries)
    for (final agent in agents)
      RunningThing(
        kind: RunningKind.subAgent,
        group: "sub-agent",
        label: "@${agent.agent}",
        tooltip: ref.tr(TranscriptPhrase.subAgentAgent, {"agent": agent.agent}),
        opens: OpensDetail(
          SubAgentActivity(agent: agent.agent, prompt: agent.prompt),
          Run(chatId: chatId, callId: agent.id),
          source: chatViewProvider(
            chatId,
          ).select((v) => liveMessageOf(v, replyId)),
        ),
      ),
];

/// What [chatId] has running, from each of [runningSources] in turn: the
/// things that stand alone, and the rest gathered by their group.
RunningNow runningOf(SettingReader ref, ChatViewState view, String chatId) {
  final alone = <RunningThing>[];
  final groups = <String, List<RunningThing>>{};
  for (final source in runningSources) {
    for (final thing in source(ref, view, chatId)) {
      final group = thing.group;
      group == null ? alone.add(thing) : (groups[group] ??= []).add(thing);
    }
  }
  return RunningNow(alone, groups);
}

/// What a chat has running: what stands alone, and the rest gathered by
/// group, each group's things in the order its source gave them.
class RunningNow {
  const RunningNow(this.alone, this.groups);

  final List<RunningThing> alone;
  final Map<String, List<RunningThing>> groups;

  /// Every one in the order shown: standing alone first, then each group.
  List<RunningThing> get ordered => [
    ...alone,
    for (final things in groups.values) ...things,
  ];
}
