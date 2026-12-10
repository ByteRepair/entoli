import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:path/path.dart" as p;

import "../../model/l10n/phrases.dart";
import "../../model/l10n/translation.dart";
import "../../model/models.dart";
import "../../model/shell.dart" show bashToolName;
import "../../model/shell_job.dart";
import "../../model/tool_arg.dart";
import "../reader.dart" show SettingReader;
import "../storage.dart";
import "../activity.dart";
import "../host.dart";
import "../translation.dart";
import "tool_run.dart";

/// What voice mode says of a command, whoever ran it — the model through
/// `bash`, or the user through `!`.
const ranACommand = TranscriptPhrase.ranACommand;

final class BashActivity extends ToolActivity {
  const BashActivity();

  @override
  String get tool => bashToolName;

  @override
  String spoken(Translation tr) => tr(ranACommand);

  @override
  (TranscriptGlyph, String) approval(Translation tr) =>
      (TranscriptGlyph.terminal, tr(TranscriptPhrase.runThisCommand));

  @override
  String get commandArg => "command";

  /// The call's `description`, the model's word for what it runs, where it
  /// gave one.
  @override
  String? summary(Run run, Translation tr) {
    return callDescription(run.call?.argumentsJson)?.split("\n").first;
  }

  @override
  DetailStatus status(Run run, Translation tr) {
    final result = run.result;
    if (result == null) return DetailStatus(tr(TranscriptPhrase.running));
    return DetailStatus(
      tr(TranscriptPhrase.exitCodeCode, {"code": result.returnCode}),
      isError: result.returnCode != 0,
    );
  }

  /// The job a call started, once it has: drawn as the job rather than the
  /// call, since the call was over the moment the job started.
  JobActivity? _jobOf(Run run) {
    final jobId = run.result?.jobId;
    if (jobId == null) return null;
    return JobActivity(
      command: stringArg(run.call?.argumentsJson, "command") ?? "",
      jobId: jobId,
    );
  }

  @override
  ActivityNode node(SettingReader reader, Run run) =>
      _jobOf(run)?.node(reader, run) ?? super.node(reader, run);

  @override
  ActivityDetail? detail(SettingReader reader, Run run) =>
      _jobOf(run)?.detail(reader, run) ?? super.detail(reader, run);
}

/// A background job, by the call that started it: its state rather than the
/// call's. Running, the detail tails its log and can stop it; ended, it says
/// how, shows what the chat kept of the log, and opens the whole log while
/// the workspace has it. Shown for the call in the reply and for the job's
/// pill alike.
final class JobActivity extends Activity {
  const JobActivity({required this.command, required this.jobId});

  final String command;
  final int jobId;

  JobState _state(SettingReader reader, Run run) => reader.watch(
    reader
        .read(transcriptHostProvider)
        .view(run.chatId)
        .select((v) => v.jobOf(run.callId!)),
  );

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    final state = _state(reader, run);
    final line = firstLine(command);
    if (state is JobRunning) {
      return LabelNode(
        this,
        run,
        glyph: TranscriptGlyph.terminal,
        text: tr(TranscriptPhrase.runningInTheBackgroundLine, {"line": line}),
        busy: true,
      );
    }
    final status = _statusOf(tr, state);
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.terminal,
      text: tr(TranscriptPhrase.backgroundJobStatusLine, {
        "status": status.text.toLowerCase(),
        "line": line,
      }),
      isError: status.isError,
    );
  }

  @override
  ActivityDetail detail(SettingReader reader, Run run) {
    final tr = reader.tr;
    final state = _state(reader, run);
    final title = tr(TranscriptPhrase.backgroundJobId, {"id": jobId});
    if (state case JobRunning(:final job)) {
      final log = reader
          .watch(reader.read(transcriptHostProvider).jobLog(run.chatId, job))
          .value;
      return ActivityDetail(
        title: title,
        glyph: TranscriptGlyph.terminal,
        command: command,
        status: DetailStatus(
          job.pid == null
              ? tr(TranscriptPhrase.running)
              : tr(TranscriptPhrase.runningPidPid, {"pid": job.pid}),
        ),
        actions: [
          DetailAction(
            label: tr(CommonPhrase.stop),
            run: (handOff) => handOff.attempt(
              () => reader
                  .read(transcriptHostProvider)
                  .stopJob(run.chatId, job.id),
            ),
          ),
        ],
        mono: true,
        live: true,
        sections: [
          DetailSection(
            label: tr(TranscriptPhrase.output),
            body: log == null || log.isEmpty
                ? tr(TranscriptPhrase.nothingPrintedYet)
                : log,
          ),
        ],
      );
    }
    final end = switch (state) {
      JobEnded(:final end) => end,
      _ => null,
    };
    final mirrored = reader.watch(
      reader
          .read(transcriptHostProvider)
          .view(run.chatId)
          .select((v) => v.mirrored),
    );
    return ActivityDetail(
      title: title,
      glyph: TranscriptGlyph.terminal,
      command: command,
      status: _statusOf(tr, state),
      // A mirror's workspace, and the log in it, is the other device's.
      actions: [if (!mirrored) _openLog(reader, run.chatId, run.callId!)],
      mono: true,
      sections: [
        DetailSection(label: tr(TranscriptPhrase.output), body: end?.tail),
      ],
    );
  }
}

DetailStatus _statusOf(Translation tr, JobState state) => switch (state) {
  JobEnded(:final end) => _jobStatus(tr, end),
  JobUnheard() => DetailStatus(tr(TranscriptPhrase.notHeardFrom)),
  _ => DetailStatus(tr(TranscriptPhrase.endedWithTheApp)),
};

/// How a job ended, for a status line.
DetailStatus _jobStatus(Translation tr, JobEnd end) {
  final code = end.exitCode;
  if (code == null) return DetailStatus(tr(TranscriptPhrase.stopped));
  return DetailStatus(
    tr(TranscriptPhrase.exitedWithCodeCode, {"code": code}),
    isError: code != 0,
  );
}

/// Opens a job's whole log, while the workspace still has it.
DetailAction _openLog(SettingReader reader, String chatId, String callId) {
  final tr = reader.tr;
  final host = reader.read(transcriptHostProvider);
  final workspace = host.workspaceDir(
    chatId,
    project: reader.read(host.view(chatId)).chat?.state.project,
  );
  final path = p.join(workspace, backgroundLog(callId));
  if (!reader.read(fileSystemProvider).file(path).existsSync()) {
    return DetailAction(
      label: tr(TranscriptPhrase.openLog),
      why: tr(TranscriptPhrase.theLogIsNoLonger),
    );
  }
  return DetailAction(
    label: tr(TranscriptPhrase.openLog),
    run: (handOff) => handOff.openFile(path),
  );
}
