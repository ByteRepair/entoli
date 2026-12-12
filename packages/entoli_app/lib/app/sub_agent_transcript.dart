import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activity.dart" show LiveMessage;
import "package:entoli_core/transcript/host.dart" show SubAgentCall;

import "devices/chat.dart";

/// A sub-agent's transcript as the `task` detail shows it: the one message a
/// run is, and whether its log has closed.
typedef SubAgentTranscript = ({Message? message, bool ended});

/// One sub-agent's transcript while a detail has it open. The records are the
/// same wherever its chat is, so what the detail shows is the log rather than
/// a second account of the run.
class SubAgentTranscriptNotifier extends Notifier<SubAgentTranscript> {
  SubAgentTranscriptNotifier(this.call);

  final SubAgentCall call;

  @override
  SubAgentTranscript build() {
    final feed = ref
        .watch(deviceChatProvider(call.chatId))
        .subAgent(call.callId);
    feed.follow(() {
      if (ref.mounted) state = _of(feed.records);
    });
    ref.onDispose(feed.stop);
    return _of(feed.records);
  }

  static SubAgentTranscript _of(List<ChatRecord> records) => (
    message: replay(records).lastOrNull,
    ended: records.lastOrNull is TurnEndRecord,
  );
}

final subAgentTranscriptProvider = NotifierProvider.autoDispose
    .family<SubAgentTranscriptNotifier, SubAgentTranscript, SubAgentCall>(
      SubAgentTranscriptNotifier.new,
    );

/// The transcript as a message a detail can follow, for the labels inside it.
/// Live while its log is open and its chat has a turn running: a log left
/// open by a killed process is not a sub-agent still going.
final subAgentLiveProvider = Provider.autoDispose
    .family<LiveMessage, SubAgentCall>((ref, call) {
      final transcript = ref.watch(subAgentTranscriptProvider(call));
      final running = ref.watch(
        chatViewProvider(call.chatId).select((v) => v.isRunning),
      );
      return (
        message: transcript.message,
        shellOutput: null,
        running: running && !transcript.ended,
      );
    });
