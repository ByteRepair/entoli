import "../../model/agent_backend.dart" show sendMessageToolName, taskToolName;
import "../../model/l10n/translation.dart";
import "../../model/models.dart";
import "../../model/tool_arg.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../host.dart";
import "../translation.dart";
import "tool_run.dart";

/// A sub-agent's call, read from the call's own arguments: the sub-agent it
/// started is the call's own.
final class TaskActivity extends ToolActivity {
  const TaskActivity();

  @override
  String get tool => taskToolName;

  @override
  String spoken(Translations tr) => tr.transcript.ranASubAgent;

  SubAgentActivity _agentOf(Run run) => SubAgentActivity(
    agent: stringArg(run.call?.argumentsJson, "agent") ?? "task",
  );

  @override
  ActivityNode node(SettingReader reader, Run run) =>
      _agentOf(run).node(reader, run);

  @override
  ActivityDetail detail(SettingReader reader, Run run) =>
      _agentOf(run).detail(reader, run);
}

/// A message carrying on what this chat started. To a sub-agent it is that
/// sub-agent's run, drawn as a `task` is, its transcript opened at this
/// exchange; to a sub-session it is a call like any other. Which one is read
/// off the conversation: a sub-agent's id is the `task` call that started it.
final class SendMessageActivity extends ToolActivity {
  const SendMessageActivity();

  @override
  String get tool => sendMessageToolName;

  @override
  String spoken(Translations tr) => tr.transcript.ranASubAgent;

  /// The sub-agent [run]'s call is to, or null for a sub-session. Read
  /// rather than watched: the `task` it names was written before this call.
  Activity _of(SettingReader reader, Run run) {
    final to = stringArg(run.call?.argumentsJson, "to");
    final chat = reader
        .read(reader.read(transcriptHostProvider).view(run.chatId))
        .chat;
    final task = to == null
        ? null
        : chat?.messages
              .expand((m) => m.parts)
              .whereType<ToolCallPart>()
              .map((p) => p.toolCall)
              .where((c) => c.id == to && c.name == taskToolName)
              .firstOrNull;
    if (task == null) return const GenericToolActivity(sendMessageToolName);
    return SubAgentActivity(
      agent: stringArg(task.argumentsJson, "agent") ?? "task",
      agentId: to,
      promptArg: "message",
    );
  }

  @override
  ActivityNode node(SettingReader reader, Run run) =>
      _of(reader, run).node(reader, run);

  @override
  ActivityDetail? detail(SettingReader reader, Run run) =>
      _of(reader, run).detail(reader, run);
}

/// A sub-agent's run: the sub-agent that ran, and behind it its own
/// transcript as it is written — the same activities a reply has — with the
/// text it returned standing in where there is no transcript. Shown for the
/// call in the reply and for the sub-agent's pill alike; the prompt is the
/// call's where the call is to hand, [prompt] until then.
final class SubAgentActivity extends Activity {
  const SubAgentActivity({
    required this.agent,
    this.agentId,
    this.prompt = "",
    this.promptArg = "prompt",
  });

  final String agent;

  /// The sub-agent's id; null for the run's own call, which started it.
  final String? agentId;
  final String prompt;

  /// The call's argument that says what it was asked.
  final String promptArg;

  String _idOf(Run run) => agentId ?? run.callId!;

  /// Whether the sub-agent is at work on this call: a background one's call
  /// is answered when it starts, and it works on after.
  bool _working(SettingReader reader, Run run) =>
      reader
          .watch(
            reader
                .read(transcriptHostProvider)
                .runningSubAgent(run.chatId, _idOf(run)),
          )
          ?.callId ==
      run.callId;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final result = run.result;
    final working = _working(reader, run);
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.subAgent,
      text: switch ((result == null || working, run.failed)) {
        (true, _) => tr.transcript.runningSubAgentAgent(agent: agent),
        (_, true) => tr.transcript.subAgentAgentFailed(agent: agent),
        _ => tr.transcript.subAgentAgentFinished(agent: agent),
      },
      isError: run.failed,
      busy: working || (run.going && result == null),
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) {
    final tr = reader.tr;
    final result = run.result;
    final host = reader.read(transcriptHostProvider);
    final id = _idOf(run);
    final source = host.subAgent((
      chatId: run.chatId,
      agentId: id,
      callId: run.callId!,
    ));
    final live = reader.watch(source);
    final transcript = live.message;
    final drawn = transcript != null && transcript.parts.isNotEmpty;
    return ActivityDetail(
      title: tr.transcript.subAgentAgent(agent: agent),
      glyph: TranscriptGlyph.subAgent,
      actions: [
        if (_working(reader, run))
          DetailAction(
            label: tr.common.stop,
            run: (handOff) =>
                handOff.attempt(() => host.stopSubAgent(run.chatId, id)),
          ),
      ],
      sections: [
        DetailSection(
          label: tr.transcript.prompt,
          body: stringArg(run.call?.argumentsJson, promptArg) ?? prompt,
        ),
        // The transcript's text joined, so left out where it is drawn.
        if (!drawn)
          DetailSection(label: tr.transcript.output, body: result?.output),
        DetailSection(
          label: tr.transcript.error,
          body: result?.exceptionInfo,
          isError: true,
        ),
      ],
      transcript: drawn
          ? NestedTranscript(
              chatId: run.chatId,
              message: transcript,
              running: live.running,
              source: source,
            )
          : null,
    );
  }
}
