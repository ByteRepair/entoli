import "dart:convert";

import "package:flutter/foundation.dart" show ValueListenable;

import "formatting.dart" show safeCut;
import "models.dart" show JobEnd;
import "system_notification.dart";

/// A command the agent ran with `background: true`: its call answered as soon
/// as it started, and it runs on, its output going to a log in the chat's
/// workspace, until it exits or is stopped. Lives as long as the app does.
class ShellJob {
  const ShellJob({
    required this.id,
    required this.callId,
    required this.command,
    required this.logPath,
    this.pid,
  });

  /// Numbered per chat from 1, which is what the agent and the pill call it.
  final int id;

  /// The `bash` call that started it, which names its log and its end.
  final String callId;
  final String command;

  /// The log on the host, which the pill's sheet tails.
  final String logPath;
  final int? pid;
}

/// Where one job is, read by the call that started it: running, ended with
/// what the chat kept of it, lost with the app that ran it, or on a mirror,
/// not heard of since. See `ChatViewState.jobOf`.
sealed class JobState {
  const JobState();
}

final class JobRunning extends JobState {
  const JobRunning(this.job);

  final ShellJob job;

  @override
  bool operator ==(Object other) =>
      other is JobRunning && identical(other.job, job);

  @override
  int get hashCode => job.hashCode;
}

final class JobEnded extends JobState {
  const JobEnded(this.end);

  final JobEnd end;

  @override
  bool operator ==(Object other) => other is JobEnded && other.end == end;

  @override
  int get hashCode => end.hashCode;
}

final class JobLost extends JobState {
  const JobLost();
}

/// On a mirror, whose jobs are the other device's: only their ends arrive.
final class JobUnheard extends JobState {
  const JobUnheard();
}

/// One chat's running background jobs, as the room reaches them.
abstract class ChatShellJobs {
  /// The jobs still running; one leaves the list when it ends.
  ValueListenable<List<ShellJob>> get jobs;

  Future<void> stop(int id);

  /// The end of [job]'s log as it grows, closing once the job has ended.
  Stream<String> log(ShellJob job);

  /// Each job as it ends, by the call that started it. Not one the app
  /// killed on its way out: that one has no end to record.
  Stream<EndedJob> get ended;

  /// The agent has been told how job [id] ended some other way — the turn
  /// its end woke — so the note its next tool result would carry goes.
  void told(int id) {}

  /// The ends the agent has not heard yet — no tool result carried their
  /// note and no wake told it — oldest first. What the room asks after once
  /// a turn is over: an end that landed while the turn ran and that no later
  /// call of it read wakes the agent then.
  List<EndedJob> get unheard;
}

/// A job as it ended: the call that started it, what it ran, and how it went.
typedef EndedJob = ({String callId, String command, JobEnd end});

/// What wakes the agent when its background job [jobId], started as
/// [command], ends between turns: how it ended and the last lines of its log.
/// [exitCode] is the job's own; a job that was stopped wakes nobody.
String jobEndedNotification({
  required int jobId,
  required String command,
  required int exitCode,
  required String tail,
}) => systemNotification([
  "Background job $jobId (`${firstLine(command)}`) exited with code $exitCode.",
  if (tail.trim().isNotEmpty) ...[
    "The last lines of its log:",
    tail.trimRight(),
  ],
]);

/// The log of the job [callId] started, relative to the chat workspace. Named
/// by the call rather than the job's number, which starts again with the app,
/// so a chat's label never opens another job's log.
String backgroundLog(String callId) => ".entoli-jobs/${fileStemOf(callId)}.log";

/// [callId] as a file name: what a provider puts in an id is not ours to
/// trust as a path, so anything past letters, digits, `_` and `-` is `_`.
/// What the job logs and the saved results are both named by.
String fileStemOf(String callId) =>
    callId.replaceAll(RegExp(r"[^A-Za-z0-9_-]"), "_");

/// What the chat keeps of a job's log: its last [lines] lines, cut from the
/// top to the last [maxBytes] where those are longer, behind "…".
String jobTail(String log, {int lines = 10, int maxBytes = 1024}) {
  final all = log.trimRight().split("\n");
  var tail = all.skip(all.length > lines ? all.length - lines : 0).join("\n");
  final bytes = utf8.encode(tail);
  if (bytes.length <= maxBytes) return tail;
  // "…" is three bytes; the cut moves past continuation bytes so it is never
  // inside a character.
  var start = bytes.length - (maxBytes - 3);
  while ((bytes[start] & 0xC0) == 0x80) {
    start++;
  }
  return "…${utf8.decode(bytes.sublist(start))}";
}

/// A text's first line, cut to [max] — a command's, a message's.
String firstLine(String command, {int max = 80}) {
  final line = command.trim().split("\n").first;
  return line.length <= max ? line : "${safeCut(line, max - 1)}…";
}
