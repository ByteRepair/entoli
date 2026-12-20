import "dart:async";

import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/room/chat_room.dart" show RetryPolicy;
import "package:entoli_core/model/voice.dart" show ListeningSession;
import "package:flutter/foundation.dart" show ValueListenable;

import "../command/command.dart";
import "../command/parser.dart";
import "../executor.dart";
import "../prompt.dart";
import "../status.dart";
import "ears.dart";
import "picture_history.dart";
import "prompt_hearing.dart";
import "reports.dart";

/// Drives the desktop with any chat model that reads images: a picture and
/// the status go up, commands come down and run as each line completes, and
/// the next picture goes up, until the model finishes.
class ScreenshotDriver implements CephalonDriver {
  ScreenshotDriver({
    required this._client,
    required this._model,
    required this._executor,
    required this._vision,
    required this._retry,
    required Future<ListeningSession> Function() listen,
    required this._gaveUp,
    this.maxSteps = 50,
  }) {
    _ears = Ears(listen, heard: tell, deafened: _reports.add);
  }

  final LlmClient _client;
  final String _model;
  final CephalonExecutor _executor;
  final DesktopVision _vision;

  /// What a provider's passing failure gets, read at each one.
  final RetryPolicy Function() _retry;

  /// What the user is told on stopping it after so many steps.
  final String Function(int steps) _gaveUp;
  late final Ears _ears;

  /// Who hears the user while a prompt waits.
  PromptHearing? _hearing;

  /// Pictures asked for per instruction, a model that never finishes being
  /// stopped there.
  final int maxSteps;
  static const _maxWidth = 1280;

  static const cutShort =
      "Your last reply was cut off. Go on from what this picture shows.";
  static const handedOff = "Started. What came of it comes in a later message.";

  final _reports = DriverReports();
  final _parser = CommandParser();
  var _system = "";
  final _history = PictureHistory();

  /// What was told since the model was last sent anything.
  final _inbox = <String>[];

  /// The user's own words among [_inbox].
  final _asks = <String>[];

  /// What the user asked, as the model last had it: what a hand-off carries.
  String _request = "";

  /// Said to the model with the next picture, about its last reply.
  String? _note;

  var _running = false;
  var _closed = false;

  /// Bumped by [hush]: a loop begun under an older one ends.
  var _generation = 0;
  StreamSubscription<LlmChunk>? _reply;
  Completer<void>? _replied;
  Completer<void>? _told;

  /// Completed by [hush], to cut a wait before a retry short.
  var _stopped = Completer<void>();

  @override
  Stream<LiveEvent> get events => _reports.stream;

  @override
  ValueListenable<double>? get level => _ears.level;

  @override
  bool get canBeSpokenOver => true;

  @override
  String get asking => _reports.asking;

  @override
  void setMicrophone(bool on, {bool finish = false}) =>
      unawaited(_ears.set(on, finish: finish));

  @override
  Future<void> open(String instructions) async {
    _system = cephalonPrompt(CommandChannel.reply, instructions);
  }

  @override
  void tell(String text) {
    if (_closed || _reports.ended || text.trim().isEmpty) return;
    if (_hearing case final hearing?) return unawaited(hearing.hear(text));
    _take(text);
  }

  @override
  void ask(String? prompt) {
    _hearing?.release();
    _hearing = prompt == null || _closed
        ? null
        : PromptHearing(
            _client,
            _model,
            prompt,
            answered: _reports.add,
            said: _take,
          );
  }

  /// [text] is the driving model's, with the next picture.
  void _take(String text) {
    if (_closed || _reports.ended) return;
    _asks.add(text);
    _reports.typed(text);
    _add(text);
  }

  /// A hand-off was answered as it was made.
  @override
  void report(String result, {ToolCalled? to}) {
    if (to is PromptAnswered) return _hearing?.report(result, to: to);
    if (to != null) return;
    _reports.handedBack();
    _add(result);
  }

  void _add(String text) {
    if (_closed || _reports.ended) return;
    _inbox.add(text);
    if (_told case final told? when !told.isCompleted) return told.complete();
    if (!_running) unawaited(_loop());
  }

  @override
  Future<void> hush() async {
    _generation++;
    _inbox.clear();
    _asks.clear();
    _note = null;
    _stopped.complete();
    _stopped = Completer<void>();
    _wake();
    await _executor.stopAll();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _ears.close();
    await _hearing?.close();
    await hush();
    _reports.end();
  }

  /// Lets go of whatever the loop waits on.
  void _wake() {
    unawaited(_reply?.cancel());
    _reply = null;
    if (_replied case final replied? when !replied.isCompleted) {
      replied.complete();
    }
    if (_told case final told? when !told.isCompleted) told.complete();
  }

  Future<void> _loop() async {
    _running = true;
    _history.trim();
    final generation = _generation;
    final stopped = _stopped.future;
    bool live() => generation == _generation && !_closed && !_reports.ended;
    var failures = 0;
    try {
      for (var step = 0; live(); step++) {
        if (step >= maxSteps) {
          logFailure("cephalon", "stopped after $maxSteps pictures");
          await _executor.stopAll();
          _reports.finish(_gaveUp(maxSteps));
          break;
        }
        final _Next next;
        try {
          next = await _step(live);
          failures = 0;
        } on _CutShort catch (cut) {
          final retry = _retry();
          if (failures >= retry.rounds) throw cut.why;
          logFailure("cephalon", "the model is asked again", cut.why);
          await retry.wait(failures++, stopped);
          continue;
        }
        if (next == _Next.finished) break;
        if (next == _Next.handedOff && live()) {
          final told = _told = Completer<void>();
          if (_inbox.isNotEmpty) told.complete();
          await told.future;
          _told = null;
        }
      }
    } catch (e) {
      if (live()) {
        logFailure("cephalon", "driving failed", e);
        _reports.end(e);
      }
    } finally {
      _running = false;
    }
    if (_inbox.isNotEmpty && !_closed && !_reports.ended) unawaited(_loop());
  }

  Future<_Next> _step(bool Function() live) async {
    final picture = await _vision.capture(maxWidth: _maxWidth);
    if (!live()) return _Next.stopped;
    final batch = _executor.batch(picture);
    final told = [..._inbox];
    final note = _note;
    _inbox.clear();
    if (_asks.isNotEmpty) _request = _asks.join("\n");
    _asks.clear();
    _history.show(
      picture,
      [
        ...told,
        ?note,
        "Status:\n${_executor.statusBlock(picture)}",
      ].join("\n\n"),
    );
    _note = null;

    // Reported behind a hand-off beside it, which carries what it answers.
    CommandResult? finish;
    var commands = 0;
    var running = Future<void>.value();
    void take(List<CephalonCommand> parsed) {
      for (final command in parsed) {
        commands++;
        running = running.then((_) async {
          if (finish != null || !live()) return;
          final result = await batch.run(command);
          if (!live()) return;
          if (command is FinishCommand && result.outcome == Outcome.done) {
            finish = result;
          } else {
            _reports.ran(result);
          }
        });
      }
    }

    final text = StringBuffer();
    LlmCompletion? completion;
    final replied = _replied = Completer<void>();
    _reply = _client
        .stream(
          [
            LlmMessage(role: LlmRole.system, text: _system),
            ..._history.messages,
          ],
          model: _model,
          tools: const [
            LlmTool(
              name: HandOffTool.name,
              description: HandOffTool.description,
              schema: HandOffTool.schema,
            ),
          ],
        )
        .listen(
          (chunk) {
            switch (chunk) {
              case LlmTextChunk(text: final piece):
                text.write(piece);
                take(_parser.feed(piece));
              case LlmCompletion():
                completion = chunk;
              default:
            }
          },
          onError: (Object e) {
            if (!replied.isCompleted) replied.completeError(e);
          },
          onDone: () {
            if (!replied.isCompleted) replied.complete();
          },
          cancelOnError: true,
        );
    LlmException? cut;
    try {
      await replied.future;
    } on LlmException catch (e) {
      if (!e.retryable) rethrow;
      cut = e;
    }
    _reply = null;
    final reply = completion?.message;
    // A provider that streams nothing still sends its whole reply at the end.
    if (text.isEmpty && reply != null) take(_parser.feed(reply.text));
    // A reply cut short may end midway through a command, which is dropped.
    final rest = _parser.close();
    if (cut == null) take(rest);
    await running;

    if (cut != null && text.isEmpty) {
      // Nothing came of this picture: what went with it goes with the next.
      _history.takeBack();
      if (live()) {
        _inbox.insertAll(0, told);
        _note = note;
        throw _CutShort(cut);
      }
      return _Next.stopped;
    }

    final calls = reply?.toolCalls ?? const <LlmToolCall>[];
    final words = _request;
    final handOff = words.isEmpty ? nothingToHandOff : handedOff;
    _history.add(
      reply ??
          LlmMessage(
            role: LlmRole.assistant,
            text: text.isEmpty ? "[stopped]" : "$text",
          ),
    );
    for (final call in calls) {
      _history.add(
        LlmMessage(
          role: LlmRole.tool,
          toolCallId: call.id,
          text: call.name == HandOffTool.name ? handOff : "Unknown tool.",
        ),
      );
    }
    if (!live()) return _Next.stopped;
    final handsOff =
        words.isNotEmpty && calls.any((c) => c.name == HandOffTool.name);
    if (handsOff) {
      _request = "";
      _reports.handOff(calls.first.id, words);
    }
    if (finish case final done?) {
      _reports.ran(done);
      return _Next.finished;
    }
    if (cut != null) {
      _note = cutShort;
      throw _CutShort(cut);
    }
    if (handsOff) return _Next.handedOff;
    if (commands == 0) {
      _note = "Your last reply had no commands. Act, or finish.";
    }
    return _Next.more;
  }
}

/// A reply ended by a failure that may pass, with the conversation left ready
/// to ask again.
class _CutShort implements Exception {
  const _CutShort(this.why);
  final LlmException why;
}

enum _Next { more, finished, handedOff, stopped }
