import "dart:async";

import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/live_voice.dart"
    show HandOffTool, LiveFailure;
import "package:entoli_core/model/log.dart";

import "../command/command.dart";
import "../command/parser.dart";
import "../executor.dart";
import "../prompt.dart";
import "events.dart";

/// Drives the desktop with any chat model that reads images: a picture and
/// the status go up, commands come down and run as each line completes, and
/// the next picture goes up, until the model finishes.
class ScreenshotDriver implements CephalonDriver {
  ScreenshotDriver({
    required this.host,
    required this._client,
    required this._model,
    required this._executor,
    this.maxSteps = 50,
  });

  final DesktopHost host;
  final LlmClient _client;
  final String _model;
  final CephalonExecutor _executor;

  /// Pictures asked for per instruction, a model that never finishes being
  /// stopped there.
  final int maxSteps;
  static const _maxWidth = 1280;

  /// Pictures kept in what the model is sent; older ones become a stub.
  static const keptPictures = 3;
  static const earlierPicture = "[earlier picture]";
  static const handedOff = "Started. What came of it comes in a later message.";
  static const nothingToHandOff =
      "Nothing was handed off: the user said nothing new since the last one.";

  final _events = CephalonEvents();
  final _parser = CommandParser();
  var _system = "";
  final _history = <LlmMessage>[];

  /// What was told since the model was last sent anything.
  final _inbox = <String>[];
  String _lastTold = "";

  /// Said to the model with the next picture, about its last reply.
  String? _note;

  var _running = false;
  var _pictures = 0;
  var _closed = false;

  /// Bumped by [stop]: a loop begun under an older one ends.
  var _generation = 0;
  StreamSubscription<LlmChunk>? _reply;
  Completer<void>? _replied;
  Completer<void>? _told;

  @override
  bool get hears => false;

  @override
  void setMicrophone(bool on) {}

  @override
  Stream<CephalonEvent> get events => _events.stream;

  /// What the model is sent next, for tests.
  List<LlmMessage> get history => List.unmodifiable(_history);

  @override
  Future<void> open(String instructions) async {
    _system = cephalonPrompt(CommandChannel.reply, instructions);
  }

  @override
  void tell(String text) {
    if (_closed || _events.ended) return;
    // A new instruction, not an answer to a hand-off or a steer mid-task.
    if (!_running) _history.clear();
    _lastTold = text;
    report(text);
  }

  @override
  void report(String text) {
    if (_closed || _events.ended) return;
    _inbox.add(text);
    if (_told case final told? when !told.isCompleted) return told.complete();
    if (!_running) unawaited(_loop());
  }

  @override
  Future<void> stop() async {
    _generation++;
    _inbox.clear();
    _note = null;
    _wake();
    await _executor.stopAll();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await stop();
    _events.end();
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
    final generation = _generation;
    bool live() => generation == _generation && !_closed && !_events.ended;
    try {
      for (var step = 0; live(); step++) {
        if (step >= maxSteps) {
          logFailure("cephalon", "stopped after $maxSteps pictures");
          await _executor.stopAll();
          _events.add(CephalonGaveUp(maxSteps));
          break;
        }
        final next = await _step(live);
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
        _events.end(LiveFailure.wordsOf(e));
      }
    } finally {
      _running = false;
    }
    if (_inbox.isNotEmpty && !_closed && !_events.ended) unawaited(_loop());
  }

  Future<_Next> _step(bool Function() live) async {
    final picture = await host.capture(maxWidth: _maxWidth);
    if (!live()) return _Next.stopped;
    _executor.begin(picture);
    final told = [..._inbox];
    _inbox.clear();
    _history.add(
      LlmMessage(
        role: LlmRole.user,
        text: [
          ...told,
          ?_note,
          "Status:\n${_executor.statusBlock(picture)}",
        ].join("\n\n"),
        attachments: [
          LlmAttachment(
            filename: "screen-${++_pictures}.jpg",
            mimeType: "image/jpeg",
            bytes: picture.jpeg,
          ),
        ],
      ),
    );
    _note = null;
    _prune();

    var finished = false;
    var commands = 0;
    var running = Future<void>.value();
    void take(List<CephalonCommand> parsed) {
      for (final command in parsed) {
        commands++;
        running = running.then((_) async {
          if (finished || !live()) return;
          final result = await _executor.run(command, picture);
          if (!live()) return;
          _events.report(result);
          if (command is FinishCommand) finished = true;
        });
      }
    }

    final text = StringBuffer();
    LlmCompletion? completion;
    final replied = _replied = Completer<void>();
    _reply = _client
        .stream(
          [LlmMessage(role: LlmRole.system, text: _system), ..._history],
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
    await replied.future;
    _reply = null;
    final reply = completion?.message;
    // A provider that streams nothing still sends its whole reply at the end.
    if (text.isEmpty && reply != null) take(_parser.feed(reply.text));
    take(_parser.close());
    await running;

    final calls = reply?.toolCalls ?? const <LlmToolCall>[];
    final words = _lastTold;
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
    if (finished) return _Next.finished;
    if (words.isNotEmpty && calls.any((c) => c.name == HandOffTool.name)) {
      _lastTold = "";
      _events.add(CephalonHandedOff(words));
      return _Next.handedOff;
    }
    if (commands == 0) {
      _note = "Your last reply had no commands. Act, or finish.";
    }
    return _Next.more;
  }

  /// Takes the bytes out of all but the last [keptPictures] pictures.
  void _prune() {
    var kept = 0;
    for (var i = _history.length - 1; i >= 0; i--) {
      final message = _history[i];
      if (message.attachments.isEmpty) continue;
      if (++kept <= keptPictures) continue;
      _history[i] = message.copyWith(
        text: "$earlierPicture\n${message.text}",
        attachments: const [],
      );
    }
  }
}

enum _Next { more, finished, handedOff, stopped }
