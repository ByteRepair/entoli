import "dart:async";
import "dart:convert";
import "dart:math";
import "dart:typed_data";

import "package:collection/collection.dart";
import "package:file/file.dart";
import "package:flutter/foundation.dart";
import "package:path/path.dart" as p;

import "../model/agent_backend.dart" show stopToolName;
import "../model/background_report.dart";
import "../model/log.dart";
import "../model/models.dart" show JobEnd;
import "../model/shell.dart";
import "../model/shell_job.dart";
import "../model/turn_action.dart";
import "../model/formatting.dart" show shellDuration;

/// Every chat's jobs, held by the backend so a job outlives the turn that
/// started it. The agent starts them through a chat's [ChatJobs], the chat
/// page reaches the same object as a [ChatShellJobs], and how one ended goes
/// to the chat's [ChatInbox], which the agent hears it from.
class BackgroundJobs {
  BackgroundJobs(this._fs, this._inboxes);

  final FileSystem _fs;
  final ChatInboxes _inboxes;

  /// How long one may run before it is killed; a job nobody stopped is still a
  /// process the user did not ask to keep forever.
  static const timeout = Duration(hours: 12);

  final _chats = <String, ChatJobs>{};

  /// How many background jobs each chat runs, by chat: one a call waits on
  /// is not counted, and neither is a chat with none.
  final ValueNotifier<Map<String, int>> background = ValueNotifier(const {});

  ChatJobs forChat(String chatId) => _chats.putIfAbsent(
    chatId,
    () => ChatJobs._(_fs, _inboxes.forChat(chatId), chatId, _reportBackground),
  );

  void _reportBackground(String chatId, int count) {
    if ((background.value[chatId] ?? 0) == count) return;
    final next = {...background.value};
    if (count == 0) {
      next.remove(chatId);
    } else {
      next[chatId] = count;
    }
    background.value = next;
  }

  Future<void> closeChat(String chatId) async =>
      _chats.remove(chatId)?._close();

  Future<void> close() => Future.wait([..._chats.keys].map(closeChat));
}

/// What a job's shell runs: its streams pointed at its log before [command]
/// starts, so a child it leaves behind holds no pipe of the app's. A log that
/// cannot be opened ends the job there rather than letting it print into the
/// app.
String backgroundScript(String callId, String command, {String? startIn}) =>
    "mkdir -p .entoli-jobs; exec >${backgroundLog(callId)} 2>&1 "
    "</dev/null || exit 1\n"
    "${startIn == null ? "" : "cd -- ${shellQuoted(startIn)} || exit 1\n"}"
    "$command";

/// What a command's call answers with when it is left running in the
/// background: the number to stop it by, where its log is, and how its end
/// reaches the agent.
String startedJobAnswer({required int jobId, required String log}) =>
    "Started in the background as job $jobId: `$stopToolName` with that "
    "number stops it and everything it started. Its output goes to $log: read "
    "it with `tail` or the read tool. You are told how it ended when it "
    "exits, even after this turn is over.";

class ChatJobs implements ChatShellJobs {
  ChatJobs._(this._fs, this._inbox, this._chatId, this._onBackground);

  final FileSystem _fs;
  final ChatInbox _inbox;
  final String _chatId;
  final void Function(String chatId, int count) _onBackground;

  @override
  final ValueNotifier<List<ShellJob>> jobs = ValueNotifier(const []);

  void _setJobs(List<ShellJob> next) {
    jobs.value = next;
    _onBackground(_chatId, next.where((job) => !job.blocking).length);
  }

  /// What each running job still is: its run and whether a call is waiting on
  /// it. Removed when it ends or the chat closes.
  final _live = <int, _Job>{};

  /// What the agent and the pill call a job, not what names its log.
  int _count = 0;

  /// The chat's going: nothing new starts, and nothing is listed after.
  bool _closed = false;

  /// Starts [command] as a job. A [blocking] job is one the call waits on, and
  /// what it prints is copied to its log as it prints, so moving it to the
  /// background leaves the whole of it there; one started in the background
  /// redirects its streams at the log itself.
  ///
  /// [logPath] is the log in the shell's own words, for what the call is told;
  /// [timeout] is the call's own bound while it waits, past which the run is
  /// interrupted. The run's own cap is the spawner's.
  Future<JobAction> start(
    String command, {
    required String callId,
    required String workspace,
    String? description,
    String? startIn,
    String? logPath,
    required ShellRun Function(String script) spawn,
    bool blocking = false,
    Duration? timeout,
  }) async {
    final id = ++_count;
    final host = p.join(workspace, backgroundLog(callId));
    if (_closed) {
      // The chat closed as this was asked for: the run is not started, and
      // the call is answered as one that never ran.
      return JobAction._(
        this,
        _Job.closed(id, callId, command, host, description),
      );
    }
    final run = spawn(
      blocking ? command : backgroundScript(callId, command, startIn: startIn),
    );
    final entry = _Job(
      id: id,
      callId: callId,
      command: command,
      description: description,
      logPath: host,
      log: logPath ?? backgroundLog(callId),
      run: run,
      blocking: blocking,
    );
    _live[id] = entry;
    // A command the chat waits on keeps its own copy of what it prints, so
    // moving it to the background leaves the whole of it in the log.
    if (blocking && run is ChunkedRun) {
      entry.sub = run.chunks.listen((chunk) => _copy(entry, chunk));
    }
    if (blocking && timeout != null) {
      entry.timer = Timer(timeout, () {
        entry.timedOutAfter = timeout;
        unawaited(run.kill());
      });
    }
    entry.job = ShellJob(
      id: id,
      callId: callId,
      command: command,
      description: description,
      logPath: host,
      pid: await run.pid,
      blocking: blocking,
    );
    if (!_closed) _setJobs([...jobs.value, entry.job]);
    unawaited(
      run.result.then(
        (r) => _end(entry, r),
        onError: (Object e, StackTrace trace) {
          logFailure("jobs", "job ${entry.id} failed to run", e);
          _end(entry, ShellResult.failed("$e"));
        },
      ),
    );
    return entry.action ??= JobAction._(this, entry);
  }

  /// Copies [chunk] to [entry]'s log, in order, the file opened once for the
  /// job and flushed as it goes so the pill's tail keeps up.
  void _copy(_Job entry, String chunk) {
    entry.writes = entry.writes.then((_) async {
      try {
        final log = entry.handle ??= await _openLog(entry);
        await log.writeString(chunk);
        await log.flush();
      } catch (e) {
        logFailure("jobs", "could not write the log of job ${entry.id}", e);
      }
    });
  }

  Future<RandomAccessFile> _openLog(_Job entry) async {
    final file = _fs.file(entry.logPath);
    await file.parent.create(recursive: true);
    return file.open(mode: FileMode.append);
  }

  Future<void> _end(_Job entry, ShellResult result) async {
    final live = _live.remove(entry.id) != null;
    entry.timer?.cancel();
    await entry.sub?.cancel();
    await entry.writes;
    await entry.handle?.close();
    entry.handle = null;
    if (!live) {
      // The chat closed under it: whoever was waiting gets the answer all the
      // same, and nothing is reported anywhere.
      if (!entry.answer.isCompleted) {
        entry.answer.complete(entry.worded(result));
      }
      return;
    }
    if (entry.blocking) {
      // The call waited on it: its answer is the command's own result, and
      // the copy in the log is the result's now.
      entry.answer.complete(entry.worded(result));
      _delete(entry.logPath);
    } else {
      await _report(entry, result.returnCode);
    }
    if (!_closed) {
      _setJobs([
        for (final j in jobs.value)
          if (j.id != entry.id) j,
      ]);
    }
  }

  /// A background job's end, with the last lines of its log, posted to the
  /// inbox. Posted before the job leaves the list, and the inbox is
  /// synchronous: the chat never reads a job as neither running nor ended.
  Future<void> _report(_Job entry, int code) async {
    var log = "";
    try {
      final file = _fs.file(entry.logPath);
      log = await _tail(file, file.statSync().size);
    } catch (e) {
      logFailure("jobs", "could not read the log of job ${entry.id}", e);
    }
    _inbox.post(
      JobReport(
        callId: entry.callId,
        command: entry.command,
        end: JobEnd(
          jobId: entry.id,
          // Stopped by someone, or killed by a signal: no exit code of its
          // own. A run that answered its shell's INT trap ends 130, which is
          // this stop too.
          exitCode: entry.stopped || code < 0 ? null : code,
          tail: jobTail(log),
        ),
      ),
    );
  }

  /// Leaves the call waiting on [entry] to [entry.answer] instead: the job
  /// runs on and reports when it ends, as one started in the background does.
  Future<bool> _background(_Job entry) async {
    if (!_live.containsKey(entry.id) || !entry.blocking) return false;
    entry.blocking = false;
    entry.timer?.cancel();
    // The chat's shell state is the commands' own: where this one ends does
    // not move the chat, since it is no longer the command the chat waits on.
    if (entry.run case final DisownableRun run) run.disown();
    final job = entry.job = entry.job.copyWith(blocking: false);
    _setJobs([for (final j in jobs.value) j.id == job.id ? job : j]);
    entry.answer.complete(entry.startedAnswer);
    return true;
  }

  @override
  Future<void> stop(int id) async {
    final entry = _live[id];
    if (entry == null) return;
    entry.stopped = true;
    await entry.run.kill();
  }

  /// What the user may do to the job [callId] started, while it runs.
  @override
  CallControls? actionOf(String callId) {
    final entry = _byCall(callId);
    if (entry == null) return null;
    return entry.action ??= JobAction._(this, entry);
  }

  _Job? _byCall(String callId) =>
      _live.values.firstWhereOrNull((entry) => entry.callId == callId);

  void _delete(String path) {
    try {
      final file = _fs.file(path);
      if (file.existsSync()) file.deleteSync();
    } catch (e) {
      logFailure("jobs", "could not drop a command's log", e);
    }
  }

  static const _tailBytes = 32 * 1024;

  @override
  Stream<String> log(
    ShellJob job, {
    Duration every = const Duration(milliseconds: 500),
  }) {
    final file = _fs.file(job.logPath);
    late final StreamController<String> out;
    Timer? timer;
    var busy = false;
    (int, DateTime)? seen;
    String? last;
    // Read again only where the file changed; close once a read after the
    // job ended has had what it printed last.
    Future<void> tick() async {
      if (busy || out.isClosed) return;
      busy = true;
      final ended = !_live.containsKey(job.id);
      final stat = file.statSync();
      final now = (stat.size, stat.modified);
      if (stat.type != FileSystemEntityType.notFound && now != seen) {
        seen = now;
        final text = await _tail(file, stat.size);
        if (text != last && !out.isClosed) out.add(last = text);
      }
      busy = false;
      if (ended) {
        timer?.cancel();
        await out.close();
      }
    }

    out = StreamController<String>(
      onListen: () {
        unawaited(tick());
        timer = Timer.periodic(every, (_) => unawaited(tick()));
      },
      onCancel: () => timer?.cancel(),
    );
    return out.stream;
  }

  Future<String> _tail(File file, int size) async {
    final bytes = BytesBuilder(copy: false);
    await file.openRead(max(0, size - _tailBytes), size).forEach(bytes.add);
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  Future<void> _close() async {
    _closed = true;
    final runs = [for (final entry in _live.values) entry.run];
    _live.clear();
    _onBackground(_chatId, 0);
    jobs.dispose();
    await Future.wait(runs.map((r) => r.kill()));
  }
}

/// One job while it runs: what it was started to do, where its log is, and
/// the answer the call waiting on it gets.
final class _Job {
  _Job({
    required this.id,
    required this.callId,
    required this.command,
    required this.description,
    required this.logPath,
    required this.log,
    required this.run,
    required this.blocking,
  });

  /// A job asked for as the chat closed: never run, answered at once.
  factory _Job.closed(
    int id,
    String callId,
    String command,
    String logPath,
    String? description,
  ) {
    final job = _Job(
      id: id,
      callId: callId,
      command: command,
      description: description,
      logPath: logPath,
      log: backgroundLog(callId),
      run: _NoRun(),
      blocking: true,
    );
    job.answer.complete(
      ShellResult.failed("The chat closed before the command started."),
    );
    return job;
  }

  final int id;
  final String callId;
  final String command;

  /// The model's own words for what the command does, where it gave them.
  final String? description;

  /// The log on the host, which the pill's sheet tails.
  final String logPath;

  /// The same log in the shell's own words, which the call is told.
  final String log;

  final ShellRun run;

  /// Whether a call is still waiting on it.
  bool blocking;

  /// Stopped by someone: a stop ends with no exit code of its own, whatever
  /// the shell's INT trap returned.
  bool stopped = false;

  late ShellJob job;

  /// The call's answer: the command's own result, or the started-in-the-
  /// background one once the job is moved to the background.
  final answer = Completer<ShellResult>();

  Timer? timer;

  /// The call's bound that ran out, where it did.
  Duration? timedOutAfter;

  StreamSubscription<String>? sub;

  /// The log as far as it has been written.
  Future<void> writes = Future.value();

  /// The log while a call waits on the job, opened with the first chunk.
  RandomAccessFile? handle;

  /// What the chat's card does with the call, made once the list is asked.
  JobAction? action;

  /// What the call is answered with once the job is moved to the background.
  ShellResult get startedAnswer => ShellResult(
    returnCode: 0,
    jobId: id,
    output: startedJobAnswer(jobId: id, log: log),
    backgrounded: true,
  );

  /// [result] as the call reads it: a timeout of the call's own bound says
  /// the bound it passed, where the run's own says the run's.
  ShellResult worded(ShellResult result) {
    final bound = timedOutAfter;
    if (bound == null) return result;
    return result.copyWith(
      timedOut: true,
      exceptionInfo:
          "The command timed out after ${shellDuration(bound)} and was "
          "interrupted. Anything it printed before that is above.",
    );
  }
}

/// A run that never was, for a job the chat closed before it could start.
final class _NoRun extends ShellRun {
  @override
  Future<ShellResult> get result async =>
      const ShellResult.failed("The chat closed before the command started.");
  @override
  Future<void> kill() async {}
}

/// A job's call as an action: the chat waits on it, and the user may stop it
/// or let it run on in the background.
final class JobAction implements TurnAction {
  JobAction._(this._jobs, this._entry);

  final ChatJobs _jobs;
  final _Job _entry;

  /// The job as the chat lists it.
  ShellJob get job => _entry.job;

  @override
  String get callId => _entry.callId;

  @override
  bool get canStop => _jobs._live.containsKey(_entry.id);

  @override
  bool get canBackground => _entry.blocking && canStop;

  @override
  Future<ShellResult> get result => _entry.answer.future;

  /// What the call answers with once the job is moved to the background.
  ShellResult get backgroundAnswer => _entry.startedAnswer;

  @override
  ValueListenable<String?>? get output => _entry.run.output;

  @override
  Future<void> stop() => _jobs.stop(_entry.id);

  @override
  Future<bool> background() => _jobs._background(_entry);
}
