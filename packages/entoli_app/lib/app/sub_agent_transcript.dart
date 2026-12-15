import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/sub_agent_log.dart" show exchangeIn;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activity.dart" show LiveMessage;
import "package:entoli_core/transcript/host.dart" show SubAgentCall;

import "devices/chat.dart";

/// One exchange of a sub-agent's as its detail shows it: the message that
/// answered the call, and whether its turn has ended.
typedef SubAgentTranscript = ({Message? message, bool ended});

/// One exchange of a sub-agent's while a detail has it open. The records are
/// the same wherever its chat is, so what the detail shows is the log rather
/// than a second account of the run.
class SubAgentTranscriptNotifier extends Notifier<SubAgentTranscript> {
  SubAgentTranscriptNotifier(this.call);

  final SubAgentCall call;

  @override
  SubAgentTranscript build() {
    final feed = ref
        .watch(deviceChatProvider(call.chatId))
        .subAgent(call.agentId);
    feed.follow(() {
      if (ref.mounted) state = exchangeIn(feed.records, call.callId);
    });
    ref.onDispose(feed.stop);
    return exchangeIn(feed.records, call.callId);
  }
}

final subAgentTranscriptProvider = NotifierProvider.autoDispose
    .family<SubAgentTranscriptNotifier, SubAgentTranscript, SubAgentCall>(
      SubAgentTranscriptNotifier.new,
    );

/// The transcript as a message a detail can follow, for the labels inside it.
/// Live while its turn is open and something is running it — the chat's
/// turn, or the sub-agent itself in the background: a log left open by a
/// killed process is not a sub-agent still going.
final subAgentLiveProvider = Provider.autoDispose
    .family<LiveMessage, SubAgentCall>((ref, call) {
      final transcript = ref.watch(subAgentTranscriptProvider(call));
      final running = ref.watch(
        chatViewProvider(call.chatId).select(
          (v) =>
              v.isRunning ||
              v.runningSubAgents[call.agentId]?.callId == call.callId,
        ),
      );
      return (
        message: transcript.message,
        shellOutput: null,
        running: running && !transcript.ended,
      );
    });
